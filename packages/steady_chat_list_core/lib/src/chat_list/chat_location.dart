import 'package:meta/meta.dart';

import 'chat_list_id.dart';

/// Where `ChatFolderView.locate` found a chat.
///
/// ```dart
/// switch (await view.locate(id)) {
///   case ChatFound(:final index): scrollTo(index);
///   case ChatInOtherList(:final list): openList(list);
///   case ChatTooDeep(): case ChatNotFound(): showNotFound();
/// }
/// ```
@immutable
sealed class ChatLocation {
  const ChatLocation();
}

/// The chat is the row at [index] of the view.
///
/// ```dart
/// if (location is ChatFound) controller.jumpToIndex(location.index);
/// ```
final class ChatFound extends ChatLocation {
  /// Creates the result.
  const ChatFound(this.index);

  /// The row, in the `chats` of the view as they were when the future
  /// completed. An update can move the row a moment later: before
  /// scrolling, ask `indexOf` again.
  final int index;

  @override
  String toString() => 'ChatFound($index)';
}

/// The chat exists and is not in this view: it is in [list] (archived, or
/// it does not pass the folder's filter).
///
/// ```dart
/// if (location is ChatInOtherList) show(engine.view(location.list));
/// ```
final class ChatInOtherList extends ChatLocation {
  /// Creates the result.
  const ChatInOtherList(this.list);

  /// The list of the server the chat is in.
  final ChatListId list;

  @override
  String toString() => 'ChatInOtherList(${list.value})';
}

/// The server does not know the chat, it is not listed, or the list was
/// loaded to its end without it.
///
/// ```dart
/// if (location is ChatNotFound) showMessage('This chat is gone');
/// ```
final class ChatNotFound extends ChatLocation {
  /// Creates the result.
  const ChatNotFound();

  @override
  String toString() => 'ChatNotFound()';
}

/// The search stopped after [pagesLoaded] pages: the chat is further down
/// than `maxPages` allows, or a page failed to load (then the view's
/// `loadState.error` is set).
///
/// ```dart
/// if (location is ChatTooDeep) showMessage('Scroll down to find it');
/// ```
final class ChatTooDeep extends ChatLocation {
  /// Creates the result.
  const ChatTooDeep(this.pagesLoaded);

  /// How many pages the search loaded.
  final int pagesLoaded;

  @override
  String toString() => 'ChatTooDeep($pagesLoaded)';
}
