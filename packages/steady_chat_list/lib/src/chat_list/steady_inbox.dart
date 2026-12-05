import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:steady_chat_list_core/chat_list.dart';

import 'chat_list_builder.dart';

/// The list of conversations in one widget. It makes and owns the engine;
/// to change chats from code, show folders or keep the list between
/// screens, create a [ChatListEngine] and use [ChatListBuilder].
///
/// Three ways to give it chats:
///
/// ```dart
/// // The chats are in memory: pass the new list when it changes.
/// SteadyInbox<Chat>.list(
///   chats: chats,
///   adapter: adapter,
///   itemBuilder: (context, chat) => ChatTile(chat),
/// )
///
/// // A stream of the whole list (Firestore, a local database).
/// SteadyInbox<Chat>.stream(chats: db.watchChats(), ...)
///
/// // A backend that pages.
/// SteadyInbox<Chat>.source(source: MyChats(api, socket), ...)
/// ```
class SteadyInbox<C> extends StatefulWidget {
  /// Shows [chats], sorted by the adapter. Rebuild with a new list and
  /// the rows that changed animate.
  ///
  /// ```dart
  /// SteadyInbox<Chat>.list(
  ///   chats: state.chats,
  ///   adapter: ChatListAdapter.from(
  ///     id: (chat) => chat.id,
  ///     order: (chat) => chat.lastActivity.millisecondsSinceEpoch,
  ///   ),
  ///   itemBuilder: (context, chat) => ChatTile(chat),
  /// )
  /// ```
  const SteadyInbox.list({
    super.key,
    required List<C> this.chats,
    required this.adapter,
    required this.itemBuilder,
    this.list = ChatListId.main,
    this.controller,
    this.transitionBuilder,
    this.animationDuration = const Duration(milliseconds: 250),
    this.placeholderBuilder,
    this.footerBuilder,
    this.headerSlivers = const [],
    this.padding = EdgeInsets.zero,
    this.physics,
    this.onError,
  })  : stream = null,
        source = null,
        config = const ChatListConfig(),
        store = null;

  /// Shows the newest list of [chats]. Until the first one arrives the
  /// placeholder shows a list that is loading.
  ///
  /// ```dart
  /// SteadyInbox<Chat>.stream(
  ///   chats: database.watchChats(),
  ///   adapter: adapter,
  ///   itemBuilder: (context, chat) => ChatTile(chat),
  /// )
  /// ```
  const SteadyInbox.stream({
    super.key,
    required Stream<List<C>> chats,
    required this.adapter,
    required this.itemBuilder,
    this.list = ChatListId.main,
    this.controller,
    this.transitionBuilder,
    this.animationDuration = const Duration(milliseconds: 250),
    this.placeholderBuilder,
    this.footerBuilder,
    this.headerSlivers = const [],
    this.padding = EdgeInsets.zero,
    this.physics,
    this.onError,
  })  : stream = chats,
        chats = null,
        source = null,
        config = const ChatListConfig(),
        store = null;

  /// Pages the chats of [source] and applies its updates.
  ///
  /// ```dart
  /// SteadyInbox<Chat>.source(
  ///   source: ChatListSource.simple(
  ///     fetchPage: (request) => api.chats(request.cursor, request.limit),
  ///     updates: socket.chatUpdates,
  ///   ),
  ///   adapter: adapter,
  ///   itemBuilder: (context, chat) => ChatTile(chat),
  /// )
  /// ```
  const SteadyInbox.source({
    super.key,
    required ChatListSource<C> this.source,
    required this.adapter,
    required this.itemBuilder,
    this.config = const ChatListConfig(),
    this.store,
    this.list = ChatListId.main,
    this.controller,
    this.transitionBuilder,
    this.animationDuration = const Duration(milliseconds: 250),
    this.placeholderBuilder,
    this.footerBuilder,
    this.headerSlivers = const [],
    this.padding = EdgeInsets.zero,
    this.physics,
    this.onError,
  })  : chats = null,
        stream = null;

  /// The chats of [SteadyInbox.list].
  final List<C>? chats;

  /// The lists of [SteadyInbox.stream].
  final Stream<List<C>>? stream;

  /// The backend of [SteadyInbox.source].
  final ChatListSource<C>? source;

  /// Reads ids and sort values from the app's chat class.
  final ChatListAdapter<C> adapter;

  /// Tunable numbers, for [SteadyInbox.source].
  final ChatListConfig config;

  /// Keeps the top of the list between launches, for
  /// [SteadyInbox.source].
  final ChatListStore<C>? store;

  /// The list to show.
  final ChatListId list;

  /// See [ChatListBuilder.itemBuilder].
  final ChatListItemBuilder<C> itemBuilder;

  /// See [ChatListBuilder.controller].
  final ScrollController? controller;

  /// See [ChatListBuilder.transitionBuilder].
  final ChatRowTransitionBuilder? transitionBuilder;

  /// See [ChatListBuilder.animationDuration].
  final Duration animationDuration;

  /// See [ChatListBuilder.placeholderBuilder].
  final ChatListStateBuilder? placeholderBuilder;

  /// See [ChatListBuilder.footerBuilder].
  final ChatListStateBuilder? footerBuilder;

  /// See [ChatListBuilder.headerSlivers].
  final List<Widget> headerSlivers;

  /// See [ChatListBuilder.padding].
  final EdgeInsetsGeometry padding;

  /// See [ChatListBuilder.physics].
  final ScrollPhysics? physics;

  /// Receives failed requests and errors of the stream.
  final void Function(Object error, StackTrace stackTrace)? onError;

  @override
  State<SteadyInbox<C>> createState() => _SteadyInboxState<C>();
}

class _SteadyInboxState<C> extends State<SteadyInbox<C>> {
  late ChatListEngine<C> _engine;
  _WholeList<C>? _whole;
  StreamSubscription<List<C>>? _lists;

  @override
  void initState() {
    super.initState();
    _create();
  }

  void _create() {
    final source = widget.source;
    final whole = source == null ? _WholeList<C>(widget.chats) : null;
    _whole = whole;
    _engine = ChatListEngine<C>(
      source: source ?? whole!,
      adapter: widget.adapter,
      config: widget.config,
      store: widget.store,
      onError: _report,
    );
    unawaited(_engine.start());
    _lists = widget.stream?.listen(_show, onError: _report);
  }

  void _report(Object error, StackTrace stackTrace) =>
      widget.onError?.call(error, stackTrace);

  void _show(List<C> chats) {
    _whole!.show(chats);
    unawaited(_engine.refresh());
  }

  void _destroy() {
    unawaited(_lists?.cancel());
    _lists = null;
    _engine.dispose();
  }

  @override
  void didUpdateWidget(SteadyInbox<C> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.source, widget.source) ||
        !identical(oldWidget.stream, widget.stream) ||
        !identical(oldWidget.adapter, widget.adapter) ||
        (oldWidget.chats == null) != (widget.chats == null)) {
      _destroy();
      _create();
      return;
    }
    final chats = widget.chats;
    if (chats != null && !identical(oldWidget.chats, chats)) _show(chats);
  }

  @override
  void dispose() {
    _destroy();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ChatListBuilder<C>(
        engine: _engine,
        list: widget.list,
        itemBuilder: widget.itemBuilder,
        controller: widget.controller,
        transitionBuilder: widget.transitionBuilder,
        animationDuration: widget.animationDuration,
        placeholderBuilder: widget.placeholderBuilder,
        footerBuilder: widget.footerBuilder,
        headerSlivers: widget.headerSlivers,
        padding: widget.padding,
        physics: widget.physics,
      );
}

/// A source whose every page is the whole list the app last gave.
class _WholeList<C> implements ChatListSource<C> {
  _WholeList(List<C>? chats) {
    if (chats != null) show(chats);
  }

  List<C>? _chats;
  final Completer<void> _first = Completer<void>();

  void show(List<C> chats) {
    _chats = chats;
    if (!_first.isCompleted) _first.complete();
  }

  @override
  Future<ChatsPage<C>> fetchPage(ChatsPageRequest request) async {
    await _first.future;
    return ChatsPage<C>(chats: _chats!);
  }

  @override
  Stream<ChatListUpdate<C>> get updates => const Stream.empty();

  @override
  Future<List<C>?> fetchChats(List<String> ids) async => null;
}
