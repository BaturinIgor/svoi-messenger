import 'dart:convert';

import 'package:family_messenger/trust.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('первый ключ запоминается, замена останавливает отправку', () {
    final book = TrustBook();
    expect(book.check('чат', {'мама': 'k1', 'я': 'm'}).ok, isTrue);
    expect(book.check('чат', {'мама': 'k1', 'я': 'm'}).ok, isTrue);
    expect(book.check('чат', {'мама': 'k2', 'я': 'm'}).changed, {'мама'});
    // Повторная проверка не должна молча принять новый ключ.
    expect(book.check('чат', {'мама': 'k2', 'я': 'm'}).changed, {'мама'});
    // И в другом чате тоже.
    expect(book.check('другой', {'мама': 'k2'}).changed, {'мама'});
    book.acceptKey('мама', 'k2');
    expect(book.check('чат', {'мама': 'k2', 'я': 'm'}).ok, isTrue);
  });

  test('пропавший ключ считается подменой, а ещё не созданный нет', () {
    final book = TrustBook();
    expect(book.check('чат', {'папа': null}).ok, isTrue);
    expect(book.check('чат', {'папа': 'k'}).ok, isTrue);
    expect(book.check('чат', {'папа': null}).changed, {'папа'});
  });

  test('новый человек в знакомом чате требует согласия', () {
    final book = TrustBook()..expect('семья', ['я', 'мама']);
    expect(
      book.check('семья', {'я': 'a', 'мама': 'b', 'чужой': 'c'}).newcomers,
      {'чужой'},
    );
    book.acceptPerson('семья', 'чужой');
    expect(
      book.check('семья', {'я': 'a', 'мама': 'b', 'чужой': 'c'}).ok,
      isTrue,
    );
  });

  test('сверка сбрасывается при смене ключа и переживает сохранение', () {
    var book = TrustBook()..setVerified('мама', 'k1', true);
    book.check('чат', {'мама': 'k1'});
    book = TrustBook.fromJson(
      jsonDecode(jsonEncode(book.toJson())) as Map<String, Object?>,
    );
    expect(book.isVerified('мама', 'k1'), isTrue);
    expect(book.isVerified('мама', 'k2'), isFalse);
    expect(book.isChanged('мама', 'k2'), isTrue);
    book.acceptKey('мама', 'k2');
    expect(book.isVerified('мама', 'k2'), isFalse);
  });

  test('код сверки одинаков у обоих и меняется при подмене', () {
    final code = safetyCode('@a:s', 'k1', '@b:s', 'k2');
    expect(code, safetyCode('@b:s', 'k2', '@a:s', 'k1'));
    expect(code, matches(RegExp(r'^\d{5}( \d{5}){5}$')));
    expect(code, isNot(safetyCode('@a:s', 'k1', '@b:s', 'k3')));
    expect(code, isNot(safetyCode('@a:s', 'k3', '@b:s', 'k2')));
  });

  test('владелец устройства запоминается и не меняется молча', () {
    var book = TrustBook()..rememberDevice('ключ', '@mama:s');
    book = TrustBook.fromJson(
      jsonDecode(jsonEncode(book.toJson())) as Map<String, Object?>,
    );
    expect(book.ownerOf('ключ'), '@mama:s');
    book.rememberDevice('ключ', '@chuzhoy:s');
    expect(book.ownerOf('ключ'), '@mama:s');
  });

  test('от кого пришёл ключ сообщений, помнится после сохранения', () {
    final book = TrustBook()..rememberBackdated('письмо');
    expect(book.rememberReceived('чат', 's1', 'мама'), isTrue);
    expect(book.rememberReceived('чат', 's1', 'мама'), isFalse);
    final again = TrustBook.fromJson(
      jsonDecode(jsonEncode(book.toJson())) as Map<String, Object?>,
    );
    expect(again.receivedFrom('чат', 's1'), 'мама');
    expect(again.receivedFrom('другой', 's1'), isNull);
    expect(again.isBackdated('письмо'), isTrue);
    expect(again.isBackdated('другое'), isFalse);
  });

  test('чат, который завёл сервер, не даёт права читать переписку', () {
    final book = TrustBook();
    book.check('!a', {'@mama': 'K'}, opened: false);
    expect(book.isPinned('@mama', 'K'), isTrue);
    expect(book.mayRead('@mama', 'K'), isFalse);
    book.check('!a', {'@mama': 'K'});
    expect(book.mayRead('@mama', 'K'), isTrue);
    expect(book.mayRead('@mama', 'другой'), isFalse);
  });

  test('после обновления прежние родные остаются своими', () {
    final old = TrustBook()..check('!a', {'@mama': 'K'});
    final json = old.toJson()..remove('opened');
    expect(TrustBook.fromJson(json).mayRead('@mama', 'K'), isTrue);
  });
}
