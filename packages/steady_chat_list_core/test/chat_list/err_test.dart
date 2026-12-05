import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('ERR-1 a failed loadMore keeps the chats and retries the same page',
      () async {
    final server = FakeChats(chatsNamed(8));
    final errors = <Object>[];
    final engine = engineFor(server, errors: errors);
    final main = engine.view(ChatListId.main);
    await engine.start();
    final cursor = server.requests.single.cursor;
    expect(cursor, isNull);

    server.failNext = 1;
    await main.loadMore(); // does not throw
    expect(main.loadState.error, isStateError);
    expect(main.loadState.isLoading, isFalse);
    expect(main.loadState.isComplete, isFalse);
    expect(ids(main.chats), ['c8', 'c7', 'c6']);
    expect(errors.single, isStateError);
    final failed = server.requests.last;

    await main.loadMore();
    expect(server.requests.last.cursor, failed.cursor);
    expect(main.loadState.error, isNull);
    expect(ids(main.chats), ['c8', 'c7', 'c6', 'c5', 'c4', 'c3']);
    expect(errors, hasLength(1));
    engine.dispose();
  });

  test('ERR-1 the error is cleared while the retry loads', () async {
    final server = FakeChats(chatsNamed(8))..failNext = 1;
    final engine = engineFor(server);
    final main = engine.view(ChatListId.main);
    await main.loadMore();
    expect(main.loadState.error, isNotNull);
    expect(main.loadState.hasStarted, isFalse);
    server.gate = Completer<void>();
    final retry = main.loadMore();
    expect(main.loadState.error, isNull);
    expect(main.loadState.isLoading, isTrue);
    server.gate!.complete();
    server.gate = null;
    await retry;
    expect(main.loadState.hasStarted, isTrue);
    engine.dispose();
  });

  test('ERR-1 a source that throws instead of returning a future', () async {
    final errors = <Object>[];
    final engine = ChatListEngine<Chat>(
      source: ChatListSource<Chat>.simple(
        fetchPage: (request) => throw ArgumentError('bad request'),
      ),
      adapter: FakeChats.adapter,
      onError: (error, stackTrace) => errors.add(error),
    );
    final main = engine.view(ChatListId.main);
    await main.loadMore();
    await main.loadMore();
    expect(main.loadState.error, isArgumentError);
    expect(errors, hasLength(2));
    engine.dispose();
  });

  test('ERR-2 start retries after 1, 2, 4 … 30 s until the page loads', () {
    fakeAsync((async) {
      final server = FakeChats(chatsNamed(8))..failNext = 7;
      final engine = engineFor(server);
      final main = engine.view(ChatListId.main);
      var started = false;
      unawaited(engine.start().then((_) => started = true));
      async.flushMicrotasks();
      expect(server.requests, hasLength(1));
      expect(main.loadState.error, isNotNull);

      // The waits before retries 1 to 7.
      const waits = [1, 2, 4, 8, 16, 30, 30];
      for (var i = 0; i < waits.length; i++) {
        async.elapse(Duration(seconds: waits[i]) - const Duration(seconds: 1));
        expect(server.requests, hasLength(i + 1), reason: 'before wait $i');
        async.elapse(const Duration(seconds: 1));
        expect(server.requests, hasLength(i + 2), reason: 'after wait $i');
      }
      expect(started, isTrue);
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
      expect(main.loadState.error, isNull);
      async.elapse(const Duration(minutes: 5));
      expect(server.requests, hasLength(8), reason: 'no load after success');
      engine.dispose();
    });
  });

  test('ERR-2 loadAll retries a failed page and the wait starts over', () {
    fakeAsync((async) {
      final server = FakeChats(chatsNamed(8));
      final engine = engineFor(server);
      final main = engine.view(ChatListId.main);
      unawaited(engine.start());
      async.flushMicrotasks();

      server.failNext = 2;
      var done = false;
      unawaited(main.loadAll().then((_) => done = true));
      expect(main.loadAll(), isNotNull); // shares the running one
      async.flushMicrotasks();
      expect(server.requests, hasLength(2));
      async.elapse(const Duration(seconds: 1));
      expect(server.requests, hasLength(3));
      async.elapse(const Duration(seconds: 2));
      // The second page loaded and the third followed at once.
      expect(done, isTrue);
      expect(main.chats, hasLength(8));

      engine.dispose();
    });
  });

  test('ERR-2 the wait starts over after a page that loaded', () {
    fakeAsync((async) {
      // Requests 2 and 4 fail; request 3 between them loads.
      final server = FakeChats(chatsNamed(12))..failRequests = {2, 4};
      final engine = engineFor(server);
      final main = engine.view(ChatListId.main);
      unawaited(engine.start());
      async.flushMicrotasks();
      unawaited(main.loadAll());
      async.flushMicrotasks();
      expect(server.requests, hasLength(2));
      async.elapse(const Duration(seconds: 1));
      expect(server.requests, hasLength(4));
      expect(main.chats, hasLength(6));
      expect(main.loadState.error, isNotNull);
      // 1 s again, not 2.
      async.elapse(const Duration(seconds: 1));
      expect(main.chats, hasLength(12));
      expect(main.loadState.isComplete, isTrue);
      engine.dispose();
    });
  });

  test('ERR-2 a manual loadMore during the wait loads at once', () {
    fakeAsync((async) {
      final server = FakeChats(chatsNamed(8))..failNext = 1;
      final engine = engineFor(server);
      final main = engine.view(ChatListId.main);
      var started = false;
      unawaited(engine.start().then((_) => started = true));
      async.flushMicrotasks();
      expect(main.loadState.error, isNotNull);
      unawaited(main.loadMore());
      async.flushMicrotasks();
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
      expect(started, isFalse, reason: 'start wakes when its wait ends');
      async.elapse(const Duration(seconds: 1));
      expect(started, isTrue);
      expect(server.requests, hasLength(2), reason: 'start loaded no page');
      engine.dispose();
    });
  });

  test('retryDelay doubles up to the maximum', () {
    const config = ChatListConfig(
      retryMinDelay: Duration(milliseconds: 100),
      retryMaxDelay: Duration(milliseconds: 350),
    );
    expect(
      [for (var i = 0; i < 5; i++) config.retryDelay(i).inMilliseconds],
      [100, 200, 350, 350, 350],
    );
    expect(const ChatListConfig().retryDelay(60), const Duration(seconds: 30));
    expect(const ChatListConfig().pageSize, 50);
  });

  group('ERR-5 after dispose', () {
    test('a page that arrives late is dropped and nothing is reported',
        () async {
      final server = FakeChats(chatsNamed(8))..gate = Completer<void>();
      final errors = <Object>[];
      final engine = engineFor(server, errors: errors);
      final main = engine.view(ChatListId.main);
      final states = <ChatListLoadState>[];
      var closed = false;
      main.loadStates.listen(states.add, onDone: () => closed = true);
      final start = engine.start();
      await Future<void>.delayed(Duration.zero);
      expect(states, hasLength(1));

      engine.dispose();
      engine.dispose();
      expect(engine.isDisposed, isTrue);
      server.gate!.complete();
      await start;
      await Future<void>.delayed(Duration.zero);
      expect(main.chats, isEmpty);
      expect(states, hasLength(1));
      expect(closed, isTrue);
      expect(errors, isEmpty);
    });

    test('a request that fails late is not reported', () async {
      final server = FakeChats(chatsNamed(8))
        ..gate = Completer<void>()
        ..failNext = 1;
      final errors = <Object>[];
      final engine = engineFor(server, errors: errors);
      final load = engine.view(ChatListId.main).loadMore();
      await Future<void>.delayed(Duration.zero);
      engine.dispose();
      server.gate!.complete();
      await load;
      expect(errors, isEmpty);
    });

    test('every method does nothing', () async {
      final server = FakeChats(chatsNamed(8));
      final engine = engineFor(server);
      final main = engine.view(ChatListId.main);
      await engine.start();
      engine.dispose();
      await engine.start();
      await main.loadMore();
      await main.loadAll();
      engine.apply(const ChatsUpserted([Chat('x', 999)]));
      expect(server.requests, hasLength(1));
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
      expect(engine.chat('x'), isNull);
    });

    test('a retry that was waiting ends', () {
      fakeAsync((async) {
        final server = FakeChats(chatsNamed(8))..failNext = 100;
        final engine = engineFor(server);
        var ended = false;
        unawaited(engine.start().then((_) => ended = true));
        async.flushMicrotasks();
        expect(ended, isFalse);
        engine.dispose();
        async.flushMicrotasks();
        expect(ended, isTrue);
        async.elapse(const Duration(minutes: 5));
        expect(server.requests, hasLength(1));
        expect(async.pendingTimers, isEmpty);
      });
    });
  });
}
