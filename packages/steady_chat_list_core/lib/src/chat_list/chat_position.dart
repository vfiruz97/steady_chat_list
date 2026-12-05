import 'package:meta/meta.dart';

/// Where a chat sorts in a list of chats.
///
/// Pinned chats come first, by [pinRank] (smaller is higher). The others
/// follow by [order], bigger first. Chats with the same [order] are sorted
/// by [id], so the result is the same on every run and every device.
///
/// ```dart
/// const older = ChatPosition(id: 'a', order: 100);
/// const newer = ChatPosition(id: 'b', order: 200);
/// const pinned = ChatPosition(id: 'c', order: 1, pinRank: 0);
/// assert(newer.isAbove(older) && pinned.isAbove(newer));
/// ```
@immutable
final class ChatPosition implements Comparable<ChatPosition> {
  /// Creates a position. A null [pinRank] means "not pinned".
  const ChatPosition({required this.id, required this.order, this.pinRank});

  /// The chat's id; the last tie-break.
  final String id;

  /// Sort value of an unpinned chat: bigger is nearer the top. Usually the
  /// time of the last message or draft.
  final int order;

  /// Place among the pinned chats (smaller is higher), or null.
  final int? pinRank;

  /// Whether the chat is pinned.
  bool get isPinned => pinRank != null;

  /// Whether this chat is shown above [other].
  bool isAbove(ChatPosition other) => compareTo(other) < 0;

  /// Negative when this chat is shown above [other].
  @override
  int compareTo(ChatPosition other) {
    final rank = pinRank;
    final otherRank = other.pinRank;
    if (rank != null || otherRank != null) {
      if (otherRank == null) return -1;
      if (rank == null) return 1;
      if (rank != otherRank) return rank.compareTo(otherRank);
    }
    if (order != other.order) return other.order.compareTo(order);
    return other.id.compareTo(id);
  }

  @override
  bool operator ==(Object other) =>
      other is ChatPosition &&
      other.id == id &&
      other.order == order &&
      other.pinRank == pinRank;

  @override
  int get hashCode => Object.hash(id, order, pinRank);

  @override
  String toString() => isPinned
      ? 'ChatPosition($id, pinned $pinRank, $order)'
      : 'ChatPosition($id, $order)';
}
