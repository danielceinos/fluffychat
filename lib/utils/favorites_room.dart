// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

/// State event marking the room that keeps the messages marked as favorite.
///
/// A state event is used instead of the room name so the lookup does not
/// depend on the language of the room. Its state key is the user ID, so every
/// account has its own favorites room.
const favoritesRoomType = 'im.fluffychat.favorites';

/// Content key holding a link to the original message of a favorite. Clients
/// ignore unknown keys, so other clients still render the plain content.
const favoriteFromContentKey = 'im.fluffychat.favorite_from';

extension FavoriteContentExtension on Event {
  /// Content to store in the favorites room, linking back to this event.
  ///
  /// The `via` servers let the link resolve for users outside of the room.
  Map<String, Object?> get favoriteContent {
    final via = room
        .getParticipants([Membership.join])
        .map((user) => user.id.domain)
        .nonNulls
        .toSet()
        .take(3)
        .map((domain) => 'via=${Uri.encodeQueryComponent(domain)}')
        .join('&');
    final link =
        'https://matrix.to/#/${Uri.encodeComponent(room.id)}'
        '/${Uri.encodeComponent(eventId)}'
        '${via.isEmpty ? '' : '?$via'}';
    return content.copy()
      ..remove('m.relates_to')
      ..[favoriteFromContentKey] = link;
  }

  /// Link to the original message, when this message is a favorite.
  String? get favoriteFrom => content[favoriteFromContentKey] as String?;
}

/// Returns the favorites room of [client], creating it on first use.
///
/// [name] is only the visible room name, so it can be localized. The room is
/// identified by the [favoritesRoomType] state event of the current account.
///
/// An existing room is looked up locally first, which keeps the common case
/// offline friendly. When the room was created on another device it still has
/// to be awaited in sync before it can be used.
Future<Room> favoritesRoom(
  Client client, {
  required String name,
  bool waitForSync = true,
}) async {
  final userId = client.userID;
  if (userId == null) throw StateError('The client is not logged in.');
  final roomId =
      client.rooms
          .where(
            (room) =>
                room.membership == Membership.join &&
                !room.isSpace &&
                room.getState(favoritesRoomType, userId) != null,
          )
          .firstOrNull
          ?.id ??
      await client.createGroupChat(
        groupName: name,
        preset: CreateRoomPreset.privateChat,
        initialState: [
          // The state key is the owner, so each account has its own room.
          StateEvent(
            type: favoritesRoomType,
            content: const {},
            stateKey: userId,
          ),
        ],
        waitForSync: waitForSync,
      );
  var room = client.getRoomById(roomId);
  if (room == null && waitForSync) {
    await client.waitForRoomInSync(roomId, join: true);
    room = client.getRoomById(roomId);
  }
  if (room == null) {
    throw Exception('The favorites room is not available after creating it.');
  }
  return room;
}
