import 'package:flutter/services.dart';

/// Сервер семьи, вложенный при сборке. Код открыт для всех, поэтому в нём
/// файл пустой, а адрес попадает только в готовое приложение.
abstract class Home {
  static String server = '';

  static Future<void> load() async {
    try {
      server = hostIn(await rootBundle.loadString('assets/home.txt')) ?? '';
    } catch (_) {
      // Без вложенного адреса его спросит экран входа.
    }
  }

  /// Адрес из строки: её могли скопировать вместе с логином или «https://».
  static String? hostIn(String text) => RegExp(
    r'(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z0-9-]*[a-z0-9](?::\d+)?',
  ).allMatches(text.toLowerCase()).lastOrNull?.group(0);
}
