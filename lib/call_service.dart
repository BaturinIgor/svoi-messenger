import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart' show Logs;
import 'package:wakelock_plus/wakelock_plus.dart';

/// Просит систему не мешать разговору: на Android держит микрофон, когда экран
/// погас или приложение свёрнуто, на обеих гасит экран у уха.
abstract class CallService {
  static const _channel = MethodChannel('svoi/call');
  static String? _last;
  static Future<void> Function()? _again;

  /// Повторяет последнюю просьбу: после разрешения на микрофон или камеру
  /// система относится к ней иначе.
  static Future<void> again() async {
    if (_last != null) await _again?.call();
  }

  static Future<void> update({
    required String id,
    required String name,
    required bool video,
    required bool atEar,
  }) async {
    final state = '$id|$name|$video|$atEar';
    if (_last == state) return;
    _last = state;
    // У уха экран гасит датчик, иначе разговор виден и не должен гаснуть.
    await _quietly(() => WakelockPlus.toggle(enable: !atEar));
    _again = () => _native('start', {'id': id, 'name': name, 'video': video});
    await _again!();
    await _native('ear', {'on': atEar});
  }

  static Future<void> stop() async {
    if (_last == null) return;
    _last = null;
    await _quietly(WakelockPlus.disable);
    await _native('stop', const {});
  }

  static Future<void> _native(String method, Map<String, Object> args) async {
    if (kIsWeb) return;
    await _quietly(() => _channel.invokeMethod<void>(method, args));
  }

  static Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      Logs().w('Служба звонка не ответила', e);
    }
  }
}
