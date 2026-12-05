@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the message list library does not export the chat list', () {
    final barrel = File('lib/steady_chat_list.dart').readAsStringSync();
    expect(barrel, isNot(contains('src/chat_list/')));
    expect(barrel, isNot(contains("'chat_list.dart'")));
    expect(barrel, isNot(contains('core/chat_list.dart')));
  });

  test('no message list file uses a chat list file', () {
    for (final entity in Directory('lib/src').listSync()) {
      if (entity is! File) continue;
      final source = entity.readAsStringSync();
      expect(source, isNot(contains("'chat_list/")), reason: entity.path);
      expect(source, isNot(contains('/chat_list.dart')), reason: entity.path);
    }
  });

  test('the chat list uses neither Material nor Cupertino', () {
    for (final entity in Directory('lib/src/chat_list').listSync()) {
      final source = (entity as File).readAsStringSync();
      expect(source, isNot(contains('flutter/material.dart')));
      expect(source, isNot(contains('flutter/cupertino.dart')));
    }
  });
}
