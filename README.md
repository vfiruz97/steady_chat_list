# steady_chat_list

A Flutter package that gives any chat app a steady message list: it opens at the right place, pages unlimited history with a fixed number of widgets, and never jumps under the reader's eyes.

![Scrolling and jumping through a chat of 10,000,000 messages](https://raw.githubusercontent.com/vfiruz97/steady_chat_list/main/packages/steady_chat_list/screenshots/scrolling.gif)

**Status: `0.2`**. Everything described here is implemented and tested; the API may still change before 1.0. The message list is used in production; the [chat list](#chat-list-the-inbox) is new in 0.2. The [example app](example) shows every feature, and the design decisions are in [DECISIONS.md](DECISIONS.md).

It is made for conversations: chats, group chats, threads and comments, support chat inside any app, AI assistant chats, activity feeds. The list of conversations itself (the inbox) has its own library, [`chat_list.dart`](#chat-list-the-inbox). For product grids or settings lists use a plain `ListView`.

## Quick start

Add the package:

```sh
flutter pub add steady_chat_list
```

Tell the list how to read your message class, then pick where the messages come from.

```dart
final adapter = MessageAdapter<ChatMessage>.from(
  key: (m) => MessageKey(order: m.sentAt.microsecondsSinceEpoch, id: m.id),
  date: (m) => m.sentAt,
  isOutgoing: (m) => m.authorId == myId,
);
```

**You have the messages in a list** (local chats, AI assistants, small conversations). Rebuild with the changed list and the view follows; nothing on screen jumps.

```dart
SteadyChatList<ChatMessage>.list(
  messages: messages,
  adapter: adapter,
  itemBuilder: (context, message, info) => MessageBubble(message),
)
```

**A reactive query delivers the whole conversation** (Drift `watch()`, Firestore `snapshots()`, Supabase realtime):

```dart
SteadyChatList<ChatMessage>.stream(
  stream: db.watchMessages(chatId),
  adapter: adapter,
  itemBuilder: (context, message, info) => MessageBubble(message),
)
```

**A paged backend** (REST, WebSocket, GraphQL…) for histories of any size. Implement three methods:

```dart
class MyBackend implements MessageSource<ChatMessage> {
  @override
  Future<PageResult<ChatMessage>> fetch(PageRequest request) async {
    final rows = await api.history(
      chat: request.list.chatId,
      direction: request.direction.name, // older | newer | around | latest
      anchor: request.anchor?.id,
      limit: request.limit,
    );
    return PageResult(items: rows);
  }

  @override
  Stream<ListEvent<ChatMessage>> events(ListId list) => socket.eventsOf(list);

  @override
  Future<void> markRead(ListId list, MessageKey upTo) =>
      api.markRead(list.chatId, upTo.id);
}

SteadyChatList<ChatMessage>.source(
  source: MyBackend(),
  adapter: adapter,
  list: ListId(chat.id),
  itemBuilder: (context, message, info) => MessageBubble(message),
)
```

What you get in all three modes: the list opens at the saved position, the first unread message or the bottom; it pages in both directions with at most 80 built items; it stays pinned to the bottom for new messages, the keyboard and a growing reply; nothing moves when messages are inserted, edited, deleted or resized; the unread counter and read receipts are tracked; loading, empty and error states have defaults.

### More control

`SteadyChatList` creates a `MessageListHub` (data, shared by lists) and a `MessageListController` (one list) for you; `onController` hands you the controller. Apps that show the same chat twice, keep chats in memory while switching, or share a cache create them once and use `MessageListView`:

```dart
final hub = MessageListHub<ChatMessage>(source: MyBackend(), adapter: adapter);
final controller = MessageListController<ChatMessage>(
  hub: hub,
  list: ListId(chat.id),
  callbacks: MessageListCallbacks(
    onUnreadChanged: (list, count) => badges.set(list.chatId, count),
  ),
)..open();

MessageListView<ChatMessage>(
  controller: controller,
  itemBuilder: (context, message, info) => MessageBubble(
    message,
    showAvatar: info.isLastInGroup,
  ),
  dayHeaderBuilder: (context, day, onTap) => DayChip(day, onTap: onTap),
  footerBuilder: (context) => TypingIndicator(chat.id),
)
```

### Sending

```dart
await controller.insertLocal(
  id: clientId,
  build: (key) => ChatMessage.pending(key: key, text: text),
);
// later, from your backend:
controller.apply(LocalAcked(list, clientId, serverMessage));
// or
controller.apply(LocalFailed(list, clientId, error));
```

The message appears at once at the bottom; when the server confirms it, the same widget (with its state) shows the confirmed message. `info.sendState` tells the bubble what to draw.

### Jumps and search

```dart
controller.jumpTo(reply.targetKey,
    options: const JumpOptions(reason: JumpReason.reply));
controller.jumpToBottom();
controller.jumpToDate(pickedDay);

final search = controller.search(MySearchSource(api));
await search.setQuery('invoice');
await search.next(); // the newest hit; again for older ones
```

A jump over any distance is one request at most, swaps the window in one frame and animates at most one screen. Wrap your bubble in `JumpHighlightBackground(info: info, child: ...)` to flash the target.

### Offline cache and saved position

```dart
final hub = MessageListHub<ChatMessage>(
  source: MyBackend(),
  adapter: adapter,
  // Chats open at once and work offline:
  cache: DriftMessageCache(
    SteadyCacheDatabase(driftDatabase(name: 'chat_cache')), // drift_flutter
    adapter: adapter,
    codec: JsonMessageCodec(ChatMessage.fromJson, (m) => m.toJson()),
  ),
);
```

Without a cache, `viewportStore: await SharedPreferencesViewportStore.create()` is enough to reopen a chat where the reader left it, also after a browser reload. After a reconnect call `controller.invalidate()`: what is on screen is refreshed without moving.

### Reacting to what the list does

Every decision is a replaceable policy (`MessageListPolicies`), and everything the list does is reported twice: as callbacks (`MessageListCallbacks`) and as a stream.

```dart
controller.events.listen((event) {
  switch (event) {
    case ReadUpTo(:final key): api.markRead(chat.id, key.id);
    case UnreadChanged(:final count): badges.set(chat.id, count);
    case MessagesSeen(:final keys): analytics.seen(keys);
    case PageFailed(:final error): log.warning('page failed', error);
    default:
  }
});
```

State you build UI from is exposed as `ValueListenable`s: `unreadCount`, `isAtBottom`, `showScrollDownButton`, `olderEdge` / `newerEdge`, `topVisibleDay`, `currentPinned`, `typingUserIds`, `jumpInProgress`, `selection`.

### Ready-made widgets

All optional and themed with `MessageListTheme` (no Material dependency): `MessageListButtons` (scroll down, next mention, next reaction, with badges), `DayHeader`, `UnreadDivider`, `SwipeToReply`, `JumpHighlightBackground`, default loading, empty and error states.

### Two rules for your item widgets

1. **Give media a size before it loads** (an `AspectRatio` from the dimensions your backend sends). The list keeps the viewport still when a row changes height, but a row that is on screen visibly grows.
2. **Change a message by sending a new object** (`controller.patch`, an event, or a new list). Only the changed rows rebuild.

### Using an AI coding assistant

[AI_GUIDE.md](packages/steady_chat_list/AI_GUIDE.md) is a short rule list for assistants that write code with this package: which mode to pick, layout rules, sending, and a checklist of the usual mistakes. It ships inside the package, but no assistant reads a dependency's files on its own. Add one line to your project's `AGENTS.md`, `CLAUDE.md` or editor rules:

```text
Before writing code that uses steady_chat_list, read AI_GUIDE.md in that package's root directory (its path is in .dart_tool/package_config.json) and follow it.
```

### Debugging

`MessageListView(debugOverlay: true)` draws the anchor line and the state of the window in debug builds; `controller.debugDescribe()` returns the same as text for bug reports.

## Chat list (the inbox)

New in 0.2. The list of conversations is a different problem from the messages of one: rows change places all the time, a few are pinned, and the same chats appear in several tabs. It has its own library, and nothing in it touches the message list:

```dart
import 'package:steady_chat_list/chat_list.dart';
```

Your chat class stays yours. An adapter reads it:

```dart
final chatsAdapter = ChatListAdapter<Chat>.from(
  id: (c) => c.id,
  order: (c) => c.lastMessageAt.microsecondsSinceEpoch, // bigger = higher
  pinRank: (c) => c.pinnedIndex, // null = not pinned; 0 is the top
  unreadCount: (c) => c.unreadCount,
  isMuted: (c) => c.muted,
);
```

**You have the chats** (a `List` in your state, or a stream of query results). Rows come in, leave and change places with an animation:

```dart
SteadyInbox<Chat>.list(
  chats: chats, // any order: the adapter sorts
  adapter: chatsAdapter,
  itemBuilder: (context, chat) => ChatTile(chat),
)
```

`SteadyInbox.stream` takes a `Stream<List<Chat>>` (Firestore, Drift, Supabase).

**Your backend pages them.** Implement `ChatListSource`: one request for a page, a stream of updates, and optionally single chats by id.

```dart
class MyChats implements ChatListSource<Chat> {
  @override
  Future<ChatsPage<Chat>> fetchPage(ChatsPageRequest request) async {
    final r = await api.chats(
      list: request.list.value, // 'main' or 'archive'
      after: request.cursor as String?, // null = the top
      limit: request.limit,
    );
    return ChatsPage(chats: r.chats, nextCursor: r.next); // null = the end
  }

  @override
  Stream<ChatListUpdate<Chat>> get updates => socket.events.map(
        (e) => switch (e) {
          ChatChanged(:final chat) => ChatsUpserted([chat]),
          ChatDeleted(:final id) => ChatsRemoved([id]),
        },
      );

  @override
  Future<List<Chat>?> fetchChats(List<String> ids) => api.chatsById(ids);
}

SteadyInbox<Chat>.source(
  source: MyChats(),
  adapter: chatsAdapter,
  itemBuilder: (context, chat) => ChatTile(chat),
)
```

The cursor is whatever your server uses; the list only hands it back. `request.reason` says whether the page is a next page, a `refresh` or a `reload`, and `request.retry` how many requests failed just before it, for a source that shows its own errors. A chat that an update moves below the loaded pages leaves the list and comes back with its page, so the list never shows a chat in a place the server has not confirmed.

### The engine: folders, counts, optimistic actions

For tabs, unread counts and actions, create a `ChatListEngine` yourself (in a provider, bloc or state object, not in `build`) and show its lists with `ChatListBuilder`:

```dart
final engine = ChatListEngine<Chat>(source: MyChats(), adapter: chatsAdapter);
engine.addFolder(
  ChatListFolder<Chat>(
    id: const ChatListId('unread'),
    contains: (chat) => chat.unreadCount > 0,
  ),
);
await engine.start();

ChatListBuilder<Chat>(
  engine: engine,
  list: const ChatListId('unread'), // default: ChatListId.main
  itemBuilder: (context, chat) => ChatTile(chat),
)
```

- **Counts for badges:** `engine.view(list).unread` and `unreadChanges` give unread chats, muted ones among them, and messages.
- **Optimistic actions:** `final change = engine.update(id, (c) => c.copyWith(muted: true))` shows at once; call `change.commit()` when the server agreed or `change.rollback()` when it failed. Updates from the server that arrive meanwhile are kept under the patch.
- **Pull to refresh:** `await engine.refresh()` loads the top again without clearing the rows. `engine.reload()` starts over; `engine.retryNow()` skips the wait after a failure (call it when the network is back).
- **Open instantly:** give `store:` a `ChatListStore` (three methods over your own storage). The top of the list is saved and shown at the next launch before the server answers, also offline.
- **One chat anywhere in the app:** `engine.watch(id)` is a stream of that chat.
- **Any number of sources:** `engine.addSource(stream)` for a second socket or push messages, and `engine.apply(update)` for a single change.
- **Signing out and in:** an engine holds the chats of one sign-in. Dispose it and create a new one when the user signs out or signs in again, also as the same user, and pass the new one to `ChatListBuilder`.

### Animation

Rows get a default size-and-fade transition. Replace it, per kind of change:

```dart
transitionBuilder: (context, transition, animation, child) =>
    switch (transition) {
      ChatRowTransition.movedIn || ChatRowTransition.movedOut =>
        FadeTransition(opacity: animation, child: child),
      _ => SizeTransition(sizeFactor: animation, child: child),
    },
```

`animationDuration: Duration.zero` turns it off. A row keeps its `State` when it moves. When more rows change in one frame than fit on the screen (a reconnect, the app back from the background), the change is shown at once.

For your own animated list, listen to `engine.view(list).changes`: every change carries the new list and the steps (`ChatRowInserted`, `ChatRowRemoved`, `ChatRowMoved`, `ChatRowUpdated`) that lead to it, with indexes ready for `SliverAnimatedList`.

### Scrolling to a chat

```dart
final scroll = ChatListScrollController(); // pass it as controller:
final found = await scroll.scrollToChat(chatId); // loads pages when needed
```

`engine.view(list).locate(id)` says where a chat is without scrolling: at an index, in another list (the archive), not found, or deeper than `maxPages`.

### What to know

- Rows can have any height. `headerSlivers`, `padding`, `physics`, `placeholderBuilder` (empty, first load, error) and `footerBuilder` (loading the next page, retry) are yours.
- The widgets have no Material dependency and bring no tile: the row is your widget.
- A jump to a chat thousands of rows down is one long frame (about 0.1 ms a row).
- Verified by tests, by the benchmarks, and by hand in Chrome with the example. Not yet run on Android or iOS, and not yet used in a production app.

## Example app

```sh
cd example
flutter run -d chrome        # or macos, an Android or iOS device
```

A menu on the left lists the demos; each has a line that says what it shows: the three simple modes, an AI reply that streams in, a chat with 10,000,000 messages, a group chat with every feature, search navigation, a control panel for the simulated server (latency, failures, storms, remote deletes and edits, lost connection), the offline cache (in memory or SQLite, also in the browser), split view, the event log and theming, and three chat list pages (an engine on 5,000 chats with folders, counts and optimistic actions; the one-widget API with replaceable animation; opening from a snapshot). Scroll anywhere and reload the browser tab: you are back at the same message, at the same pixel.

## Performance

Measured by the [benchmarks](benchmarks/RESULTS.md) in profile mode. On a desktop: a fling through 5,000 messages builds frames in 2 ms (95th percentile); 50 incoming messages per second or 200 reaction updates per second drop no frames; a jump across a million messages is one request; memory stays flat however far you scroll (1,000 messages per chat are kept, 80 rows are built). The chat list with 10,000 chats loaded applies an update in 0.2 ms and builds frames in 3 ms (95th percentile) under 200 new messages a second.

## Packages

| Package | What it is |
| --- | --- |
| [`steady_chat_list`](packages/steady_chat_list) | The Flutter package: controller, view, simple API, widgets |
| [`steady_chat_list_core`](packages/steady_chat_list_core) | Pure Dart: keys, segmented store, hub, policies, cache interface. Exported by `steady_chat_list` |
| [`steady_chat_list_drift`](packages/steady_chat_list_drift) | Optional SQLite cache on [drift](https://pub.dev/packages/drift), also on the web. Not on pub.dev yet |
| [`example`](example) | The demo app |
| [`benchmarks`](benchmarks) | Performance and stress tests, and their [results](benchmarks/RESULTS.md) |

Requires Dart 3.5 / Flutter 3.24 or newer. Android, iOS, web, macOS, Windows and Linux.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## Development

The packages are linked with `pubspec_overrides.yaml` (no pub workspace, so Dart 3.5 keeps working).

```sh
cd packages/steady_chat_list_core
dart pub get
dart test                 # add `-p chrome` to run on the web
dart run benchmark/store_benchmark.dart

# from the repo root
dart format --set-exit-if-changed .
flutter analyze
```
