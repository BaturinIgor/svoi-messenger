import 'emoji_data.dart';

/// Эмодзи и всё, что о нём известно.
class Emoji {
  final String text;

  /// Можно ли сменить тон кожи и есть ли мужской и женский вид.
  final bool toned;
  final bool gendered;
  final List<String> _words;
  const Emoji._(this.text, this.toned, this.gendered, this._words);

  static const titles = [
    'Смайлы и люди',
    'Животные и природа',
    'Еда и напитки',
    'Занятия',
    'Поездки и места',
    'Предметы',
    'Символы',
    'Флаги',
  ];

  static final List<List<Emoji>> groups = [
    for (final group in emojiData)
      [for (final line in group.trim().split('\n')) _read(line)],
  ];

  /// Чего нет в шрифте старого Android: вместо них были бы пустые квадраты.
  static Set<String> absent = const {};

  static List<List<Emoji>> get shown => absent.isEmpty
      ? groups
      : [
          for (final group in groups)
            [
              for (final e in group)
                if (!absent.contains(e.text)) e,
            ],
        ];

  static Emoji _read(String line) {
    final [text, marks, words] = line.split('|');
    return Emoji._(
      text,
      marks.contains('t'),
      marks.contains('g'),
      _plain(words).split(' '),
    );
  }

  static String _plain(String text) =>
      text.toLowerCase().replaceAll('ё', 'е').trim();

  /// Каждое набранное слово должно начинать какое-нибудь слово из описания.
  static List<Emoji> find(String typed) {
    final asked = _plain(typed).split(RegExp(r'\s+'));
    return [
      for (final group in shown)
        for (final e in group)
          if (asked.every((a) => e._words.any((w) => w.startsWith(a)))) e,
    ];
  }

  static final _byText = {
    for (final group in groups)
      for (final e in group) e.text: e,
  };

  static const _man = '\u200d\u2642\ufe0f';
  static const _woman = '\u200d\u2640\ufe0f';

  /// Ряды для долгого нажатия: обычный, женский и мужской, в каждом все тона.
  static List<List<String>> variants(String text) {
    final e = _byText[text];
    if (e == null || !e.toned && !e.gendered) return const [];
    return [
      for (final who in [
        '',
        if (e.gendered) ...[_woman, _man],
      ])
        [
          for (final tone in [
            '',
            if (e.toned)
              for (var t = 0x1f3fb; t <= 0x1f3ff; t++) String.fromCharCode(t),
          ])
            _painted(text, tone) + who,
        ],
    ];
  }

  static String _painted(String text, String tone) {
    if (tone.isEmpty) return text;
    final first = String.fromCharCode(text.runes.first);
    final rest = text.substring(first.length);
    // Тон кожи заменяет собой пометку «цветной значок».
    return first +
        tone +
        (rest.startsWith('\ufe0f') ? rest.substring(1) : rest);
  }
}
