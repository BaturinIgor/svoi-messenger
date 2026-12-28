import 'package:family_messenger/emoji.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('эмодзи разложены по разделам и не повторяются', () {
    expect(Emoji.groups.length, Emoji.titles.length);
    final all = [for (final g in Emoji.groups) ...g.map((e) => e.text)];
    expect(all.length, greaterThan(1500));
    expect(all.toSet().length, all.length);
    expect(all, containsAll(['😀', '❤️', '🇰🇿', '🤌', '🫶']));
  });

  test('поиск понимает начало слова и букву ё', () {
    List<String> find(String s) => [for (final e in Emoji.find(s)) e.text];
    expect(find('сердц'), contains('❤️'));
    expect(find('Казахстан'), ['🇰🇿']);
    expect(find('ёлк'), contains('🎄'));
    expect(find('ъъъ'), isEmpty);
  });

  test('долгое нажатие даёт тона кожи, женский и мужской вид', () {
    expect(Emoji.variants('👍').single, [
      '👍',
      '👍🏻',
      '👍🏼',
      '👍🏽',
      '👍🏾',
      '👍🏿',
    ]);
    expect(Emoji.variants('🤷').length, 3);
    expect(Emoji.variants('🤷')[1].first, '🤷‍♀️');
    expect(Emoji.variants('✌️').single[1], '✌🏻');
    expect(Emoji.variants('🍕'), isEmpty);
  });

  test('Эмодзи, которых нет в шрифте телефона, не предлагаются', () {
    final first = Emoji.groups.first.first.text;
    Emoji.absent = {first};
    addTearDown(() => Emoji.absent = const {});
    expect(Emoji.shown.first.any((e) => e.text == first), isFalse);
    expect(Emoji.shown[1].length, Emoji.groups[1].length);
  });
}
