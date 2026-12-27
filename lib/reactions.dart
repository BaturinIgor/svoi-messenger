import 'package:matrix/matrix.dart';

import 'calls.dart' show CallEvents;

/// Реакции идут зашифрованными сообщениями: обычные реакции Matrix сервер
/// видит открыто и мог бы подставить свои.
abstract class Reactions {
  static const type = 'ru.svoi.reaction';

  static Map<String, Object?> content(String target, String emoji) => {
    'target': target,
    'emoji': emoji,
  };

  /// Итог для каждого сообщения: человек и его последняя реакция.
  /// [events] идут от новых к старым. Пустая реакция значит «убрал».
  static Map<String, Map<String, String>> collect(
    Iterable<({String sender, Object? target, Object? emoji})> events,
  ) {
    final result = <String, Map<String, String>>{};
    for (final (:sender, :target, :emoji) in events) {
      if (target is! String || emoji is! String || emoji.length > 16) continue;
      (result[target] ??= {}).putIfAbsent(sender, () => emoji);
    }
    for (final people in result.values) {
      people.removeWhere((_, emoji) => emoji.isEmpty);
    }
    return result;
  }

  static Future<void> send(Room room, String target, String emoji) =>
      // Из-за сердечка телефон среди ночи звенеть не должен.
      room.sendEvent({
        ...content(target, emoji),
        ...CallEvents.mark,
      }, type: type);
}
