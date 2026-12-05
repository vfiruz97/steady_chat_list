import 'dart:async';

import 'package:flutter/material.dart';
import 'package:steady_chat_list/chat_list.dart';

import '../data/fake_inbox.dart';
import '../widgets/inbox_tile.dart';

Widget _toolbar(List<Widget> children) => Material(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: children,
        ),
      ),
    );

Widget? _placeholder(BuildContext context, ChatListLoadState state) => Center(
      child: state.error != null
          ? const Text('No connection. Trying again...')
          : state.isComplete
              ? const Text('No chats here')
              : const CircularProgressIndicator(),
    );

Widget? _footer(BuildContext context, ChatListLoadState state) {
  if (state.error != null) {
    return const Padding(
      padding: EdgeInsets.all(16),
      child: Center(child: Text('Could not load more. Trying again...')),
    );
  }
  if (!state.isLoading) return null;
  return const Padding(
    padding: EdgeInsets.all(16),
    child: Center(
      child: SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );
}

const _unreadList = ChatListId('unread');
const _groupsList = ChatListId('groups');

/// The whole inbox: an engine on a paged backend with live updates,
/// folders with unread counts, optimistic actions and jump to a chat.
class InboxPage extends StatefulWidget {
  const InboxPage({super.key});

  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  final FakeInbox _server = FakeInbox();
  late final ChatListEngine<InboxChat> _engine;
  final ChatListScrollController _scroll = ChatListScrollController();
  final TextEditingController _number = TextEditingController(text: '2501');
  ChatListId _list = ChatListId.main;
  Timer? _traffic;
  Timer? _flash;
  String? _highlight;
  String _status = '';

  static const _tabs = [
    (ChatListId.main, 'All'),
    (_unreadList, 'Unread'),
    (_groupsList, 'Groups'),
    (ChatListId.archive, 'Archive'),
  ];

  @override
  void initState() {
    super.initState();
    _engine = ChatListEngine<InboxChat>(
      source: _server,
      adapter: inboxAdapter,
      onError: (error, stackTrace) => debugPrint('inbox: $error'),
    )
      // A folder is a rule over the app's own class.
      ..addFolder(
        ChatListFolder<InboxChat>(
          id: _unreadList,
          contains: (chat) => chat.unread > 0,
        ),
      )
      ..addFolder(
        ChatListFolder<InboxChat>(
          id: _groupsList,
          contains: (chat) => chat.group,
          lists: const [ChatListId.main, ChatListId.archive],
        ),
      )
      ..start();
    _setTraffic(true);
  }

  @override
  void dispose() {
    _traffic?.cancel();
    _flash?.cancel();
    _engine.dispose();
    _server.dispose();
    _scroll.dispose();
    _number.dispose();
    super.dispose();
  }

  void _setTraffic(bool on, {int perSecond = 1}) {
    _traffic?.cancel();
    _traffic = on
        ? Timer.periodic(
            Duration(milliseconds: 1000 ~/ perSecond),
            (_) => _server.receiveRandom(),
          )
        : null;
    setState(
      () => _status = !on
          ? 'Quiet'
          : perSecond == 1
              ? 'One new message a second'
              : '$perSecond new messages a second',
    );
  }

  /// Shows the change at once; the server confirms or the change is
  /// taken back.
  void _optimistic(
    InboxChat chat,
    InboxChat Function(InboxChat chat) patch,
    Future<void> Function() request,
  ) {
    final change = _engine.update(chat.id, patch);
    request().then(
      (_) => change.commit(),
      onError: (Object error) {
        change.rollback();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Offline: the change was undone')),
          );
        }
      },
    );
  }

  Future<void> _find() async {
    final id = 'c${_number.text.trim()}';
    setState(() => _status = 'Looking for $id...');
    final found = await _scroll.scrollToChat(
      id,
      alignment: 0.3,
      maxPages: 200,
      duration: const Duration(milliseconds: 300),
    );
    if (!mounted) return;
    _flash?.cancel();
    _flash = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _highlight = null);
    });
    setState(() {
      _highlight = found ? id : null;
      _status = found
          ? 'Found $id after ${_server.requests} page requests'
          : '$id is not in this list';
    });
  }

  Widget _tile(BuildContext context, InboxChat chat) => InboxTile(
        chat: chat,
        highlighted: chat.id == _highlight,
        onTap: chat.unread == 0
            ? null
            : () => _optimistic(
                  chat,
                  (c) => c.copyWith(unread: 0),
                  () => _server.markRead(chat.id),
                ),
        onPin: () => _optimistic(
          chat,
          (c) => c.copyWith(pin: () => c.pin == null ? -1 : null),
          () => _server.setPinned(chat.id, pinned: chat.pin == null),
        ),
        onMute: () => _optimistic(
          chat,
          (c) => c.copyWith(muted: !chat.muted),
          () => _server.setMuted(chat.id, muted: !chat.muted),
        ),
        onArchive: () => _optimistic(
          chat,
          (c) => c.copyWith(archived: !chat.archived),
          () => _server.setArchived(chat.id, archived: !chat.archived),
        ),
      );

  @override
  Widget build(BuildContext context) => Column(
        children: [
          _toolbar([
            FilledButton.tonal(
              // In a chat a few rows down, so the move can be seen.
              onPressed: () {
                final chats = _engine.view(_list).chats;
                if (chats.length > 8) _server.receive(chats[8].id);
              },
              child: const Text('New message'),
            ),
            FilledButton.tonal(
              onPressed: () => _setTraffic(true, perSecond: 20),
              child: const Text('Storm: 20 a second'),
            ),
            FilledButton.tonal(
              onPressed: () => _setTraffic(false),
              child: const Text('Quiet'),
            ),
            FilledButton.tonal(
              onPressed: () {
                final top = _engine.view(_list).chats;
                if (top.isNotEmpty) _server.delete(top.first.id);
              },
              child: const Text('Delete the top chat elsewhere'),
            ),
            SizedBox(
              width: 90,
              child: TextField(
                controller: _number,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixText: 'c',
                  labelText: 'Chat',
                ),
                onSubmitted: (_) => _find(),
              ),
            ),
            FilledButton(onPressed: _find, child: const Text('Find chat')),
            SwitchListTileLike(
              label: 'Offline',
              value: _server.offline,
              onChanged: (offline) {
                setState(() => _server.offline = offline);
                // Back online: don't wait for the next retry.
                if (!offline) _engine.reload();
              },
            ),
            Text(_status, style: Theme.of(context).textTheme.bodySmall),
          ]),
          Material(
            child: Row(
              children: [
                for (final (id, label) in _tabs)
                  Expanded(
                    child: _Tab(
                      label: label,
                      view: _engine.view(id),
                      selected: id == _list,
                      onTap: () => setState(() => _list = id),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _engine.refresh,
              child: ChatListBuilder<InboxChat>(
                engine: _engine,
                list: _list,
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                itemBuilder: _tile,
                placeholderBuilder: _placeholder,
                footerBuilder: _footer,
              ),
            ),
          ),
        ],
      );
}

/// A tab with the unread count of its list.
class _Tab extends StatelessWidget {
  const _Tab({
    required this.label,
    required this.view,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final ChatFolderView<InboxChat> view;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              width: 2,
              color: selected ? scheme.primary : Colors.transparent,
            ),
          ),
        ),
        child: StreamBuilder<ChatListUnread>(
          stream: view.unreadChanges,
          builder: (context, _) {
            final unread = view.unread;
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
                if (!unread.isEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    '${unread.chats + unread.mutedChats}',
                    style: TextStyle(fontSize: 12, color: scheme.primary),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A switch with a label that fits in a toolbar.
class SwitchListTileLike extends StatelessWidget {
  const SwitchListTileLike({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          Switch(value: value, onChanged: onChanged),
        ],
      );
}

/// `SteadyInbox.list`: the app owns a plain `List` and calls `setState`.
class SimpleInboxPage extends StatefulWidget {
  const SimpleInboxPage({super.key});

  @override
  State<SimpleInboxPage> createState() => _SimpleInboxPageState();
}

enum _Motion { standard, fade, slide, none }

class _SimpleInboxPageState extends State<SimpleInboxPage> {
  final FakeInbox _seed = FakeInbox(count: 12);
  late List<InboxChat> _chats = [
    for (var n = 1; n <= _seed.count; n++) _seed.chat('c$n')!,
  ];
  int _next = 13;
  int _clock = DateTime(2026, 12, 5, 13).millisecondsSinceEpoch;
  _Motion _motion = _Motion.standard;

  @override
  void dispose() {
    _seed.dispose();
    super.dispose();
  }

  void _change(void Function(List<InboxChat> list) edit) {
    final copy = [..._chats];
    edit(copy);
    // A new list each time, like any immutable state.
    setState(() => _chats = copy);
  }

  ChatRowTransitionBuilder? get _transition => switch (_motion) {
        _Motion.standard || _Motion.none => null,
        _Motion.fade => (context, transition, animation, child) =>
            FadeTransition(opacity: animation, child: child),
        // A row that only changes its place slides in from the left; a
        // new one grows. The package says which is which.
        _Motion.slide => (context, transition, animation, child) =>
            switch (transition) {
              ChatRowTransition.movedIn => SlideTransition(
                  position: animation.drive(
                    Tween(begin: const Offset(-1, 0), end: Offset.zero)
                        .chain(CurveTween(curve: Curves.easeOutCubic)),
                  ),
                  child: child,
                ),
              _ => SizeTransition(
                  sizeFactor: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
            },
      };

  @override
  Widget build(BuildContext context) => Column(
        children: [
          _toolbar([
            FilledButton.tonal(
              onPressed: () => _change((list) {
                final at = (_next * 7) % list.length;
                list[at] = list[at].copyWith(
                  preview: 'A new message, number ${_next++}',
                  time: _clock += 60000,
                  unread: list[at].unread + 1,
                );
              }),
              child: const Text('New message in a chat'),
            ),
            FilledButton.tonal(
              onPressed: () => _change((list) {
                final n = _next++;
                list.add(
                  InboxChat(
                    id: 'n$n',
                    title: 'New chat $n',
                    preview: 'Hello!',
                    time: _clock += 60000,
                    unread: 1,
                  ),
                );
              }),
              child: const Text('Add a chat'),
            ),
            FilledButton.tonal(
              onPressed: _chats.isEmpty
                  ? null
                  : () => _change((list) => list.removeAt(list.length ~/ 2)),
              child: const Text('Remove one'),
            ),
            FilledButton.tonal(
              onPressed: () => _change((list) {
                for (var i = 0; i < list.length; i++) {
                  list[i] = list[i].copyWith(unread: 0);
                }
              }),
              child: const Text('Read all'),
            ),
            SegmentedButton<_Motion>(
              segments: const [
                ButtonSegment(value: _Motion.standard, label: Text('Default')),
                ButtonSegment(value: _Motion.fade, label: Text('Fade')),
                ButtonSegment(value: _Motion.slide, label: Text('Slide')),
                ButtonSegment(value: _Motion.none, label: Text('None')),
              ],
              selected: {_motion},
              onSelectionChanged: (value) =>
                  setState(() => _motion = value.single),
            ),
          ]),
          const Divider(height: 1),
          Expanded(
            child: SteadyInbox<InboxChat>.list(
              chats: _chats,
              adapter: inboxAdapter,
              transitionBuilder: _transition,
              animationDuration: _motion == _Motion.none
                  ? Duration.zero
                  : const Duration(milliseconds: 300),
              itemBuilder: (context, chat) => InboxTile(chat: chat),
              placeholderBuilder: _placeholder,
            ),
          ),
        ],
      );
}

/// Keeps the top of the list between launches: what the user saw last
/// is on screen before the server answers.
class InboxSnapshotPage extends StatefulWidget {
  const InboxSnapshotPage({super.key});

  @override
  State<InboxSnapshotPage> createState() => _InboxSnapshotPageState();
}

class _InboxSnapshotPageState extends State<InboxSnapshotPage> {
  // A slow server, so the saved chats can be seen before it answers.
  final FakeInbox _server =
      FakeInbox(count: 400, latency: const Duration(milliseconds: 1500));

  /// In an app this writes a file or a database row.
  final InMemoryChatListStore<InboxChat> _store =
      InMemoryChatListStore<InboxChat>();
  late ChatListEngine<InboxChat> _engine;
  int _launch = 0;

  @override
  void initState() {
    super.initState();
    _engine = _start();
  }

  ChatListEngine<InboxChat> _start() => ChatListEngine<InboxChat>(
        source: _server,
        adapter: inboxAdapter,
        store: _store,
        onError: (error, stackTrace) => debugPrint('inbox: $error'),
      )..start();

  /// Closes the "app" (the snapshot is saved) and opens it again.
  void _restart() {
    _engine.dispose();
    setState(() {
      _launch++;
      _engine = _start();
    });
  }

  @override
  void dispose() {
    _engine.dispose();
    _server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final main = _engine.view(ChatListId.main);
    return Column(
      children: [
        _toolbar([
          FilledButton(
            onPressed: _restart,
            child: const Text('Close and open the app'),
          ),
          FilledButton.tonal(
            onPressed: () => _server.receiveRandom(among: 30),
            child: const Text('New message'),
          ),
          FilledButton.tonal(
            onPressed: () {
              final chats = main.chats;
              if (chats.isNotEmpty) _server.delete(chats.first.id);
            },
            child: const Text('Delete the top chat elsewhere'),
          ),
          SwitchListTileLike(
            label: 'Offline',
            value: _server.offline,
            onChanged: (offline) {
              setState(() => _server.offline = offline);
              if (!offline) _engine.retryNow();
            },
          ),
          StreamBuilder<ChatListLoadState>(
            key: ValueKey(_launch),
            stream: main.loadStates,
            builder: (context, _) {
              final state = main.loadState;
              final saved = _store.snapshot;
              return Text(
                state.hasStarted
                    ? 'Launch ${_launch + 1}: up to date with the server'
                    : saved == null
                        ? 'Launch ${_launch + 1}: nothing saved yet, loading...'
                        : state.error != null || _server.offline
                            ? 'Launch ${_launch + 1}: offline, showing '
                                '${saved.chats.length} saved chats'
                            : 'Launch ${_launch + 1}: showing '
                                '${saved.chats.length} saved chats, '
                                'the server is answering...',
                style: Theme.of(context).textTheme.bodySmall,
              );
            },
          ),
        ]),
        const Divider(height: 1),
        Expanded(
          child: ChatListBuilder<InboxChat>(
            key: ValueKey(_launch),
            engine: _engine,
            itemBuilder: (context, chat) => InboxTile(chat: chat),
            placeholderBuilder: _placeholder,
            footerBuilder: _footer,
          ),
        ),
      ],
    );
  }
}
