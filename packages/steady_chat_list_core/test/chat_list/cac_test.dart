import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

import 'support.dart';

ChatListSnapshot<Chat> snapshotOf(List<Chat> chats,
        {Map<ChatListId, int>? totals}) =>
    ChatListSnapshot(
      chats: chats,
      savedAt: DateTime.utc(2026, 12, 1),
      totalCounts: totals ?? const {},
    );

/// A store that answers with futures, and can fail.
class SlowStore implements ChatListStore<Chat> {
  SlowStore([this.snapshot]);

  ChatListSnapshot<Chat>? snapshot;
  bool failLoad = false;
  bool failSave = false;
  int saves = 0;

  @override
  Future<ChatListSnapshot<Chat>?> load() async {
    if (failLoad) throw StateError('load');
    return snapshot;
  }

  @override
  Future<void> save(ChatListSnapshot<Chat> snapshot) async {
    saves++;
    if (failSave) throw StateError('save');
    this.snapshot = snapshot;
  }

  @override
  Future<void> clear() async => snapshot = null;
}

class ThrowingStore implements ChatListStore<Chat> {
  @override
  ChatListSnapshot<Chat>? load() => throw StateError('load');

  @override
  void save(ChatListSnapshot<Chat> snapshot) => throw StateError('save');

  @override
  void clear() {}
}

void main() {
  test('CAC-1 the saved chats are shown before the server answers', () async {
    final server = FakeChats(chatsNamed(8))..gate = Completer<void>();
    final store = InMemoryChatListStore<Chat>(
      snapshotOf(
        [
          const Chat('c2', 20),
          const Chat('c1', 10),
          const Chat('a1', 5, archived: true),
        ],
        totals: {ChatListId.main: 8},
      ),
    );
    final engine = engineFor(server, store: store);
    final main = engine.view(ChatListId.main);
    final recorder = Recorder(main);
    final start = engine.start();
    // No waiting at all: a store that answers at once is in the first frame.
    expect(ids(main.chats), ['c2', 'c1']);
    expect(ids(engine.view(ChatListId.archive).chats), ['a1']);
    expect(main.totalCount, 8);
    expect(main.loadState.hasStarted, isFalse);
    await pump();
    expect(recorder.changes.single.isReset, isTrue);

    server.gate!.complete();
    await start;
    await pump();
    expect(ids(main.chats), ['c8', 'c7', 'c6']);
    expect(recorder.changes.last.isReset, isTrue);
    expect(recorder.mistakes, isEmpty);
    await recorder.cancel();
    engine.dispose();
  });

  test('CAC-1 launched offline: the saved chats stay while it retries',
      () async {
    final server = FakeChats(chatsNamed(8))..failNext = 1;
    final store = InMemoryChatListStore<Chat>(
      snapshotOf([const Chat('c2', 20), const Chat('c1', 10)]),
    );
    final engine = engineFor(server, store: store);
    final main = engine.view(ChatListId.main);
    unawaited(engine.start());
    await pump();
    expect(ids(main.chats), ['c2', 'c1']);
    expect(main.loadState.error, isNotNull);
    // An update for a saved chat shows.
    engine.apply(const ChatsUpserted([Chat('c1', 500)]));
    expect(ids(main.chats), ['c1', 'c2']);
    engine.dispose();
  });

  test('CAC-1 a store that answers later', () async {
    final server = FakeChats(chatsNamed(8))..gate = Completer<void>();
    final engine = engineFor(
      server,
      store: SlowStore(snapshotOf([const Chat('c1', 10)])),
    );
    final main = engine.view(ChatListId.main);
    final start = engine.start();
    expect(main.chats, isEmpty);
    await pump();
    expect(ids(main.chats), ['c1']);
    server.gate!.complete();
    await start;
    expect(ids(main.chats), ['c8', 'c7', 'c6']);
    engine.dispose();
  });

  test(
      'CAC-2 the first page replaces the snapshot: a chat deleted elsewhere '
      'is gone', () async {
    final server = FakeChats(chatsNamed(3));
    final engine = engineFor(
      server,
      store: InMemoryChatListStore<Chat>(
        snapshotOf([
          const Chat('deleted', 999),
          const Chat('c3', 1, rev: 7),
          const Chat('a1', 5, archived: true),
        ]),
      ),
    );
    await engine.start();
    final main = engine.view(ChatListId.main);
    expect(ids(main.chats), ['c3', 'c2', 'c1']);
    expect(engine.chat('deleted'), isNull);
    expect(engine.chat('c3')!.rev, 0);
    // The archive keeps its saved rows until its own first page.
    final archive = engine.view(ChatListId.archive);
    expect(ids(archive.chats), ['a1']);
    await archive.loadMore();
    expect(archive.chats, isEmpty);
    engine.dispose();
  });

  test('a snapshot that arrives after the first page is not used', () async {
    final server = FakeChats(chatsNamed(3));
    final store = _GatedStore(snapshotOf([const Chat('old', 999)]));
    final engine = engineFor(server, store: store);
    await engine.start();
    store.gate.complete();
    await pump();
    expect(ids(engine.view(ChatListId.main).chats), ['c3', 'c2', 'c1']);
    expect(engine.chat('old'), isNull);
    engine.dispose();
    // And after dispose it is dropped too.
    final late = _GatedStore(snapshotOf([const Chat('old', 999)]));
    final other = engineFor(FakeChats()..gate = Completer<void>(), store: late);
    unawaited(other.start());
    other.dispose();
    late.gate.complete();
    await pump();
    expect(other.chat('old'), isNull);
  });

  test('no store, no snapshot: nothing is shown before the first page',
      () async {
    final engine = engineFor(
      FakeChats(chatsNamed(3))..gate = Completer<void>(),
      store: InMemoryChatListStore<Chat>(),
    );
    unawaited(engine.start());
    await pump();
    expect(engine.view(ChatListId.main).chats, isEmpty);
    engine.dispose();
  });

  test('CAC-3 saves are throttled and one is forced on dispose', () {
    fakeAsync((async) {
      final server = FakeChats(chatsNamed(8));
      final store = SlowStore();
      var now = DateTime.utc(2026, 12, 5);
      final engine = engineFor(server, store: store, clock: () => now);
      unawaited(engine.start());
      async.flushMicrotasks();
      expect(store.saves, 0, reason: 'not at once');
      for (var i = 0; i < 20; i++) {
        engine.apply(ChatsUpserted([Chat('n$i', 900 + i)]));
        async.elapse(const Duration(milliseconds: 100));
      }
      async.elapse(const Duration(seconds: 3));
      expect(store.saves, 1);
      expect(ids(store.snapshot!.chats).first, 'n19');
      expect(store.snapshot!.savedAt, now);
      async.elapse(const Duration(minutes: 1));
      expect(store.saves, 1, reason: 'nothing changed since');

      now = DateTime.utc(2026, 12, 6);
      engine.apply(const ChatsUpserted([Chat('last', 5000)]));
      engine.dispose();
      async.flushMicrotasks();
      expect(store.saves, 2);
      expect(ids(store.snapshot!.chats).first, 'last');
      expect(store.snapshot!.savedAt, now);
      async.elapse(const Duration(minutes: 1));
      expect(store.saves, 2);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('CAC-3 nothing is saved before the first page has arrived', () {
    fakeAsync((async) {
      final server = FakeChats(chatsNamed(8))..failNext = 100;
      final store = InMemoryChatListStore<Chat>(
        snapshotOf([const Chat('c1', 10)]),
      );
      final engine = engineFor(server, store: store);
      unawaited(engine.start());
      async.flushMicrotasks();
      engine.apply(const ChatsUpserted([Chat('n', 900)]));
      async.elapse(const Duration(seconds: 20));
      engine.dispose();
      expect(ids(store.snapshot!.chats), ['c1'], reason: 'the old one stays');
    });
  });

  test('CAC-4 the snapshot keeps the top of each list, as the server sent it',
      () async {
    final server = FakeChats([
      ...chatsNamed(8),
      ...chatsNamed(5, archived: true),
    ]);
    server.total = 13;
    final store = InMemoryChatListStore<Chat>();
    final engine = engineFor(
      server,
      store: store,
      config: const ChatListConfig(
        pageSize: 20,
        snapshotChatLimit: 4,
        snapshotOtherListLimit: 2,
      ),
    );
    await engine.start();
    await engine.view(ChatListId.archive).loadMore();
    // A local change the server has not confirmed is not saved.
    engine.update('c8', (c) => c.copyWith(muted: true));
    engine.dispose();
    final saved = store.snapshot!;
    expect(ids(saved.chats), ['c8', 'c7', 'c6', 'c5', 'a5', 'a4']);
    expect(saved.chats.first.muted, isFalse);
    expect(saved.totalCounts, {ChatListId.main: 13, ChatListId.archive: 13});
    store.clear();
    expect(store.load(), isNull);
  });

  test('CAC-4 a list that was never loaded is not in the snapshot', () async {
    final store = InMemoryChatListStore<Chat>(
      snapshotOf([const Chat('a1', 5, archived: true)]),
    );
    final engine = engineFor(FakeChats(chatsNamed(2)), store: store);
    await engine.start();
    engine.dispose();
    expect(ids(store.snapshot!.chats), ['c2', 'c1']);
  });

  group('ERR-3', () {
    test('a store that fails to load is reported and treated as empty',
        () async {
      for (final store in [ThrowingStore(), SlowStore()..failLoad = true]) {
        final errors = <Object>[];
        final engine = engineFor(
          FakeChats(chatsNamed(3)),
          store: store,
          errors: errors,
        );
        await engine.start();
        await pump();
        expect(errors.single, isStateError);
        expect(engine.view(ChatListId.main).chats, hasLength(3));
        errors.clear();
        engine.dispose();
        await pump();
      }
    });

    test('a store that fails to save is reported; the list goes on', () async {
      for (final store in [ThrowingStore(), SlowStore()..failSave = true]) {
        final errors = <Object>[];
        final engine = ChatListEngine<Chat>(
          source: FakeChats(chatsNamed(3)),
          adapter: FakeChats.adapter,
          store: store,
          onError: (error, stackTrace) => errors.add(error),
        );
        await engine.start();
        errors.clear();
        engine.dispose();
        await pump();
        expect(errors.single, isStateError);
      }
    });

    test('without onError a failing store is silent', () async {
      for (final store in [ThrowingStore(), SlowStore()..failSave = true]) {
        final engine = engineFor(FakeChats(chatsNamed(3)), store: store);
        await engine.start();
        engine.dispose();
        await pump();
      }
      final slow = SlowStore()..failLoad = true;
      final engine = engineFor(FakeChats(chatsNamed(3)), store: slow);
      await engine.start();
      await pump();
      await slow.clear();
      engine.dispose();
    });
  });
}

class _GatedStore implements ChatListStore<Chat> {
  _GatedStore(this.snapshot);

  final ChatListSnapshot<Chat> snapshot;
  final Completer<void> gate = Completer<void>();

  @override
  Future<ChatListSnapshot<Chat>?> load() async {
    await gate.future;
    return snapshot;
  }

  @override
  void save(ChatListSnapshot<Chat> snapshot) {}

  @override
  void clear() {}
}
