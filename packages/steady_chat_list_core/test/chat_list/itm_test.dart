import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late FakeChats server;
  late ChatListEngine<Chat> engine;
  late ChatFolderView<Chat> main;

  setUp(() async {
    server = FakeChats(chatsNamed(8));
    engine = engineFor(server);
    main = engine.view(ChatListId.main);
    await engine.start();
  });

  tearDown(() => engine.dispose());

  group('ITM-2 watch', () {
    test('gives the chat now, then every change by value, then null', () async {
      final seen = <Chat?>[];
      final subscription = engine.watch('c8').listen(seen.add);
      await pump();
      expect(seen.single!.id, 'c8');

      engine.apply(const ChatsUpserted([Chat('c8', 80)])); // equal
      engine.apply(const ChatsUpserted([Chat('c7', 70, rev: 1)])); // another
      await pump();
      expect(seen, hasLength(1));

      engine.apply(const ChatsUpserted([Chat('c8', 80, rev: 1)]));
      engine.apply(ChatPatched<Chat>('c8', (c) => c.copyWith(rev: 2)));
      await pump();
      expect([for (final chat in seen) chat?.rev], [0, 1, 2]);

      engine.apply(const ChatsRemoved(['c8']));
      await pump();
      expect(seen.last, isNull);
      engine.apply(const ChatsRemoved(['c8']));
      await pump();
      expect(seen, hasLength(4));

      engine.apply(const ChatsUpserted([Chat('c8', 80, rev: 5)]));
      await pump();
      expect(seen.last!.rev, 5);
      await subscription.cancel();
    });

    test('an unknown chat starts with null and reports when it appears',
        () async {
      final seen = <Chat?>[];
      final subscription = engine.watch('nobody').listen(seen.add);
      await pump();
      expect(seen, [null]);
      engine.apply(const ChatsUpserted([Chat('nobody', 1)]));
      await pump();
      expect(seen.last!.id, 'nobody');
      await subscription.cancel();
    });

    test('every listener gets the current chat first', () async {
      engine.apply(const ChatsUpserted([Chat('c8', 80, rev: 3)]));
      final first = <Chat?>[];
      final second = <Chat?>[];
      final a = engine.watch('c8').listen(first.add);
      await pump();
      engine.apply(const ChatsUpserted([Chat('c8', 80, rev: 4)]));
      final b = engine.watch('c8').listen(second.add);
      await pump();
      expect([for (final chat in first) chat!.rev], [3, 4]);
      expect([for (final chat in second) chat!.rev], [4]);

      await a.cancel();
      engine.apply(const ChatsUpserted([Chat('c8', 80, rev: 5)]));
      await pump();
      expect(first, hasLength(2), reason: 'cancelled');
      expect(second.last!.rev, 5);
      await b.cancel();
      engine.apply(const ChatsUpserted([Chat('c8', 80, rev: 6)]));
      await pump();
      expect(second, hasLength(2));
    });

    test('a chat below the loaded pages can be watched too', () async {
      final seen = <Chat?>[];
      final subscription = engine.watch('c1').listen(seen.add);
      engine.apply(const ChatsUpserted([Chat('c1', 10, rev: 1)]));
      await pump();
      expect(seen.last!.rev, 1);
      expect(ids(main.chats), isNot(contains('c1')));
      await subscription.cancel();
    });

    test('ERR-5 dispose ends the streams; a later watch ends at once',
        () async {
      var done = false;
      engine.watch('c8').listen((_) {}, onDone: () => done = true);
      await pump();
      engine.dispose();
      await pump();
      expect(done, isTrue);
      expect(await engine.watch('c8').toList(), isEmpty);
    });
  });

  group('ITM-3 update', () {
    test('shows at once, in chat(), in the rows and as a change', () async {
      final recorder = Recorder(main);
      final change = engine.update('c6', (c) => c.copyWith(order: 900, rev: 1));
      expect(change.isPending, isTrue);
      expect(change.id, 'c6');
      expect(engine.chat('c6')!.order, 900);
      expect(ids(main.chats), ['c6', 'c8', 'c7']);
      await pump();
      expect(recorder.lastOps, ['move(2 → 0)', 'update(0)']);
      expect(recorder.mistakes, isEmpty);
      await recorder.cancel();
    });

    test('ITM-6 an unknown chat throws', () {
      expect(
        () => engine.update('nobody', (c) => c),
        throwsA(
          isA<StateError>()
              .having((e) => e.message, 'message', contains('nobody')),
        ),
      );
    });
  });

  group('ITM-4 rollback', () {
    test('returns the chat to what the server sent', () async {
      final seen = <Chat?>[];
      final subscription = engine.watch('c8').listen(seen.add);
      final change = engine.update('c8', (c) => c.copyWith(read: 9));
      expect(engine.chat('c8')!.read, 9);
      change.rollback();
      expect(change.isPending, isFalse);
      expect(engine.chat('c8')!.read, 0);
      change
        ..rollback()
        ..commit();
      expect(engine.chat('c8')!.read, 0);
      await pump();
      expect([for (final chat in seen) chat!.read], [0, 9, 0]);
      await subscription.cancel();
    });

    test('keeps what the server changed meanwhile in other fields', () {
      final change = engine.update('c8', (c) => c.copyWith(muted: true));
      engine.apply(const ChatsUpserted([Chat('c8', 500, rev: 3)]));
      expect(engine.chat('c8')!.muted, isTrue, reason: 'still pending');
      expect(engine.chat('c8')!.order, 500);
      change.rollback();
      final chat = engine.chat('c8')!;
      expect(chat.muted, isFalse);
      expect(chat.order, 500);
      expect(chat.rev, 3);
    });

    test('the server value stays when it changed the same field', () {
      final change = engine.update('c8', (c) => c.copyWith(read: 9));
      engine.apply(const ChatsUpserted([Chat('c8', 80, read: 4)]));
      expect(engine.chat('c8')!.read, 9);
      change.rollback();
      expect(engine.chat('c8')!.read, 4);
    });

    test('of one change keeps the other pending ones', () {
      final mute = engine.update('c8', (c) => c.copyWith(muted: true));
      final read = engine.update('c8', (c) => c.copyWith(read: 9));
      mute.rollback();
      expect(engine.chat('c8')!.muted, isFalse);
      expect(engine.chat('c8')!.read, 9);
      expect(read.isPending, isTrue);
      read.rollback();
      expect(engine.chat('c8')!.read, 0);
    });
  });

  group('commit', () {
    test('keeps the change, until the server sends the chat again', () {
      final change = engine.update('c8', (c) => c.copyWith(read: 9));
      change.commit();
      expect(change.isPending, isFalse);
      expect(engine.chat('c8')!.read, 9);
      change.rollback();
      expect(engine.chat('c8')!.read, 9);
      engine.apply(const ChatsUpserted([Chat('c8', 80, read: 4)]));
      expect(engine.chat('c8')!.read, 4);
    });

    test('of one change keeps the other one pending', () {
      final mute = engine.update('c8', (c) => c.copyWith(muted: true));
      final read = engine.update('c8', (c) => c.copyWith(read: 9));
      mute.commit();
      expect(engine.chat('c8')!.muted, isTrue);
      read.rollback();
      expect(engine.chat('c8')!.muted, isTrue);
      expect(engine.chat('c8')!.read, 0);
    });
  });

  group('ITM-5 a pending change', () {
    test('is applied again on top of every copy the server sends', () async {
      engine.update('c8', (c) => c.copyWith(muted: true));
      engine.apply(const ChatsUpserted([Chat('c8', 80, rev: 1)]));
      engine.apply(ChatPatched<Chat>('c8', (c) => c.copyWith(rev: c.rev + 1)));
      expect(engine.chat('c8')!.muted, isTrue);
      expect(engine.chat('c8')!.rev, 2);
      // A page that brings the chat again does not undo it either.
      server.strays = [const Chat('c8', 80, rev: 7)];
      await main.loadMore();
      expect(engine.chat('c8')!.muted, isTrue);
      expect(engine.chat('c8')!.rev, 7);
    });

    test('ends when the server removes the chat', () {
      final change = engine.update('c8', (c) => c.copyWith(muted: true));
      engine.apply(const ChatsRemoved(['c8']));
      expect(change.isPending, isFalse);
      expect(engine.chat('c8'), isNull);
      change.rollback();
      change.commit();
      expect(engine.chat('c8'), isNull);
      // The chat comes back clean.
      engine.apply(const ChatsUpserted([Chat('c8', 80)]));
      expect(engine.chat('c8')!.muted, isFalse);
    });

    test('a change that moves the chat to the archive, rolled back', () async {
      final archive = engine.view(ChatListId.archive);
      await archive.loadMore();
      final change = engine.update('c8', (c) => c.copyWith(archived: true));
      expect(ids(main.chats), ['c7', 'c6']);
      expect(ids(archive.chats), ['c8']);
      change.rollback();
      expect(ids(main.chats), ['c8', 'c7', 'c6']);
      expect(archive.chats, isEmpty);
    });
  });

  test('ERR-5 after dispose update changes nothing and is not pending', () {
    final before = engine.update('c8', (c) => c.copyWith(read: 1));
    engine.dispose();
    expect(before.isPending, isFalse);
    before.rollback();
    final after = engine.update('c8', (c) => c.copyWith(read: 9));
    expect(after.isPending, isFalse);
    after.commit();
    expect(engine.chat('c8')!.read, 1);
    expect(engine.update('nobody', (c) => c).isPending, isFalse);
  });
}
