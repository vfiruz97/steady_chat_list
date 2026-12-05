import 'dart:math';

import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late FakeChats server;
  late ChatListEngine<Chat> engine;
  late ChatFolderView<Chat> main;
  late Recorder recorder;

  Future<void> create(Iterable<Chat> chats, {int pageSize = 3}) async {
    server = FakeChats(chats);
    engine = engineFor(server, pageSize: pageSize);
    main = engine.view(ChatListId.main);
    recorder = Recorder(main);
    await engine.start();
    await pump();
  }

  /// Applies [update] and returns the steps it caused (empty: no change).
  Future<List<String>> after(ChatListUpdate<Chat> update) async {
    final before = recorder.changes.length;
    engine.apply(update);
    await pump();
    expect(recorder.changes.length - before, lessThanOrEqualTo(1));
    return recorder.changes.length == before ? [] : recorder.lastOps;
  }

  tearDown(() async {
    expect(recorder.mistakes, isEmpty);
    expect(ids(recorder.mirror), ids(main.chats));
    await recorder.cancel();
    engine.dispose();
  });

  group('VIE-1', () {
    test('the first page is one reset, without steps', () async {
      await create(chatsNamed(8));
      final change = recorder.changes.single;
      expect(change.isReset, isTrue);
      expect(change.ops, isEmpty);
      expect(ids(change.chats), ['c8', 'c7', 'c6']);
      expect(change.chats, same(main.chats));
      expect('$change', 'ChatListChange(reset, 3)');
    });

    test('an empty first page reports nothing', () async {
      await create(const []);
      expect(recorder.changes, isEmpty);
      expect(main.loadState.isComplete, isTrue);
    });

    test('a later page is insertions from the top down', () async {
      await create(chatsNamed(8));
      await main.loadMore();
      await pump();
      expect(recorder.changes, hasLength(2));
      expect(recorder.lastOps, ['insert(3)', 'insert(4)', 'insert(5)']);
      expect('${recorder.changes.last}',
          'ChatListChange([insert(3), insert(4), insert(5)])');
    });

    test('a new message is one move to the top and an update', () async {
      await create(chatsNamed(8));
      expect(
        await after(const ChatsUpserted([Chat('c6', 900, rev: 1)])),
        ['move(2 → 0)', 'update(0)'],
      );
      final update = recorder.changes.last.ops.last as ChatRowUpdated<Chat>;
      expect(update.chat.rev, 1);
      expect(update.previous.rev, 0);
    });

    test('a chat that sinks is one move, whatever it passes', () async {
      await create(chatsNamed(8), pageSize: 8);
      // The test adapter counts the sort value as content, so the row is
      // also updated.
      expect(
        await after(const ChatsUpserted([Chat('c8', 15)])),
        ['move(0 → 6)', 'update(6)'],
      );
      expect(ids(main.chats).last, 'c1');
    });

    test('a new chat is one insertion', () async {
      await create(chatsNamed(8));
      expect(await after(const ChatsUpserted([Chat('n', 75)])), ['insert(1)']);
    });

    test('a removed chat is one removal with the chat it showed', () async {
      await create(chatsNamed(8));
      expect(await after(const ChatsRemoved(['c7'])), ['remove(1)']);
      expect(recorder.changes.last.ops.single.chat.id, 'c7');
    });

    test('a chat the user left is a removal', () async {
      await create(chatsNamed(8));
      expect(
        await after(ChatPatched<Chat>('c8', (c) => c.copyWith(left: true))),
        ['remove(0)'],
      );
    });

    test('a chat that sinks below the loaded pages is a removal', () async {
      await create(chatsNamed(8));
      expect(await after(const ChatsUpserted([Chat('c7', 5)])), ['remove(1)']);
    });

    test('two chats that swap are one move', () async {
      await create(chatsNamed(8));
      expect(
        await after(const ChatsUpserted([Chat('c8', 70), Chat('c7', 80)])),
        ['move(1 → 0)', 'update(0)', 'update(1)'],
      );
      expect(ids(main.chats), ['c7', 'c8', 'c6']);
    });

    test('one batch: removals first, then moves, insertions, updates',
        () async {
      await create(chatsNamed(8), pageSize: 8);
      // c8 c7 c6 c5 c4 c3 c2 c1
      final ops = await after(
        const ChatsUpserted([
          Chat('c7', 70, left: true), // leaves
          Chat('c2', 20, left: true), // leaves
          Chat('c1', 100), // bottom to top
          Chat('c5', 50, rev: 1), // content only
          Chat('n1', 85), // new, near the top
          Chat('n2', 1), // new, at the bottom
        ]),
      );
      expect(ops, [
        'remove(6)',
        'remove(1)',
        'move(5 → 0)',
        'insert(1)',
        'insert(7)',
        'update(0)',
        'update(4)',
      ]);
      expect(
        ids(main.chats),
        ['c1', 'n1', 'c8', 'c6', 'c5', 'c4', 'c3', 'n2'],
      );
    });

    test('many chats change place in one batch: one step each at most',
        () async {
      await create(chatsNamed(8), pageSize: 8);
      // Reverse the order of four of them.
      final ops = await after(
        const ChatsUpserted([
          Chat('c8', 11),
          Chat('c7', 12),
          Chat('c2', 77),
          Chat('c1', 78),
        ]),
      );
      expect(ops.where((op) => op.startsWith('move')).length,
          lessThanOrEqualTo(4));
      expect(
        ids(main.chats),
        ['c1', 'c2', 'c6', 'c5', 'c4', 'c3', 'c7', 'c8'],
      );
    });

    test('archiving a chat removes it here and inserts it there, at once',
        () async {
      await create([...chatsNamed(3), ...chatsNamed(2, archived: true)]);
      final archive = engine.view(ChatListId.archive);
      await archive.loadMore();
      final other = Recorder(archive);
      expect(
        await after(ChatPatched<Chat>('c2', (c) => c.copyWith(archived: true))),
        ['remove(1)'],
      );
      // c2 and a2 have the same sort value: the id decides.
      expect(other.lastOps, ['insert(0)']);
      expect(ids(archive.chats), ['c2', 'a2', 'a1']);
      expect(other.mistakes, isEmpty);
      await other.cancel();
    });

    test('a page shows the chats that waited below the frontier', () async {
      await create(chatsNamed(8));
      expect(
          await after(const ChatsUpserted([Chat('c2', 20, rev: 1)])), isEmpty);
      await main.loadAll();
      await pump();
      expect(ids(main.chats), ['c8', 'c7', 'c6', 'c5', 'c4', 'c3', 'c2', 'c1']);
      expect(
        recorder.changes.expand((change) => change.ops),
        everyElement(isA<ChatRowInserted<Chat>>()),
      );
    });

    test('a page that changes a chat already shown reports the update',
        () async {
      await create(chatsNamed(8));
      // The server changed c8 meanwhile and returns it again as a stray.
      server.strays = [const Chat('c8', 80, rev: 5)];
      await main.loadMore();
      await pump();
      expect(
        recorder.lastOps,
        ['insert(3)', 'insert(4)', 'insert(5)', 'update(0)'],
      );
    });
  });

  group('VIE-2', () {
    test('a change of content only is one update and no move', () async {
      await create(chatsNamed(8));
      expect(
        await after(const ChatsUpserted([Chat('c7', 70, rev: 1)])),
        ['update(1)'],
      );
    });

    test('a new sort value between the same neighbours is no move', () async {
      await create(chatsNamed(8));
      expect(await after(const ChatsUpserted([Chat('c7', 75)])), ['update(1)']);
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
    });
  });

  group('VIE-3', () {
    test('an equal chat reports nothing and keeps the same list', () async {
      await create(chatsNamed(8));
      final rows = main.chats;
      expect(await after(const ChatsUpserted([Chat('c7', 70)])), isEmpty);
      expect(await after(const ChatsRemoved(['unknown'])), isEmpty);
      expect(await after(ChatPatched<Chat>('unknown', (c) => c)), isEmpty);
      expect(main.chats, same(rows));
    });

    test('a change of a chat that is not shown reports nothing', () async {
      await create([...chatsNamed(8), ...chatsNamed(2, archived: true)]);
      final rows = main.chats;
      expect(
          await after(const ChatsUpserted([Chat('c1', 10, rev: 3)])), isEmpty);
      expect(
        await after(const ChatsUpserted([Chat('a1', 10, archived: true)])),
        isEmpty,
      );
      expect(main.chats, same(rows));
    });

    test('every change carries the new unmodifiable list', () async {
      await create(chatsNamed(8));
      await after(const ChatsUpserted([Chat('n', 999)]));
      final change = recorder.changes.last;
      expect(change.chats, same(main.chats));
      expect(() => change.chats.clear(), throwsUnsupportedError);
    });
  });

  test('ERR-5 nothing is reported after dispose', () async {
    await create(chatsNamed(8));
    var closed = false;
    main.changes.listen((_) {}, onDone: () => closed = true);
    engine.dispose();
    engine.apply(const ChatsUpserted([Chat('n', 999)]));
    await pump();
    expect(recorder.changes, hasLength(1));
    expect(closed, isTrue);
  });

  test('random changes: the steps always lead to the rows shown', () async {
    for (var seed = 0; seed < 40; seed++) {
      final random = Random(seed);
      final all = <String, Chat>{};
      Chat make(String id) => Chat(
            id,
            random.nextInt(60),
            pin: random.nextInt(8) == 0 ? random.nextInt(3) : null,
            archived: random.nextInt(6) == 0,
            left: random.nextInt(10) == 0,
            rev: random.nextInt(3),
          );
      for (var i = 0; i < 30; i++) {
        all['c$i'] = make('c$i');
      }
      final server = FakeChats(all.values);
      final engine = engineFor(server, pageSize: 6);
      final main = engine.view(ChatListId.main);
      final archive = engine.view(ChatListId.archive);
      final recorders = [Recorder(main), Recorder(archive)];
      await engine.start();
      await archive.loadMore();

      for (var step = 0; step < 60; step++) {
        final roll = random.nextInt(10);
        if (roll == 0) {
          await (random.nextBool() ? main : archive).loadMore();
        } else if (roll == 1) {
          final gone = [
            for (var i = 0; i < 2; i++) 'c${random.nextInt(34)}',
          ];
          gone.forEach(server.chats.remove);
          engine.apply(ChatsRemoved<Chat>(gone));
        } else {
          final changed = [
            for (var i = random.nextInt(4) + 1; i > 0; i--)
              make('c${random.nextInt(34)}'),
          ];
          changed.forEach(server.put);
          engine.apply(ChatsUpserted<Chat>(changed));
        }
        await pump();
        for (final recorder in recorders) {
          expect(recorder.mistakes, isEmpty, reason: 'seed $seed step $step');
          expect(
            ids(recorder.mirror),
            ids(recorder.view.chats),
            reason: 'seed $seed step $step',
          );
          final moved = [
            for (final op in recorder.changes.isEmpty
                ? const <ChatRowOp<Chat>>[]
                : recorder.changes.last.ops)
              if (op is ChatRowMoved<Chat>) op.chat.id,
          ];
          expect(moved.toSet(), hasLength(moved.length),
              reason: 'a chat moved twice, seed $seed step $step');
        }
      }

      // With everything loaded, the views show exactly what the server has.
      await main.loadAll();
      await archive.loadAll();
      await pump();
      for (final recorder in recorders) {
        final expected = [
          for (final chat in server.chats.values)
            if (FakeChats.adapter.listOf(chat) == recorder.view.id &&
                !chat.left)
              chat,
        ]..sort((a, b) => FakeChats.adapter
            .positionOf(a)
            .compareTo(FakeChats.adapter.positionOf(b)));
        expect(ids(recorder.view.chats), ids(expected), reason: 'seed $seed');
        expect(ids(recorder.mirror), ids(expected), reason: 'seed $seed');
        expect(recorder.mistakes, isEmpty);
        await recorder.cancel();
      }
      engine.dispose();
    }
    // The shared fixture is not used by this test.
    await create(const []);
  });

  test('large batches: many chats move, leave and come in one change',
      () async {
    for (var seed = 0; seed < 12; seed++) {
      final random = Random(seed);
      Chat make(int i) => Chat(
            'c$i',
            random.nextInt(4000),
            pin: random.nextInt(40) == 0 ? random.nextInt(5) : null,
            left: random.nextInt(12) == 0,
            rev: random.nextInt(3),
          );
      final server = FakeChats([for (var i = 0; i < 300; i++) make(i)]);
      final engine = engineFor(server, pageSize: 400);
      final view = engine.view(ChatListId.main);
      final recorder = Recorder(view);
      await engine.start();
      await pump();
      for (var step = 0; step < 25; step++) {
        // From two chats to most of the list in one batch.
        final size = step.isEven ? 2 + random.nextInt(6) : random.nextInt(250);
        final changed = [
          for (var i = 0; i < size; i++) make(random.nextInt(330)),
        ];
        changed.forEach(server.put);
        engine.apply(ChatsUpserted<Chat>(changed));
        final before = recorder.changes.length;
        await pump();
        expect(recorder.changes.length - before, lessThanOrEqualTo(1));
        expect(recorder.mistakes, isEmpty, reason: 'seed $seed step $step');
        expect(
          ids(recorder.mirror),
          ids(view.chats),
          reason: 'seed $seed step $step',
        );
        if (recorder.changes.length == before) continue;
        final moved = [
          for (final op in recorder.changes.last.ops)
            if (op is ChatRowMoved<Chat>) op.chat.id,
        ];
        expect(moved.toSet(), hasLength(moved.length),
            reason: 'a chat moved twice, seed $seed step $step');
        for (final op in recorder.changes.last.ops) {
          if (op is ChatRowMoved<Chat>) expect(op.from, isNot(op.to));
        }
      }
      await recorder.cancel();
      engine.dispose();
    }
    // The shared fixture is not used by this test.
    await create(const []);
  });

  test('a change says when its rows come from a page that loaded', () async {
    final server = FakeChats(chatsNamed(8));
    final engine = engineFor(server);
    final main = engine.view(ChatListId.main);
    final folder = engine.addFolder(
      ChatListFolder<Chat>(
        id: const ChatListId('all'),
        contains: (chat) => true,
      ),
    );
    final recorder = Recorder(main);
    final inFolder = Recorder(folder);
    await engine.start();
    await pump();
    expect(recorder.changes.last.isReset, isTrue);
    expect(recorder.changes.last.fromPage, isFalse);
    await main.loadMore();
    await pump();
    expect(recorder.changes.last.fromPage, isTrue);
    expect(recorder.lastOps, ['insert(3)', 'insert(4)', 'insert(5)']);
    expect(inFolder.changes.last.fromPage, isTrue);
    server.put(const Chat('n', 900));
    engine.apply(const ChatsUpserted([Chat('n', 900)]));
    await pump();
    expect(recorder.changes.last.fromPage, isFalse);
    expect(inFolder.changes.last.fromPage, isFalse);
    server.put(const Chat('m', 950));
    await engine.refresh();
    await pump();
    expect(recorder.lastOps, ['insert(0)']);
    expect(recorder.changes.last.fromPage, isFalse);
    await recorder.cancel();
    await inFolder.cancel();
    engine.dispose();
  });
}
