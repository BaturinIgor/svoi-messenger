import 'package:family_messenger/news.dart';
import 'package:family_messenger/trouble.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Последняя версия сверху и описана', () {
    expect(News.releases.first.version, appVersion);
    final all = [for (final r in News.releases) r.version];
    for (var i = 1; i < all.length; i++) {
      expect(News.after(all[i]), all.take(i).toSet());
    }
  });
  test('Кто новостей не видел, тому новая последняя', () {
    expect(News.after(null), {appVersion});
    expect(News.after(appVersion), isEmpty);
    expect(News.after('1.8.10').contains('1.8.9'), isFalse);
  });
}
