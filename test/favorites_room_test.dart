// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/utils/favorites_room.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Client client;

  setUp(() async {
    client = Client(
      'favorites',
      httpClient: FakeMatrixApi(),
      // Same as production, see client_manager.dart.
      importantStateEvents: {favoritesRoomType},
      database: await MatrixSdkDatabase.init(
        'favorites',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    )..userID = UserId('@test:fakeServer.notExisting');
    client.homeserver = Uri.parse('https://fakeServer.notExisting');
    client.accessToken = '1234';
  });

  /// Adds a joined room to the client by feeding it through sync.
  Future<void> addRoom(String roomId, {String? name, String? favoritesOwner}) =>
      client.handleSync(
        SyncUpdate(
          nextBatch: roomId,
          rooms: RoomsUpdate(
            join: {
              roomId: JoinedRoomUpdate(
                state: [
                  for (final (type, stateKey, content) in [
                    (
                      EventTypes.RoomMember,
                      '@test:fakeServer.notExisting',
                      {'membership': 'join'},
                    ),
                    if (name != null) (EventTypes.RoomName, '', {'name': name}),
                    if (favoritesOwner != null)
                      (favoritesRoomType, favoritesOwner, <String, Object?>{}),
                  ])
                    MatrixEvent(
                      content: content,
                      type: type,
                      stateKey: stateKey,
                      senderId: UserId('@test:fakeServer.notExisting'),
                      eventId: EventId('\$event-$type-\$stateKey'),
                      originServerTs: DateTime(2023),
                    ),
                ],
              ),
            },
          ),
        ),
      );

  Map<String, Object?> createdRoom() =>
      jsonDecode(
            FakeMatrixApi.calledEndpoints['/client/v3/createRoom']!.single
                as String,
          )
          as Map<String, Object?>;

  group('favorite content', () {
    test('links back to the original message', () async {
      await addRoom('!origin:example.org');
      final event = Event(
        eventId: EventId(r'$original'),
        content: {'msgtype': MessageTypes.Text, 'body': 'hello'},
        senderId: UserId('@test:fakeServer.notExisting'),
        type: EventTypes.Message,
        room: client.rooms.single,
        originServerTs: DateTime(2023),
      );

      final content = event.favoriteContent;
      final link = content[favoriteFromContentKey] as String;

      expect(content['body'], 'hello');
      expect(
        link.parseIdentifierIntoParts()?.primaryIdentifier,
        '!origin:example.org',
      );
      expect(
        link.parseIdentifierIntoParts()?.secondaryIdentifier,
        r'$original',
      );

      final stored = Event(
        eventId: EventId(r'$favorite'),
        content: content,
        senderId: event.senderId,
        type: EventTypes.Message,
        room: event.room,
        originServerTs: DateTime(2023),
      );
      expect(stored.favoriteFrom, link);
    });

    test('is null for a regular message', () async {
      await addRoom('!origin:example.org');
      final event = Event(
        eventId: EventId(r'$plain'),
        content: {'msgtype': MessageTypes.Text, 'body': 'hello'},
        senderId: UserId('@test:fakeServer.notExisting'),
        type: EventTypes.Message,
        room: client.rooms.single,
        originServerTs: DateTime(2023),
      );

      expect(event.favoriteFrom, isNull);
    });
  });

  test('is created as a private room owned by the current account', () async {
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
      reason: 'another account favorites room is not mine',
    );
  });

  test(
    'skips rooms named like the favorites room without the marker',
    () async {
      await addRoom('!other:example.org', name: 'Favorites');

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
    },
  );
}
