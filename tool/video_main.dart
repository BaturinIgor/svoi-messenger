import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:family_messenger/media.dart';
import 'package:family_messenger/ui/attachments.dart';
import 'package:family_messenger/ui/reaction_row.dart';
import 'package:flutter/scheduler.dart';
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
  var n = 0;
  for (final MapEntry(:key, :value) in clips.entries) {
    final bytes = base64Decode(value);
    final raw = await File('${temp.path}/raw-$key').writeAsBytes(bytes);
    say('$key готовлю');
    final sent = await Media.shrink(raw.path);
    say(
      '$key подготовка: ${sent.file?.path.split('/').last} '
      '${await sent.file?.length()} место ${sent.placeKept}',
    );
    for (final (name, data) in [
      (key, bytes),
      ('Видео с телефона 1.${key.split('.').last}', bytes),
      ('безрасширения', bytes),
      if (sent.file case final File f) ('video.mp4', await f.readAsBytes()),
    ]) {
      n++;
      final event = Event(
        content: {
          'msgtype': MessageTypes.Video,
          'body': name,
          'filename': name,
        },
        type: EventTypes.Message,
        eventId: EventId('e$n'),
        senderId: UserId('@a:b'),
        originServerTs: DateTime.now(),
        room: _Room(),
      );
      final at = name.contains('.') ? name : '$name.mp4';
      final file = File('${temp.path}/open/e$n/$at');
      await file.create(recursive: true);
      await file.writeAsBytes(data);
      final from = frames;
      say('$n открываю');
      unawaited(
        nav.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => VideoPage(event)),
        ),
      );
      await rest(2200);
      final v = shown();
      say(
        '$n $key как $name: ${v == null ? 'НЕ ОТКРЫЛОСЬ' : '${v.size} сейчас ${v.position} из ${v.duration} ${v.errorDescription ?? ''}'} кадров ${frames - from}',
      );
      nav.currentState!.pop();
      say('$n закрыл');
      await rest(700);
    }
  }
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
