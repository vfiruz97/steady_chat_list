import 'dart:async';

import 'package:steady_chat_list_core/chat_list.dart';

/// Minimal app chat used by the tests.
class Chat {
  const Chat(
    this.id,
    this.order, {
    this.pin,
    this.archived = false,
    this.left = false,
    this.rev = 0,
    this.serverOrder,
  });

  final String id;

  /// What the client sorts by (last message or draft).
  final int order;
  final int? pin;
  final bool archived;
  final bool left;
  final int rev;

  /// What the server sorts by when it differs from [order]: a server does
  /// not count a draft.
  final int? serverOrder;

  Chat copyWith({int? order, int? rev, bool? archived, bool? left}) => Chat(
        id,
        order ?? this.order,
        pin: pin,
        archived: archived ?? this.archived,
        left: left ?? this.left,
        rev: rev ?? this.rev,
        serverOrder: serverOrder,
      );

  @override
  String toString() => 'Chat($id, $order)';
}

class ChatAdapter extends ChatListAdapter<Chat> {
  const ChatAdapter();

  @override
  String idOf(Chat chat) => chat.id;

  @override
  int orderOf(Chat chat) => chat.order;

  @override
  ChatListId listOf(Chat chat) =>
      chat.archived ? ChatListId.archive : ChatListId.main;

  @override
  int? pinRankOf(Chat chat) => chat.pin;

  @override
  bool isListed(Chat chat) => !chat.left;

  @override
  bool equals(Chat a, Chat b) =>
      a.rev == b.rev && a.order == b.order && a.pin == b.pin;
}

/// Chats `c1`..`c[count]`; a bigger number is newer, so `c[count]` is the
/// top of the list.
List<Chat> chatsNamed(int count, {bool archived = false}) => [
      for (var i = 1; i <= count; i++)
        Chat('${archived ? 'a' : 'c'}$i', i * 10, archived: archived),
    ];

List<String> ids(Iterable<Chat> chats) => [for (final chat in chats) chat.id];

/// A scripted server: it keeps the chats, serves keyset pages in its own
/// order and can fail or hold requests.
class FakeChats implements ChatListSource<Chat> {
  FakeChats([Iterable<Chat> chats = const []]) {
    chats.forEach(put);
  }

  static const adapter = ChatAdapter();

  final Map<String, Chat> chats = {};
  final List<ChatsPageRequest> requests = [];

  /// This many of the next requests fail.
  int failNext = 0;

  /// Requests with these numbers fail (1 is the first request).
  Set<int> failRequests = {};

  /// While set, requests wait for it.
  Completer<void>? gate;

  /// Every page claims there is another one.
  bool alwaysCursor = false;

  /// The total the server reports, if any.
  int? total;

  /// Rows added to the next page as they are (a chat of another list).
  List<Chat> strays = [];

  bool canFetchChats = true;
  final List<List<String>> chatRequests = [];

  final StreamController<ChatListUpdate<Chat>> pushed =
      StreamController<ChatListUpdate<Chat>>.broadcast();

  void put(Chat chat) => chats[chat.id] = chat;

  ChatPosition _serverPosition(Chat chat) => ChatPosition(
        id: chat.id,
        order: chat.serverOrder ?? chat.order,
        pinRank: chat.pin,
      );

  @override
  Future<ChatsPage<Chat>> fetchPage(ChatsPageRequest request) async {
    requests.add(request);
    await gate?.future;
    if (failRequests.contains(requests.length)) throw StateError('offline');
    if (failNext > 0) {
      failNext--;
      throw StateError('offline');
    }
    final after = request.cursor as ChatPosition?;
    final rows = [
      for (final chat in chats.values)
        if (adapter.listOf(chat) == request.list && !chat.left) chat,
    ]..sort((a, b) => _serverPosition(a).compareTo(_serverPosition(b)));
    final rest = [
      for (final chat in rows)
        if (after == null || after.isAbove(_serverPosition(chat))) chat,
    ];
    final page = rest.take(request.limit).toList();
    final more = rest.length > page.length;
    final extra = strays;
    strays = [];
    return ChatsPage(
      chats: [...page, ...extra],
      nextCursor: more || alwaysCursor
          ? (page.isEmpty ? after : _serverPosition(page.last))
          : null,
      totalCount: total,
    );
  }

  @override
  Stream<ChatListUpdate<Chat>> get updates => pushed.stream;

  @override
  Future<List<Chat>?> fetchChats(List<String> ids) async {
    chatRequests.add(ids);
    if (!canFetchChats) return null;
    return [
      for (final id in ids)
        if (chats[id] != null) chats[id]!,
    ];
  }
}

ChatListEngine<Chat> engineFor(
  FakeChats server, {
  int pageSize = 3,
  List<Object>? errors,
}) =>
    ChatListEngine<Chat>(
      source: server,
      adapter: FakeChats.adapter,
      config: ChatListConfig(pageSize: pageSize),
      onError: errors == null ? null : (error, stackTrace) => errors.add(error),
    );
