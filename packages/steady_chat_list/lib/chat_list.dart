/// The list of conversations (the inbox) for Flutter: `SteadyInbox` in one
/// widget, or `ChatListEngine` with `ChatListBuilder`.
///
/// It is a library of its own: `steady_chat_list.dart` (the message list)
/// does not export it, and an app that only shows messages is not touched
/// by it.
///
/// ```dart
/// import 'package:steady_chat_list/chat_list.dart';
///
/// final engine = ChatListEngine<Chat>(
///   source: MyChats(api, socket),
///   adapter: const ChatAdapter(),
/// )..start();
///
/// ChatListBuilder<Chat>(
///   engine: engine,
///   itemBuilder: (context, chat) => ChatTile(chat),
/// );
/// ```
library;

export 'package:steady_chat_list_core/chat_list.dart';

export 'src/chat_list/chat_list_builder.dart';
export 'src/chat_list/chat_list_scroll_controller.dart';
export 'src/chat_list/steady_inbox.dart';
