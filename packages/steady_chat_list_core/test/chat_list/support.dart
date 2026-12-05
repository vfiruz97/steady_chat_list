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
    this.version,
    this.read = 0,
    this.muted = false,
    this.unread = 0,
    this.marked = false,
    this.work = false,
    this.workPin,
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

  /// How new this copy is, when the backend tells.
  final int? version;

  /// Read position.
  final int read;
  final bool muted;

  /// Unread messages, and "marked as unread" by hand.
  final int unread;
  final bool marked;

  /// In the "work" folder of the tests, and its pin there.
  final bool work;
  final int? workPin;

  Chat copyWith({
    int? order,
    int? rev,
    bool? archived,
    bool? left,
    int? version,
    int? read,
    bool? muted,
    int? unread,
    bool? work,
  }) =>
      Chat(
        id,
        order ?? this.order,
        pin: pin,
        archived: archived ?? this.archived,
        left: left ?? this.left,
        rev: rev ?? this.rev,
        serverOrder: serverOrder,
        version: version ?? this.version,
        read: read ?? this.read,
        muted: muted ?? this.muted,
        unread: unread ?? this.unread,
        marked: marked,
        work: work ?? this.work,
        workPin: workPin,
      );

  @override
  String toString() => 'Chat($id, $order, rev $rev)';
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
  int? revisionOf(Chat chat) => chat.version;

  @override
  bool equals(Chat a, Chat b) =>
      a.rev == b.rev &&
      a.order == b.order &&
      a.pin == b.pin &&
      a.read == b.read &&
      a.muted == b.muted &&
      a.unread == b.unread;

  @override
  int unreadCountOf(Chat chat) => chat.unread;

  @override
  bool isUnread(Chat chat) => chat.unread > 0 || chat.marked;

  @override
  bool isMuted(Chat chat) => chat.muted;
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
  bool failFetchChats = false;

  /// While set, chat requests wait for it.
  Completer<void>? chatGate;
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
    await chatGate?.future;
    if (failFetchChats) throw StateError('offline');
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
  ChatMerge<Chat>? merge,
  Duration batchWindow = Duration.zero,
  ChatListStore<Chat>? store,
  ChatListConfig? config,
  DateTime Function()? clock,
}) =>
    ChatListEngine<Chat>(
      source: server,
      adapter: FakeChats.adapter,
      merge: merge,
      store: store,
      clock: clock,
      config: config ??
          ChatListConfig(pageSize: pageSize, batchWindow: batchWindow),
      onError: errors == null ? null : (error, stackTrace) => errors.add(error),
    );

/// Lets the stream events that are waiting be delivered.
Future<void> pump() => Future<void>.delayed(Duration.zero);

/// Listens to a view and replays every step on its own list, the way a
/// list widget would.
class Recorder {
  Recorder(this.view) : mirror = List<Chat>.of(view.chats) {
    _subscription = view.changes.listen((change) {
      changes.add(change);
      if (change.isReset) {
        mirror = List<Chat>.of(change.chats);
        return;
      }
      for (final op in change.ops) {
        switch (op) {
          case ChatRowInserted<Chat>(:final index, :final chat):
            mirror.insert(index, chat);
          case ChatRowRemoved<Chat>(:final index, :final chat):
            final gone = mirror.removeAt(index);
            if (gone.id != chat.id) mistakes.add('removed ${gone.id}: $op');
          case ChatRowMoved<Chat>(:final from, :final to, :final chat):
            final moved = mirror.removeAt(from);
            if (moved.id != chat.id) mistakes.add('moved ${moved.id}: $op');
            mirror.insert(to, chat);
          case ChatRowUpdated<Chat>(:final index, :final chat, :final previous):
            if (mirror[index].id != chat.id || previous.id != chat.id) {
              mistakes.add('updated ${mirror[index].id}: $op');
            }
            mirror[index] = chat;
        }
      }
      if (ids(mirror).join(',') != ids(change.chats).join(',')) {
        mistakes.add('steps gave ${ids(mirror)}, not ${ids(change.chats)}');
      }
    });
  }

  final ChatFolderView<Chat> view;
  final List<ChatListChange<Chat>> changes = [];

  /// What went wrong while replaying; must stay empty.
  final List<String> mistakes = [];
  List<Chat> mirror;
  late final StreamSubscription<ChatListChange<Chat>> _subscription;

  /// The steps of the last change, as text.
  List<String> get lastOps => [for (final op in changes.last.ops) '$op'];

  Future<void> cancel() => _subscription.cancel();
}
