import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

import 'calls.dart';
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
  DateTime? _leftAt;

  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    if (kIsWeb) return;
    available = await _supported();
    enabled = available && await _wanted();
    locked = enabled;
    notifyListeners();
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
    if (!available || await secureStore.read(key: _place) != null) return;
    await _write(true);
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
  Future<bool> confirmIfEnabled(String reason) async =>
      !enabled || await confirm(reason);

  Future<bool> confirm(String reason) async {
    if (_asking) return false;
    _asking = true;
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
    } catch (_) {
      return false;
    } finally {
      _asking = false;
      _leftAt = null;
    }
  }

  Future<void> unlock() async {
    if (!locked) return;
    // Человек убрал блокировку с телефона: впустить можно, проверять нечем.
    final open = !await _supported() || await confirm('Открыть «Свои»');
    if (!open) return;
    locked = false;
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = state == AppLifecycleState.resumed;
    if (visible) {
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
