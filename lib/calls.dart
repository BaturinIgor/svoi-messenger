import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:matrix/matrix.dart';

import 'prefs.dart';
import 'session.dart';

/// События звонка. Идут обычными сообщениями чата, то есть зашифрованными:
/// сервер не видит ни ключа звонка, ни того, что это звонок.
abstract class CallEvents {
  static const start = 'ru.svoi.call.start';
  static const join = 'ru.svoi.call.join';
  static const end = 'ru.svoi.call.end';
}

enum CallPhase { incoming, connecting, ringing, talking, reconnecting }

class ActiveCall {
  final String id;
  final Room room;
  final String key;
  final bool video;
  final bool outgoing;
  final String callerName;
  CallPhase phase;
  DateTime? talkingSince;
  lk.Room? media;
  bool speaker;

  ActiveCall({
    required this.id,
    required this.room,
    required this.key,
    required this.video,
    required this.outgoing,
    required this.callerName,
    required this.phase,
  }) : speaker = video;
}

/// Один звонок за раз: начать, принять, отклонить, завершить.
class Calls extends ChangeNotifier {
  Calls._();
  static final Calls instance = Calls._();

  /// Сколько звонит вызов, прежде чем считается пропущенным.
  static const ringTime = Duration(seconds: 45);

  /// Сколько ждать собеседника, если у него оборвалась связь.
  static const lostTime = Duration(seconds: 20);

  Session get _session => Session.instance;
  Client get _client => _session.client;

  ActiveCall? current;

  /// Короткое сообщение после звонка, например «Не отвечает».
  final ValueNotifier<String?> notice = ValueNotifier(null);

  final _ended = <String>{};
  final _names = <String, String>{};
  final _player = AudioPlayer();
  Timer? _ringTimer;
  Timer? _lostTimer;
  lk.EventsListener<lk.RoomEvent>? _listener;

  void listen() {
    _client.onTimelineEvent.stream.listen(_onEvent);
    _client.onDecryptedTimelineEvent.stream.listen(_onEvent);
  }

  /// Имя собеседника по его обозначению на сервере звонков.
  String nameOf(lk.Participant participant) {
    final userId = _names[participant.identity];
    final room = current?.room;
    if (userId == null || room == null) return 'Подключается';
    return room
        .unsafeGetUserFromMemoryOrFallback(UserId(userId))
        .calcDisplayname();
  }

  Future<void> start(Room room, {required bool video}) async {
    if (current != null) return;
    try {
      // Ключ звонка уходит в чат, поэтому правила те же, что для сообщений.
      if (!(await _session.guard.check(room)).ok) {
        notice.value = 'Сначала ответьте на вопрос внизу чата';
        return;
      }
    } catch (e) {
      notice.value = _explain(e);
      return;
    }
    if (current != null) return;
    final random = Random.secure();
    final key = base64Encode(List.generate(32, (_) => random.nextInt(256)));
    final call = ActiveCall(
      id: _client.generateUniqueTransactionId(),
      room: room,
      key: key,
      video: video,
      outgoing: true,
      callerName: '',
      phase: CallPhase.connecting,
    );
    current = call;
    notifyListeners();
    try {
      await _connect(call);
      if (current != call) return;
      await room.sendEvent({
        'call_id': call.id,
        'key': key,
        'video': video,
        'body': video ? 'Видеозвонок' : 'Звонок',
      }, type: CallEvents.start);
      if (current != call) return;
      if (call.phase == CallPhase.connecting) call.phase = CallPhase.ringing;
      unawaited(_play('dial'));
      _ringTimer = Timer(ringTime, () {
        if (call.phase == CallPhase.ringing) hangUp(reason: 'missed');
      });
      notifyListeners();
    } catch (e, s) {
      Logs().e('Звонок не начался', e, s);
      if (current == call) await _close(_explain(e));
    }
  }

  Future<void> accept() async {
    final call = current;
    if (call == null || call.phase != CallPhase.incoming) return;
    _ringTimer?.cancel();
    unawaited(_silence());
    call.phase = CallPhase.connecting;
    notifyListeners();
    try {
      await _connect(call);
      if (current != call) return;
      unawaited(
        call.room.sendEvent({'call_id': call.id}, type: CallEvents.join),
      );
    } catch (e, s) {
      Logs().e('Не удалось ответить', e, s);
      if (current == call) await _close(_explain(e));
    }
  }

  /// Отклоняет входящий. В группе звонок продолжается у остальных.
  Future<void> decline() async {
    final call = current;
    if (call == null) return;
    _ended.add(call.id);
    await _close(null);
    if (call.room.isDirectChat) await _sendEnd(call, 'declined');
  }

  Future<void> hangUp({String reason = 'ended'}) async {
    final call = current;
    if (call == null) return;
    final alone = call.media?.remoteParticipants.isEmpty ?? true;
    final seconds = call.talkingSince == null
        ? 0
        : DateTime.now().difference(call.talkingSince!).inSeconds;
    _ended.add(call.id);
    await _close(reason == 'missed' ? 'Не отвечает' : null);
    if (call.room.isDirectChat || alone) {
      await _sendEnd(
        call,
        call.talkingSince == null && call.outgoing ? 'missed' : reason,
        seconds: seconds,
      );
    }
  }

  Future<void> _sendEnd(ActiveCall call, String reason, {int seconds = 0}) =>
      call.room.sendEvent({
        'call_id': call.id,
        'reason': reason,
        'seconds': seconds,
        'video': call.video,
        'body': 'Звонок завершён',
      }, type: CallEvents.end);

  void _onEvent(Event event) {
    final callId = event.content.tryGet<String>('call_id');
    if (callId == null) return;
    final call = current;
    switch (event.type) {
      case CallEvents.start:
        unawaited(_onStart(event, callId));
      case CallEvents.join:
        // Ответил с другого своего телефона: здесь больше не звоним.
        if (event.senderId == _client.userID &&
            call?.id == callId &&
            call?.phase == CallPhase.incoming) {
          unawaited(_close(null));
        }
      case CallEvents.end:
        _ended.add(callId);
        if (call?.id != callId || event.senderId == _client.userID) return;
        unawaited(
          _close(
            event.content['reason'] == 'declined' ? 'Звонок отклонён' : null,
          ),
        );
    }
  }

  Future<void> _onStart(Event event, String callId) async {
    final key = event.content.tryGet<String>('key');
    if (key == null || event.senderId == _client.userID) return;
    final age = DateTime.now().difference(event.originServerTs);
    if (age > ringTime || _ended.contains(callId)) return;
    if (current != null) return;
    // Ключ звонка принимается только из зашифрованного сообщения, которое
    // отправлено с подтверждённого устройства человека из этого чата.
    try {
      if (!await _session.guard.isFromOwner(event, strict: true)) return;
      if (!(await _session.guard.check(event.room)).ok) {
        final name = event.senderFromMemoryOrFallback.calcDisplayname();
        notice.value = '$name звонит. Откройте чат: нужно проверить ключ.';
        return;
      }
    } catch (e) {
      Logs().w('Звонок не проверился', e);
      return;
    }
    if (_ended.contains(callId) || current != null) return;
    final call = ActiveCall(
      id: callId,
      room: event.room,
      key: key,
      video: event.content['video'] == true,
      outgoing: false,
      callerName: event.senderFromMemoryOrFallback.calcDisplayname(),
      phase: CallPhase.incoming,
    );
    // Конец звонка может прийти в той же пачке, поэтому ждём её до конца.
    scheduleMicrotask(() {
      if (_ended.contains(callId) || current != null) return;
      current = call;
      unawaited(_play('ring'));
      _ringTimer = Timer(ringTime, () {
        if (current == call && call.phase == CallPhase.incoming) {
          unawaited(_close(null));
        }
      });
      notifyListeners();
    });
  }

  Future<void> _connect(ActiveCall call) async {
    final access = await _session.callAccess(call.room, call.id);
    final keys = await lk.BaseKeyProvider.create(
      discardFrameWhenCryptorNotReady: true,
    );
    await keys.setSharedKey(call.key);
    final group = !call.room.isDirectChat;
    final media = lk.Room(
      roomOptions: lk.RoomOptions(
        // Вдвоём идёт один поток в полном качестве. Несколько размеров сразу
        // нужны группе: каждому приходит тот, что подходит его экрану и связи.
        adaptiveStream: group,
        dynacast: group,
        encryption: lk.E2EEOptions(keyProvider: keys),
        defaultCameraCaptureOptions: const lk.CameraCaptureOptions(
          params: lk.VideoParametersPresets.h720_169,
        ),
        defaultVideoPublishOptions: lk.VideoPublishOptions(
          // iPhone сжимает H.264 отдельной микросхемой, а VP8 процессором:
          // телефон греется, и картинка дёргается.
          videoCodec: defaultTargetPlatform == TargetPlatform.iOS && !kIsWeb
              ? 'h264'
              : 'vp8',
          videoEncoding: lk.VideoEncoding(
            maxBitrate: group ? 1500 * 1000 : 2500 * 1000,
            maxFramerate: 30,
          ),
          simulcast: group,
          degradationPreference: lk.DegradationPreference.balanced,
        ),
      ),
    );
    if (current != call) return media.dispose().then((_) {});
    call.media = media;
    media.addListener(notifyListeners);
    _listener = media.createListener()
      ..on<lk.ParticipantConnectedEvent>((_) => _introduce(media))
      ..on<lk.ParticipantDisconnectedEvent>((_) => _onSomeoneLeft(call))
      ..on<lk.DataReceivedEvent>((e) {
        if (e.topic != 'who') return;
        _names[e.participantIdentity] = utf8.decode(e.data);
        notifyListeners();
      })
      ..on<lk.TrackSubscribedEvent>((_) => _onTalking(call))
      ..on<lk.RoomReconnectingEvent>(
        (_) => _phase(call, CallPhase.reconnecting),
      )
      ..on<lk.RoomReconnectedEvent>((_) {
        _phase(
          call,
          call.talkingSince == null ? CallPhase.ringing : CallPhase.talking,
        );
      })
      ..on<lk.RoomDisconnectedEvent>((_) {
        if (current == call) unawaited(_close('Связь прервалась'));
      });
    await media.connect(access.url, access.token);
    await media.localParticipant?.setMicrophoneEnabled(true);
    if (call.video) {
      try {
        await media.localParticipant?.setCameraEnabled(true);
      } catch (e) {
        Logs().w('Камера недоступна, продолжаем голосом', e);
      }
    }
    if (!kIsWeb) await _setSpeaker(call.speaker);
    await _introduce(media);
    if (media.remoteParticipants.isNotEmpty) _onTalking(call);
  }

  Future<void> _introduce(lk.Room media) async {
    try {
      await media.localParticipant?.publishData(
        utf8.encode(_client.userID!),
        reliable: true,
        topic: 'who',
      );
    } catch (e) {
      Logs().w('Имя не отправилось', e);
    }
  }

  void _onTalking(ActiveCall call) {
    if (current != call) return;
    _lostTimer?.cancel();
    _ringTimer?.cancel();
    unawaited(_silence());
    call.talkingSince ??= DateTime.now();
    _phase(call, CallPhase.talking);
  }

  void _onSomeoneLeft(ActiveCall call) {
    if (current != call) return;
    notifyListeners();
    if (call.media?.remoteParticipants.isNotEmpty ?? false) return;
    if (!call.room.isDirectChat) {
      unawaited(hangUp());
      return;
    }
    _phase(call, CallPhase.reconnecting);
    _lostTimer?.cancel();
    _lostTimer = Timer(lostTime, () {
      if (current == call) unawaited(hangUp());
    });
  }

  void _phase(ActiveCall call, CallPhase phase) {
    if (current != call) return;
    call.phase = phase;
    notifyListeners();
  }

  Future<void> toggleMic() async {
    final me = current?.media?.localParticipant;
    await me?.setMicrophoneEnabled(!me.isMicrophoneEnabled());
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    final me = current?.media?.localParticipant;
    try {
      await me?.setCameraEnabled(!me.isCameraEnabled());
    } catch (e) {
      notice.value = 'Нет доступа к камере';
    }
    notifyListeners();
  }

  Future<void> flipCamera() async {
    final track = current
        ?.media
        ?.localParticipant
        ?.videoTrackPublications
        .firstOrNull
        ?.track;
    if (track is! lk.LocalVideoTrack) return;
    final options = track.currentOptions;
    if (options is! lk.CameraCaptureOptions) return;
    await track.setCameraPosition(options.cameraPosition.switched());
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    final call = current;
    if (call == null || kIsWeb) return;
    call.speaker = !call.speaker;
    await _setSpeaker(call.speaker);
    notifyListeners();
  }

  Future<void> _setSpeaker(bool on) =>
      lk.AudioManager.instance.setSpeakerOutputPreferred(on);

  Future<void> _close(String? message) async {
    final media = current?.media;
    current = null;
    _ringTimer?.cancel();
    _lostTimer?.cancel();
    _names.clear();
    unawaited(_silence());
    if (message != null) notice.value = message;
    notifyListeners();
    await _listener?.dispose();
    _listener = null;
    if (media != null) {
      media.removeListener(notifyListeners);
      try {
        await media.disconnect();
      } finally {
        await media.dispose();
      }
    }
  }

  String _explain(Object e) {
    final text = e.toString().toLowerCase();
    if (text.contains('permission') || text.contains('notallowed')) {
      return 'Разрешите доступ к микрофону в настройках телефона';
    }
    return 'Не удалось соединиться. Проверьте интернет';
  }

  Future<void> _play(String name) async {
    if (name == 'ring' && !Prefs.instance.ringtone) return;
    try {
      await _player.setReleaseMode(ReleaseMode.loop);
      await _player.play(AssetSource('sounds/$name.wav'));
    } catch (e) {
      Logs().w('Звук вызова не воспроизвёлся', e);
    }
  }

  Future<void> _silence() async {
    try {
      await _player.stop();
    } catch (_) {}
  }
}
