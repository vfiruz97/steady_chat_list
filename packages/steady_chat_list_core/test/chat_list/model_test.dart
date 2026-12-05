import 'dart:math';

import 'package:steady_chat_list_core/chat_list.dart';
import 'package:test/test.dart';

class Chat {
  const Chat(
    this.id,
    this.order, {
    this.pin,
    this.archived = false,
    this.left = false,
    this.rev = 0,
  });

  final String id;
  final int order;
  final int? pin;
  final bool archived;
  final bool left;
  final int rev;
}

class ChatAdapter extends ChatListAdapter<Chat> {
  const ChatAdapter();

  @override
  String idOf(Chat chat) => chat.id;

  @override
  int orderOf(Chat chat) => chat.order;
}

List<String> sorted(List<ChatPosition> positions) =>
    [for (final p in positions.toList()..sort()) p.id];

void main() {
  group('ChatListId', () {
    test('compares by value', () {
      expect(const ChatListId('main'), ChatListId.main);
      expect(const ChatListId('main').hashCode, ChatListId.main.hashCode);
      expect(ChatListId.main, isNot(ChatListId.archive));
      expect(ChatListId.archive.toString(), 'ChatListId(archive)');
    });
  });

  group('ChatPosition', () {
    test('ORD-1 unpinned chats sort by order, newest first', () {
      expect(
        sorted(const [
          ChatPosition(id: 'old', order: 100),
          ChatPosition(id: 'new', order: 300),
          ChatPosition(id: 'mid', order: 200),
        ]),
        ['new', 'mid', 'old'],
      );
    });

    test('ORD-1 pinned chats come first, by rank, whatever their order', () {
      expect(
        sorted(const [
          ChatPosition(id: 'fresh', order: 900),
          ChatPosition(id: 'second', order: 1, pinRank: 1),
          ChatPosition(id: 'first', order: 2, pinRank: 0),
        ]),
        ['first', 'second', 'fresh'],
      );
    });

    test('ORD-1 the same order is settled by id, the same way every time', () {
      const a = ChatPosition(id: 'a', order: 5);
      const b = ChatPosition(id: 'b', order: 5);
      expect(sorted(const [a, b]), ['b', 'a']);
      expect(sorted(const [b, a]), ['b', 'a']);
      expect(b.isAbove(a), isTrue);
      expect(a.isAbove(b), isFalse);
    });

    test('two chats with the same pin rank still have one order', () {
      const a = ChatPosition(id: 'a', order: 5, pinRank: 0);
      const b = ChatPosition(id: 'b', order: 9, pinRank: 0);
      expect(sorted(const [a, b]), ['b', 'a']);
      expect(sorted(const [b, a]), ['b', 'a']);
    });

    test('is a total order on random positions', () {
      final random = Random(7);
      final positions = [
        for (var i = 0; i < 200; i++)
          ChatPosition(
            id: 'c${random.nextInt(60)}',
            order: random.nextInt(8),
            pinRank: random.nextInt(4) == 0 ? random.nextInt(3) : null,
          ),
      ];
      for (final a in positions) {
        expect(a.compareTo(a), 0);
        for (final b in positions) {
          final ab = a.compareTo(b);
          expect(ab.sign, -b.compareTo(a).sign);
          expect(ab == 0, a == b);
          if (ab > 0) continue;
          for (final c in positions.take(40)) {
            if (b.compareTo(c) <= 0) expect(a.compareTo(c) <= 0, isTrue);
          }
        }
      }
    });

    test('equality, hash and text', () {
      const a = ChatPosition(id: 'a', order: 5);
      expect(a, const ChatPosition(id: 'a', order: 5));
      expect(a.hashCode, const ChatPosition(id: 'a', order: 5).hashCode);
      expect(a, isNot(const ChatPosition(id: 'a', order: 6)));
      expect(a, isNot(const ChatPosition(id: 'a', order: 5, pinRank: 0)));
      expect(a.isPinned, isFalse);
      expect('$a', 'ChatPosition(a, 5)');
      expect(
        '${const ChatPosition(id: 'a', order: 5, pinRank: 2)}',
        'ChatPosition(a, pinned 2, 5)',
      );
    });
  });

  group('ChatListAdapter', () {
    test('a subclass needs only the id and the order', () {
      const adapter = ChatAdapter();
      const chat = Chat('42', 7, pin: 3, archived: true, left: true);
      expect(adapter.idOf(chat), '42');
      expect(adapter.orderOf(chat), 7);
      expect(adapter.listOf(chat), ChatListId.main);
      expect(adapter.pinRankOf(chat), isNull);
      expect(adapter.isListed(chat), isTrue);
      expect(adapter.revisionOf(chat), isNull);
      expect(adapter.unreadCountOf(chat), 0);
      expect(adapter.isUnread(chat), isFalse);
      expect(adapter.isMuted(chat), isFalse);
      expect(adapter.equals(chat, chat), isTrue);
      expect(adapter.equals(chat, const Chat('42', 7)), isFalse);
      expect(adapter.positionOf(chat), const ChatPosition(id: '42', order: 7));
    });

    test('from() reads everything through the given functions', () {
      final adapter = ChatListAdapter<Chat>.from(
        id: (chat) => chat.id,
        order: (chat) => chat.order,
        list: (chat) => chat.archived ? ChatListId.archive : ChatListId.main,
        pinRank: (chat) => chat.pin,
        isListed: (chat) => !chat.left,
        revision: (chat) => chat.rev,
        unreadCount: (chat) => chat.rev,
        isMuted: (chat) => chat.left,
        equals: (a, b) => a.rev == b.rev,
      );
      const chat = Chat('42', 7, pin: 3, archived: true, left: true);
      expect(adapter.idOf(chat), '42');
      expect(adapter.orderOf(chat), 7);
      expect(adapter.listOf(chat), ChatListId.archive);
      expect(adapter.listOf(const Chat('1', 1)), ChatListId.main);
      expect(adapter.pinRankOf(chat), 3);
      expect(adapter.isListed(chat), isFalse);
      expect(adapter.revisionOf(const Chat('42', 7, rev: 6)), 6);
      expect(adapter.unreadCountOf(const Chat('42', 7, rev: 6)), 6);
      expect(adapter.isUnread(const Chat('42', 7, rev: 6)), isTrue);
      expect(adapter.isUnread(const Chat('42', 7)), isFalse);
      expect(adapter.isMuted(chat), isTrue);
      final marked = ChatListAdapter<Chat>.from(
        id: (chat) => chat.id,
        order: (chat) => chat.order,
        isUnread: (chat) => true,
      );
      expect(marked.isUnread(chat), isTrue);
      expect(adapter.equals(chat, const Chat('other', 1)), isTrue);
      expect(adapter.equals(chat, const Chat('42', 7, rev: 1)), isFalse);
      expect(
        adapter.positionOf(chat),
        const ChatPosition(id: '42', order: 7, pinRank: 3),
      );
    });

    test('from() has the same defaults as a subclass', () {
      final adapter = ChatListAdapter<Chat>.from(
        id: (chat) => chat.id,
        order: (chat) => chat.order,
      );
      const chat = Chat('42', 7, pin: 3, archived: true, left: true);
      expect(adapter.listOf(chat), ChatListId.main);
      expect(adapter.pinRankOf(chat), isNull);
      expect(adapter.isListed(chat), isTrue);
      expect(adapter.revisionOf(chat), isNull);
      expect(adapter.unreadCountOf(chat), 0);
      expect(adapter.isUnread(chat), isFalse);
      expect(adapter.isMuted(chat), isFalse);
      expect(adapter.equals(chat, chat), isTrue);
      expect(adapter.equals(chat, const Chat('42', 7)), isFalse);
    });
  });

  group('ChatListSource.simple', () {
    test('needs only fetchPage', () async {
      final requests = <ChatsPageRequest>[];
      final source = ChatListSource<Chat>.simple(
        fetchPage: (request) async {
          requests.add(request);
          return const ChatsPage(
            chats: [Chat('1', 1)],
            nextCursor: 'next',
            totalCount: 9,
          );
        },
      );
      final page = await source.fetchPage(
        const ChatsPageRequest(list: ChatListId.archive, limit: 20),
      );
      expect(page.chats.single.id, '1');
      expect(page.nextCursor, 'next');
      expect(page.totalCount, 9);
      expect(requests.single.list, ChatListId.archive);
      expect(requests.single.limit, 20);
      expect(requests.single.cursor, isNull);
      expect(
        '${requests.single}',
        'ChatsPageRequest(archive, limit: 20, cursor: null)',
      );
      expect(await source.updates.toList(), isEmpty);
      expect(await source.fetchChats(['1']), isNull);
    });

    test('passes updates and fetchChats through', () async {
      final source = ChatListSource<Chat>.simple(
        fetchPage: (request) async => const ChatsPage(chats: []),
        updates: Stream.fromIterable([
          const ChatsUpserted([Chat('1', 1)]),
          ChatPatched<Chat>('1', (chat) => Chat(chat.id, chat.order + 1)),
          const ChatsRemoved(['1']),
        ]),
        fetchChats: (ids) async => [for (final id in ids) Chat(id, 0)],
      );
      final page = await source.fetchPage(
        const ChatsPageRequest(list: ChatListId.main, limit: 1, cursor: 3),
      );
      expect(page.nextCursor, isNull);
      expect(page.totalCount, isNull);
      final updates = await source.updates.toList();
      expect(updates, hasLength(3));
      expect((updates[0] as ChatsUpserted<Chat>).chats.single.id, '1');
      final patched = updates[1] as ChatPatched<Chat>;
      expect(patched.id, '1');
      expect(patched.patch(const Chat('1', 1)).order, 2);
      expect((updates[2] as ChatsRemoved<Chat>).ids, ['1']);
      expect(
          (await source.fetchChats(['a', 'b']))!.map((c) => c.id), ['a', 'b']);
    });
  });
}
