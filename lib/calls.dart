// Звук под управлением CallKit в LiveKit пока помечен пробным.
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:matrix/matrix.dart';

import 'personal.dart';
import 'call_service.dart';
import 'call_stats.dart';
import 'guard.dart' show Origin;
import 'net.dart';
import 'phone.dart';
import 'prefs.dart';
import 'session.dart';
import 'trouble.dart';
import 'ui/widgets.dart' show roomTitle;
import 'voice.dart';

/// События звонка. Идут обычными сообщениями чата, то есть зашифрованными:
/// сервер не видит ни ключа звонка, ни того, что это звонок.
abstract class CallEvents {
  static const start = 'ru.svoi.call.start';
  static const join = 'ru.svoi.call.join';
  static const end = 'ru.svoi.call.end';

  /// Отказ от группового вызова: другие свои телефоны перестают звонить.
  static const decline = 'ru.svoi.call.decline';

  /// Разговор вдвоём переходит в общую комнату: туда позовут ещё кого-то.
  static const move = 'ru.svoi.call.move';

  /// Пометка «не уведомлять». Сервер видит её, но не само событие.
  static const quiet = 'ru.svoi.quiet';
  static const mark = {
    'm.relates_to': {'rel_type': quiet},
  };

  /// По этой пометке сервер пишет в уведомлении «Пропущенный звонок».
  static const missedMark = {
    'm.relates_to': {'rel_type': 'ru.svoi.missed'},
  };
}

enum CallPhase { incoming, connecting, ringing, talking, reconnecting }

enum SoundTrouble { none, cantHear, cantBeHeard }

class ActiveCall {
  final String id;
  final Room room;

  /// Новый, когда к разговору вдвоём добавляют третьего.
  String key;
  final bool video;
  final bool outgoing;
  final String callerName;

  /// Кто начал звонок. Конец присылает тот, кто положил трубку, поэтому без
  /// этой записи в журнале не понять, чей был звонок.
  final String? callerId;

  /// Комната группового звонка без группового чата. Она пустая и живёт, пока
  /// идёт разговор: сервер выдаёт пропуск в звонок только тем, кто в одной
  /// комнате. Вызов и ключ идут по личным чатам, поэтому здесь их нет.
  String? hall;

  /// Кого позвали мы сами: их личные чаты.
  final List<Room> guests;

  /// Чаты, где вызов ещё звонит: там не ответили и не отказались.
  final Set<String> pending = {};

  /// Кто из позванных ответил, отказался или не услышал: от этого зависит,
  /// что останется у них в чате.
  final Set<String> came = {}, refused = {}, silent = {};

  /// Ответили и соединяются: в разговоре их ещё нет, но они уже не «зовём».
  final Set<String> joining = {};

  /// Кому итог звонка уже отправлен: вторая запись в чате ни к чему.
  final Set<String> told = {};

  /// Срок каждого вызова по его чату. Позвали снова, значит, прежний срок
  /// больше ничего не решает.
  final Map<String, Timer> _asking = {};

  /// Когда разговор вдвоём перешёл в общую комнату.
  DateTime? movedAt;

  /// Второй собеседник ещё переходит следом.
  bool get moving =>
      movedAt != null && DateTime.now().difference(movedAt!) < Calls.moveTime;

  /// Позвавший уже закрыл этот звонок в своём чате.
  bool closed = false;

  /// Больше двух человек: ушедший не обрывает разговор остальных.
  bool get group => hall != null || !room.personal;

  String get title {
    if (hall == null) return roomTitle(room);
    if (!guests.contains(room)) return '${roomTitle(room)} и другие';
    return [for (final r in guests) roomTitle(r)].join(', ');
  }

  CallPhase phase;
  DateTime? talkingSince;
  lk.Room? media;
  bool speaker;

  /// Ушёл ли вызов собеседнику: пока нет, отменять у него нечего.
  bool announced;

  /// Когда вызов начался: пока идёт его срок, он ещё звонит у остальных.
  final DateTime created;

  /// На том конце уже нажали «Ответить» и соединяются.
  bool answered = false;

  ActiveCall({
    required this.id,
    required this.room,
    required this.key,
    required this.video,
    required this.outgoing,
    required this.callerName,
    required this.callerId,
    required this.phase,
    this.hall,
    List<Room>? guests,
    DateTime? created,
  }) : guests = guests ?? [],
       speaker = video || Prefs.instance.speakerFirst,
       announced = !outgoing,
       created = created ?? DateTime.now();
}

/// Один звонок за раз: начать, принять, отклонить, завершить.
class Calls extends ChangeNotifier {
  Calls._();
  static final Calls instance = Calls._();

  /// Сколько звонит вызов, прежде чем считается пропущенным.
  static const ringTime = Duration(seconds: 45);

  /// Сколько ждать собеседника, если у него оборвалась связь.
  static const lostTime = Duration(seconds: 20);

  /// Сколько ждать второго, когда разговор переходит в общую комнату: ему
  /// надо получить событие, проверить его и соединиться заново.
  static const moveTime = Duration(seconds: 30);

  Session get _session => Session.instance;
  Client get _client => _session.client;

  ActiveCall? current;

  /// Короткое сообщение после звонка, например «Не отвечает».
  final ValueNotifier<String?> notice = ValueNotifier(null);

  /// Звонок убран в полоску, чтобы посмотреть чат, не прерывая разговора.
  bool minimized = false;

  /// То же короткое сообщение, но поверх экрана звонка.
  String? banner;
  Timer? _bannerTimer;

  void showBanner(String text) {
    banner = text;
    _bannerTimer?.cancel();
    // Длинную фразу с именами за четыре секунды прочесть не успевают.
    final time = Duration(milliseconds: (text.length * 90).clamp(4000, 10000));
    _bannerTimer = Timer(time, () {
      banner = null;
      super.notifyListeners();
    });
    super.notifyListeners();
  }

  void minimize() {
    final call = current;
    if (call == null || call.phase == CallPhase.incoming) return;
    minimized = true;
    unawaited(Phone.instance.minimized());
    super.notifyListeners();
  }

  void restore() {
    final back = minimized;
    minimized = false;
    if (current case final call? when back) {
      unawaited(Phone.instance.restored(call));
    }
    super.notifyListeners();
  }

  final _ended = <String>{};

  /// Отклонённые на системном экране раньше, чем вызов дошёл через чат:
  /// звонящий должен узнать об отказе.
  final _refusedEarly = <String>{};

  /// Вызовы, на которые ответили или от которых отказались с любого своего
  /// телефона.
  final _elsewhere = <String, DateTime>{};

  /// Микрофон выключили на системном экране ещё до соединения.
  bool _muted = false;

  /// У кого-то из говорящих слабая связь.
  bool get weak => weakMine || weakWho != null;

  /// Слабая связь именно у нас: тогда поможет выключить своё видео.
  bool get weakMine => _poorMine || _strain >= 3;

  /// Оценка сервера звонков: приходит с опозданием и только по потерям.
  bool _poorMine = false;

  /// Сколько замеров подряд голос опаздывал или терялся, и сколько подряд
  /// связь была чистой. Свои замеры замечают беду раньше оценки сервера.
  int _strain = 0;
  int _calm = 0;

  /// Сколько замеров подряд плохо шёл приём. Виноват может быть и канал
  /// собеседника, поэтому «у вас слабая связь» по нему не пишем.
  int _strainIn = 0;

  /// Связь держит полную картинку: проверено несколькими замерами.
  bool _fullOk = false;

  /// У кого из собеседников слабая связь: в группе без имени эта надпись
  /// висела бы у всех, и каждый думал бы на свою сеть.
  String? weakWho;

  /// Замеры связи идущего звонка: в конце попадают в отчёт об ошибках.
  CallStats? _stats;
  Timer? _statsTimer;
  Timer? _soundCheck;
  DateTime? _weakSince;
  int _weakSeconds = 0;
  bool _cellular = false;

  /// Что не так со звуком прямо сейчас. Экран звонка говорит об этом словами:
  /// молчаливая тишина хуже любой подсказки.
  SoundTrouble soundTrouble = SoundTrouble.none;
  int _deaf = 0;
  int _mute = 0;
  bool _micKicked = false;
  final _undeciphered = <String>{};
  StreamSubscription<Object?>? _netWatch;

  /// Кто включил звук разговора на iPhone: система или мы сами.
  String _soundNote = '';

  /// Путь звука iPhone в миг, когда звук пропал. Только для отчёта.
  String? _routeAtTrouble;
  Future<void> Function(String why)? _takeSound;

  /// Групповые звонки, которые идут без нас: к ним можно присоединиться.
  final _ongoing = <String, ActiveCall>{};

  /// Какой вызов звонил, когда пришёл другой групповой.
  final _arrivedDuring = <String, String>{};

  /// Кто звонил, пока шёл разговор: плашку в это время легко не заметить.
  final _missed = <String>{};
  final _names = <String, String>{};

  /// Как назвались те, с кем в групповом звонке нет общего чата.
  final _called = <String, String>{};
  final _player = AudioPlayer();
  Timer? _ringTimer;
  Timer? _lostTimer;
  Timer? _buzz;
  lk.EventsListener<lk.RoomEvent>? _listener;

  /// Каждая перемена звонка доходит и до системы, не только до экрана.
  @override
  void notifyListeners() {
    super.notifyListeners();
    final call = current;
    Net.inCall.value = call != null && call.phase != CallPhase.incoming;
    if (call == null || call.phase == CallPhase.incoming) {
      unawaited(CallService.stop());
      return;
    }
    unawaited(
      CallService.update(
        id: call.id,
        name: call.title,
        // Камеру могли включить и посреди обычного разговора, а разрешение на
        // неё дать уже в ходе видеозвонка: служба узнаёт об этом сразу.
        video: call.media?.localParticipant?.isCameraEnabled() ?? false,
        atEar: !call.speaker,
      ),
    );
  }

  /// Вызов, на который ответили на экране блокировки раньше, чем из чата
  /// пришёл его ключ.
  String? _answeredEarly;
  final _woken = <String, Timer>{};

  /// iPhone уже показывает системный экран вызова. Если сам вызов из чата
  /// так и не придёт, экран надо убрать.
  void woken(String id) {
    // На звонок могли уже ответить со второго своего телефона.
    final again = _elsewhere.containsKey(id);
    if (_ended.contains(id) || _dismissed.contains(id) && !again) {
      unawaited(Phone.instance.ended(id));
      return;
    }
    if (current?.id == id) return;
    // Звонок из группы пришёл посреди другого разговора: войти в него можно
    // из чата, а второй вызов поверх разговора только мешает.
    if (current != null && _ongoing.values.any((c) => c.id == id)) {
      unawaited(Phone.instance.ended(id));
      return;
    }
    _woken[id]?.cancel();
    // Отказался раньше или ответил на другом телефоне, а теперь зовут снова:
    // новый вызов приходит следом. Если он старый, экран скоро уберётся.
    _woken[id] = Timer(again ? const Duration(seconds: 8) : ringTime, () {
      _woken.remove(id);
      if (current?.id != id) unawaited(Phone.instance.ended(id));
    });
    unawaited(catchUp());
  }

  /// После сна телефона прежний запрос новостей висит на мёртвом соединении
  /// до сорока секунд. Вызов столько не ждёт, поэтому спрашиваем заново.
  Future<void> catchUp() async {
    try {
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        final stop = _client.abortSync();
        // База ещё пишет прежнюю порцию: когда закончит, опрос встал бы
        // совсем. Поэтому запускаем его ещё раз после остановки.
        var late = false;
        unawaited(
          stop
              .then((_) {
                if (late) _client.backgroundSync = true;
              })
              .catchError((Object _) {}),
        );
        await stop.timeout(
          const Duration(seconds: 3),
          onTimeout: () => late = true,
        );
      }
    } catch (e) {
      Logs().w('Прежний запрос не остановился', e);
    }
    _client.backgroundSync = true;
  }

  Future<void> answerFromSystem(String id) async {
    final call = current;
    if (call?.id != id) {
      final waiting = _ongoing.values.where((c) => c.id == id).firstOrNull;
      if (waiting != null) {
        if (call != null) await hangUp();
        return joinOngoing(waiting.room);
      }
      _answeredEarly = id;
      // Человек уже ответил и слышит тишину: долго так держать его нельзя.
      _woken[id]?.cancel();
      _woken[id] = Timer(const Duration(seconds: 15), () {
        _woken.remove(id);
        if (current?.id == id) return;
        if (_answeredEarly == id) _answeredEarly = null;
        notice.value = 'Не удалось соединиться. Перезвоните';
        unawaited(Phone.instance.ended(id));
      });
      return;
    }
    if (call!.phase == CallPhase.incoming) await accept();
  }

  Future<void> endFromSystem(String id) async {
    if (_answeredEarly == id) _answeredEarly = null;
    final call = current;
    if (call?.id != id) {
      if (_ended.add(id)) _refusedEarly.add(id);
      return;
    }
    call!.phase == CallPhase.incoming ? await decline() : await hangUp();
  }

  Future<void> muteFromSystem(String id, bool muted) async {
    if (current?.id != id) return;
    final before = _muted;
    _muted = muted;
    try {
      await current?.media?.localParticipant?.setMicrophoneEnabled(!muted);
    } catch (e, s) {
      Logs().w('Микрофон с системного экрана не переключился', e, s);
      _muted = before;
    }
    notifyListeners();
  }

  void listen() {
    _client.onTimelineEvent.stream.listen(_onEvent);
    _client.onDecryptedTimelineEvent.stream.listen(_onEvent);
    // Приложение могли закрыть посреди чужого группового разговора: о нём
    // помнит только переписка.
    unawaited(_client.onSync.stream.first.then((_) => _recall()));
    _session.guard.addListener(_onGuard);
    Phone.instance.hot.addListener(_onHeat);
  }

  /// Находит в группах звонки, которые начались до запуска и ещё идут: без
  /// этого кнопки «Войти» нет, а «Позвонить» начинает второй разговор.
  /// Группы, где звонок пришёл раньше ответа на вопрос о составе.
  final _askedFirst = <String>{};
  Timer? _askedTimer;

  void _onGuard() {
    if (_askedFirst.isEmpty || _askedTimer != null) return;
    _askedTimer = Timer(const Duration(seconds: 1), () {
      _askedTimer = null;
      final ready = {
        for (final room in _client.rooms)
          if (_askedFirst.contains(room.id) &&
              (_session.guard.of(room)?.ok ?? false))
            room.id,
      };
      if (ready.isEmpty) return;
      _askedFirst.removeAll(ready);
      unawaited(_recall(only: ready));
    });
  }

  /// [only]: только эти группы, и вызов может быть совсем свежим.
  Future<void> _recall({Set<String>? only}) async {
    for (final room in _client.rooms.toList()) {
      if (only != null && !only.contains(room.id)) continue;
      if (room.membership != Membership.join) continue;
      final last = room.lastEvent?.originServerTs;
      if (last == null ||
          Net.now().difference(last) > const Duration(hours: 3)) {
        continue;
      }
      try {
        final timeline = await room.getTimeline(limit: 40);
        final events = timeline.events.toList();
        timeline.cancelSubscriptions();
        final ended = {
          for (final e in events)
            if ((e.type == CallEvents.end && e.content['goes_on'] != true) ||
                (e.type == CallEvents.move && e.content['over'] == true))
              e.content.tryGet<String>('call_id'),
        };
        // Лента идёт от новых к старым: нужен самый свежий вызов.
        for (final e in events) {
          if (e.type != CallEvents.start) continue;
          final id = e.content.tryGet<String>('call_id');
          if (id == null || ended.contains(id)) break;
          // Личный звонок без общей комнаты уже закончился.
          if (room.personal && e.content['hall'] == null) break;
          if (only == null &&
              Net.now().difference(e.originServerTs) <= ringTime) {
            break;
          }
          if (current == null && _ongoing[room.id] == null) {
            _dismissed.remove(id);
            await _onStart(e, id);
          }
          break;
        }
      } catch (e) {
        Logs().w('Идущий звонок в группе не найден', e);
      }
    }
  }

  /// Когда пометку «идёт звонок» увидели впервые. Последний участник мог
  /// закрыть приложение, не попрощавшись: вечной пометка быть не должна.
  final _ongoingSince = <String, DateTime>{};
  static const _ongoingLife = Duration(hours: 3);

  /// Звонок, который сейчас идёт в этой группе.
  ActiveCall? ongoingIn(Room room) {
    if (current != null) return null;
    final call = _ongoing[room.id];
    if (call == null) return null;
    final since = _ongoingSince.putIfAbsent(call.id, DateTime.now);
    if (DateTime.now().difference(since) > _ongoingLife) {
      _ongoing.remove(room.id);
      _ongoingSince.remove(call.id);
      return null;
    }
    return call;
  }

  Future<void> joinOngoing(Room room) async {
    final call = ongoingIn(room);
    if (call == null) return;
    _ongoing.remove(room.id);
    final joining = current = ActiveCall(
      id: call.id,
      room: room,
      key: call.key,
      video: call.video,
      outgoing: false,
      callerName: call.callerName,
      callerId: call.callerId,
      phase: CallPhase.incoming,
      hall: call.hall,
      guests: call.guests,
      created: call.created,
    );
    joining
      ..closed = call.closed
      ..came.addAll(call.came)
      ..refused.addAll(call.refused)
      // Уходя, мы погасили вызов у всех, кто не успел ответить.
      ..silent.addAll({...call.silent, ...call.pending})
      ..told.addAll(call.told);
    unawaited(Phone.instance.outgoing(joining));
    // Все уже разговаривают: показывать себя сразу человек не просил.
    await accept(camera: false);
  }

  /// Имя собеседника по его обозначению на сервере звонков.
  String nameOf(lk.Participant participant) {
    final userId = _names[participant.identity];
    final room = current?.room;
    if (userId == null || room == null) return 'Подключается';
    if (current?.hall != null) {
      return Prefs.instance.nicknames[userId] ??
          switch (_session.chatWith(userId)) {
            final chat? => roomTitle(chat),
            _ => null,
          } ??
          _called[userId] ??
          UserId(userId).localpart;
    }
    return room.unsafeGetUserFromMemoryOrFallback(UserId(userId)).shown;
  }

  /// Заголовок экрана звонка: в групповом разговоре те, кто сейчас в нём.
  String heading(ActiveCall call) {
    final here = call.media?.remoteParticipants.values.toList() ?? const [];
    if (call.hall == null || here.isEmpty) return call.title;
    if (here.length > 2) return 'Групповой звонок';
    return here.map(nameOf).join(', ');
  }

  String? idOf(lk.Participant participant) => _names[participant.identity];

  /// Кто это в чате: нужен, чтобы показать его фото.
  Uri? photoOf(lk.Participant participant) {
    final userId = _names[participant.identity];
    if (userId == null) return null;
    if (current?.hall != null) return _session.chatWith(userId)?.avatar;
    return current?.room
        .unsafeGetUserFromMemoryOrFallback(UserId(userId))
        .avatarUrl;
  }

  /// [guests]: личные чаты всех, кого зовут в групповой звонок без общего
  /// чата. Телефон зазвонит только у них.
  Future<void> startWith(List<Room> guests, {required bool video}) =>
      guests.length == 1
      ? start(guests.single, video: video)
      : start(guests.first, video: video, guests: guests);

  Future<void> start(
    Room room, {
    required bool video,
    List<Room>? guests,
  }) async {
    if (current != null) return;
    // Звонок человеку остаётся звонком ему, даже если через этот же чат
    // раньше звали в групповой разговор.
    final going = guests == null ? ongoingIn(room) : null;
    if (going != null && !(going.hall != null && room.personal)) {
      return joinOngoing(room);
    }
    unawaited(VoicePlayer.instance.stop());
    final random = Random.secure();
    final key = base64Encode(List.generate(32, (_) => random.nextInt(256)));
    final call = ActiveCall(
      id: _client.generateUniqueTransactionId(),
      room: room,
      key: key,
      video: video,
      outgoing: true,
      callerName: '',
      callerId: _client.userID,
      phase: CallPhase.connecting,
      guests: guests,
    );
    current = call;
    notifyListeners();
    try {
      // Ключ звонка уходит в чат, поэтому правила те же, что для сообщений.
      // Знакомый чат сервера не ждёт: ключ и так получат только свои.
      if (guests != null) {
        final shut = [
          for (final guest in guests)
            if (!await _trusted(guest)) guest,
        ];
        if (current != call) return;
        call.guests.removeWhere(shut.contains);
        if (shut.isNotEmpty) {
          showBanner(
            'Не позвали: ${shut.map(roomTitle).join(', ')}. Сначала ответьте '
            'на вопрос внизу чата',
          );
        }
        if (call.guests.isEmpty) {
          return await _close(
            'Звонок не начался. Сначала ответьте на вопрос в чате: '
            '${shut.map(roomTitle).join(', ')}',
          );
        }
        call.hall = await _session.openHall();
        if (current != call) {
          return unawaited(_session.leaveHall(call.hall!));
        }
      } else if (!await _trusted(room)) {
        if (current != call) return;
        return await _close('Сначала ответьте на вопрос внизу чата');
      }
      if (current != call) return;
      unawaited(Phone.instance.outgoing(call));
      await _connectTwice(call);
      if (current != call) return;
      call.announced = true;
      if (guests != null) {
        final rung = await Future.wait([
          for (final guest in call.guests) _ringIn(call, guest),
        ]);
        if (current != call) return;
        if (!rung.contains(true)) throw Exception('вызов не ушёл');
        _tellUnreached(call.guests, rung);
      } else if (!await _ringIn(call, room)) {
        throw Exception('вызов не ушёл');
      }
      if (current != call) return;
      _dialing(call);
      notifyListeners();
    } catch (e, s) {
      Logs().e('Звонок не начался', e, s);
      if (current == call) {
        if (call.hall != null) {
          _endParty(call, alone: true);
        } else if (call.announced) {
          unawaited(_sendEnd(call, 'missed'));
        }
        await _close(_explain(e));
      }
    }
  }

  Future<bool> _trusted(Room room) async =>
      _session.guard.ready(room) ||
      (await _session.guard
              .check(room, opened: true)
              .timeout(const Duration(seconds: 20)))
          .ok;

  /// Гудки идут с первого ушедшего вызова: медленный чат одного гостя не
  /// держит в тишине всех.
  void _dialing(ActiveCall call) {
    if (current != call || call.phase != CallPhase.connecting) return;
    call.phase = CallPhase.ringing;
    unawaited(_play('dial'));
    _ringTimer = Timer(ringTime, () {
      if (call.phase == CallPhase.ringing) hangUp(reason: 'missed');
    });
    notifyListeners();
  }

  /// Зовёт в звонок через этот чат. Обычно чат один, в групповом звонке без
  /// общего чата у каждого гостя свой.
  Future<bool> _ringIn(ActiveCall call, Room room) async {
    call.pending.add(room.id);
    call.refused.remove(room.id);
    call.silent.remove(room.id);
    call.told.remove(room.id);
    call._asking.remove(room.id)?.cancel();
    Object? sent;
    try {
      final sending = room.sendEvent({
        'call_id': call.id,
        'key': call.key,
        'video': call.video,
        'hall': ?call.hall,
        'body': call.video ? 'Видеозвонок' : 'Звонок',
        ...CallEvents.mark,
      }, type: CallEvents.start);
      sent = await (call.hall == null
          ? sending
          : sending.timeout(const Duration(seconds: 15)));
    } catch (e) {
      if (call.hall == null) rethrow;
      Logs().w('Гостя не позвали', e);
    }
    // Библиотека не бросает ошибку, а молча возвращает пустой ответ.
    if (sent == null) {
      call.pending.remove(room.id);
      return false;
    }
    if (current == call) unawaited(Phone.instance.ring(call, room));
    if (call.outgoing) _dialing(call);
    if (call.hall != null) {
      // Его телефон к этому времени замолчит: можно позвать ещё раз.
      call._asking[room.id] = Timer(ringTime, () {
        call._asking.remove(room.id);
        if (!call.pending.remove(room.id)) return;
        call.silent.add(room.id);
        if (current != call) return;
        if (call.talkingSince != null) {
          showBanner('${roomTitle(room)}: не отвечает');
          // О пропущенном он узнаёт сразу, а не когда все наговорятся.
          _tellGuest(call, room, 'missed', goesOn: true);
        }
        super.notifyListeners();
      });
    }
    return true;
  }

  /// Кому вызов не ушёл, у того телефон не зазвонит: об этом надо сказать.
  void _tellUnreached(List<Room> rooms, List<bool> rung) {
    final missed = [
      for (final (i, room) in rooms.indexed)
        if (!rung[i]) roomTitle(room),
    ];
    if (missed.isNotEmpty) {
      showBanner('Вызов не дошёл: ${missed.join(', ')}. Позовите ещё раз');
    }
  }

  /// Зовёт ещё людей в идущий разговор. Разговор вдвоём для этого переходит
  /// в общую комнату: пропуск в личную чужому сервер не выдаст.
  Future<void> invite(List<Room> more) async {
    final call = current;
    if (call == null || !canInvite || more.isEmpty) return;
    _inviting = true;
    super.notifyListeners();
    try {
      final welcome = <Room>[];
      for (final room in more) {
        if (await _trusted(room)) {
          welcome.add(room);
        } else {
          showBanner('${roomTitle(room)}: сначала ответьте на вопрос в чате');
        }
      }
      if (current != call || welcome.isEmpty) return;
      if (call.hall == null) {
        final hall = await _session.openHall();
        // Прежний ключ открывает весь разговор вдвоём. Гостю он не нужен.
        final random = Random.secure();
        final key = base64Encode(List.generate(32, (_) => random.nextInt(256)));
        final sent = current != call
            ? null
            : await call.room.sendEvent({
                'call_id': call.id,
                'hall': hall,
                'key': key,
                ...CallEvents.mark,
              }, type: CallEvents.move);
        if (sent == null || current != call) {
          unawaited(_session.leaveHall(hall));
          if (current == call) throw Exception('переход не ушёл');
          return;
        }
        call.guests.add(call.room);
        call.came.add(call.room.id);
        await _moveTo(call, hall, key);
        if (current != call) return;
        // Гость попал бы не туда и получил бы ключ разговора вдвоём.
        if (call.hall == null) throw Exception('переход не вышел');
      }
      for (final room in welcome) {
        if (!call.guests.contains(room)) call.guests.add(room);
      }
      final rung = await Future.wait([
        for (final room in welcome) _ringIn(call, room),
      ]);
      if (current != call) return;
      _tellUnreached(welcome, rung);
    } catch (e, s) {
      Logs().w('Позвать в разговор не вышло', e, s);
      if (current == call) {
        showBanner('Не получилось позвать. Проверьте интернет');
      }
    } finally {
      _inviting = false;
      super.notifyListeners();
    }
  }

  bool _inviting = false;
  bool get inviting => _inviting;

  /// В звонок группового чата зовут через сам чат: там телефон уже зазвонил
  /// у всех.
  bool get canInvite {
    final call = current;
    return call != null &&
        !_inviting &&
        !_moving &&
        call.phase == CallPhase.talking &&
        (call.hall != null || call.room.personal);
  }

  /// Кто сейчас в разговоре или кого уже зовём.
  Set<String> get present => {
    for (final p
        in current?.media?.remoteParticipants.values ??
            const <lk.RemoteParticipant>[])
      ?_names[p.identity],
    if (current case final call?) ...[
      if (call.hall == null || call.moving) ?call.room.peer,
      for (final room in call.guests)
        if (call.pending.contains(room.id)) ?room.peer,
    ],
  };

  /// Кто уже вошёл в разговор.
  Set<String> get presentPeers => {
    for (final p
        in current?.media?.remoteParticipants.values ??
            const <lk.RemoteParticipant>[])
      ?_names[p.identity],
  };

  /// Идёт переход в общую комнату: пустой экран не значит, что все вышли.
  bool _moving = false;
  bool get moving => _moving;

  Future<void> _moveTo(ActiveCall call, String hall, String key) async {
    if (call.hall != null || _moving) return;
    _moving = true;
    super.notifyListeners();
    try {
      // Пока вход в общую комнату не удался, прежний разговор не рвём.
      final until = DateTime.now().add(moveTime - const Duration(seconds: 5));
      while (true) {
        try {
          await _session.enterHall(hall);
          break;
        } catch (_) {
          if (current != call) return;
          if (DateTime.now().isAfter(until)) rethrow;
          await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
      if (current != call) return;
      final media = call.media;
      final camera = media?.localParticipant?.isCameraEnabled() ?? false;
      call
        ..hall = hall
        ..key = key
        ..movedAt = DateTime.now();
      _lostTimer?.cancel();
      showBanner('К разговору присоединяется ещё один человек');
      _soundWatch?.call();
      _soundWatch = null;
      call.media = null;
      _names.clear();
      await _leave(media).catchError((Object _) {});
      if (current != call) return;
      await _connectTwice(call, camera: false);
      if (current != call) return;
      if (camera) await _camera(call);
      _moving = false;
      // Второй ещё в пути: срок ожидания тот же, что при обрыве связи.
      if (call.media?.remoteParticipants.isEmpty ?? true) _onSomeoneLeft(call);
    } catch (e, s) {
      Logs().w('Переход в общий разговор не вышел', e, s);
      _moving = false;
      // До разрыва дело не дошло: прежний разговор ещё жив. Собеседник мог
      // уже перейти, тогда здесь больше никого и начинается срок ожидания.
      if (call.hall == null) {
        if (call.media?.remoteParticipants.isEmpty ?? true) {
          _onSomeoneLeft(call);
        }
        return;
      }
      if (current == call) await _lost(call);
    } finally {
      _moving = false;
    }
  }

  Future<void> _onMove(Event event, String callId) async {
    final call = current;
    // Позвавший вышел раньше, а теперь разговор закончили и остальные.
    if (event.content['over'] == true) {
      try {
        if (!await _session.guard.isFromOwner(event)) return;
      } catch (_) {
        return;
      }
      if (current?.id == callId) return;
      _ended.add(callId);
      // Последний мог прийти не из того чата, под которым звонок записан.
      final over = _ongoing.values.where((c) => c.id == callId).toList();
      _ongoing.removeWhere((_, c) => c.id == callId);
      // Гости знают только того, кто их собрал: остальным скажет он.
      for (final room in {for (final c in over) ...c.guests}) {
        if (room.id != event.room.id) _tellOver(over.first, room);
      }
      if (over.isNotEmpty) super.notifyListeners();
      return;
    }
    final hall = event.content.tryGet<String>('hall');
    final key = event.content.tryGet<String>('key');
    if (call == null ||
        hall == null ||
        key == null ||
        call.id != callId ||
        call.hall != null ||
        event.senderId == _client.userID ||
        !call.room.personal ||
        call.room.id != event.room.id) {
      return;
    }
    try {
      if (await _session.guard.origin(event) != Origin.genuine) return;
    } catch (_) {
      return;
    }
    if (current == call) await _moveTo(call, hall, key);
  }

  /// Гость отказался. Когда отказались все, ждать больше некого.
  void _refusedBy(ActiveCall call, Room room) {
    // Мог нажать «Ответить» и передумать, пока соединялся.
    final left =
        call.came.contains(room.id) &&
        !(call.media?.remoteParticipants.values.any(
              (p) => _names[p.identity] == room.peer,
            ) ??
            false);
    if (!call.pending.remove(room.id) && !left) return;
    call._asking.remove(room.id)?.cancel();
    call.came.remove(room.id);
    call.joining.remove(room.id);
    if (call.came.isEmpty) call.answered = false;
    call.refused.add(room.id);
    showBanner('${roomTitle(room)}: не может говорить');
    if (call.pending.isEmpty &&
        call.talkingSince == null &&
        // Кто-то уже нажал «Ответить» и соединяется.
        !call.answered &&
        (call.media?.remoteParticipants.isEmpty ?? true)) {
      unawaited(hangUp().then((_) => notice.value = 'Никто не смог ответить'));
    }
  }

  void _cameBy(ActiveCall call, Room room) {
    call.pending.remove(room.id);
    call._asking.remove(room.id)?.cancel();
    call.silent.remove(room.id);
    // Сначала отказался или проспал, а потом вошёл: итог у него общий со всеми.
    call.refused.remove(room.id);
    call.told.remove(room.id);
    call.came.add(room.id);
    if (presentPeers.contains(room.peer) || !call.joining.add(room.id)) return;
    Timer(const Duration(seconds: 20), () {
      if (call.joining.remove(room.id) && current == call) {
        super.notifyListeners();
      }
    });
  }

  /// Сеть в момент звонка часто только поднимается: телефон проснулся или
  /// перешёл с Wi-Fi на мобильную. Одна неудача ещё не повод сдаваться.
  Future<void> _connectTwice(ActiveCall call, {bool camera = true}) async {
    try {
      await _connect(call, camera: camera);
    } catch (e) {
      final denied = RegExp('permission|notallowed', caseSensitive: false);
      if (current != call || e is UserError || denied.hasMatch('$e')) rethrow;
      Logs().w('Вторая попытка войти в звонок', e);
      final media = call.media;
      call.media = null;
      _soundWatch?.call();
      _soundWatch = null;
      await _leave(media).catchError((Object _) {});
      await Future<void>.delayed(const Duration(seconds: 1));
      if (current != call) return;
      await _connect(call, camera: camera);
    }
  }

  /// [camera]: на видеозвонок можно ответить, не показывая себя.
  Future<void> accept({bool camera = true}) async {
    final call = current;
    if (call == null || call.phase != CallPhase.incoming) return;
    _ringTimer?.cancel();
    unawaited(_silence());
    unawaited(Phone.instance.answered(call));
    unawaited(VoicePlayer.instance.stop());
    call.phase = CallPhase.connecting;
    notifyListeners();
    try {
      // Человек ответил сам, теперь собеседник может читать этот чат.
      final checked = _session.guard.check(call.room, opened: true)..ignore();
      // Звонящий узнаёт об ответе сразу, а не после соединения: иначе его
      // срок ожидания мог выйти, пока здесь ещё соединяются.
      var told = false;
      void tell() {
        if (told || current != call) return;
        told = true;
        unawaited(
          call.room
              .sendEvent({
                'call_id': call.id,
                ...CallEvents.mark,
              }, type: CallEvents.join)
              .catchError((Object e) {
                Logs().w('Ответ на звонок не ушёл', e);
                return null;
              }),
        );
      }

      unawaited(
        checked.then((c) {
          if (c.ok) tell();
        }),
      );
      await _connectTwice(call, camera: camera);
      if (current != call) return;
      if (!(await checked.timeout(const Duration(seconds: 20))).ok) {
        throw const UserError('Сначала ответьте на вопрос внизу чата');
      }
      if (current != call) return;
      tell();
      if (call.phase == CallPhase.connecting) {
        // Звонивший мог уже уйти. Одного в пустом звонке не оставляем.
        final group = call.group;
        _ringTimer = Timer(group ? const Duration(seconds: 8) : lostTime, () {
          if (current != call || call.phase != CallPhase.connecting) return;
          if (group) {
            final here =
                call.media?.connectionState == lk.ConnectionState.connected;
            final old = DateTime.now().difference(call.created) > ringTime;
            if (here && old) {
              // Все вышли, не попрощавшись. Без этого «Идёт звонок» висел
              // бы у всей семьи часами и вёл в пустую комнату.
              _ended.add(call.id);
              unawaited(
                _sendEnd(call, 'ended').catchError((Object e) {
                  Logs().w('Конец звонка не отправился', e);
                  return null;
                }),
              );
            } else {
              // Вызов свежий или подвела своя сеть: войти можно ещё раз.
              _ongoing[call.room.id] = call;
            }
          }
          unawaited(_close('Звонок уже закончился'));
        });
      }
    } catch (e, s) {
      Logs().e('Не удалось ответить', e, s);
      if (current == call) {
        if (call.group) {
          _ongoing[call.room.id] = call;
        } else {
          // Звонящий иначе слушал бы гудки до самого отбоя.
          unawaited(
            _sendEnd(call, 'failed').catchError((Object e) {
              Logs().w('Отказ не ушёл', e);
              return null;
            }),
          );
        }
        await _close(_explain(e));
      }
    }
  }

  /// Отклоняет входящий. В группе звонок продолжается у остальных.
  Future<void> decline() async {
    final call = current;
    if (call == null) return;
    if (!call.group) {
      _ended.add(call.id);
      unawaited(_refuse(call));
    } else {
      _ongoing[call.room.id] = call;
      unawaited(
        call.room.sendEvent({
          'call_id': call.id,
          ...CallEvents.mark,
        }, type: CallEvents.decline),
      );
    }
    await _close(null);
  }

  /// Отказал сам человек, значит звонящий может узнать об этом. Без отметки о
  /// доверии он не расшифровал бы ответ и слушал бы гудки.
  Future<void> _refuse(ActiveCall call) async {
    try {
      await _session.guard
          .check(call.room, opened: true)
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      Logs().w('Ключи перед отказом не проверились', e);
    }
    await _sendEnd(call, 'declined');
  }

  /// Звук в разговоре вдвоём не чинится на ходу: помогает новый звонок.
  /// Одной кнопкой, чтобы человеку не искать, куда нажимать.
  Future<void> redial() async {
    final call = current;
    if (call == null || call.group) return;
    final room = call.room;
    final video = call.video;
    Logs().w('Перезвон из-за звука');
    // Между старым и новым звонком экран звонка закрыт. Без знака человек
    // решит, что разговор просто оборвался.
    notice.value = 'Перезваниваем…';
    try {
      await hangUp();
      // Закрытие звонка стёрло знак с его экрана: показываем уже в чате.
      notice.value = 'Перезваниваем…';
      // Собеседнику нужно мгновение, чтобы его экран звонка закрылся.
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (current != null) return;
      await start(room, video: video);
    } catch (e, s) {
      Logs().e('Перезвон не начался', e, s);
      notice.value = 'Не получилось перезвонить. Позвоните ещё раз сами.';
    }
  }

  Future<void> hangUp({String reason = 'ended'}) async {
    final call = current;
    if (call == null) return;
    final alone = call.media?.remoteParticipants.isEmpty ?? true;
    final talked = call.talkingSince != null;
    final seconds = talked
        ? DateTime.now().difference(call.talkingSince!).inSeconds
        : 0;
    // Группу закрывает последний, кто в ней говорил, или тот, кто звал и не
    // дождался. Ответивший, но ещё не соединившийся, просто уходит.
    final last = alone && (talked || call.outgoing);
    if (call.hall != null) {
      _endParty(call, alone: alone, seconds: seconds);
    } else if (call.announced && (!call.group || last)) {
      _ended.add(call.id);
      // Не ждём разъединения: у собеседника вызов должен смолкнуть сразу.
      unawaited(
        _sendEnd(
          call,
          // Собеседник уже ответил и соединялся: для него это не
          // пропущенный звонок, а несостоявшийся.
          !talked && call.outgoing && !call.answered ? 'missed' : reason,
          seconds: seconds,
        ).catchError((Object e) {
          Logs().w('Конец звонка не отправился', e);
        }),
      );
    } else if (call.group && (!alone || !talked && !call.outgoing)) {
      // Передумал входить ещё до соединения: звонок у остальных идёт, и
      // кнопка «Войти» должна остаться.
      _ongoing[call.room.id] = call;
    }
    await _close(switch (reason) {
      'missed' => 'Не отвечает',
      'failed' => 'Не получилось соединиться. Позвоните ещё раз',
      _ => null,
    });
  }

  /// Свой конец получает каждый, кого мы звали: у кого ещё звонит, смолкнет,
  /// у остальных разговор продолжится без нас.
  void _endParty(ActiveCall call, {required bool alone, int seconds = 0}) {
    final talked = call.talkingSince != null;
    // Входил в чужой или уже идущий разговор и не дошёл: остальные говорят,
    // закрывать его нельзя, а вернуться можно.
    if (!talked && !call.outgoing) {
      _ongoing[call.room.id] = call;
      // Вернувшегося хозяина ждать некому, а позвавший ждёт гостя.
      if (call.guests.isEmpty) {
        unawaited(
          call.room
              .sendEvent({
                'call_id': call.id,
                ...CallEvents.mark,
              }, type: CallEvents.decline)
              .catchError((Object e) {
                Logs().w('Отказ не отправился', e);
                return null;
              }),
        );
      }
      return;
    }
    if (call.announced) {
      for (final room in call.guests) {
        if (call.told.contains(room.id)) {
          if (alone) _tellOver(call, room);
          continue;
        }
        // Отказавшемуся «Пропущенный звонок» не нужен, а тому, кто не
        // услышал, нужен, даже если остальные поговорили.
        _tellGuest(
          call,
          room,
          call.refused.contains(room.id)
              ? 'declined'
              : call.came.contains(room.id)
              ? 'ended'
              : 'missed',
          seconds: seconds,
          goesOn: !alone,
        );
      }
    }
    if (!alone) {
      // Остальные ещё говорят: вернуться может и тот, кто их собрал.
      _ongoing[call.room.id] = call;
    } else if (call.guests.contains(call.room)) {
      _ended.add(call.id);
    } else if (talked) {
      // Последний гасит свет: позвавший ушёл, не попрощавшись.
      _ended.add(call.id);
      call.closed
          ? _tellOver(call, call.room)
          : _tellGuest(call, call.room, 'ended', seconds: seconds);
    }
  }

  void _tellGuest(
    ActiveCall call,
    Room room,
    String reason, {
    int seconds = 0,
    bool goesOn = false,
  }) {
    call.told.add(room.id);
    unawaited(
      _sendEnd(
        call,
        reason,
        seconds: seconds,
        room: room,
        goesOn: goesOn,
      ).catchError((Object e) => Logs().w('Конец звонка не отправился', e)),
    );
  }

  /// Итог в чате уже есть, осталось погасить «Идёт звонок».
  void _tellOver(ActiveCall call, Room room) => unawaited(
    room
        .sendEvent({
          'call_id': call.id,
          'over': true,
          ...CallEvents.mark,
        }, type: CallEvents.move)
        .catchError((Object e) {
          Logs().w('Конец разговора не отправился', e);
          return null;
        }),
  );

  /// Связь пропала совсем. Собеседник должен узнать, что разговор окончен, а
  /// в группу можно вернуться.
  Future<void> _lost(ActiveCall call) async {
    if (current != call) return;
    if (call.group) {
      _ongoing[call.room.id] = call;
      return _close('Связь прервалась. Можно присоединиться снова');
    }
    final talked = call.talkingSince;
    if (call.announced) {
      _ended.add(call.id);
      unawaited(
        _sendEnd(
          call,
          talked != null
              ? 'ended'
              : call.outgoing && !call.answered
              ? 'missed'
              : 'failed',
          seconds: talked == null
              ? 0
              : DateTime.now().difference(talked).inSeconds,
        ).catchError((Object e) => Logs().w('Конец звонка не отправился', e)),
      );
    }
    await _close('Связь прервалась');
  }

  Future<void> _sendEnd(
    ActiveCall call,
    String reason, {
    int seconds = 0,
    Room? room,
    bool goesOn = false,
  }) => (room ?? call.room).sendEvent({
    'call_id': call.id,
    if (goesOn) 'goes_on': true,
    'reason': reason,
    'seconds': seconds,
    'video': call.video,
    'caller': ?call.callerId,
    if (call.hall != null) 'group': true,
    'body': 'Звонок завершён',
    // О пропущенном звонке уведомить нужно, об остальных нет.
    ...reason == 'missed' ? CallEvents.missedMark : CallEvents.mark,
  }, type: CallEvents.end);

  void _onEvent(Event event) {
    final callId = event.content.tryGet<String>('call_id');
    if (callId == null) return;
    final call = current;
    switch (event.type) {
      case CallEvents.start:
        unawaited(_onStart(event, callId));
      case CallEvents.join || CallEvents.decline:
        if (call != null &&
            call.id == callId &&
            call.hall != null &&
            event.senderId != _client.userID) {
          event.type == CallEvents.decline
              ? _refusedBy(call, event.room)
              : _cameBy(call, event.room);
        }
        // Вызов может дойти до этого телефона позже собственного ответа.
        if (event.senderId == _client.userID) {
          _elsewhere[callId] = event.originServerTs;
        }
        // Ответил или отказался с другого своего телефона: здесь не звоним.
        if (event.senderId == _client.userID &&
            call?.id == callId &&
            call?.phase == CallPhase.incoming) {
          if (call!.group) _ongoing[call.room.id] = call;
          unawaited(_close(null));
        }
        // На том конце нажали «Ответить»: срок ожидания больше не идёт,
        // остаётся срок на само соединение.
        if (event.type == CallEvents.join &&
            event.senderId != _client.userID &&
            call != null &&
            call.id == callId &&
            call.outgoing &&
            call.phase == CallPhase.ringing &&
            !call.answered &&
            (call.group || event.senderId == call.room.peer)) {
          call.answered = true;
          unawaited(_silence());
          _ringTimer?.cancel();
          // В группе за это время может ответить и кто-то ещё.
          const connect = Duration(seconds: 30);
          final left = ringTime - DateTime.now().difference(call.created);
          _ringTimer = Timer(left > connect ? left : connect, () {
            if (current == call && call.phase == CallPhase.ringing) {
              hangUp(reason: 'failed');
            }
          });
          notifyListeners();
        }
      case CallEvents.end:
        unawaited(_onEnd(event, callId));
      case CallEvents.move:
        unawaited(_onMove(event, callId));
    }
  }

  Future<void> _onEnd(Event event, String callId) async {
    // Номер звонка знает и сервер, поэтому чужому «концу» верить нельзя.
    try {
      if (!event.status.isSynced && event.senderId == _client.userID) return;
      if (!await _session.guard.isFromOwner(event)) return;
    } catch (_) {
      return;
    }
    // «Отклонить» на втором телефоне собеседника не обрывает разговор,
    // который он уже ведёт с первого.
    if (current?.id == callId &&
        current?.talkingSince != null &&
        const {'declined', 'busy'}.contains(event.content['reason'])) {
      return;
    }
    // Вышел один, остальные говорят: сюда ещё можно войти или позвать снова.
    final goesOn = event.content['goes_on'] == true;
    if (goesOn && event.senderId == _client.userID) return;
    goesOn ? _elsewhere[callId] = event.originServerTs : _ended.add(callId);
    // Номер у группового звонка один на все вызовы: следом может прийти
    // новый, и его экран гасить нельзя.
    if (goesOn) {
      _dismissLater(callId);
    } else if (_woken.remove(callId) case final timer?) {
      timer.cancel();
      unawaited(Phone.instance.ended(callId));
    }
    if (!goesOn) {
      // Последний мог прийти не из того чата, под которым звонок записан, а
      // остальные гости знают только того, кто их собрал.
      final over = _ongoing.values.where((c) => c.id == callId).toList();
      if (over.isNotEmpty) {
        _ongoing.removeWhere((_, c) => c.id == callId);
        for (final room in {
          for (final c in over)
            if (c.hall != null) ...c.guests,
        }) {
          if (room.id != event.room.id) _tellOver(over.first, room);
        }
        notifyListeners();
      }
    }
    final call = current;
    if (call == null || call.id != callId) return;
    if (event.senderId == _client.userID && call.phase != CallPhase.incoming) {
      return;
    }
    if (call.hall != null) {
      call.closed = true;
      // Позвавший вышел, а мы ещё только входим: остальные могли остаться.
      if (call.phase != CallPhase.incoming) {
        _ended.remove(callId);
        return;
      }
      // Телефон смолкнет, но остальные говорят: войти ещё можно.
      if (goesOn) _ongoing[event.room.id] = call;
    }
    // В группе ещё говорят: чужой «конец» пришёл по ошибке связи.
    if (call.group && (call.media?.remoteParticipants.isNotEmpty ?? false)) {
      _ended.remove(callId);
      return;
    }
    await _close(switch (event.content['reason']) {
      'declined' => 'Звонок отклонён',
      'busy' => 'Сейчас разговаривает по другому звонку',
      'failed' => 'У собеседника не получилось соединиться. Позвоните ещё раз',
      _ => call.talkingSince == null ? null : 'Звонок завершён',
    });
    // Двое позвонили в группу разом: проигравший вызов погас, а второй уже
    // ждёт. Без этого телефон просто замолчал бы.
    final other = _ongoing[event.room.id];
    if (current == null &&
        call.phase == CallPhase.incoming &&
        other != null &&
        _arrivedDuring[other.id] == callId) {
      _ringFor(other);
    }
  }

  Future<void> _onStart(Event event, String callId) async {
    final key = event.content.tryGet<String>('key');
    if (key == null || event.senderId == _client.userID) return;
    final age = Net.now().difference(event.originServerTs);
    final late = age > ringTime;
    // Старый групповой звонок может ещё идти: звонить уже поздно, а войти нет.
    // Гостей без общего чата зовут через личные: разговор узнают по комнате.
    final shared = event.content['hall'] != null;
    if (late &&
        ((event.room.personal && !shared) || age > const Duration(hours: 3))) {
      return event.content['hall'] == null
          ? _dismiss(callId)
          : _dismissLater(callId);
    }
    final refused = _refusedEarly.remove(callId);
    if (_ended.contains(callId) && !refused) return _dismiss(callId);
    // Ключ звонка принимается только из зашифрованного сообщения, которое
    // отправлено с подтверждённого устройства человека из этого чата.
    try {
      final origin = await _session.guard.origin(event);
      if (origin != Origin.genuine) {
        _dismiss(callId);
        // Родной вошёл на новом телефоне, и его ключ ещё не подтвердили.
        if (origin == Origin.unsure && !late) {
          final name = event.senderFromMemoryOrFallback.shown;
          notice.value =
              '$name звонит с нового телефона. Ответьте на вопрос внизу чата';
        }
        return;
      }
      if (!(await _session.guard.check(event.room, opened: false)).ok) {
        _dismiss(callId);
        // После ответа на вопрос звонок найдётся снова: иначе человек
        // начал бы второй разговор рядом с первым.
        if (!event.room.personal) _askedFirst.add(event.room.id);
        if (late) return;
        final name = event.senderFromMemoryOrFallback.shown;
        notice.value =
            'Вам звонит $name. Сначала ответьте на вопрос внизу чата';
        return;
      }
    } catch (e) {
      Logs().w('Звонок не проверился', e);
      return _dismiss(callId);
    }
    if (_ended.contains(callId) && !refused) return _dismiss(callId);
    final call = ActiveCall(
      id: callId,
      room: event.room,
      key: key,
      video: event.content['video'] == true,
      outgoing: false,
      callerName: event.senderFromMemoryOrFallback.shown,
      callerId: event.senderId,
      phase: CallPhase.incoming,
      hall: event.content.tryGet<String>('hall'),
      created: DateTime.now().subtract(age.isNegative ? Duration.zero : age),
    );
    if (refused) {
      unawaited(
        !call.group
            ? _sendEnd(call, 'declined')
            : call.room.sendEvent({
                'call_id': callId,
                ...CallEvents.mark,
              }, type: CallEvents.decline),
      );
      if (call.group) {
        _ended.remove(callId);
        _ongoing[call.room.id] = call;
        notifyListeners();
      }
      return;
    }
    if (late) {
      _dismissLater(callId);
      // Конец мог прийти следом, в той же пачке.
      await Future<void>.delayed(const Duration(seconds: 2));
      if (_ended.contains(callId) || current?.id == callId) return;
      _ongoing[call.room.id] = call;
      return super.notifyListeners();
    }
    // Отказался, а потом позвали ещё раз: это новый вызов, он должен звонить.
    if (_elsewhere[callId] case final answered?
        when !event.originServerTs.isAfter(answered)) {
      if (call.group) {
        _ongoing[call.room.id] = call;
        super.notifyListeners();
      }
      return _dismiss(callId);
    }
    // Конец звонка может прийти в той же пачке, поэтому ждём её до конца.
    scheduleMicrotask(() {
      if (_ended.contains(callId)) return;
      if (_elsewhere[callId] case final gone?
          when !event.originServerTs.isAfter(gone)) {
        // Проспали и вызов, и его конец, а разговор ещё идёт.
        if (call.group && current?.id != callId) {
          _ongoing[call.room.id] = call;
          super.notifyListeners();
        }
        return;
      }
      final busy = current;
      busy == null ? _ringFor(call) : _whileBusy(busy, call);
    });
  }

  void _ringFor(ActiveCall call) {
    _ongoing.remove(call.room.id);
    unawaited(VoicePlayer.instance.stop());
    current = call;
    minimized = false;
    _woken.remove(call.id)?.cancel();
    _dismissed.remove(call.id);
    unawaited(Phone.instance.incoming(call));
    // На iPhone звонит и вибрирует сама система.
    // Android звонит сам: громкостью звонка и с настоящей вибрацией.
    if (!Phone.ios && !Phone.android) {
      unawaited(_play('ring'));
      _buzz?.cancel();
      _buzz = Timer.periodic(const Duration(milliseconds: 1500), (_) {
        unawaited(HapticFeedback.vibrate());
      });
    }
    _ringTimer = Timer(ringTime, () {
      if (current == call && call.phase == CallPhase.incoming) {
        if (call.group) _ongoing[call.room.id] = call;
        unawaited(_close(null));
      }
    });
    notifyListeners();
    if (_answeredEarly == call.id) {
      _answeredEarly = null;
      unawaited(accept());
    }
  }

  /// Системный экран вызова убирается, если самого вызова не будет.
  /// Вызовы, которые уже погашены: если iPhone разбудят ради такого, экран
  /// вызова надо убрать сразу, а не через полминуты.
  final _dismissed = <String>{};

  void _dismiss(String id) {
    _dismissed.add(id);
    if (_dismissed.length > 40) _dismissed.remove(_dismissed.first);
    _woken.remove(id)?.cancel();
    // Иначе следующий вызов с тем же номером ответил бы сам, без касания.
    if (_answeredEarly == id) _answeredEarly = null;
    if (current?.id != id) unawaited(Phone.instance.ended(id));
  }

  /// Новый вызов с тем же номером приходит следом, часто в той же пачке.
  void _dismissLater(String id) {
    if (!_woken.containsKey(id)) return;
    Timer(const Duration(seconds: 3), () {
      if (current?.id == id || !_woken.containsKey(id)) return;
      // Человек уже нажал «Ответить», а разговор идёт: вводим его туда.
      final going = _ongoing.values.where((c) => c.id == id).firstOrNull;
      if (_answeredEarly == id && going != null) {
        _woken.remove(id)?.cancel();
        _answeredEarly = null;
        unawaited(joinOngoing(going.room));
        return;
      }
      _dismiss(id);
    });
  }

  void _whileBusy(ActiveCall mine, ActiveCall theirs) {
    if (mine.id == theirs.id) return;
    // Собеседник звонит снова: прежний звонок для него уже закончился.
    if (mine.room.id == theirs.room.id &&
        !mine.group &&
        (mine.talkingSince != null || !mine.outgoing)) {
      final ringing = mine.phase == CallPhase.incoming;
      return _switchTo(theirs, ringing: ringing);
    }
    final crossed =
        mine.hall == null &&
        theirs.hall == null &&
        mine.room.id == theirs.room.id &&
        mine.outgoing &&
        mine.talkingSince == null;
    if (!crossed) {
      if (theirs.group) {
        _ongoing[theirs.room.id] = theirs;
        _arrivedDuring[theirs.id] = mine.id;
        notice.value = theirs.hall != null
            ? '${theirs.callerName} зовёт в групповой звонок'
            : 'Идёт звонок в «${roomTitle(theirs.room)}»';
        return _dismiss(theirs.id);
      }
      notice.value = 'Вам звонит ${theirs.callerName}';
      _missed.add(theirs.callerName);
      _ended.add(theirs.id);
      _dismiss(theirs.id);
      unawaited(_sendEnd(theirs, 'busy'));
      return;
    }
    // Оба позвонили друг другу. Остаётся звонок с меньшим номером: так
    // решат оба телефона, не договариваясь.
    if (mine.id.compareTo(theirs.id) < 0) {
      _ended.add(theirs.id);
      return _dismiss(theirs.id);
    }
    // Проигравший вызов мог зазвонить у остальных в группе и на втором
    // телефоне собеседника.
    if (mine.announced) {
      unawaited(
        _sendEnd(
          mine,
          'ended',
        ).catchError((Object e) => Logs().w('Конец звонка не отправился', e)),
      );
    }
    _switchTo(theirs);
  }

  void _switchTo(ActiveCall next, {bool ringing = false}) {
    final before = current!;
    // Камера остаётся такой, какой её выбрали: сама она не включается.
    final camera =
        before.media?.localParticipant?.isCameraEnabled() ??
        (before.outgoing && before.video);
    // Выключенный микрофон тоже сам не включается.
    final silent =
        before.talkingSince != null &&
        !(before.media?.localParticipant?.isMicrophoneEnabled() ?? true);
    _ended.add(before.id);
    unawaited(() async {
      await _close(null);
      if (current != null || _ended.contains(next.id)) return;
      if (ringing) return _ringFor(next);
      current = next;
      _muted = silent;
      unawaited(Phone.instance.outgoing(next));
      await accept(camera: camera);
    }());
  }

  Future<void> _connect(ActiveCall call, {bool camera = true}) async {
    final hall = call.hall;
    if (hall != null) await _session.enterHall(hall);
    final access = await _session.callAccess(hall ?? call.room.id, call.id);
    // Кадры с этой меткой проходят без расшифровки. Обычная метка известна
    // всем, и сервер мог бы ею воспользоваться, а случайную он не угадает.
    final random = Random.secure();
    final keys = await lk.BaseKeyProvider.create(
      discardFrameWhenCryptorNotReady: true,
      uncryptedMagicBytes: String.fromCharCodes([
        for (var i = 0; i < 24; i++) 33 + random.nextInt(94),
      ]),
      ratchetWindowSize: 0,
    );
    await keys.setSharedKey(call.key);
    final group = call.group;
    final cellular = _cellular = await onCellular();
    Net.callOnCellular = cellular;
    // Экономный видеозвонок идёт по любой сети как по мобильной.
    final light = cellular || Prefs.instance.callSaver;
    // Wi-Fi может пропасть посреди разговора: приём облегчается и тогда.
    unawaited(_netWatch?.cancel());
    _netWatch = cellularChanges().listen((now) {
      if (now == _cellular || current != call) return;
      _cellular = now;
      Net.callOnCellular = now;
      _tuneIncoming(call);
    });
    if (current != call) return;
    final media = lk.Room(
      roomOptions: lk.RoomOptions(
        // В группе каждому приходит размер, который подходит его экрану.
        adaptiveStream: group,
        // Слои, которые никто не смотрит, телефон не отправляет: на узком
        // канале место нужнее голосу.
        dynacast: true,
        encryption: lk.E2EEOptions(keyProvider: keys),
        defaultCameraCaptureOptions: lk.CameraCaptureOptions(
          params: light ? lk.VideoParametersPresets.h540_169 : _capture,
        ),
        defaultVideoPublishOptions: lk.VideoPublishOptions(
          // iPhone сжимает H.264 отдельной микросхемой, а VP8 процессором:
          // телефон греется, и картинка дёргается.
          videoCodec: defaultTargetPlatform == TargetPlatform.iOS && !kIsWeb
              ? 'h264'
              : 'vp8',
          // Мобильная сеть копит лишнее в очереди, и опаздывает уже всё,
          // включая голос. Поэтому там картинка заметно легче.
          videoEncoding: lk.VideoEncoding(
            maxBitrate: light
                ? 800 * 1000
                : (group ? 1200 * 1000 : 1800 * 1000),
            // Для разговора 24 кадров хватает, а телефон греется меньше.
            maxFramerate: 24,
          ),
          // Маленький поток идёт рядом с большим: его получит тот, у кого
          // слабая связь, а хорошая картинка у остальных не пострадает.
          simulcast: true,
          videoSimulcastLayers: [
            lk.VideoParametersPresets.h180_169,
            if (!light) lk.VideoParametersPresets.h360_169,
          ],
          degradationPreference: lk.DegradationPreference.balanced,
        ),
      ),
    );
    if (current != call) return media.dispose().then((_) {});
    call.media = media;
    media.addListener(notifyListeners);
    _listener = media.createListener()
      ..on<lk.ParticipantConnectedEvent>((_) {
        unawaited(_introduce(media));
        // Собеседник вернулся: срок ожидания больше не идёт, даже если он
        // без микрофона и камеры.
        if (call.talkingSince != null) _onTalking(call);
      })
      ..on<lk.ParticipantDisconnectedEvent>((e) {
        _names.remove(e.participant.identity);
        _onSomeoneLeft(call);
      })
      ..on<lk.DataReceivedEvent>((e) {
        if (e.topic != 'who') return;
        var who = utf8.decode(e.data, allowMalformed: true);
        if (call.hall != null) {
          // Данные звонка зашифрованы его ключом: представиться мог только
          // тот, кого позвал кто-то из своих.
          // Чьи это данные, говорит сервер, поэтому обозначение повторено
          // внутри шифра: чужое имя к чужой плитке он не приставит.
          final parts = who.split('\n');
          if (parts.length < 3 || parts[1] != e.participantIdentity) return;
          who = parts.first;
          _called[who] = parts.skip(2).join(' ');
        } else if (!call.room.getParticipants().any((u) => u.id == who)) {
          // Представиться можно только человеком из этого чата.
          return;
        }
        _names[e.participantIdentity] = who;
        call.joining.removeWhere(
          (id) => _client.rooms.any((r) => r.id == id && r.peer == who),
        );
        notifyListeners();
        // Собеседник на связи, даже если вошёл с выключенным микрофоном и
        // без камеры: дорожек от него тогда нет, и гудки шли бы до отбоя.
        _onTalking(call);
      })
      ..on<lk.TrackSubscribedEvent>((_) {
        _onTalking(call);
        _tuneIncoming(call);
        if (_away) _restVideo();
      })
      // Чужой звук, который не расшифровался, молча выбрасывается: без этой
      // записи тишину не отличить от плохой сети.
      ..on<lk.TrackE2EEStateEvent>((e) {
        if (e.participant is lk.LocalParticipant) return;
        final bad = const {
          lk.E2EEState.kMissingKey,
          lk.E2EEState.kDecryptionFailed,
          lk.E2EEState.kInternalError,
        }.contains(e.state);
        if (e.publication.kind != lk.TrackType.AUDIO) return;
        final sid = e.publication.sid;
        if (!bad) {
          _undeciphered.remove(sid);
          return;
        }
        if (_undeciphered.add(sid)) {
          Logs().w('Звук собеседника не расшифровался: ${e.state.name}');
        }
      })
      ..on<lk.TrackSubscriptionExceptionEvent>((e) {
        Logs().w('Дорожка собеседника не подключилась: ${e.reason.name}');
      })
      ..on<lk.RoomReconnectingEvent>((_) => _shaky(call))
      ..on<lk.RoomResumingEvent>((_) => _shaky(call))
      ..on<lk.RoomReconnectedEvent>((_) {
        // Кнопку могли нажать, пока связь восстанавливалась: тогда команда
        // до комнаты не дошла.
        final me = media.localParticipant;
        if (me != null && me.isMicrophoneEnabled() == _muted) {
          unawaited(
            me.setMicrophoneEnabled(!_muted).catchError((Object e) {
              Logs().w('Микрофон после обрыва не переключился', e);
              return null;
            }),
          );
        }
        if (call.talkingSince == null) return;
        if (media.remoteParticipants.isEmpty) return _onSomeoneLeft(call);
        _onTalking(call);
      })
      ..on<lk.RoomDisconnectedEvent>((_) {
        unawaited(_lost(call));
      })
      ..on<lk.ParticipantConnectionQualityUpdatedEvent>((_) {
        bool poor(lk.Participant? p) => const {
          lk.ConnectionQuality.poor,
          lk.ConnectionQuality.lost,
        }.contains(p?.connectionQuality);
        final mine = poor(media.localParticipant);
        final others = media.remoteParticipants.values.where(poor).toList();
        final who = others.isEmpty
            ? null
            : others.length == 1
            ? nameOf(others.first)
            : '${nameOf(others.first)} и ещё ${others.length - 1}';
        final changed = mine != _poorMine || who != weakWho;
        weakWho = who;
        _weakMineChanges(call, () => _poorMine = mine);
        if (changed) notifyListeners();
      });
    _watchScreen();
    _cameraAway = false;
    await _waitForSound();
    // Сбросили, пока ждали звук: комната уже закрыта.
    if (current != call) return;
    await media.connect(access.url, access.token);
    if (current != call) return;
    // Имя идёт раньше камеры: иначе вошедший долго стоит в сетке безымянным.
    await _introduce(media);
    if (current != call) return;
    if (!kIsWeb) await _setSpeaker(call.speaker);
    await media.localParticipant?.setMicrophoneEnabled(!_muted);
    if (current != call) return;
    // Служба звонка, запущенная до разрешения на микрофон, его не удержит.
    unawaited(CallService.again());
    if (call.video && camera) await _camera(call);
    if (current != call) return;
    await _introduce(media);
    if (media.remoteParticipants.isNotEmpty) _onTalking(call);
  }

  VoidCallback? _soundWatch;

  /// iPhone отбирает камеру у свёрнутого приложения, а собеседник видел бы
  /// застывший кадр. Камера честно выключается и возвращается с экраном.
  AppLifecycleListener? _life;
  bool _cameraAway = false;

  /// Экрана не видно: чужое видео только тратило бы трафик, батарею и место
  /// в канале, которое нужнее голосу.
  bool _away = false;

  void _restVideo() {
    for (final person
        in current?.media?.remoteParticipants.values ??
            const <lk.RemoteParticipant>[]) {
      for (final track in person.videoTrackPublications) {
        unawaited(_away ? track.disable() : track.followView());
      }
    }
  }

  void _watchScreen() => _life ??= AppLifecycleListener(
    onStateChange: (state) {
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.resumed) {
        _away = state == AppLifecycleState.paused;
        _restVideo();
      }
      final me = current?.media?.localParticipant;
      if (!Phone.ios || me == null) return;
      if (state == AppLifecycleState.paused && me.isCameraEnabled()) {
        _cameraAway = true;
        unawaited(me.setCameraEnabled(false).catchError((Object _) => null));
      } else if (state == AppLifecycleState.resumed && _cameraAway) {
        _cameraAway = false;
        unawaited(
          me.setCameraEnabled(true).then((_) => notifyListeners()).catchError((
            Object e,
          ) {
            Logs().w('Камера не вернулась', e);
          }),
        );
      }
    },
  );

  /// На iPhone звук разговора включает и выключает система. Пока она его не
  /// отдала, микрофон и динамик ждут. Если не отдала совсем, берём сами.
  Future<void> _waitForSound() async {
    if (!Phone.ios) return;
    final audio = lk.AudioManager.instance;
    final sound = Phone.instance.sound;
    var own = false;
    var stopped = false;
    bool? applied;
    // Переключения идут строго по очереди: система может отдать и забрать
    // звук быстрее, чем выполнится одно из них.
    Future<void> queue = Future.value();

    var taken = 0;
    Future<void> takeOver(String why) async {
      // Первая попытка могла не удасться: проверка звука попросит ещё раз.
      if (stopped || taken >= 3) return;
      taken++;
      own = true;
      _soundNote = _soundNote.isEmpty || _soundNote == 'система'
          ? 'сами: $why'
          : '$_soundNote; $why';
      Logs().w('Звук звонка берём сами: $why');
      try {
        await audio.setAudioSessionManagementMode(
          lk.AudioSessionManagementMode.automatic,
        );
        await audio.setEngineAvailability(
          lk.AudioEngineAvailability.defaultAvailability,
        );
      } catch (e) {
        Logs().w('Звук не включился', e);
      }
    }

    Future<void> follow() async {
      if (own || stopped) return;
      final on = sound.value;
      if (applied == on) return;
      await audio.setEngineAvailability(
        on
            ? lk.AudioEngineAvailability.defaultAvailability
            : lk.AudioEngineAvailability.none,
      );
      applied = on;
      if (on && _soundNote.isEmpty) _soundNote = 'система';
      // Система отдала звук уже после выбора громкой связи: повторяем его.
      final call = current;
      if (on && call?.media != null) await _setSpeaker(call!.speaker);
    }

    void onChange() {
      queue = queue.then((_) => follow()).catchError((Object e) {
        // Молча остаться без звука хуже, чем взять его в обход системы.
        return takeOver('не переключился ($e)');
      });
    }

    _soundNote = '';
    await audio.setAudioSessionManagementMode(
      lk.AudioSessionManagementMode.externalCallSystem,
    );
    // Слушаем раньше, чем спрашиваем: ответ системы, пришедший между этими
    // двумя шагами, иначе терялся, и разговор шёл без звука.
    sound.addListener(onChange);
    onChange();
    await queue;
    final fallback = Timer(const Duration(seconds: 5), () {
      if (applied == true) return;
      queue = queue.then((_) => takeOver('система не отдала'));
    });
    _takeSound = (why) => queue = queue.then((_) => takeOver(why));
    _soundWatch = () {
      stopped = true;
      _takeSound = null;
      fallback.cancel();
      sound.removeListener(onChange);
    };
  }

  /// Разговор начался, а звук на iPhone так и не заработал: включаем сами.
  void _checkSound(ActiveCall call) {
    if (!Phone.ios) return;
    _soundCheck?.cancel();
    _soundCheck = Timer(const Duration(seconds: 4), () {
      final media = call.media;
      if (current != call || media == null) return;
      final engine = lk.AudioManager.instance.audioEngineState;
      final expected = media.remoteParticipants.values.any(
        (p) => p.audioTrackPublications.any((t) => t.subscribed),
      );
      _soundNote =
          '$_soundNote, слышим ${engine.isPlayoutEnabled ? 'да' : 'нет'}'
          ', говорим ${engine.isRecordingEnabled ? 'да' : 'нет'}';
      if (expected && !engine.isPlayoutEnabled) {
        unawaited(_takeSound?.call('динамик молчал'));
      }
    });
  }

  /// Звук проверяется весь разговор, а не один раз: система может забрать его
  /// и посередине. Два замера подряд без звука: чиним и говорим человеку.
  void _judgeSound(ActiveCall call, CallStats stats) {
    final media = call.media;
    if (media == null || call.talkingSince == null || stats.samples < 2) return;
    // Связь оборвалась: звука нет ни у кого, и дело не в микрофоне. Об этом
    // уже говорит строка «Восстанавливаем связь».
    if (call.phase != CallPhase.talking) {
      _deaf = 0;
      _mute = 0;
      if (soundTrouble != SoundTrouble.none) {
        soundTrouble = SoundTrouble.none;
        notifyListeners();
      }
      return;
    }
    // У собеседника пропала сеть: звук вернётся сам, чинить у себя нечего.
    final expected = media.remoteParticipants.values.any(
      (p) =>
          !const {
            lk.ConnectionQuality.lost,
            lk.ConnectionQuality.poor,
          }.contains(p.connectionQuality) &&
          p.audioTrackPublications.any((t) => t.subscribed && !t.muted),
    );
    // Уходя, человек напоследок шлёт нерасшифрованную тишину. Считаем только
    // дорожки тех, кто ещё здесь и с включённым микрофоном.
    final garbled = media.remoteParticipants.values.any(
      (p) => p.audioTrackPublications.any(
        (t) => t.subscribed && !t.muted && _undeciphered.contains(t.sid),
      ),
    );
    final micOn =
        !_muted && (media.localParticipant?.isMicrophoneEnabled() ?? false);
    final engine = Phone.ios ? lk.AudioManager.instance.audioEngineState : null;
    // Пакеты приходят и тогда, когда телефон их не воспроизводит: смотрим и
    // на то, что дошло до динамика.
    final silent =
        stats.audioIn == 0 ||
        garbled ||
        (stats.everPlayed && stats.audioPlayed == 0) ||
        (engine != null && !engine.isPlayoutEnabled);
    _deaf = expected && silent ? _deaf + 1 : 0;
    _mute = micOn && stats.audioOut == 0 ? _mute + 1 : 0;
    if (engine != null) {
      // Одна попытка на замер: их всего три.
      final why = [
        if (expected && !engine.isPlayoutEnabled) 'динамик молчал',
        if (micOn && !engine.isRecordingEnabled) 'микрофон молчал',
      ].join(', ');
      if (why.isNotEmpty) unawaited(_takeSound?.call(why));
    }
    // Микрофон включён, а звук не уходит: один раз включаем его заново.
    if (_mute == 2 && !_micKicked) {
      _micKicked = true;
      Logs().w('Микрофон включаем заново: звук не уходил');
      unawaited(() async {
        try {
          await media.localParticipant?.setMicrophoneEnabled(false);
          if (current != call || _muted) return;
          await media.localParticipant?.setMicrophoneEnabled(true);
        } catch (e) {
          Logs().w('Микрофон не включился заново', e);
        }
      }());
    }
    final now = _deaf >= 2
        ? SoundTrouble.cantHear
        : _mute >= 3
        ? SoundTrouble.cantBeHeard
        : SoundTrouble.none;
    if (now == soundTrouble) return;
    soundTrouble = now;
    if (now != SoundTrouble.none) {
      unawaited(
        Phone.instance.routeNow().then((route) {
          if (route != null) _routeAtTrouble ??= route;
        }),
      );
      Logs().w(
        now == SoundTrouble.cantHear
            ? 'В звонке не слышно собеседника'
            : 'В звонке не уходит наш звук',
      );
      _soundNote =
          '$_soundNote; ${now == SoundTrouble.cantHear ? 'не слышали' : 'нас не слышали'}';
      // Человек в это время смотрит на лицо собеседника, а не на подписи.
      unawaited(HapticFeedback.heavyImpact());
    }
    notifyListeners();
  }

  /// Своя слабая связь складывается из оценки сервера и своих замеров.
  /// Возвращает, поменялся ли итог.
  bool _weakMineChanges(ActiveCall call, void Function() change) {
    final before = weakMine;
    change();
    final mine = weakMine;
    if (mine == before) return false;
    _tuneIncoming(call);
    // В отчёт идёт только своя слабая связь: по чужой не понять, чья сеть
    // подвела.
    final since = _weakSince;
    if (mine) {
      _weakSince = DateTime.now();
    } else if (since != null) {
      _weakSeconds += DateTime.now().difference(since).inSeconds;
      _weakSince = null;
    }
    return true;
  }

  /// На мобильной сети и при слабой связи просим у сервера картинку полегче:
  /// облегчать только свою отправку мало, приём забивает канал так же.
  void _tuneIncoming(ActiveCall call) {
    final media = call.media;
    if (media == null || current != call) return;
    final quality = _light
        ? lk.VideoQuality.LOW
        : _cellular || Phone.instance.hot.value
        ? lk.VideoQuality.MEDIUM
        : lk.VideoQuality.HIGH;
    for (final person in media.remoteParticipants.values) {
      for (final video in person.videoTrackPublications) {
        if (!video.subscribed) continue;
        unawaited(
          video.setVideoQuality(quality).catchError((Object e) {
            Logs().v('Качество приёма не поменялось', e);
          }),
        );
      }
    }
  }

  /// Оператор не пропустил прямой канал, и разговор идёт обходным: там
  /// потерянный кадр видео задерживает и голос.
  bool _slow = false;
  final _fullRates = <String, int?>{};

  /// Камера снимает столько кадров, сколько уходит: лишние только греют.
  static const _capture = lk.VideoParameters(
    dimensions: lk.VideoDimensionsPresets.h720_169,
    encoding: lk.VideoEncoding(maxBitrate: 1700 * 1000, maxFramerate: 24),
  );

  void _onHeat() {
    final call = current;
    if (call == null || _stats == null) return;
    _tuneIncoming(call);
    unawaited(_tuneOutgoing(call));
  }

  /// Связь только что стала лучше. Полную картинку возвращаем не сразу:
  /// иначе на неровной сети она качается, и голос идёт волнами.
  DateTime? _lightUntil;
  bool _lightApplied = false;

  bool get _light {
    // Два плохих замера подряд уже облегчают картинку, подсказка на экране
    // появляется после третьего.
    if (_lightMine || _strainIn >= 2) {
      _lightUntil = DateTime.now().add(const Duration(seconds: 20));
      return true;
    }
    final until = _lightUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  /// Плохо уходит именно от нас: тогда легче становится и своя картинка.
  DateTime? _lightMineUntil;
  bool get _lightMine {
    if (weakMine || _slow || _strain >= 2) {
      _lightMineUntil = DateTime.now().add(const Duration(seconds: 20));
      return true;
    }
    final until = _lightMineUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  /// При слабой связи легче становится и своя картинка: она занимает тот же
  /// канал, по которому уходит голос.
  Future<void> _tuneOutgoing(ActiveCall call) async {
    // Три ступени: слабая связь, обычная и проверенная хорошая. Разговор
    // начинается со средней: полная картинка на непроверенной сети копит
    // очередь, и опаздывать начинает голос.
    // Горячему телефону тяжело сжимать полную картинку.
    final cap = _lightMine || Phone.instance.hot.value
        ? 300 * 1000
        : _fullOk && !Prefs.instance.callSaver
        ? null
        : 800 * 1000;
    final sender = call
        .media
        ?.localParticipant
        ?.videoTrackPublications
        .firstOrNull
        ?.track
        ?.sender;
    if (sender == null) return;
    try {
      final params = sender.parameters;
      var changed = false;
      for (final layer in params.encodings ?? const []) {
        // Маленький добавочный слой и так легче потолка: его не трогаем.
        final full = _fullRates.putIfAbsent(
          layer.rid ?? '',
          () => layer.maxBitrate,
        );
        final want = cap == null || (full != null && full <= cap) ? full : cap;
        if (layer.maxBitrate != want) {
          layer.maxBitrate = want;
          changed = true;
        }
      }
      if (changed) await sender.setParameters(params);
    } catch (e) {
      Logs().v('Своя картинка не облегчилась', e);
    }
  }

  /// Замеры связи: первый вскоре после начала разговора, дальше раз в 5 с.
  void _measure(ActiveCall call) {
    if (_stats != null) return;
    final stats = _stats = CallStats();
    _slow = false;
    _fullRates.clear();
    _lightUntil = _lightMineUntil = null;
    _lightApplied = false;
    _strain = _calm = _strainIn = 0;
    _fullOk = false;
    Future<void> once() async {
      final media = call.media;
      if (current != call || media == null) return;
      try {
        await stats.sample(media);
      } catch (e) {
        Logs().v('Замер связи не удался', e);
        return;
      }
      if (current != call) return;
      _judgeSound(call, stats);
      // Обходной путь по UDP сам по себе не узкий: через VPN и мобильную сеть
      // он держит обычную картинку. Медленный только TCP.
      final relay = stats.path.contains('relay');
      _slow = stats.path.startsWith('tcp');
      // Запас звука больше четверти секунды слышен как опоздание голоса.
      final delay = stats.audioDelayMs ?? 0;
      final rtt = stats.rttMs ?? 0;
      // Отклик и потери на отправке говорят о нашем канале. Потери на
      // приёме и запас звука бывают и от сети собеседника.
      final bad = rtt > 500 || stats.lossUp > .08;
      _strainIn = delay > 250 || stats.lossDown > .08 ? _strainIn + 1 : 0;
      final clean =
          delay < 150 &&
          rtt < 200 &&
          stats.lossUp < .02 &&
          stats.lossDown < .02 &&
          stats.limit != 'bandwidth';
      final shown = _weakMineChanges(
        call,
        () => _strain = bad ? _strain + 1 : 0,
      );
      _calm = clean ? _calm + 1 : 0;
      final light = _light;
      // Полную картинку получает только Wi-Fi, который её держит; после
      // слабой связи она возвращается заново проверенной.
      if (light) {
        _fullOk = false;
        _calm = 0;
      } else if (!_cellular && !relay && _calm >= 2) {
        _fullOk = true;
      }
      if (shown) notifyListeners();
      // На узком канале и файлы идут медленнее, даже по Wi-Fi.
      Net.callOnCellular = _cellular || light;
      if (light != _lightApplied) {
        _lightApplied = light;
        _tuneIncoming(call);
      }
      unawaited(_tuneOutgoing(call));
    }

    _statsTimer?.cancel();
    Timer(const Duration(seconds: 2), once);
    _statsTimer = Timer.periodic(const Duration(seconds: 5), (_) => once());
  }

  /// Итог звонка для отчёта об ошибках. Имён и содержания в нём нет.
  void _summary(ActiveCall call) {
    final since = call.talkingSince;
    final weakSince = _weakSince;
    if (weakSince != null) {
      _weakSeconds += DateTime.now().difference(weakSince).inSeconds;
    }
    final stats = _stats;
    if (since != null) {
      final line =
          'Звонок ${DateTime.now().difference(since).inSeconds} с, '
          '${call.video ? 'видео' : 'голос'}, '
          '${call.outgoing ? 'исходящий' : 'входящий'}, '
          'сеть ${_cellular ? 'мобильная' : 'не мобильная'}, '
          'звук ${_soundNote.isEmpty ? '-' : _soundNote}, '
          'динамик ${call.speaker ? 'да' : 'нет'}, '
          '${Phone.instance.soundRoute == null ? '' : 'путь звука ${Phone.instance.soundRoute}, '}'
          '${_routeAtTrouble == null ? '' : 'при беде $_routeAtTrouble, '}'
          'слабая связь $_weakSeconds с';
      Logs().w(line);
      CallNotes.add(line);
    }
    if (stats != null && stats.samples > 0) {
      Logs().w('Связь: ${stats.line()}');
      if (since != null) CallNotes.add('Связь: ${stats.line()}');
    }
    _statsTimer?.cancel();
    _soundCheck?.cancel();
    unawaited(_netWatch?.cancel());
    _netWatch = null;
    Phone.instance.soundRoute = null;
    _routeAtTrouble = null;
    soundTrouble = SoundTrouble.none;
    _deaf = 0;
    _mute = 0;
    _micKicked = false;
    _undeciphered.clear();
    _stats = null;
    _weakSince = null;
    _weakSeconds = 0;
  }

  /// Ответить можно и на экране блокировки, но камера там запрещена: она
  /// включится, когда приложение откроют.
  Future<void> _camera(ActiveCall call) async {
    Future<void> on() async {
      try {
        await call.media?.localParticipant?.setCameraEnabled(true);
      } catch (e) {
        Logs().w('Камера недоступна, продолжаем голосом', e);
        if (current == call) notice.value = 'Камера не включилась';
      }
      notifyListeners();
    }

    final state = WidgetsBinding.instance.lifecycleState;
    // Разбуженное вызовом приложение экрана ещё не имеет: состояние пустое.
    if (kIsWeb || state == AppLifecycleState.resumed) {
      return on();
    }
    late final AppLifecycleListener wait;
    wait = AppLifecycleListener(
      onResume: () {
        wait.dispose();
        if (current == call) unawaited(on());
      },
    );
  }

  Future<void> _introduce(lk.Room media) async {
    try {
      await media.localParticipant?.publishData(
        utf8.encode(
          current?.hall == null
              ? _client.userID!
              : '${_client.userID}\n${media.localParticipant?.identity}\n'
                    '${await _session.myName()}',
        ),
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
    if (call.talkingSince == null) {
      call.talkingSince = DateTime.now();
      unawaited(HapticFeedback.mediumImpact());
      unawaited(Phone.instance.talking(call));
      _measure(call);
      _checkSound(call);
    }
    _phase(call, CallPhase.talking);
  }

  void _onSomeoneLeft(ActiveCall call) {
    if (current != call || _moving) return;
    notifyListeners();
    if (call.media?.remoteParticipants.isNotEmpty ?? false) return;
    bool here() => call.media?.connectionState == lk.ConnectionState.connected;
    final group = call.group;
    // Первый ответил и вышел, а вызов у остальных ещё звонит: кто-то идёт к
    // телефону. Ждём до конца срока и «конец» не шлём.
    final left = ringTime - DateTime.now().difference(call.created);
    if (group &&
        !call.moving &&
        (call.hall == null || call.pending.isNotEmpty) &&
        call.outgoing &&
        here() &&
        left > const Duration(seconds: 3)) {
      call.answered = false;
      _phase(call, CallPhase.ringing);
      // Без гудков тишина выглядела бы как оборванный звонок.
      unawaited(_play('dial'));
      _lostTimer?.cancel();
      _ringTimer?.cancel();
      _ringTimer = Timer(left, () {
        if (current == call && call.phase == CallPhase.ringing) {
          unawaited(
            hangUp().then((_) => notice.value = 'Больше никто не ответил'),
          );
        }
      });
      return;
    }
    _phase(call, CallPhase.reconnecting);
    // Наша связь цела, ушёл собеседник: «восстанавливаем связь» тут неправда.
    partnerGone = here();
    notifyListeners();
    _lostTimer?.cancel();
    // Из группы все просто вышли: долго ждать их незачем.
    final wait = call.moving
        ? moveTime
        : group && here()
        ? const Duration(seconds: 5)
        : lostTime;
    _waitFor(call, wait, here);
  }

  void _waitFor(ActiveCall call, Duration wait, bool Function() here) {
    final group = call.group;
    _lostTimer = Timer(wait, () {
      if (current != call) return;
      // Кого-то ещё зовём: он вот-вот ответит, а закрытый звонок его потерял бы.
      if (here() && call.pending.isNotEmpty) {
        return _waitFor(call, const Duration(seconds: 3), here);
      }
      // Пропала своя связь, а не собеседники: остальные ещё разговаривают.
      if (!here()) return unawaited(_lost(call));
      notice.value = group ? 'Все вышли из звонка' : 'Связь прервалась';
      unawaited(hangUp());
    });
  }

  void _shaky(ActiveCall call) {
    if (call.talkingSince != null) _phase(call, CallPhase.reconnecting);
  }

  /// В комнате звонка никого не осталось, а своя связь есть.
  bool partnerGone = false;

  void _phase(ActiveCall call, CallPhase phase) {
    if (current != call) return;
    partnerGone = false;
    call.phase = phase;
    notifyListeners();
  }

  /// Выключен ли микрофон. До соединения это только намерение.
  bool get muted => _muted;

  Future<void> toggleMic() async {
    final media = current?.media;
    final me = media?.localParticipant;
    if (me == null || media?.connectionState != lk.ConnectionState.connected) {
      // Выключил ещё на «Соединяемся»: разговор начнётся с выключенным.
      _muted = !_muted;
      return notifyListeners();
    }
    final before = _muted;
    _muted = me.isMicrophoneEnabled();
    notifyListeners();
    try {
      await me.setMicrophoneEnabled(!_muted);
    } catch (e, s) {
      // Кнопка не должна показывать то, чего не случилось: человек решит,
      // что его не слышат, хотя микрофон работает, или наоборот.
      Logs().w('Микрофон не переключился', e, s);
      _muted = before;
      notice.value = 'Микрофон не переключился. Попробуйте ещё раз';
    }
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    final me = current?.media?.localParticipant;
    try {
      final on = !(me?.isCameraEnabled() ?? true);
      await me?.setCameraEnabled(on);
      // Телефон отводят от уха, чтобы показать себя: голос нужен громче.
      if (on && !(current?.speaker ?? true)) await toggleSpeaker(force: false);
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

  Future<void> toggleSpeaker({bool force = true}) async {
    final call = current;
    if (call == null || kIsWeb) return;
    call.speaker = !call.speaker;
    await _setSpeaker(call.speaker, force: force && call.speaker);
    notifyListeners();
  }

  /// [force]: человек сам нажал «Динамик», это важнее наушников.
  Future<void> _setSpeaker(bool on, {bool force = false}) =>
      lk.AudioManager.instance.setSpeakerOutputPreferred(on, force: force);

  Future<void> _close(String? message) async {
    final media = current?.media;
    final hall = current?.hall;
    if (current case final call?) _summary(call);
    if (current?.id case final id?) unawaited(Phone.instance.ended(id));
    _soundWatch?.call();
    _soundWatch = null;
    current = null;
    _ringTimer?.cancel();
    _lostTimer?.cancel();
    _names.clear();
    _called.clear();
    _muted = _poorMine = false;
    _strain = _calm = _strainIn = 0;
    weakWho = null;
    minimized = false;
    banner = null;
    unawaited(_silence());
    if (_missed.isNotEmpty) {
      notice.value = 'Пока вы говорили, вам звонили: ${_missed.join(', ')}';
      _missed.clear();
    } else if (message != null) {
      notice.value = message;
    }
    notifyListeners();
    await _leave(media);
    if (hall != null && current?.hall != hall) await _session.leaveHall(hall);
  }

  /// Выходит из комнаты звонка. Сам звонок для телефона при этом не кончается.
  Future<void> _leave(lk.Room? media) async {
    await _listener?.dispose();
    _listener = null;
    if (media == null) return;
    media.removeListener(notifyListeners);
    try {
      await media.disconnect();
    } finally {
      await media.dispose();
    }
  }

  String _explain(Object e) {
    if (e is UserError) return e.message;
    final text = e.toString().toLowerCase();
    if (text.contains('permission') || text.contains('notallowed')) {
      return 'Разрешите доступ к микрофону в настройках телефона';
    }
    return 'Не удалось соединиться. Проверьте интернет';
  }

  Future<void> _play(String name) async {
    if (name == 'ring' && !Prefs.instance.ringtone) return;
    final turn = ++_sounding;
    try {
      await _player.setAudioContext(
        AudioContext(
          // Гудки идут туда же, куда и голос, и не отбирают звук у звонка.
          iOS: AudioContextIOS(
            category: AVAudioSessionCategory.playAndRecord,
            options: {
              AVAudioSessionOptions.allowBluetooth,
              if (current?.speaker ?? false)
                AVAudioSessionOptions.defaultToSpeaker,
            },
          ),
          android: const AudioContextAndroid(
            usageType: AndroidUsageType.voiceCommunicationSignalling,
            contentType: AndroidContentType.sonification,
            audioFocus: AndroidAudioFocus.none,
          ),
        ),
      );
      await _player.setReleaseMode(ReleaseMode.loop);
      if (turn != _sounding) return;
      await _player.play(AssetSource('sounds/$name.wav'));
      // Пока гудок готовился, вызов могли сбросить.
      if (turn != _sounding) await _player.stop();
    } catch (e) {
      Logs().w('Звук вызова не воспроизвёлся', e);
    }
  }

  int _sounding = 0;

  Future<void> _silence() async {
    _sounding++;
    _buzz?.cancel();
    try {
      await _player.stop();
    } catch (_) {}
  }
}
