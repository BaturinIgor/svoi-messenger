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
    Color(0xFF0071EB),
    Color(0xFF7A3FE0),
    Color(0xFFC2326F),
    Color(0xFF14785A),
    Color(0xFFB04A0E),
    Color(0xFF48484E),
  ];

  /// В тёмной теме «Графит» сливался с чужими сообщениями, поэтому там он
  /// светлее.
  static const bubblesDark = [
    Color(0xFF3B6CF0),
    Color(0xFF7A3FE0),
    Color(0xFFC2326F),
    Color(0xFF14785A),
    Color(0xFFB04A0E),
    Color(0xFF5E5E66),
  ];
  static const bubbleNames = [
    'Синий',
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

  /// Видят ли родные, который у меня час.
  bool showTime = true;
  bool ringtone = true;

  /// Показывать ли в уведомлении, от кого сообщение.
  bool pushNames = true;
  int lockMinutes = 1;
  List<String> recentStickers = const [];

  List<String> recentEmoji = const [];

  /// Недописанные сообщения по чатам.
  Map<String, String> drafts = {};

  /// Чаты, заглушённые на время: до какого момента (мс).
  Map<String, int> quietUntil = {};

  /// Чаты, срок тишины которых держит служба уведомлений на сервере.
  Set<String> quietSoft = {};

  /// Как хозяин телефона называет родных: «Мама», «Тётя Оля». Имена знает
  /// только этот телефон, сервер и сами родные их не видят.
  Map<String, String> nicknames = {};

  /// Папки списка чатов: название и чаты в ней. Свои на каждом телефоне.
  List<({String name, Set<String> rooms})> folders = [];

  /// Для кого выписано приглашение: по его коду. Знает только этот телефон.
  Map<String, String> inviteNames = {};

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
    showTime = take('time', true);
    ringtone = take('ringtone', true);
    pushNames = take('pushNames', true);
    lockMinutes = take('lock', 1, const [0, 1, 5, 30].contains);
    recentStickers = take<List<Object?>>(
      'stickers',
      const [],
    ).whereType<String>().take(recentLimit).toList();
    recentEmoji = take<List<Object?>>(
      'emoji',
      const [],
    ).whereType<String>().take(24).toList();
    drafts = {
      for (final MapEntry(:key, :value) in take<Map<String, Object?>>(
        'drafts',
        const {},
      ).entries)
        if (value is String) key: value,
    };
    quietUntil = {
      for (final MapEntry(:key, :value) in take<Map<String, Object?>>(
        'quiet',
        const {},
      ).entries)
        if (value is int) key: value,
    };
    quietSoft = take<List<Object?>>(
      'quietSoft',
      const [],
    ).whereType<String>().toSet();
    nicknames = {
      for (final MapEntry(:key, :value) in take<Map<String, Object?>>(
        'nicknames',
        const {},
      ).entries)
        if (value is String) key: value,
    };
    folders = [
      for (final item in take<List<Object?>>('folders', const []))
        if (item case {
          'name': final String name,
          'rooms': final List<Object?> rooms,
        })
          (name: name, rooms: rooms.whereType<String>().toSet()),
    ];
    inviteNames = {
      for (final MapEntry(:key, :value) in take<Map<String, Object?>>(
        'inviteNames',
        const {},
      ).entries)
        if (value is String) key: value,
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
    'time': showTime,
    'ringtone': ringtone,
    'lock': lockMinutes,
    'stickers': recentStickers,
    'emoji': recentEmoji,
    'drafts': drafts,
    'pushNames': pushNames,
    'quiet': quietUntil,
    'quietSoft': quietSoft.toList(),
    'inviteNames': inviteNames,
    'nicknames': nicknames,
    'folders': [
      for (final f in folders) {'name': f.name, 'rooms': f.rooms.toList()},
    ],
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

  void setQuiet(String room, int? until, {bool soft = false}) => change(() {
    until == null ? quietUntil.remove(room) : quietUntil[room] = until;
    until != null && soft ? quietSoft.add(room) : quietSoft.remove(room);
  });

  void setNickname(String user, String? name) => change(
    () => name == null || name.isEmpty
        ? nicknames.remove(user)
        : nicknames[user] = name,
  );

  /// После выхода из аккаунта от человека на телефоне ничего не остаётся.
  void forgetPerson() => change(() {
    recentStickers = const [];
    recentEmoji = const [];
    drafts = {};
    quietUntil = {};
    quietSoft = {};
    nicknames = {};
    folders = [];
    inviteNames = {};
  });

  void usedEmoji(String emoji) => change(
    () => recentEmoji = [
      emoji,
      ...recentEmoji.where((e) => e != emoji),
    ].take(24).toList(),
  );

  void usedSticker(String id) => change(
    () => recentStickers = [
      id,
      ...recentStickers.where((s) => s != id),
    ].take(recentLimit).toList(),
  );
}
