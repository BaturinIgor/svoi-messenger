import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'personal.dart';
import 'calls.dart';
import 'lock.dart';
import 'prefs.dart';
import 'session.dart';

/// Уведомления и вызовы, когда приложение закрыто.
///
/// iPhone будит Apple: о сообщении приходит обычное уведомление, о звонке
/// системный экран вызова. На Android приложение само остаётся на связи с
/// семейным сервером, и Google о переписке не знает ничего.
class Phone {
  Phone._();
  static final Phone instance = Phone._();

  static const _channel = MethodChannel('svoi/phone');
  static final bool ios =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  static final bool android =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const _appId = 'com.baturinigor.svoi.ios';

  /// Служба уведомлений стоит на том же сервере, рядом с перепиской.
  static final _gateway = Uri.parse(
    'http://127.0.0.1:8090/_matrix/push/v1/notify',
  );

  Client get _client => Session.instance.client;

  /// Чат, который просит открыть уведомление.
  final ValueNotifier<String?> wanted = ValueNotifier(null);

  /// Чат, который сейчас на экране: о нём не уведомляем.
  String? get openRoom => _openRoom;
  String? _openRoom;
  set openRoom(String? id) {
    _openRoom = id;
    unawaited(_tell('room', {'room': id}));
  }

  /// Система отдала звонку звук. На iPhone до этого микрофон молчит.
  final ValueNotifier<bool> sound = ValueNotifier(false);

  /// iPhone нагрелся или бережёт заряд: видео в звонке должно стать легче.
  final ValueNotifier<bool> hot = ValueNotifier(false);

  /// Что мешает уведомлениям: `off`, `screen`, `battery` или null.
  final ValueNotifier<String?> trouble = ValueNotifier(null);

  /// Разрешения меняют в настройках телефона, поэтому проверяем при каждом
  /// возвращении в приложение.
  Future<void> look() async {
    if (!ios && !android) return;
    await _try(() async {
      final asked = await _channel.invokeMethod<String>('trouble');
      // Сервер мог не принять адрес телефона: без связи или пока его не
      // обновили. Тогда закрытый телефон не зазвонит, и молчать об этом нельзя.
      if (_refused.isNotEmpty) await _register();
      trouble.value = asked ?? (_refused.isEmpty ? null : 'server');
    });
  }

  Future<void> fix() => trouble.value == 'server' ? look() : _tell('fix');

  /// Android: снимает пометку о зависшем запросе отпечатка. true, если можно
  /// спросить ещё раз.
  /// Куда iPhone направил звук последнего звонка. Только для отчёта.
  String? soundRoute;

  /// Путь звука прямо сейчас: в начале звонка он ещё не тот, что при беде.
  Future<String?> routeNow() async {
    if (!ios) return null;
    try {
      final route = await _channel.invokeMethod<String>('route');
      return route == null ? null : _short(route);
    } catch (_) {
      return null;
    }
  }

  /// Системные названия длинные, и чистка отчёта принимает их за ключи:
  /// вместо категории и режима звука в отчёте стояло бы многоточие.
  static String _short(String route) =>
      route.replaceAll(RegExp('AVAudioSession(Category|Mode|Port)'), '');

  Future<bool> unstickLock() async {
    if (!android) return false;
    try {
      return await _channel.invokeMethod<bool>('unstick') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Адреса этого телефона, которые сервер ещё не принял.
  final _refused = <String>{};

  Future<void> _register() async {
    await _registerPusher();
    await _registerVoip();
  }

  Future<void> _offer(String what, Future<void> Function() send) async {
    try {
      await send();
      _refused.remove(what);
    } catch (e) {
      Logs().w('Сервер не принял адрес телефона: $what', e);
      _refused.add(what);
    }
  }

  String? _token;
  String? _voip;
  StreamSubscription<Event>? _messages;
  StreamSubscription<Event>? _missed;

  bool get _visible =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  /// Начинает слушать систему. Вызов мог разбудить приложение раньше, чем
  /// оно запустилось: такие события ждут в очереди.
  Future<void> listen() async {
    if (!ios && !android) return;
    _channel.setMethodCallHandler(_onCall);
    if (android) _listenMessages();
    await _tell('ready');
  }

  /// До первых новостей с сервера: в них и лежит то, что пришло, пока
  /// телефон был выключен.
  void _listenMessages() {
    _messages ??= _client.onNotification.stream.listen(_onMessage);
    _missed ??= _client.onTimelineEvent.stream
        .where(
          (e) =>
              e.type == CallEvents.end &&
              e.content['reason'] == 'missed' &&
              e.senderId != _client.userID,
        )
        .listen(_onMessage);
  }

  Future<void> _onCall(MethodCall call) async {
    final args = (call.arguments as Map?)?.cast<String, Object?>() ?? const {};
    final id = args['id'] as String?;
    if (id != null && id.startsWith(_testCall)) return _onTestCall(call, id);
    switch (call.method) {
      case 'token':
        _token = args['value'] as String?;
        await _registerPusher();
      case 'voip':
        _voip = args['value'] as String?;
        await _registerVoip();
      case 'news':
        await Calls.instance.catchUp();
      case 'open':
        wanted.value = args['room'] as String?;
      case 'hot':
        hot.value = args['on'] == true;
      case 'sound':
        if (args['route'] case final String route) soundRoute = _short(route);
        sound.value = args['on'] == true;
      case 'woken' when id != null:
        Calls.instance.woken(id);
      case 'answer' when id != null:
        await Calls.instance.answerFromSystem(id);
      case 'end' when id != null:
        await Calls.instance.endFromSystem(id);
      case 'mute' when id != null:
        await Calls.instance.muteFromSystem(id, args['on'] == true);
    }
  }

  /// После входа: спрашивает разрешение и рассказывает серверу, кого будить.
  Future<void> settle() async {
    if (!ios && !android) return;
    unawaited(_quietCalls());
    await _tell('settle');
    if (android) return _listenMessages();
    await _register();
    await look();
  }

  /// Сервер отключил этот телефон: сообщения и звонки сюда больше не придут.
  Future<void> tellKicked() async {
    if (!android) return;
    await _tell('message', {
      'room': '',
      'title': 'Этот телефон отключён',
      'text': 'Сообщения и звонки не приходят. Откройте «Свои» и войдите снова',
    });
  }

  /// Выход из аккаунта: этот телефон больше не будить.
  Future<void> leave() async {
    unawaited(_messages?.cancel());
    _messages = null;
    unawaited(_missed?.cancel());
    _missed = null;
    _refused.clear();
    await _tell('leave');
    if (_token case final token?) {
      await _try(
        () => _client.deletePusher(PusherId(appId: _appId, pushkey: token)),
      );
    }
    if (_voip case final voip?) {
      await _try(() => _post('voip/remove', {'token': voip}));
    }
  }

  Future<void> _registerPusher() async {
    final token = _token;
    if (token == null || !_client.isLogged()) return;
    await _offer(
      'push',
      () => _client.postPusher(
        Pusher(
          appId: _appId,
          pushkey: token,
          appDisplayName: 'Свои',
          deviceDisplayName: 'iPhone',
          kind: 'http',
          lang: 'ru',
          data: PusherData(
            url: _gateway,
            additionalProperties: {'names': Prefs.instance.pushNames},
          ),
        ),
      ),
    );
  }

  /// Просит службу уведомлений молчать о чате до срока. Срок держит сервер:
  /// закрытое приложение на iPhone само звук не вернёт. false: служба этого
  /// не умеет (сервер не обновлён) или телефон не получает уведомлений.
  Future<bool> quiet(String room, int until) async {
    final token = _token;
    if (!ios || token == null) return false;
    try {
      await _post('quiet', {'token': token, 'room_id': room, 'until': until});
      return true;
    } catch (e) {
      Logs().w('Служба уведомлений не взяла срок тишины', e);
      return false;
    }
  }

  /// Номер пробного вызова. За ним никто не стоит.
  static const _testCall = 'test-';

  /// Пробный вызов дошёл и на него ответили.
  final ValueNotifier<bool> testAnswered = ValueNotifier(false);

  Future<void> _onTestCall(MethodCall call, String id) async {
    switch (call.method) {
      case 'woken':
        Timer(const Duration(seconds: 20), () => unawaited(ended(id)));
      case 'answer':
        testAnswered.value = true;
        await ended(id);
      case 'end':
        await ended(id);
    }
  }

  /// Через пять секунд присылает этому телефону пробное уведомление или вызов
  /// тем же путём, каким приходят настоящие. Возвращает, что помешало, или
  /// null, если всё ушло.
  Future<String?> test({required bool call}) async {
    testAnswered.value = false;
    await look();
    // Экономия заряда проверке не мешает: о ней скажет подпись.
    if (trouble.value == 'off') return 'off';
    if (android) {
      await Future<void>.delayed(const Duration(seconds: 5));
      if (call) {
        final id = '$_testCall${DateTime.now().millisecondsSinceEpoch}';
        await _tell('incoming', {
          'id': id,
          'name': 'Проверка звонка',
          'video': false,
          'ring': Prefs.instance.ringtone,
        });
        Timer(const Duration(seconds: 20), () => unawaited(ended(id)));
      } else {
        await _tell('message', {
          'room': '',
          'title': 'Свои',
          'text': 'Проверка: уведомления приходят',
        });
      }
      return null;
    }
    final token = call ? _voip : _token;
    if (token == null) return 'token';
    try {
      final answer = await _ask('test', {'token': token, 'call': call});
      return switch (answer.statusCode) {
        200 =>
          (jsonDecode(answer.body) as Map<String, Object?>)['accepted'] == true
              ? null
              : 'apple',
        404 => 'old',
        429 => 'often',
        _ => 'server',
      };
    } catch (e) {
      Logs().w('Проверка уведомлений', e);
      return 'server';
    }
  }

  /// Переключатель «Имя в уведомлении» действует сразу.
  Future<void> refresh() => _registerPusher();

  Future<void> _registerVoip() async {
    final token = _voip;
    if (token == null || !_client.isLogged()) return;
    await _offer('voip', () => _post('voip', {'token': token}));
  }

  /// Будит закрытые телефоны собеседников. Обычный вызов уже ушёл в чат,
  /// поэтому неудача здесь звонку не мешает.
  Future<void> ring(ActiveCall call, Room room) => _try(
    () => _post('ring', {
      'room_id': room.id,
      'call_id': call.id,
      'video': call.video,
      if (!room.personal) 'name': room.getLocalizedDisplayname(),
    }),
  );

  Future<http.Response> _ask(String path, Map<String, Object?> body) => _client
      .httpClient
      .post(
        _client.homeserver!.resolve('/svoi/$path'),
        headers: {
          'authorization': 'Bearer ${_client.accessToken}',
          'content-type': 'application/json',
        },
        body: jsonEncode(body),
      )
      .timeout(const Duration(seconds: 15));

  Future<void> _post(String path, Map<String, Object?> body) async {
    final answer = await _ask(path, body);
    if (answer.statusCode != 200) {
      throw http.ClientException('ответ ${answer.statusCode}');
    }
  }

  /// Служебные события звонка не должны ни звенеть, ни считаться
  /// непрочитанными. Сервер узнаёт их по пометке снаружи шифра.
  Future<void> _quietCalls() => _try(
    () => _client.setPushRule(
      PushRuleKind.override,
      'ru.svoi.call',
      const [],
      conditions: [
        PushCondition(
          kind: 'event_match',
          key: r'content.m\.relates_to.rel_type',
          pattern: CallEvents.quiet,
        ),
      ],
    ),
  );

  void _onMessage(Event event) {
    if (_visible && !AppLock.instance.locked && openRoom == event.room.id) {
      return;
    }
    final settings = Prefs.instance;
    final names = settings.pushNames;
    final sender = event.senderFromMemoryOrFallback.shown;
    unawaited(
      _tell('message', {
        'room': event.room.id,
        'title': !names
            ? 'Свои'
            : event.room.personal
            ? sender
            : '$sender, ${event.room.getLocalizedDisplayname()}',
        'text': event.type == CallEvents.end
            ? 'Пропущенный звонок'
            : 'Новое сообщение',
      }),
    );
  }

  /// Чат прочитан: его уведомления больше не нужны.
  Future<void> clear(Room room) async {
    if (!ios && !android) return;
    final unread = _client.rooms.fold(
      0,
      (sum, r) => sum + (r.id == room.id ? 0 : r.notificationCount),
    );
    await _tell('clear', {'room': room.id, 'unread': unread});
  }

  Future<void> incoming(ActiveCall call) =>
      _tell('incoming', {..._about(call), 'ring': Prefs.instance.ringtone});
  Future<void> outgoing(ActiveCall call) => _tell('outgoing', _about(call));
  Future<void> answered(ActiveCall call) => _tell('answered', _about(call));
  Future<void> talking(ActiveCall call) => _tell('talking', _about(call));

  /// Под звонком открываются чаты: на заблокированном телефоне Android их
  /// показывать нельзя.
  Future<void> minimized() async {
    if (android) await _tell('minimized');
  }

  Future<void> restored(ActiveCall call) async {
    if (android) await outgoing(call);
  }

  Future<void> ended(String id) => _tell('ended', {
    'id': id,
    // Закончился чужой вызов, а разговор на экране идёт дальше.
    'talking': ![null, id].contains(Calls.instance.current?.id),
  });

  Map<String, Object?> _about(ActiveCall call) => {
    'id': call.id,
    'name': call.title,
    'video': call.video,
  };

  Future<void> _tell(String method, [Map<String, Object?>? args]) async {
    if (!ios && !android) return;
    await _try(() => _channel.invokeMethod<void>(method, args));
  }

  static Future<void> _try(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      Logs().w('Уведомления', e);
    }
  }
}
