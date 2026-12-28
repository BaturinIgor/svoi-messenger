import 'dart:convert';

import 'package:family_messenger/trust.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('первый ключ запоминается, замена останавливает отправку', () {
    final book = TrustBook();
    expect(
      book.check('чат', {'мама': 'k1', 'я': 'm'}, opened: true).ok,
      isTrue,
    );
    expect(
      book.check('чат', {'мама': 'k1', 'я': 'm'}, opened: true).ok,
      isTrue,
    );
    expect(book.check('чат', {'мама': 'k2', 'я': 'm'}, opened: true).changed, {
      'мама',
    });
    // Повторная проверка не должна молча принять новый ключ.
    expect(book.check('чат', {'мама': 'k2', 'я': 'm'}, opened: true).changed, {
      'мама',
    });
    // И в другом чате тоже.
    expect(book.check('другой', {'мама': 'k2'}, opened: true).changed, {
      'мама',
    });
    book.acceptKey('мама', 'k2');
    expect(
      book.check('чат', {'мама': 'k2', 'я': 'm'}, opened: true).ok,
      isTrue,
    );
  });

  test('пропавший ключ считается подменой, а ещё не созданный нет', () {
    final book = TrustBook();
    expect(book.check('чат', {'папа': null}, opened: true).ok, isTrue);
    expect(book.check('чат', {'папа': 'k'}, opened: true).ok, isTrue);
    expect(book.check('чат', {'папа': null}, opened: true).changed, {'папа'});
  });

  test('новый человек в знакомом чате требует согласия', () {
    final book = TrustBook()..expect('семья', ['я', 'мама']);
    expect(
      book.check('семья', {
        'я': 'a',
        'мама': 'b',
        'чужой': 'c',
      }, opened: true).newcomers,
      {'чужой'},
    );
    book.acceptPerson('семья', 'чужой');
    expect(
      book.check('семья', {
        'я': 'a',
        'мама': 'b',
        'чужой': 'c',
      }, opened: true).ok,
      isTrue,
    );
  });

  test('сверка сбрасывается при смене ключа и переживает сохранение', () {
    var book = TrustBook()..setVerified('мама', 'k1', true);
    book.check('чат', {'мама': 'k1'}, opened: true);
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
    book.check('!a', {'@mama': 'K'}, opened: true);
    expect(book.mayRead('@mama', 'K'), isTrue);
    expect(book.mayRead('@mama', 'другой'), isFalse);
  });

  test('группа, созданная не здесь, ждёт согласия на каждого', () {
    final book = TrustBook()..expect('!g', {'@я'});
    final people = {'@я': 'M', '@мама': 'K', '@чужой': 'X'};
    final first = book.check('!g', people, opened: true, me: '@я');
    expect(first.newcomers, {'@мама', '@чужой'});
    expect(book.mayRead('@чужой', 'X'), isFalse);
    expect(book.mayRead('@мама', 'K'), isFalse);
    book.acceptPerson('!g', '@мама');
    final second = book.check('!g', people, opened: true, me: '@я');
    expect(second.newcomers, {'@чужой'});
    expect(book.mayRead('@мама', 'K'), isTrue);
    expect(book.mayRead('@чужой', 'X'), isFalse);
  });

  test('после обновления прежние родные остаются своими', () {
    final old = TrustBook()..check('!a', {'@mama': 'K'}, opened: true);
    final json = old.toJson()..remove('opened');
    expect(TrustBook.fromJson(json).mayRead('@mama', 'K'), isTrue);
  });

  test('свой ключ с сервера не закрепляется, а неоткрытый чат не готов', () {
    final book = TrustBook();
    book.check('!a', {'@я': 'M', '@мама': 'K'}, opened: false, me: '@я');
    expect(book.isPinned('@я', 'M'), isFalse);
    expect(book.isOpened('!a'), isFalse);
    book.acceptKey('@я', 'M');
    book.check('!a', {'@я': 'M', '@мама': 'K'}, opened: true, me: '@я');
    expect(book.isOpened('!a'), isTrue);
  });

  test('вышедший из чата по возвращении снова новый', () {
    final book = TrustBook()..expect('!g', {'@я', '@мама', '@гость'});
    final all = {'@я': 'M', '@мама': 'K', '@гость': 'G'};
    expect(book.check('!g', all, opened: true, me: '@я').ok, isTrue);
    final without = {'@я': 'M', '@мама': 'K'};
    book.check('!g', without, opened: true, me: '@я', gone: ['@гость']);
    expect(book.check('!g', all, opened: true, me: '@я').newcomers, {'@гость'});
  });

  test('неполный список сразу после создания группы никого не забывает', () {
    final book = TrustBook()..expect('!g', {'@я', '@мама', '@аня'});
    // Приглашения ещё не дошли до телефона: в списке только хозяин.
    expect(book.check('!g', {'@я': 'M'}, opened: true, me: '@я').ok, isTrue);
    final all = {'@я': 'M', '@мама': 'K', '@аня': 'A'};
    expect(book.check('!g', all, opened: true, me: '@я').ok, isTrue);
  });

  test('вышедшему верят, только если он был принят в чат', () {
    final book = TrustBook()..expect('семья', ['я', 'мама', 'дед']);
    expect(book.wasPerson('семья', 'дед'), isFalse);
    book.check(
      'семья',
      {'я': 'k0', 'мама': 'k1'},
      opened: true,
      me: 'я',
      gone: ['дед', 'чужой'],
    );
    expect(book.hasPerson('семья', 'дед'), isFalse);
    expect(book.wasPerson('семья', 'дед'), isTrue);
    // Сервер написал «вышел» про того, кого в чате никогда не было.
    expect(book.wasPerson('семья', 'чужой'), isFalse);
    final again = TrustBook.fromJson(
      jsonDecode(jsonEncode(book.toJson())) as Map<String, Object?>,
    );
    expect(again.wasPerson('семья', 'дед'), isTrue);
    again.acceptPerson('семья', 'дед');
    expect(again.wasPerson('семья', 'дед'), isFalse);
  });

  test('группа, где остался один человек, личным чатом не становится', () {
    final book = TrustBook()..expect('семья', ['я', 'мама', 'дед']);
    book.check(
      'семья',
      {'я': 'k0', 'мама': 'k1'},
      opened: true,
      me: 'я',
      gone: ['дед'],
    );
    // Сервер пометил остаток группы личным чатом.
    book.markPair('семья');
    expect(book.soleOther('семья', 'я'), isNull);

    book
      ..expect('личный', ['я', 'мама'])
      ..markPair('личный');
    expect(book.soleOther('личный', 'я'), 'мама');
    final again = TrustBook.fromJson(
      jsonDecode(jsonEncode(book.toJson())) as Map<String, Object?>,
    );
    expect(again.soleOther('личный', 'я'), 'мама');
    expect(again.soleOther('семья', 'я'), isNull);
  });

  test('книга прежней версии помнит личные чаты', () {
    final json = (TrustBook()..expect('личный', ['я', 'мама'])).toJson()
      ..remove('pairs');
    final book = TrustBook.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    );
    expect(book.soleOther('личный', 'я'), 'мама');
  });
}
