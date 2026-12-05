import 'package:meta/meta.dart';

import 'chat_list_id.dart';

/// A list the app makes up from the chats of the main list (and the
/// archive): a folder tab, "Unread", "Groups". The server does not page
/// it; the engine picks its chats out of the ones it has loaded.
///
/// ```dart
/// const work = ChatListId('work');
/// final view = engine.addFolder(
///   ChatListFolder<Chat>(id: work, contains: (chat) => chat.isWork),
/// );
/// ```
@immutable
final class ChatListFolder<C> {
  /// Creates a folder.
  const ChatListFolder({
    required this.id,
    required this.contains,
    this.lists = const [ChatListId.main],
    this.pinRank,
  });

  /// The id of the folder: the id of its view. Not [ChatListId.main] or
  /// [ChatListId.archive].
  final ChatListId id;

  /// Whether [chat] is in the folder. It must depend on the chat only.
  ///
  /// ```dart
  /// contains: (chat) => chat.unread > 0 && !chat.muted,
  /// ```
  final bool Function(C chat) contains;

  /// The lists of the server the folder takes its chats from.
  final List<ChatListId> lists;

  /// Place of a chat among the pinned chats of this folder (smaller is
  /// higher), or null when it is not pinned here. A folder has its own
  /// pins: without this function nothing is pinned in it.
  ///
  /// ```dart
  /// pinRank: (chat) => chat.pinnedInFolders['work'],
  /// ```
  final int? Function(C chat)? pinRank;
}

/// How many chats of a list are unread. Read it from
/// `ChatFolderView.unread`; it counts the chats the engine has loaded.
///
/// ```dart
/// final unread = engine.view(ChatListId.main).unread;
/// badge.text = '${unread.chats}';
/// ```
@immutable
final class ChatListUnread {
  /// Creates the numbers.
  const ChatListUnread({
    this.chats = 0,
    this.mutedChats = 0,
    this.messages = 0,
  });

  /// Unread chats that are not muted.
  final int chats;

  /// Unread chats that are muted.
  final int mutedChats;

  /// Unread messages in the chats that are not muted. A chat that is
  /// unread without a number (marked by hand) counts as one.
  final int messages;

  /// Whether nothing is unread, muted or not.
  bool get isEmpty => chats == 0 && mutedChats == 0;

  @override
  bool operator ==(Object other) =>
      other is ChatListUnread &&
      other.chats == chats &&
      other.mutedChats == mutedChats &&
      other.messages == messages;

  @override
  int get hashCode => Object.hash(chats, mutedChats, messages);

  @override
  String toString() =>
      'ChatListUnread($chats chats, $mutedChats muted, $messages messages)';
}
