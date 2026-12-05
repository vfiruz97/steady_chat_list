import 'package:meta/meta.dart';

/// One step that turns the rows a view showed into the rows it shows now.
/// See [ChatListChange.ops].
///
/// ```dart
/// switch (op) {
///   case ChatRowInserted(:final index): listKey.currentState!.insertItem(index);
///   case ChatRowRemoved(:final index, :final chat): removeRow(index, chat);
///   case ChatRowMoved(:final from, :final to): moveRow(from, to);
///   case ChatRowUpdated(): break; // the row rebuilds with the new chat
/// }
/// ```
@immutable
sealed class ChatRowOp<C> {
  const ChatRowOp(this.chat);

  /// The chat of the row (for a removed row: as it was last shown).
  final C chat;
}

/// A row appeared at [index].
///
/// ```dart
/// if (op is ChatRowInserted<Chat>) rows.insert(op.index, op.chat);
/// ```
final class ChatRowInserted<C> extends ChatRowOp<C> {
  /// Creates the step.
  const ChatRowInserted(this.index, super.chat);

  /// Where the row is after this step.
  final int index;

  @override
  String toString() => 'insert($index)';
}

/// The row at [index] left the list.
///
/// ```dart
/// if (op is ChatRowRemoved<Chat>) rows.removeAt(op.index);
/// ```
final class ChatRowRemoved<C> extends ChatRowOp<C> {
  /// Creates the step.
  const ChatRowRemoved(this.index, super.chat);

  /// Where the row was before this step.
  final int index;

  @override
  String toString() => 'remove($index)';
}

/// The row at [from] went to [to]: take it out, then put it in at [to].
///
/// ```dart
/// if (op is ChatRowMoved<Chat>) {
///   rows.removeAt(op.from);
///   rows.insert(op.to, op.chat);
/// }
/// ```
final class ChatRowMoved<C> extends ChatRowOp<C> {
  /// Creates the step.
  const ChatRowMoved(this.from, this.to, super.chat);

  /// Where the row was before this step.
  final int from;

  /// Where the row is after this step (counted without the row at
  /// [from]).
  final int to;

  @override
  String toString() => 'move($from → $to)';
}

/// The row at [index] stayed in place and shows a changed chat.
///
/// ```dart
/// if (op is ChatRowUpdated<Chat>) rows[op.index] = op.chat;
/// ```
final class ChatRowUpdated<C> extends ChatRowOp<C> {
  /// Creates the step.
  const ChatRowUpdated(this.index, super.chat, this.previous);

  /// Where the row is. Updates come after every other step of a change,
  /// so this is its place in [ChatListChange.chats].
  final int index;

  /// The chat the row showed before.
  final C previous;

  @override
  String toString() => 'update($index)';
}

/// What changed in one view, as one batch: the new rows and the steps that
/// lead to them. Listen to `ChatFolderView.changes`.
///
/// Apply [ops] in order to the rows shown before and the result is
/// [chats]. Each index counts in the list as it is after the steps before
/// it, which is what `AnimatedList` and `SliverAnimatedList` expect. Use
/// the steps to animate, or ignore them and show [chats].
///
/// ```dart
/// view.changes.listen((change) {
///   if (change.isReset) return setState(() => rows = change.chats);
///   for (final op in change.ops) animate(op);
///   rows = change.chats;
/// });
/// ```
@immutable
final class ChatListChange<C> {
  /// Creates a change. Usually only the engine does.
  const ChatListChange({
    required this.chats,
    this.ops = const [],
    this.isReset = false,
    this.fromPage = false,
  });

  /// The rows after the change, top first.
  final List<C> chats;

  /// The steps from the rows before to [chats]: removals from the bottom
  /// up, then moves, then insertions from the top down, then updates.
  /// Empty when [isReset].
  final List<ChatRowOp<C>> ops;

  /// Whether the rows were replaced as a whole (the first page of a list
  /// arrived): show [chats] without animating.
  final bool isReset;

  /// Whether the steps come from a page that loaded: the rows were there
  /// all along and are only known now. A list widget puts them in without
  /// an animation.
  final bool fromPage;

  @override
  String toString() => isReset
      ? 'ChatListChange(reset, ${chats.length})'
      : 'ChatListChange($ops)';
}
