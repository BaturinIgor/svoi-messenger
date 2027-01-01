import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Версия приложения для отчёта. Совпадение с pubspec.yaml проверяет тест.
const appVersion = '1.11.0';

/// Итоги последних звонков. Лежат на диске: после звонка без звука приложение
/// обычно закрывают, и отчёт из памяти оказался бы пустым. Имён в них нет.
abstract class CallNotes {
  static const _limit = 16;
  static final _kept = <String>[];
  static File? _file;

  static List<String> get all => List.unmodifiable(_kept);

  static Future<void> load() async {
    if (kIsWeb) return;
    try {
      final file = _file = File(
        p.join((await getApplicationSupportDirectory()).path, 'calls.txt'),
      );
      if (!file.existsSync()) return;
      final lines = (await file.readAsLines()).where((l) => l.isNotEmpty);
      _kept.insertAll(
        0,
        lines.toList().reversed.take(_limit).toList().reversed,
      );
    } catch (e) {
      Logs().w('Итоги звонков не прочитались', e);
    }
  }

  static void add(String line) {
    final now = DateTime.now().toIso8601String().substring(5, 16);
    _kept.add(hidePrivate('$now $line'));
    if (_kept.length > _limit) _kept.removeRange(0, _kept.length - _limit);
    final file = _file;
    if (file == null) return;
    unawaited(
      file
          .writeAsString('${_kept.join('\n')}\n')
          .then(
            (_) {},
            onError: (Object e) {
              Logs().w('Итог звонка не записался', e);
            },
          ),
    );
  }

  static Future<void> clear() async {
    _kept.clear();
    try {
      if (_file?.existsSync() ?? false) await _file!.delete();
    } catch (e) {
      Logs().w('Итоги звонков не стёрлись', e);
    }
  }
}

/// Имена людей, чатов и файлов, ссылки и всё похожее на ключ.
final _private = RegExp(
  r'[@!$#][^\s:]+:[\w.\-]+|\w+://\S+|[A-Za-z0-9+/_=\-]{20,}',
);

/// Последние ошибки приложения для разбора. Человек копирует их сам.
String troubleReport() {
  final lines = [
    'Свои $appVersion',
    kIsWeb
        ? 'Браузер'
        : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    if (CallNotes.all.isNotEmpty) 'Последние звонки:',
    ...CallNotes.all.reversed,
    'Записи этого запуска:',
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
