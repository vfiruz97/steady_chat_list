// Micro-benchmark of the chat list engine with 10,000 chats loaded.
//
//   dart run benchmark/chat_list_benchmark.dart
//
// ignore_for_file: avoid_print
import 'dart:async';

import 'package:steady_chat_list_core/chat_list.dart';

final class _Chat {
  const _Chat(this.id, this.order, {this.unread = 0, this.rev = 0});
  final String id;
  final int order;
  final int unread;
  final int rev;
}

final class _Adapter extends ChatListAdapter<_Chat> {
  const _Adapter();
  @override
  String idOf(_Chat chat) => chat.id;
  @override
  int orderOf(_Chat chat) => chat.order;
  @override
  int unreadCountOf(_Chat chat) => chat.unread;
  @override
  bool equals(_Chat a, _Chat b) =>
      a.order == b.order && a.unread == b.unread && a.rev == b.rev;
}

const _adapter = _Adapter();
const _count = 10000;
const _pageSize = 100;

/// Pages [_count] chats, newest first, without latency.
final class _Server implements ChatListSource<_Chat> {
  final List<_Chat> chats = [
    for (var i = _count; i >= 1; i--) _Chat('c$i', i * 10, unread: i % 4),
  ];

  @override
  Future<ChatsPage<_Chat>> fetchPage(ChatsPageRequest request) async {
    final from = request.cursor as int? ?? 0;
    final to = from + request.limit;
    return ChatsPage(
      chats: chats.sublist(from, to > chats.length ? chats.length : to),
      nextCursor: to < chats.length ? to : null,
    );
  }

  @override
  Stream<ChatListUpdate<_Chat>> get updates => const Stream.empty();

  @override
  Future<List<_Chat>?> fetchChats(List<String> ids) async => null;
}

Future<ChatListEngine<_Chat>> _loaded({bool folders = false}) async {
  final engine = ChatListEngine<_Chat>(
    source: _Server(),
    adapter: _adapter,
    config: const ChatListConfig(pageSize: _pageSize),
  );
  if (folders) {
    engine
      ..addFolder(
        ChatListFolder<_Chat>(
          id: const ChatListId('unread'),
          contains: (chat) => chat.unread > 0,
        ),
      )
      ..addFolder(
        ChatListFolder<_Chat>(
          id: const ChatListId('even'),
          contains: (chat) => chat.order % 20 == 0,
        ),
      )
      ..addFolder(
        ChatListFolder<_Chat>(
          id: const ChatListId('third'),
          contains: (chat) => chat.order % 30 == 0,
        ),
      );
  }
  await engine.start();
  await engine.view(ChatListId.main).loadAll();
  return engine;
}

double _micros(int runs, void Function(int run) body) {
  final watch = Stopwatch()..start();
  for (var i = 0; i < runs; i++) {
    body(i);
  }
  return watch.elapsedMicroseconds / runs;
}

String _show(double micros) => micros >= 1000
    ? '${(micros / 1000).toStringAsFixed(2)} ms'
    : '${micros.toStringAsFixed(1)} µs';

Future<void> main() async {
  // Warm up the JIT.
  for (var i = 0; i < 3; i++) {
    (await _loaded(folders: true)).dispose();
  }

  // Loading: 100 pages of 100, each a full rebuild of the view.
  final watch = Stopwatch()..start();
  var engine = await _loaded();
  final load = watch.elapsedMicroseconds;
  var main = engine.view(ChatListId.main);
  print('load ${main.chats.length} chats in pages of $_pageSize: '
      '${_show(load.toDouble())} '
      '(${_show(load / (_count / _pageSize))} a page on average)');

  // The last page alone: the rebuild of one view with 10,000 chats.
  final last = await _loaded();
  final lastView = last.view(ChatListId.main);
  last.dispose();
  var order = _count * 10;

  // One update that moves a chat from the middle to the top, read at once.
  var changes = 0;
  final subscription = main.changes.listen((_) => changes++);
  final move = _micros(2000, (run) {
    final id = 'c${5000 - run}';
    engine.apply(ChatsUpserted([_Chat(id, order += 10, unread: 1)]));
    main.chats; // brings the view up to date
  });
  print('one update that moves a chat to the top: ${_show(move)}');

  // One update that changes a row in place.
  final update = _micros(2000, (run) {
    final id = 'c${9000 - run}';
    engine.apply(
      ChatPatched<_Chat>(id, (c) => _Chat(c.id, c.order, rev: run + 1)),
    );
    main.chats;
  });
  print('one update that changes a row in place: ${_show(update)}');

  // 500 updates in one batch: one change with the steps for all.
  final batch = _micros(20, (run) {
    for (var i = 0; i < 500; i++) {
      final id = 'c${8000 - (run * 500 + i) % 3000}';
      engine.apply(ChatsUpserted([_Chat(id, order += 10)]));
    }
    main.chats;
  });
  print('500 updates in one batch: ${_show(batch)} '
      '(${_show(batch / 500)} each)');

  final index = _micros(100000, (run) => main.indexOf('c${run % _count + 1}'));
  print('indexOf: ${_show(index)}');

  final unread = _micros(200, (run) {
    engine.apply(
      ChatPatched<_Chat>(
        'c${run + 1}',
        (c) => _Chat(c.id, c.order, unread: c.unread + 1),
      ),
    );
    main.unread;
  });
  print('one update and the unread count of 10,000 chats: ${_show(unread)}');
  await Future<void>.delayed(Duration.zero);
  await subscription.cancel();
  engine.dispose();

  // The same move with three folders that each look at the chat.
  engine = await _loaded(folders: true);
  main = engine.view(ChatListId.main);
  final withFolders = _micros(2000, (run) {
    final id = 'c${5000 - run}';
    engine.apply(ChatsUpserted([_Chat(id, order += 10, unread: 1)]));
    main.chats;
  });
  print('the same move with three folders: ${_show(withFolders)}');

  // A folder added over 10,000 loaded chats.
  var n = 0;
  final folder = _micros(50, (run) {
    engine.addFolder(
      ChatListFolder<_Chat>(
        id: ChatListId('f${n++}'),
        contains: (chat) => chat.order % 7 == 0,
      ),
    );
  });
  print('add a folder over 10,000 chats: ${_show(folder)}');
  engine.dispose();

  // A page of 100 arriving when 9,900 are loaded.
  final paged = ChatListEngine<_Chat>(
    source: _Server(),
    adapter: _adapter,
    config: const ChatListConfig(pageSize: _pageSize),
  );
  await paged.start();
  final view = paged.view(ChatListId.main);
  while (view.chats.length < _count - _pageSize) {
    await view.loadMore();
  }
  final page = Stopwatch()..start();
  await view.loadMore();
  print('a page of $_pageSize arriving at ${_count - _pageSize} loaded: '
      '${_show(page.elapsedMicroseconds.toDouble())}');
  paged.dispose();
  if (changes == 0 || lastView.chats.length != _count) {
    throw StateError('The benchmark did not run as meant');
  }
}
