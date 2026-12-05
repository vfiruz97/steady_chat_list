import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:steady_chat_list_core/chat_list.dart';

import 'chat_list_scroll_controller.dart';

/// Why a row of a `ChatListBuilder` is animating.
///
/// ```dart
/// if (transition == ChatRowTransition.removed) return FadeTransition(...);
/// ```
enum ChatRowTransition {
  /// The chat came into the list.
  inserted,

  /// The chat left the list. The animation runs from 1 to 0.
  removed,

  /// The chat changed its place: this is the row at the new place.
  movedIn,

  /// The chat changed its place: this is the row leaving the old place.
  /// The animation runs from 1 to 0.
  movedOut,
}

/// Builds one row of a `ChatListBuilder`.
///
/// ```dart
/// itemBuilder: (context, chat) => ChatTile(chat: chat),
/// ```
typedef ChatListItemBuilder<C> = Widget Function(BuildContext context, C chat);

/// Wraps a row while it comes in, leaves or moves. [animation] runs from
/// 0 to 1 for a row that comes, from 1 to 0 for one that goes.
///
/// ```dart
/// transitionBuilder: (context, transition, animation, child) =>
///     FadeTransition(opacity: animation, child: child),
/// ```
typedef ChatRowTransitionBuilder = Widget Function(
  BuildContext context,
  ChatRowTransition transition,
  Animation<double> animation,
  Widget child,
);

/// Builds what a `ChatListBuilder` shows for a load state: the
/// placeholder of a list without rows, or the footer under the rows.
///
/// ```dart
/// placeholderBuilder: (context, state) => state.isComplete
///     ? const Text('No chats yet')
///     : const Text('Loading...'),
/// ```
typedef ChatListStateBuilder = Widget? Function(
  BuildContext context,
  ChatListLoadState state,
);

/// Shows one list of a [ChatListEngine]: rows come in, leave and move
/// with an animation, and the next page loads as the end comes near.
///
/// The widget draws no row itself: [itemBuilder] does. It uses no
/// Material or Cupertino widget, so it sits in any app; wrap it in a
/// `RefreshIndicator` with `onRefresh: engine.refresh` for
/// pull-to-refresh.
///
/// ```dart
/// ChatListBuilder<Chat>(
///   engine: engine,
///   itemBuilder: (context, chat) => ChatTile(chat: chat),
///   placeholderBuilder: (context, state) =>
///       Center(child: Text(state.isComplete ? 'No chats' : 'Loading...')),
/// )
/// ```
class ChatListBuilder<C> extends StatefulWidget {
  /// Creates the list.
  const ChatListBuilder({
    super.key,
    required this.engine,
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
    this.loadMoreExtent = 600,
  });

  /// The engine that owns the chats. The app creates, starts and disposes
  /// it.
  final ChatListEngine<C> engine;

  /// The list to show: [ChatListId.main], [ChatListId.archive] or the id
  /// of a folder.
  final ChatListId list;

  /// Builds a row.
  final ChatListItemBuilder<C> itemBuilder;

  /// Scrolls the list. A [ChatListScrollController] can also bring a chat
  /// into view.
  final ScrollController? controller;

  /// Wraps a row that comes in, leaves or moves. Null: the row grows or
  /// shrinks and fades.
  ///
  /// ```dart
  /// transitionBuilder: (context, transition, animation, child) =>
  ///     SizeTransition(sizeFactor: animation, child: child),
  /// ```
  final ChatRowTransitionBuilder? transitionBuilder;

  /// How long a row takes to come in or leave. [Duration.zero]: rows
  /// change without an animation.
  final Duration animationDuration;

  /// Builds what fills the list while it has no rows: read the state to
  /// tell loading, an error and an empty list apart. Null: nothing.
  ///
  /// ```dart
  /// placeholderBuilder: (context, state) {
  ///   if (state.error != null) return const Text('No connection');
  ///   return Text(state.isComplete ? 'No chats yet' : 'Loading...');
  /// },
  /// ```
  final ChatListStateBuilder? placeholderBuilder;

  /// Builds what sits under the last row: a spinner while the next page
  /// loads, a message when it failed. Null, or returning null: nothing.
  ///
  /// ```dart
  /// footerBuilder: (context, state) =>
  ///     state.isLoading ? const MySpinner() : null,
  /// ```
  final ChatListStateBuilder? footerBuilder;

  /// Slivers above the rows: a search field, an "Archived chats" row.
  final List<Widget> headerSlivers;

  /// Space around the rows.
  final EdgeInsetsGeometry padding;

  /// The scroll physics. Null: the platform's.
  final ScrollPhysics? physics;

  /// The next page is asked for when less than this many pixels remain
  /// below the viewport.
  final double loadMoreExtent;

  @override
  State<ChatListBuilder<C>> createState() => _ChatListBuilderState<C>();
}

class _ChatListBuilderState<C> extends State<ChatListBuilder<C>>
    implements ChatListScrollTarget {
  late ChatFolderView<C> _view;
  StreamSubscription<ChatListChange<C>>? _changes;
  StreamSubscription<ChatListLoadState>? _states;
  GlobalKey<SliverAnimatedListState> _listKey = GlobalKey();
  List<C> _rows = const [];

  /// The row of every chat in [_rows], worked out when it is asked for.
  List<C>? _indexedRows;
  final Map<String, int> _indexById = {};

  /// Chats whose row at this place came from another place.
  final Set<String> _moved = {};

  /// Rows moved, added and removed since the last frame.
  int _stepsThisFrame = 0;

  /// A key for the row of every chat that was built: the row keeps its
  /// state when a transition is put around it or taken away, and the
  /// list finds the row to scroll to it.
  final Map<String, GlobalKey> _rowKeys = {};

  ScrollController? _ownController;

  /// The position of this list, for a controller that several lists
  /// share.
  ScrollPosition? _ownPosition;
  Timer? _retry;
  int _failures = 0;
  bool _checkScheduled = false;

  ScrollController get _controller =>
      widget.controller ?? (_ownController ??= ScrollController());

  @override
  void initState() {
    super.initState();
    _attachController();
    _listen();
  }

  @override
  void didUpdateWidget(ChatListBuilder<C> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      final old = oldWidget.controller;
      if (old is ChatListScrollController) old.detachList(this);
      _attachController();
    }
    if (!identical(oldWidget.engine, widget.engine) ||
        oldWidget.list != widget.list) {
      _unlisten();
      _listKey = GlobalKey();
      _listen();
    }
  }

  void _attachController() {
    final controller = widget.controller;
    if (controller is ChatListScrollController) controller.attachList(this);
  }

  void _listen() {
    _view = widget.engine.view(widget.list);
    _rows = _view.chats;
    _moved.clear();
    _rowKeys.clear();
    _failures = 0;
    _changes = _view.changes.listen(_onChange);
    _states = _view.loadStates.listen(_onState);
    _scheduleCheck();
  }

  void _unlisten() {
    unawaited(_changes?.cancel());
    unawaited(_states?.cancel());
    _retry?.cancel();
    _retry = null;
  }

  @override
  void dispose() {
    _unlisten();
    final controller = widget.controller;
    if (controller is ChatListScrollController) controller.detachList(this);
    _ownController?.dispose();
    super.dispose();
  }

  void _onState(ChatListLoadState state) {
    if (state.error == null && !state.isLoading) _failures = 0;
    setState(() {});
    _scheduleCheck();
  }

  void _onChange(ChatListChange<C> change) {
    final list = _listKey.currentState;
    final animated = widget.animationDuration > Duration.zero;
    if (change.isReset || list == null || !animated) {
      _reset(change.chats);
      return;
    }
    final adapter = widget.engine.adapter;
    final rows = List<C>.of(_rows);
    // Rows of a page that loaded were there all along: no animation. Nor
    // for more steps in one frame than rows fit on the screen: rows that
    // grow from nothing would all be built in that frame.
    final duration = change.fromPage || _isMoreThanFits(change)
        ? Duration.zero
        : widget.animationDuration;
    for (final op in change.ops) {
      switch (op) {
        case ChatRowRemoved<C>(:final index, :final chat):
          rows.removeAt(index);
          _moved.remove(adapter.idOf(chat));
          _rowKeys.remove(adapter.idOf(chat));
          _removeRow(list, index, chat, ChatRowTransition.removed, duration);
        case ChatRowMoved<C>(:final from, :final to, :final chat):
          final old = rows.removeAt(from);
          _removeRow(list, from, old, ChatRowTransition.movedOut, duration);
          rows.insert(to, chat);
          _moved.add(adapter.idOf(chat));
          list.insertItem(to, duration: duration);
        case ChatRowInserted<C>(:final index, :final chat):
          rows.insert(index, chat);
          _moved.remove(adapter.idOf(chat));
          list.insertItem(index, duration: duration);
        case ChatRowUpdated<C>():
          break; // the new chat is in change.chats
      }
    }
    setState(() => _rows = change.chats);
    // Rows added below the built ones change the length of the list, and
    // the sliver only measures again when it is laid out.
    _listKey.currentContext?.findRenderObject()?.markNeedsLayout();
    _scheduleCheck();
  }

  /// Whether [change] brings the rows moved, added and removed since the
  /// last frame to more than fit in the viewport, going by the average
  /// height of the built rows.
  bool _isMoreThanFits(ChatListChange<C> change) {
    if (_stepsThisFrame == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _stepsThisFrame = 0);
    }
    for (final op in change.ops) {
      if (op is! ChatRowUpdated<C>) _stepsThisFrame++;
    }
    if (_stepsThisFrame < 2 || !_controller.hasClients) return false;
    var height = 0.0;
    var count = 0;
    for (final key in _rowKeys.values) {
      final render = key.currentContext?.findRenderObject();
      if (render is! RenderBox || !render.attached || !render.hasSize) continue;
      height += render.size.height;
      count++;
    }
    if (height == 0) return false;
    final viewport = _controller.position.viewportDimension;
    return _stepsThisFrame > viewport * count / height;
  }

  void _removeRow(
    SliverAnimatedListState list,
    int index,
    C chat,
    ChatRowTransition transition,
    Duration duration,
  ) {
    list.removeItem(
      index,
      (context, animation) => KeyedSubtree(
        // Not the key of the row of the same chat that came in.
        key: ValueKey<(String, ChatRowTransition)>(
          (widget.engine.adapter.idOf(chat), transition),
        ),
        child: _transition(
          context,
          transition,
          animation,
          widget.itemBuilder(context, chat),
        ),
      ),
      duration: duration,
    );
  }

  /// Shows [chats] as they are, without steps.
  void _reset(List<C> chats) {
    setState(() {
      _rows = chats;
      _moved.clear();
      _rowKeys.clear();
      _listKey = GlobalKey();
    });
    _scheduleCheck();
  }

  Widget _transition(
    BuildContext context,
    ChatRowTransition transition,
    Animation<double> animation,
    Widget child,
  ) {
    final builder = widget.transitionBuilder;
    if (builder != null) return builder(context, transition, animation, child);
    final curved = animation.drive(CurveTween(curve: Curves.easeOut));
    return AnimatedBuilder(
      animation: curved,
      builder: (context, child) => ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: curved.value,
          child: Opacity(opacity: curved.value, child: child),
        ),
      ),
      child: child,
    );
  }

  Widget _buildRow(
      BuildContext context, int index, Animation<double> animation) {
    if (index >= _rows.length) return const SizedBox.shrink();
    final chat = _rows[index];
    final id = widget.engine.adapter.idOf(chat);
    Widget row = KeyedSubtree(
      key: _rowKeys[id] ??= GlobalKey(),
      child: widget.itemBuilder(context, chat),
    );
    if (animation.status != AnimationStatus.completed) {
      row = _transition(
        context,
        _moved.contains(id)
            ? ChatRowTransition.movedIn
            : ChatRowTransition.inserted,
        animation,
        row,
      );
    }
    return KeyedSubtree(key: ValueKey<String>(id), child: row);
  }

  /// Where the row with [key] is now, so a row that only changed its
  /// place keeps its state.
  int? _findIndex(Key key) {
    if (key is! ValueKey<String>) return null;
    if (!identical(_indexedRows, _rows)) {
      _indexedRows = _rows;
      _indexById.clear();
      final adapter = widget.engine.adapter;
      for (var i = 0; i < _rows.length; i++) {
        _indexById[adapter.idOf(_rows[i])] = i;
      }
    }
    return _indexById[key.value];
  }

  // ---- The next page ----

  void _scheduleCheck() {
    if (_checkScheduled) return;
    _checkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      _loadMoreIfNear();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  ScrollPosition? get _position {
    final controller = _controller;
    final position = controller.hasClients && controller.positions.length == 1
        ? controller.position
        : _ownPosition;
    return position != null && position.hasContentDimensions ? position : null;
  }

  void _loadMoreIfNear() {
    if (!mounted) return;
    final state = _view.loadState;
    if (state.isComplete || state.isLoading || _retry != null) return;
    final metrics = _position;
    if (metrics == null || metrics.extentAfter >= widget.loadMoreExtent) {
      return;
    }
    if (state.error != null) {
      // The last try failed: wait before the next, longer every time.
      final delay = widget.engine.config.retryDelay(_failures++);
      _retry = Timer(delay, () {
        _retry = null;
        if (mounted) unawaited(_view.loadMore());
      });
      return;
    }
    unawaited(_view.loadMore());
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth == 0) {
      _ownPosition = Scrollable.maybeOf(notification.context!)?.position;
      _loadMoreIfNear();
    }
    return false;
  }

  bool _onMetrics(ScrollMetricsNotification notification) {
    if (notification.depth == 0) {
      _ownPosition = Scrollable.maybeOf(notification.context)?.position;
      _scheduleCheck();
    }
    return false;
  }

  // ---- Bringing a chat into view ----

  @override
  Future<bool> scrollToChat(
    String id, {
    required double alignment,
    required int maxPages,
    Duration? duration,
    Curve curve = Curves.easeOutCubic,
  }) async {
    final view = _view;
    final location = await view.locate(id, maxPages: maxPages);
    if (location is! ChatFound) return false;
    if (mounted && _rowKeys[id]?.currentContext == null) {
      // Pages may just have arrived: the list has its new length only
      // after the next layout.
      WidgetsBinding.instance.ensureVisualUpdate();
      await WidgetsBinding.instance.endOfFrame;
    }
    // A row far away is not built: jump near it by the size of a row
    // that is, look again, and finish on the row itself.
    for (var attempt = 0; attempt < 12; attempt++) {
      if (!mounted || !identical(view, _view)) return false;
      final controller = _controller;
      if (!controller.hasClients) return false;
      final position = controller.position;
      final index = view.indexOf(id);
      if (index == null) return false;
      final row = _rowKeys[id]?.currentContext?.findRenderObject();
      if (row != null && row.attached) {
        await position.ensureVisible(
          row,
          alignment: alignment,
          duration: duration ?? Duration.zero,
          curve: curve,
        );
        return true;
      }
      final guess = _guessOffset(index);
      if (guess != null) {
        position.jumpTo(
          guess.clamp(position.minScrollExtent, position.maxScrollExtent),
        );
      }
      WidgetsBinding.instance.ensureVisualUpdate();
      await WidgetsBinding.instance.endOfFrame;
    }
    return false;
  }

  /// Where the row [index] should be: counted from the built row nearest
  /// to it, with the average height of the built rows.
  double? _guessOffset(int index) {
    RenderBox? nearest;
    int? nearestIndex;
    var height = 0.0;
    var count = 0;
    for (final entry in _rowKeys.entries) {
      final render = entry.value.currentContext?.findRenderObject();
      if (render is! RenderBox || !render.attached || !render.hasSize) continue;
      final at = _view.indexOf(entry.key);
      if (at == null) continue;
      height += render.size.height;
      count++;
      if (nearestIndex == null ||
          (index - at).abs() < (index - nearestIndex).abs()) {
        nearest = render;
        nearestIndex = at;
      }
    }
    if (nearest == null || nearestIndex == null) return null;
    final offset =
        RenderAbstractViewport.of(nearest).getOffsetToReveal(nearest, 0).offset;
    return offset + (index - nearestIndex) * height / count;
  }

  @override
  Widget build(BuildContext context) {
    final state = _view.loadState;
    final placeholder =
        _rows.isEmpty ? widget.placeholderBuilder?.call(context, state) : null;
    final footer =
        _rows.isEmpty ? null : widget.footerBuilder?.call(context, state);
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _onMetrics,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: CustomScrollView(
          controller: _controller,
          physics: widget.physics,
          slivers: [
            ...widget.headerSlivers,
            SliverPadding(
              padding: widget.padding,
              sliver: SliverAnimatedList(
                key: _listKey,
                initialItemCount: _rows.length,
                itemBuilder: _buildRow,
                findChildIndexCallback: _findIndex,
              ),
            ),
            if (placeholder != null)
              SliverFillRemaining(hasScrollBody: false, child: placeholder),
            if (footer != null) SliverToBoxAdapter(child: footer),
          ],
        ),
      ),
    );
  }
}
