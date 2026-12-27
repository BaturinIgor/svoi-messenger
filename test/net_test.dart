import 'dart:async';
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
}
