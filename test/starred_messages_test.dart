// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:fluffychat/utils/starred_messages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Client client;
  late Room room;

  const userId = '@test:fakeServer.notExisting';
  const otherUserId = '@other:fakeServer.notExisting';
  // The fake API answers sends and redactions for this room only.
  const roomId = '!1234:fakeServer.notExisting';

  /// Creates the reaction event starring [eventId], as the given account.
  MatrixEvent reaction(
    String eventId, {
    String sender = userId,
    String key = starredReactionKey,
    String? suffix,
  }) => MatrixEvent(
    content: {
      'm.relates_to': {
        'rel_type': RelationshipTypes.reaction,
        'event_id': eventId,
        'key': key,
      },
    },
    type: EventTypes.Reaction,
    senderId: UserId(sender),
    eventId: EventId('\$reaction-$eventId-${suffix ?? sender}'),
    originServerTs: DateTime(2023),
  );

  MatrixEvent message(String eventId) => MatrixEvent(
    content: {'msgtype': MessageTypes.Text, 'body': 'message $eventId'},
    type: EventTypes.Message,
    senderId: UserId(otherUserId),
    eventId: EventId(eventId),
    originServerTs: DateTime(2023),
  );

  Future<void> sync(
    List<MatrixEvent> events, {
    List<BasicEvent>? accountData,
  }) => client.handleSync(
    SyncUpdate(
      nextBatch: 'batch',
      rooms: RoomsUpdate(
        join: {
          roomId: JoinedRoomUpdate(
            timeline: TimelineUpdate(events: events),
            accountData: accountData,
          ),
        },
      ),
    ),
  );

  /// Feeds the starred index into the room account data, as sync would.
  Future<void> syncIndex(Set<String> eventIds) => sync(
    const [],
    accountData: [
      BasicEvent(
        type: starredMessagesAccountDataType,
        content: {starredEventIdsContentKey: eventIds.toList()},
      ),
    ],
  );

  Future<Event> eventById(Timeline timeline, String eventId) async {
    final event = timeline.events.firstWhere(
      (event) => event.eventId == eventId,
    );
    return event;
  }

  Iterable<String> endpoints(String path) =>
      FakeMatrixApi.calledEndpoints.keys.where((key) => key.contains(path));

  /// The content of the last room account data request for the index.
  Map<String, Object?> lastStoredIndex() {
    final action = endpoints(
      '/account_data/$starredMessagesAccountDataType',
    ).last;
    return jsonDecode(FakeMatrixApi.calledEndpoints[action]!.last as String)
        as Map<String, Object?>;
  }

  /// Creates a logged in client with its own database and fake API.
  Future<Client> createClientFor(String user, String name) async {
    final client = Client(
      name,
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        name,
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    )..userID = UserId(user);
    // Lets the fake API mirror account data PUTs back through a sync.
    FakeMatrixApi.client = client;
    // The in-memory database is shared between the tests of this file.
    await client.database.clear();
    client.homeserver = Uri.parse('https://fakeServer.notExisting');
    client.accessToken = '1234';
    return client;
  }

  Future<void> syncRoomState(Client client, String user) => client.handleSync(
    SyncUpdate(
      nextBatch: 'state',
      rooms: RoomsUpdate(
        join: {
          roomId: JoinedRoomUpdate(
            state: [
              MatrixEvent(
                content: {'membership': 'join'},
                type: EventTypes.RoomMember,
                stateKey: user,
                senderId: UserId(user),
                eventId: EventId('\$member-$user'),
                originServerTs: DateTime(2023),
              ),
              MatrixEvent(
                content: {
                  'users_default': 0,
                  'events_default': 0,
                  'events': {EventTypes.Reaction: 0},
                },
                type: EventTypes.RoomPowerLevels,
                stateKey: '',
                senderId: UserId(user),
                eventId: EventId(r'$powerLevels'),
                originServerTs: DateTime(2023),
              ),
            ],
          ),
        },
      ),
    ),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createClientFor(userId, 'starred');
    await syncRoomState(client, userId);
    room = client.rooms.single;
  });

  group('starred index', () {
    test('reads the starred event IDs from the room account data', () async {
      expect(room.starredEventIds, isEmpty);

      await syncIndex({r'$message'});

      expect(room.starredEventIds, {r'$message'});
    });

    test('stores the index as room account data', () async {
      await room.setStarredEventIds({r'$message', r'$other'});

      expect(room.starredEventIds, {r'$message', r'$other'});
      expect(
        lastStoredIndex()[starredEventIdsContentKey],
        containsAll([r'$message', r'$other']),
      );
    });
  });

  group('isStarred', () {
    test('follows the index, not the loaded reactions', () async {
      await sync([message(r'$message')]);
      final timeline = await room.getTimeline();
      final event = await eventById(timeline, r'$message');

      expect(event.isStarred(), isFalse);

      await syncIndex({r'$message'});
      expect(event.isStarred(), isTrue);

      // A star of another account or with another key is not the index.
      await sync([
        reaction(r'$message', sender: otherUserId),
        reaction(r'$message', key: '👍', suffix: 'thumbs'),
      ]);
      expect(event.isStarred(), isTrue);
      expect(event.hasLoadedStarReaction(timeline), isFalse);
    });
  });

  group('toggleStarredEvents', () {
    test('stars a message and stores it in the index', () async {
      await sync([message(r'$message')]);
      final timeline = await room.getTimeline();
      final event = await eventById(timeline, r'$message');

      expect(await toggleStarredEvents([event], timeline), isFalse);

      expect(room.starredEventIds, {r'$message'});
      expect(lastStoredIndex()[starredEventIdsContentKey], [r'$message']);
      final send = endpoints('/send/m.reaction/').single;
      final content =
          jsonDecode(FakeMatrixApi.calledEndpoints[send]!.single as String)
              as Map<String, Object?>;
      expect(
        (content['m.relates_to'] as Map<String, Object?>)['key'],
        starredReactionKey,
      );
    });

    test('unstars a message, removing it from the index', () async {
      await sync([message(r'$message')]);
      await sync([reaction(r'$message')]);
      await syncIndex({r'$message'});
      final timeline = await room.getTimeline();
      final event = await eventById(timeline, r'$message');

      expect(await toggleStarredEvents([event], timeline), isTrue);

      expect(room.starredEventIds, isEmpty);
      expect(endpoints('/redact/'), isNotEmpty);
      expect(endpoints('/send/m.reaction/'), isEmpty);
    });

    test('unstars a message whose reactions are not loaded', () async {
      await sync([message(r'$message')]);
      await syncIndex({r'$message'});
      final timeline = await room.getTimeline();
      // A message loaded by ID is not part of the timeline aggregations.
      final event = await room.getEventById(EventId(r'$message'));

      expect(await toggleStarredEvents([event!], timeline), isTrue);

      expect(endpoints('/relations/'), isNotEmpty);
      expect(room.starredEventIds, isEmpty);
    });

    test('does not send a second reaction for a starred message', () async {
      await sync([message(r'$message')]);
      await sync([reaction(r'$message')]);
      await syncIndex({r'$message'});
      final timeline = await room.getTimeline();
      final event = await eventById(timeline, r'$message');

      expect(await toggleStarredEvents([event], timeline), isTrue);
      expect(endpoints('/send/m.reaction/'), isEmpty);
    });
  });

  group('syncStarredIndexFromTimeline', () {
    test('adds stars that were only sent as a reaction', () async {
      await sync([message(r'$message')]);
      await sync([reaction(r'$message')]);
      final timeline = await room.getTimeline();

      expect(room.starredEventIds, isEmpty);
      expect(await syncStarredIndexFromTimeline(timeline), isTrue);
      expect(room.starredEventIds, {r'$message'});
    });

    test('does not drop a star whose reaction is not loaded', () async {
      await sync([message(r'$message')]);
      await syncIndex({r'$message'});
      final timeline = await room.getTimeline();

      expect(await syncStarredIndexFromTimeline(timeline), isFalse);
      expect(room.starredEventIds, {r'$message'});
    });
  });

  group('updateStarredIndexForReaction', () {
    test('follows the star reaction tapped on a message', () async {
      await sync([message(r'$message')]);
      final timeline = await room.getTimeline();
      final event = await eventById(timeline, r'$message');

      await updateStarredIndexForReaction(
        event,
        key: starredReactionKey,
        starred: true,
      );
      expect(room.starredEventIds, {r'$message'});

      await updateStarredIndexForReaction(
        event,
        key: starredReactionKey,
        starred: false,
      );
      expect(room.starredEventIds, isEmpty);
    });

    test('ignores the other reactions', () async {
      await sync([message(r'$message')]);
      final timeline = await room.getTimeline();
      final event = await eventById(timeline, r'$message');

      await updateStarredIndexForReaction(event, key: '👍', starred: true);

      expect(room.starredEventIds, isEmpty);
      expect(endpoints('/account_data/'), isEmpty);
    });
  });

  group('per account', () {
    test('the index of one account is not the one of another', () async {
      final otherClient = await createClientFor(otherUserId, 'other');
      await syncRoomState(otherClient, otherUserId);
      final otherRoom = otherClient.rooms.single;

      await sync([message(r'$message')]);
      await syncIndex({r'$message'});
      await otherClient.handleSync(
        SyncUpdate(
          nextBatch: 'other',
          rooms: RoomsUpdate(
            join: {
              roomId: JoinedRoomUpdate(
                timeline: TimelineUpdate(events: [message(r'$message')]),
              ),
            },
          ),
        ),
      );

      expect(room.starredEventIds, {r'$message'});
      expect(otherRoom.starredEventIds, isEmpty);

      final otherTimeline = await otherRoom.getTimeline();
      final event = await eventById(otherTimeline, r'$message');
      expect(event.isStarred(), isFalse);
    });

    test('a star reaction of another account is not followed', () async {
      await sync([message(r'$message')]);
      await sync([reaction(r'$message', sender: otherUserId)]);
      final timeline = await room.getTimeline();

      expect(await syncStarredIndexFromTimeline(timeline), isFalse);
      expect(room.starredEventIds, isEmpty);
      expect(timeline.events.allStarred(), isFalse);
    });
  });

  group('filterByStarred', () {
    test('keeps only the messages of the index', () async {
      await sync([message(r'$starred'), message(r'$notStarred')]);
      await syncIndex({r'$starred'});

      final timeline = await room.getTimeline();
      final starred = timeline.events.filterByVisibleInGui().filterByStarred(
        room.starredEventIds,
      );

      expect(starred.map((event) => event.eventId), [r'$starred']);
      expect(timeline.events.filterByVisibleInGui().allStarred(), isFalse);
    });
  });
}
