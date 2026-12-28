import 'dart:async';

import 'package:matrix/matrix.dart';

import 'phone.dart';
import 'prefs.dart';

/// «Без звука» на время. Человек глушит семейную группу на вечер и забывает:
/// без срока бабушка неделю не слышала бы сообщений.
///
/// На iPhone срок держит служба уведомлений на сервере: закрытое приложение
/// само звук не вернёт. Где служба этого не умеет, срок хранит телефон, и
/// звук возвращается, когда приложение открыто или работает в фоне.
class Quiet {
  static Timer? _timer;

  static int get _now => DateTime.now().millisecondsSinceEpoch;

  /// Срок держит сервер, и он ещё не вышел.
  static bool _soft(Room room) =>
      Prefs.instance.quietSoft.contains(room.id) &&
      (Prefs.instance.quietUntil[room.id] ?? 0) > _now;

  static bool isMuted(Room room) =>
      room.pushRuleState == PushRuleState.dontNotify || _soft(room);

  /// До какого времени чат без звука. null: пока человек сам не включит.
  static DateTime? until(Room room) {
    final at = Prefs.instance.quietUntil[room.id];
    return at == null || !isMuted(room)
        ? null
        : DateTime.fromMillisecondsSinceEpoch(at);
  }

  /// Звук вернётся только когда человек откроет приложение: сервер срок
  /// держать не умеет, а iPhone закрытое приложение не будит.
  static bool needsOpening(Room room) =>
      Phone.ios &&
      until(room) != null &&
      !Prefs.instance.quietSoft.contains(room.id);

  static Future<void> mute(Room room, Duration? time) async {
    if (time != null) {
      final at = DateTime.now().add(time).millisecondsSinceEpoch;
      if (await Phone.instance.quiet(room.id, at)) {
        return Prefs.instance.setQuiet(room.id, at, soft: true);
      }
      await room.setPushRuleState(PushRuleState.dontNotify);
      return Prefs.instance.setQuiet(room.id, at);
    }
    await room.setPushRuleState(PushRuleState.dontNotify);
    Prefs.instance.setQuiet(room.id, null);
  }

  static Future<void> unmute(Room room) async {
    if (Prefs.instance.quietSoft.contains(room.id)) {
      // Не дошло до сервера: срок там кончится сам, а человек пусть
      // попробует ещё раз.
      if (!await Phone.instance.quiet(room.id, 0)) {
        throw StateError('служба уведомлений не ответила');
      }
    }
    if (room.pushRuleState == PushRuleState.dontNotify) {
      await room.setPushRuleState(PushRuleState.notify);
    }
    Prefs.instance.setQuiet(room.id, null);
  }

  /// Раз в минуту возвращает звук чатам, у которых вышел срок.
  static void listen(Client client) {
    _timer?.cancel();
    _timer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(wake(client)),
    );
    unawaited(wake(client));
  }

  static Future<void> wake(Client client) async {
    if (!client.isLogged()) return;
    for (final MapEntry(key: id, value: at)
        in Prefs.instance.quietUntil.entries.toList()) {
      if (at > _now) continue;
      final room = client.getRoomById(RoomId(id));
      try {
        if (room != null &&
            !Prefs.instance.quietSoft.contains(id) &&
            room.pushRuleState == PushRuleState.dontNotify) {
          await room.setPushRuleState(PushRuleState.notify);
        }
        Prefs.instance.setQuiet(id, null);
      } catch (e) {
        // Нет связи: попробуем через минуту.
        Logs().w('Звук чата не вернулся', e);
      }
    }
  }
}
