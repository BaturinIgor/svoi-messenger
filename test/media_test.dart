import 'dart:io';

import 'package:family_messenger/media.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

class _Room implements Room {
  @override
  RoomId get id => RoomId('!a:b');

  @override
  dynamic noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

Event _event(String id, String name, String kind) => Event(
  content: {'msgtype': kind, 'body': name, 'filename': name},
  type: EventTypes.Message,
  eventId: EventId(id),
  senderId: UserId('@a:b'),
  originServerTs: DateTime(2026),
  room: _Room(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('media');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => temp.path,
        );
  });
  tearDown(() => temp.delete(recursive: true));

  Future<void> put(String path) async {
    final file = await File('${temp.path}/open/$path').create(recursive: true);
    await file.writeAsString('файл');
  }

  test('Видео, документ и голосовое открываются, а не ждут вечно', () async {
    for (final (id, name, kind) in [
      ('e1', 'a.mp4', MessageTypes.Video),
      ('e2', 'b.pdf', MessageTypes.File),
      ('e3', 'c.m4a', MessageTypes.Audio),
    ]) {
      await put('$id/$name');
      final event = _event(id, name, kind);
      // Двойное касание тоже не должно ничего запереть.
      final both = await Future.wait([Media.open(event), Media.open(event)])
          .timeout(const Duration(seconds: 3));
      expect(await both.first.readAsString(), 'файл');
      await Media.open(event).timeout(const Duration(seconds: 3));
    }
  });

  test('Неудача тоже заканчивается, и можно повторить', () async {
    final event = _event('e4', 'd.mp4', MessageTypes.Video);
    await expectLater(
      Media.open(event).timeout(const Duration(seconds: 3)),
      throwsA(
        isNot(isA<Exception>().having((e) => '$e', '', contains('Timeout'))),
      ),
    );
    await put('e4/d.mp4');
    await Media.open(event).timeout(const Duration(seconds: 3));
  });
}
