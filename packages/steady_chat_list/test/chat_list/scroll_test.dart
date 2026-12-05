import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:steady_chat_list/chat_list.dart';

import 'support.dart';

void main() {
  late ChatListScrollController scroll;

  InboxHarness harness(WidgetTester tester, {int count = 300}) {
    scroll = ChatListScrollController();
    addTearDown(scroll.dispose);
    final h = InboxHarness(tester, count: count, pageSize: 50)
      ..controller = scroll;
    addTearDown(h.dispose);
    return h;
  }

  Future<bool> run(WidgetTester tester, Future<bool> scrolling) async {
    bool? result;
    unawaited(scrolling.then((value) => result = value));
    for (var i = 0; i < 60 && result == null; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(result, isNotNull, reason: 'did not finish');
    // The new offset is laid out with the next frame.
    await tester.pump(const Duration(milliseconds: 16));
    return result!;
  }

  testWidgets('JMP-4 a chat far down: pages load and its row is at the top',
      (tester) async {
    final h = harness(tester);
    await h.open();
    expect(scroll.isAttached, isTrue);
    expect(h.server.requests, hasLength(1));
    expect(await run(tester, scroll.scrollToChat('c150')), isTrue);
    // c300..c150 is 151 rows: four pages of 50.
    expect(h.server.requests, hasLength(4));
    expect(h.topOf('c150'), 0);
    // It stays there on every frame while everything settles.
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(h.topOf('c150'), 0);
    }
    expect(h.onScreen.first, 'c150');
  });

  testWidgets('a row can be put in the middle or at the bottom',
      (tester) async {
    final h = harness(tester);
    await h.open();
    expect(
        await run(tester, scroll.scrollToChat('c270', alignment: 0.5)), isTrue);
    final height = heightOf(const Chat('c270', 0));
    expect(h.topOf('c270'), closeTo((600 - height) / 2, 0.01));
    expect(
        await run(tester, scroll.scrollToChat('c260', alignment: 1)), isTrue);
    expect(
        h.topOf('c260'), closeTo(600 - heightOf(const Chat('c260', 0)), 0.01));
  });

  testWidgets('a row that is built is only scrolled to, without a request',
      (tester) async {
    final h = harness(tester);
    await h.open();
    expect(await run(tester, scroll.scrollToChat('c295')), isTrue);
    expect(h.topOf('c295'), 0);
    expect(h.server.requests, hasLength(1));
  });

  testWidgets('with a duration the last part is animated, frame by frame',
      (tester) async {
    final h = harness(tester);
    await h.open();
    bool? result;
    unawaited(
      scroll
          .scrollToChat('c295', duration: const Duration(milliseconds: 200))
          .then((value) => result = value),
    );
    await h.frames();
    var last = h.position.pixels;
    var moved = 0;
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      final now = h.position.pixels;
      expect(now, greaterThanOrEqualTo(last), reason: 'frame $frame');
      if (now > last) moved++;
      last = now;
    }
    expect(moved, greaterThan(5), reason: 'not one jump');
    expect(result, isTrue);
    expect(h.topOf('c295'), closeTo(0, 0.01));
  });

  testWidgets('the row is found after an update moved it', (tester) async {
    final h = harness(tester);
    await h.open();
    h.position.jumpTo(1500);
    await tester.pumpAndSettle();
    final scrolling = scroll.scrollToChat('c200');
    // While the pages load, the chat gets a message and goes to the top.
    h.engine.apply(const ChatsUpserted([Chat('c200', 9000)]));
    expect(await run(tester, scrolling), isTrue);
    await tester.pumpAndSettle();
    expect(h.onScreen.first, 'c200');
    expect(h.position.pixels, 0);
  });

  testWidgets('false when the chat is not in the list or not known',
      (tester) async {
    final h = harness(tester)..server.put(const Chat('a1', 5, archived: true));
    await h.open();
    final before = h.position.pixels;
    expect(await run(tester, scroll.scrollToChat('a1')), isFalse);
    expect(await run(tester, scroll.scrollToChat('nobody')), isFalse);
    expect(await run(tester, scroll.scrollToChat('c1', maxPages: 1)), isFalse);
    expect(h.position.pixels, before);
  });

  testWidgets('false when no list uses the controller', (tester) async {
    final h = harness(tester);
    expect(scroll.isAttached, isFalse);
    expect(await scroll.scrollToChat('c1'), isFalse);
    await h.open();
    // Another controller takes its place.
    final other = ChatListScrollController();
    addTearDown(other.dispose);
    h.controller = other;
    await h.pump();
    expect(scroll.isAttached, isFalse);
    expect(other.isAttached, isTrue);
    expect(await run(tester, other.scrollToChat('c299')), isTrue);
    // A plain controller, then none.
    final plain = ScrollController();
    addTearDown(plain.dispose);
    h.controller = plain;
    await h.pump();
    expect(other.isAttached, isFalse);
    h.controller = null;
    await h.pump();
    await tester.pumpWidget(const SizedBox());
    expect(other.isAttached, isFalse);
  });

  testWidgets('false when the list goes away while it searches',
      (tester) async {
    final h = harness(tester);
    await h.open();
    final scrolling = scroll.scrollToChat('c150');
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(await run(tester, scrolling), isFalse);
    expect(scroll.isAttached, isFalse);
  });

  testWidgets('false when the widget shows another list meanwhile',
      (tester) async {
    final h = harness(tester);
    await h.open();
    final scrolling = scroll.scrollToChat('c150');
    h.list = ChatListId.archive;
    await h.pump();
    expect(await run(tester, scrolling), isFalse);
  });
}
