import 'package:family_messenger/session.dart';
import 'package:family_messenger/ui/welcome.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('приглашение понимается в любом виде', () {
    for (final text in [
      'dom.example/abcd-1234',
      ' https://Dom.example/abcd-1234 ',
      'https://dom.example/#abcd-1234',
      'Привет! Вот приглашение: dom.example/abcd-1234 Жду тебя',
      'Ставь apps.apple.com/app и вставь dom.example/abcd-1234.',
    ]) {
      final invite = Invite.parse(text);
      expect(invite?.server, 'dom.example', reason: text);
      expect(invite?.code, 'abcd-1234', reason: text);
    }
  });

  test('приглашение несёт логин пригласившего', () {
    for (final text in [
      'dom.example/abcd-1234/igor',
      'Вставь это сообщение целиком:\n\nhttps://dom.example/abcd-1234/Igor.',
    ]) {
      final invite = Invite.parse(text);
      expect(invite?.server, 'dom.example', reason: text);
      expect(invite?.code, 'abcd-1234', reason: text);
      expect(invite?.from, 'igor', reason: text);
    }
    expect(Invite.parse('dom.example/abcd-1234')?.from, isNull);
    expect(Invite.parse('dom.example/abcd/tetya.gulnar')?.from, 'tetya.gulnar');
  });

  test('код без адреса сервера не принимается', () {
    expect(Invite.parse('abcd-1234'), isNull);
    expect(Invite.parse('dom.example/'), isNull);
    expect(Invite.parse(''), isNull);
  });

  test('логин получается из русского и казахского имени', () {
    expect(loginFromName('Тётя Гүлнар'), 'tetya.gulnar');
    expect(loginFromName('Igor'), 'igor');
  });

  test('Заметка с адресом, логином и ключом раскладывается по полям', () {
    const note =
        'Свои\nАдрес сервера: dom.example\nЛогин: babushka\n'
        'Ключ восстановления: EsTc abcd\nПароль записан отдельно';
    expect(noteIn(note), (server: 'dom.example', login: 'babushka'));
    expect(noteIn('Логин: anya\nАдрес сервера: dom.example:8448'), (
      server: 'dom.example:8448',
      login: 'anya',
    ));
    expect(noteIn('dom.example/abcd-1234'), isNull);
  });
}
