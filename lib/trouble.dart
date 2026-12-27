import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// Имена людей, чатов и файлов, ссылки и всё похожее на ключ.
final _private = RegExp(
  r'[@!$#][^\s:]+:[\w.\-]+|\w+://\S+|[A-Za-z0-9+/_=\-]{20,}',
);

/// Последние ошибки приложения для разбора. Человек копирует их сам.
String troubleReport() {
  final lines = [
    kIsWeb
        ? 'Браузер'
        : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    // Подробные записи библиотеки могут содержать ключи, их не берём.
    for (final e
        in Logs().outputEvents.reversed
            .where((e) => e.level.index <= Level.warning.index)
            .take(60))
      hidePrivate('${e.level.name}: ${e.title} ${e.exception ?? ''}'),
  ];
  return lines.join('\n');
}

String hidePrivate(String line) {
  final clean = line.replaceAll(_private, '…').replaceAll('\n', ' ');
  return clean.length > 300 ? clean.substring(0, 300) : clean;
}
