import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:steady_chat_list_example/demo.dart';
import 'package:steady_chat_list_example/main.dart';
import 'package:steady_chat_list_example/widgets/inbox_tile.dart';

Future<void> settle(WidgetTester tester, [int ms = 1200]) async {
  for (var t = 0; t < ms; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> open(
  WidgetTester tester,
  String page, {
  Size size = const Size(1400, 900),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    tester.view.reset();
    await tester.binding.setSurfaceSize(null);
  });
  SharedPreferences.setMockInitialValues({'demo.page': page});
  await tester.pumpWidget(
    ExampleApp(demo: Demo(preferences: await SharedPreferences.getInstance())),
  );
  await settle(tester);
}

Future<void> close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 40));
}

/// The ids of the rows on screen, top first.
List<String> rows(WidgetTester tester) {
  final tiles = [
    for (final element in find.byType(InboxTile).evaluate())
      (
        (element.widget as InboxTile).chat.id,
        tester.getTopLeft(find.byWidget(element.widget)).dy,
      ),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final (id, _) in tiles) id];
}

InboxTile tileOf(WidgetTester tester, String id) => tester
    .widgetList<InboxTile>(find.byType(InboxTile))
    .firstWhere((tile) => tile.chat.id == id);

void main() {
  testWidgets('every chat list page opens from the menu', (tester) async {
    // Tall enough for the whole menu.
    await open(tester, 'simple-list', size: const Size(1400, 2600));
    for (final page in inboxPages) {
      final tile = find.descendant(
        of: find.byType(ListTile),
        matching: find.text(page.title),
      );
      await tester.scrollUntilVisible(
        tile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(tile);
      await settle(tester, 2500);
      expect(tester.takeException(), isNull, reason: page.title);
      expect(find.text(page.subtitle), findsNWidgets(2), reason: page.title);
      expect(find.byType(InboxTile), findsWidgets, reason: page.title);
    }
    await close(tester);
  });

  testWidgets('chat list: pins on top, a new message lifts its chat',
      (tester) async {
    await open(tester, 'inbox');
    await tester.tap(find.text('Quiet'));
    await settle(tester, 600);
    // The two pinned chats, then the newest.
    expect(rows(tester).take(2), ['c4998', 'c4990']);
    expect(tileOf(tester, 'c4998').chat.pin, 0);
    final unreadBefore = {
      for (final id in rows(tester)) id: tileOf(tester, id).chat.unread,
    };
    await tester.tap(find.text('New message'));
    await settle(tester, 800);
    final after = rows(tester);
    expect(after.take(2), ['c4998', 'c4990'], reason: 'pins stay');
    // The chat that got the message is right under the pins, with one
    // more unread message than it had.
    final lifted = after[2];
    expect(tileOf(tester, lifted).chat.unread, unreadBefore[lifted]! + 1);
    await close(tester);
  });

  testWidgets('chat list: folders, reading a chat, and going offline',
      (tester) async {
    await open(tester, 'inbox');
    await tester.tap(find.text('Quiet'));
    await tester.tap(find.text('Unread'));
    await settle(tester, 800);
    final unread = rows(tester);
    expect(unread, isNotEmpty);
    for (final id in unread) {
      expect(tileOf(tester, id).chat.unread, greaterThan(0), reason: id);
    }
    // Reading the first one takes it out of the folder at once.
    final first = unread.first;
    await tester.tap(find.byWidget(tileOf(tester, first)));
    await settle(tester, 800);

    expect(rows(tester), isNot(contains(first)));

    // Offline the change shows, fails and is undone.
    await tester.tap(find.byType(Switch));
    await tester.pump();
    final second = rows(tester).first;
    final full = tester.getSize(find.byWidget(tileOf(tester, second))).height;
    await tester.tap(find.byWidget(tileOf(tester, second)));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));
    // Its row is already on the way out, before any answer.
    final leaving = find.ancestor(
      of: find.byWidget(tileOf(tester, second)),
      matching: find.byType(ClipRect),
    );
    expect(tester.getSize(leaving.first).height, lessThan(full));
    await settle(tester, 1000);
    expect(rows(tester).first, second, reason: 'rolled back');
    expect(find.text('Offline: the change was undone'), findsOneWidget);

    await tester.tap(find.text('Archive'));
    await settle(tester, 800);
    expect(find.text('No connection. Trying again...'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await settle(tester, 1500);
    for (final id in rows(tester)) {
      expect(tileOf(tester, id).chat.archived, isTrue);
    }
    expect(rows(tester), isNotEmpty);
    await close(tester);
  });

  testWidgets('chat list: find a chat far down the list', (tester) async {
    await open(tester, 'inbox');
    await tester.tap(find.text('Quiet'));
    await tester.enterText(find.byType(TextField), '4703');
    await tester.tap(find.text('Find chat'));
    for (var i = 0; i < 120; i++) {
      if (find.textContaining('Found c4703').evaluate().isNotEmpty) break;
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 50));
    expect(rows(tester), contains('c4703'));
    expect(find.textContaining('Found c4703'), findsOneWidget);
    expect(tileOf(tester, 'c4703').highlighted, isTrue);
    await settle(tester, 2500);
    expect(tileOf(tester, 'c4703').highlighted, isFalse);
    // An archived chat is not in this list.
    await tester.enterText(find.byType(TextField), '4975');
    await tester.tap(find.text('Find chat'));
    await settle(tester, 1500);
    expect(find.text('c4975 is not in this list'), findsOneWidget);
    await close(tester);
  });

  testWidgets('simple chat list: the list follows setState', (tester) async {
    await open(tester, 'inbox-simple');
    // Two pinned chats, then the newest.
    expect(rows(tester).take(3), ['c10', 'c2', 'c12']);
    await tester.tap(find.text('Add a chat'));
    await settle(tester, 600);
    expect(rows(tester).take(3), ['c10', 'c2', 'n13']);
    await tester.tap(find.text('Slide'));
    await tester.tap(find.text('New message in a chat'));
    await settle(tester, 600);
    expect(rows(tester)[2], isNot('n13'));
    final all = find.byType(InboxTile, skipOffstage: false);
    final count = all.evaluate().length;
    await tester.tap(find.text('None'));
    await tester.tap(find.text('Remove one'));
    await settle(tester, 200);
    expect(all, findsNWidgets(count - 1));
    await tester.tap(find.text('Read all'));
    await settle(tester, 200);
    for (final id in rows(tester)) {
      expect(tileOf(tester, id).chat.unread, 0);
    }
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('snapshot: the saved chats show before the server answers',
      (tester) async {
    await open(tester, 'inbox-snapshot');
    await settle(tester, 1500);
    expect(find.textContaining('up to date with the server'), findsOneWidget);
    final top = rows(tester).first;

    // Deleted on another device while the app is closed.
    await tester.tap(find.text('Close and open the app'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(rows(tester).first, top, reason: 'on screen at once');
    expect(find.textContaining('saved chats'), findsOneWidget);
    await settle(tester, 2500);
    expect(find.textContaining('up to date with the server'), findsOneWidget);

    // Launched offline: the saved chats stay.
    await tester.tap(find.byType(Switch));
    await tester.tap(find.text('Close and open the app'));
    await settle(tester, 2500);
    expect(rows(tester).first, top);
    expect(find.textContaining('offline, showing'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await settle(tester, 2500);
    expect(find.textContaining('up to date with the server'), findsOneWidget);
    await close(tester);
  });
}
