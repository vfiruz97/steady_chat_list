import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late ChatListEngine<Chat> engine;
  late ChatFolderView<Chat> main;

  Future<void> create(Iterable<Chat> chats) async {
    engine = engineFor(FakeChats(chats), pageSize: 50);
    main = engine.view(ChatListId.main);
    await engine.start();
  }

  tearDown(() => engine.dispose());

  test('ORD-1 pinned by rank, then the others newest first, ties by id',
      () async {
    await create(const [
      Chat('old', 10),
      Chat('tie-a', 50),
      Chat('tie-b', 50),
      Chat('new', 90),
      Chat('pin-2', 5, pin: 2),
      Chat('pin-1', 99, pin: 1),
    ]);
    expect(
      ids(main.chats),
      ['pin-1', 'pin-2', 'new', 'tie-b', 'tie-a', 'old'],
    );
  });

  test('ORD-1 two chats of the same second keep one order', () async {
    for (var run = 0; run < 3; run++) {
      final chats = [
        const Chat('a', 50),
        const Chat('b', 50),
        const Chat('c', 50)
      ];
      await create(run.isEven ? chats : chats.reversed);
      expect(ids(main.chats), ['c', 'b', 'a']);
      engine.dispose();
    }
    await create(const []);
  });

  test('ORD-2 a draft lifts an old chat, and clearing it returns the chat',
      () async {
    await create(chatsNamed(4));
    // The app's order value is the newest of the message and the draft.
    engine.apply(ChatPatched<Chat>('c1', (c) => c.copyWith(order: 500)));
    expect(ids(main.chats), ['c1', 'c4', 'c3', 'c2']);
    engine.apply(ChatPatched<Chat>('c1', (c) => c.copyWith(order: 10)));
    expect(ids(main.chats), ['c4', 'c3', 'c2', 'c1']);
  });

  test('ORD-2 deleting the top message sinks the chat to its older one',
      () async {
    await create(chatsNamed(4));
    engine.apply(ChatPatched<Chat>('c4', (c) => c.copyWith(order: 25)));
    expect(ids(main.chats), ['c3', 'c4', 'c2', 'c1']);
  });

  test('ORD-2 a new chat without messages sorts by when it was created',
      () async {
    await create(chatsNamed(4));
    engine.apply(const ChatsUpserted([Chat('group', 35)]));
    expect(ids(main.chats), ['c4', 'group', 'c3', 'c2', 'c1']);
  });

  test('ORD-3 a pinned chat that is archived leaves no pin behind', () async {
    await create(const [
      Chat('p', 5, pin: 0),
      Chat('a', 30),
      Chat('b', 20),
      Chat('z', 1, archived: true),
    ]);
    final archive = engine.view(ChatListId.archive);
    await archive.loadMore();
    expect(ids(main.chats), ['p', 'a', 'b']);
    engine.apply(const ChatsUpserted([Chat('p', 5, pin: 0, archived: true)]));
    expect(ids(main.chats), ['a', 'b']);
    expect(ids(archive.chats), ['p', 'z'], reason: 'pinned there now');
    // The next pin in the main list takes the top without a gap.
    engine.apply(const ChatsUpserted([Chat('b', 20, pin: 1)]));
    expect(ids(main.chats), ['b', 'a']);
  });

  test('pinning and unpinning move a chat between the two sections', () async {
    await create(chatsNamed(4));
    engine.apply(const ChatsUpserted([Chat('c1', 10, pin: 0)]));
    expect(ids(main.chats), ['c1', 'c4', 'c3', 'c2']);
    engine.apply(const ChatsUpserted([Chat('c1', 10)]));
    expect(ids(main.chats), ['c4', 'c3', 'c2', 'c1']);
  });
}
