import 'chat_list_id.dart';
import 'chat_position.dart';

/// How the package reads the app's chat class. Only [idOf] and [orderOf]
/// are required.
///
/// ```dart
/// class ChatAdapter extends ChatListAdapter<Chat> {
///   const ChatAdapter();
///   @override
///   String idOf(Chat chat) => chat.id;
///   @override
///   int orderOf(Chat chat) => chat.lastActivity.millisecondsSinceEpoch;
///   @override
///   int? pinRankOf(Chat chat) => chat.pinnedIndex;
/// }
/// ```
abstract class ChatListAdapter<C> {
  /// Const constructor for subclasses.
  const ChatListAdapter();

  /// An adapter made of functions, for when a subclass is too much.
  ///
  /// ```dart
  /// final adapter = ChatListAdapter<Chat>.from(
  ///   id: (chat) => chat.id,
  ///   order: (chat) => chat.lastActivity.millisecondsSinceEpoch,
  ///   list: (chat) => chat.archived ? ChatListId.archive : ChatListId.main,
  /// );
  /// ```
  const factory ChatListAdapter.from({
    required String Function(C chat) id,
    required int Function(C chat) order,
    ChatListId Function(C chat)? list,
    int? Function(C chat)? pinRank,
    bool Function(C chat)? isListed,
    int? Function(C chat)? revision,
    int Function(C chat)? unreadCount,
    bool Function(C chat)? isUnread,
    bool Function(C chat)? isMuted,
    bool Function(C a, C b)? equals,
  }) = _FunctionChatListAdapter<C>;

  /// The stable, unique id of [chat].
  String idOf(C chat);

  /// Sort value of [chat] while it is not pinned: bigger is nearer the
  /// top. Use the newest of the last message time, the draft time and the
  /// time the chat was created, so a chat without messages has a place too.
  int orderOf(C chat);

  /// The list [chat] belongs to: [ChatListId.main] or
  /// [ChatListId.archive].
  ChatListId listOf(C chat) => ChatListId.main;

  /// Place of [chat] among the pinned chats of its list (smaller is
  /// higher), or null when it is not pinned.
  int? pinRankOf(C chat) => null;

  /// Whether [chat] is shown at all. Return false for a chat the app knows
  /// but the user has left or hidden.
  bool isListed(C chat) => true;

  /// How new this copy of [chat] is, when the backend can tell: a version
  /// counter or the time of its last change. A copy with a smaller number
  /// than the one already known is dropped, so the same change delivered
  /// twice, or late over a second channel, does no harm. Null (the
  /// default): the copy that arrives last wins.
  int? revisionOf(C chat) => null;

  /// Unread messages in [chat], for `ChatFolderView.unread`.
  int unreadCountOf(C chat) => 0;

  /// Whether [chat] counts as unread. Override it when a chat can be
  /// unread without a number: marked by hand, or with a mention only.
  bool isUnread(C chat) => unreadCountOf(chat) > 0;

  /// Whether [chat] is muted now. Muted chats are counted apart.
  bool isMuted(C chat) => false;

  /// Whether [a] and [b] render the same. A row rebuilds only when this
  /// returns false.
  bool equals(C a, C b) => a == b;

  /// Where [chat] sorts in its list.
  ///
  /// ```dart
  /// final first = adapter.positionOf(a).isAbove(adapter.positionOf(b));
  /// ```
  ChatPosition positionOf(C chat) => ChatPosition(
        id: idOf(chat),
        order: orderOf(chat),
        pinRank: pinRankOf(chat),
      );
}

final class _FunctionChatListAdapter<C> extends ChatListAdapter<C> {
  const _FunctionChatListAdapter({
    required String Function(C chat) id,
    required int Function(C chat) order,
    ChatListId Function(C chat)? list,
    int? Function(C chat)? pinRank,
    bool Function(C chat)? isListed,
    int? Function(C chat)? revision,
    int Function(C chat)? unreadCount,
    bool Function(C chat)? isUnread,
    bool Function(C chat)? isMuted,
    bool Function(C a, C b)? equals,
  })  : _id = id,
        _order = order,
        _list = list,
        _pinRank = pinRank,
        _isListed = isListed,
        _revision = revision,
        _unreadCount = unreadCount,
        _isUnread = isUnread,
        _isMuted = isMuted,
        _equals = equals;

  final String Function(C chat) _id;
  final int Function(C chat) _order;
  final ChatListId Function(C chat)? _list;
  final int? Function(C chat)? _pinRank;
  final bool Function(C chat)? _isListed;
  final int? Function(C chat)? _revision;
  final int Function(C chat)? _unreadCount;
  final bool Function(C chat)? _isUnread;
  final bool Function(C chat)? _isMuted;
  final bool Function(C a, C b)? _equals;

  @override
  String idOf(C chat) => _id(chat);

  @override
  int orderOf(C chat) => _order(chat);

  @override
  ChatListId listOf(C chat) => _list?.call(chat) ?? ChatListId.main;

  @override
  int? pinRankOf(C chat) => _pinRank?.call(chat);

  @override
  bool isListed(C chat) => _isListed?.call(chat) ?? true;

  @override
  int? revisionOf(C chat) => _revision?.call(chat);

  @override
  int unreadCountOf(C chat) => _unreadCount?.call(chat) ?? 0;

  @override
  bool isUnread(C chat) => _isUnread?.call(chat) ?? unreadCountOf(chat) > 0;

  @override
  bool isMuted(C chat) => _isMuted?.call(chat) ?? false;

  @override
  bool equals(C a, C b) => _equals?.call(a, b) ?? a == b;
}
