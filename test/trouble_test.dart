import 'package:flutter_test/flutter_test.dart';
import 'package:family_messenger/trouble.dart';

void main() {
  test('В отчёте нет имён, ссылок и ключей', () {
    final line = hidePrivate(
      r'Не ушло @igor:1-2-3-4.sslip.io в !abc:srv.io https://srv.io/x?token=1 '
      'syt_aWdvcg_abcdefghijklmnopqrst_12 SocketException',
    );
    expect(line, isNot(contains('igor')));
    expect(line, isNot(contains('srv')));
    expect(line, isNot(contains('syt_')));
    expect(line, contains('SocketException'));
  });
}
