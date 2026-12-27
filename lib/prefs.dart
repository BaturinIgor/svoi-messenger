import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'store.dart';

/// Настройки этого телефона. Меняются сразу, хранятся одной записью.
class Prefs extends ChangeNotifier {
  Prefs._();
  static final instance = Prefs._();

  static const _place = 'settings';
  static const recentLimit = 15;

  /// На всех этих цветах белый текст хорошо читается.
  static const bubbles = [
    Color(0xFF2B4BF2),
    Color(0xFF7A3FE0),
    Color(0xFFC2326F),
    Color(0xFF14785A),
    Color(0xFFB04A0E),
    Color(0xFF3B4468),
  ];
  static const bubbleNames = [
    'Кобальт',
    'Фиолетовый',
    'Малиновый',
    'Зелёный',
    'Рыжий',
    'Графит',
  ];
  static const reactions = ['❤️', '👍', '😂', '😮', '😢', '🔥'];

  ThemeMode theme = ThemeMode.system;
  int bubble = 0;
  bool picture = true;
  double textScale = 1;
  String quickReaction = reactions.first;
  bool showRead = true;
  bool showTyping = true;
  bool ringtone = true;
  int lockMinutes = 1;
  List<String> recentStickers = const [];

  /// Недописанные сообщения по чатам.
  Map<String, String> drafts = {};

  /// Служебные события звонков, которые сервер посчитал непрочитанными.
  Map<String, int> quiet = {};

  Color get bubbleColor => bubbles[bubble];

  Future<void> load() async {
    try {
      final saved = await secureStore.read(key: _place);
      if (saved != null) read(jsonDecode(saved) as Map<String, Object?>);
    } catch (_) {
      // Испорченная запись не повод не открыть приложение.
    }
    notifyListeners();
  }

  void read(Map<String, Object?> json) {
    T take<T>(String key, T fallback, [bool Function(T)? fits]) {
      final value = json[key];
      return value is T && (fits == null || fits(value)) ? value : fallback;
    }

    theme = ThemeMode.values[take('theme', 0, (int i) => i >= 0 && i < 3)];
    bubble = take('bubble', 0, (int i) => i >= 0 && i < bubbles.length);
    picture = take('picture', true);
    textScale = take<num>('text', 1, (v) => v >= .8 && v <= 1.6).toDouble();
    quickReaction = take('reaction', reactions.first, reactions.contains);
    showRead = take('read', true);
    showTyping = take('typing', true);
    ringtone = take('ringtone', true);
    lockMinutes = take('lock', 1, const [0, 1, 5, 30].contains);
    recentStickers = take<List<Object?>>(
      'stickers',
      const [],
    ).whereType<String>().take(recentLimit).toList();
    drafts = {
      for (final MapEntry(:key, :value) in take<Map<String, Object?>>(
        'drafts',
        const {},
      ).entries)
        if (value is String) key: value,
    };
    quiet = {
      for (final MapEntry(:key, :value) in take<Map<String, Object?>>(
        'quiet',
        const {},
      ).entries)
        if (value is int) key: value,
    };
  }

  Map<String, Object?> toJson() => {
    'theme': theme.index,
    'bubble': bubble,
    'picture': picture,
    'text': textScale,
    'reaction': quickReaction,
    'read': showRead,
    'typing': showTyping,
    'ringtone': ringtone,
    'lock': lockMinutes,
    'stickers': recentStickers,
    'drafts': drafts,
    'quiet': quiet,
  };

  void change(VoidCallback edit) {
    edit();
    notifyListeners();
    _save();
  }

  void _save() => unawaited(
    secureStore
        .write(key: _place, value: jsonEncode(toJson()))
        .catchError((Object _) {}),
  );

  /// Черновик на вид приложения не влияет, перерисовывать нечего.
  void saveDraft(String room, String text) {
    if ((drafts[room] ?? '') == text) return;
    text.trim().isEmpty ? drafts.remove(room) : drafts[room] = text;
    _save();
  }

  void addQuiet(String room) {
    quiet[room] = (quiet[room] ?? 0) + 1;
    _save();
  }

  void forgetQuiet(String room) {
    if (quiet.remove(room) != null) _save();
  }

  /// После выхода из аккаунта от человека на телефоне ничего не остаётся.
  void forgetPerson() => change(() {
    recentStickers = const [];
    drafts = {};
    quiet = {};
  });

  void usedSticker(String id) => change(
    () => recentStickers = [
      id,
      ...recentStickers.where((s) => s != id),
    ].take(recentLimit).toList(),
  );
}
