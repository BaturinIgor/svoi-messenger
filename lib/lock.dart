import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:matrix/matrix.dart' show Logs;

import 'calls.dart';
import 'phone.dart';
import 'prefs.dart';
import 'store.dart';

/// Блокировка приложения отпечатком, лицом или кодом самого телефона.
class AppLock extends ChangeNotifier with WidgetsBindingObserver {
  AppLock._();
  static final AppLock instance = AppLock._();

  static const _place = 'app_lock';
  final _auth = LocalAuthentication();

  /// Есть ли на телефоне хоть какая-то своя блокировка.
  bool available = false;
  bool enabled = false;
  bool locked = false;

  /// Приложение видно в списке открытых: переписку надо прикрыть.
  bool covered = false;
  bool _asking = false;
  int _question = 0;
  DateTime? _leftAt;

  /// Почему не открылось. null, если человек просто передумал.
  String? problem;

  static bool get _onScreen =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    if (kIsWeb) return;
    // Замок держится на сохранённом решении хозяина. Спросить сам телефон
    // можно не всегда: без экрана Android отвечает, что блокировки нет.
    enabled = locked = await _wanted();
    available = await _supported();
    notifyListeners();
  }

  Future<void> _lookAgain() async {
    available = await _supported();
    if (available) notifyListeners();
  }

  Future<bool> _wanted() async {
    try {
      return await secureStore.read(key: _place) == 'on';
    } catch (_) {
      // Не прочиталось: безопаснее спросить, чем открыть переписку.
      return true;
    }
  }

  Future<bool> _supported() async {
    try {
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  /// После первого входа блокировка включается сама, если телефон её умеет.
  Future<void> enableByDefault() async {
    if (!available && !kIsWeb) available = await _supported();
    try {
      if (!available || await secureStore.read(key: _place) != null) return;
      await _write(true);
    } catch (e) {
      // Из-за замка вход срываться не должен: его можно включить потом.
      Logs().w('Замок сам не включился', e);
    }
  }

  Future<void> forget() async {
    await secureStore.delete(key: _place);
    enabled = locked = false;
    notifyListeners();
  }

  Future<bool> setEnabled(bool value) async {
    if (!await confirm(
      value ? 'Включить блокировку' : 'Выключить блокировку',
    )) {
      return false;
    }
    await _write(value);
    return true;
  }

  Future<void> _write(bool value) async {
    await secureStore.write(key: _place, value: value ? 'on' : 'off');
    enabled = value;
    notifyListeners();
  }

  /// Просит подтвердить, что телефон в руках хозяина. Если блокировка
  /// выключена, спрашивать нечего.
  /// [onProblem]: проверка не прошла не по воле человека. Без слов об этом
  /// кнопка выглядела бы сломанной.
  Future<bool> confirmIfEnabled(
    String reason, {
    void Function(String problem)? onProblem,
  }) async {
    // Человек убрал код с телефона: проверять нечем, а кнопка, которая
    // всегда отвечает «попробуйте ещё раз», хуже открытой.
    if (!enabled || !await _supported() || await confirm(reason)) return true;
    if (problem case final text?) onProblem?.call(text);
    return false;
  }

  Future<bool> confirm(String reason) async {
    if (await _ask(reason)) return true;
    if (!_stuck) return false;
    // Запрос завис вместе с прошлым экраном: снимаем его и спрашиваем ещё
    // раз, один раз.
    _stuck = false;
    await _auth.stopAuthentication().catchError((Object _) => false);
    if (!await Phone.instance.unstickLock()) return false;
    final ok = await _ask(reason);
    _stuck = false;
    return ok;
  }

  bool _stuck = false;

  Future<bool> _ask(String reason) async {
    if (_asking) return false;
    _asking = true;
    problem = null;
    final question = ++_question;
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
        authMessages: const [
          AndroidAuthMessages(
            signInTitle: 'Свои',
            signInHint: '',
            cancelButton: 'Отмена',
          ),
        ],
      );
    } on LocalAuthException catch (e) {
      problem = switch (e.code) {
        LocalAuthExceptionCode.userCanceled ||
        LocalAuthExceptionCode.systemCanceled ||
        LocalAuthExceptionCode.timeout => null,
        LocalAuthExceptionCode.authInProgress =>
          'Прошлая проверка не закончилась. Перезагрузите телефон и '
              'откройте «Свои» снова.',
        LocalAuthExceptionCode.temporaryLockout ||
        LocalAuthExceptionCode.biometricLockout =>
          'Слишком много попыток. Подождите минуту или разблокируйте '
              'телефон кодом.',
        _ => 'Телефон не смог проверить, что это вы. Попробуйте ещё раз.',
      };
      _stuck = e.code == LocalAuthExceptionCode.authInProgress;
      return false;
    } catch (_) {
      problem = 'Телефон не смог проверить, что это вы. Попробуйте ещё раз.';
      return false;
    } finally {
      if (question == _question) {
        _asking = false;
        _leftAt = null;
        notifyListeners();
      }
    }
  }

  Future<void> unlock() async {
    if (!locked || !_onScreen) return;
    // Человек убрал блокировку с телефона: впустить можно, проверять нечем.
    // Без экрана этот же ответ ничего не значит, поэтому он проверен и после.
    final open =
        !await _supported() && _onScreen || await confirm('Открыть «Свои»');
    if (!open) return;
    locked = false;
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.detached) {
      // Экран уничтожен вместе с вопросом, ответа на него уже не будет.
      _asking = false;
      _question++;
      // Плагин на Android может считать, что вопрос ещё на экране.
      unawaited(_auth.stopAuthentication().catchError((Object _) => false));
      if (enabled) locked = true;
    }
    if (visible) {
      if (!available && !kIsWeb) unawaited(_lookAgain());
      final left = _leftAt;
      // Не уходили, только закрылся запрос отпечатка: снова спрашивать незачем.
      if (enabled &&
          left != null &&
          DateTime.now().difference(left).abs() >=
              Duration(minutes: Prefs.instance.lockMinutes)) {
        locked = true;
        FocusManager.instance.primaryFocus?.unfocus();
      }
      _leftAt = null;
    } else if (state != AppLifecycleState.inactive && !_asking) {
      _leftAt ??= DateTime.now();
    }
    // На Android снимок экрана в списке приложений запрещает само окно.
    covered =
        !visible && !_asking && defaultTargetPlatform == TargetPlatform.iOS;
    notifyListeners();
  }

  /// Под замком и под звонком кнопка «Назад» не листает спрятанные экраны:
  /// звонок она сворачивает.
  @override
  Future<bool> didPopRoute() async {
    if (locked) return true;
    final calls = Calls.instance;
    if (calls.current == null || calls.minimized) return false;
    calls.minimize();
    return true;
  }
}
