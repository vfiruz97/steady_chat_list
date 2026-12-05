import 'package:meta/meta.dart';

/// A change to the list of chats, pushed by the backend or by the app.
///
/// ```dart
/// socket.onChat((json) => updates.add(ChatsUpserted([Chat.fromJson(json)])));
/// ```
@immutable
sealed class ChatListUpdate<C> {
  const ChatListUpdate();
}

/// Chats appeared or changed: a new message, a read, a draft, a mute, a
/// new title, a move to the archive. Each chat replaces the stored one
/// with the same id.
///
/// ```dart
/// ChatsUpserted([chat.copyWith(lastMessage: message, unread: 3)]);
/// ```
final class ChatsUpserted<C> extends ChatListUpdate<C> {
  /// Creates the update.
  const ChatsUpserted(this.chats);

  /// The new versions, in any order.
  final List<C> chats;
}

/// One chat changed and the backend sent only what changed. [patch] gets
/// the stored chat and returns the new one.
///
/// ```dart
/// ChatPatched<Chat>('42', (chat) => chat.copyWith(unread: 0));
/// ```
final class ChatPatched<C> extends ChatListUpdate<C> {
  /// Creates the update.
  const ChatPatched(this.id, this.patch);

  /// Id of the chat.
  final String id;

  /// Returns the changed copy of the stored chat.
  final C Function(C chat) patch;
}

/// Chats are gone: deleted, or the user left them.
///
/// ```dart
/// ChatsRemoved<Chat>(['42']);
/// ```
final class ChatsRemoved<C> extends ChatListUpdate<C> {
  /// Creates the update.
  const ChatsRemoved(this.ids);

  /// Ids of the removed chats.
  final List<String> ids;
}

/// The source lost its place in the server's updates (a long time offline,
/// a new connection that can't resume): what the engine has may be out of
/// date. The engine loads every list again from its first page; the rows
/// stay until that page arrives. The same as calling
/// `ChatListEngine.reload`.
///
/// ```dart
/// socket.onReconnect = (resumed) {
///   if (!resumed) updates.add(const ChatsOutOfSync());
/// };
/// ```
final class ChatsOutOfSync<C> extends ChatListUpdate<C> {
  /// Creates the update.
  const ChatsOutOfSync();
}
