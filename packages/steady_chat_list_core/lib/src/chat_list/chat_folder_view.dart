import 'package:meta/meta.dart';

import 'chat_list_change.dart';
import 'chat_list_folder.dart';
import 'chat_location.dart';
import 'chat_list_id.dart';

/// How far one list of chats is loaded.
///
/// ```dart
/// final state = view.loadState;
/// if (state.error != null) showRetry(onTap: view.loadMore);
/// if (state.hasMore && !state.isLoading) view.loadMore();
/// ```
@immutable
final class ChatListLoadState {
  /// Creates a state. Usually only the engine does.
  const ChatListLoadState({
    this.hasStarted = false,
    this.isLoading = false,
    this.isComplete = false,
    this.error,
  });

  /// Whether the first page has arrived.
  final bool hasStarted;

  /// Whether a page is being loaded right now.
  final bool isLoading;

  /// Whether the last page has arrived: there is nothing more to load.
  final bool isComplete;

  /// Why the last load failed; null while loading and after a success.
  final Object? error;

  /// Whether another page can be loaded.
  bool get hasMore => !isComplete;

  @override
  bool operator ==(Object other) =>
      other is ChatListLoadState &&
      other.hasStarted == hasStarted &&
      other.isLoading == isLoading &&
      other.isComplete == isComplete &&
      other.error == error;

  @override
  int get hashCode => Object.hash(hasStarted, isLoading, isComplete, error);

  @override
  String toString() => 'ChatListLoadState('
      '${hasStarted ? 'started' : 'not started'}'
      '${isLoading ? ', loading' : ''}'
      '${isComplete ? ', complete' : ''}'
      '${error == null ? '' : ', error: $error'})';
}

/// One list of chats as the app shows it: the chats in display order and
/// how to load more. Get one from `ChatListEngine.view`.
///
/// ```dart
/// final view = engine.view(ChatListId.main);
/// for (final chat in view.chats) print(chat.title);
/// await view.loadMore();
/// ```
abstract interface class ChatFolderView<C> {
  /// The list this view shows.
  ChatListId get id;

  /// The chats to show, top first. The list can't be changed, and it is
  /// the same object until something in it changes.
  List<C> get chats;

  /// Every change of [chats], with the steps from the rows before to the
  /// rows after: what a list widget animates.
  ///
  /// ```dart
  /// view.changes.listen((change) => setState(() => rows = change.chats));
  /// ```
  Stream<ChatListChange<C>> get changes;

  /// How far the list is loaded.
  ChatListLoadState get loadState;

  /// Every new [loadState].
  Stream<ChatListLoadState> get loadStates;

  /// Number of chats in the whole list, when the server tells. For a
  /// folder: the number of its chats once every list it draws from is
  /// loaded to the end.
  int? get totalCount;

  /// How many of the loaded chats of this list are unread, read with the
  /// adapter's `isUnread`, `unreadCountOf` and `isMuted`. Chats further
  /// down than the pages loaded so far are not counted, so the numbers
  /// are final only when [loadState] is complete.
  ///
  /// ```dart
  /// if (!view.unread.isEmpty) showBadge(view.unread.chats);
  /// ```
  ChatListUnread get unread;

  /// Every new [unread].
  Stream<ChatListUnread> get unreadChanges;

  /// Loads the next page (the first one when nothing is loaded yet).
  /// Calls made while a page is loading share that request.
  ///
  /// The future completes when the attempt ends and never fails: a failure
  /// is reported in [loadState], the chats stay, and the next call asks
  /// for the same page again.
  Future<void> loadMore();

  /// Loads every remaining page. A failed page is retried after a growing
  /// wait until it loads.
  Future<void> loadAll();

  /// The row of the chat with [id] in [chats], or null when it is not
  /// shown. Quick, and never loads anything.
  ///
  /// ```dart
  /// final index = view.indexOf(chat.id);
  /// ```
  int? indexOf(String id);

  /// Finds the row of the chat with [id], loading what it takes: the chat
  /// itself when the engine does not know it, then pages until its row is
  /// there, at most [maxPages] of them. Calls for the same chat share one
  /// search. The future never fails.
  ///
  /// ```dart
  /// final location = await view.locate(message.chatId);
  /// if (location is ChatFound) controller.scrollToChat(message.chatId);
  /// ```
  Future<ChatLocation> locate(String id, {int maxPages = 10});
}
