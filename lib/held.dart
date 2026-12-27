import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;

import 'media.dart';
import 'voice.dart';

/// Голосовые, которые ждут ответа о новом телефоне собеседника. Записать их
/// второй раз нельзя, поэтому они переживают закрытие приложения.
abstract class HeldVoices {
  static Future<Directory?> _folder() async {
    if (kIsWeb) return null;
    final folder = Directory(p.join((await Media.storage()).path, 'held'));
    await folder.create(recursive: true);
    return folder;
  }

  /// Имя сохранённой записи или null, если сохранить негде.
  static Future<String?> save(String roomId, Recorded voice) async {
    try {
      final folder = await _folder();
      if (folder == null) return null;
      final id = DateTime.now().microsecondsSinceEpoch.toString();
      await File(p.join(folder.path, '$id.m4a')).writeAsBytes(voice.bytes);
      // Описание пишется последним: запись без него считается недописанной.
      await File(p.join(folder.path, '$id.json')).writeAsString(
        jsonEncode({
          'room': roomId,
          'length': voice.length.inMilliseconds,
          'wave': voice.wave,
        }),
        flush: true,
      );
      return id;
    } catch (e) {
      Logs().w('Голосовое не сохранилось до отправки', e);
      return null;
    }
  }

  static Future<List<({String id, Recorded voice})>> of(String roomId) async {
    final found = <({String id, Recorded voice})>[];
    try {
      final folder = await _folder();
      if (folder == null) return found;
      final notes =
          folder
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      for (final note in notes) {
        try {
          final json = jsonDecode(await note.readAsString());
          if (json is! Map || json['room'] != roomId) continue;
          final id = p.basenameWithoutExtension(note.path);
          final bytes = await File(p.join(folder.path, '$id.m4a'))
              .readAsBytes();
          found.add((
            id: id,
            voice: (
              bytes: bytes,
              length: Duration(milliseconds: json['length'] as int),
              wave: (json['wave'] as List).cast<int>(),
            ),
          ));
        } catch (e) {
          Logs().w('Сохранённое голосовое не прочиталось', e);
        }
      }
    } catch (e) {
      Logs().w('Сохранённые голосовые не нашлись', e);
    }
    return found;
  }

  static Future<void> remove(String id) async {
    try {
      final folder = await _folder();
      if (folder == null) return;
      for (final ext in const ['json', 'm4a']) {
        final file = File(p.join(folder.path, '$id.$ext'));
        if (file.existsSync()) await file.delete();
      }
    } catch (e) {
      Logs().w('Отправленное голосовое не стёрлось', e);
    }
  }
}
