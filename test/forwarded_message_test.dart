// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/utils/forwarded_message.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  Future<Client> clientWith([String name = 'forwarded']) async => Client(
    name,
    httpClient: FakeMatrixApi(),
    // Same as production, see client_manager.dart.
    importantStateEvents: {favoritesRoomType},
    database: await MatrixSdkDatabase.init(
      name,
      database: await databaseFactoryFfi.openDatabase(':memory:'),
      sqfliteFactory: databaseFactoryFfi,
    ),
  )..userID = UserId('@test:fakeServer.notExisting');

  /// Adds a joined room to the client by feeding it through sync.
  Future<void> addRoom(
    Client client,
    String roomId, {
    String? name,
    String? createType,
    String? favoritesOwner,
    String sender = '@test:fakeServer.notExisting',
  }) => client.handleSync(
    SyncUpdate(
      nextBatch: roomId,
      rooms: RoomsUpdate(
        join: {
          roomId: JoinedRoomUpdate(
            state: [
              for (final (type, stateKey, content) in [
                (EventTypes.RoomMember, sender, {'membership': 'join'}),
                if (name != null) (EventTypes.RoomName, '', {'name': name}),
                if (createType != null)
                  (EventTypes.RoomCreate, '', {'type': createType}),
                if (favoritesOwner != null)
                  (favoritesRoomType, favoritesOwner, <String, Object?>{}),
              ])
                MatrixEvent(
                  content: content,
                  type: type,
                  stateKey: stateKey,
                  senderId: UserId(sender),
                  eventId: EventId('\$event-$type-\$stateKey'),
                  originServerTs: DateTime(2023),
                ),
            ],
          ),
        },
      ),
    ),
  );

  group('forwarded content', () {
    test('adds the metadata without touching the body', () async {
      final client = await clientWith('forwarded content');
      await addRoom(client, '!abc:example.org');
      final event = Event(
        eventId: EventId(r'$event'),
        content: {'msgtype': MessageTypes.Text, 'body': 'hello'},
        senderId: UserId('@test:fakeServer.notExisting'),
        type: EventTypes.Message,
        room: client.rooms.single,
        originServerTs: DateTime(2023),
      );

      final content = event.forwardedContent;
      final forwarded = Event(
        eventId: EventId(r'$forward'),
        content: content,
        senderId: event.senderId,
        type: EventTypes.Message,
        room: event.room,
        originServerTs: DateTime(2023),
      ).forwardedFrom;

      expect(content['body'], 'hello');
      expect(event.content[forwardedFromContentKey], isNull, reason: 'copy');
      expect(forwarded?.eventId, r'$event');
      expect(forwarded?.roomId, '!abc:example.org');
      expect(
        forwarded?.permalink.parseIdentifierIntoParts()?.secondaryIdentifier,
        r'$event',
      );
    });
  });

  group('favorites room', () {
    late Client client;

    setUp(() async {
      client = await clientWith('favorites');
      client.homeserver = Uri.parse('https://fakeServer.notExisting');
      client.accessToken = '1234';
    });

    Map<String, Object?> createdRoom() =>
        jsonDecode(
              FakeMatrixApi.calledEndpoints['/client/v3/createRoom']!.single
                  as String,
            )
            as Map<String, Object?>;

    test('is created owned by the current account', () async {
      try {
        await favoritesRoom(client, name: 'Favoritos', waitForSync: false);
      } catch (_) {
        // The created room is not part of the fake sync, so it is unavailable.
      }

      final body = createdRoom();
      expect(body['name'], 'Favoritos');
      expect(body['preset'], 'private_chat');
      expect(body['visibility'], isNot('public'));
      // The state key makes the marker belong to this account only.
      expect(
        jsonEncode(body['initial_state']),
        allOf(contains(favoritesRoomType), contains(client.userID)),
      );
    });

    test('is found by the marker of the current account', () async {
      await addRoom(
        client,
        '!fav:example.org',
        name: 'Cualquier nombre',
        favoritesOwner: client.userID,
      );

      final room = await favoritesRoom(client, name: 'Favorites');

      expect(room.id, RoomId('!fav:example.org'));
      expect(FakeMatrixApi.calledEndpoints['/client/v3/createRoom'], isNull);
    });

    test('ignores the marker of another account', () async {
      await addRoom(
        client,
        '!shared:example.org',
        favoritesOwner: '@someone:example.org',
      );

      try {
        await favoritesRoom(client, name: 'Favorites', waitForSync: false);
      } catch (_) {
        // The created room is not part of the fake sync.
      }

      expect(
        FakeMatrixApi.calledEndpoints['/client/v3/createRoom'],
        hasLength(1),
        reason: 'another account favourites room is not mine',
      );
    });

    test('skips rooms without the marker event', () async {
      await addRoom(client, '!other:example.org', name: 'Favorites');

      try {
        await favoritesRoom(client, name: 'Favorites', waitForSync: false);
      } catch (_) {
        // The created room is not part of the fake sync.
      }

      expect(
        FakeMatrixApi.calledEndpoints['/client/v3/createRoom'],
        hasLength(1),
        reason: 'a room named like the favorites room is not one',
      );
    });
  });
}
