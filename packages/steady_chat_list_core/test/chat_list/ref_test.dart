import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late FakeChats server;
  late ChatListEngine<Chat> engine;
  late ChatFolderView<Chat> main;
  final errors = <Object>[];

  setUp(() {
    errors.clear();
    server = FakeChats(chatsNamed(8));
    engine = engineFor(server, errors: errors);
    main = engine.view(ChatListId.main);
  });

  tearDown(() => engine.dispose());

  group('REF-1 refresh', () {
    test('takes every chat of the first page and keeps the pages below',
        () async {
      await engine.start();
      await main.loadMore();
      expect(ids(main.chats), ['c8', 'c7', 'c6', 'c5', 'c4', 'c3']);
      server
        ..put(const Chat('c7', 70, rev: 1))
        ..put(const Chat('new', 900));
      final recorder = Recorder(main);
      final requests = server.requests.length;
      expect(await engine.refresh(), isTrue);
      await pump();
      expect(server.requests.length, requests + 1);
      expect(server.requests.last.cursor, isNull);
      expect(ids(main.chats), ['new', 'c8', 'c7', 'c6', 'c5', 'c4', 'c3']);
      expect(engine.chat('c7')!.rev, 1);
      expect(recorder.changes.single.isReset, isFalse);
      expect(recorder.lastOps, ['insert(0)', 'update(2)']);
      expect(recorder.mistakes, isEmpty);
      // The next page continues where paging was.
      await main.loadMore();
      expect(ids(main.chats).sublist(7), ['c2', 'c1']);
      expect(main.loadState.isComplete, isTrue);
      await recorder.cancel();
    });

    test('is quiet: no loading state, and a failure changes nothing', () async {
      await engine.start();
      final states = <ChatListLoadState>[];
      main.loadStates.listen(states.add);
      server.failNext = 1;
      expect(await engine.refresh(), isFalse);
      await pump();
      expect(errors.single, isStateError);
      expect(states, isEmpty);
      expect(main.loadState.error, isNull);
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
    });

    test('a list that is not loaded is not fetched', () async {
      engine.view(ChatListId.archive);
      expect(await engine.refresh(), isTrue);
      expect(server.requests, isEmpty);
      await engine.start();
      await engine.refresh();
      expect([for (final r in server.requests) r.list.value], ['main', 'main']);
    });

    test('every loaded list is refreshed', () async {
      server.put(const Chat('a1', 5, archived: true));
      await engine.start();
      final archive = engine.view(ChatListId.archive);
      await archive.loadMore();
      server.put(const Chat('a2', 6, archived: true));
      await engine.refresh();
      expect(ids(archive.chats), ['a2', 'a1']);
    });

    test('ERR-5 after dispose it does nothing', () async {
      await engine.start();
      engine.dispose();
      expect(await engine.refresh(), isFalse);
      await engine.reload();
      engine.retryNow();
      expect(server.requests, hasLength(1));
    });
  });

  group('REF-2 a chat the page should have and does not', () {
    test('is removed when it sorts above the last chat of the page', () async {
      await engine.start();
      await main.loadMore();
      server.chats
        ..remove('c7') // inside the page
        ..remove('c4'); // below it
      await engine.refresh();
      // The page is c8, c6, c5 now: c7 is gone, c4 is not looked at.
      expect(ids(main.chats), ['c8', 'c6', 'c5', 'c4', 'c3']);
      expect(engine.chat('c7'), isNull);
      expect(engine.chat('c4'), isNotNull);
    });

    test('a pinned chat is not removed by a page that goes on', () async {
      server.put(const Chat('p', 1, pin: 0));
      await engine.start();
      server.chats.remove('p');
      await engine.refresh();
      expect(ids(main.chats).first, 'p');
    });

    test('a page that is the whole list removes everything else', () async {
      engine.dispose();
      server = FakeChats([...chatsNamed(3), const Chat('p', 1, pin: 0)]);
      engine = engineFor(server, pageSize: 10);
      main = engine.view(ChatListId.main);
      await engine.start();
      server.chats
        ..remove('p')
        ..remove('c1');
      await engine.refresh();
      expect(ids(main.chats), ['c3', 'c2']);
      server.chats.clear();
      await engine.refresh();
      expect(main.chats, isEmpty);
    });

    test('a chat an update brought during the request is kept', () async {
      await engine.start();
      server.gate = Completer<void>();
      final refreshing = engine.refresh();
      await pump();
      engine.apply(const ChatsUpserted([Chat('fresh', 900)]));
      server.gate!.complete();
      server.gate = null;
      await refreshing;
      expect(ids(main.chats), ['fresh', 'c8', 'c7', 'c6']);
    });

    test('a chat a local change lifted is judged by its server place',
        () async {
      await engine.start();
      await main.loadMore();
      // c3 is below the first page on the server; locally it is on top.
      engine.update('c3', (c) => c.copyWith(order: 900));
      await engine.refresh();
      expect(ids(main.chats).first, 'c3');
    });
  });

  group('REF-3', () {
    test('calls made while one runs share it', () async {
      await engine.start();
      server.gate = Completer<void>();
      final a = engine.refresh();
      final b = engine.refresh();
      expect(identical(a, b), isTrue);
      await pump();
      server.gate!.complete();
      server.gate = null;
      await a;
      expect(server.requests, hasLength(2));
      await engine.refresh();
      expect(server.requests, hasLength(3));
    });

    test('a refresh during a reload adds no request', () async {
      await engine.start();
      server.gate = Completer<void>();
      final reloading = engine.reload();
      await pump();
      final refreshing = engine.refresh();
      await pump();
      server.gate!.complete();
      server.gate = null;
      await reloading;
      expect(await refreshing, isTrue);
      expect(server.requests, hasLength(2));
    });

    test('a refresh waits for a page that is loading, and the other way',
        () async {
      await engine.start();
      server.gate = Completer<void>();
      final paging = main.loadMore();
      final refreshing = engine.refresh();
      await pump();
      expect(server.requests, hasLength(2), reason: 'one at a time');
      server.gate!.complete();
      server.gate = null;
      await paging;
      await refreshing;
      expect(server.requests, hasLength(3));
      expect(server.requests.last.cursor, isNull);

      server.gate = Completer<void>();
      final again = engine.refresh();
      final more = main.loadMore();
      await pump();
      server.gate!.complete();
      server.gate = null;
      await again;
      await more;
      expect(server.requests, hasLength(5));
      expect(server.requests.last.cursor, isNotNull);
      expect(main.chats, hasLength(8));
    });
  });

  group('SYN-5 reload', () {
    test('starts every loaded list again from its first page', () async {
      await engine.start();
      await main.loadAll();
      expect(main.chats, hasLength(8));
      server.chats
        ..remove('c2')
        ..remove('c7');
      server.put(const Chat('new', 900));
      final recorder = Recorder(main);
      await engine.reload();
      await pump();
      expect(ids(main.chats), ['new', 'c8', 'c6']);
      expect(main.loadState, const ChatListLoadState(hasStarted: true));
      expect(engine.chat('c2'), isNull);
      expect(engine.chat('c5'), isNull, reason: 'paged again when needed');
      expect(recorder.changes.single.isReset, isTrue);
      await main.loadMore();
      expect(ids(main.chats), ['new', 'c8', 'c6', 'c5', 'c4', 'c3']);
      await recorder.cancel();
    });

    test('SYN-6 the rows stay until the new page arrives', () async {
      await engine.start();
      await main.loadMore();
      server.gate = Completer<void>();
      final reloading = engine.reload();
      await pump();
      expect(main.chats, hasLength(6));
      expect(main.loadState.isLoading, isTrue);
      expect(main.loadState.hasStarted, isTrue);
      // loadMore during a reload waits for it, then pages on.
      final more = main.loadMore();
      server.gate!.complete();
      server.gate = null;
      await reloading;
      await more;
      expect(main.chats, hasLength(6));
      expect(server.requests, hasLength(4));
    });

    test('is retried until it loads; calls share it', () {
      fakeAsync((async) {
        final server = FakeChats(chatsNamed(8));
        final engine = engineFor(server);
        unawaited(engine.start());
        async.flushMicrotasks();
        server.failNext = 2;
        var done = 0;
        unawaited(engine.reload().then((_) => done++));
        unawaited(engine.reload().then((_) => done++));
        async.flushMicrotasks();
        expect(server.requests, hasLength(2));
        final main = engine.view(ChatListId.main);
        expect(main.loadState.error, isNotNull);
        expect(main.chats, hasLength(3), reason: 'still there');
        async.elapse(const Duration(seconds: 1));
        expect(server.requests, hasLength(3));
        async.elapse(const Duration(seconds: 2));
        expect(server.requests, hasLength(4));
        expect(done, 2);
        expect(main.loadState.error, isNull);
        engine.dispose();
      });
    });

    test('ERR-5 dispose ends a reload that waits or loads', () {
      fakeAsync((async) {
        final server = FakeChats(chatsNamed(8));
        var engine = engineFor(server);
        unawaited(engine.start());
        async.flushMicrotasks();
        server.failNext = 1;
        var done = false;
        unawaited(engine.reload().then((_) => done = true));
        async.flushMicrotasks();
        engine.dispose();
        async.flushMicrotasks();
        expect(done, isTrue);

        engine = engineFor(server);
        unawaited(engine.start());
        async.flushMicrotasks();
        server.gate = Completer<void>();
        done = false;
        unawaited(engine.reload().then((_) => done = true));
        final queued = engine.view(ChatListId.main).loadMore();
        async.flushMicrotasks();
        engine.dispose();
        server.gate!.complete();
        async.flushMicrotasks();
        expect(done, isTrue);
        expect(queued, completes);
        async.flushMicrotasks();
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('a list that still waits for its first page is tried at once', () {
      fakeAsync((async) {
        final server = FakeChats(chatsNamed(8))..failNext = 1;
        final engine = engineFor(server);
        unawaited(engine.start());
        async.flushMicrotasks();
        expect(server.requests, hasLength(1));
        unawaited(engine.reload());
        async.flushMicrotasks();
        expect(server.requests, hasLength(2));
        expect(engine.view(ChatListId.main).chats, hasLength(3));
        engine.dispose();
      });
    });

    test('the source asks for it with ChatsOutOfSync', () async {
      await engine.start();
      await main.loadMore();
      server.chats.remove('c4');
      server.pushed.add(const ChatsOutOfSync());
      await pump();
      await pump();
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
      expect(server.requests.last.cursor, isNull);
    });

    test('ITM-5 a pending local change is still applied after it', () async {
      await engine.start();
      final change = engine.update('c8', (c) => c.copyWith(muted: true));
      server.put(const Chat('c8', 80, rev: 2));
      await engine.reload();
      expect(engine.chat('c8')!.muted, isTrue);
      expect(engine.chat('c8')!.rev, 2);
      change.rollback();
      expect(engine.chat('c8')!.muted, isFalse);
    });
  });

  group('ERR-2 retryNow', () {
    test('ends the wait and the waits start short again', () {
      fakeAsync((async) {
        final server = FakeChats(chatsNamed(8))..failNext = 4;
        final engine = engineFor(server);
        unawaited(engine.start());
        async.elapse(const Duration(seconds: 3)); // tries at 0, 1, 3
        expect(server.requests, hasLength(3));
        engine.retryNow(); // the next wait would be 4 s
        async.flushMicrotasks();
        expect(server.requests, hasLength(4));
        async.elapse(const Duration(seconds: 1));
        expect(server.requests, hasLength(5), reason: 'short again');
        expect(engine.view(ChatListId.main).chats, hasLength(3));
        engine
          ..retryNow()
          ..dispose();
      });
    });
  });

  group('SYN-3 a source that can not load single chats', () {
    test('a patch for an unknown chat refreshes the first page, once',
        () async {
      await engine.start();
      server
        ..canFetchChats = false
        ..put(const Chat('far', 900));
      engine.apply(ChatPatched<Chat>('far', (c) => c));
      await pump();
      await pump();
      expect(ids(main.chats), ['far', 'c8', 'c7', 'c6']);
      expect(server.requests, hasLength(2));

      // A chat the first page does not have is not asked for again...
      engine.apply(ChatPatched<Chat>('c1', (c) => c));
      await pump();
      await pump();
      expect(server.requests, hasLength(3));
      engine.apply(ChatPatched<Chat>('c1', (c) => c));
      await pump();
      await pump();
      expect(server.requests, hasLength(3));
      // ...until a reload.
      await engine.reload();
      engine.apply(ChatPatched<Chat>('c1', (c) => c));
      await pump();
      await pump();
      expect(server.requests, hasLength(5));
    });
  });
}
