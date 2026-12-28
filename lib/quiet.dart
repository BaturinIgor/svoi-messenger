import 'dart:async';

import 'package:matrix/matrix.dart';

import 'prefs.dart';

/// «Без звука» на время. Человек глушит семейную группу на вечер и забывает:
/// без срока бабушка неделю не слышала бы сообщений.
///
/// Срок хранит этот телефон: звук возвращается, когда приложение открыто или
/// работает в фоне после срока.
class Quiet {
  static Timer? _timer;

  static bool isMuted(Room room) =>
      room.pushRuleState == PushRuleState.dontNotify;

  /// До какого времени чат без звука. null: пока человек сам не включит.
  static DateTime? until(Room room) {
    final at = Prefs.instance.quietUntil[room.id];
    return at == null || !isMuted(room)
        ? null
        : DateTime.fromMillisecondsSinceEpoch(at);
  }

  static Future<void> mute(Room room, Duration? time) async {
    await room.setPushRuleState(PushRuleState.dontNotify);
    Prefs.instance.setQuiet(
      room.id,
      time == null ? null : DateTime.now().add(time).millisecondsSinceEpoch,
    );
  }

  static Future<void> unmute(Room room) async {
    await room.setPushRuleState(PushRuleState.notify);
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
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final MapEntry(key: id, value: at)
        in Prefs.instance.quietUntil.entries.toList()) {
      if (at > now) continue;
      final room = client.getRoomById(RoomId(id));
      try {
        if (room != null && isMuted(room)) {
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
