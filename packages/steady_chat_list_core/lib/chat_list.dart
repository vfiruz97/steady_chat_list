/// The list of chats (the inbox) of `steady_chat_list`, in pure Dart: how
/// chats sort, how they are paged and how changes reach the list.
///
/// It is a separate library on purpose: `steady_chat_list_core.dart` does
/// not export it, so apps that use the message list get no new names.
///
/// ```dart
/// import 'package:steady_chat_list_core/chat_list.dart';
///
/// final adapter = ChatListAdapter<Chat>.from(
///   id: (chat) => chat.id,
///   order: (chat) => chat.lastActivity.millisecondsSinceEpoch,
/// );
/// ```
library;

export 'src/chat_list/chat_folder_view.dart';
export 'src/chat_list/chat_list_adapter.dart';
export 'src/chat_list/chat_list_change.dart';
export 'src/chat_list/chat_list_config.dart';
export 'src/chat_list/chat_list_engine.dart';
export 'src/chat_list/chat_list_folder.dart';
export 'src/chat_list/chat_list_id.dart';
export 'src/chat_list/chat_list_source.dart';
export 'src/chat_list/chat_list_store.dart';
export 'src/chat_list/chat_list_update.dart';
export 'src/chat_list/chat_location.dart';
export 'src/chat_list/chat_position.dart';
