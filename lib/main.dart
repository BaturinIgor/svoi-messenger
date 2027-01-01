import 'dart:async';
import 'dart:io' show exit;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart' show Logs, RoomId;
import 'package:material_ui/material_ui.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import 'arrivals.dart';
import 'calls.dart';
import 'emoji.dart';
import 'lock.dart';
import 'media.dart';
import 'phone.dart';
import 'prefs.dart';
import 'session.dart';
import 'stickers.dart';
import 'trouble.dart';
import 'ui/party.dart';
import 'ui/call.dart';
import 'ui/chat.dart';
import 'ui/chats.dart';
import 'ui/simple.dart';
import 'ui/lock.dart';
import 'ui/theme.dart';
import 'ui/welcome.dart';
import 'ui/widgets.dart';
import 'voice.dart';
import 'home.dart';
import 'news.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Сбой без следа нельзя разобрать: он попадает в отчёт из «Настроек».
  final shown = FlutterError.onError;
  FlutterError.onError = (details) {
    Logs().e('Сбой экрана', details.exception, details.stack);
    shown?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    Logs().e('Сбой в фоне', error, stack);
    return true;
  };
  // Ждать нельзя: Android отвечает на это только экрану, а приложение
  // запускается и без него, чтобы принимать сообщения и звонки.
  unawaited(
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
  );
  await initializeDateFormatting('ru');
  await lk.LiveKitClient.initialize();
  await Future.wait([
    Prefs.instance.load(),
    Arrivals.instance.load(),
    Stickers.instance.load(),
    CallNotes.load(),
    Home.load(),
  ]);
  // Блокировка первой узнаёт о кнопке «Назад», поэтому стартует до экрана.
  final lock = AppLock.instance.start();
  runApp(const SvoiApp());
  unawaited(
    Media.missingGlyphs([
      for (final group in Emoji.groups)
        for (final e in group) e.text,
    ]).then((missing) => Emoji.absent = missing),
  );
  await lock;
  await Session.instance.start(() {
    Calls.instance.listen();
    unawaited(Phone.instance.listen());
  });
}

class SvoiApp extends StatefulWidget {
  const SvoiApp({super.key});

  @override
  State<SvoiApp> createState() => _SvoiAppState();
}

class _SvoiAppState extends State<SvoiApp> {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    Calls.instance.notice.addListener(_showNotice);
    Phone.instance.wanted.addListener(_openWanted);
    Session.instance.addListener(_openWanted);
    Session.instance.addListener(_onStage);
  }

  Stage _stage = Session.instance.stage;

  /// После выхода из аккаунта открытые чаты не остаются поверх приветствия.
  void _onStage() {
    final now = Session.instance.stage;
    if (now == _stage) return;
    _stage = now;
    // Кто только входит, тому всё приложение новое.
    if (now == Stage.welcome) unawaited(News.saw());
    if (now == Stage.welcome || now == Stage.restoreKey) {
      _navigator.currentState?.popUntil((route) => route.isFirst);
    }
  }

  /// Открывает чат из уведомления, как только переписка готова.
  void _openWanted() {
    final id = Phone.instance.wanted.value;
    if (id == null || Session.instance.stage != Stage.home) return;
    Phone.instance.wanted.value = null;
    final room = Session.instance.client.getRoomById(RoomId(id));
    if (room == null || Phone.instance.openRoom == id) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigator = _navigator.currentState;
      if (navigator == null) return;
      if (VoiceRecorder.live case final recording?) {
        recording.pause();
        _messenger.currentState?.showSnackBar(
          const SnackBar(
            content: Text('Сначала отправьте или удалите голосовое'),
          ),
        );
        return;
      }
      navigator
        ..popUntil((route) => route.isFirst)
        ..push(MaterialPageRoute<void>(builder: (_) => ChatPage(room)));
    });
  }

  void _showNotice() {
    final text = Calls.instance.notice.value;
    if (text == null) return;
    final calls = Calls.instance;
    // Обычное сообщение осталось бы под экраном звонка.
    calls.current != null && !calls.minimized
        ? calls.showBanner(text)
        : _messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));
    Calls.instance.notice.value = null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Prefs.instance,
    builder: (context, _) => _app(),
  );

  Widget _app() => MaterialApp(
    title: 'Свои',
    debugShowCheckedModeBanner: false,
    scaffoldMessengerKey: _messenger,
    navigatorKey: _navigator,
    // «Назад» на Android всегда приходит сюда: поверх списка чатов тоже бывает
    // экран звонка, и он сворачивается, а не закрывает приложение.
    onNavigationNotification: (_) {
      unawaited(SystemNavigator.setFrameworkHandlesBack(true));
      return true;
    },
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    themeMode: Prefs.instance.theme,
    locale: const Locale('ru'),
    supportedLocales: const [Locale('ru')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        boldText: MediaQuery.boldTextOf(context) || Prefs.instance.boldText,
        disableAnimations:
            MediaQuery.disableAnimationsOf(context) ||
            MediaQuery.reduceMotionOf(context) ||
            Prefs.instance.calm,
        textScaler: _TextSize(
          MediaQuery.textScalerOf(context),
          Prefs.instance.shownText,
        ),
      ),
      child: CallLayer(
        onInvite: () => _navigator.currentState?.push(
          MaterialPageRoute<void>(
            builder: (_) => const PartyPage(adding: true),
          ),
        ),
        child: LockLayer(child: child!),
      ),
    ),
    home: ListenableBuilder(
      listenable: Session.instance,
      builder: (context, _) => switch (Session.instance.stage) {
        Stage.loading => const _LoadingPage(),
        Stage.welcome => const WelcomePage(),
        Stage.showKey => const ShowKeyPage(),
        Stage.restoreKey => const RestoreKeyPage(),
        Stage.home => const _Home(),
      },
    ),
  );
}

class _Home extends StatelessWidget {
  const _Home();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Prefs.instance,
    builder: (context, _) =>
        Prefs.instance.simple ? const SimpleHome() : const ChatsPage(),
  );
}

/// Размер из настроек приложения поверх размера, выбранного в телефоне.
/// Предел нужен, чтобы на маленьком экране помещались кнопки.
@immutable
class _TextSize extends TextScaler {
  static const _most = 2.0;
  final TextScaler phone;
  final double own;
  const _TextSize(this.phone, this.own);

  @override
  double scale(double fontSize) =>
      (phone.scale(fontSize) * own).clamp(0, fontSize * _most).toDouble();

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _TextSize && other.phone == phone && other.own == own;

  @override
  int get hashCode => Object.hash(phone, own);
}

class _LoadingPage extends StatelessWidget {
  const _LoadingPage();

  /// Выход стирает ключ восстановления с телефона. Если человек его ещё не
  /// записал, старые сообщения после этого не открыть.
  Future<void> _startOver(BuildContext context) async {
    final session = Session.instance;
    final key = await session.unsavedKey();
    if (!context.mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(
          key == null ? 'Выйти из аккаунта?' : 'Сначала запишите ключ',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              key == null
                  ? 'Переписка сотрётся с этого телефона. Чтобы вернуть её, '
                        'понадобятся логин, пароль и ключ восстановления.'
                  : 'Вы ещё не сохранили ключ восстановления. После выхода он '
                        'сотрётся с телефона, и старые сообщения без него не '
                        'открыть. Запишите его сейчас.',
            ),
            if (key != null) ...[
              const SizedBox(height: 12),
              SelectableText(
                key,
                style: const TextStyle(fontSize: 16, height: 1.5),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(key == null ? 'Выйти' : 'Ключ записан, выйти'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    if (context.mounted) await leaveAccount(context);
  }

  Future<void> _startFresh(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Войти заново?'),
        content: const Text(
          'Понадобятся логин и пароль. Прежние сообщения откроются, только '
          'если у вас записан ключ восстановления.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Войти заново'),
          ),
        ],
      ),
    );
    if (sure == true) await Session.instance.startFresh();
  }

  @override
  Widget build(BuildContext context) {
    final error = Session.instance.setupError;
    if (error == null) {
      // Фон тот же, что у заставки запуска и списка чатов: ничего не мигает.
      final scheme = Theme.of(context).colorScheme;
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Свои',
                  style: TextStyle(
                    fontFamily: displayFont,
                    fontSize: 44,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -1,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 28),
                SizedBox.square(
                  dimension: 26,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Готовим ваши чаты.\nПри слабой связи это может занять '
                  'минуту.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.4,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return FormPage(
      children: [
        ErrorText(error),
        // Смахивание из списка на Android приложение не закрывает: его держит
        // служба связи.
        if (Session.instance.restartNeeded &&
            defaultTargetPlatform == TargetPlatform.android)
          FilledButton(
            onPressed: () => exit(0),
            child: const Text('Закрыть приложение'),
          ),
        if (!Session.instance.restartNeeded)
          FilledButton(
            onPressed: Session.instance.retrySetup,
            child: const Text('Попробовать снова'),
          ),
        if (Session.instance.canStartFresh) ...[
          const SizedBox(height: 16),
          const Text(
            'Если не помогает, войдите на этом телефоне заново. Старые '
            'сообщения вернутся с сервера после входа, если у вас есть ключ '
            'восстановления.',
            textAlign: TextAlign.center,
          ),
          TextButton(
            onPressed: () => unawaited(_startFresh(context)),
            child: const Text('Войти заново'),
          ),
        ],
        if (Session.instance.canStartOver) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => unawaited(_startOver(context)),
            child: const Text('Выйти и войти снова'),
          ),
        ],
      ],
    );
  }
}
