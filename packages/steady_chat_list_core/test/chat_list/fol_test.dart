import 'dart:async';

import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

import 'support.dart';

const work = ChatListId('work');
const unreadOnly = ChatListId('unread');

ChatListFolder<Chat> workFolder({List<ChatListId>? lists}) => ChatListFolder(
      id: work,
      contains: (chat) => chat.work,
      lists: lists ?? const [ChatListId.main],
      pinRank: (chat) => chat.workPin,
    );

void main() {
  late FakeChats server;
  late ChatListEngine<Chat> engine;
  late ChatFolderView<Chat> main;

  void create(Iterable<Chat> chats, {int pageSize = 3}) {
    server = FakeChats(chats);
    engine = engineFor(server, pageSize: pageSize);
    main = engine.view(ChatListId.main);
  }

  /// c1..c8, the even ones in the work folder.
  List<Chat> mixed() => [
        for (final chat in chatsNamed(8))
          chat.copyWith(work: int.parse(chat.id.substring(1)).isEven),
      ];

  tearDown(() => engine.dispose());

  group('a folder', () {
    test('shows its chats among the loaded ones, sorted like the list',
        () async {
      create(mixed());
      final folder = engine.addFolder(workFolder());
      expect(identical(engine.view(work), folder), isTrue);
      expect(folder.id, work);
      expect(folder.chats, isEmpty);
      expect(folder.loadState, const ChatListLoadState());
      await engine.start();
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
      expect(ids(folder.chats), ['c8', 'c6']);
    });

    test('added after the chats are loaded shows them at once', () async {
      create(mixed());
      await engine.start();
      final folder = engine.addFolder(workFolder());
      expect(ids(folder.chats), ['c8', 'c6']);
      expect(folder.loadState, const ChatListLoadState(hasStarted: true));
    });

    test('FOL-1 FOL-4 a chat enters and leaves as it changes', () async {
      create(mixed());
      await engine.start();
      final folder = engine.addFolder(workFolder());
      final recorder = Recorder(folder);
      engine.apply(ChatPatched<Chat>('c7', (c) => c.copyWith(work: true)));
      expect(ids(folder.chats), ['c8', 'c7', 'c6']);
      engine.apply(ChatPatched<Chat>('c8', (c) => c.copyWith(work: false)));
      expect(ids(folder.chats), ['c7', 'c6']);
      engine.apply(ChatPatched<Chat>('c6', (c) => c.copyWith(order: 900)));
      expect(ids(folder.chats), ['c6', 'c7']);
      engine.apply(const ChatsRemoved(['c6']));
      expect(ids(folder.chats), ['c7']);
      // A change of a chat outside the folder reports nothing.
      await pump();
      final before = recorder.changes.length;
      engine.apply(ChatPatched<Chat>('c8', (c) => c.copyWith(rev: 5)));
      await pump();
      expect(recorder.changes, hasLength(before));
      expect(recorder.mistakes, isEmpty);
      expect(ids(recorder.mirror), ['c7']);
      await recorder.cancel();
    });

    test('ORD-4 has its own pins, not those of the list', () async {
      create([
        const Chat('a', 80, work: true),
        const Chat('b', 70, work: true, pin: 0), // pinned in main
        const Chat('c', 60, work: true, workPin: 1),
        const Chat('d', 50, work: true, workPin: 0),
        const Chat('e', 40),
      ], pageSize: 10);
      await engine.start();
      expect(ids(main.chats), ['b', 'a', 'c', 'd', 'e']);
      final folder = engine.addFolder(workFolder());
      expect(ids(folder.chats), ['d', 'c', 'a', 'b']);
      // Without pinRank nothing is pinned.
      final plain = engine.addFolder(
        ChatListFolder<Chat>(id: unreadOnly, contains: (chat) => chat.work),
      );
      expect(ids(plain.chats), ['a', 'b', 'c', 'd']);
    });

    test('a chat pinned in the folder is shown wherever it sorts', () async {
      create([
        ...mixed(),
        const Chat('deep', 1, work: true, workPin: 0),
      ]);
      await engine.start();
      final folder = engine.addFolder(workFolder());
      engine.apply(
          const ChatsUpserted([Chat('deep', 1, work: true, workPin: 0)]));
      expect(ids(folder.chats), ['deep', 'c8', 'c6']);
      expect(ids(main.chats), isNot(contains('deep')));
    });

    test('PAG-4 a chat below the loaded pages is not shown', () async {
      create(mixed());
      await engine.start();
      final folder = engine.addFolder(workFolder());
      engine.apply(const ChatsUpserted([Chat('low', 15, work: true)]));
      expect(ids(folder.chats), ['c8', 'c6']);
      await folder.loadAll();
      expect(ids(folder.chats), ['c8', 'c6', 'c4', 'c2', 'low']);
    });
  });

  group('PAG-7 paging a folder', () {
    test('loadMore pages the list and the state follows it', () async {
      create(mixed());
      final folder = engine.addFolder(workFolder());
      final states = <ChatListLoadState>[];
      folder.loadStates.listen(states.add);
      await folder.loadMore();
      expect(ids(folder.chats), ['c8', 'c6']);
      expect(folder.loadState.hasStarted, isTrue);
      expect(folder.loadState.isComplete, isFalse);
      expect(folder.totalCount, isNull);
      await folder.loadMore();
      expect(ids(folder.chats), ['c8', 'c6', 'c4']);
      await folder.loadMore();
      expect(ids(folder.chats), ['c8', 'c6', 'c4', 'c2']);
      expect(folder.loadState.isComplete, isTrue);
      expect(folder.totalCount, 4);
      await folder.loadMore();
      expect(server.requests, hasLength(3));
      await pump();
      expect(states.first.isLoading, isTrue);
      expect(states.last, folder.loadState);
    });

    test('a failed page shows in the state of the folder', () async {
      create(mixed());
      final folder = engine.addFolder(workFolder());
      server.failNext = 1;
      await folder.loadMore();
      expect(folder.loadState.error, isStateError);
      await folder.loadMore();
      expect(folder.loadState.error, isNull);
      expect(ids(folder.chats), ['c8', 'c6']);
    });

    test('over two lists: shown as far as both are loaded', () async {
      create([
        for (final chat in chatsNamed(6)) chat.copyWith(work: true),
        // a1..a6 sort between: order 15, 25, ...
        for (var i = 1; i <= 6; i++)
          Chat('a$i', i * 10 + 5, archived: true, work: true),
      ], pageSize: 2);
      final folder = engine.addFolder(
        workFolder(lists: const [ChatListId.main, ChatListId.archive]),
      );
      await engine.start();
      expect(folder.chats, isEmpty, reason: 'the archive is not loaded');
      expect(folder.loadState.hasStarted, isFalse);
      await folder.loadMore(); // the first archive page
      // main reaches c5 (50), the archive a5 (55): shown down to 55.
      expect(ids(folder.chats), ['a6', 'c6', 'a5']);
      await folder.loadMore(); // the archive holds back: its next page
      expect(server.requests.last.list, ChatListId.archive);
      expect(ids(folder.chats), ['a6', 'c6', 'a5', 'c5']);
      await folder.loadMore(); // now main does
      expect(server.requests.last.list, ChatListId.main);
      expect(ids(folder.chats), ['a6', 'c6', 'a5', 'c5', 'a4', 'c4', 'a3']);
      await folder.loadAll();
      expect(folder.chats, hasLength(12));
      expect(folder.loadState.isComplete, isTrue);
      await folder.loadMore();
      expect(folder.chats, hasLength(12));
    });

    test('a list with only pinned chats loaded holds every row back', () async {
      create([
        const Chat('p1', 1, pin: 0, work: true),
        const Chat('p2', 2, pin: 1, work: true),
        const Chat('c', 50, work: true),
        const Chat('a', 40, archived: true, work: true),
      ], pageSize: 2);
      final folder = engine.addFolder(
        workFolder(lists: const [ChatListId.archive, ChatListId.main]),
      );
      await folder.loadMore();
      expect(folder.chats, isEmpty);
      await folder.loadMore();
      expect(server.requests.last.list, ChatListId.main);
      expect(ids(folder.chats), ['c', 'a', 'p2', 'p1']);
    });

    test('CAC-1 a folder shows the saved chats too', () async {
      server = FakeChats(mixed())..gate = Completer<void>();
      engine = engineFor(
        server,
        store: InMemoryChatListStore<Chat>(
          ChatListSnapshot(
            chats: const [Chat('s1', 10, work: true), Chat('s2', 20)],
            savedAt: DateTime.utc(2026),
          ),
        ),
      );
      final folder = engine.addFolder(workFolder());
      final recorder = Recorder(folder);
      final start = engine.start();
      expect(ids(folder.chats), ['s1']);
      server.gate!.complete();
      await start;
      await pump();
      expect(ids(folder.chats), ['c8', 'c6']);
      expect(recorder.changes.every((change) => change.isReset), isTrue);
      await recorder.cancel();
    });

    test('SYN-5 a reload of the list resets the folder', () async {
      create(mixed());
      final folder = engine.addFolder(workFolder());
      await folder.loadAll();
      server.chats.remove('c8');
      final recorder = Recorder(folder);
      await engine.reload();
      await pump();
      expect(ids(folder.chats), ['c6']);
      expect(recorder.changes.single.isReset, isTrue);
      await recorder.cancel();
    });
  });

  group('changing folders', () {
    test('adding a folder again changes it and reports the steps', () async {
      create(mixed(), pageSize: 10);
      await engine.start();
      final folder = engine.addFolder(workFolder());
      final recorder = Recorder(folder);
      final same = engine.addFolder(
        ChatListFolder<Chat>(id: work, contains: (chat) => !chat.work),
      );
      expect(identical(same, folder), isTrue);
      expect(ids(folder.chats), ['c7', 'c5', 'c3', 'c1']);
      await pump();
      expect(recorder.changes.single.isReset, isFalse);
      expect(recorder.mistakes, isEmpty);
      expect(ids(recorder.mirror), ['c7', 'c5', 'c3', 'c1']);
      await recorder.cancel();
    });

    test('removeFolder ends the streams of its view', () async {
      create(mixed());
      await engine.start();
      final folder = engine.addFolder(workFolder());
      var done = 0;
      folder.changes.listen(null, onDone: () => done++);
      folder.loadStates.listen(null, onDone: () => done++);
      folder.unreadChanges.listen(null, onDone: () => done++);
      engine
        ..removeFolder(work)
        ..removeFolder(work);
      await pump();
      expect(done, 3);
      engine.apply(const ChatsUpserted([Chat('n', 900, work: true)]));
      await main.loadMore();
      // The id is free again, as a folder.
      expect(ids(engine.addFolder(workFolder()).chats), contains('n'));
    });

    test('ids that can not be folders are refused', () {
      create(mixed());
      engine.view(const ChatListId('server-list'));
      bool all(Chat chat) => true;
      for (final folder in [
        ChatListFolder<Chat>(id: ChatListId.main, contains: all),
        ChatListFolder<Chat>(id: ChatListId.archive, contains: all),
        ChatListFolder<Chat>(
            id: const ChatListId('server-list'), contains: all),
        ChatListFolder<Chat>(id: work, contains: all, lists: const []),
        ChatListFolder<Chat>(id: work, contains: all, lists: const [work]),
      ]) {
        expect(() => engine.addFolder(folder), throwsArgumentError);
      }
      engine.addFolder(workFolder());
      expect(
        () => engine.addFolder(
          ChatListFolder<Chat>(
              id: unreadOnly, contains: all, lists: const [work]),
        ),
        throwsArgumentError,
      );
    });

    test('ERR-5 after dispose a folder is empty and ended', () async {
      create(mixed());
      await engine.start();
      final kept = engine.addFolder(workFolder());
      engine.dispose();
      expect(identical(engine.addFolder(workFolder()), kept), isTrue);
      final late = engine.addFolder(
        ChatListFolder<Chat>(id: unreadOnly, contains: (chat) => true),
      );
      expect(late.chats, isEmpty);
      expect(await late.changes.toList(), isEmpty);
      await late.loadMore();
      await late.loadAll();
    });
  });

  group('FOL-2 FOL-3 unread', () {
    List<Chat> chats() => const [
          Chat('a', 80, unread: 3),
          Chat('b', 70, unread: 5, muted: true),
          Chat('c', 60, marked: true),
          Chat('d', 50, marked: true, muted: true),
          Chat('e', 40),
          Chat('f', 30, unread: 2, work: true),
          Chat('x', 20, unread: 9, archived: true),
        ];

    test('counts chats, muted chats and messages of the list', () async {
      create(chats(), pageSize: 10);
      expect(main.unread, const ChatListUnread());
      expect(main.unread.isEmpty, isTrue);
      await engine.start();
      expect(
        main.unread,
        const ChatListUnread(chats: 3, mutedChats: 2, messages: 6),
      );
      expect(main.unread.isEmpty, isFalse);
      expect(
        '${main.unread}',
        'ChatListUnread(3 chats, 2 muted, 6 messages)',
      );
      expect(main.unread.hashCode, main.unread.hashCode);
      final archive = engine.view(ChatListId.archive);
      expect(archive.unread, const ChatListUnread());
      await archive.loadMore();
      expect(archive.unread, const ChatListUnread(chats: 1, messages: 9));
    });

    test('of a folder counts its chats only', () async {
      create(chats(), pageSize: 10);
      await engine.start();
      final folder = engine.addFolder(workFolder());
      expect(folder.unread, const ChatListUnread(chats: 1, messages: 2));
    });

    test('counts loaded chats that are not shown yet', () async {
      create(chats(), pageSize: 2);
      await engine.start();
      expect(main.unread.chats, 1);
      engine.apply(const ChatsUpserted([Chat('low', 1, unread: 1)]));
      expect(ids(main.chats), isNot(contains('low')));
      expect(main.unread.chats, 2);
    });

    test('unreadChanges reports every new count, and only those', () async {
      create(chats(), pageSize: 10);
      await engine.start();
      final seen = <ChatListUnread>[];
      final subscription = main.unreadChanges.listen(seen.add);
      engine.apply(ChatPatched<Chat>('a', (c) => c.copyWith(unread: 0)));
      await pump();
      expect(
          seen, [const ChatListUnread(chats: 2, mutedChats: 2, messages: 3)]);
      engine.apply(ChatPatched<Chat>('e', (c) => c.copyWith(rev: 1)));
      await pump();
      expect(seen, hasLength(1));
      engine.apply(ChatPatched<Chat>('b', (c) => c.copyWith(muted: false)));
      await pump();
      expect(seen.last,
          const ChatListUnread(chats: 3, mutedChats: 1, messages: 8));
      expect(main.unread, seen.last);
      await subscription.cancel();
      engine.apply(ChatPatched<Chat>('e', (c) => c.copyWith(unread: 1)));
      expect(main.unread.chats, 4);
    });

    test('an unread-only folder loses a chat when it is read', () async {
      create(chats(), pageSize: 10);
      await engine.start();
      final folder = engine.addFolder(
        ChatListFolder<Chat>(
          id: unreadOnly,
          contains: FakeChats.adapter.isUnread,
        ),
      );
      expect(ids(folder.chats), ['a', 'b', 'c', 'd', 'f']);
      engine.apply(ChatPatched<Chat>('a', (c) => c.copyWith(unread: 0)));
      expect(ids(folder.chats), ['b', 'c', 'd', 'f']);
    });
  });
}
