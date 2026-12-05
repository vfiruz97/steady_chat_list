import 'package:meta/meta.dart';

/// Tunable numbers of a chat list.
///
/// ```dart
/// const ChatListConfig(pageSize: 30);
/// ```
@immutable
class ChatListConfig {
  /// Creates a configuration.
  const ChatListConfig({
    this.pageSize = 50,
    this.retryMinDelay = const Duration(seconds: 1),
    this.retryMaxDelay = const Duration(seconds: 30),
    this.batchWindow = Duration.zero,
    this.saveThrottle = const Duration(seconds: 5),
    this.snapshotChatLimit = 200,
    this.snapshotOtherListLimit = 10,
  });

  /// Chats per page.
  final int pageSize;

  /// The wait before the first retry of a load the list started itself
  /// (the first page, `loadAll`). It doubles with every failure.
  final Duration retryMinDelay;

  /// The longest wait between two retries.
  final Duration retryMaxDelay;

  /// How updates are gathered into one change of the rows.
  ///
  /// Zero (the default): everything that arrives in one turn of the event
  /// loop is one change, so nothing waits. A longer time: the first update
  /// shows at once and what follows within the window shows together when
  /// it ends, which calms a list that gets hundreds of updates a second.
  ///
  /// ```dart
  /// const ChatListConfig(batchWindow: Duration(milliseconds: 500));
  /// ```
  final Duration batchWindow;

  /// With a store: the longest time a change waits before the snapshot is
  /// saved. A snapshot is also saved when the engine is disposed.
  final Duration saveThrottle;

  /// How many chats from the top of the main list a snapshot keeps.
  final int snapshotChatLimit;

  /// How many chats from the top of every other list (the archive) a
  /// snapshot keeps.
  final int snapshotOtherListLimit;

  /// The wait before retry number [attempt] (0 = the first retry):
  /// [retryMinDelay] doubled [attempt] times, at most [retryMaxDelay].
  ///
  /// ```dart
  /// assert(const ChatListConfig().retryDelay(2) == const Duration(seconds: 4));
  /// ```
  Duration retryDelay(int attempt) {
    var delay = retryMinDelay;
    for (var i = 0; i < attempt && delay < retryMaxDelay; i++) {
      delay *= 2;
    }
    return delay < retryMaxDelay ? delay : retryMaxDelay;
  }
}
