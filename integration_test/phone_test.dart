import 'dart:io';

import 'package:family_messenger/lock.dart';
import 'package:family_messenger/main.dart' as app;
import 'package:family_messenger/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

/// То, что нельзя проверить в браузере: запуск на Android, шифрование базы и
/// библиотеки, которые написаны отдельно для телефона.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('приложение открывается, база зашифрована', (tester) async {
    await app.main();
    final invite = find.text('У меня есть приглашение');
    for (var i = 0; i < 60 && invite.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(invite, findsOneWidget);
    expect(Session.instance.stage, Stage.welcome);

    final dir = await getApplicationSupportDirectory();
    final base = File('${dir.path}/svoi.db');
    final start = await base.openRead(0, 15).expand((part) => part).toList();
    expect(start, hasLength(15));
    expect(String.fromCharCodes(start), isNot('SQLite format 3'));
    await expectLater(
      () async {
        final copy = await base.copy('${dir.path}/copy.db');
        final open = await cipher.openDatabase(copy.path, password: 'чужой');
        await open.rawQuery('SELECT count(*) FROM sqlite_master');
      }(),
      throwsA(anything),
    );

    // На проверочном телефоне нет кода, поэтому и блокировать нечем.
    expect(AppLock.instance.locked, isFalse);

    final keys = await lk.BaseKeyProvider.create(
      discardFrameWhenCryptorNotReady: true,
    );
    await keys.setSharedKey('ключ звонка');

    // Время на снимок экрана снаружи.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await tester.tap(invite);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    expect(find.text('Новый аккаунт'), findsOneWidget);
  });
}
