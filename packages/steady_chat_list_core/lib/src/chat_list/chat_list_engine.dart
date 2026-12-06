import 'dart:async';
import 'dart:typed_data';

import 'chat_folder_view.dart';
import 'chat_list_adapter.dart';
import 'chat_list_change.dart';
import 'chat_list_config.dart';
import 'chat_list_folder.dart';
import 'chat_list_id.dart';
import 'chat_list_source.dart';
import 'chat_list_store.dart';
import 'chat_list_update.dart';
import 'chat_location.dart';
import 'chat_position.dart';

/// Combines the chat the engine has with the copy that just arrived, for
/// backends whose copies are not complete or not in order.
///
/// ```dart
/// merge: (current, incoming) => incoming.copyWith(
///   // A read position never goes back.
///   readUpTo: max(current.readUpTo, incoming.readUpTo),
/// ),
/// ```
typedef ChatMerge<C> = C Function(C current, C incoming);

/// A stream of updates the engine listens to, returned by
/// `ChatListEngine.addSource`.
///
/// ```dart
/// final push = engine.addSource(pushMessages.map(toUpdate), name: 'push');
/// await push.cancel();
/// ```
final class ChatUpdateSource {
  ChatUpdateSource._(this.name);

  /// The name given to `addSource`, for logs.
  final String? name;

  StreamSubscription<Object?>? _subscription;

  /// Whether the engine still listens: not cancelled, not ended, and the
  /// engine is not disposed.
  bool get isActive => _subscription != null;

  /// Stops listening. What the stream already delivered stays.
  Future<void> cancel() async {
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
  }
}

/// A change the app made before the server confirmed it, returned by
/// `ChatListEngine.update`.
///
/// ```dart
/// final change = engine.update('42', (chat) => chat.copyWith(unread: 0));
/// try {
///   await api.markRead('42');
///   change.commit();
/// } catch (_) {
///   change.rollback();
/// }
/// ```
final class ChatMutation<C> {
  ChatMutation._(this._engine, this.id, this._patch);

  final ChatListEngine<C> _engine;

  /// Id of the changed chat.
  final String id;

  final C Function(C chat) _patch;
  bool _pending = true;

  /// Whether the change still waits for [commit] or [rollback]. While it
  /// does, it is applied again on top of every copy the server sends.
  bool get isPending => _pending;

  /// The server accepted the change: it stays, until the server sends the
  /// chat again.
  void commit() => _engine._settle(this, keep: true);

  /// The change failed: the chat shows what the server last sent, with the
  /// other pending changes still applied.
  void rollback() => _engine._settle(this, keep: false);
}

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
  /// Creates an engine.
  ///
  /// [merge] combines the stored and the incoming copy of a chat (default:
  /// the incoming one wins). [onError] receives failed requests, errors of
  /// update streams and updates that could not be applied.
  ChatListEngine({
    required this.source,
    required this.adapter,
    this.config = const ChatListConfig(),
    this.merge,
    this.store,
    this.onError,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// The app's backend.
  final ChatListSource<C> source;

  /// Reads ids and sort values from the app's chat class.
  final ChatListAdapter<C> adapter;

  /// Tunable numbers.
  final ChatListConfig config;

  /// Combines the stored and the incoming copy of a chat.
  final ChatMerge<C>? merge;

  /// Where the top of the lists is kept between launches, so the list
  /// shows at once on the next one. Null: nothing is kept.
  final ChatListStore<C>? store;

  final DateTime Function() _clock;
  bool _restoring = false;
  bool _unsaved = false;
  Timer? _saveTimer;

  /// Receives failed requests, errors of update streams and updates that
  /// could not be applied.
  final void Function(Object error, StackTrace stackTrace)? onError;

  /// Every known chat as it is shown: what the server sent, with the
  /// pending local changes applied.
  final Map<String, C> _chats = {};

  /// What the server sent, for the chats that have pending local changes.
  final Map<String, C> _server = {};
  final Map<String, List<ChatMutation<C>>> _mutations = {};

  final Map<ChatListId, _BaseList<C>> _lists = {};
  final Map<ChatListId, _FolderList<C>> _folders = {};
  final Map<String, Set<StreamController<C?>>> _watchers = {};
  final Set<ChatUpdateSource> _sources = {};
  final Set<_Wait> _waits = {};
  ChatUpdateSource? _sourceUpdates;

  /// Ids of the chats that changed since the views were last brought up
  /// to date.
  final Set<String> _touched = {};
  bool _flushScheduled = false;
  Timer? _window;

  /// Unknown chats an update asked for: waiting to be requested, and
  /// requested.
  final Set<String> _unknown = {};
  final Set<String> _wanted = {};

  /// Unknown chats the source could not load one by one, and a refresh
  /// was started for.
  final Set<String> _missing = {};
  bool _disposed = false;

  /// Whether [dispose] was called.
  bool get isDisposed => _disposed;

  /// The chat with [id] as the engine knows it, or null.
  ///
  /// ```dart
  /// final title = engine.chat('42')?.title;
  /// ```
  C? chat(String id) => _chats[id];

  /// The chat with [id] now and after every change. A new listener gets
  /// the current chat first (null when it is not known); then one event
  /// per change that the adapter's `equals` does not call equal, and null
  /// when the chat is removed. Each call returns a stream for one
  /// listener.
  ///
  /// ```dart
  /// engine.watch(chat.id).listen((chat) => setState(() => _chat = chat));
  /// ```
  Stream<C?> watch(String id) {
    late final StreamController<C?> controller;
    controller = StreamController<C?>(
      onListen: () {
        if (_disposed) {
          unawaited(controller.close());
          return;
        }
        controller.add(_chats[id]);
        (_watchers[id] ??= {}).add(controller);
      },
      onCancel: () {
        final watchers = _watchers[id];
        if (watchers == null) return;
        watchers.remove(controller);
        if (watchers.isEmpty) _watchers.remove(id);
      },
    );
    return controller.stream;
  }

  /// The view of [list]. The same object for the same list.
  ///
  /// ```dart
  /// final archive = engine.view(ChatListId.archive);
  /// ```
  ChatFolderView<C> view(ChatListId list) => _folders[list] ?? _base(list);

  /// Adds a list the app makes up from loaded chats (a folder tab, an
  /// "Unread" filter) and returns its view; with the id of a folder that
  /// exists, changes that folder and its rows. `view(folder.id)` returns
  /// the same view afterwards.
  ///
  /// The folder shows its chats as far down as the lists it draws from
  /// are loaded, and its `loadMore()` loads their next pages.
  ///
  /// ```dart
  /// final unread = engine.addFolder(
  ///   ChatListFolder<Chat>(
  ///     id: const ChatListId('unread'),
  ///     contains: (chat) => chat.unread > 0,
  ///   ),
  /// );
  /// ```
  ChatFolderView<C> addFolder(ChatListFolder<C> folder) {
    if (folder.lists.isEmpty) {
      throw ArgumentError.value(folder.lists, 'lists', 'Must not be empty');
    }
    if (_lists.containsKey(folder.id) ||
        folder.id == ChatListId.main ||
        folder.id == ChatListId.archive) {
      throw ArgumentError.value(folder.id, 'id', 'Is a list of the server');
    }
    for (final list in folder.lists) {
      if (_folders.containsKey(list) || list == folder.id) {
        throw ArgumentError.value(list, 'lists', 'Is a folder');
      }
    }
    final existing = _folders[folder.id];
    if (_disposed) return existing ?? (_FolderList<C>(this, folder).._close());
    _flush();
    final view =
        existing ?? (_folders[folder.id] = _FolderList<C>(this, folder));
    if (existing != null) {
      view
        .._folder = folder
        .._bind();
    }
    view
      .._commit(const {}, full: true)
      .._recount();
    return view;
  }

  /// Removes the folder with [id]. Its view ends its streams.
  ///
  /// ```dart
  /// engine.removeFolder(const ChatListId('work'));
  /// ```
  void removeFolder(ChatListId id) => _folders.remove(id)?._close();

  _BaseList<C> _base(ChatListId list) =>
      _lists[list] ??= _BaseList<C>(this, list);

  /// Starts listening to the source's updates and loads the first page of
  /// the main list. A failed request is retried after a growing wait until
  /// it loads, so the future completes when the page has arrived (or the
  /// engine is disposed) and never fails. Don't hold the first frame for
  /// it.
  ///
  /// ```dart
  /// engine.start(); // in initState
  /// ```
  Future<void> start() {
    if (_disposed) return Future<void>.value();
    _restore();
    if (_sourceUpdates == null) {
      try {
        _sourceUpdates = addSource(source.updates, name: 'source');
      } catch (error, stackTrace) {
        onError?.call(error, stackTrace);
      }
    }
    return _base(ChatListId.main)._start();
  }

  /// Listens to one more stream of updates: a WebSocket next to a REST
  /// source, push messages, a second connection. Every stream feeds the
  /// same chats, one update at a time. An error of one stream is reported
  /// to [onError] and stops neither that stream nor the others; the engine
  /// does not reconnect a stream that ended.
  ///
  /// ```dart
  /// engine.addSource(socket.stream.map(decode).map(toUpdate), name: 'ws');
  /// ```
  ChatUpdateSource addSource(
    Stream<ChatListUpdate<C>> updates, {
    String? name,
  }) {
    final handle = ChatUpdateSource._(name);
    if (_disposed) return handle;
    handle._subscription = updates.listen(
      (update) {
        // One bad update must not stop the ones behind it.
        try {
          apply(update);
        } catch (error, stackTrace) {
          onError?.call(error, stackTrace);
        }
      },
      onError: (Object error, StackTrace stackTrace) =>
          onError?.call(error, stackTrace),
      onDone: () {
        handle._subscription = null;
        _sources.remove(handle);
      },
    );
    _sources.add(handle);
    return handle;
  }

  /// Applies an update the app has itself, at once: what a server said
  /// over a channel the engine does not listen to. For a change the user
  /// just made and the server has not confirmed, use [update].
  ///
  /// ```dart
  /// engine.apply(ChatsUpserted([chat]));
  /// ```
  void apply(ChatListUpdate<C> update) {
    if (_disposed) return;
    switch (update) {
      case ChatsUpserted<C>(:final chats):
        for (final chat in chats) {
          _live(adapter.idOf(chat));
          _incoming(chat);
        }
      case ChatPatched<C>(:final id, :final patch):
        final current = _server[id] ?? _chats[id];
        if (current == null) {
          _fetchUnknown(id);
        } else {
          _live(id);
          _store(id, patch(current));
        }
      case ChatsRemoved<C>(:final ids):
        for (final id in ids) {
          _live(id);
          if (_chats.containsKey(id)) _store(id, null);
        }
      case ChatsOutOfSync<C>():
        unawaited(reload());
    }
    _scheduleFlush();
  }

  /// Fetches the first page of every loaded list again and merges it:
  /// for pull-to-refresh, and for a backend without live updates
  /// (`Timer.periodic(..., (_) => engine.refresh())`). Chats in the page
  /// are updated; a chat that should be in the page and is not, is
  /// removed; the pages loaded further down stay. Calls made while one
  /// runs share it. True when every list answered; a failure is reported
  /// to [onError] and changes nothing.
  ///
  /// ```dart
  /// onRefresh: () => engine.refresh(),
  /// ```
  Future<bool> refresh() {
    if (_disposed) return Future<bool>.value(false);
    return _refreshing ??= Future.wait([
      for (final list in _lists.values.toList())
        if (list._started) list._refresh(),
    ]).then((done) => !done.contains(false)).whenComplete(() {
      _refreshing = null;
    });
  }

  Future<bool>? _refreshing;

  /// Loads every list again from its first page, when what the engine has
  /// may be out of date: the app was offline for long, the connection
  /// could not resume. The rows stay until the new first page arrives and
  /// replaces them. A failed request is retried like the first load, so
  /// the future never fails.
  ///
  /// ```dart
  /// connection.onRestored = engine.reload;
  /// ```
  Future<void> reload() {
    if (_disposed) return Future<void>.value();
    retryNow();
    _missing.clear();
    return Future.wait([
      for (final list in _lists.values.toList())
        if (list._started)
          list._reload()
        else if (list._starting != null)
          list._start(),
    ]);
  }

  /// Ends the wait before the next retry of a failed load: call it when
  /// the device is online again. The waits start short again.
  ///
  /// ```dart
  /// connectivity.onOnline = engine.retryNow;
  /// ```
  void retryNow() {
    for (final wait in _waits.toList()) {
      wait.timer.cancel();
      wait.done.complete(true);
    }
    _waits.clear();
  }

  /// Changes one chat right away, before the server confirmed it. [patch]
  /// gets the chat and returns the changed copy; it must not depend on
  /// anything else, because it is applied again on top of every copy the
  /// server sends while the change is pending. Throws a [StateError] when
  /// the chat is not known.
  ///
  /// ```dart
  /// final change = engine.update(id, (chat) => chat.copyWith(muted: true));
  /// api.mute(id).then((_) => change.commit(), onError: (_) => change.rollback());
  /// ```
  ChatMutation<C> update(String id, C Function(C chat) patch) {
    final mutation = ChatMutation<C>._(this, id, patch);
    if (_disposed) return mutation.._pending = false;
    final shown = _chats[id];
    if (shown == null) throw StateError('No chat with the id "$id"');
    final server = _server[id] ?? shown;
    (_mutations[id] ??= []).add(mutation);
    _store(id, server);
    _flush();
    return mutation;
  }

  void _settle(ChatMutation<C> mutation, {required bool keep}) {
    if (!mutation._pending) return;
    mutation._pending = false;
    final pending = _mutations[mutation.id];
    if (_disposed || pending == null) return;
    var server = _server[mutation.id] as C;
    if (keep) server = mutation._patch(server);
    pending.remove(mutation);
    if (pending.isEmpty) {
      _mutations.remove(mutation.id);
      _server.remove(mutation.id);
    }
    _store(mutation.id, server);
    _flush();
  }

  /// A copy of a chat arrived from the server. False when it was dropped
  /// because the stored copy is newer.
  bool _incoming(C chat) {
    final id = adapter.idOf(chat);
    final current = _server[id] ?? _chats[id];
    if (current == null) {
      _store(id, chat);
      return true;
    }
    final known = adapter.revisionOf(current);
    final revision = adapter.revisionOf(chat);
    if (known != null && revision != null && revision < known) return false;
    final merge = this.merge;
    _store(id, merge == null ? chat : merge(current, chat));
    return true;
  }

  /// Whether [chat], from a request that was sent before an update changed
  /// the same chat, is still the newer copy. Only revisions can tell.
  bool _outruns(C chat) {
    final id = adapter.idOf(chat);
    final current = _server[id] ?? _chats[id];
    if (current == null) return false; // removed meanwhile
    final known = adapter.revisionOf(current);
    final revision = adapter.revisionOf(chat);
    return known != null && revision != null && revision >= known;
  }

  /// Sets what the server says about [id] (null: the chat is gone) and
  /// works out what is shown.
  void _store(String id, C? server) {
    final before = _chats[id];
    C? shown;
    if (server == null) {
      _server.remove(id);
      for (final mutation in _mutations.remove(id) ?? const <Never>[]) {
        mutation._pending = false;
      }
      _chats.remove(id);
    } else {
      final pending = _mutations[id];
      shown = server;
      if (pending != null) {
        _server[id] = server;
        for (final mutation in pending) {
          shown = mutation._patch(shown as C);
        }
      }
      _chats[id] = shown as C;
    }
    _touched.add(id);
    final watchers = _watchers[id];
    if (watchers == null) return;
    final same = before == null || shown == null
        ? before == null && shown == null
        : adapter.equals(before, shown);
    if (same) return;
    for (final watcher in watchers.toList()) {
      watcher.add(shown);
    }
  }

  /// An update changed [id]: a page or a chat request that is on its way
  /// was sent before that and must not overwrite it.
  void _live(String id) {
    _unknown.remove(id);
    _wanted.remove(id);
    _missing.remove(id);
    for (final list in _lists.values) {
      list._during?.add(id);
    }
  }

  /// A patch arrived for a chat the engine does not know: ask the source
  /// for it. Everything asked in one turn goes into one request.
  void _fetchUnknown(String id) {
    if (_wanted.contains(id) || !_unknown.add(id)) return;
    if (_unknown.length > 1) return;
    scheduleMicrotask(() async {
      final ids = _unknown.toList();
      _unknown.clear();
      if (_disposed || ids.isEmpty) return;
      _wanted.addAll(ids);
      try {
        // The answer is the chat as it is now, with the patch in it.
        final found = await Future<List<C>?>.sync(() => source.fetchChats(ids));
        if (_disposed) return;
        if (found == null) {
          // The source can't load single chats: a new chat is near the
          // top, so the first page has it. Once per chat.
          final asked = _missing.length;
          _missing.addAll(ids.where(_wanted.contains));
          if (_missing.length > asked) unawaited(refresh());
          return;
        }
        for (final chat in found) {
          if (_wanted.contains(adapter.idOf(chat))) _incoming(chat);
        }
        _scheduleFlush();
      } catch (error, stackTrace) {
        if (!_disposed) onError?.call(error, stackTrace);
      } finally {
        _wanted.removeAll(ids);
      }
    });
  }

  /// Asks the source for one chat. True when the engine knows it
  /// afterwards, false when the server does not have it, null when the
  /// source can't tell.
  Future<bool?> _fetchOne(String id) async {
    _unknown.remove(id);
    _wanted.add(id);
    try {
      final found = await Future<List<C>?>.sync(() => source.fetchChats([id]));
      if (_disposed) return false;
      if (found == null) return null;
      for (final chat in found) {
        if (_wanted.contains(adapter.idOf(chat))) _incoming(chat);
      }
      _flush();
      return _chats.containsKey(id);
    } catch (error, stackTrace) {
      if (!_disposed) onError?.call(error, stackTrace);
      return null;
    } finally {
      _wanted.remove(id);
    }
  }

  /// Brings the views up to date soon: at the end of this turn, or when
  /// the open batch window ends.
  void _scheduleFlush() {
    if (_touched.isEmpty || _flushScheduled || _window != null) return;
    _flushScheduled = true;
    scheduleMicrotask(() {
      _flushScheduled = false;
      _flush();
    });
  }

  /// Brings the views up to date now.
  void _flush() {
    if (_disposed || _touched.isEmpty) return;
    _commit();
  }

  /// Shows the saved snapshot until the first page of each list arrives.
  void _restore() {
    final store = this.store;
    if (store == null || _restoring) return;
    _restoring = true;
    void failed(Object error, StackTrace stackTrace) {
      if (!_disposed) onError?.call(error, stackTrace);
    }

    try {
      final loaded = store.load();
      if (loaded is Future<ChatListSnapshot<C>?>) {
        unawaited(loaded.then(_restored).catchError(failed));
      } else {
        _restored(loaded);
      }
    } catch (error, stackTrace) {
      failed(error, stackTrace);
    }
  }

  void _restored(ChatListSnapshot<C>? snapshot) {
    if (_disposed || snapshot == null) return;
    final restored = <_BaseList<C>>{};
    for (final chat in snapshot.chats) {
      final id = adapter.idOf(chat);
      final list = _base(adapter.listOf(chat));
      // What the server already sent is newer than the snapshot.
      if (list._started || _chats.containsKey(id)) continue;
      _chats[id] = chat;
      _touched.add(id);
      list._restored = true;
      restored.add(list);
    }
    for (final list in restored) {
      list.totalCount ??= snapshot.totalCounts[list.id];
    }
    if (restored.isNotEmpty) _commit(full: restored, reset: true);
  }

  void _save() {
    _saveTimer?.cancel();
    _saveTimer = null;
    final store = this.store;
    if (store == null || !_unsaved) return;
    final main = _lists[ChatListId.main];
    // Without the first page there is nothing newer than the old snapshot.
    if (main == null || !main._started) return;
    _unsaved = false;
    final chats = <C>[];
    final totals = <ChatListId, int>{};
    for (final list in _lists.values) {
      if (!list._started) continue;
      final limit = identical(list, main)
          ? config.snapshotChatLimit
          : config.snapshotOtherListLimit;
      for (final row in list._rows.take(limit)) {
        // Not the local changes the server has not confirmed.
        chats.add(_server[row.id] ?? row.chat);
      }
      final total = list.totalCount;
      if (total != null) totals[list.id] = total;
    }
    final snapshot = ChatListSnapshot<C>(
      chats: chats,
      savedAt: _clock(),
      totalCounts: totals,
    );
    final report = onError;
    try {
      final saved = store.save(snapshot);
      if (saved is Future<void>) {
        unawaited(
          saved.catchError(
            (Object error, StackTrace stackTrace) =>
                report?.call(error, stackTrace),
          ),
        );
      }
    } catch (error, stackTrace) {
      report?.call(error, stackTrace);
    }
  }

  /// Brings every view up to date with the chats in [_touched]. The lists
  /// in [full] got a page or a snapshot: what they show is worked out
  /// again from every chat.
  void _commit({
    Set<_BaseList<C>> full = const {},
    bool reset = false,
    bool page = false,
  }) {
    for (final list in _lists.values) {
      if (full.contains(list)) {
        list._commit(_touched, full: true, reset: reset, page: page);
      } else {
        list._commit(_touched, full: false);
      }
      list._recount();
    }
    for (final folder in _folders.values) {
      final hit = folder._bases.any(full.contains);
      folder
        .._commit(_touched, full: hit, reset: hit && reset, page: hit && page)
        .._recount();
    }
    _touched.clear();
    if (store != null) {
      _unsaved = true;
      _saveTimer ??= Timer(config.saveThrottle, _save);
    }
    final window = config.batchWindow;
    if (window > Duration.zero && _window == null) {
      _window = Timer(window, () {
        _window = null;
        _flush();
      });
    }
  }

  /// Completes after [duration], or at once when the engine is disposed.
  /// True when [retryNow] ended it.
  Future<bool> _wait(Duration duration) {
    final wait = _Wait();
    wait.timer = Timer(duration, () {
      _waits.remove(wait);
      wait.done.complete(false);
    });
    _waits.add(wait);
    return wait.done.future;
  }

  /// Stops every load, retry and subscription. Results that arrive later
  /// are dropped and nothing is reported any more.
  void dispose() {
    if (_disposed) return;
    _flush();
    _save();
    _disposed = true;
    _window?.cancel();
    for (final wait in _waits) {
      wait.timer.cancel();
      wait.done.complete(false);
    }
    _waits.clear();
    for (final source in _sources.toList()) {
      unawaited(source.cancel());
    }
    _sources.clear();
    for (final watchers in _watchers.values.toList()) {
      for (final watcher in watchers.toList()) {
        unawaited(watcher.close());
      }
    }
    _watchers.clear();
    for (final mutations in _mutations.values) {
      for (final mutation in mutations) {
        mutation._pending = false;
      }
    }
    for (final list in _lists.values) {
      list._close();
    }
    for (final folder in _folders.values) {
      folder._close();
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
  final Completer<bool> done = Completer<bool>();
  late final Timer timer;
}

/// Counts kept by place, with the sum of all places before one in
/// logarithmic time (a Fenwick tree).
final class _Counts {
  _Counts(int length) : _tree = Int32List(length + 1);

  final Int32List _tree;

  void add(int index, int amount) {
    for (var i = index + 1; i < _tree.length; i += i & -i) {
      _tree[i] += amount;
    }
  }

  /// The sum of the places before [index].
  int below(int index) {
    var sum = 0;
    for (var i = index; i > 0; i -= i & -i) {
      sum += _tree[i];
    }
    return sum;
  }
}

/// What a request for the top of a list is for.
enum _Load {
  /// The next page.
  page,

  /// The first page again, merged into what is loaded.
  refresh,

  /// The first page again, in place of what is loaded.
  reload,
}

/// What every view does: keeps its rows sorted and reports their changes.
abstract base class _View<C> implements ChatFolderView<C> {
  _View(this._engine, this.id);

  final ChatListEngine<C> _engine;

  @override
  final ChatListId id;

  final StreamController<ChatListLoadState> _states =
      StreamController<ChatListLoadState>.broadcast();
  final StreamController<ChatListChange<C>> _changes =
      StreamController<ChatListChange<C>>.broadcast();
  final StreamController<ChatListUnread> _unreads =
      StreamController<ChatListUnread>.broadcast();

  /// The rows shown, top first, and the same rows by chat id.
  List<_Row<C>> _rows = [];
  Map<String, _Row<C>> _shown = {};
  List<C> _chats = List<C>.unmodifiable(const <Never>[]);
  ChatListLoadState _state = const ChatListLoadState();

  /// The counted unread chats, or null when they must be counted again.
  ChatListUnread? _unread;

  @override
  ChatListLoadState get loadState => _state;

  @override
  Stream<ChatListLoadState> get loadStates => _states.stream;

  @override
  List<C> get chats {
    _engine._flush(); // what is read is never behind
    return _chats;
  }

  @override
  Stream<ChatListChange<C>> get changes => _changes.stream;

  @override
  ChatListUnread get unread {
    _engine._flush();
    return _unread ??= _count();
  }

  @override
  Stream<ChatListUnread> get unreadChanges => _unreads.stream;

  /// Completes when the view ends: the engine is disposed or the folder
  /// removed.
  final Completer<void> _ended = Completer<void>();
  final Map<String, Future<ChatLocation>> _locating = {};

  @override
  int? indexOf(String id) {
    _engine._flush();
    final row = _shown[id];
    return row == null ? null : _lowerBound(_rows, row.position);
  }

  @override
  Future<ChatLocation> locate(String id, {int maxPages = 10}) =>
      _locating[id] ??= _locate(id, maxPages).whenComplete(() {
        _locating.remove(id);
      });

  Future<ChatLocation> _locate(String id, int maxPages) async {
    final engine = _engine;
    final adapter = engine.adapter;
    var pages = 0;
    var asked = false;
    while (!_ended.isCompleted) {
      final index = indexOf(id);
      if (index != null) return ChatFound(index);
      final chat = engine._chats[id];
      if (chat == null && !asked) {
        asked = true;
        final known = await Future.any<bool?>([
          engine._fetchOne(id),
          _ended.future.then((_) => false),
        ]);
        if (known == false) return const ChatNotFound();
        // Known now, or the source can't tell: then the pages will.
        continue;
      }
      if (chat != null) {
        if (!adapter.isListed(chat)) return const ChatNotFound();
        if (!_member(chat)) return ChatInOtherList(adapter.listOf(chat));
      }
      if (_state.isComplete) return const ChatNotFound();
      if (pages >= maxPages) return ChatTooDeep(pages);
      await Future.any([loadMore(), _ended.future]);
      if (_state.error != null) return ChatTooDeep(pages);
      pages++;
    }
    return const ChatNotFound();
  }

  /// Whether [chat] belongs to this list, shown or not.
  bool _member(C chat);

  /// The row [id] has in this view now, or null when it is not shown.
  _Row<C>? _rowOf(String id);

  ChatListUnread _count() {
    final adapter = _engine.adapter;
    var chats = 0;
    var muted = 0;
    var messages = 0;
    for (final chat in _engine._chats.values) {
      if (!_member(chat) || !adapter.isUnread(chat)) continue;
      if (adapter.isMuted(chat)) {
        muted++;
      } else {
        chats++;
        final count = adapter.unreadCountOf(chat);
        messages += count > 0 ? count : 1;
      }
    }
    return ChatListUnread(chats: chats, mutedChats: muted, messages: messages);
  }

  /// Chats changed: counts again, when somebody listens.
  void _recount() {
    if (!_unreads.hasListener) {
      _unread = null;
      return;
    }
    final next = _count();
    if (next == _unread) return;
    _unread = next;
    _unreads.add(next);
  }

  void _setState(ChatListLoadState next) {
    if (next == _state) return;
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }

  void _close() {
    if (!_ended.isCompleted) _ended.complete();
    unawaited(_states.close());
    unawaited(_changes.close());
    unawaited(_unreads.close());
  }

  /// Works out the rows again and reports the steps from the old rows.
  ///
  /// Without [full] only the chats in [touched] can have changed. With it
  /// (a page arrived) every chat is looked at, because the frontier or the
  /// end of the list moved; chats outside [touched] still kept their
  /// place, so they never move, they only appear or leave.
  void _commit(
    Set<String> touched, {
    required bool full,
    bool reset = false,
    bool page = false,
  }) {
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
    _emit(ChatListChange<C>(chats: _snapshot(next), ops: ops, fromPage: page));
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
      var rows = previous;
      if (removals.isNotEmpty) {
        rows = List<_Row<C>>.of(previous);
        for (final (index, _) in removals) {
          rows.removeAt(index);
        }
      }
      if (movers.length == 1) {
        final (old, row) = movers.single;
        final from = _lowerBound(rows, old.position);
        // Counted with the row still at its old place.
        var to = _lowerBound(rows, row.position);
        if (to > from) to--;
        if (to != from) ops.add(ChatRowMoved<C>(from, to, row.chat));
      } else {
        _moveSteps(rows, movers, ops);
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

  /// The moves of several chats in one change, without walking the rows
  /// for each of them.
  ///
  /// The movers come sorted by their new place. While they are worked
  /// off, the rows are: the rows that stay, in their order; the movers
  /// not done yet, still where they were; and after each staying row the
  /// movers that were put behind it (those that belong above every
  /// staying row are at the front). Counting the three kinds before a
  /// place gives its index.
  void _moveSteps(
    List<_Row<C>> rows,
    List<(_Row<C>, _Row<C>)> movers,
    List<ChatRowOp<C>> ops,
  ) {
    final length = rows.length;
    final at = [
      for (final (old, _) in movers) _lowerBound(rows, old.position),
    ];
    final moving = Uint8List(length);
    final waiting = _Counts(length);
    for (final index in at) {
      moving[index] = 1;
      waiting.add(index, 1);
    }
    final staying = <_Row<C>>[];
    final stayingAt = <int>[];
    final stayingBefore = Int32List(length);
    for (var i = 0; i < length; i++) {
      stayingBefore[i] = staying.length;
      if (moving[i] == 0) {
        staying.add(rows[i]);
        stayingAt.add(i);
      }
    }
    // The movers put behind each staying row, by the old index of that
    // row, and those put at the front.
    final placed = _Counts(length);
    var front = 0;
    for (var m = 0; m < movers.length; m++) {
      final row = movers[m].$2;
      final old = at[m];
      final from =
          front + stayingBefore[old] + waiting.below(old) + placed.below(old);
      waiting.add(old, -1);
      final above = _lowerBound(staying, row.position);
      final int to;
      if (above == 0) {
        to = front++;
      } else {
        final behind = stayingAt[above - 1];
        to = front +
            stayingBefore[behind] +
            waiting.below(behind) +
            placed.below(behind + 1) +
            1;
        placed.add(behind, 1);
      }
      if (to != from) ops.add(ChatRowMoved<C>(from, to, row.chat));
    }
  }
}

/// A list the source pages: the main list, the archive.
final class _BaseList<C> extends _View<C> {
  _BaseList(super._engine, super.id);

  Object? _cursor;
  bool _started = false;

  /// Whether the rows come from a saved snapshot. Until the first page
  /// arrives they are all shown.
  bool _restored = false;
  bool _complete = false;
  bool _loading = false;
  Object? _error;

  /// The lowest place a page has reached. While pages remain, an unpinned
  /// chat below it is not shown: the chats between are not loaded yet.
  ChatPosition? _frontier;

  Future<bool>? _flight;
  _Load _flightKind = _Load.page;

  /// Requests that failed in a row, for [ChatsPageRequest.retry].
  int _failures = 0;
  Future<void>? _reloading;

  /// While a page is on its way: the chats that updates changed since the
  /// request was sent. The page is older than those updates.
  Set<String>? _during;
  Future<void>? _starting;
  Future<void>? _loadingAll;

  @override
  int? totalCount;

  @override
  bool _member(C chat) {
    final adapter = _engine.adapter;
    return adapter.listOf(chat) == id && adapter.isListed(chat);
  }

  @override
  _Row<C>? _rowOf(String id) {
    final chat = _engine._chats[id];
    if (chat == null) return null;
    if (!_member(chat)) return null;
    final position = _engine.adapter.positionOf(chat);
    final frontier = _frontier;
    final visible = position.isPinned ||
        _complete ||
        (_restored && !_started) ||
        (frontier != null && !frontier.isAbove(position));
    return visible ? _Row<C>(position, chat) : null;
  }

  void _publish() {
    final next = ChatListLoadState(
      hasStarted: _started,
      isLoading: _loading,
      isComplete: _complete,
      error: _error,
    );
    _setState(next);
    for (final folder in _engine._folders.values) {
      if (folder._bases.contains(this)) folder._publish();
    }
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
        final cut = await _engine._wait(_engine.config.retryDelay(failures++));
        if (cut) failures = 0;
      }
    }
  }

  /// One attempt at the next page. True when it was applied (or nothing
  /// was left to load).
  Future<bool> _loadOnce() {
    if (_engine._disposed) return Future<bool>.value(false);
    if (_complete && _reloading == null) return Future<bool>.value(true);
    return _request(_Load.page);
  }

  /// The first page again, merged. True when it was applied.
  Future<bool> _refresh() {
    // A reload brings the same page and more.
    final reloading = _reloading;
    if (reloading != null) return reloading.then((_) => true);
    return _request(_Load.refresh);
  }

  /// The first page again, in place of what is loaded, retried until it
  /// arrives.
  Future<void> _reload() => _reloading ??= _reloadUntilDone().whenComplete(() {
        _reloading = null;
      });

  Future<void> _reloadUntilDone() async {
    var failures = 0;
    while (!_engine._disposed) {
      if (await _request(_Load.reload)) return;
      if (_engine._disposed) return;
      final cut = await _engine._wait(_engine.config.retryDelay(failures++));
      if (cut) failures = 0;
    }
  }

  /// One request at a time per list: a request of the same kind is
  /// shared, another kind waits its turn.
  Future<bool> _request(_Load kind) {
    final flight = _flight;
    if (flight == null) {
      if (kind == _Load.page && _complete) return Future<bool>.value(true);
      _flightKind = kind;
      return _flight = _fetch(kind);
    }
    if (_flightKind == kind) return flight;
    return flight.then(
      (_) => _engine._disposed ? Future<bool>.value(false) : _request(kind),
    );
  }

  Future<bool> _fetch(_Load kind) async {
    final request = ChatsPageRequest(
      list: id,
      limit: _engine.config.pageSize,
      cursor: kind == _Load.page ? _cursor : null,
      reason: switch (kind) {
        _Load.page => ChatsPageReason.page,
        _Load.refresh => ChatsPageReason.refresh,
        _Load.reload => ChatsPageReason.reload,
      },
      retry: _failures,
    );
    // A refresh is quiet: the rows are there and stay.
    if (kind != _Load.refresh) {
      _loading = true;
      _error = null;
    }
    _during = {};
    _publish();
    try {
      // A source that throws before it returns a future fails the same way.
      final page = await Future<ChatsPage<C>>.sync(
        () => _engine.source.fetchPage(request),
      );
      if (_engine._disposed) return false;
      _failures = 0;
      _apply(page, _during!, kind);
      return true;
    } catch (error, stackTrace) {
      if (_engine._disposed) return false;
      _failures++;
      if (kind != _Load.refresh) _error = error;
      _engine.onError?.call(error, stackTrace);
      return false;
    } finally {
      _flight = null;
      _during = null;
      _loading = false;
      if (!_engine._disposed) _publish();
    }
  }

  void _apply(ChatsPage<C> page, Set<String> during, _Load kind) {
    final engine = _engine;
    final adapter = engine.adapter;
    final ids = <String>{};
    final first = !_started || kind == _Load.reload;
    final ends = page.nextCursor == null || page.chats.isEmpty;
    var frontier = first ? null : _frontier;
    // The lowest place this page reached.
    ChatPosition? tail;
    for (final chat in page.chats) {
      final chatId = adapter.idOf(chat);
      ids.add(chatId);
      // The page says how far the server got, also with a copy that an
      // update has replaced since.
      if (adapter.listOf(chat) == id && adapter.isListed(chat)) {
        final position = adapter.positionOf(chat);
        if (!position.isPinned) {
          if (frontier == null || frontier.isAbove(position)) {
            frontier = position;
          }
          if (tail == null || tail.isAbove(position)) tail = position;
        }
      }
      if (during.contains(chatId) && !engine._outruns(chat)) continue;
      engine._incoming(chat);
    }
    if (first || kind == _Load.refresh) {
      // The first page replaces what was known of this list. A refresh
      // replaces only the part the page covers: as far down as its last
      // chat, or all of the list when the page is all of it.
      final gone = <String>[];
      for (final entry in engine._chats.entries) {
        final chatId = entry.key;
        if (ids.contains(chatId) || during.contains(chatId)) continue;
        // Where the server has it, not where a local change put it.
        final chat = engine._server[chatId] ?? entry.value;
        if (adapter.listOf(chat) != id) continue;
        if (!first && !ends) {
          final position = adapter.positionOf(chat);
          if (position.isPinned || tail == null || tail.isAbove(position)) {
            continue;
          }
        }
        gone.add(chatId);
      }
      for (final chatId in gone) {
        engine._store(chatId, null);
      }
    }
    _frontier = frontier;
    if (kind != _Load.refresh) {
      _cursor = page.nextCursor;
      _started = true;
      _complete = ends;
    }
    totalCount = page.totalCount ?? totalCount;
    engine._commit(full: {this}, reset: first, page: kind == _Load.page);
  }
}

/// A list the app makes up from the chats of base lists.
final class _FolderList<C> extends _View<C> {
  _FolderList(ChatListEngine<C> engine, this._folder)
      : super(engine, _folder.id) {
    _bind();
  }

  ChatListFolder<C> _folder;
  List<_BaseList<C>> _bases = const [];

  void _bind() {
    _bases = [for (final list in _folder.lists) _engine._base(list)];
    _publish();
  }

  void _publish() {
    Object? error;
    for (final base in _bases) {
      error ??= base._error;
    }
    _setState(
      ChatListLoadState(
        hasStarted: _bases.every((base) => base._started),
        isLoading: _bases.any((base) => base._loading),
        isComplete: _bases.every((base) => base._complete),
        error: error,
      ),
    );
  }

  @override
  int? get totalCount => _state.isComplete ? chats.length : null;

  @override
  bool _member(C chat) {
    final adapter = _engine.adapter;
    return _folder.lists.contains(adapter.listOf(chat)) &&
        adapter.isListed(chat) &&
        _folder.contains(chat);
  }

  @override
  _Row<C>? _rowOf(String id) {
    final chat = _engine._chats[id];
    if (chat == null || !_member(chat)) return null;
    final adapter = _engine.adapter;
    final position = ChatPosition(
      id: id,
      order: adapter.orderOf(chat),
      pinRank: _folder.pinRank?.call(chat),
    );
    if (position.isPinned) return _Row<C>(position, chat);
    // Shown down to where every list it draws from is loaded: below
    // that, chats that belong in between may be missing.
    for (final base in _bases) {
      if (base._complete) continue;
      if (!base._started) {
        if (base._restored) continue;
        return null;
      }
      final frontier = base._frontier;
      if (frontier == null || frontier.isAbove(position)) return null;
    }
    return _Row<C>(position, chat);
  }

  @override
  Future<void> loadMore() async {
    final unstarted = [
      for (final base in _bases)
        if (!base._started) base,
    ];
    if (unstarted.isNotEmpty) {
      await Future.wait([for (final base in unstarted) base.loadMore()]);
      return;
    }
    // The list whose pages end highest is the one that holds rows back.
    _BaseList<C>? next;
    for (final base in _bases) {
      if (base._complete) continue;
      final frontier = base._frontier;
      final best = next?._frontier;
      if (next == null ||
          (best != null && (frontier == null || frontier.isAbove(best)))) {
        next = base;
      }
    }
    await next?.loadMore();
  }

  @override
  Future<void> loadAll() =>
      Future.wait([for (final base in _bases) base.loadAll()]);
}
