import 'package:family_messenger/links.dart';
import 'package:family_messenger/media.dart';
import 'package:family_messenger/voice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Ссылка отделяется от текста и знаков', () {
    final pieces = findLinks('Смотри (https://ya.ru/a?b=1). И www.kino.ru, да');
    expect(
      [
        for (final p in pieces)
          if (p.link != null) p.text,
      ],
      ['https://ya.ru/a?b=1', 'www.kino.ru'],
    );
    expect(pieces.map((p) => p.text).join(), contains('). И '));
    expect(findLinks('https://ru.wikipedia.org/wiki/Мир_(город)').length, 1);
    expect(findLinks('просто текст').single.link, isNull);
  });

  test('Имя чужого файла не уводит из папки', () {
    expect(Media.safeName('../../etc/passwd'), 'passwd');
    expect(Media.safeName(r'C:\дом\смета.pdf'), 'смета.pdf');
    expect(Media.safeName('..'), isNot(contains('.')));
    expect(Media.safeName('${'а' * 200}.pdf'), endsWith('.pdf'));
    expect(Media.safeName('${'а' * 200}.pdf').length, lessThanOrEqualTo(80));
  });

  test('Рисунок громкости всегда одной ширины', () {
    for (final n in [1, 7, 40, 41, 999]) {
      expect(Voice.squeeze(List.generate(n, (i) => i)).length, Voice.bars);
    }
  });
}
