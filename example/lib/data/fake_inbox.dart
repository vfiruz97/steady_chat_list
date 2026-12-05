import 'dart:async';
import 'dart:math';

import 'package:steady_chat_list/chat_list.dart';

import 'fake_chat_server.dart' show words;

/// One conversation of the inbox demos: the app's own class. The package
/// reads it through [inboxAdapter].
class InboxChat {
  const InboxChat({
    required this.id,
    required this.title,
    required this.preview,
    required this.time,
    this.unread = 0,
    this.pin,
    this.muted = false,
    this.archived = false,
    this.group = false,
    this.version = 0,
  });

  final String id;
  final String title;

  /// The text of the last message.
  final String preview;

  /// When the last message was sent, in milliseconds.
  final int time;
  final int unread;

  /// Place among the pinned chats, or null.
  final int? pin;
  final bool muted;
  final bool archived;
  final bool group;

  /// Counts up with every change on the server.
  final int version;

  InboxChat copyWith({
    String? preview,
    int? time,
    int? unread,
    int? Function()? pin,
    bool? muted,
    bool? archived,
    int? version,
  }) =>
      InboxChat(
        id: id,
        title: title,
        preview: preview ?? this.preview,
        time: time ?? this.time,
        unread: unread ?? this.unread,
        pin: pin == null ? this.pin : pin(),
        muted: muted ?? this.muted,
        archived: archived ?? this.archived,
        group: group,
        version: version ?? this.version,
      );

  @override
  bool operator ==(Object other) =>
      other is InboxChat &&
      other.id == id &&
      other.preview == preview &&
      other.time == time &&
      other.unread == unread &&
      other.pin == pin &&
      other.muted == muted &&
      other.archived == archived;

  @override
  int get hashCode =>
      Object.hash(id, preview, time, unread, pin, muted, archived);
}

/// How the package reads an [InboxChat].
class InboxAdapter extends ChatListAdapter<InboxChat> {
  const InboxAdapter();

  @override
  String idOf(InboxChat chat) => chat.id;

  @override
  int orderOf(InboxChat chat) => chat.time;

  @override
  ChatListId listOf(InboxChat chat) =>
      chat.archived ? ChatListId.archive : ChatListId.main;

  @override
  int? pinRankOf(InboxChat chat) => chat.pin;

  @override
  int? revisionOf(InboxChat chat) => chat.version;

  @override
  int unreadCountOf(InboxChat chat) => chat.unread;

  @override
  bool isMuted(InboxChat chat) => chat.muted;
}

const inboxAdapter = InboxAdapter();

const _people = [
  'Ada',
  'Bruno',
  'Chiara',
  'Dmitri',
  'Elif',
  'Farid',
  'Greta',
  'Hiro',
  'Ines',
  'Jonas',
  'Kavya',
  'Liam',
  'Mina',
  'Noor',
  'Otto',
  'Priya',
];
const _groups = [
  'Design',
  'Family',
  'Flat 12',
  'Launch',
  'Runners',
  'Book club',
  'Backend',
  'Trip to Porto',
];

/// A simulated backend with [count] conversations: pages them from the
/// newest down, pushes changes, and can be slow or offline.
class FakeInbox implements ChatListSource<InboxChat> {
  FakeInbox(
      {int count = 5000, this.latency = const Duration(milliseconds: 250)}) {
    final random = Random(7);
    final now = DateTime(2026, 12, 5, 12).millisecondsSinceEpoch;
    for (var n = 1; n <= count; n++) {
      final group = n % 5 == 0;
      final name = group
          ? '${_groups[n % _groups.length]} ${n ~/ 5}'
          : '${_people[n % _people.length]} ${_people[(n * 7) % _people.length][0]}. #$n';
      _chats['c$n'] = InboxChat(
        id: 'c$n',
        title: name,
        preview: _sentence(random),
        // Two chats a minute, a few in the same second.
        time: now - (count - n) * 30000 - (n % 3) * 1000,
        unread: n % 4 == 0 ? 1 + n % 7 : 0,
        muted: n % 9 == 0,
        archived: n % 25 == 0,
        group: group,
        pin: n == count - 2 ? 0 : (n == count - 10 ? 1 : null),
      );
    }
    _clock = now;
  }

  final Map<String, InboxChat> _chats = {};
  final StreamController<ChatListUpdate<InboxChat>> _updates =
      StreamController<ChatListUpdate<InboxChat>>.broadcast();
  final Random _random = Random(11);
  late int _clock;

  /// How long every request takes.
  Duration latency;

  /// While true every request fails.
  bool offline = false;

  /// Page requests so far.
  int requests = 0;

  int get count => _chats.length;

  InboxChat? chat(String id) => _chats[id];

  static String _sentence(Random random) => [
        for (var i = 0; i < 3 + random.nextInt(5); i++)
          words[random.nextInt(words.length)],
      ].join(' ');

  ChatPosition _position(InboxChat chat) => inboxAdapter.positionOf(chat);

  @override
  Future<ChatsPage<InboxChat>> fetchPage(ChatsPageRequest request) async {
    requests++;
    await Future<void>.delayed(latency);
    if (offline) throw StateError('No connection');
    final after = request.cursor as ChatPosition?;
    final rows = [
      for (final chat in _chats.values)
        if (inboxAdapter.listOf(chat) == request.list) chat,
    ]..sort((a, b) => _position(a).compareTo(_position(b)));
    final rest = after == null
        ? rows
        : rows.where((chat) => after.isAbove(_position(chat))).toList();
    final page = rest.take(request.limit).toList();
    return ChatsPage(
      chats: page,
      nextCursor: rest.length > page.length ? _position(page.last) : null,
      totalCount: rows.length,
    );
  }

  @override
  Stream<ChatListUpdate<InboxChat>> get updates => _updates.stream;

  @override
  Future<List<InboxChat>?> fetchChats(List<String> ids) async {
    await Future<void>.delayed(latency);
    if (offline) throw StateError('No connection');
    return [
      for (final id in ids)
        if (_chats[id] != null) _chats[id]!,
    ];
  }

  /// Changes a chat on the server and pushes the new copy.
  InboxChat? _change(String id, InboxChat Function(InboxChat chat) edit) {
    final chat = _chats[id];
    if (chat == null) return null;
    final next = edit(chat).copyWith(version: chat.version + 1);
    _chats[id] = next;
    if (!offline) _updates.add(ChatsUpserted([next]));
    return next;
  }

  /// Somebody writes in the chat [id]: it goes to the top.
  void receive(String id) => _change(
        id,
        (chat) => chat.copyWith(
          preview: _sentence(_random),
          time: _clock += 1000,
          unread: chat.unread + 1,
        ),
      );

  /// Somebody writes in a random chat, mostly a recent one.
  String receiveRandom({int among = 300}) {
    final n = count - _random.nextInt(min(among, count));
    receive('c$n');
    return 'c$n';
  }

  /// A request of the user, answered after [latency]. Fails when offline.
  Future<void> _request(
      String id, InboxChat Function(InboxChat chat) edit) async {
    await Future<void>.delayed(latency);
    if (offline) throw StateError('No connection');
    _change(id, edit);
  }

  Future<void> markRead(String id) =>
      _request(id, (chat) => chat.copyWith(unread: 0));

  Future<void> setMuted(String id, {required bool muted}) =>
      _request(id, (chat) => chat.copyWith(muted: muted));

  Future<void> setArchived(String id, {required bool archived}) =>
      _request(id, (chat) => chat.copyWith(archived: archived));

  Future<void> setPinned(String id, {required bool pinned}) => _request(
        id,
        (chat) => chat.copyWith(pin: () => pinned ? -(_clock += 1) : null),
      );

  /// The chat is deleted on another device.
  void delete(String id) {
    if (_chats.remove(id) != null && !offline) {
      _updates.add(ChatsRemoved([id]));
    }
  }

  void dispose() => unawaited(_updates.close());
}
