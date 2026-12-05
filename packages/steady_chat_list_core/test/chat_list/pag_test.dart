import 'dart:async';

import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late FakeChats server;
  late ChatListEngine<Chat> engine;
  late ChatFolderView<Chat> main;

  void create(Iterable<Chat> chats, {int pageSize = 3}) {
    server = FakeChats(chats);
    engine = engineFor(server, pageSize: pageSize);
    main = engine.view(ChatListId.main);
  }

  tearDown(() => engine.dispose());

  test('nothing is shown or requested before start', () {
    create(chatsNamed(5));
    expect(main.chats, isEmpty);
    expect(main.loadState, const ChatListLoadState());
    expect(main.totalCount, isNull);
    expect(main.id, ChatListId.main);
    expect(server.requests, isEmpty);
    expect(engine.chat('c5'), isNull);
    expect(engine.view(ChatListId.main), same(main));
  });

  test('PAG-1 the first page shows its chats, top first', () async {
    create(chatsNamed(8));
    await engine.start();
    expect(ids(main.chats), ['c8', 'c7', 'c6']);
    expect(main.loadState.hasStarted, isTrue);
    expect(main.loadState.hasMore, isTrue);
    expect(server.requests.single.cursor, isNull);
    expect(server.requests.single.limit, 3);
    expect(engine.chat('c8')!.order, 80);
    expect(engine.chat('c1'), isNull);
  });

  test('PAG-1 the first page replaces what was known of its list only',
      () async {
    create([...chatsNamed(4), ...chatsNamed(2, archived: true)]);
    // Known before the first page: a chat the server no longer has, one it
    // still has, and one in the archive.
    engine.apply(
      const ChatsUpserted([
        Chat('gone', 999),
        Chat('c4', 1),
        Chat('a9', 5, archived: true),
      ]),
    );
    await engine.start();
    expect(ids(main.chats), ['c4', 'c3', 'c2']);
    expect(engine.chat('gone'), isNull);
    expect(engine.chat('c4')!.order, 40);
    expect(engine.chat('a9'), isNotNull);
  });

  test('PAG-1 later pages are merged below', () async {
    create(chatsNamed(8));
    await engine.start();
    await main.loadMore();
    expect(ids(main.chats), ['c8', 'c7', 'c6', 'c5', 'c4', 'c3']);
    expect(server.requests.last.cursor, isNotNull);
    await main.loadMore();
    expect(ids(main.chats), ['c8', 'c7', 'c6', 'c5', 'c4', 'c3', 'c2', 'c1']);
    expect(main.loadState.isComplete, isTrue);
  });

  test('PAG-1 a chat that moves to the top between two pages is shown once',
      () async {
    create(chatsNamed(8));
    await engine.start();
    // c4 (on the second page) gets a message: the update arrives, and the
    // server now has it at the top.
    const moved = Chat('c4', 900);
    server.put(moved);
    engine.apply(const ChatsUpserted([moved]));
    expect(ids(main.chats), ['c4', 'c8', 'c7', 'c6']);
    await main.loadAll();
    expect(
      ids(main.chats),
      ['c4', 'c8', 'c7', 'c6', 'c5', 'c3', 'c2', 'c1'],
    );
  });

  test('PAG-2 the list ends at a page without a cursor', () async {
    create(chatsNamed(3));
    await engine.start();
    expect(main.loadState.isComplete, isTrue);
    expect(main.loadState.hasMore, isFalse);
    await main.loadMore();
    await main.loadAll();
    expect(server.requests, hasLength(1));
  });

  test('PAG-2 an empty page ends the list even with a cursor', () async {
    create(chatsNamed(3));
    server.alwaysCursor = true;
    await engine.start();
    expect(main.loadState.isComplete, isFalse);
    await main.loadMore();
    expect(main.loadState.isComplete, isTrue);
    expect(ids(main.chats), ['c3', 'c2', 'c1']);
  });

  test('PAG-2 the total does not end the list (D129)', () async {
    create(chatsNamed(8));
    server.total = 3;
    await engine.start();
    expect(main.totalCount, 3);
    expect(main.chats, hasLength(3));
    expect(main.loadState.isComplete, isFalse);
    server.total = null;
    await main.loadMore();
    expect(main.chats, hasLength(6));
    expect(main.totalCount, 3, reason: 'the last known total is kept');
  });

  test('PAG-3 calls made while a page loads share one request', () async {
    create(chatsNamed(8));
    server.gate = Completer<void>();
    final loads = [main.loadMore(), main.loadMore(), engine.start()];
    await Future<void>.delayed(Duration.zero);
    expect(server.requests, hasLength(1));
    expect(main.loadState.isLoading, isTrue);
    server.gate!.complete();
    server.gate = null;
    await Future.wait(loads);
    expect(server.requests, hasLength(1));
    expect(ids(main.chats), ['c8', 'c7', 'c6']);
    expect(main.loadState.isLoading, isFalse);
  });

  test('PAG-3 start called twice is one load', () async {
    create(chatsNamed(8));
    await Future.wait([engine.start(), engine.start()]);
    await engine.start();
    expect(server.requests, hasLength(1));
  });

  group('PAG-4', () {
    setUp(() async {
      create(chatsNamed(8));
      await engine.start(); // c8 c7 c6, the frontier is c6 (60)
    });

    test('a chat below the loaded pages stays hidden until its page loads',
        () async {
      engine.apply(const ChatsUpserted([Chat('c2', 20, rev: 1)]));
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
      expect(engine.chat('c2')!.rev, 1, reason: 'known, not shown');
      await main.loadMore();
      expect(ids(main.chats), ['c8', 'c7', 'c6', 'c5', 'c4', 'c3']);
      await main.loadMore();
      expect(ids(main.chats).last, 'c1');
      expect(ids(main.chats), contains('c2'));
    });

    test('an update that lifts a chat above the loaded pages shows it', () {
      engine.apply(const ChatsUpserted([Chat('c2', 75)]));
      expect(ids(main.chats), ['c8', 'c2', 'c7', 'c6']);
    });

    test('a new chat above the loaded pages is shown', () {
      engine.apply(const ChatsUpserted([Chat('new', 1000)]));
      expect(ids(main.chats), ['new', 'c8', 'c7', 'c6']);
    });

    test('a pinned chat is shown wherever it sorts', () {
      engine.apply(const ChatsUpserted([Chat('old', 1, pin: 0)]));
      expect(ids(main.chats), ['old', 'c8', 'c7', 'c6']);
    });

    test('a shown chat that sinks below the loaded pages hides', () async {
      engine.apply(
        ChatPatched<Chat>('c7', (chat) => chat.copyWith(order: 15)),
      );
      expect(ids(main.chats), ['c8', 'c6']);
      server.put(const Chat('c7', 15));
      await main.loadAll();
      expect(
        ids(main.chats),
        ['c8', 'c6', 'c5', 'c4', 'c3', 'c2', 'c7', 'c1'],
      );
    });

    test('the chat at the frontier stays shown, and rising keeps it', () {
      engine.apply(const ChatsUpserted([Chat('c6', 60, rev: 1)]));
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
      engine.apply(const ChatsUpserted([Chat('c6', 600)]));
      expect(ids(main.chats), ['c6', 'c8', 'c7']);
      // The frontier did not rise with it.
      engine.apply(const ChatsUpserted([Chat('x', 65)]));
      expect(ids(main.chats), ['c6', 'c8', 'c7', 'x']);
    });

    test('once the list is complete every chat is shown', () async {
      await main.loadAll();
      engine.apply(const ChatsUpserted([Chat('oldest', 1)]));
      expect(ids(main.chats).last, 'oldest');
    });
  });

  test(
      'PAG-4 the frontier is the lowest chat of a page, not its last row '
      '(a draft lifts a chat the server sorts low)', () async {
    // The server sorts d by its last message (35), the client by its
    // draft (500): d is the last row of the first page and the top row
    // on screen.
    create([
      ...chatsNamed(8),
      const Chat('d', 500, serverOrder: 65),
    ]);
    await engine.start();
    expect(ids(main.chats), ['d', 'c8', 'c7']);
    // A chat between c7 (70) and d (500) is above everything loaded.
    engine.apply(const ChatsUpserted([Chat('x', 90)]));
    expect(ids(main.chats), ['d', 'x', 'c8', 'c7']);
    // A chat below c7 is not.
    engine.apply(const ChatsUpserted([Chat('y', 66)]));
    expect(ids(main.chats), ['d', 'x', 'c8', 'c7']);
  });

  test('PAG-4 a page of pinned chats only shows no unpinned chat yet',
      () async {
    create([
      const Chat('p1', 5, pin: 0),
      const Chat('p2', 6, pin: 1),
      ...chatsNamed(3),
    ], pageSize: 2);
    await engine.start();
    expect(ids(main.chats), ['p1', 'p2']);
    engine.apply(const ChatsUpserted([Chat('new', 1000)]));
    expect(ids(main.chats), ['p1', 'p2']);
    await main.loadMore();
    expect(ids(main.chats), ['p1', 'p2', 'new', 'c3', 'c2']);
  });

  test('PAG-5 a row of another list in a page goes to its own list', () async {
    create(chatsNamed(8));
    server.strays = [const Chat('a1', 999, archived: true)];
    await engine.start();
    expect(ids(main.chats), ['c8', 'c7', 'c6']);
    expect(engine.chat('a1'), isNotNull);
    // It did not move the frontier of the main list either.
    engine.apply(const ChatsUpserted([Chat('x', 65)]));
    expect(ids(main.chats), ['c8', 'c7', 'x', 'c6']);
  });

  test('PAG-5 a page corrects a chat that moved to the other list', () async {
    create(chatsNamed(4));
    await engine.start();
    await main.loadMore();
    expect(ids(main.chats), contains('c1'));
    // The next archive page says c1 is archived now.
    final archive = engine.view(ChatListId.archive);
    server.put(const Chat('c1', 10, archived: true));
    await archive.loadMore();
    expect(ids(main.chats), isNot(contains('c1')));
    expect(ids(archive.chats), ['c1']);
  });

  test('the archive pages on its own', () async {
    create([...chatsNamed(4), ...chatsNamed(5, archived: true)]);
    final archive = engine.view(ChatListId.archive);
    await engine.start();
    expect(archive.chats, isEmpty);
    expect(archive.loadState.hasStarted, isFalse);
    await archive.loadMore();
    expect(ids(archive.chats), ['a5', 'a4', 'a3']);
    expect(server.requests.last.list, ChatListId.archive);
    expect(server.requests.last.cursor, isNull);
    expect(ids(main.chats), ['c4', 'c3', 'c2']);
    await archive.loadAll();
    expect(archive.chats, hasLength(5));
    expect(main.loadState.isComplete, isFalse);
  });

  test('a chat the user left is not shown', () async {
    create([...chatsNamed(3), const Chat('left', 999, left: true)]);
    await engine.start();
    expect(ids(main.chats), ['c3', 'c2', 'c1']);
    engine.apply(ChatPatched<Chat>('c2', (chat) => chat.copyWith(left: true)));
    expect(ids(main.chats), ['c3', 'c1']);
    expect(engine.chat('c2'), isNotNull);
  });

  test('apply: upsert, patch and remove', () async {
    create(chatsNamed(3));
    await engine.start();
    engine.apply(const ChatsUpserted([Chat('c1', 100), Chat('n', 50)]));
    expect(ids(main.chats), ['c1', 'n', 'c3', 'c2']);
    engine.apply(ChatPatched<Chat>('c2', (chat) => chat.copyWith(order: 200)));
    expect(ids(main.chats), ['c2', 'c1', 'n', 'c3']);
    engine.apply(ChatPatched<Chat>('unknown', (chat) => chat));
    engine.apply(const ChatsRemoved(['c1', 'unknown']));
    expect(ids(main.chats), ['c2', 'n', 'c3']);
    expect(engine.chat('c1'), isNull);
  });

  test('VIE-3 chats is the same unmodifiable list until something changes',
      () async {
    create(chatsNamed(3));
    await engine.start();
    final rows = main.chats;
    expect(main.chats, same(rows));
    expect(() => rows.add(const Chat('x', 1)), throwsUnsupportedError);
    engine.apply(const ChatsUpserted([Chat('x', 1)]));
    expect(main.chats, isNot(same(rows)));
    expect(ids(rows), ['c3', 'c2', 'c1'], reason: 'the old snapshot stays');
  });

  test('loadStates reports every change once', () async {
    create(chatsNamed(4));
    final states = <ChatListLoadState>[];
    final subscription = main.loadStates.listen(states.add);
    await engine.start();
    await main.loadMore();
    await Future<void>.delayed(Duration.zero);
    expect(states, const [
      ChatListLoadState(isLoading: true),
      ChatListLoadState(hasStarted: true),
      ChatListLoadState(hasStarted: true, isLoading: true),
      ChatListLoadState(hasStarted: true, isComplete: true),
    ]);
    expect(states.toSet(), hasLength(4));
    expect('${states[1]}', 'ChatListLoadState(started)');
    expect('${states[3]}', 'ChatListLoadState(started, complete)');
    expect(
      '${const ChatListLoadState(isLoading: true, error: 'x')}',
      'ChatListLoadState(not started, loading, error: x)',
    );
    await subscription.cancel();
  });
}
