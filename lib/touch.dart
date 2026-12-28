import 'package:flutter/services.dart';

import 'prefs.dart';

/// Отклик вибрацией на касания. Кому она мешает, выключает её в настройках.
abstract class Touch {
  static Future<void> _run(Future<void> Function() buzz) async {
    if (Prefs.instance.touch) await buzz();
  }

  static Future<void> click() => _run(HapticFeedback.selectionClick);
  static Future<void> light() => _run(HapticFeedback.lightImpact);
  static Future<void> medium() => _run(HapticFeedback.mediumImpact);
}
