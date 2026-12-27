import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:matrix/matrix.dart';

/// Фото, готовое к отправке: само изображение и маленькая копия для ленты.
typedef ReadyPhoto = ({MatrixImageFile full, MatrixImageFile? small});

/// Готовит фото и помнит уже расшифрованные, чтобы лента не мигала.
abstract class Photos {
  /// Сторона маленькой копии. Её хватает на ширину пузыря.
  static const _smallSide = 640;

  /// Размеры и копию считает сам телефон. Библиотека Matrix разбирает фото
  /// кодом на Dart: на снимке с камеры это секунды, пока человек ничего не
  /// видит.
  static Future<ReadyPhoto> prepare(Uint8List bytes, String name) async {
    try {
      final source = await decode(bytes);
      final (width, height) = (source.width, source.height);
      source.dispose();
      MatrixImageFile? small;
      if (width > _smallSide || height > _smallSide) {
        final wide = width >= height;
        final image = await decode(
          bytes,
          width: wide ? _smallSide : null,
          height: wide ? null : _smallSide,
        );
        small = MatrixImageFile(
          bytes: await jpeg(image),
          name: 'small.jpg',
          mimeType: 'image/jpeg',
          width: image.width,
          height: image.height,
        );
        image.dispose();
      }
      return (
        full: MatrixImageFile(
          bytes: bytes,
          name: name,
          width: width,
          height: height,
        ),
        small: small,
      );
    } catch (e) {
      // Непонятный телефону формат всё равно отправляем, просто без копии.
      Logs().w('Фото не разобралось', e);
      return (full: MatrixImageFile(bytes: bytes, name: name), small: null);
    }
  }

  /// Уменьшенная копия. Небольшое изображение возвращается как есть.
  static Future<Uint8List> shrink(Uint8List bytes, int side) async {
    final source = await decode(bytes);
    final (width, height) = (source.width, source.height);
    source.dispose();
    if (width <= side && height <= side) return bytes;
    final wide = width >= height;
    final image = await decode(
      bytes,
      width: wide ? side : null,
      height: wide ? null : side,
    );
    try {
      return await jpeg(image);
    } finally {
      image.dispose();
    }
  }

  static Future<ui.Image> decode(
    Uint8List bytes, {
    int? width,
    int? height,
  }) async {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: width,
      targetHeight: height,
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static Future<Uint8List> jpeg(ui.Image image) async {
    final pixels = await image.toByteData();
    return compute(_encode, (pixels!, image.width, image.height));
  }

  static Uint8List _encode((ByteData, int, int) image) => img.encodeJpg(
    img.Image.fromBytes(
      width: image.$2,
      height: image.$3,
      bytes: image.$1.buffer,
      numChannels: 4,
    ),
    quality: 82,
  );

  static final _ready = <String, Uint8List>{};
  static const _keep = 40;

  static String _key(Event event, bool small) =>
      '${event.transactionId ?? event.eventId}${small ? '-small' : ''}';

  static Uint8List? cached(Event event, {required bool small}) =>
      _ready[_key(event, small)];

  /// Своё фото видно сразу, пока оно ещё отправляется.
  static void remember(String id, ReadyPhoto photo) {
    _put(id, photo.full.bytes);
    _put('$id-small', (photo.small ?? photo.full).bytes);
  }

  static void rememberSmall(String id, Uint8List frame) =>
      _put('$id-small', frame);

  static void _put(String key, Uint8List bytes) {
    _ready.remove(key);
    _ready[key] = bytes;
    while (_ready.length > _keep) {
      _ready.remove(_ready.keys.first);
    }
  }

  static void clear() => _ready.clear();

  static Future<Uint8List> load(Event event, {required bool small}) async {
    final key = _key(event, small);
    final known = _ready[key];
    if (known != null) return known;
    if (event.messageType == MessageTypes.Video && !event.hasThumbnail) {
      throw StateError('У видео нет кадра');
    }
    final Uint8List bytes;
    if (event.hasAttachment) {
      bytes = (await event.downloadAndDecryptAttachment(
        getThumbnail: small && event.hasThumbnail,
      )).bytes;
    } else {
      // Приложение закрыли во время отправки: файл ждёт повтора на телефоне.
      final waiting = await event.room.client.database.getFile(
        Uri(scheme: 'cache', host: 'file', path: event.transactionId),
      );
      if (waiting == null) throw StateError('Фото больше нет на телефоне');
      bytes = waiting;
    }
    _put(key, bytes);
    return bytes;
  }
}
