import 'dart:convert';
import 'dart:io';

import 'package:family_messenger/media.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'clips.dart';

/// Открывает ролики так же, как их открывает чат.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('видео открываются', (tester) async {
    final bad = <String>[];
    Future<void> look(String what, File file) async {
      final player = VideoPlayerController.file(file);
      try {
        await tester.runAsync(
          () => player.initialize().timeout(const Duration(seconds: 15)),
        );
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(child: VideoPlayer(player)),
          ),
        );
        await tester.runAsync(player.play);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
        }
        final v = player.value;
        // ignore: avoid_print
        print('ВИДЕО $what: ${v.size} ${v.duration} сейчас ${v.position} '
            'ошибка ${v.errorDescription}');
        if (v.position == Duration.zero || v.hasError) bad.add(what);
      } catch (e) {
        // ignore: avoid_print
        print('ВИДЕО $what: НЕ ОТКРЫЛОСЬ $e');
        bad.add(what);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(player.dispose);
    }

    final root = await tester.runAsync(Media.storage);
    for (final MapEntry(:key, :value) in clips.entries) {
      final bytes = base64Decode(value);
      final ext = key.split('.').last;
      for (final name in {
        key,
        'Видео с телефона 1.$ext',
        'video.mp4',
        'IMG.${ext.toUpperCase()}',
        'безрасширения',
        'image_picker_$key#1%.$ext',
      }) {
        final file = File('${root!.path}/${key.hashCode}/$name');
        await tester.runAsync(() async {
          await file.create(recursive: true);
          await file.writeAsBytes(bytes);
        });
        await look('$key как $name', file);
      }
      final from = File('${(await getTemporaryDirectory()).path}/$key');
      await tester.runAsync(() => from.writeAsBytes(bytes));
      final sent = await tester.runAsync(() => Media.shrink(from.path));
      if (sent?.file case final File file) {
        await look('$key после подготовки', file);
      } else {
        // ignore: avoid_print
        print('ВИДЕО $key: подготовка вернула исходник, $sent');
      }
    }
    expect(bad, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 8)));
}
