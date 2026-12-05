import 'dart:async';

import 'chat_folder_view.dart';
import 'chat_list_adapter.dart';
import 'chat_list_config.dart';
import 'chat_list_id.dart';
import 'chat_list_source.dart';
import 'chat_list_update.dart';
import 'chat_position.dart';

/// Owns the chats of an app: loads them page by page, keeps them sorted
/// and hands out one [ChatFolderView] per list. One per app, passed in,
/// never global.
///
/// ```dart
/// final engine = ChatListEngine<Chat>(
///   source: MyChats(api, socket),
///   adapter: const ChatAdapter(),
/// );
/// engine.start();
/// final main = engine.view(ChatListId.main);
/// ```
final class ChatListEngine<C> {
  /// Creates an engine. [onError] receives every failed page request.
  ChatListEngine({
    required this.source,
    required this.adapter,
    this.config = const ChatListConfig(),
    this.onError,
  });

  /// The app's backend.
  final ChatListSource<C> source;

  /// Reads ids and sort values from the app's chat class.
  final ChatListAdapter<C> adapter;

  /// Tunable numbers.
  final ChatListConfig config;

  /// Receives the errors of failed page requests.
  final void Function(Object error, StackTrace stackTrace)? onError;

  final Map<String, C> _chats = {};
  final Map<ChatListId, _BaseList<C>> _lists = {};
  final Set<_Wait> _waits = {};
  bool _disposed = false;

  /// Whether [dispose] was called.
  bool get isDisposed => _disposed;

  /// The chat with [id] as the engine knows it, or null.
  ///
  /// ```dart
  /// final title = engine.chat('42')?.title;
  /// ```
  C? chat(String id) => _chats[id];

  /// The view of [list]. The same object for the same list.
  ///
  /// ```dart
  /// final archive = engine.view(ChatListId.archive);
  /// ```
  ChatFolderView<C> view(ChatListId list) => _base(list);

  _BaseList<C> _base(ChatListId list) =>
      _lists[list] ??= _BaseList<C>(this, list);

  /// Loads the first page of the main list. A failed request is retried
  /// after a growing wait until it loads, so the future completes when the
  /// page has arrived (or the engine is disposed) and never fails. Don't
  /// hold the first frame for it.
  ///
  /// ```dart
  /// engine.start(); // in initState
  /// ```
  Future<void> start() => _base(ChatListId.main)._start();

  /// Applies a change the app has itself: a chat it just changed, or an
  /// update from a channel the source does not cover.
  ///
  /// ```dart
  /// engine.apply(ChatPatched<Chat>('42', (chat) => chat.copyWith(unread: 0)));
  /// ```
  void apply(ChatListUpdate<C> update) {
    if (_disposed) return;
    switch (update) {
      case ChatsUpserted<C>(:final chats):
        for (final chat in chats) {
          _chats[adapter.idOf(chat)] = chat;
        }
      case ChatPatched<C>(:final id, :final patch):
        final chat = _chats[id];
        if (chat == null) return;
        _chats[id] = patch(chat);
      case ChatsRemoved<C>(:final ids):
        ids.forEach(_chats.remove);
    }
    _changed();
  }

  void _changed() {
    for (final list in _lists.values) {
      list._rows = null;
    }
  }

  /// Completes after [duration], or at once when the engine is disposed.
  Future<void> _wait(Duration duration) {
    final wait = _Wait();
    wait.timer = Timer(duration, () {
      _waits.remove(wait);
      wait.done.complete();
    });
    _waits.add(wait);
    return wait.done.future;
  }

  /// Stops every load and retry. Results that arrive later are dropped and
  /// nothing is reported any more.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final wait in _waits) {
      wait.timer.cancel();
      wait.done.complete();
    }
    _waits.clear();
    for (final list in _lists.values) {
      unawaited(list._states.close());
    }
  }
}

final class _Wait {
  final Completer<void> done = Completer<void>();
  late final Timer timer;
}

/// A list the source pages: the main list, the archive.
final class _BaseList<C> implements ChatFolderView<C> {
  _BaseList(this._engine, this.id);

  final ChatListEngine<C> _engine;

  @override
  final ChatListId id;

  final StreamController<ChatListLoadState> _states =
      StreamController<ChatListLoadState>.broadcast();

  Object? _cursor;
  bool _started = false;
  bool _complete = false;
  bool _loading = false;
  Object? _error;
  ChatListLoadState _state = const ChatListLoadState();

  /// The lowest place a page has reached. While pages remain, an unpinned
  /// chat below it is not shown: the chats between are not loaded yet.
  ChatPosition? _frontier;

  Future<bool>? _flight;
  Future<void>? _starting;
  Future<void>? _loadingAll;
  List<C>? _rows;

  @override
  int? totalCount;

  @override
  ChatListLoadState get loadState => _state;

  @override
  Stream<ChatListLoadState> get loadStates => _states.stream;

  @override
  List<C> get chats => _rows ??= _sorted();

  List<C> _sorted() {
    final adapter = _engine.adapter;
    final frontier = _frontier;
    final shown = <(ChatPosition, C)>[];
    for (final chat in _engine._chats.values) {
      if (adapter.listOf(chat) != id || !adapter.isListed(chat)) continue;
      final position = adapter.positionOf(chat);
      final visible = position.isPinned ||
          _complete ||
          (frontier != null && !frontier.isAbove(position));
      if (visible) shown.add((position, chat));
    }
    shown.sort((a, b) => a.$1.compareTo(b.$1));
    return List<C>.unmodifiable([for (final (_, chat) in shown) chat]);
  }

  void _publish() {
    final next = ChatListLoadState(
      hasStarted: _started,
      isLoading: _loading,
      isComplete: _complete,
      error: _error,
    );
    if (next == _state) return;
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }

  @override
  Future<void> loadMore() async {
    await _loadOnce();
  }

  @override
  Future<void> loadAll() =>
      _loadingAll ??= _loadUntil(() => _complete).whenComplete(() {
        _loadingAll = null;
      });

  Future<void> _start() =>
      _starting ??= _loadUntil(() => _started).whenComplete(() {
        _starting = null;
      });

  /// Loads pages until [done], waiting longer after every failure.
  Future<void> _loadUntil(bool Function() done) async {
    var failures = 0;
    while (!_engine._disposed && !done()) {
      if (await _loadOnce()) {
        failures = 0;
      } else if (!_engine._disposed && !done()) {
        await _engine._wait(_engine.config.retryDelay(failures++));
      }
    }
  }

  /// One attempt at the next page. True when it was applied (or nothing
  /// was left to load).
  Future<bool> _loadOnce() {
    if (_engine._disposed) return Future<bool>.value(false);
    if (_complete) return Future<bool>.value(true);
    return _flight ??= _fetch();
  }

  Future<bool> _fetch() async {
    final request = ChatsPageRequest(
      list: id,
      limit: _engine.config.pageSize,
      cursor: _cursor,
    );
    _loading = true;
    _error = null;
    _publish();
    try {
      // A source that throws before it returns a future fails the same way.
      final page = await Future<ChatsPage<C>>.sync(
        () => _engine.source.fetchPage(request),
      );
      if (_engine._disposed) return false;
      _apply(page);
      return true;
    } catch (error, stackTrace) {
      if (_engine._disposed) return false;
      _error = error;
      _engine.onError?.call(error, stackTrace);
      return false;
    } finally {
      _flight = null;
      _loading = false;
      if (!_engine._disposed) _publish();
    }
  }

  void _apply(ChatsPage<C> page) {
    final adapter = _engine.adapter;
    final chats = _engine._chats;
    final ids = <String>{};
    var frontier = _frontier;
    for (final chat in page.chats) {
      final chatId = adapter.idOf(chat);
      ids.add(chatId);
      chats[chatId] = chat;
      if (adapter.listOf(chat) != id || !adapter.isListed(chat)) continue;
      final position = adapter.positionOf(chat);
      if (position.isPinned) continue;
      if (frontier == null || frontier.isAbove(position)) frontier = position;
    }
    if (!_started) {
      // The first page replaces what was known of this list.
      chats.removeWhere(
        (chatId, chat) => adapter.listOf(chat) == id && !ids.contains(chatId),
      );
    }
    _frontier = frontier;
    _cursor = page.nextCursor;
    _started = true;
    _complete = page.nextCursor == null || page.chats.isEmpty;
    totalCount = page.totalCount ?? totalCount;
    _engine._changed();
  }
}
