import 'package:family_messenger/prefs.dart';
import 'package:family_messenger/reactions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'настройки переживают запись и чтение, чужие значения отбрасываются',
    () {
      final prefs = Prefs.instance
        ..read({
          'bubble': 99,
          'text': 1.3,
          'lock': 7,
          'reaction': 'x',
          'read': false,
          'stickers': [for (var i = 0; i < 40; i++) 'dogs/$i'],
        });
      expect(prefs.bubble, 0);
      expect(prefs.textScale, 1.3);
      expect(prefs.lockMinutes, 1);
      expect(prefs.quickReaction, '❤️');
      expect(prefs.showRead, isFalse);
      expect(prefs.recentStickers, hasLength(15));
      expect((prefs..read(prefs.toJson())).textScale, 1.3);
    },
  );

  test('сброс возвращает вид, но не трогает имена и папки', () {
    final prefs = Prefs.instance
      ..read({
        'corner': 2,
        'askCall': 9,
        'row': ['👍', 'x', '🎉', '🙏'],
        'reaction': '',
      })
      ..nicknames = {'@olga:дом': 'Мама'};
    expect(prefs.corner, 2);
    expect(prefs.askCall, 0);
    expect(prefs.reactionRow, ['👍', '🎉', '🙏']);
    expect(prefs.quickReaction, '');
    prefs.toggleReaction('👍');
    expect(prefs.reactionRow, hasLength(3));
    prefs.reset();
    expect(prefs.corner, 0);
    expect(prefs.quickReaction, '❤️');
    expect(prefs.reactionRow, Prefs.reactions);
    expect(prefs.nicknames, {'@olga:дом': 'Мама'});
  });

  test('считается последняя реакция человека, пустая её убирает', () {
    final result = Reactions.collect([
      (sender: 'mama', target: 'a', emoji: '👍'),
      (sender: 'mama', target: 'a', emoji: '❤️'),
      (sender: 'papa', target: 'a', emoji: ''),
      (sender: 'papa', target: 'a', emoji: '🔥'),
      (sender: 'papa', target: 5, emoji: '🔥'),
    ]);
    expect(result, {
      'a': {'mama': '👍'},
    });
  });
}
