import 'package:family_messenger/stickers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('наборы собираются из файлов по порядку, лишнее отбрасывается', () {
    final packs = Stickers.arrange([
      'assets/stickers/dogs/10.webp',
      'assets/stickers/dogs/2.webp',
      'assets/stickers/cute/1.webp',
      'assets/stickers/unknown/1.webp',
      'assets/sounds/ring.mp3',
    ]);
    expect(packs.map((p) => p.title), ['Тюленёнок', 'Корги']);
    expect(packs.last.stickers, ['dogs/2', 'dogs/10']);
  });
}
