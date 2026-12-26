// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

/// Reaction the current account uses to mark a message as starred.
///
/// A reaction is an annotation of the original event, so the star is visible
/// to the whole room and is not a private bookmark. It also disappears with
/// the message when the message is redacted.
const starredReactionKey = '⭐';

/// Room account data listing the messages starred by this account.
///
/// The reactions alone would only be known for the messages of the loaded
/// timeline, so finding them again would mean paginating the whole history.
/// The index keeps the starred event IDs synced between the devices instead,
/// so they can be fetched one by one, without walking the room history.
const starredMessagesAccountDataType = 'im.fluffychat.starred_messages';

/// Content key of [starredMessagesAccountDataType] holding the event IDs.
const starredEventIdsContentKey = 'event_ids';

extension StarredRoomExtension on Room {
  /// Event IDs starred by this account.
  Set<String> get starredEventIds =>
      roomAccountData[starredMessagesAccountDataType]?.content
          .tryGetList<String>(starredEventIdsContentKey)
          ?.toSet() ??
      <String>{};

  /// Stores the starred event IDs as room account data.
  ///
  /// The local state is updated before the request, so the UI reacts at once.
  Future<void> setStarredEventIds(Set<String> eventIds) async {
    final content = <String, Object?>{
      starredEventIdsContentKey: eventIds.toList(),
    };
    roomAccountData[starredMessagesAccountDataType] = BasicEvent(
      type: starredMessagesAccountDataType,
      content: content,
    );
    final userId = client.userID;
    if (userId == null) throw StateError('The client is not logged in.');
    await client.setAccountDataPerRoom(
      userId,
      id,
      starredMessagesAccountDataType,
      content,
    );
  }
}

extension StarredMessageExtension on Event {
  /// Whether this event is a star reaction of the current account.
  bool get isStarReaction =>
      type == EventTypes.Reaction &&
      senderId == room.client.userID &&
      content
              .tryGetMap<String, Object?>('m.relates_to')
              ?.tryGet<String>('key') ==
          starredReactionKey;

  /// The reactions of the current account starring this message.
  ///
  /// There can be more than one if the star was sent from several devices at
  /// the same time, as reactions of one account are not deduplicated.
  List<Event> starredReactions(Timeline timeline) => aggregatedEvents(
    timeline,
    RelationshipTypes.reaction,
  ).where((reaction) => reaction.isStarReaction && !reaction.redacted).toList();

  /// Whether this message is listed in the room account data index.
  bool isStarred() => room.starredEventIds.contains(eventId);

  /// Whether this message has a star reaction loaded in [timeline].
  bool hasLoadedStarReaction(Timeline timeline) =>
      starredReactions(timeline).isNotEmpty;

  /// The star reactions of this account, requesting the reactions of the
  /// message when they are not loaded yet.
  ///
  /// A message loaded by ID, as the starred filter does, carries no reactions
  /// in the timeline, so removing its star needs a request to find them.
  Future<List<Event>> loadStarredReactions(Timeline timeline) async {
    final loaded = starredReactions(timeline);
    if (loaded.isNotEmpty) return loaded;
    if (hasAggregatedEvents(timeline, RelationshipTypes.reaction)) {
      return loaded;
    }
    await timeline.fetchAggregatedEvents(eventId, RelationshipTypes.reaction);
    return starredReactions(timeline);
  }
}

extension StarredEventListExtension on List<Event> {
  /// Only the messages listed in [starredEventIds].
  List<Event> filterByStarred(Set<String> starredEventIds) =>
      where((event) => starredEventIds.contains(event.eventId)).toList();

  /// Whether every message is starred, so acting on all of them unstars them.
  bool allStarred() => isNotEmpty && every((event) => event.isStarred());
}

/// Stars [events], or unstars them when every one of them is already starred.
///
/// The star reaction is the visible marker on the message, while the room
/// account data index is what lets the client find the starred messages again
/// without paginating the whole history. Both are kept in sync here, and both
/// are per account: the index is the account data of this user and only the
/// reactions sent by this user are followed.
///
/// Returns true when the stars were removed instead of added.
Future<bool> toggleStarredEvents(List<Event> events, Timeline timeline) async {
  final room = events.first.room;
  final starred = room.starredEventIds.toSet();
  final unstar = events.allStarred();

  for (final event in events) {
    if (unstar) {
      // Unstarring has to remove the reaction, so it is looked up even when
      // the message was loaded by ID and carries no reactions in the timeline.
      final reactions = await event.loadStarredReactions(timeline);
      starred.remove(event.eventId);
      for (final reaction in reactions) {
        if (reaction.status.isSending) continue;
        await reaction.redactEvent();
      }
      continue;
    }
    starred.add(event.eventId);
    if (event.starredReactions(timeline).isNotEmpty) continue;
    await event.room.sendReaction(event.eventId, starredReactionKey);
  }

  await room.setStarredEventIds(starred);
  return unstar;
}

/// Reconciles the index with the star reactions of the loaded timeline.
///
/// Every star toggled in this app updates the index directly, so this only
/// backfills the stars that were added before the index existed, or by a
/// client that does not write it. Removals cannot be inferred: a redacted
/// reaction loses its content, so it is no longer recognizable as a star.
///
/// Returns true when the index changed and had to be stored.
Future<bool> syncStarredIndexFromTimeline(Timeline timeline) async {
  final room = timeline.room;
  final starred = room.starredEventIds.toSet();
  var changed = false;

  for (final event in timeline.events) {
    if (!event.hasLoadedStarReaction(timeline)) continue;
    changed = starred.add(event.eventId) || changed;
  }

  if (!changed) return false;
  await room.setStarredEventIds(starred);
  return true;
}

/// Records a reaction sent on [event] in the starred index.
///
/// The star can also be toggled by tapping its reaction on the message, which
/// does not go through the selection bar, so the index has to follow it here.
/// Other emojis are ignored.
Future<void> updateStarredIndexForReaction(
  Event event, {
  required String key,
  required bool starred,
}) async {
  if (key != starredReactionKey) return;
  final room = event.room;
  final eventIds = room.starredEventIds.toSet();
  final changed = starred
      ? eventIds.add(event.eventId)
      : eventIds.remove(event.eventId);
  if (!changed) return;
  await room.setStarredEventIds(eventIds);
}
