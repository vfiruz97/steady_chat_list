import 'package:meta/meta.dart';

/// Identity of one list of chats: the main list, the archive, or a folder
/// the app defines.
///
/// ```dart
/// const work = ChatListId('work');
/// assert(ChatListId.main != ChatListId.archive);
/// ```
@immutable
final class ChatListId {
  /// Creates the id of a list of chats.
  const ChatListId(this.value);

  /// The list every chat is in unless the app says otherwise.
  static const ChatListId main = ChatListId('main');

  /// The archive.
  static const ChatListId archive = ChatListId('archive');

  /// The id as text, used by stores.
  final String value;

  @override
  bool operator ==(Object other) => other is ChatListId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'ChatListId($value)';
}
