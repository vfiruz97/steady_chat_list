import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late FakeChats server;
  late ChatListEngine<Chat> engine;
  late ChatFolderView<Chat> main;
  final errors = <Object>[];

  void create(Iterable<Chat> chats,
      {int pageSize = 3, ChatMerge<Chat>? merge}) {
    errors.clear();
    server = FakeChats(chats);
    engine =
        engineFor(server, pageSize: pageSize, errors: errors, merge: merge);
    main = engine.view(ChatListId.main);
  }

  /// Starts a page request and holds it; the returned function lets it go.
  Future<Future<void> Function()> held(Future<void> Function() load) async {
    final gate = server.gate = Completer<void>();
    final loading = load();
    await pump();
    return () async {
      gate.complete();
      server.gate = null;
      await loading;
    };
  }

  tearDown(() => engine.dispose());

  test('SYN-1 updates apply in the order they arrive', () async {
    create(chatsNamed(3));
    await engine.start();
    engine
      ..apply(const ChatsUpserted([Chat('c1', 100, rev: 1)]))
      ..apply(const ChatsUpserted([Chat('c1', 5, rev: 2)]))
      ..apply(ChatPatched<Chat>('c1', (c) => c.copyWith(rev: c.rev + 1)));
    expect(engine.chat('c1')!.rev, 3);
    expect(ids(main.chats), ['c3', 'c2', 'c1']);
  });

  group('SYN-2 an update that arrives while a page is on its way', () {
    test('wins over the first page, which was sent before it', () async {
      create(chatsNamed(8));
      final release = await held(engine.start);
      // The server answers with c8 as it was; the update is newer.
      engine.apply(const ChatsUpserted([Chat('c8', 80, rev: 9)]));
      await release();
      expect(engine.chat('c8')!.rev, 9);
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
    });

    test('a new chat is kept by the first page and shown above it', () async {
      create(chatsNamed(8));
      final release = await held(engine.start);
      engine.apply(const ChatsUpserted([Chat('new', 999), Chat('low', 1)]));
      expect(main.chats, isEmpty, reason: 'nothing is loaded yet');
      await release();
      expect(ids(main.chats), ['new', 'c8', 'c7', 'c6']);
      expect(engine.chat('low'), isNotNull, reason: 'kept, below the pages');
    });

    test('a removed chat is not brought back by the page', () async {
      create(chatsNamed(8));
      final release = await held(engine.start);
      engine.apply(const ChatsRemoved(['c7']));
      await release();
      expect(ids(main.chats), ['c8', 'c6']);
      expect(engine.chat('c7'), isNull);
    });

    test('the same holds for a later page', () async {
      create(chatsNamed(8));
      await engine.start();
      final release = await held(main.loadMore);
      engine
        ..apply(const ChatsUpserted([Chat('c4', 900, rev: 1)]))
        ..apply(const ChatsRemoved(['c5']))
        ..apply(ChatPatched<Chat>('c8', (c) => c.copyWith(rev: 7)));
      expect(ids(main.chats), ['c4', 'c8', 'c7', 'c6']);
      await release();
      expect(ids(main.chats), ['c4', 'c8', 'c7', 'c6', 'c3']);
      expect(engine.chat('c4')!.order, 900);
      expect(engine.chat('c8')!.rev, 7);
    });

    test('the page still says how far the server got', () async {
      create(chatsNamed(8));
      final release = await held(engine.start);
      // c6 is the last row of the page; the update lifts it.
      engine.apply(const ChatsUpserted([Chat('c6', 600)]));
      await release();
      expect(ids(main.chats), ['c6', 'c8', 'c7']);
      engine.apply(const ChatsUpserted([Chat('x', 65)]));
      expect(ids(main.chats), ['c6', 'c8', 'c7', 'x']);
      engine.apply(const ChatsUpserted([Chat('y', 55)]));
      expect(ids(main.chats), ['c6', 'c8', 'c7', 'x']);
    });

    test('a page that is not loading is not affected by earlier updates',
        () async {
      create(chatsNamed(8));
      engine.apply(const ChatsUpserted([Chat('c8', 1, rev: 9)]));
      await engine.start();
      expect(engine.chat('c8')!.rev, 0);
      expect(engine.chat('c8')!.order, 80);
    });

    test('with revisions the newer copy wins, whichever way', () async {
      create([
        const Chat('a', 80, version: 5),
        const Chat('b', 70, version: 5),
        const Chat('c', 60, version: 5),
      ]);
      final release = await held(engine.start);
      engine.apply(
        const ChatsUpserted([
          Chat('a', 80, version: 3, rev: 1), // older than the page
          Chat('b', 70, version: 9, rev: 1), // newer than the page
        ]),
      );
      await release();
      expect(engine.chat('a')!.rev, 0);
      expect(engine.chat('a')!.version, 5);
      expect(engine.chat('b')!.rev, 1);
      expect(engine.chat('b')!.version, 9);
    });
  });

  group('SYN-3 a patch for a chat the engine does not know', () {
    test('fetches the chat; the patch is not applied on top', () async {
      create(chatsNamed(8));
      await engine.start();
      server.put(const Chat('far', 900, rev: 4));
      var patched = 0;
      engine.apply(ChatPatched<Chat>('far', (c) {
        patched++;
        return c.copyWith(rev: c.rev + 1);
      }));
      await pump();
      expect(server.chatRequests, [
        ['far'],
      ]);
      expect(ids(main.chats), ['far', 'c8', 'c7', 'c6']);
      expect(engine.chat('far')!.rev, 4, reason: 'the answer has the change');
      expect(patched, 0);
    });

    test('several in one turn are one request', () async {
      create(chatsNamed(8));
      await engine.start();
      server
        ..put(const Chat('x', 900))
        ..put(const Chat('y', 901));
      Chat same(Chat c) => c;
      engine
        ..apply(ChatPatched<Chat>('x', same))
        ..apply(ChatPatched<Chat>('y', same))
        ..apply(ChatPatched<Chat>('x', same))
        ..apply(ChatPatched<Chat>('nobody', same));
      await pump();
      expect(server.chatRequests, [
        ['x', 'y', 'nobody'],
      ]);
      expect(ids(main.chats), ['y', 'x', 'c8', 'c7', 'c6']);
      expect(engine.chat('nobody'), isNull);
    });

    test('a chat below the loaded pages is known and not shown', () async {
      create(chatsNamed(8));
      await engine.start();
      engine.apply(ChatPatched<Chat>('c1', (c) => c));
      await pump();
      expect(engine.chat('c1'), isNotNull);
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
    });

    test('is asked once while the request runs, and again after', () async {
      create(chatsNamed(8));
      await engine.start();
      server.chatGate = Completer<void>();
      engine.apply(ChatPatched<Chat>('ghost', (c) => c));
      await pump();
      engine.apply(ChatPatched<Chat>('ghost', (c) => c));
      await pump();
      expect(server.chatRequests, hasLength(1));
      server.chatGate!.complete();
      server.chatGate = null;
      await pump();
      engine.apply(ChatPatched<Chat>('ghost', (c) => c));
      await pump();
      expect(server.chatRequests, hasLength(2));
    });

    test('an update that arrives during the request wins over the answer',
        () async {
      create(chatsNamed(8));
      await engine.start();
      server
        ..put(const Chat('x', 900))
        ..put(const Chat('y', 901))
        ..chatGate = Completer<void>();
      engine
        ..apply(ChatPatched<Chat>('x', (c) => c))
        ..apply(ChatPatched<Chat>('y', (c) => c));
      await pump();
      engine
        ..apply(const ChatsUpserted([Chat('x', 950, rev: 8)]))
        ..apply(const ChatsRemoved(['y']));
      server.chatGate!.complete();
      await pump();
      expect(engine.chat('x')!.rev, 8);
      expect(engine.chat('y'), isNull);
    });

    test('a source that can not load single chats changes nothing', () async {
      create(chatsNamed(8));
      await engine.start();
      server.canFetchChats = false;
      engine.apply(ChatPatched<Chat>('c1', (c) => c));
      await pump();
      expect(engine.chat('c1'), isNull);
      expect(errors, isEmpty);
    });

    test('a failed request is reported and asked again next time', () async {
      create(chatsNamed(8));
      await engine.start();
      server.failFetchChats = true;
      engine.apply(ChatPatched<Chat>('c1', (c) => c));
      await pump();
      expect(errors.single, isStateError);
      server.failFetchChats = false;
      engine.apply(ChatPatched<Chat>('c1', (c) => c));
      await pump();
      expect(engine.chat('c1'), isNotNull);
    });

    test('ERR-5 an answer after dispose is dropped', () async {
      create(chatsNamed(8));
      await engine.start();
      server
        ..chatGate = Completer<void>()
        ..failFetchChats = true;
      engine.apply(ChatPatched<Chat>('c1', (c) => c));
      await pump();
      engine.dispose();
      server.chatGate!.complete();
      await pump();
      expect(errors, isEmpty);
      // And a request that was only waiting to be sent is not sent.
      final other = engineFor(server)
        ..apply(ChatPatched<Chat>('c2', (c) => c))
        ..dispose();
      await pump();
      expect(server.chatRequests, hasLength(1));
      expect(other.isDisposed, isTrue);
    });
  });

  group('SYN-4', () {
    test('merge keeps what must not go back, for updates and pages', () async {
      create(
        [const Chat('a', 50, read: 3), const Chat('b', 40, read: 1)],
        merge: (current, incoming) =>
            incoming.copyWith(read: max(current.read, incoming.read)),
      );
      await engine.start();
      engine.apply(const ChatsUpserted([Chat('a', 50, read: 7)]));
      // Out of order: an older read position arrives later.
      engine.apply(const ChatsUpserted([Chat('a', 60, read: 5)]));
      expect(engine.chat('a')!.read, 7);
      expect(engine.chat('a')!.order, 60, reason: 'the rest is taken');
      // A new chat has nothing to merge with.
      engine.apply(const ChatsUpserted([Chat('n', 1, read: 2)]));
      expect(engine.chat('n')!.read, 2);
    });

    test('a copy with an older revision is dropped; an equal one is taken',
        () async {
      create([const Chat('a', 50, version: 5)]);
      await engine.start();
      engine.apply(const ChatsUpserted([Chat('a', 50, version: 4, rev: 1)]));
      expect(engine.chat('a')!.rev, 0);
      engine.apply(const ChatsUpserted([Chat('a', 50, version: 5, rev: 2)]));
      expect(engine.chat('a')!.rev, 2);
      engine.apply(const ChatsUpserted([Chat('a', 50, version: 6, rev: 3)]));
      expect(engine.chat('a')!.rev, 3);
      // Without a revision on one side the last copy wins.
      engine.apply(const ChatsUpserted([Chat('a', 50, rev: 4)]));
      expect(engine.chat('a')!.rev, 4);
      engine.apply(const ChatsUpserted([Chat('a', 50, version: 1, rev: 5)]));
      expect(engine.chat('a')!.rev, 5);
    });
  });

  group('SYN-7', () {
    test('everything that arrives in one turn is one change', () async {
      create(chatsNamed(8), pageSize: 8);
      await engine.start();
      final recorder = Recorder(main);
      for (var i = 0; i < 500; i++) {
        engine.apply(ChatsUpserted([Chat('c${i % 8 + 1}', 1000 + i)]));
      }
      await pump();
      expect(recorder.changes, hasLength(1));
      expect(recorder.mistakes, isEmpty);
      expect(ids(recorder.mirror), ids(main.chats));
      expect(ids(main.chats).first, 'c4', reason: '499 % 8 + 1');
      await recorder.cancel();
    });

    test('reading the chats in between is never behind', () async {
      create(chatsNamed(8));
      await engine.start();
      final recorder = Recorder(main);
      engine.apply(const ChatsUpserted([Chat('n1', 900)]));
      expect(ids(main.chats).first, 'n1');
      engine.apply(const ChatsUpserted([Chat('n2', 901)]));
      expect(ids(main.chats).first, 'n2');
      await pump();
      expect(recorder.changes, hasLength(2));
      expect(recorder.mistakes, isEmpty);
      await recorder.cancel();
    });

    test('a batch window: the first update at once, the rest together', () {
      fakeAsync((async) {
        final server = FakeChats(chatsNamed(8));
        final engine = engineFor(
          server,
          pageSize: 8,
          batchWindow: const Duration(milliseconds: 500),
        );
        final main = engine.view(ChatListId.main);
        final changes = <ChatListChange<Chat>>[];
        main.changes.listen(changes.add);
        unawaited(engine.start());
        async.flushMicrotasks();
        expect(changes, hasLength(1)); // the first page
        async.elapse(const Duration(seconds: 1));

        // 500 updates in one second, one every 2 ms.
        for (var i = 0; i < 500; i++) {
          engine.apply(ChatsUpserted([Chat('c${i % 8 + 1}', 1000 + i)]));
          async.elapse(const Duration(milliseconds: 2));
        }
        async.elapse(const Duration(seconds: 1));
        expect(changes.length - 1, inInclusiveRange(2, 3));
        expect(changes[1].ops, hasLength(2), reason: 'the first one alone');
        expect(ids(changes.last.chats).first, 'c4');

        // After a quiet time the next update shows at once again.
        engine.apply(const ChatsUpserted([Chat('late', 9999)]));
        async.flushMicrotasks();
        expect(ids(changes.last.chats).first, 'late');
        engine.dispose();
        async.elapse(const Duration(seconds: 5));
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('a batch window does not hold back a page or a local change', () {
      fakeAsync((async) {
        final server = FakeChats(chatsNamed(8));
        final engine = engineFor(
          server,
          batchWindow: const Duration(milliseconds: 500),
        );
        final main = engine.view(ChatListId.main);
        final changes = <ChatListChange<Chat>>[];
        main.changes.listen(changes.add);
        unawaited(engine.start());
        async.flushMicrotasks();
        engine.apply(const ChatsUpserted([Chat('n', 900)]));
        async.flushMicrotasks();
        expect(changes, hasLength(1), reason: 'the window is open');
        unawaited(main.loadMore());
        async.flushMicrotasks();
        expect(changes, hasLength(2));
        expect(ids(changes.last.chats), contains('n'));
        engine.update('c8', (c) => c.copyWith(rev: 1));
        async.flushMicrotasks();
        expect(changes, hasLength(3));
        engine.dispose();
      });
    });
  });
}
