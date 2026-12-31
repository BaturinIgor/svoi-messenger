import 'dart:async';
import 'dart:io';

import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'photos.dart';

/// Расшифрованные файлы. Проигрывателю и окну «Поделиться» нужен обычный
/// файл, поэтому он появляется на время и стирается при каждом запуске.
abstract class Media {
  /// Больше сервер не принимает.
  static const limit = 95 * 1024 * 1024;

  static Future<Directory> folder() async =>
      (await _folder()).create(recursive: true);

  static Future<Directory> _folder() async =>
      Directory(p.join((await getTemporaryDirectory()).path, 'open'));

  static Future<void> clear() async {
    if (kIsWeb) return;
    try {
      final folder = await _folder();
      if (await folder.exists()) await folder.delete(recursive: true);
    } catch (e) {
      Logs().w('Временные файлы не стёрлись', e);
    }
  }

  /// Стирает копию, которую галерея сделала для приложения. Сам снимок в
  /// галерее лежит в другом месте и не меняется.
  static Future<void> forget(String path) async {
    if (kIsWeb || path.isEmpty) return;
    try {
      // iPhone кладёт выбранное и в свою временную папку, не только в нашу.
      if (![
        (await getTemporaryDirectory()).path,
        Directory.systemTemp.path,
      ].any((folder) => p.isWithin(folder, path))) {
        return;
      }
      await File(path).delete();
    } on FileSystemException {
      // Уже стёрта.
    }
  }

  static const _files = MethodChannel('svoi/files');

  /// Ключ или пароль в буфер: без показа во всплывающем окошке Android, без
  /// передачи на другие устройства Apple и с исчезновением через три минуты
  /// на iPhone.
  static Future<void> copySecret(String text) async {
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android)) {
      try {
        final done = await _files.invokeMethod<Object?>('secret', {
          'text': text,
        });
        if (done != false) return;
      } catch (e) {
        Logs().w('Буфер без пометки «секрет»', e);
      }
    }
    await Clipboard.setData(ClipboardData(text: text));
  }

  /// iPhone даёт время дослать файл, если приложение свернули.
  static void busy(bool on) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    unawaited(
      _files
          .invokeMethod<void>('busy', {'on': on})
          .catchError((Object e) => Logs().w('Время на отправку не дали', e)),
    );
  }

  /// Папка для ждущих и загруженных файлов. Временную систему может очистить,
  /// и неотправленное видео пропало бы.
  static Future<Directory> storage() async {
    final folder = Directory(
      p.join((await getApplicationSupportDirectory()).path, 'files'),
    );
    await folder.create(recursive: true);
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        await _files.invokeMethod<void>('local', {'path': folder.path});
      } catch (e) {
        Logs().w('Папка попадёт в резервную копию', e);
      }
    }
    return folder;
  }

  /// Каких из этих эмодзи нет в шрифте телефона.
  static Future<Set<String>> missingGlyphs(List<String> all) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return {};
    try {
      final found = await _files.invokeListMethod<String>('glyphs', {
        'all': all,
      });
      return {...?found};
    } catch (e) {
      Logs().w('Шрифт эмодзи не проверился', e);
      return {};
    }
  }

  /// Показывает файл. false: на этом телефоне открыть его нечем.
  static Future<bool> show(File file) async =>
      !kIsWeb &&
      (await _files.invokeMethod<bool>('open', {'path': file.path}) ?? false);

  /// Копия видео для отправки: большое уменьшено, маленькое на iPhone только
  /// без места съёмки. [placeKept]: стереть место не вышло.
  static Future<({File? file, bool placeKept})> shrink(String path) async {
    const asIs = (file: null, placeKept: false);
    if (kIsWeb) return asIs;
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    try {
      final before = await File(path).length();
      // Свежие iPhone снимают в HEVC и HDR: такое видео откроет не каждый
      // телефон на Android, поэтому оно уходит в обычном H.264 любого размера.
      final common =
          await _files.invokeMethod<bool>('common', {'path': path}) ?? true;
      if (!common || before >= 10 * 1024 * 1024) {
        final small = await _files.invokeMethod<String>('shrink', {
          'path': path,
        });
        if (small != null) {
          final file = File(small);
          if (!common || await file.length() < before) {
            return (file: file, placeKept: false);
          }
          await file.delete();
        }
      }
      // iPhone записывает место в сам файл, а фото от него мы уже очищаем.
      if (!ios) return asIs;
      final clean = await _files.invokeMethod<String>('clean', {'path': path});
      if (clean != null) return (file: File(clean), placeKept: false);
    } catch (e) {
      Logs().w('Видео не подготовилось', e);
    }
    return (file: null, placeKept: ios);
  }

  /// Имя присылает собеседник, поэтому пути и служебные знаки отбрасываем.
  static String safeName(String name) {
    final base = p.basename(name.replaceAll('\\', '/'));
    final clean = base
        .replaceAll(RegExp(r'[\x00-\x1f/:*?"<>|]'), '_')
        .replaceFirst(RegExp(r'^\.+'), '');
    if (clean.isEmpty) return 'Файл';
    if (clean.length <= 80) return clean;
    final ext = p.extension(clean);
    return clean.substring(0, 80 - ext.length.clamp(0, 12)) +
        (ext.length > 12 ? '' : ext);
  }

  static String nameOf(Event event) => safeName(
    event.content.tryGet<String>('filename') ??
        event.content.tryGet<String>('body') ??
        '',
  );

  static final _opening = <String, Future<File>>{};

  /// Какая часть файла уже скачана, от 0 до 1. Пусто, пока неизвестно.
  static ValueListenable<double?> loaded(Event event) => _loadedOf(event);
  static final _loaded = <String, ValueNotifier<double?>>{};
  static ValueNotifier<double?> _loadedOf(Event event) => _loaded.putIfAbsent(
    event.transactionId ?? event.eventId,
    () => ValueNotifier(null),
  );

  static Future<File> open(Event event) {
    final key = event.transactionId ?? event.eventId;
    // Скобки нужны: remove возвращает это же ожидание, и со стрелкой оно
    // ждало бы само себя, то есть файл не открылся бы никогда.
    return _opening[key] ??= _write(event, key).whenComplete(() {
      _opening.remove(key);
    });
  }

  static Future<File> _write(Event event, String key) async {
    final folder = Directory(
      p.join(
        (await _folder()).path,
        key.replaceAll(RegExp(r'[^A-Za-z0-9]'), ''),
      ),
    );
    var name = nameOf(event);
    // iPhone узнаёт видео по окончанию имени и без него не открывает.
    if (event.messageType == MessageTypes.Video && p.extension(name).isEmpty) {
      name = '$name.mp4';
    }
    final file = File(p.join(folder.path, name));
    if (await file.exists()) return file;
    final bytes = await load(event);
    await folder.create(recursive: true);
    // Недописанный файл не должен сойти за готовый.
    final part = await File('${file.path}.part').writeAsBytes(bytes);
    return part.rename(file.path);
  }

  static Future<Uint8List> load(Event event) async {
    if (event.hasAttachment) {
      final size = event.infoMap.tryGet<num>('size') ?? 0;
      final part = _loadedOf(event);
      try {
        return (await event.downloadAndDecryptAttachment(
          onDownloadProgress: size <= 0
              ? null
              : (got) => part.value = (got / size).clamp(0, 1).toDouble(),
        )).bytes;
      } finally {
        part.value = null;
      }
    }
    final waiting = await event.room.client.database.getFile(
      Uri(scheme: 'cache', host: 'file', path: event.transactionId),
    );
    if (waiting == null) throw StateError('Файла больше нет на телефоне');
    return waiting;
  }

  /// Первый кадр видео с телефона.
  static Future<Uint8List?> frame(String path) async => kIsWeb
      ? null
      : await FcNativeVideoThumbnail().saveThumbnailToBytes(
          srcFile: path,
          width: 640,
          height: 640,
          format: 'jpeg',
          quality: 80,
        );

  /// Видео с первым кадром, размером и длиной. Кадр не обязателен.
  static Future<({MatrixVideoFile full, MatrixImageFile? small})> video(
    String path,
    Uint8List bytes,
    String name,
  ) async {
    int? width, height, length;
    MatrixImageFile? small;
    if (!kIsWeb) {
      try {
        final frame = await FcNativeVideoThumbnail().saveThumbnailToBytes(
          srcFile: path,
          width: 640,
          height: 640,
          format: 'jpeg',
          quality: 80,
        );
        if (frame != null) {
          final image = await Photos.decode(frame);
          (width, height) = (image.width, image.height);
          image.dispose();
          small = MatrixImageFile(
            bytes: frame,
            name: 'small.jpg',
            mimeType: 'image/jpeg',
            width: width,
            height: height,
          );
        }
      } catch (e) {
        Logs().w('Кадр видео не получился', e);
      }
      final player = VideoPlayerController.file(File(path));
      try {
        await player.initialize();
        length = player.value.duration.inMilliseconds;
        width ??= player.value.size.width.round();
        height ??= player.value.size.height.round();
      } catch (e) {
        Logs().w('Длина видео неизвестна', e);
      } finally {
        await player.dispose();
      }
    }
    return (
      full: MatrixVideoFile(
        bytes: bytes,
        name: name,
        width: width,
        height: height,
        duration: length,
      ),
      small: small,
    );
  }
}

String fileSize(num bytes) => switch (bytes) {
  < 1024 * 1024 => '${(bytes / 1024).ceil()} КБ',
  _ => '${(bytes / 1024 / 1024).toStringAsFixed(1).replaceAll('.', ',')} МБ',
};
