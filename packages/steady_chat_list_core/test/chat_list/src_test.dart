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

  test('the updates of the source are listened to from start on', () async {
    expect(server.pushed.hasListener, isFalse);
    await engine.start();
    await engine.start();
    expect(server.pushed.hasListener, isTrue);
    server.pushed.add(const ChatsUpserted([Chat('n', 900)]));
    await pump();
    expect(ids(main.chats), ['n', 'c8', 'c7', 'c6']);
  });

  test('a source whose updates can not be listened to is reported', () async {
    final broken = ChatListEngine<Chat>(
      source: _NoUpdates(server),
      adapter: FakeChats.adapter,
      onError: (error, stackTrace) => errors.add(error),
    );
    await broken.start();
    expect(errors.single, isUnsupportedError);
    expect(broken.view(ChatListId.main).chats, hasLength(8));
    broken.dispose();
  });

  test('SRC-1 several sources feed the same chats, one update at a time',
      () async {
    await engine.start();
    final socket = StreamController<ChatListUpdate<Chat>>();
    final push = StreamController<ChatListUpdate<Chat>>();
    final a = engine.addSource(socket.stream, name: 'ws');
    final b = engine.addSource(push.stream);
    expect(a.name, 'ws');
    expect(b.name, isNull);
    expect(a.isActive && b.isActive, isTrue);
    socket.add(const ChatsUpserted([Chat('n', 900, rev: 1)]));
    push.add(ChatPatched<Chat>('n', (c) => c.copyWith(rev: c.rev + 1)));
    server.pushed.add(const ChatsRemoved(['c8']));
    await pump();
    expect(engine.chat('n')!.rev, 2);
    expect(ids(main.chats), ['n', 'c7', 'c6']);
    await socket.close();
    await push.close();
  });

  test('SRC-2 the same change over two sources does no harm', () async {
    await engine.start();
    final recorder = Recorder(main);
    final socket = StreamController<ChatListUpdate<Chat>>();
    engine.addSource(socket.stream);
    const fresh = Chat('c8', 80, rev: 2, version: 2);
    const stale = Chat('c8', 80, rev: 1, version: 1);
    server.pushed.add(const ChatsUpserted([fresh]));
    await pump();
    socket
      ..add(const ChatsUpserted([fresh])) // the duplicate
      ..add(const ChatsUpserted([stale])); // and an older copy, late
    await pump();
    expect(engine.chat('c8')!.rev, 2);
    expect(recorder.changes, hasLength(1));
    await recorder.cancel();
    await socket.close();
  });

  test('SRC-4 an error of one source stops neither it nor the others',
      () async {
    await engine.start();
    final socket = StreamController<ChatListUpdate<Chat>>();
    final handle = engine.addSource(socket.stream, name: 'ws');
    socket.addError(StateError('frame'));
    await pump();
    expect(errors.single, isStateError);
    expect(handle.isActive, isTrue);
    socket.add(const ChatsUpserted([Chat('a', 900)]));
    server.pushed.add(const ChatsUpserted([Chat('b', 901)]));
    await pump();
    expect(ids(main.chats), ['b', 'a', 'c8', 'c7', 'c6']);
    await socket.close();
  });

  test('ERR-4 an update that can not be applied is reported and skipped',
      () async {
    await engine.start();
    server.pushed
      ..add(ChatPatched<Chat>('c8', (c) => throw const FormatException('bad')))
      ..add(const ChatsUpserted([Chat('n', 900)]));
    await pump();
    expect(errors.single, isFormatException);
    expect(ids(main.chats), ['n', 'c8', 'c7', 'c6']);
    // Called by the app, the same update throws to the app.
    expect(
      () => engine.apply(
        ChatPatched<Chat>('c8', (c) => throw const FormatException('bad')),
      ),
      throwsFormatException,
    );
  });

  test('SRC-5 cancelling a source keeps what it delivered', () async {
    await engine.start();
    final socket = StreamController<ChatListUpdate<Chat>>();
    final handle = engine.addSource(socket.stream);
    socket.add(const ChatsUpserted([Chat('n', 900)]));
    await pump();
    await handle.cancel();
    await handle.cancel();
    expect(handle.isActive, isFalse);
    expect(socket.hasListener, isFalse);
    expect(ids(main.chats), ['n', 'c8', 'c7', 'c6']);
    await socket.close();
  });

  test('a source that ends is no longer active; the engine goes on', () async {
    await engine.start();
    final socket = StreamController<ChatListUpdate<Chat>>();
    final handle = engine.addSource(socket.stream);
    await socket.close();
    await pump();
    expect(handle.isActive, isFalse);
    server.pushed.add(const ChatsUpserted([Chat('n', 900)]));
    await pump();
    expect(ids(main.chats).first, 'n');
  });

  test('SRC-6 an update of any source during the first page is kept', () async {
    final socket = StreamController<ChatListUpdate<Chat>>();
    engine.addSource(socket.stream);
    server.gate = Completer<void>();
    final start = engine.start();
    await pump();
    socket.add(const ChatsUpserted([Chat('n', 900)]));
    server.pushed.add(const ChatsUpserted([Chat('c8', 80, rev: 3)]));
    await pump();
    server.gate!.complete();
    await start;
    expect(ids(main.chats), ['n', 'c8', 'c7', 'c6']);
    expect(engine.chat('c8')!.rev, 3);
    await socket.close();
  });

  test('ERR-5 dispose stops every source', () async {
    await engine.start();
    final socket = StreamController<ChatListUpdate<Chat>>();
    final handle = engine.addSource(socket.stream);
    engine.dispose();
    await pump();
    expect(handle.isActive, isFalse);
    expect(socket.hasListener, isFalse);
    expect(server.pushed.hasListener, isFalse);
    final late = engine.addSource(socket.stream);
    expect(late.isActive, isFalse);
    expect(socket.hasListener, isFalse);
    await socket.close();
  });

  group('why a page is asked for', () {
    List<Chat> seven() => [for (var i = 1; i <= 7; i++) Chat('c$i', i * 10)];

    test('the first page and the next ones are pages', () async {
      final server = FakeChats(seven());
      final engine = engineFor(server);
      await engine.start();
      await engine.view(ChatListId.main).loadMore();

      expect(
        [for (final request in server.requests) request.reason],
        [ChatsPageReason.page, ChatsPageReason.page],
      );
      expect(server.requests.first.cursor, isNull);
      expect(server.requests.last.cursor, isNotNull);
      expect([for (final request in server.requests) request.retry], [0, 0]);
      engine.dispose();
    });

    test('a refresh and a reload say so', () async {
      final server = FakeChats(seven());
      final engine = engineFor(server);
      await engine.start();

      await engine.refresh();
      expect(server.requests.last.reason, ChatsPageReason.refresh);
      expect(server.requests.last.cursor, isNull);

      await engine.reload();
      expect(server.requests.last.reason, ChatsPageReason.reload);
      expect(server.requests.last.cursor, isNull);
      engine.dispose();
    });

    test('a retry counts the failures before it, and a success ends it', () {
      fakeAsync((async) {
        final server = FakeChats(seven())..failNext = 2;
        final engine = engineFor(server);
        unawaited(engine.start());
        async.elapse(const Duration(seconds: 10));

        expect(
            [for (final request in server.requests) request.retry], [0, 1, 2]);
        expect(engine.view(ChatListId.main).chats, hasLength(3));

        unawaited(engine.view(ChatListId.main).loadMore());
        async.flushMicrotasks();
        expect(server.requests.last.retry, 0);
        engine.dispose();
      });
    });

    test('a failed refresh is counted for the request after it', () async {
      final server = FakeChats(seven());
      final engine = engineFor(server, errors: []);
      await engine.start();

      server.failNext = 1;
      expect(await engine.refresh(), isFalse);
      expect(await engine.refresh(), isTrue);

      expect(server.requests.last.retry, 1);
      await engine.refresh();
      expect(server.requests.last.retry, 0);
      engine.dispose();
    });

    test('a request made by hand is a page that is not a retry', () {
      const request = ChatsPageRequest(list: ChatListId.main, limit: 10);
      expect(request.reason, ChatsPageReason.page);
      expect(request.retry, 0);
      expect(
        const ChatsPageRequest(
          list: ChatListId.main,
          limit: 10,
          reason: ChatsPageReason.refresh,
          retry: 2,
        ).toString(),
        'ChatsPageRequest(main, limit: 10, cursor: null, refresh, retry: 2)',
      );
    });
  });
}

class _NoUpdates implements ChatListSource<Chat> {
  _NoUpdates(this._server);

  final FakeChats _server;

  @override
  Future<ChatsPage<Chat>> fetchPage(ChatsPageRequest request) =>
      _server.fetchPage(
        ChatsPageRequest(
            list: request.list, limit: 100, cursor: request.cursor),
      );

  @override
  Stream<ChatListUpdate<Chat>> get updates => throw UnsupportedError('none');

  @override
  Future<List<Chat>?> fetchChats(List<String> ids) => _server.fetchChats(ids);
}
