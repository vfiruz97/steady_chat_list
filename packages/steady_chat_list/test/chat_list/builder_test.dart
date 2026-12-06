import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:steady_chat_list/chat_list.dart';

import 'support.dart';

void main() {
  group('rows', () {
    testWidgets('the loaded chats are shown top first', (tester) async {
      final h = InboxHarness(tester);
      addTearDown(h.dispose);
      await h.pump();
      expect(find.text('loading'), findsOneWidget);
      await h.open();
      expect(find.text('loading'), findsNothing);
      expect(h.onScreen.take(3), ['c100', 'c99', 'c98']);
      // Rows of different heights sit under each other without gaps.
      var top = 0.0;
      for (final id in h.onScreen.take(8)) {
        expect(h.topOf(id), top);
        top += heightOf(h.server.chats[id]!);
      }
    });

    testWidgets('an empty list and a failed first page have a placeholder',
        (tester) async {
      final h = InboxHarness(tester, count: 0);
      addTearDown(h.dispose);
      await h.open();
      expect(find.text('empty'), findsOneWidget);

      final failing = InboxHarness(tester)..server.failNext = 1;
      addTearDown(failing.dispose);
      await failing.pump();
      await failing.frames();
      expect(find.text('failed'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('failed'), findsNothing);
      expect(failing.onScreen.first, 'c100');
    });

    testWidgets('without builders for them nothing extra is shown',
        (tester) async {
      final h = InboxHarness(tester, count: 0)
        ..placeholder = false
        ..footer = false;
      addTearDown(h.dispose);
      await h.open();
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('a changed chat rebuilds its row in place', (tester) async {
      final h = InboxHarness(tester)..customTransition = true;
      addTearDown(h.dispose);
      await h.open();
      final inits = h.inits.length;
      h.engine.apply(
        ChatPatched<Chat>('c99', (c) => c.copyWith(title: 'renamed')),
      );
      await h.frames();
      expect(find.text('c99 renamed'), findsOneWidget);
      expect(h.inits, hasLength(inits), reason: 'the row kept its state');
      expect(h.transitions, isEmpty);
    });

    testWidgets('header slivers sit above the rows', (tester) async {
      final h = InboxHarness(tester)
        ..headers = const [
          SliverToBoxAdapter(child: SizedBox(height: 44, child: Text('top'))),
        ];
      addTearDown(h.dispose);
      await h.open();
      expect(find.text('top'), findsOneWidget);
      expect(h.topOf('c100'), 44);
    });
  });

  group('paging', () {
    testWidgets('pages load until the viewport and the margin are filled',
        (tester) async {
      final h = InboxHarness(tester, pageSize: 5);
      addTearDown(h.dispose);
      await h.open();
      // 600 px of viewport and 600 px of margin, rows of 55 px on average.
      expect(h.position.extentAfter, greaterThanOrEqualTo(600));
      expect(h.server.requests.length, inInclusiveRange(4, 6));
    });

    testWidgets('the next page loads as the end comes near, every frame',
        (tester) async {
      final h = InboxHarness(tester);
      addTearDown(h.dispose);
      await h.open();
      final loaded = h.view.chats.length;
      expect(h.server.requests, hasLength(2));
      // Drag down frame by frame: no row may jump while pages arrive.
      for (var frame = 0; frame < 60; frame++) {
        final before = h.onScreen;
        final tops = {for (final id in before) id: h.topOf(id)};
        h.position.jumpTo(h.position.pixels + 40);
        await tester.pump(const Duration(milliseconds: 16));
        for (final id in h.onScreen) {
          final was = tops[id];
          if (was != null) expect(h.topOf(id), closeTo(was - 40, 0.01));
        }
      }
      expect(h.view.chats.length, greaterThan(loaded));
      await tester.pumpAndSettle();
      h.position.jumpTo(h.position.maxScrollExtent);
      await tester.pumpAndSettle();
      h.position.jumpTo(h.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(h.view.loadState.isComplete, isTrue);
      expect(h.view.chats, hasLength(100));
      expect(h.onScreen.last, 'c1');
      expect(h.server.requests, hasLength(5));
    });

    testWidgets('the footer shows while the next page loads', (tester) async {
      final h = InboxHarness(tester, pageSize: 40);
      addTearDown(h.dispose);
      await h.open();
      h.server.gate = Completer<void>();
      h.position.jumpTo(h.position.maxScrollExtent);
      await h.frames();
      expect(find.text('more...', skipOffstage: false), findsOneWidget);
      h.server.gate!.complete();
      h.server.gate = null;
      await tester.pumpAndSettle();
      expect(find.text('more...', skipOffstage: false), findsNothing);
      expect(h.view.chats, hasLength(80));
    });

    testWidgets('a failed page is tried again after a growing wait',
        (tester) async {
      final h = InboxHarness(tester, pageSize: 40);
      addTearDown(h.dispose);
      await h.open();
      expect(h.server.requests, hasLength(1));
      h.server.failNext = 2;
      h.position.jumpTo(h.position.maxScrollExtent);
      await h.frames();
      expect(h.server.requests, hasLength(2));
      expect(find.text('retry', skipOffstage: false), findsOneWidget);
      // Scrolling around does not hammer the server.
      for (var i = 0; i < 10; i++) {
        h.position.jumpTo(h.position.maxScrollExtent - i);
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(h.server.requests, hasLength(2));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(h.server.requests, hasLength(3));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(h.server.requests, hasLength(3), reason: 'the wait doubled');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(h.server.requests, hasLength(4));
      expect(h.view.chats, hasLength(80));
      expect(find.text('retry', skipOffstage: false), findsNothing);
      expect(h.errors, hasLength(2));
    });

    testWidgets('a list nobody started is loaded by the widget',
        (tester) async {
      final h = InboxHarness(
        tester,
        chats: [
          ...chatsNamed(5),
          const Chat('a1', 5, archived: true),
        ],
      )..list = ChatListId.archive;
      addTearDown(h.dispose);
      await h.pump();
      await tester.pumpAndSettle();
      expect(h.onScreen, ['a1']);
    });
  });

  group('animation', () {
    testWidgets('a new chat grows in, frame by frame', (tester) async {
      final h = InboxHarness(tester);
      addTearDown(h.dispose);
      await h.open();
      h.engine.apply(const ChatsUpserted([Chat('n1', 5000)]));
      await h.frames();
      final full = heightOf(const Chat('n1', 0));
      var last = -1.0;
      for (var frame = 0; frame < 20; frame++) {
        final height = h.heightOfRow('n1');
        expect(height, greaterThanOrEqualTo(last));
        expect(height, lessThanOrEqualTo(full));
        // The rows below are pushed down by exactly that much.
        expect(h.topOf('c100'), closeTo(height, 0.01));
        expect(h.topOf('c99'), closeTo(height + 40, 0.01));
        last = height;
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(last, full);
      expect(h.onScreen.take(2), ['n1', 'c100']);
    });

    testWidgets('a removed chat shrinks away, frame by frame', (tester) async {
      final h = InboxHarness(tester);
      addTearDown(h.dispose);
      await h.open();
      final below = h.topOf('c98');
      h.engine.apply(const ChatsRemoved(['c99']));
      await h.frames();
      var last = below;
      for (var frame = 0; frame < 20; frame++) {
        final top = h.topOf('c98');
        expect(top, lessThanOrEqualTo(last));
        expect(top, greaterThanOrEqualTo(40));
        last = top;
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(last, 40, reason: 'right under c100');
      expect(find.text('c99 '), findsNothing);
    });

    testWidgets('a chat with a new message moves to the top', (tester) async {
      final h = InboxHarness(tester)..customTransition = true;
      addTearDown(h.dispose);
      await h.open();
      final inits = h.inits.length;
      h.engine.apply(
        ChatPatched<Chat>('c95', (c) => c.copyWith(order: 9000, unread: 1)),
      );
      await h.frames();
      expect(find.textContaining('c95'), findsNWidgets(2), reason: 'both ways');
      await tester.pumpAndSettle();
      expect(h.onScreen.take(3), ['c95', 'c100', 'c99']);
      expect(find.textContaining('c95'), findsOneWidget);
      expect(
        h.transitions.toSet(),
        {
          (ChatRowTransition.movedOut, 'c95'),
          (ChatRowTransition.movedIn, 'c95'),
        },
      );
      // The row that leaves the old place is a new widget; the row at the
      // new place and every row it passed keep their state.
      final made = h.inits.sublist(inits);
      expect(made.where((id) => id == 'c95'), hasLength(1));
      expect(
        made.toSet().intersection({'c100', 'c99', 'c98', 'c97', 'c96', 'c94'}),
        isEmpty,
      );
    });

    testWidgets('inserted and removed rows get their own transition',
        (tester) async {
      final h = InboxHarness(tester)..customTransition = true;
      addTearDown(h.dispose);
      await h.open();
      h.engine
        ..apply(const ChatsUpserted([Chat('n1', 5000)]))
        ..apply(const ChatsRemoved(['c99']));
      await tester.pumpAndSettle();
      expect(
        h.transitions.toSet(),
        {
          (ChatRowTransition.inserted, 'n1'),
          (ChatRowTransition.removed, 'c99'),
        },
      );
      // A chat that moved and is then put in anew is "inserted" again.
      h.engine.apply(ChatPatched<Chat>('c98', (c) => c.copyWith(order: 9000)));
      await tester.pumpAndSettle();
      h.engine.apply(const ChatsRemoved(['c98']));
      await tester.pumpAndSettle();
      h.transitions.clear();
      h.engine.apply(const ChatsUpserted([Chat('c98', 9500)]));
      await tester.pumpAndSettle();
      expect(h.transitions.toSet(), {(ChatRowTransition.inserted, 'c98')});
    });

    testWidgets('many changes at once end as the engine has them',
        (tester) async {
      final h = InboxHarness(tester, pageSize: 100);
      addTearDown(h.dispose);
      await h.open();
      var seed = 7;
      int next(int max) =>
          (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % max;
      for (var round = 0; round < 30; round++) {
        for (var i = 0; i < 6; i++) {
          final id = 'c${next(110) + 1}';
          switch (next(3)) {
            case 0:
              h.engine.apply(ChatsUpserted([Chat(id, next(3000))]));
            case 1:
              h.engine.apply(ChatsRemoved([id]));
            default:
              h.engine.apply(
                ChatPatched<Chat>(id, (c) => c.copyWith(order: next(3000))),
              );
          }
        }
        // Some rounds overlap the animation of the one before.
        await tester.pump(Duration(milliseconds: round.isEven ? 16 : 300));
      }
      await tester.pumpAndSettle();
      final expected = [for (final chat in h.view.chats) chat.id];
      expect(h.onScreen, expected.take(h.onScreen.length));
      expect(h.onScreen.length, greaterThan(5));
    });

    testWidgets(
        'more changes at once than rows fit on screen are shown at once',
        (tester) async {
      // With the transition of the package (rows grow from no height)
      // and with one of the app.
      for (final custom in [false, true]) {
        final h = InboxHarness(tester, count: 200, pageSize: 200)
          ..customTransition = custom;
        await h.open();
        final fits = h.onScreen.length;
        // Sixty chats far below get a message in the same moment.
        h.engine.apply(
          ChatsUpserted([
            for (var i = 1; i <= 60; i++) Chat('c$i', 5000 + i * 10),
          ]),
        );
        h.transitions.clear();
        // In every frame from the first: the new top rows have their full
        // height, and no more rows are built than before.
        for (var frame = 0; frame < 6; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(h.onScreen.take(3), ['c60', 'c59', 'c58'], reason: '$frame');
          var top = 0.0;
          for (final id in h.onScreen.take(5)) {
            expect(h.topOf(id), top, reason: 'frame $frame, $id');
            expect(h.heightOfRow(id), heightOf(h.server.chats[id]!));
            top += h.heightOfRow(id);
          }
          expect(
            find.byType(Tile, skipOffstage: false).evaluate().length,
            lessThanOrEqualTo(fits * 3),
            reason: 'frame $frame built rows that cannot be seen',
          );
        }
        await tester.pumpAndSettle();
        expect(h.transitions, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        h.dispose();
      }
    });

    testWidgets('changes that pile up between two frames are shown at once too',
        (tester) async {
      // The app was in the background: no frames, and updates kept coming.
      final h = InboxHarness(tester, count: 200, pageSize: 200);
      addTearDown(h.dispose);
      await h.open();
      final fits = h.onScreen.length;
      final before = h.view.chats.first.id;
      var changes = 0;
      final counted = h.view.changes.listen((_) => changes++);
      // Sixty turns of the event loop, each with one message, no frame.
      await tester.runAsync(() async {
        for (var i = 1; i <= 60; i++) {
          h.engine.apply(ChatsUpserted([Chat('c$i', 5000 + i * 10)]));
          await Future<void>.delayed(Duration.zero);
        }
      });
      // Not awaited: what follows must stay on the clock of the test.
      unawaited(counted.cancel());
      expect(changes, 60, reason: 'the engine gathered them into one change');
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(h.onScreen.first, 'c60', reason: 'frame $frame');
        expect(h.topOf('c60'), 0);
        expect(
          find.byType(Tile, skipOffstage: false).evaluate().length,
          lessThanOrEqualTo(fits * 3),
          reason: 'frame $frame built rows that cannot be seen',
        );
      }
      await tester.pumpAndSettle();
      expect(h.onScreen.take(2), ['c60', 'c59']);
      expect(h.onScreen, isNot(contains(before)));

      // The next frame starts counting anew: one message animates.
      h.customTransition = true;
      await h.pump();
      h.engine.apply(const ChatsUpserted([Chat('c150', 9000)]));
      await h.frames();
      expect(h.transitions, isNotEmpty);
      await tester.pumpAndSettle();
      expect(h.onScreen.first, 'c150');
    });

    testWidgets('as many changes at once as fit on screen animate',
        (tester) async {
      final h = InboxHarness(tester, count: 200, pageSize: 200)
        ..customTransition = true;
      addTearDown(h.dispose);
      await h.open();
      final fits = h.onScreen.length;
      // As many changes as fit on the screen still animate.
      h.engine.apply(
        ChatsUpserted([
          for (var i = 100; i < 100 + fits ~/ 2; i++) Chat('c$i', 9000 + i),
        ]),
      );
      await h.frames();
      expect(h.transitions, isNotEmpty);
      await tester.pumpAndSettle();
      expect(h.onScreen.first, 'c${99 + fits ~/ 2}');
    });

    testWidgets('a first page that replaces the rows does not animate',
        (tester) async {
      final h = InboxHarness(tester)..customTransition = true;
      addTearDown(h.dispose);
      await h.open();
      h.server.chats.remove('c100');
      unawaited(h.engine.reload());
      await h.frames();
      expect(h.onScreen.first, 'c99');
      expect(h.topOf('c99'), 0);
      expect(h.transitions, isEmpty);
    });

    testWidgets('with a zero duration rows change at once', (tester) async {
      final h = InboxHarness(tester)
        ..duration = Duration.zero
        ..customTransition = true;
      addTearDown(h.dispose);
      await h.open();
      h.engine.apply(const ChatsUpserted([Chat('n1', 5000)]));
      await h.frames();
      expect(h.heightOfRow('n1'), heightOf(const Chat('n1', 0)));
      expect(h.transitions, isEmpty);
    });
  });

  group('the widget changes', () {
    testWidgets('another list shows that list', (tester) async {
      final h = InboxHarness(
        tester,
        chats: [
          ...chatsNamed(5),
          const Chat('a1', 5, archived: true),
        ],
      );
      addTearDown(h.dispose);
      await h.open();
      expect(h.onScreen.first, 'c5');
      h.list = ChatListId.archive;
      await h.pump();
      await tester.pumpAndSettle();
      expect(h.onScreen, ['a1']);
      // A folder is a list like any other.
      h.engine.addFolder(
        ChatListFolder<Chat>(
          id: const ChatListId('even'),
          contains: (chat) => chat.order.isEven && chat.order % 20 == 0,
        ),
      );
      h.list = const ChatListId('even');
      await h.pump();
      await tester.pumpAndSettle();
      expect(h.onScreen, ['c4', 'c2']);
    });

    testWidgets('another engine shows the chats of that engine',
        (tester) async {
      // What an app does when the user signs out and in again: the old
      // engine is disposed and the widget gets a new one.
      ChatListEngine<Chat> engineOf(List<Chat> chats) => ChatListEngine<Chat>(
            source: InboxServer(chats),
            adapter: const ChatAdapter(),
            config: const ChatListConfig(pageSize: 20),
          );
      final first = engineOf(chatsNamed(3));
      final second = engineOf(const [Chat('n1', 10), Chat('n2', 20)]);
      addTearDown(second.dispose);
      final inits = <String>[];
      Widget list(ChatListEngine<Chat> engine) => Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 400,
              height: 600,
              child: ChatListBuilder<Chat>(
                engine: engine,
                itemBuilder: (context, chat) => Tile(chat, inits),
              ),
            ),
          );
      List<String> onScreen() => [
            for (final tile in tester.widgetList<Tile>(find.byType(Tile)))
              tile.chat.id,
          ];

      // Nobody started the engine: the widget loads its first page.
      await tester.pumpWidget(list(first));
      await tester.pumpAndSettle();
      expect(onScreen(), ['c3', 'c2', 'c1']);

      first.dispose();
      await tester.pumpWidget(list(second));
      await tester.pumpAndSettle();
      expect(onScreen(), ['n2', 'n1']);
      expect(tester.takeException(), isNull);

      // The new engine is live: its updates reach the rows.
      second.apply(const ChatsUpserted([Chat('n3', 30)]));
      await tester.pumpAndSettle();
      expect(onScreen(), ['n3', 'n2', 'n1']);
    });

    testWidgets('two lists on one controller each page themselves',
        (tester) async {
      final shared = ScrollController();
      addTearDown(shared.dispose);
      final server = InboxServer([
        ...chatsNamed(60),
        for (var i = 1; i <= 60; i++) Chat('a$i', i * 10, archived: true),
      ]);
      final engine = ChatListEngine<Chat>(
        source: server,
        adapter: adapter,
        config: const ChatListConfig(pageSize: 30),
      );
      addTearDown(engine.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: [
              for (final list in [ChatListId.main, ChatListId.archive])
                Expanded(
                  child: ChatListBuilder<Chat>(
                    key: ValueKey(list),
                    engine: engine,
                    list: list,
                    controller: shared,
                    itemBuilder: (context, chat) => SizedBox(
                      height: heightOf(chat),
                      child: Text(chat.id),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(engine.view(ChatListId.main).chats, hasLength(30));
      expect(engine.view(ChatListId.archive).chats, hasLength(30));
      await tester.drag(
        find.byKey(const ValueKey(ChatListId.archive)),
        const Offset(0, -900),
      );
      await tester.pumpAndSettle();
      expect(engine.view(ChatListId.archive).chats, hasLength(60));
      expect(engine.view(ChatListId.main).chats, hasLength(30));
    });

    testWidgets('changes after dispose are ignored', (tester) async {
      final h = InboxHarness(tester);
      addTearDown(h.dispose);
      await h.open();
      await tester.pumpWidget(const SizedBox());
      h.engine.apply(const ChatsUpserted([Chat('n1', 5000)]));
      await tester.pumpAndSettle();
      expect(h.server.pushed.hasListener, isTrue, reason: 'the engine lives');
    });
  });
}
