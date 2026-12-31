import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:family_messenger/media.dart';
import 'package:family_messenger/ui/attachments.dart';
import 'package:family_messenger/ui/reaction_row.dart';
import 'package:family_messenger/voice.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'clips.dart';

class _Room implements Room {
  @override
  RoomId get id => RoomId('!a:b');

  @override
  dynamic noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

// ignore: avoid_print
void say(String text) {
  // ignore: avoid_print
  print('ВИДЕО $text');
  _log?.writeAsStringSync('ВИДЕО $text\n', mode: FileMode.append, flush: true);
}

File? _log;

final nav = GlobalKey<NavigatorState>();
Future<void> rest(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

/// Открывает настоящий экран видео из чата, ролик за роликом.
void main() {
  runApp(MaterialApp(navigatorKey: nav, home: const _Home()));
  unawaited(
    run()
        .catchError((Object e, StackTrace s) => say('СБОЙ $e $s'))
        .whenComplete(() => say('КОНЕЦ')),
  );
}

VideoPlayerValue? shown() {
  VideoPlayerValue? value;
  void visit(Element e) {
    if (e.widget case final VideoPlayer w) value = w.controller.value;
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return value;
}

Future<void> run() async {
  var frames = 0;
  Timer.periodic(const Duration(seconds: 5), (_) => say('жив, кадров $frames'));
  SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);
  _log = File('${(await getTemporaryDirectory()).path}/log.txt');
  say('начало');
  await rest(1500);
  final temp = await getTemporaryDirectory();
  const files = MethodChannel('svoi/files');
  Future<String?> probe(String path) async => Platform.isIOS
      ? await files.invokeMethod<String>('probe', {'path': path})
      : 'нет';
  var n = 0;
  Future<void> page(String name, List<int> data) async {
    n++;
    final event = Event(
      content: {'msgtype': MessageTypes.Video, 'body': name, 'filename': name},
      type: EventTypes.Message,
      eventId: EventId('e$n'),
      senderId: UserId('@a:b'),
      originServerTs: DateTime.now(),
      room: _Room(),
    );
    final file = File('${temp.path}/open/e$n/$name');
    await file.create(recursive: true);
    await file.writeAsBytes(data);
    final watch = Stopwatch()..start();
    unawaited(
      nav.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => VideoPage(event)),
      ),
    );
    VideoPlayerValue? v;
    while (v == null && watch.elapsedMilliseconds < 15000) {
      await rest(50);
      v = shown();
    }
    final ms = watch.elapsedMilliseconds;
    await rest(1500);
    v = shown();
    say(
      '$n $name: ${v == null ? 'НЕ ОТКРЫЛОСЬ' : 'за $ms мс, ${v.size} сейчас ${v.position} из ${v.duration} ${v.errorDescription ?? ''}'}',
    );
    nav.currentState!.pop();
    await rest(700);
    say('$n сам AVPlayer: ${await probe(file.path)}');
  }

  final first = File('${temp.path}/first.mp4');
  await first.writeAsBytes(base64Decode(clips.values.first));
  say('до всего: ${await probe(first.path)}');
  Future<Event> put(String id, String name, String kind, List<int> data) async {
    final file = File('${temp.path}/open/$id/$name');
    await file.create(recursive: true);
    await file.writeAsBytes(data);
    return Event(
      content: {'msgtype': kind, 'body': name, 'filename': name},
      type: EventTypes.Message,
      eventId: EventId(id),
      senderId: UserId('@a:b'),
      originServerTs: DateTime.now(),
      room: _Room(),
    );
  }

  var v = 0;
  Future<void> speak(String when) async {
    final id = 'v${++v}';
    final talk = await put(
      id,
      'voice.m4a',
      MessageTypes.Audio,
      base64Decode(voice),
    );
    final player = VoicePlayer.instance;
    final from = Stopwatch()..start();
    try {
      await player.toggle(talk).timeout(const Duration(seconds: 12));
      final ms = from.elapsedMilliseconds;
      await rest(1500);
      say(
        'ГОЛОСОВОЕ $when: играет ${player.playing} на ${player.position}, старт $ms мс',
      );
    } catch (e) {
      say('ГОЛОСОВОЕ $when НЕ ОТКРЫЛОСЬ $e');
    }
    await player.stop();
    await rest(500);
  }

  await speak('первое');
  await speak('второе');
  for (final MapEntry(:key, :value) in clips.entries) {
    if (key == 'hdr.mov' && Platform.isAndroid) continue;
    await page(key, base64Decode(value));
  }
  for (final MapEntry(:key, :value) in clips.entries) {
    final raw = await File('${temp.path}/raw-$key')
        .writeAsBytes(base64Decode(value));
    final sent = await Media.shrink(raw.path);
    say('$key подготовлен');
    if (sent.file case final File f)
      await page('video.mp4', await f.readAsBytes());
  }
  await speak('после видео');
  try {
    final paper = await put(
      'd1',
      'Список.txt',
      MessageTypes.File,
      utf8.encode('Привет, это документ'),
    );
    final path = await Media.open(paper).timeout(const Duration(seconds: 5));
    say('ДОКУМЕНТ показан: ${await Media.show(path)}');
  } catch (e) {
    say('ДОКУМЕНТ НЕ ОТКРЫЛСЯ $e');
  }
  await rest(5000);
  say('РЕАКЦИИ');
  await rest(9000);
}

class _Home extends StatelessWidget {
  const _Home();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final light in [false, true])
            Container(
              width: 260,
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.fromLTRB(14, 9, 13, 8),
              color: light ? Colors.indigo : Colors.white,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('С наступающим!'),
                  ReactionRow(
                    inset: false,
                    onWho: () {},
                    reactions: const {'a': '❤️', 'b': '👍', 'c': '👍'},
                    me: 'a',
                    light: light,
                    onReact: (_) {},
                    meta: const Text('11:44'),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
