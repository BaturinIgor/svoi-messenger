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

  /// Переливы своих сообщений: верх и низ экрана. Белый текст читается на
  /// каждом.
  static const flows = [
    [Color(0xFF7C5CF0), Color(0xFF2F69E6)],
    [Color(0xFFA045E8), Color(0xFF6440DC)],
    [Color(0xFFD63A72), Color(0xFF9A3FC4)],
    [Color(0xFF0D7F66), Color(0xFF1B68A6)],
    [Color(0xFFC04C16), Color(0xFFB12F62)],
    [Color(0xFF5B5F70), Color(0xFF3A3D4B)],
  ];
  static final bubbles = [for (final [a, b] in flows) Color.lerp(a, b, .6)!];

  /// Фоны чата: у каждого есть светлая и тёмная картинка.
  static const walls = ['silk', 'glass', 'mint', 'rose', 'pearl'];
  static const wallNames = ['Шёлк', 'Стекло', 'Мята', 'Роза', 'Жемчуг'];

  static const bubbleNames = [
    'Индиго',
    'Фиолетовый',
    'Малиновый',
    'Зелёный',
    'Рыжий',
    'Графит',
  ];
  static const reactions = ['❤️', '👍', '😂', '😮', '😢', '🔥'];

  /// Из чего можно собрать свой ряд реакций.
  static const allReactions = [
    ...reactions,
    '🥰', '😍', '😘', '🤗', '😊', '🎉', //
    '👏', '🙏', '💪', '👌', '👎', '🤔',
    '😱', '😡', '😭', '🤣', '💐', '☕',
  ];
  static const rowLimit = 6;

  /// Скругление сообщений: круглые, мягкие, строгие.
  static const corners = [22.0, 14.0, 7.0];

  /// Что считать ночью у родных: с какого и до какого часа.
  static const nights = [(22, 8), (23, 7), (0, 6)];

  ThemeMode theme = ThemeMode.system;

  /// Простой режим для старших: крупные лица и две кнопки под каждым.
  bool simple = false;

  /// В простом режиме буквы не мельче, чем на четверть крупнее обычных.
  double get shownText => simple && textScale < 1.25 ? 1.25 : textScale;
  int bubble = 0;
  bool picture = true;
  int wall = 0;

  /// Объёмные эмодзи вместо тех, что в телефоне.
  bool richEmoji = false;
  List<String>? get emojiFont => richEmoji ? const ['SvoiEmoji'] : null;
  double textScale = 1;

  /// Реакция двойным касанием. Пустая строка: двойное касание выключено.
  String quickReaction = reactions.first;
  List<String> reactionRow = reactions;
  bool boldText = false;

  /// Без движения на экране: кого-то анимации укачивают.
  bool calm = false;
  int corner = 0;
  bool denseList = false;
  bool listPreview = true;

  /// Раздел, который открывается первым.
  int startTab = 0;
  bool enterSends = false;
  bool swipeReply = true;

  /// «Дошло до телефона» и «Прочитано» ещё и словами под последним сообщением.
  /// Ключ новый: по просьбе семьи слова выключены у всех, остались галочки.
  bool statusWords = false;
  bool touch = true;

  /// Загрузка фото в ленте: 0 всегда, 1 только по Wi-Fi, 2 по касанию.
  int photoLoad = 0;

  /// Отправка фото: 0 экономно, 1 обычное, 2 лучшее.
  int photoQuality = 1;

  /// Вопрос перед звонком: 0 ночью у родных, 1 всегда, 2 никогда. Перед
  /// звонком всей группе вопрос есть при любом выборе.
  int askCall = 0;
  int night = 1;
  bool callSaver = false;
  bool speakerFirst = false;

  /// Видят ли родные «в сети» и когда я заходил.
  bool showOnline = true;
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

  /// Настройки не прочитались. Записать сейчас значило бы стереть имена
  /// родных, папки и черновики пустыми значениями.
  bool _shut = false;

  Future<void> load() async {
    final String? saved;
    try {
      saved = await secureStore.read(key: _place);
      _shut = false;
    } catch (_) {
      // Хранилище ещё закрыто: телефон не разблокировали после включения.
      _shut = true;
      return;
    }
    try {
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
    simple = take('simple', false);
    bubble = take('bubble', 0, (int i) => i >= 0 && i < bubbles.length);
    picture = take('picture', true);
    richEmoji = take('emoji3d', false);
    wall = take('wall', 0, (int i) => i >= 0 && i < walls.length);
    textScale = take<num>('text', 1, (v) => v >= .8 && v <= 1.6).toDouble();
    quickReaction = take(
      'reaction',
      reactions.first,
      (String e) => e.isEmpty || allReactions.contains(e),
    );
    final row = take<List<Object?>>(
      'row',
      const [],
    ).whereType<String>().where(allReactions.contains).toSet().take(rowLimit);
    reactionRow = row.isEmpty ? reactions : row.toList();
    boldText = take('bold', false);
    calm = take('calm', false);
    corner = take('corner', 0, (int i) => i >= 0 && i < corners.length);
    denseList = take('dense', false);
    listPreview = take('preview', true);
    startTab = take('tab', 0, (int i) => i >= 0 && i < 3);
    enterSends = take('enter', false);
    swipeReply = take('swipe', true);
    statusWords = take('words_under', false);
    touch = take('touch', true);
    photoLoad = take('photoLoad', 0, (int i) => i >= 0 && i < 3);
    photoQuality = take('photoQuality', 1, (int i) => i >= 0 && i < 3);
    askCall = take('askCall', 0, (int i) => i >= 0 && i < 3);
    night = take('night', 1, (int i) => i >= 0 && i < nights.length);
    callSaver = take('callSaver', false);
    speakerFirst = take('speaker', false);
    showOnline = take('online', true);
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
    'simple': simple,
    'bubble': bubble,
    'picture': picture,
    'wall': wall,
    'emoji3d': richEmoji,
    'text': textScale,
    'reaction': quickReaction,
    'row': reactionRow,
    'bold': boldText,
    'calm': calm,
    'corner': corner,
    'dense': denseList,
    'preview': listPreview,
    'tab': startTab,
    'enter': enterSends,
    'swipe': swipeReply,
    'words_under': statusWords,
    'touch': touch,
    'photoLoad': photoLoad,
    'photoQuality': photoQuality,
    'askCall': askCall,
    'night': night,
    'callSaver': callSaver,
    'speaker': speakerFirst,
    'online': showOnline,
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

  /// Личные записи человека: к виду и поведению приложения не относятся.
  static const _personal = {
    'stickers', 'emoji', 'drafts', 'quiet', 'quietSoft', //
    'inviteNames', 'nicknames', 'folders', //
    'text',
  };

  /// Все настройки как в новом приложении. Имена, папки, черновики и размер
  /// текста остаются: без крупных букв человек не нашёл бы, где их вернуть.
  void reset() => change(
    () => read({
      for (final MapEntry(:key, :value) in toJson().entries)
        if (_personal.contains(key)) key: value,
    }),
  );

  void toggleReaction(String emoji) => change(() {
    if (reactionRow.contains(emoji)) {
      // Меньше трёх в ряду незачем: проще выбрать другую.
      if (reactionRow.length > 3) {
        reactionRow = [...reactionRow.where((e) => e != emoji)];
      }
    } else {
      reactionRow = [
        ...reactionRow.skip(reactionRow.length < rowLimit ? 0 : 1),
        emoji,
      ];
    }
  });

  void _save() => unawaited(
    _shut
        ? load()
        : secureStore
              .write(key: _place, value: jsonEncode(toJson()))
              .catchError((Object _) {}),
  );

  /// Читает настройки ещё раз, если при запуске хранилище было закрыто.
  Future<void> loadAgain() async {
    if (_shut) await load();
  }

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
    ].take(32).toList(),
  );

  void usedSticker(String id) => change(
    () => recentStickers = [
      id,
      ...recentStickers.where((s) => s != id),
    ].take(recentLimit).toList(),
  );
}
