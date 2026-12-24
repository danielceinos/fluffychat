// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

/// Content key holding the origin of a forwarded message. Clients ignore
/// unknown keys, so other clients still render the plain content.
const forwardedFromContentKey = 'im.fluffychat.forwarded_from';

/// State event marking the room that keeps the messages marked as favourite.
///
/// A state event is used instead of the room name so the lookup does not
/// depend on the language of the user who created the room. Its state key is
/// the user ID, so every account has its own favorites room even when they
/// share the same room.
const favoritesRoomType = 'im.fluffychat.favorites';

/// The origin of a forwarded message, stored in its content.
typedef ForwardedFrom = ({String roomId, String eventId, List<String> via});

extension ForwardedFromExtension on ForwardedFrom {
  /// `matrix.to` link to the original event. The `via` servers let it resolve
  /// for users outside of the room.
  String get permalink =>
      'https://matrix.to/#/${Uri.encodeComponent(roomId)}'
      '/${Uri.encodeComponent(eventId)}'
      '${via.isEmpty ? '' : '?${via.map((s) => 'via=${Uri.encodeQueryComponent(s)}').join('&')}'}';
}

extension ForwardedEventExtension on Event {
  /// Up to three servers of joined members, used as `via` in permalinks.
  List<String> get _viaDomains => room
      .getParticipants([Membership.join])
      .map((user) => user.id.domain)
      .nonNulls
      .toSet()
      .take(3)
      .toList();

  /// The origin of this message, or `null` if it was not forwarded.
  ForwardedFrom? get forwardedFrom {
    final data = content[forwardedFromContentKey];
    if (data is! Map) return null;
    final roomId = data['room_id'];
    final eventId = data['event_id'];
    if (roomId is! String || eventId is! String) return null;
    if (roomId.isEmpty || eventId.isEmpty) return null;
    final via = data['via'];
    return (
      roomId: roomId,
      eventId: eventId,
      via: via is List ? via.whereType<String>().toList() : const [],
    );
  }

  /// Content of this message, marked as forwarded from this event. The visible
  /// body stays untouched; only the metadata is added.
  Map<String, Object?> get forwardedContent {
    final via = _viaDomains;
    return content.copy()
      ..[forwardedFromContentKey] = {
        'room_id': room.id,
        'event_id': eventId,
        if (via.isNotEmpty) 'via': via,
      };
  }
}

/// Returns the favourites room of [client], creating it on first use.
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
    throw Exception('The favourites room is not available after creating it.');
  }
  return room;
}
