import 'dart:io';

import 'package:family_messenger/trouble.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('версия в отчёте совпадает с pubspec.yaml', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    expect(line.split(':').last.trim().split('+').first, appVersion);
  });
}
