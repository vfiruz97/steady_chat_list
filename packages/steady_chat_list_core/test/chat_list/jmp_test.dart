import 'dart:async';

import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late FakeChats server;
  late ChatListEngine<Chat> engine;
  late ChatFolderView<Chat> main;
  final errors = <Object>[];

  setUp(() async {
    errors.clear();
    server = FakeChats([
      ...chatsNamed(20),
      const Chat('arch', 5, archived: true),
      const Chat('gone', 5, left: true),
    ]);
    engine = engineFor(server, errors: errors);
    main = engine.view(ChatListId.main);
    await engine.start();
  });

  tearDown(() => engine.dispose());

  test('JMP-1 indexOf is the row, without loading anything', () async {
    expect(main.indexOf('c20'), 0);
    expect(main.indexOf('c18'), 2);
    expect(main.indexOf('c1'), isNull);
    expect(main.indexOf('nobody'), isNull);
    // Never behind an update.
    engine.apply(const ChatsUpserted([Chat('c18', 900)]));
    expect(main.indexOf('c18'), 0);
    expect(main.indexOf('c20'), 1);
    expect(server.requests, hasLength(1));
    expect(server.chatRequests, isEmpty);
  });

  test('a chat that is shown is found without a request', () async {
    final location = await main.locate('c19');
    expect(location, isA<ChatFound>().having((f) => f.index, 'index', 1));
    expect('$location', 'ChatFound(1)');
    expect(server.requests, hasLength(1));
    expect(server.chatRequests, isEmpty);
  });

  test('an unknown chat is fetched, then pages load until its row is there',
      () async {
    final location = await main.locate('c12');
    expect(server.chatRequests, [
      ['c12'],
    ]);
    // c20..c12 is nine chats: three pages.
    expect(server.requests, hasLength(3));
    expect((location as ChatFound).index, 8);
    expect(main.chats[8].id, 'c12');
  });

  test('a new chat that sorts above the loaded pages needs no page', () async {
    server.put(const Chat('top', 900));
    final location = await main.locate('top');
    expect((location as ChatFound).index, 0);
    expect(server.requests, hasLength(1));
  });

  test('JMP-2 stops after maxPages', () async {
    final location = await main.locate('c1', maxPages: 2);
    expect(
      location,
      isA<ChatTooDeep>().having((d) => d.pagesLoaded, 'pagesLoaded', 2),
    );
    expect('$location', 'ChatTooDeep(2)');
    expect(server.requests, hasLength(3));
    expect(main.chats, hasLength(9));
    expect(await main.locate('c1', maxPages: 0), isA<ChatTooDeep>());
  });

  test('JMP-2 uses a page that is already loading', () async {
    server.gate = Completer<void>();
    final loading = main.loadMore();
    final locating = main.locate('c16');
    await pump();
    server.gate!.complete();
    server.gate = null;
    await loading;
    expect(await locating, isA<ChatFound>());
    expect(server.requests, hasLength(2));
  });

  test('JMP-3 calls for the same chat share one search', () async {
    final a = main.locate('c12');
    final b = main.locate('c12');
    expect(identical(a, b), isTrue);
    await a;
    expect(server.chatRequests, hasLength(1));
    expect(identical(main.locate('c12'), a), isFalse);
  });

  test('a chat of another list says which one', () async {
    final location = await main.locate('arch');
    expect(
      location,
      isA<ChatInOtherList>().having((o) => o.list, 'list', ChatListId.archive),
    );
    expect('$location', 'ChatInOtherList(archive)');
    expect(server.requests, hasLength(1));
    final archive = engine.view(ChatListId.archive);
    expect(await archive.locate('arch'), isA<ChatFound>());
    expect(await archive.locate('c20'), isA<ChatInOtherList>());
  });

  test('JMP-5 a folder sends a chat it does not hold to its list', () async {
    final folder = engine.addFolder(
      ChatListFolder<Chat>(
        id: const ChatListId('unread'),
        contains: FakeChats.adapter.isUnread,
      ),
    );
    final location = await folder.locate('c20');
    expect((location as ChatInOtherList).list, ChatListId.main);
    server.put(const Chat('c10', 100, unread: 1));
    final found = await folder.locate('c10');
    expect((found as ChatFound).index, 0);
    expect(folder.chats.single.id, 'c10');
  });

  test('the server does not know the chat, or it is not listed', () async {
    final location = await main.locate('nobody');
    expect(location, isA<ChatNotFound>());
    expect('$location', 'ChatNotFound()');
    expect(await main.locate('gone'), isA<ChatNotFound>());
    expect(server.requests, hasLength(1));
  });

  test('a source that can not load single chats: the pages tell', () async {
    server.canFetchChats = false;
    expect(await main.locate('c15'), isA<ChatFound>());
    expect(server.requests, hasLength(2));
    expect(await main.locate('nobody', maxPages: 50), isA<ChatNotFound>());
    expect(main.loadState.isComplete, isTrue);
  });

  test('a failed chat request is reported; the pages tell', () async {
    server.failFetchChats = true;
    expect(await main.locate('c15'), isA<ChatFound>());
    expect(errors.single, isStateError);
  });

  test('a failed page ends the search', () async {
    server.failNext = 1;
    final location = await main.locate('c12');
    expect((location as ChatTooDeep).pagesLoaded, 0);
    expect(main.loadState.error, isNotNull);
    expect(server.requests, hasLength(2));
  });

  test('an update during the chat request wins over its answer', () async {
    server.chatGate = Completer<void>();
    final locating = main.locate('c12');
    await pump();
    engine.apply(const ChatsUpserted([Chat('c12', 950, rev: 4)]));
    server.chatGate!.complete();
    final location = await locating;
    expect((location as ChatFound).index, 0);
    expect(engine.chat('c12')!.rev, 4);
  });

  test('JMP-6 dispose ends a search that waits for the chat', () async {
    server.chatGate = Completer<void>();
    final locating = main.locate('c12');
    await pump();
    engine.dispose();
    expect(await locating, isA<ChatNotFound>());
    server.chatGate!.complete();
    await pump();
    expect(await main.locate('c12'), isA<ChatNotFound>());
    expect(main.indexOf('c20'), 0);
  });

  test('JMP-6 dispose ends a search that waits for a page', () async {
    server.gate = Completer<void>();
    final locating = main.locate('c12');
    await pump();
    await pump();
    expect(server.requests, hasLength(2));
    engine.dispose();
    expect(await locating, isA<ChatNotFound>());
  });

  test('JMP-6 removing a folder ends its search', () async {
    const id = ChatListId('all');
    final folder = engine.addFolder(
      ChatListFolder<Chat>(id: id, contains: (chat) => true),
    );
    server.gate = Completer<void>();
    final locating = folder.locate('c12');
    await pump();
    await pump();
    engine.removeFolder(id);
    expect(await locating, isA<ChatNotFound>());
    server.gate!.complete();
  });
}
