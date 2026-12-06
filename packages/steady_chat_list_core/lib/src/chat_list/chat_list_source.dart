import 'dart:async';

import 'package:meta/meta.dart';

import 'chat_list_id.dart';
import 'chat_list_update.dart';

/// Why the engine asks for a page: read it from [ChatsPageRequest.reason]
/// when the source treats the requests differently.
///
/// ```dart
/// // An error of a refresh in the background is not shown to the user.
/// final quiet = request.reason == ChatsPageReason.refresh;
/// ```
enum ChatsPageReason {
  /// The next page the list needs: the first one, or the one after the
  /// last loaded ([ChatsPageRequest.cursor] tells which).
  page,

  /// The first page again, to merge into what is loaded: `refresh()`.
  refresh,

  /// The first page again, in place of what is loaded: `reload()`, or an
  /// update that said the list is out of sync.
  reload,
}

/// One page request sent to a [ChatListSource].
///
/// ```dart
/// const first = ChatsPageRequest(list: ChatListId.main, limit: 100);
/// assert(first.cursor == null);
/// ```
@immutable
final class ChatsPageRequest {
  /// Creates a request. A null [cursor] asks for the top of the list.
  const ChatsPageRequest({
    required this.list,
    required this.limit,
    this.cursor,
    this.reason = ChatsPageReason.page,
    this.retry = 0,
  });

  /// The list to read: [ChatListId.main] or [ChatListId.archive].
  final ChatListId list;

  /// Maximum number of chats.
  final int limit;

  /// The [ChatsPage.nextCursor] of the page before this one, untouched;
  /// null for the first page.
  final Object? cursor;

  /// Why the page is asked for. A source that asks the same way every
  /// time can ignore it.
  final ChatsPageReason reason;

  /// How many requests of this list failed in a row before this one: 0
  /// unless the request follows a failure. A source that reports its own
  /// errors can report only the first of them.
  ///
  /// ```dart
  /// if (request.retry == 0) showError(error);
  /// ```
  final int retry;

  @override
  String toString() {
    final why = reason == ChatsPageReason.page ? '' : ', ${reason.name}';
    final again = retry == 0 ? '' : ', retry: $retry';
    return 'ChatsPageRequest(${list.value}, limit: $limit, cursor: $cursor'
        '$why$again)';
  }
}

/// One page of chats returned by a [ChatListSource].
///
/// ```dart
/// return ChatsPage(
///   chats: rows.map(Chat.fromJson).toList(),
///   nextCursor: response.next, // null on the last page
/// );
/// ```
@immutable
final class ChatsPage<C> {
  /// Creates a page. [chats] may be in any order.
  const ChatsPage({required this.chats, this.nextCursor, this.totalCount});

  /// The chats of the page, in any order.
  final List<C> chats;

  /// What the source needs to load the page after this one: a token, an
  /// offset, the last chat. It comes back as [ChatsPageRequest.cursor].
  /// Null means this is the last page.
  final Object? nextCursor;

  /// Number of chats in the whole list, when the server tells. Shown to
  /// the app; it is not used to decide where the list ends.
  final int? totalCount;
}

/// The app's backend, seen by the chat list. Works over REST, WebSocket,
/// GraphQL, Firebase, Supabase, Matrix…
///
/// ```dart
/// class MyChats implements ChatListSource<Chat> {
///   @override
///   Future<ChatsPage<Chat>> fetchPage(ChatsPageRequest request) async {
///     final r = await api.chats(
///         list: request.list.value,
///         after: request.cursor as String?,
///         limit: request.limit);
///     return ChatsPage(chats: r.chats, nextCursor: r.next);
///   }
///   @override
///   Stream<ChatListUpdate<Chat>> get updates => socket.chatUpdates;
///   @override
///   Future<List<Chat>?> fetchChats(List<String> ids) => api.chatsById(ids);
/// }
/// ```
abstract interface class ChatListSource<C> {
  /// A source made of functions. Only [fetchPage] is required: without
  /// [updates] nothing arrives by itself, and without [fetchChats] the
  /// source answers null.
  ///
  /// ```dart
  /// final source = ChatListSource<Chat>.simple(
  ///   fetchPage: (request) async {
  ///     final r = await api.chats(after: request.cursor, limit: request.limit);
  ///     return ChatsPage(chats: r.chats, nextCursor: r.next);
  ///   },
  /// );
  /// ```
  const factory ChatListSource.simple({
    required Future<ChatsPage<C>> Function(ChatsPageRequest request) fetchPage,
    Stream<ChatListUpdate<C>>? updates,
    Future<List<C>?> Function(List<String> ids)? fetchChats,
  }) = _SimpleChatListSource<C>;

  /// Loads one page, top of the list first. Throw when the request fails:
  /// the list keeps its rows and offers a retry.
  Future<ChatsPage<C>> fetchPage(ChatsPageRequest request);

  /// Live changes, in the order they happened. May be `Stream.empty()`
  /// when the app pushes changes itself.
  Stream<ChatListUpdate<C>> get updates;

  /// The current state of the chats with [ids]; chats that no longer exist
  /// are left out. Return null when the backend can't load single chats.
  Future<List<C>?> fetchChats(List<String> ids);
}

final class _SimpleChatListSource<C> implements ChatListSource<C> {
  const _SimpleChatListSource({
    required Future<ChatsPage<C>> Function(ChatsPageRequest request) fetchPage,
    Stream<ChatListUpdate<C>>? updates,
    Future<List<C>?> Function(List<String> ids)? fetchChats,
  })  : _fetchPage = fetchPage,
        _updates = updates,
        _fetchChats = fetchChats;

  final Future<ChatsPage<C>> Function(ChatsPageRequest request) _fetchPage;
  final Stream<ChatListUpdate<C>>? _updates;
  final Future<List<C>?> Function(List<String> ids)? _fetchChats;

  @override
  Future<ChatsPage<C>> fetchPage(ChatsPageRequest request) =>
      _fetchPage(request);

  @override
  Stream<ChatListUpdate<C>> get updates =>
      _updates ?? Stream<ChatListUpdate<C>>.empty();

  @override
  Future<List<C>?> fetchChats(List<String> ids) =>
      _fetchChats?.call(ids) ?? Future<List<C>?>.value();
}
