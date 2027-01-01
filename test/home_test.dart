import 'package:family_messenger/home.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Адрес находится, как бы его ни скопировали', () {
    for (final text in [
      'chat.example.org',
      ' https://chat.example.org/ \n',
      '@olga.p · chat.example.org',
      'Chat.Example.org',
    ]) {
      expect(Home.hostIn(text), 'chat.example.org', reason: text);
    }
    expect(
      Home.hostIn('10-0-0-1.example.org:8448'),
      '10-0-0-1.example.org:8448',
    );
    expect(Home.hostIn(''), null);
  });
}
