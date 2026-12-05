import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:steady_chat_list/chat_list.dart';

class Chat {
  const Chat(
    this.id,
    this.order, {
    this.pin,
    this.archived = false,
    this.unread = 0,
    this.title,
  });

  final String id;
  final int order;
  final int? pin;
  final bool archived;
  final int unread;
  final String? title;

  Chat copyWith({int? order, int? unread, String? title}) => Chat(
        id,
        order ?? this.order,
        pin: pin,
        archived: archived,
        unread: unread ?? this.unread,
        title: title ?? this.title,
      );

  @override
  bool operator ==(Object other) =>
      other is Chat &&
      other.id == id &&
      other.order == order &&
      other.pin == pin &&
      other.archived == archived &&
      other.unread == unread &&
      other.title == title;

  @override
  int get hashCode => Object.hash(id, order, pin, archived, unread, title);

  @override
  String toString() => 'Chat($id, $order)';
}

class ChatAdapter extends ChatListAdapter<Chat> {
  const ChatAdapter();

  @override
  String idOf(Chat chat) => chat.id;

  @override
  int orderOf(Chat chat) => chat.order;

  @override
  int? pinRankOf(Chat chat) => chat.pin;

  @override
  ChatListId listOf(Chat chat) =>
      chat.archived ? ChatListId.archive : ChatListId.main;

  @override
  int unreadCountOf(Chat chat) => chat.unread;
}

const adapter = ChatAdapter();

/// `c1..cN`, the last one newest.
List<Chat> chatsNamed(int count) =>
    [for (var i = 1; i <= count; i++) Chat('c$i', i * 10)];

/// Rows are not all the same height: 40, 50, 60 or 70.
double heightOf(Chat chat) {
  final digits = chat.id.replaceAll(RegExp('[^0-9]'), '');
  final number = digits.isEmpty ? chat.id.length : int.parse(digits);
  return 40 + (number % 4) * 10;
}

/// A backend that pages its chats.
class InboxServer implements ChatListSource<Chat> {
  InboxServer([Iterable<Chat> chats = const []]) {
    chats.forEach(put);
  }

  final Map<String, Chat> chats = {};
  final List<ChatsPageRequest> requests = [];
  int failNext = 0;
  Completer<void>? gate;
  final StreamController<ChatListUpdate<Chat>> pushed =
      StreamController<ChatListUpdate<Chat>>.broadcast();

  void put(Chat chat) => chats[chat.id] = chat;

  @override
  Future<ChatsPage<Chat>> fetchPage(ChatsPageRequest request) async {
    requests.add(request);
    await gate?.future;
    if (failNext > 0) {
      failNext--;
      throw StateError('offline');
    }
    final after = request.cursor as ChatPosition?;
    final rows = [
      for (final chat in chats.values)
        if (adapter.listOf(chat) == request.list) chat,
    ]..sort((a, b) => adapter.positionOf(a).compareTo(adapter.positionOf(b)));
    final rest = [
      for (final chat in rows)
        if (after == null || after.isAbove(adapter.positionOf(chat))) chat,
    ];
    final page = rest.take(request.limit).toList();
    return ChatsPage(
      chats: page,
      nextCursor:
          rest.length > page.length ? adapter.positionOf(page.last) : null,
    );
  }

  @override
  Stream<ChatListUpdate<Chat>> get updates => pushed.stream;

  @override
  Future<List<Chat>?> fetchChats(List<String> ids) async => [
        for (final id in ids)
          if (chats[id] != null) chats[id]!,
      ];
}

/// A row with state, so tests can see when a row is made anew.
class Tile extends StatefulWidget {
  const Tile(this.chat, this.inits, {super.key});

  final Chat chat;
  final List<String> inits;

  @override
  State<Tile> createState() => _TileState();
}

class _TileState extends State<Tile> {
  @override
  void initState() {
    super.initState();
    widget.inits.add(widget.chat.id);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: heightOf(widget.chat),
        child: Text('${widget.chat.id} ${widget.chat.title ?? ''}'),
      );
}

/// A real `ChatListBuilder` on an [InboxServer].
class InboxHarness {
  InboxHarness(
    this.tester, {
    int count = 100,
    int pageSize = 20,
    Iterable<Chat>? chats,
  }) : server = InboxServer(chats ?? chatsNamed(count)) {
    engine = ChatListEngine<Chat>(
      source: server,
      adapter: adapter,
      config: ChatListConfig(pageSize: pageSize),
      onError: (error, stackTrace) => errors.add(error),
    );
  }

  final WidgetTester tester;
  final InboxServer server;
  late final ChatListEngine<Chat> engine;
  final List<Object> errors = [];
  final List<String> inits = [];

  /// Every transition a row was built with.
  final List<(ChatRowTransition, String)> transitions = [];

  ScrollController? controller;
  ChatListId list = ChatListId.main;
  Duration duration = const Duration(milliseconds: 250);
  bool customTransition = false;
  bool placeholder = true;
  bool footer = true;
  List<Widget> headers = const [];
  static const Size size = Size(400, 600);

  ChatFolderView<Chat> get view => engine.view(list);

  Widget build() => Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: size,
            child: ChatListBuilder<Chat>(
              engine: engine,
              list: list,
              controller: controller,
              animationDuration: duration,
              headerSlivers: headers,
              itemBuilder: (context, chat) => Tile(chat, inits),
              transitionBuilder: customTransition
                  ? (context, transition, animation, child) {
                      final tile = child is KeyedSubtree ? child.child : child;
                      transitions.add((transition, (tile as Tile).chat.id));
                      return FadeTransition(opacity: animation, child: child);
                    }
                  : null,
              placeholderBuilder: placeholder
                  ? (context, state) => Text(
                        state.error != null
                            ? 'failed'
                            : state.isComplete
                                ? 'empty'
                                : 'loading',
                      )
                  : null,
              footerBuilder: footer
                  ? (context, state) => state.isLoading
                      ? const SizedBox(height: 30, child: Text('more...'))
                      : state.error != null
                          ? const SizedBox(height: 30, child: Text('retry'))
                          : null
                  : null,
            ),
          ),
        ),
      );

  Future<void> pump() => tester.pumpWidget(build());

  /// Lets an update reach the widget and be built, without time passing.
  Future<void> frames([int count = 3]) async {
    for (var i = 0; i < count; i++) {
      await tester.pump();
    }
  }

  /// Starts the engine, shows the list and lets it load.
  Future<void> open() async {
    unawaited(engine.start());
    await pump();
    await tester.pumpAndSettle();
  }

  ScrollPosition get position =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position;

  /// The ids of the built rows that are on screen, top first.
  List<String> get onScreen {
    final tiles = [
      for (final element in find.byType(Tile).evaluate())
        (
          (element.widget as Tile).chat.id,
          tester.getTopLeft(find.byWidget(element.widget)).dy,
          tester.getSize(find.byWidget(element.widget)).height,
        ),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    return [
      for (final (id, top, height) in tiles)
        if (top + height > 0 && top < size.height) id,
    ];
  }

  double topOf(String id) => tester
      .getTopLeft(find.byKey(ValueKey<String>(id), skipOffstage: false))
      .dy;

  double heightOfRow(String id) => tester
      .getSize(find.byKey(ValueKey<String>(id), skipOffstage: false))
      .height;

  void dispose() => engine.dispose();
}
