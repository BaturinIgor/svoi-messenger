import 'package:family_messenger/session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ключ находится в заметке с подписью', () {
    const key = 'EsTa 1234 5678 9abc defg hijk mnop qrst uvwx yzAB CDEF GHJK';
    final plain = key.replaceAll(' ', '');
    expect(plain.length, 48);
    expect(recoveryKeyIn('Ключ восстановления «Свои»:\n$key\n'), plain);
    expect(recoveryKeyIn(' $key '), plain);
    final numbered = [
      for (final (i, part) in key.split(' ').indexed) '${i + 1} $part',
    ].join('\n');
    expect(recoveryKeyIn(numbered), plain);
    expect(recoveryKeyIn('не ключ'), 'неключ');
  });
}
