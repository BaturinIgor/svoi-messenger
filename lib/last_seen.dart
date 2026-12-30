import 'package:matrix/matrix.dart';

/// Когда человек сам открывал приложение. Своё время сервера не годится: он
/// обновляет его при каждой фоновой связи, и спящий был бы «только что».
/// Поэтому приложение пишет время в строку статуса.
abstract class LastSeen {
  static const _sign = 'svoi:';

  /// Без времени: человек скрыл, когда заходит.
  static String write(DateTime? at) =>
      '$_sign${at?.millisecondsSinceEpoch ?? 0}';

  /// null, если времени нет: его скрыли или приложение у человека старое.
  static DateTime? of(CachedPresence presence) {
    final status = presence.statusMsg;
    if (status == null || !status.startsWith(_sign)) return null;
    final at = int.tryParse(status.substring(_sign.length)) ?? 0;
    if (at <= 0) return null;
    // Часы у телефонов расходятся: из будущего никто не заходил.
    final now = DateTime.now();
    final seen = DateTime.fromMillisecondsSinceEpoch(at);
    return seen.isAfter(now) ? now : seen;
  }
}
