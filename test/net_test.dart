import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:family_messenger/net.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Сервер, который запоминает порядок и отвечает по команде.
class _Slow extends http.BaseClient {
  final sizes = <int>[];
  final gates = <Completer<void>>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().toBytes();
    sizes.add(body.length);
    final gate = Completer<void>();
    gates.add(gate);
    await gate.future;
    return http.StreamedResponse(const Stream.empty(), 200);
  }
}

http.Request _file(int size) =>
    http.Request('POST', Uri.parse('https://s/_matrix/media/v3/upload'))
      ..bodyBytes = Uint8List(size);

void main() {
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 30));

  test('файлы уходят по одному, маленькие копии вперёд', () async {
    final server = _Slow();
    final net = Net(server);
    final all = [
      net.send(_file(900000)),
      net.send(_file(800000)),
      net.send(_file(1000)),
    ];
    for (var i = 0; i < 3; i++) {
      await settle();
      expect(server.sizes.length, i + 1);
      server.gates[i].complete();
    }
    await Future.wait(all);
    expect(server.sizes, [900000, 1000, 800000]);
  });

  test('отменённая отправка останавливается и пускает следующую', () async {
    final server = _Slow();
    final net = Net(server);
    Net.cancel('a');
    await expectLater(
      Net.sending('a', () => net.send(_file(10))),
      throwsA(isA<SendCancelled>()),
    );
    expect(Net.isActive('a'), isFalse);
    final next = net.send(_file(20));
    await settle();
    server.gates.single.complete();
    await next;
    expect(server.sizes, [20]);
  });

  group('сервер не выдаёт свой текст за недосланный', () {
    const key = 'com.famedly.famedlysdk.message_sending_status';
    Object? cleaned(String text) =>
        jsonDecode(utf8.decode(Net.cleanEvents(utf8.encode(text))));

    test('пометка убирается на любой глубине', () {
      expect(
        cleaned('{"a":[{"unsigned":{"$key":0,"age":1}}],"b":{"$key":-1}}'),
        {
          'a': [
            {
              'unsigned': {'age': 1},
            },
          ],
          'b': <String, Object?>{},
        },
      );
    });

    test('и когда её спрятали за кодами знаков', () {
      final hidden = key.replaceFirst('c', r'\u0063');
      expect(cleaned('{"$hidden":0,"c":2}'), {'c': 2});
    });

    test('обычный ответ и не JSON не меняются', () {
      for (final text in ['{"body":"привет"}', 'не json $key']) {
        final bytes = utf8.encode(text);
        expect(Net.cleanEvents(bytes), same(bytes));
      }
    });
  });
}
