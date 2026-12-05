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
