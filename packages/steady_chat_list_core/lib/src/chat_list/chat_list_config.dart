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
  });

  /// Chats per page.
  final int pageSize;

  /// The wait before the first retry of a load the list started itself
  /// (the first page, `loadAll`). It doubles with every failure.
  final Duration retryMinDelay;

  /// The longest wait between two retries.
  final Duration retryMaxDelay;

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
