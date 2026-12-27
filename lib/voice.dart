import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:matrix/matrix.dart';
import 'package:record/record.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'calls.dart';
import 'media.dart';

/// Голосовое сообщение: пометка и рисунок громкости внутри шифрования.
abstract class Voice {
  static const _mark = 'org.matrix.msc3245.voice';
  static const _details = 'org.matrix.msc1767.audio';
  static const bars = 40;

  static bool isVoice(Event event) => event.content[_mark] is Map;

  static Map<String, Object?> extra(Duration length, List<int> wave) => {
    _mark: <String, Object?>{},
    _details: {'duration': length.inMilliseconds, 'waveform': wave},
  };

  static List<double> waveOf(Event event) {
    final raw = event.content
        .tryGetMap<String, Object?>(_details)
        ?.tryGetList<num>('waveform');
    if (raw == null || raw.isEmpty) return List.filled(bars, .3);
    return [for (final v in squeeze(raw)) (v / 1024).clamp(.06, 1).toDouble()];
  }

  static Duration lengthOf(Event event) =>
      Duration(milliseconds: event.infoMap.tryGet<int>('duration') ?? 0);

  /// Сколько бы ни говорили, столбиков одинаковое число.
  static List<num> squeeze(List<num> raw) => [
    for (var i = 0; i < bars; i++)
      raw
          .sublist(
            i * raw.length ~/ bars,
            max(i * raw.length ~/ bars + 1, (i + 1) * raw.length ~/ bars),
          )
          .reduce(max),
  ];
}

typedef Recorded = ({Uint8List bytes, Duration length, List<int> wave});

/// Запись одного голосового сообщения.
class VoiceRecorder extends ChangeNotifier {
  /// Дольше случайно оставленная запись не идёт.
  static const longest = Duration(minutes: 10);

  final _recorder = AudioRecorder();
  final _levels = <int>[];
  final _watch = Stopwatch();
  StreamSubscription<Amplitude>? _loudness;
  StreamSubscription<RecordState>? _states;
  String? _path;
  bool _disposed = false;

  /// Идёт или стоит на паузе и ждёт решения.
  bool active = false;
  bool get full => active && _watch.elapsed >= longest;
  bool get paused => active && !_watch.isRunning;

  /// Недосказанное голосовое, если оно есть: его нельзя молча стереть.
  static VoiceRecorder? live;

  void pause() {
    if (!active || paused) return;
    _watch.stop();
    unawaited(_recorder.pause());
    notifyListeners();
  }

  Future<void> resume() async {
    if (!paused || full || Calls.instance.current != null) return;
    await VoicePlayer.instance.stop();
    await _recorder.resume();
    _watch.start();
    notifyListeners();
  }

  Duration get length => _watch.elapsed;
  List<int> get levels => _levels;

  /// Возвращает false, если микрофон не разрешён.
  Future<bool> start() async {
    if (!await _recorder.hasPermission()) return false;
    _path = kIsWeb
        ? ''
        : '${(await Media.folder()).path}/'
              'voice-${DateTime.now().microsecondsSinceEpoch}.m4a';
    final aac = await _recorder.isEncoderSupported(AudioEncoder.aacLc);
    await _recorder.start(
      RecordConfig(
        encoder: aac ? AudioEncoder.aacLc : AudioEncoder.opus,
        bitRate: 48000,
        numChannels: 1,
        noiseSuppress: true,
      ),
      path: _path!,
    );
    if (_disposed) {
      await _drop();
      return true;
    }
    _levels.clear();
    _watch
      ..reset()
      ..start();
    active = true;
    live = this;
    Calls.instance.addListener(_onCall);
    unawaited(WakelockPlus.enable().catchError((Object _) {}));
    _states = _recorder.onStateChanged().listen((state) {
      // Запись прервала система: телефонный звонок или другое приложение.
      if (state == RecordState.pause && !paused) {
        _watch.stop();
        notifyListeners();
      }
    });
    _loudness = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen((a) {
          // Тише -45 дБ слышен только шум комнаты.
          if (paused) return;
          _levels.add((((a.current + 45) / 45).clamp(0, 1) * 1024).round());
          full ? pause() : notifyListeners();
        });
    notifyListeners();
    return true;
  }

  /// Пришёл вызов: записанное ждёт, пока человек договорит.
  void _onCall() {
    if (Calls.instance.current != null) pause();
  }

  Future<Recorded?> stop() async {
    final length = _watch.elapsed;
    _end();
    final path = await _recorder.stop();
    if (path == null) return null;
    final bytes = await XFile(path).readAsBytes();
    await _erase(path);
    final wave = [..._levels];
    notifyListeners();
    return (
      bytes: bytes,
      length: length,
      wave: wave.isEmpty
          ? const <int>[]
          : [for (final v in Voice.squeeze(wave)) v.toInt()],
    );
  }

  Future<void> cancel() async {
    _end();
    await _drop();
    if (!_disposed) notifyListeners();
  }

  void _end() {
    if (active) {
      Calls.instance.removeListener(_onCall);
      if (Calls.instance.current == null) {
        unawaited(WakelockPlus.disable().catchError((Object _) {}));
      }
    }
    active = false;
    if (live == this) live = null;
    unawaited(_states?.cancel());
    _states = null;
    _watch.stop();
    unawaited(_loudness?.cancel());
    _loudness = null;
  }

  Future<void> _drop() async {
    try {
      await _recorder.cancel();
    } catch (_) {}
    if (_path case final path? when !kIsWeb) await _erase(path);
  }

  Future<void> _erase(String path) async {
    if (kIsWeb) return;
    try {
      await File(path).delete();
    } on FileSystemException {
      // Запись уже стёрта.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final wasActive = active;
    _end();
    unawaited(
      (wasActive ? _drop() : Future<void>.value()).whenComplete(
        _recorder.dispose,
      ),
    );
    super.dispose();
  }
}

/// Одно голосовое за раз, продолжает играть при выходе из чата.
class VoicePlayer extends ChangeNotifier {
  VoicePlayer._() {
    _player.onPositionChanged.listen((at) {
      position = at;
      notifyListeners();
    });
    _player.onPlayerComplete.listen((_) {
      playing = false;
      position = Duration.zero;
      notifyListeners();
      final id = _id;
      final after = id == null ? null : next?.call(id);
      if (after != null) unawaited(toggle(after).catchError((Object _) {}));
    });
  }
  static final instance = VoicePlayer._();
  static const speeds = [1.0, 1.5, 2.0];

  final _player = AudioPlayer();
  String? _id;
  Event? _event;

  /// Что сейчас выбрано: играет или на паузе.
  Event? get event => _id == null ? null : _event;

  /// Следующее голосовое того же чата: оно играет само, без касания.
  Event? Function(String id)? next;
  bool playing = false;
  bool loading = false;
  Duration position = Duration.zero;
  double speed = 1;

  static String _idOf(Event event) => event.transactionId ?? event.eventId;

  bool isCurrent(Event event) => _id == _idOf(event);

  Future<void> toggle(Event event) async {
    // Голосовое поверх разговора забрало бы у звонка звук.
    if (Calls.instance.current != null) return;
    // Запись сама себя не слышит: сначала она встаёт на паузу.
    VoiceRecorder.live?.pause();
    if (isCurrent(event) && !loading) {
      playing = !playing;
      notifyListeners();
      return playing ? _player.resume() : _player.pause();
    }
    if (isCurrent(event)) return;
    final id = _id = _idOf(event);
    _event = event;
    loading = true;
    playing = false;
    position = Duration.zero;
    notifyListeners();
    try {
      await _player.stop();
      final source = kIsWeb
          ? BytesSource(await Media.load(event), mimeType: 'audio/webm')
          : DeviceFileSource((await Media.open(event)).path);
      if (_id != id) return;
      // После звонка система оставляет звук тихим, у уха.
      await _player.setAudioContext(
        AudioContext(
          iOS: AudioContextIOS(category: AVAudioSessionCategory.playback),
          android: const AudioContextAndroid(
            contentType: AndroidContentType.speech,
            usageType: AndroidUsageType.media,
          ),
        ),
      );
      // Дослушанное остаётся готовым к повтору.
      await _player.setReleaseMode(ReleaseMode.stop);
      await _player.play(source);
      await _player.setPlaybackRate(speed);
      if (_id == id) playing = true;
    } catch (_) {
      if (_id == id) _id = null;
      rethrow;
    } finally {
      if (_id == id || _id == null) loading = false;
      notifyListeners();
    }
  }

  Future<void> seek(Duration to) async {
    position = to;
    notifyListeners();
    await _player.seek(to);
  }

  Future<void> nextSpeed() async {
    speed = speeds[(speeds.indexOf(speed) + 1) % speeds.length];
    notifyListeners();
    await _player.setPlaybackRate(speed);
  }

  Future<void> stop() async {
    _id = null;
    playing = loading = false;
    position = Duration.zero;
    notifyListeners();
    await _player.stop();
  }
}
