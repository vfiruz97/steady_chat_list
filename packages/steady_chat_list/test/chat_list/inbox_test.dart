import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:steady_chat_list/chat_list.dart';

import 'support.dart';

Widget frame(Widget child) => Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 400, height: 600, child: child),
      ),
    );

Widget tile(BuildContext context, Chat chat) =>
    SizedBox(height: heightOf(chat), child: Text(chat.id));

Widget? placeholder(BuildContext context, ChatListLoadState state) =>
    Text(state.isComplete ? 'empty' : 'loading');

List<String> shown(WidgetTester tester) {
  final texts = [
    for (final element in find.byType(Text).evaluate())
      (
        (element.widget as Text).data!,
        tester.getTopLeft(find.byWidget(element.widget)).dy,
      ),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final (text, _) in texts) text];
}

void main() {
  group('SteadyInbox.list', () {
    testWidgets('shows the chats sorted, and a new list animates the change',
        (tester) async {
      final transitions = <ChatRowTransition>[];
      Widget build(List<Chat> chats) => frame(
            SteadyInbox<Chat>.list(
              chats: chats,
              adapter: adapter,
              itemBuilder: tile,
              placeholderBuilder: placeholder,
              transitionBuilder: (context, transition, animation, child) {
                transitions.add(transition);
                return FadeTransition(opacity: animation, child: child);
              },
            ),
          );
      const a = Chat('a', 10);
      const b = Chat('b', 20);
      const c = Chat('c', 30);
      await tester.pumpWidget(build(const [a, c, b]));
      await tester.pumpAndSettle();
      expect(shown(tester), ['c', 'b', 'a']);
      expect(transitions, isEmpty);

      await tester.pumpWidget(build(const [a, c, Chat('d', 40)]));
      await tester.pumpAndSettle();
      expect(shown(tester), ['d', 'c', 'a']);
      expect(
        transitions.toSet(),
        {ChatRowTransition.inserted, ChatRowTransition.removed},
      );

      await tester.pumpWidget(build(const []));
      await tester.pumpAndSettle();
      expect(shown(tester), ['empty']);
    });

    testWidgets('a controller can look for a chat that is not there',
        (tester) async {
      final scroll = ChatListScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        frame(
          SteadyInbox<Chat>.list(
            chats: const [Chat('a', 10)],
            adapter: adapter,
            controller: scroll,
            itemBuilder: tile,
          ),
        ),
      );
      await tester.pumpAndSettle();
      bool? found;
      unawaited(scroll.scrollToChat('nobody').then((value) => found = value));
      await tester.pumpAndSettle();
      expect(found, isFalse);
    });

    testWidgets('the same list again changes nothing', (tester) async {
      var builds = 0;
      const chats = [Chat('a', 10)];
      Widget build() => frame(
            SteadyInbox<Chat>.list(
              chats: chats,
              adapter: adapter,
              itemBuilder: (context, chat) {
                builds++;
                return tile(context, chat);
              },
            ),
          );
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      final before = builds;
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      expect(shown(tester), ['a']);
      expect(builds, lessThanOrEqualTo(before + 1));
    });
  });

  group('SteadyInbox.stream', () {
    testWidgets('shows a loading list, then every list of the stream',
        (tester) async {
      final lists = StreamController<List<Chat>>();
      addTearDown(lists.close);
      final errors = <Object>[];
      await tester.pumpWidget(
        frame(
          SteadyInbox<Chat>.stream(
            chats: lists.stream,
            adapter: adapter,
            itemBuilder: tile,
            placeholderBuilder: placeholder,
            onError: (error, stackTrace) => errors.add(error),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(shown(tester), ['loading']);
      lists.add(const [Chat('a', 10), Chat('b', 20)]);
      await tester.pumpAndSettle();
      expect(shown(tester), ['b', 'a']);
      lists.add(const [Chat('a', 30), Chat('b', 20)]);
      await tester.pumpAndSettle();
      expect(shown(tester), ['a', 'b']);
      lists.addError(StateError('database'));
      await tester.pumpAndSettle();
      expect(errors.single, isStateError);
      expect(shown(tester), ['a', 'b']);
      lists.add(const []);
      await tester.pumpAndSettle();
      expect(shown(tester), ['empty']);
      await tester.pumpWidget(const SizedBox());
      expect(lists.hasListener, isFalse);
    });

    testWidgets('another stream starts over', (tester) async {
      final first = StreamController<List<Chat>>();
      final second = StreamController<List<Chat>>();
      addTearDown(first.close);
      addTearDown(second.close);
      Widget build(Stream<List<Chat>> chats) => frame(
            SteadyInbox<Chat>.stream(
              chats: chats,
              adapter: adapter,
              itemBuilder: tile,
              placeholderBuilder: placeholder,
            ),
          );
      await tester.pumpWidget(build(first.stream));
      first.add(const [Chat('a', 10)]);
      await tester.pumpAndSettle();
      expect(shown(tester), ['a']);
      await tester.pumpWidget(build(second.stream));
      await tester.pumpAndSettle();
      expect(first.hasListener, isFalse);
      expect(shown(tester), ['loading']);
      second.add(const [Chat('z', 10)]);
      await tester.pumpAndSettle();
      expect(shown(tester), ['z']);
    });
  });

  group('SteadyInbox.source', () {
    testWidgets('pages the source, applies its updates and lets go of it',
        (tester) async {
      final server = InboxServer(chatsNamed(100));
      final errors = <Object>[];
      final scroll = ChatListScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        frame(
          SteadyInbox<Chat>.source(
            source: server,
            adapter: adapter,
            config: const ChatListConfig(pageSize: 30),
            store: InMemoryChatListStore<Chat>(),
            controller: scroll,
            itemBuilder: tile,
            onError: (error, stackTrace) => errors.add(error),
            footerBuilder: (context, state) => null,
            headerSlivers: const [
              SliverToBoxAdapter(child: SizedBox(height: 10))
            ],
            padding: const EdgeInsets.only(top: 6),
            physics: const ClampingScrollPhysics(),
            animationDuration: const Duration(milliseconds: 100),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(shown(tester).take(2), ['c100', 'c99']);
      expect(tester.getTopLeft(find.text('c100')).dy, 16);
      expect(server.requests.first.limit, 30);
      server.pushed.add(const ChatsUpserted([Chat('new', 5000)]));
      await tester.pumpAndSettle();
      expect(shown(tester).first, 'new');
      expect(scroll.isAttached, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(server.pushed.hasListener, isFalse);
      expect(errors, isEmpty);
    });

    testWidgets('a failing source is reported to onError', (tester) async {
      final server = InboxServer(chatsNamed(3))..failNext = 1;
      final errors = <Object>[];
      await tester.pumpWidget(
        frame(
          SteadyInbox<Chat>.source(
            source: server,
            adapter: adapter,
            itemBuilder: tile,
            onError: (error, stackTrace) => errors.add(error),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(errors.single, isStateError);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(shown(tester), ['c3', 'c2', 'c1']);
      // Without onError nothing is thrown either.
      await tester.pumpWidget(
        frame(
          SteadyInbox<Chat>.source(
            source: InboxServer()..failNext = 1,
            adapter: adapter,
            itemBuilder: tile,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('from a source to a list starts over', (tester) async {
      final server = InboxServer(chatsNamed(3));
      await tester.pumpWidget(
        frame(
          SteadyInbox<Chat>.source(
            source: server,
            adapter: adapter,
            itemBuilder: tile,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(shown(tester), ['c3', 'c2', 'c1']);
      await tester.pumpWidget(
        frame(
          const SteadyInbox<Chat>.list(
            chats: [Chat('x', 1)],
            adapter: adapter,
            itemBuilder: tile,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(shown(tester), ['x']);
      expect(server.pushed.hasListener, isFalse);
    });
  });
}
