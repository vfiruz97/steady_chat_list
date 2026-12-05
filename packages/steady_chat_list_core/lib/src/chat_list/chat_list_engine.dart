import 'dart:async';

import 'chat_folder_view.dart';
import 'chat_list_adapter.dart';
import 'chat_list_change.dart';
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

  /// Ids of the chats that changed since the views were last brought up
  /// to date.
  final Set<String> _touched = {};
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
          final id = adapter.idOf(chat);
          _chats[id] = chat;
          _touched.add(id);
        }
      case ChatPatched<C>(:final id, :final patch):
        final chat = _chats[id];
        if (chat == null) return;
        _chats[id] = patch(chat);
        _touched.add(id);
      case ChatsRemoved<C>(:final ids):
        for (final id in ids) {
          if (_chats.remove(id) != null) _touched.add(id);
        }
    }
    _commit();
  }

  /// Brings every view up to date with the chats in [_touched]. [paged]
  /// got a page: what it shows is worked out again from every chat.
  void _commit({_BaseList<C>? paged, bool reset = false}) {
    for (final list in _lists.values) {
      if (identical(list, paged)) {
        list._commit(_touched, full: true, reset: reset);
      } else {
        list._commit(_touched, full: false);
      }
    }
    _touched.clear();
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
      unawaited(list._changes.close());
    }
  }
}

/// A chat as a view shows it, with the place it had when it was put there.
final class _Row<C> {
  const _Row(this.position, this.chat);

  final ChatPosition position;
  final C chat;

  String get id => position.id;
}

/// The index of the first row that is not above [position]: where a row
/// with that position is, or belongs.
int _lowerBound<C>(List<_Row<C>> rows, ChatPosition position) {
  var low = 0;
  var high = rows.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (rows[middle].position.isAbove(position)) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low;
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
  final StreamController<ChatListChange<C>> _changes =
      StreamController<ChatListChange<C>>.broadcast();

  /// The rows shown, top first, and the same rows by chat id.
  List<_Row<C>> _rows = [];
  Map<String, _Row<C>> _shown = {};
  List<C> _chats = List<C>.unmodifiable(const <Never>[]);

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

  @override
  int? totalCount;

  @override
  ChatListLoadState get loadState => _state;

  @override
  Stream<ChatListLoadState> get loadStates => _states.stream;

  @override
  List<C> get chats => _chats;

  @override
  Stream<ChatListChange<C>> get changes => _changes.stream;

  /// The row [id] has in this view now, or null when it is not shown.
  _Row<C>? _rowOf(String id) {
    final chat = _engine._chats[id];
    if (chat == null) return null;
    final adapter = _engine.adapter;
    if (adapter.listOf(chat) != this.id || !adapter.isListed(chat)) return null;
    final position = adapter.positionOf(chat);
    final frontier = _frontier;
    final visible = position.isPinned ||
        _complete ||
        (frontier != null && !frontier.isAbove(position));
    return visible ? _Row<C>(position, chat) : null;
  }

  /// Works out the rows again and reports the steps from the old rows.
  ///
  /// Without [full] only the chats in [touched] can have changed. With it
  /// (a page arrived) every chat is looked at, because the frontier or the
  /// end of the list moved; chats outside [touched] still kept their
  /// place, so they never move, they only appear or leave.
  void _commit(Set<String> touched, {required bool full, bool reset = false}) {
    final previous = _rows;
    final removed = <_Row<C>>[];
    final inserted = <_Row<C>>[];
    final kept = <(_Row<C>, _Row<C>)>[]; // touched and still shown
    List<_Row<C>>? next;
    if (full) {
      final rows = <_Row<C>>[];
      final shown = <String, _Row<C>>{};
      for (final id in _engine._chats.keys) {
        final row = _rowOf(id);
        if (row == null) continue;
        rows.add(row);
        shown[id] = row;
        final old = _shown[id];
        if (old == null) {
          inserted.add(row);
        } else if (touched.contains(id)) {
          kept.add((old, row));
        }
      }
      for (final old in previous) {
        if (!shown.containsKey(old.id)) removed.add(old);
      }
      rows.sort((a, b) => a.position.compareTo(b.position));
      next = rows;
      _shown = shown;
    } else {
      for (final id in touched) {
        final old = _shown[id];
        final row = _rowOf(id);
        if (old == null && row == null) continue;
        next ??= List<_Row<C>>.of(previous);
        if (old != null) next.removeAt(_lowerBound(next, old.position));
        if (row == null) {
          _shown.remove(id);
          removed.add(old!);
          continue;
        }
        next.insert(_lowerBound(next, row.position), row);
        _shown[id] = row;
        if (old == null) {
          inserted.add(row);
        } else {
          kept.add((old, row));
        }
      }
      if (next == null) return;
    }
    _rows = next;
    if (reset) {
      if (previous.isEmpty && next.isEmpty) return;
      _emit(ChatListChange<C>(chats: _snapshot(next), isReset: true));
      return;
    }
    final ops = _steps(previous, next, removed, inserted, kept);
    if (ops.isEmpty) return;
    _emit(ChatListChange<C>(chats: _snapshot(next), ops: ops));
  }

  List<C> _snapshot(List<_Row<C>> rows) =>
      _chats = List<C>.unmodifiable([for (final row in rows) row.chat]);

  void _emit(ChatListChange<C> change) {
    if (!_changes.isClosed) _changes.add(change);
  }

  /// The steps from [previous] to [next]. Every index counts in the list
  /// as it is after the steps before it.
  List<ChatRowOp<C>> _steps(
    List<_Row<C>> previous,
    List<_Row<C>> next,
    List<_Row<C>> removed,
    List<_Row<C>> inserted,
    List<(_Row<C>, _Row<C>)> kept,
  ) {
    final ops = <ChatRowOp<C>>[];

    // Removals, from the bottom up, so the indexes above stay valid.
    final removals = [
      for (final row in removed) (_lowerBound(previous, row.position), row),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    for (final (index, row) in removals) {
      ops.add(ChatRowRemoved<C>(index, row.chat));
    }

    // Moves. Only a chat whose position changed can have moved: the others
    // kept their order among themselves. Each mover is taken out and put
    // back where it belongs among the rows that are settled (the others
    // and the movers already done), so it takes one step at most, and
    // none when it is still between the same neighbours.
    final movers = [
      for (final pair in kept)
        if (pair.$1.position != pair.$2.position) pair,
    ]..sort((a, b) => a.$2.position.compareTo(b.$2.position));
    if (movers.isNotEmpty) {
      final rows = List<_Row<C>>.of(previous);
      for (final (index, _) in removals) {
        rows.removeAt(index);
      }
      final pending = {for (final (_, row) in movers) row.id};
      var first = true;
      for (final (old, row) in movers) {
        // Until the first move the rows are still in their old order.
        final from = first
            ? _lowerBound(rows, old.position)
            : rows.indexWhere((other) => other.id == row.id);
        first = false;
        rows.removeAt(from);
        pending.remove(row.id);
        int to;
        if (pending.isEmpty) {
          to = _lowerBound(rows, row.position);
        } else {
          to = 0;
          for (var i = 0; i < rows.length; i++) {
            final other = rows[i];
            if (pending.contains(other.id)) continue;
            if (!other.position.isAbove(row.position)) break;
            to = i + 1;
          }
        }
        rows.insert(to, row);
        if (to != from) ops.add(ChatRowMoved<C>(from, to, row.chat));
      }
    }

    // Insertions, from the top down: everything above is in place by then.
    final insertions = [
      for (final row in inserted) (_lowerBound(next, row.position), row),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (index, row) in insertions) {
      ops.add(ChatRowInserted<C>(index, row.chat));
    }

    // Updates, with the final indexes.
    final adapter = _engine.adapter;
    final updates = [
      for (final (old, row) in kept)
        if (!adapter.equals(old.chat, row.chat))
          ChatRowUpdated<C>(
            _lowerBound(next, row.position),
            row.chat,
            old.chat,
          ),
    ]..sort((a, b) => a.index.compareTo(b.index));
    ops.addAll(updates);
    return ops;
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
    final touched = _engine._touched;
    final ids = <String>{};
    var frontier = _frontier;
    for (final chat in page.chats) {
      final chatId = adapter.idOf(chat);
      ids.add(chatId);
      chats[chatId] = chat;
      touched.add(chatId);
      if (adapter.listOf(chat) != id || !adapter.isListed(chat)) continue;
      final position = adapter.positionOf(chat);
      if (position.isPinned) continue;
      if (frontier == null || frontier.isAbove(position)) frontier = position;
    }
    final first = !_started;
    if (first) {
      // The first page replaces what was known of this list.
      chats.removeWhere((chatId, chat) {
        if (adapter.listOf(chat) != id || ids.contains(chatId)) return false;
        touched.add(chatId);
        return true;
      });
    }
    _frontier = frontier;
    _cursor = page.nextCursor;
    _started = true;
    _complete = page.nextCursor == null || page.chats.isEmpty;
    totalCount = page.totalCount ?? totalCount;
    _engine._commit(paged: this, reset: first);
  }
}
