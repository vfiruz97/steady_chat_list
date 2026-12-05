import 'dart:async';

import 'package:meta/meta.dart';

import 'chat_list_id.dart';

/// The top of the chat lists as they were when the app last ran: enough to
/// show the list at once on the next launch, before the server answers.
///
/// ```dart
/// final snapshot = ChatListSnapshot(chats: chats, savedAt: DateTime.now());
/// ```
@immutable
final class ChatListSnapshot<C> {
  /// Creates a snapshot.
  const ChatListSnapshot({
    required this.chats,
    required this.savedAt,
    this.totalCounts = const {},
  });

  /// The saved chats of every list, in any order.
  final List<C> chats;

  /// When the snapshot was taken.
  final DateTime savedAt;

  /// The number of chats the server reported per list, when it did.
  final Map<ChatListId, int> totalCounts;
}

/// Where the engine keeps a [ChatListSnapshot] between launches. The app
/// writes it: a file, a database row, a key in its preferences. [load] may
/// answer without a future, and then the saved chats are in the first
/// frame.
///
/// ```dart
/// class PrefsChatListStore implements ChatListStore<Chat> {
///   PrefsChatListStore(this.prefs);
///   final SharedPreferences prefs;
///
///   @override
///   ChatListSnapshot<Chat>? load() {
///     final text = prefs.getString('chats');
///     if (text == null) return null;
///     final json = jsonDecode(text) as Map<String, Object?>;
///     return ChatListSnapshot(
///       chats: [for (final c in json['chats']! as List) Chat.fromJson(c)],
///       savedAt: DateTime.parse(json['at']! as String),
///     );
///   }
///
///   @override
///   Future<void> save(ChatListSnapshot<Chat> snapshot) => prefs.setString(
///       'chats',
///       jsonEncode({
///         'chats': [for (final c in snapshot.chats) c.toJson()],
///         'at': snapshot.savedAt.toIso8601String(),
///       }));
///
///   @override
///   Future<void> clear() => prefs.remove('chats');
/// }
/// ```
abstract interface class ChatListStore<C> {
  /// The last saved snapshot, or null. A snapshot written by an older
  /// version of the app that can no longer be read is "null" too.
  FutureOr<ChatListSnapshot<C>?> load();

  /// Saves [snapshot] in place of the one before.
  FutureOr<void> save(ChatListSnapshot<C> snapshot);

  /// Forgets the snapshot (the user signed out).
  FutureOr<void> clear();
}

/// A [ChatListStore] that lives as long as the object does: for tests, and
/// for keeping the list across screens of one run.
///
/// ```dart
/// final engine = ChatListEngine<Chat>(
///   source: source,
///   adapter: adapter,
///   store: InMemoryChatListStore<Chat>(),
/// );
/// ```
final class InMemoryChatListStore<C> implements ChatListStore<C> {
  /// Creates a store, empty or holding [snapshot].
  InMemoryChatListStore([this.snapshot]);

  /// What was saved last.
  ChatListSnapshot<C>? snapshot;

  @override
  ChatListSnapshot<C>? load() => snapshot;

  @override
  void save(ChatListSnapshot<C> snapshot) => this.snapshot = snapshot;

  @override
  void clear() => snapshot = null;
}
