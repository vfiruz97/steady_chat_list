import 'package:flutter/widgets.dart';

/// What a `ChatListBuilder` does for its [ChatListScrollController].
abstract interface class ChatListScrollTarget {
  /// Scrolls to the chat with [id]; see
  /// [ChatListScrollController.scrollToChat].
  ///
  /// ```dart
  /// await target.scrollToChat('42', alignment: 0, maxPages: 10);
  /// ```
  Future<bool> scrollToChat(
    String id, {
    required double alignment,
    required int maxPages,
    Duration? duration,
    Curve curve,
  });
}

/// A scroll controller that can also bring a chat into view. Give it to
/// one `ChatListBuilder` (or `SteadyInbox`).
///
/// ```dart
/// final controller = ChatListScrollController();
/// ChatListBuilder<Chat>(engine: engine, controller: controller, ...);
/// await controller.scrollToChat(message.chatId);
/// ```
class ChatListScrollController extends ScrollController {
  /// Creates a controller.
  ChatListScrollController({
    super.initialScrollOffset,
    super.keepScrollOffset,
    super.debugLabel,
  });

  ChatListScrollTarget? _target;

  /// Whether a list uses this controller now.
  bool get isAttached => _target != null;

  /// Called by the list that uses this controller.
  ///
  /// ```dart
  /// controller.attachList(this); // in initState of the list
  /// ```
  void attachList(ChatListScrollTarget target) => _target = target;

  /// Called by the list when it stops using this controller.
  ///
  /// ```dart
  /// controller.detachList(this); // in dispose of the list
  /// ```
  void detachList(ChatListScrollTarget target) {
    if (identical(_target, target)) _target = null;
  }

  /// Brings the chat with [id] into view: finds its row (loading the chat
  /// and up to [maxPages] pages when needed), then scrolls so the row
  /// sits at [alignment] of the viewport (0 top, 0.5 middle, 1 bottom).
  /// Without [duration] it jumps.
  ///
  /// True when the row is in view afterwards; false when the chat is not
  /// in this list, was not found, or no list is attached.
  ///
  /// ```dart
  /// final shown = await controller.scrollToChat(
  ///   chatId,
  ///   alignment: 0.5,
  ///   duration: const Duration(milliseconds: 300),
  /// );
  /// ```
  Future<bool> scrollToChat(
    String id, {
    double alignment = 0,
    int maxPages = 10,
    Duration? duration,
    Curve curve = Curves.easeOutCubic,
  }) async {
    final target = _target;
    if (target == null) return false;
    return target.scrollToChat(
      id,
      alignment: alignment,
      maxPages: maxPages,
      duration: duration,
      curve: curve,
    );
  }
}
