// The chat list must not change what the message list exports or runs:
// apps in production import `steady_chat_list_core.dart` and must get no
// new names from it.
@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('the message list library does not export the chat list', () {
    final barrel = File('lib/steady_chat_list_core.dart').readAsStringSync();
    expect(barrel, isNot(contains('chat_list/')));
    expect(barrel, isNot(contains('chat_list.dart')));
  });

  test('no message list file imports a chat list file', () {
    final files = Directory('lib/src')
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();
    expect(files, isNotEmpty);
    for (final file in files) {
      expect(
        file.readAsStringSync(),
        isNot(contains('chat_list/')),
        reason: file.path,
      );
    }
  });
}
