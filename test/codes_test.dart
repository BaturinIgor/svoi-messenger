import 'package:family_messenger/codes.dart';
import 'package:family_messenger/session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const secret = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';

  test('код входа читается обратно', () {
    const code = EntryCode('dom.example.org', 'olga', 'tok123', secret);
    final back = SvoiCode.parse(code.text);
    expect(back, isA<EntryCode>());
    expect((back! as EntryCode).text, code.text);
  });

  test('визитка читается обратно', () {
    final back = SvoiCode.parse(
      const PersonCode('dom.example.org', 'tetya.olya').text,
    );
    expect(back, isA<PersonCode>());
    expect((back! as PersonCode).login, 'tetya.olya');
  });

  test('приглашение из кода такое же, как из письма', () {
    final text = const IssuedInvite(
      'dom.example.org',
      'AbC123',
      null,
      'igor',
    ).text;
    final back = SvoiCode.parse(text);
    expect(back, isA<InviteCode>());
    expect((back! as InviteCode).invite.code, 'AbC123');
    expect((back as InviteCode).invite.from, 'igor');
  });

  test('чужие и испорченные коды не принимаются', () {
    for (final raw in [
      '',
      'https://shop.example.com/akciya',
      'svoi:who/dom.example.org',
      'svoi:who/не адрес/olga',
      'svoi:who/dom.example.org/Ольга',
      'svoi:in/dom.example.org/olga/tok',
      'svoi:in/dom.example.org/olga/tok/korotko',
      'svoi:in/dom.example.org/olga//$secret',
      'WIFI:S:dom;P:parol;;',
    ]) {
      expect(SvoiCode.parse(raw), isNull, reason: raw);
    }
  });
}
