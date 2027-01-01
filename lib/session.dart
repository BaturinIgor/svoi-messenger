import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:http/http.dart' as http;
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

import 'arrivals.dart';
import 'personal.dart';
import 'call_stats.dart';
import 'calls.dart';
import 'codes.dart';
import 'guard.dart';
import 'held.dart';
import 'home.dart';
import 'lock.dart';
import 'media.dart';
import 'net.dart';
import 'net_web.dart' if (dart.library.io) 'net_io.dart';
import 'outbox.dart';
import 'phone.dart';
import 'photos.dart';
import 'last_seen.dart';
import 'prefs.dart';
import 'quiet.dart';
import 'store.dart';
import 'trouble.dart';
import 'trust.dart';
import 'voice.dart';

/// Что сейчас должен видеть человек.
enum Stage { loading, welcome, restoreKey, showKey, home }

/// Ошибка с текстом, который можно показать человеку.
class UserError implements Exception {
  final String message;
  const UserError(this.message);
  @override
  String toString() => message;
}

/// Ключ восстановления введён с ошибкой или от другого аккаунта.
class WrongKey extends UserError {
  const WrongKey()
    : super(
        'Ключ не подошёл. Проверьте все 12 групп по порядку: большие и '
        'маленькие буквы различаются.',
      );
}

/// Ключ восстановления из вставленного текста. Его сохраняют вместе с
/// подписью, поэтому сам ключ ищем внутри заметки.
String recoveryKeyIn(String text) {
  // Карточка нумерует группы, и на бумагу их переписывают вместе с номерами.
  final groups = RegExp(
    r'(?<!\S)(\d{1,2})[.):]?\s+([1-9A-HJ-NP-Za-km-z]{4})(?!\S)',
  ).allMatches(text).toList();
  if (groups.length == 12 &&
      groups.indexed.every((g) => g.$2.group(1) == '${g.$1 + 1}')) {
    return groups.map((g) => g.group(2)).join();
  }
  final found = RegExp(r'Es(?:\s*[1-9A-HJ-NP-Za-km-z]){46}').firstMatch(text);
  return (found?.group(0) ?? text).replaceAll(RegExp(r'\s'), '');
}

/// Адрес и логин из заметки, которую приложение само предлагает сохранить.
({String server, String? login})? noteIn(String text) {
  String? line(String name) => RegExp(
    '$name:\\s*@?([^\\s,;:]+(?::\\d+)?)',
    caseSensitive: false,
  ).firstMatch(text)?.group(1);
  final server = line('Адрес сервера');
  return server == null ? null : (server: server, login: line('Логин'));
}

/// Приглашение вида «сервер/код» или «сервер/код/логин пригласившего».
/// Понимает и ссылку, и строку без https.
class Invite {
  final String server;
  final String code;

  /// Кто пригласил. С ним у новичка сразу появляется чат: общий список людей
  /// скрыт, и иначе первый экран был бы пустым.
  final String? from;
  const Invite(this.server, this.code, [this.from]);

  /// Приглашение часто копируют вместе с письмом, поэтому ищем его в тексте.
  static final _inside = RegExp(
    r'(?:https?://)?[a-z0-9-]+(?:\.[a-z0-9-]+)+(?::\d+)?/#?[A-Za-z0-9._~-]+'
    r'(?:/[A-Za-z0-9._=-]+)?',
    caseSensitive: false,
  );

  static Invite? parse(String raw) {
    final found = RegExp(r'\s').hasMatch(raw.trim())
        // Приглашение стоит в конце, перед ним в письме бывают другие ссылки.
        ? _inside.allMatches(raw).lastOrNull?.group(0)
        : null;
    var text = (found ?? raw).trim().replaceFirst(RegExp(r'^https?://'), '');
    text = text
        .replaceFirst('/#', '/')
        .replaceAll(RegExp(r'\s'), '')
        // Точку или скобку после ссылки поставил тот, кто писал письмо.
        .replaceFirst(RegExp(r'[.,;:!?)»"]+$'), '');
    final slash = text.indexOf('/');
    if (slash <= 0 || slash == text.length - 1) return null;
    final server = text.substring(0, slash).toLowerCase();
    if (!RegExp(r'^[a-z0-9.-]+(:\d+)?$').hasMatch(server)) return null;
    final rest = text.substring(slash + 1).split('/');
    if (rest.first.isEmpty) return null;
    final from = rest.length > 1 ? rest[1].toLowerCase() : '';
    return Invite(
      server,
      rest.first,
      RegExp(r'^[a-z0-9._=-]+$').hasMatch(from) ? from : null,
    );
  }
}

/// Приглашение, которое ещё никто не использовал.
class IssuedInvite {
  final String server;
  final String code;
  final DateTime? until;

  /// Логин того, кто приглашает.
  final String? from;
  const IssuedInvite(this.server, this.code, this.until, [this.from]);

  String get text => from == null ? '$server/$code' : '$server/$code/$from';

  /// То, что уходит родным: с такой запиской не нужно объяснять по телефону.
  String get letter =>
      'Приглашение в «Свои», наш семейный мессенджер.\n\n'
      '1. Сначала нужно установить приложение «Свои». Как это сделать, '
      'напишу отдельным сообщением.\n'
      '2. В приложении нажать «У меня есть приглашение».\n'
      '3. Вставить туда это сообщение целиком:\n\n'
      '$text';
}

/// Библиотека стирает переписку при любой ошибке запуска, даже если файл всего
/// лишь не прочитался с первого раза. Здесь она остаётся до следующей попытки.
class _Client extends Client {
  _Client(
    super.clientName, {
    required super.database,
    required super.httpClient,
    required super.roomPreviewLastEvents,
    required super.sendTimelineEventTimeout,
    required super.nativeImplementations,
    required super.shareKeysWith,
    required super.onSoftLogout,
  });

  @override
  Future<void> clear({
    SessionClearReason reason = SessionClearReason.unspecified,
  }) async {
    if (reason != SessionClearReason.initFailed) {
      return super.clear(reason: reason);
    }
    accessToken = null;
  }
}

/// Сервер не ответил, и действие не начато.
class Unreachable implements Exception {
  const Unreachable();
}

class Session extends ChangeNotifier {
  Session._();
  static final Session instance = Session._();

  static const _databaseKey = 'database_key';
  static const _freshMark = 'database_fresh';
  static const _recoveryKey = 'recovery_key';
  static const _keyConfirmed = 'recovery_key_confirmed';

  late final Client client;
  bool _made = false;
  late final Guard guard = Guard(client, secureStore);
  late final Outbox outbox = Outbox(client, guard);
  bool _opened = false;
  Stage stage = Stage.loading;

  /// Ключ восстановления, пока его показывают после регистрации.
  String? recoveryKey;

  /// Нужен серверу для подтверждения ключей сразу после входа, дальше стирается.
  String? _password;

  /// [onOpen] вызывается до первых новостей с сервера, чтобы вызов, который
  /// пришёл первым, не прошёл мимо.
  Future<void> start(VoidCallback onOpen) async {
    _onOpen = onOpen;
    try {
      if (!_opened) await _open(onOpen);
      _opened = true;
      await client.init(waitForFirstSync: false);
      guard.listen(seen: client.prevBatch != null);
    } catch (e, s) {
      Logs().e('Приложение не запустилось', e, s);
      setupError =
          'Не получилось открыть переписку. Попробуйте ещё раз или '
          'перезапустите телефон.';
      _failedToOpen++;
      return notifyListeners();
    }
    if (!client.isLogged()) {
      try {
        kicked = await secureStore.read(key: _kickedMark) == '1';
      } catch (e) {
        Logs().w('Отметка об отключении не прочиталась', e);
      }
      return _go(Stage.welcome);
    }
    outbox.listen();
    Quiet.listen(client);
    await _afterLogin(fresh: false);
  }

  VoidCallback? _onOpen;
  static bool _vodReady = false;

  Future<void> _open(VoidCallback onOpen) async {
    if (!_vodReady) await vod.init();
    _vodReady = true;
    await Media.clear();
    // Подробный журнал библиотеки содержит ключи звонков, поэтому он выключен.
    Logs().level = Level.warning;
    if (!_made) await _make();
    await guard.load();
    onOpen();
  }

  /// Клиент один на всё время работы: повторная попытка его не создаёт.
  Future<void> _make() async {
    client = _Client(
      'Свои',
      database: await _openDatabase(),
      httpClient: Net(plainClient()),
      // Звонок тоже последнее событие чата: пропущенный видно в списке.
      roomPreviewLastEvents: {CallEvents.end},
      sendTimelineEventTimeout: const Duration(minutes: 5),
      // Без фоновых потоков: на iPhone расшифровка фото в них не
      // заканчивалась, и вместо снимка вечно крутилось ожидание. Шифрует код
      // на Rust, даже большое фото занимает у него доли секунды.
      nativeImplementations: NativeImplementations.dummy,
      // Ключи сообщений получают только закреплённые люди (см. Guard) и только
      // их подтверждённые устройства. Сервер не подключит к переписке своё.
      shareKeysWith: ShareKeysWith.verifiedOnly,
      onSoftLogout: (client) => client.refreshAccessToken(),
    );
    _made = true;
    WidgetsBinding.instance.addObserver(_Seen(client));
    // Запрос новостей висит на старом соединении до минуты. После смены сети
    // это минута без сообщений и вызовов, поэтому спрашиваем сервер заново.
    networkChanges().listen((_) {
      _netKick?.cancel();
      _netKick = Timer(const Duration(seconds: 2), () async {
        if (!client.isLogged() || stage == Stage.loading) return;
        Logs().i('Сеть сменилась: спрашиваем сервер заново');
        try {
          await client.abortSync();
          client.backgroundSync = true;
        } catch (e) {
          Logs().w('Не удалось перезапустить связь', e);
        }
      });
    });
    Net.onBusy = Media.busy;
    client.onUiaRequest.stream.listen(_confirmWithPassword);
    client.onSync.stream.listen((_) => _acceptInvites());
    Arrivals.instance.listen(client);
    client.onLoginStateChanged.stream.listen((state) {
      if (state == LoginState.loggedOut) {
        Photos.clear();
        unawaited(VoicePlayer.instance.stop());
        unawaited(Media.clear());
      }
      // Телефон могли отключить с другого: следов остаться не должно и тогда.
      if (state == LoginState.loggedOut && stage != Stage.loading) {
        // Человек сам не выходил: без объяснения это выглядит как пропажа
        // всей переписки.
        if (!_leaving) {
          kicked = true;
          kickedNoteHidden = false;
          // Приложение могут закрыть раньше, чем человек войдёт снова.
          unawaited(
            secureStore.write(key: _kickedMark, value: '1').catchError((
              Object e,
            ) {
              Logs().w('Отметка об отключении не записалась', e);
            }),
          );
        }
        final own = !_leaving;
        unawaited(
          _wipe().then((_) async {
            // Закрытый телефон молчал бы неделями, а человек ждал бы звонков.
            if (own) await Phone.instance.tellKicked();
          }),
        );
      }
    });
  }

  Future<DatabaseApi> _openDatabase() async {
    if (kIsWeb) return MatrixSdkDatabase.init('svoi');
    final dir = await getApplicationSupportDirectory();
    return MatrixSdkDatabase.init(
      'svoi',
      database: await _openEncrypted('${dir.path}/svoi.db'),
      maxFileSize: 100 * 1024 * 1024,
      fileStorageLocation: (await Media.storage()).uri,
      deleteFilesAfterDuration: const Duration(days: 30),
    );
  }

  /// База лежит на телефоне зашифрованной, ключ хранит система. Фото в кэше
  /// остаются такими, какими пришли с сервера, то есть тоже зашифрованными.
  Future<cipher.Database> _openEncrypted(String path) async {
    if (await secureStore.read(key: _freshMark) != null) {
      // Человек решил войти заново: прежняя база остаётся рядом, со своим
      // ключом, а книга доверия начинается с чистого листа.
      await _putKeyAside();
      await secureStore.delete(key: 'trust');
      await secureStore.delete(key: _freshMark);
    }
    var key = await secureStore.read(key: _databaseKey);
    if (key == null) {
      // Базу без ключа не прочитать: такое бывает после переноса с другого
      // телефона. Переписка вернётся с сервера после входа, а старый файл
      // на всякий случай остаётся рядом.
      if (await File(path).exists()) {
        await File(path)
            .rename('$path.${DateTime.now().millisecondsSinceEpoch}');
      }
      final random = Random.secure();
      key = base64Encode(List.generate(32, (_) => random.nextInt(256)));
      await secureStore.write(key: _databaseKey, value: key);
    }
    return cipher.openDatabase(path, password: key);
  }

  void _go(Stage next) {
    if (next != Stage.welcome && kicked) {
      kicked = false;
      unawaited(
        secureStore.delete(key: _kickedMark).catchError((Object e) {
          Logs().w('Отметка об отключении не стёрлась', e);
        }),
      );
    }
    stage = next;
    notifyListeners();
  }

  UiaRequest? _answered;

  /// Библиотека присылает запрос при каждой его перемене. Свой onUpdate сюда
  /// ставить нельзя: через него она сама узнаёт об ответе сервера.
  void _confirmWithPassword(UiaRequest request) {
    if (request.state != UiaRequestState.waitForUser) return;
    final password = _password;
    if (password == null ||
        identical(_answered, request) ||
        !request.nextStages.contains(AuthenticationTypes.password)) {
      return request.cancel();
    }
    _answered = request;
    unawaited(
      request.completeStage(
        AuthenticationPassword(
          session: request.session,
          password: password,
          identifier: AuthenticationUserIdentifier(user: client.userID!),
        ),
      ),
    );
  }

  Future<void> _connect(String server) async {
    try {
      await client.checkHomeserver(Uri.https(server, ''));
    } catch (_) {
      throw const UserError('Сервер не отвечает. Проверьте адрес и интернет.');
    }
  }

  Future<void> register({
    required Invite invite,
    required String name,
    required String login,
    required String password,
  }) async {
    await _connect(invite.server);
    try {
      String? authSession;
      try {
        await client.register(
          username: login,
          password: password,
          refreshToken: false,
        );
      } on MatrixException catch (e) {
        if (e.session == null) rethrow;
        authSession = e.session;
      }
      if (authSession != null) {
        await client.register(
          username: login,
          password: password,
          initialDeviceDisplayName: _deviceName,
          // Сменный вход обрывается насовсем, если ответ сервера потерялся в
          // дороге. Бессрочный можно отключить с другого телефона.
          refreshToken: false,
          auth: AuthenticationData(
            type: 'm.login.registration_token',
            session: authSession,
            additionalFields: {'token': invite.code},
          ),
        );
      }
    } on MatrixException catch (e) {
      // Связь могла оборваться сразу после регистрации: логин занят нами же.
      if (e.errcode != 'M_USER_IN_USE' || !await _isMine(login, password)) {
        throw UserError(_explain(e));
      }
    } catch (e) {
      if (!_isNetwork(e)) rethrow;
      throw const UserError('Нет связи с сервером. Попробуйте ещё раз.');
    }
    _password = password;
    try {
      await client.setProfileField(client.userID!, 'displayname', {
        'displayname': name,
      });
    } catch (e) {
      Logs().w('Имя не сохранилось', e);
    }
    outbox.listen();
    Quiet.listen(client);
    await _afterLogin(fresh: true);
    if (invite.from case final from?) unawaited(_meetInviter(from));
  }

  /// Новичок сразу видит чат с тем, кто его позвал, а тот узнаёт, что
  /// приглашение сработало.
  Future<void> _meetInviter(String login) async {
    try {
      final id = '@$login:${client.userID!.domain}';
      if (id == client.userID) return;
      final room = await openDirectChat(id);
      if ((await guard.check(room, opened: true)).ok) {
        await room.sendTextEvent('Привет! Я теперь в «Своих».');
      }
    } catch (e) {
      Logs().w('Чат с пригласившим не открылся', e);
    }
  }

  Future<bool> _isMine(String login, String password) async {
    try {
      await client.login(
        LoginType.mLoginPassword,
        // Приложение показывает логин с «@», так его и переписывают.
        identifier: AuthenticationUserIdentifier(
          user: login.trim().replaceFirst('@', '').split(':').first,
        ),
        password: password,
        initialDeviceDisplayName: _deviceName,
        refreshToken: false,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> login({
    required String server,
    required String login,
    required String password,
  }) async {
    // Приложение показывает логин с «@», так его и переписывают.
    final user = login.trim().replaceFirst('@', '').split(':').first;
    await _knockIn(
      server,
      user.toLowerCase(),
      () => client.login(
        LoginType.mLoginPassword,
        identifier: AuthenticationUserIdentifier(user: user),
        password: password,
        initialDeviceDisplayName: _deviceName,
        refreshToken: false,
      ),
    );
    _password = password;
    await _settleIn();
  }

  Future<void> _settleIn() async {
    outbox.listen();
    Quiet.listen(client);
    await _afterLogin(fresh: true);
  }

  Future<void> _knockIn(
    String server,
    String typed,
    Future<void> Function() knock, {
    String? refused,
  }) async {
    await _connect(server);
    try {
      await knock();
    } on MatrixException catch (e) {
      throw UserError(
        refused != null && e.errcode == 'M_FORBIDDEN'
            ? refused
            : _explain(e, login: true),
      );
    } catch (e) {
      if (!_isNetwork(e)) rethrow;
      throw const UserError('Нет связи с сервером. Попробуйте ещё раз.');
    }
    // Кто вошёл, решает сервер. Если он ответил за другого человека, дальше
    // идти нельзя: чужому аккаунту достались бы место хозяина на телефоне, а
    // книга ключей родных и несохранённый ключ были бы стёрты.
    // Тот же логин с другим доменом или в другом регистре для телефона уже
    // «другой человек»: хозяин телефона должен совпасть буква в букву.
    final owner = await lastOwner();
    final me = client.userID!;
    final sameLogin =
        owner != null && UserId(owner).localpart.toLowerCase() == typed;
    if (UserId(me).localpart.toLowerCase() != typed ||
        sameLogin && owner != me) {
      Logs().e('Сервер ответил за другой аккаунт');
      final was = kicked;
      kicked = true;
      try {
        await client.logout().timeout(const Duration(seconds: 10));
      } catch (_) {
        if (client.isLogged()) await client.clear();
      }
      await _wiping;
      kicked = was;
      notifyListeners();
      throw const UserError(
        'Сервер ответил за другой аккаунт. Вход отменён. Проверьте логин, а '
        'если он верный, спросите того, кто следит за сервером.',
      );
    }
  }

  /// Место, где ключ восстановления ждёт новый телефон. Закрыт секретом из
  /// QR-кода: сервер видит только набор букв.
  static const _handover = 'ru.svoi.handover';

  /// Готовит код для входа на другом телефоне. Сервер просит пароль: чужие
  /// руки с открытым телефоном код не получат.
  Future<EntryCode> offerEntry(String password) async {
    _password = password;
    try {
      final random = Random.secure();
      final secret = Uint8List.fromList([
        for (var i = 0; i < 32; i++) random.nextInt(256),
      ]);
      final key = recoveryKey;
      // Ответ берём сами: библиотека сообщает об успехе раньше, чем кладёт
      // его на место, и вместо кода приходила бы пустота.
      String? token;
      await client.uiaRequestBackground<void>((auth) async {
        token = (await client.generateLoginToken(auth: auth)).loginToken;
      });
      if (key != null) {
        final closed = await SSSS.encryptAes(
          jsonEncode({'key': key, 'written': !keyPending}),
          secret,
          _handover,
        );
        await client.setAccountData(client.userID!, _handover, {
          'iv': closed.iv,
          'ciphertext': closed.ciphertext,
          'mac': closed.mac,
        });
      }
      return EntryCode(
        client.homeserver!.authority,
        client.userID!.localpart,
        token!,
        base64Url.encode(secret).replaceAll('=', ''),
      );
    } catch (e) {
      Logs().w('Код для входа не получился', e);
      throw _isNetwork(e)
          ? const UserError('Нет связи с сервером. Попробуйте ещё раз.')
          : e is MatrixException && e.errcode == 'M_LIMIT_EXCEEDED'
          ? UserError(_explain(e))
          : const UserError('Пароль не подошёл.');
    } finally {
      _password = null;
    }
  }

  /// Убирает то, что ждало новый телефон.
  Future<void> closeEntry() async {
    if (!client.isLogged()) return;
    try {
      await client.setAccountData(client.userID!, _handover, {});
    } catch (e) {
      Logs().w('Запись для нового телефона не убралась', e);
    }
  }

  /// Новый телефон забрал ключ: запись опустела.
  Stream<void> get entryTaken => client.onSync.stream.where(
    (update) =>
        update.accountData?.any(
          (e) => e.type == _handover && e.content.isEmpty,
        ) ??
        false,
  );

  /// Вход по коду с прежнего телефона: без пароля и без ввода ключа.
  Future<void> enterByCode(EntryCode code) async {
    if (Home.server.isNotEmpty && code.server != Home.server) {
      throw const UserError('Этот код от другого сервера.');
    }
    await _knockIn(
      code.server,
      code.login,
      () => client.login(
        LoginType.mLoginToken,
        token: code.token,
        initialDeviceDisplayName: _deviceName,
        refreshToken: false,
      ),
      refused:
          'Код уже не действует. Нажмите на прежнем телефоне «Показать новый '
          'код».',
    );
    String? key;
    var written = false;
    try {
      final kept = await client.getAccountData(client.userID!, _handover);
      final opened = jsonDecode(
        await SSSS.decryptAes(
          EncryptedContent(
            iv: kept['iv'] as String,
            ciphertext: kept['ciphertext'] as String,
            mac: kept['mac'] as String,
          ),
          base64Url.decode(base64Url.normalize(code.secret)),
          _handover,
        ),
      ) as Map;
      key = opened['key'] as String;
      written = opened['written'] == true;
    } catch (e) {
      // Без него вход тоже состоится: ключ спросит следующий экран.
      Logs().w('Ключ с прежнего телефона не пришёл', e);
    }
    unawaited(closeEntry());
    await _settleIn();
    if (key == null || stage != Stage.restoreKey) return;
    try {
      await restoreKey(key, written: written);
    } catch (e) {
      Logs().w('Ключ с прежнего телефона не подошёл', e);
    }
  }

  /// Ключ восстановления, который лежит на телефоне, а человек его ещё не
  /// записал. Читается из хранилища: в памяти его нет, если настройка после
  /// входа оборвалась.
  Future<String?> unsavedKey() async {
    try {
      final key = await secureStore.read(key: _recoveryKey);
      if (key == null) return null;
      return await secureStore.read(key: _keyConfirmed) == '1' ? null : key;
    } catch (e) {
      Logs().w('Ключ не прочитался', e);
      return keyPending ? recoveryKey : null;
    }
  }

  /// Чей это телефон: чтобы после отключения не набирать логин заново.
  Future<String?> lastOwner() async {
    try {
      return await secureStore.read(key: _owner);
    } catch (_) {
      return null;
    }
  }

  String get _deviceName => kIsWeb
      ? 'Браузер'
      : switch (defaultTargetPlatform) {
          TargetPlatform.iOS => 'iPhone',
          TargetPlatform.android => 'Телефон Android',
          _ => 'Компьютер',
        };

  String _explain(MatrixException e, {bool login = false}) =>
      switch (e.errcode) {
        'M_USER_IN_USE' => 'Этот логин уже занят, выберите другой.',
        'M_INVALID_USERNAME' =>
          'Логин может состоять из латинских букв и цифр.',
        'M_WEAK_PASSWORD' => 'Пароль слишком простой, придумайте длиннее.',
        'M_LIMIT_EXCEEDED' => 'Слишком много попыток. Подождите минуту.',
        'M_FORBIDDEN' ||
        'M_UNAUTHORIZED' when login => 'Неправильный логин или пароль.',
        'M_FORBIDDEN' || 'M_UNAUTHORIZED' =>
          e.requireAdditionalAuthentication
              ? 'Приглашение уже использовано или устарело. Попросите новое.'
              : 'Приглашение не подошло. Попросите новое.',
        _ => 'Сервер не принял запрос. Попробуйте ещё раз чуть позже.',
      };

  static const _owner = 'owner';

  /// Книга ключей и несохранённый ключ восстановления переживают отключение
  /// сервером, но достаются только тому же человеку.
  Future<void> _claim() async {
    final me = client.userID!;
    final owner = await secureStore.read(key: _owner);
    if (owner == me) return;
    if (owner != null) {
      // На телефон входит другой человек. Несохранённый ключ прежнего
      // хозяина не стираем, а откладываем: вернувшись, он его получит.
      final key = await secureStore.read(key: _recoveryKey);
      final written = await secureStore.read(key: _keyConfirmed);
      if (key != null && written != '1') {
        await secureStore.write(key: '$_recoveryKey $owner', value: key);
      }
      await secureStore.delete(key: _recoveryKey);
      await secureStore.delete(key: _keyConfirmed);
      Prefs.instance.forgetPerson();
      await guard.forget();
    }
    final parked = await secureStore.read(key: '$_recoveryKey $me');
    if (parked != null) {
      await secureStore.write(key: _recoveryKey, value: parked);
      await secureStore.delete(key: '$_recoveryKey $me');
    }
    await secureStore.write(key: _owner, value: me);
  }

  /// Готовит шифрование. Пока оно не готово, чаты не показываются: иначе
  /// первые сообщения могли бы уйти на устройство без ключей.
  Future<void> _afterLogin({required bool fresh}) async {
    try {
      if (fresh) _go(Stage.loading);
      await _claim();
      await client.roomsLoading;
      await client.accountDataLoading;
      await client.userDeviceKeysLoading;
      // Ключ уже проверен на этом телефоне: чаты видны и без связи.
      final saved = await secureStore.read(key: _keyConfirmed);
      final known = !fresh && saved != null;
      keyPending = known && saved == _later;
      if (fresh || client.prevBatch == null && !known) {
        await client.firstSyncReceived;
        await client.updateUserDeviceKeys();
      }
      // Библиотека сначала ждёт ответа сервера. Если всё уже настроено на
      // этом телефоне, ждать нечего.
      if (known && guard.knowsOwnKey && await _hasSecrets()) {
        recoveryKey = await secureStore.read(key: _recoveryKey);
        unawaited(_checkIfAdmin());
        unawaited(Phone.instance.settle());
        return _go(Stage.home);
      }
      final state = await client.getCryptoIdentityState();
      if (state.connected) {
        final confirmed = await secureStore.read(key: _keyConfirmed);
        recoveryKey = await secureStore.read(key: _recoveryKey);
        // Настройка оборвалась раньше, чем свой ключ был сверен с секретом.
        if (!guard.knowsOwnKey) {
          final saved = recoveryKey;
          if (saved == null) return _go(Stage.restoreKey);
          await _settleOwnKey(saved);
        }
        unawaited(_checkIfAdmin());
        unawaited(Phone.instance.settle());
        return _go(
          recoveryKey != null && confirmed == null ? Stage.showKey : Stage.home,
        );
      }
      if (state.initialized) {
        final saved = await secureStore.read(key: _recoveryKey);
        if (saved == null) return _go(Stage.restoreKey);
        try {
          // Ключ остался с прошлого входа: сервер отключал этот телефон.
          // Сохранённым считается только ключ, про который человек сам
          // сказал, что записал его.
          final written = await secureStore.read(key: _keyConfirmed) == '1';
          return await restoreKey(saved, written: written);
        } on WrongKey {
          return _go(Stage.restoreKey);
        }
      }
      await createKey();
    } catch (e, s) {
      Logs().e('Шифрование не настроилось', e, s);
      setupError = e is AlienKey
          ? _alien
          : 'Не получилось настроить шифрование. Проверьте интернет.';
      notifyListeners();
    } finally {
      if (stage == Stage.home || stage == Stage.showKey) _password = null;
    }
  }

  static const _alien =
      'Сервер показывает не ваш ключ шифрования. Ничего не пишите и сообщите '
      'тому, кто следит за сервером.';

  /// Свой ключ сменился. Верить можно только тому, что открывается ключом
  /// восстановления: если сохранённый не подходит, спрашиваем новый.
  Future<void> confirmMyKey() async {
    final saved = recoveryKey;
    try {
      if (saved == null) throw const WrongKey();
      await _settleOwnKey(saved);
    } catch (e) {
      Logs().w('Свой ключ не подтвердился', e);
      if (_isNetwork(e)) {
        throw const UserError('Нет связи с сервером. Попробуйте ещё раз.');
      }
      if (e is AlienKey) throw const UserError(_alien);
      _go(Stage.restoreKey);
    }
  }

  Future<bool> _hasSecrets() async =>
      ((await client.encryption?.keyManager.isCached()) ?? false) &&
      ((await client.encryption?.crossSigning.isCached()) ?? false);

  /// Сверяет свой ключ с секретом и подписывает им этот телефон: без подписи
  /// родные не отдадут ему сообщения.
  Future<void> _settleOwnKey(String key) async {
    await guard.acceptOwnKey(key);
    final signing = client.encryption!.crossSigning;
    if (!signing.isSelfSigned) await signing.selfSign(recoveryKey: key);
  }

  String? setupError;

  /// Настройка могла оборваться там, где серверу нужен пароль, а он в памяти
  /// не хранится. Тогда помогает только новый вход.
  bool get canStartOver => _opened && client.isLogged();

  int _failedToOpen = 0;

  /// База не открылась и со второй попытки: файл испорчен или ключ к нему не
  /// подходит. Без этого выхода оставалось бы только удалить приложение.
  bool get canStartFresh => !kIsWeb && !restartNeeded && _failedToOpen > 1;

  /// Чистая база заведётся при следующем запуске, здесь делать больше нечего.
  bool restartNeeded = false;

  /// В скольких чатах есть своё, что ещё не ушло: при выходе оно пропадёт.
  Future<int> unsentChats() async {
    var count = 0;
    try {
      for (final room in client.rooms.toList()) {
        final waiting = await client.database.getEventList(
          room,
          onlySending: true,
        );
        final mine = waiting.any(
          (e) =>
              e.senderId == client.userID &&
              !e.status.isSent &&
              const {
                EventTypes.Message,
                EventTypes.Encrypted,
                EventTypes.Sticker,
              }.contains(e.type),
        );
        if (mine || (await HeldVoices.of(room.id)).isNotEmpty) count++;
      }
    } catch (e) {
      Logs().w('Неотправленное не сосчиталось', e);
    }
    return count;
  }

  /// Прежний файл и ключ остаются на телефоне в стороне, приложение
  /// начинает с чистой базы и ведёт на вход.
  Future<void> startFresh() async {
    await secureStore.write(key: _freshMark, value: '1');
    _failedToOpen = 0;
    if (_made) {
      // Открытую базу на ходу не сменить. До запуска прежний ключ на месте.
      restartNeeded = true;
      setupError =
          'Почти готово. Закройте приложение совсем и откройте его снова.';
      return notifyListeners();
    }
    await retrySetup();
  }

  Future<void> _putKeyAside() async {
    try {
      final key = await secureStore.read(key: _databaseKey);
      if (key != null) {
        await secureStore.write(key: '$_databaseKey-old', value: key);
      }
    } catch (e) {
      // Ключ, который телефон уже не отдаёт, и не давал открыть переписку.
      Logs().w('Прежний ключ не прочитался', e);
    }
    await secureStore.delete(key: _databaseKey);
  }

  Future<void> retrySetup() async {
    await Prefs.instance.loadAgain();
    setupError = null;
    notifyListeners();
    if (!_opened || client.onLoginStateChanged.value == null) {
      return start(_onOpen!);
    }
    await _afterLogin(fresh: false);
  }

  /// Создаёт ключи шифрования. Если ключи уже были, старая переписка на этом
  /// устройстве останется недоступной.
  Future<void> createKey() async {
    final key = await client.initCryptoIdentity();
    // Сначала в память: даже если запись не удастся, человек увидит ключ.
    recoveryKey = key;
    await secureStore.delete(key: _keyConfirmed);
    await secureStore.write(key: _recoveryKey, value: key);
    _password = null;
    await _settleOwnKey(key);
    _go(Stage.showKey);
  }

  /// Человек отложил сохранение ключа: напоминаем строкой в списке чатов.
  bool keyPending = false;
  static const _later = 'later';

  Future<void> confirmKeySaved({bool later = false}) async {
    await secureStore.write(key: _keyConfirmed, value: later ? _later : '1');
    keyPending = later;
    await _welcomeHome();
  }

  void showKeyAgain() => _go(Stage.showKey);

  Future<void> _welcomeHome() async {
    await AppLock.instance.enableByDefault();
    unawaited(_checkIfAdmin());
    unawaited(Phone.instance.settle());
    _go(Stage.home);
  }

  /// [written]: человек уже сохранил этот ключ у себя.
  Future<void> restoreKey(String key, {bool written = true}) async {
    final clean = recoveryKeyIn(key);
    try {
      // Прошлая попытка могла оборваться уже после того, как ключ подошёл.
      // Тогда его проверит _settleOwnKey: чужим ключом секрет не открыть.
      if (!(await client.getCryptoIdentityState()).connected) {
        await client.restoreCryptoIdentity(clean);
      }
      await _settleOwnKey(clean);
    } on AlienKey {
      throw const UserError(_alien);
    } catch (e) {
      Logs().w('Ключ не подошёл', e);
      if (_isNetwork(e)) {
        throw const UserError('Нет связи с сервером. Попробуйте ещё раз.');
      }
      if (e is MatrixException) {
        throw const UserError('Сервер не ответил как надо. Попробуйте позже.');
      }
      throw const WrongKey();
    }
    await secureStore.write(key: _recoveryKey, value: clean);
    await secureStore.write(key: _keyConfirmed, value: written ? '1' : _later);
    keyPending = !written;
    recoveryKey = clean;
    _password = null;
    await _welcomeHome();
  }

  /// Телефоны и браузеры, на которых открыт этот аккаунт. Свой первый.
  Future<List<Device>> devices() async {
    final all = await client.getDevices() ?? const <Device>[];
    return [...all]..sort((a, b) {
      if (a.deviceId == client.deviceID) return -1;
      if (b.deviceId == client.deviceID) return 1;
      return (b.lastSeenTs ?? 0).compareTo(a.lastSeenTs ?? 0);
    });
  }

  /// Отключает потерянный телефон: переписка на нём сотрётся, как только он
  /// выйдет на связь.
  Future<void> removeDevice(DeviceId id, String password) async {
    _password = password;
    try {
      await client.uiaRequestBackground(
        (auth) => client.deleteDevice(id, auth: auth),
      );
    } catch (e) {
      Logs().w('Телефон не отключился', e);
      throw _isNetwork(e)
          ? const UserError('Нет связи с сервером. Попробуйте ещё раз.')
          : e is MatrixException && e.errcode == 'M_LIMIT_EXCEEDED'
          ? UserError(_explain(e))
          : const UserError('Пароль не подошёл.');
    } finally {
      _password = null;
    }
  }

  Future<void> changePassword(String old, String fresh) async {
    try {
      await client.changePassword(
        fresh,
        oldPassword: old,
        logoutDevices: false,
      );
    } on MatrixException catch (e) {
      Logs().w('Пароль не сменился', e);
      throw UserError(
        e.errcode == 'M_WEAK_PASSWORD' || e.errcode == 'M_LIMIT_EXCEEDED'
            ? _explain(e)
            : 'Нынешний пароль не подошёл.',
      );
    } catch (e) {
      Logs().w('Пароль не сменился', e);
      throw const UserError('Нет связи с сервером. Попробуйте ещё раз.');
    }
  }

  static bool _isNetwork(Object e) =>
      e is http.ClientException || e is IOException || e is TimeoutException;

  /// Сервер сам отключил этот телефон: об этом сказано на экране входа.
  /// Отметка переживает перезапуск: вход остаётся коротким, с подставленным
  /// адресом и логином, пока человек не войдёт снова.
  bool kicked = false;
  static const _kickedMark = 'kicked';

  /// Записку об отключении закрыли крестиком. Кнопка входа и подставленные
  /// адрес с логином при этом остаются.
  bool kickedNoteHidden = false;
  bool _leaving = false;
  Timer? _netKick;

  void forgetKicked() {
    if (!kicked || kickedNoteHidden) return;
    kickedNoteHidden = true;
    notifyListeners();
  }

  /// Выход стирает переписку с телефона. Без связи с сервером телефон остался
  /// бы у него в списке, а вернуться было бы нельзя, поэтому сначала
  /// проверяется связь. [offline]: человек предупреждён и всё равно выходит.
  Future<void> logout({bool offline = false}) async {
    if (!offline) {
      try {
        await client.getTokenOwner().timeout(const Duration(seconds: 10));
      } on MatrixException {
        // Сервер ответил: телефон, который он уже отключил, тоже выходит.
      } catch (e) {
        Logs().w('Выход: сервер не ответил', e);
        throw const Unreachable();
      }
    }
    _leaving = true;
    await Phone.instance.leave();
    try {
      await client.logout();
    } finally {
      _leaving = false;
      // Библиотека стирает переписку, даже если сервер не ответил. Ключ от неё
      // остаться не должен.
      if (!client.isLogged()) await _wipe();
    }
  }

  /// Папка нужна и дальше: следующий вход бывает без перезапуска.
  Future<void> _wipeFiles() async {
    await (await Media.storage()).delete(recursive: true);
    await Media.storage();
  }

  Future<void>? _wiping;

  Future<void> _wipe() => _wiping ??= () async {
    final kept = kicked;
    var keepKey = false;
    try {
      keepKey =
          kept &&
          await secureStore.read(key: _recoveryKey) != null &&
          await secureStore.read(key: _keyConfirmed) != '1';
    } catch (e) {
      Logs().w('Не прочитался ключ', e);
    }
    // Сбой на одном шаге не должен оставить на телефоне всё остальное.
    for (final step in <Future<void> Function()>[
      Phone.instance.leave,
      if (Calls.instance.current != null) Calls.instance.hangUp,
      // Сервер отключил телефон, а ключ восстановления человек ещё не
      // сохранил: другого экземпляра нет, без него пропадёт вся история.
      if (!keepKey) () => secureStore.delete(key: _recoveryKey),
      if (!keepKey) () => secureStore.delete(key: _keyConfirmed),
      if (!kept) () => secureStore.delete(key: _kickedMark),
      kept ? guard.rest : guard.forget,
      AppLock.instance.forget,
      if (!kIsWeb) _wipeFiles,
      CallNotes.clear,
      Arrivals.instance.forget,
    ]) {
      try {
        await step();
      } catch (e) {
        Logs().w('Не всё стёрлось', e);
      }
    }
    // Отключил сервер, а войдёт снова тот же человек: его папки и имена
    // родных остаются, недописанное стирается.
    kept
        ? Prefs.instance.change(() => Prefs.instance.drafts = {})
        : Prefs.instance.forgetPerson();
    recoveryKey = null;
    keyPending = false;
    setupError = null;
    _password = null;
    isAdmin = false;
    _go(Stage.welcome);
  }().whenComplete(() => _wiping = null);

  /// Чаты семьи. Служебную комнату управления сервером не показываем.
  List<Room> get chats => [
    for (final room in client.rooms)
      if (room.membership == Membership.join &&
          !room.isSpace &&
          !_isService(room))
        room,
  ];

  /// Временные комнаты групповых звонков. В списках их быть не должно: там
  /// сошлись бы люди из разных семей.
  static const _hallType = 'ru.svoi.hall';
  final _halls = <String>{};

  /// Комнаты, где этот телефон сейчас сам. Отдельно от [_halls]: вышедший
  /// может вернуться, а прятать комнату из списков надо всегда.
  final _inside = <String>{};

  bool _isHall(Room room) =>
      _halls.contains(room.id) ||
      room.getState(EventTypes.RoomCreate)?.content['type'] == _hallType;

  Future<String> openHall() async {
    final id = await client.createRoom(
      preset: CreateRoomPreset.publicChat,
      creationContent: const {'type': _hallType, 'm.federate': false},
      initialState: [
        StateEvent(
          type: EventTypes.HistoryVisibility,
          content: const {'history_visibility': 'joined'},
        ),
      ],
    );
    _halls.add(id);
    _inside.add(id);
    return id;
  }

  /// Номер комнаты приходит в зашифрованном вызове, угадать его нельзя.
  Future<void> enterHall(String id) async {
    _halls.add(id);
    if (!_inside.add(id)) return;
    try {
      // Зависший запрос ждал бы больше минуты, а в разговоре тишина.
      await client.joinRoomById(RoomId(id)).timeout(const Duration(seconds: 8));
    } catch (_) {
      _inside.remove(id);
      rethrow;
    }
  }

  /// Членство в комнате одно на все телефоны человека. Телефон, который в
  /// звонок не входил, из комнаты не выходит: иначе он выгнал бы второй.
  Future<void> leaveHall(String id) async {
    if (!_inside.remove(id)) return;
    try {
      await client.leaveRoom(RoomId(id));
      await client.forgetRoom(RoomId(id));
    } catch (e) {
      Logs().w('Комната звонка не закрылась', e);
    }
  }

  /// Приложение могли закрыть посреди звонка: комнаты прошлых звонков больше
  /// не нужны.
  void _sweepHalls() {
    for (final room in client.rooms.toList()) {
      if (room.membership != Membership.join || _halls.contains(room.id)) {
        continue;
      }
      final made = room.getState(EventTypes.RoomCreate);
      if (made is! Event || made.content['type'] != _hallType) continue;
      // Свежая комната может быть нужна: по ней сейчас говорит второй телефон
      // этого же человека.
      if (Net.now().difference(made.originServerTs).inHours >= 12) {
        _halls.add(room.id);
        _inside.add(room.id);
        unawaited(leaveHall(room.id));
      }
    }
  }

  /// Личный чат с этим человеком, если он есть.
  Room? chatWith(String userId) =>
      chats.where((r) => r.personal && r.peer == userId).firstOrNull;

  Future<String> myName() async {
    try {
      final me = await client.fetchOwnProfile();
      return me.displayName ?? client.userID!.localpart;
    } catch (_) {
      return client.userID!.localpart;
    }
  }

  bool _isService(Room room) {
    if (_isHall(room)) return true;
    bool service(String? id) => id != null && UserId(id).localpart == 'conduit';
    return service(room.peer) ||
        service(room.getState(EventTypes.RoomCreate)?.senderId);
  }

  final _joining = <String>{};

  /// На сервере только семья, поэтому приглашения в чаты принимаются сами.
  void _acceptInvites() {
    for (final room in client.rooms) {
      if (room.membership != Membership.invite || !_joining.add(room.id)) {
        continue;
      }
      _enter(() async {
        final peer = room.directChatMatrixID;
        try {
          await room.join();
          if (peer != null) await _marked(room, peer);
        } catch (e) {
          Logs().w('Не удалось войти в чат', e);
        } finally {
          _joining.remove(room.id);
        }
      });
    }
    _healPairs();
    _sweepHalls();
  }

  /// Вход в чаты строго по одному. Список личных чатов на сервере один и
  /// переписывается целиком: два входа сразу затирали пометку друг друга, и
  /// чат с родным назывался «Группа».
  Future<void> _entering = Future.value();
  void _enter(Future<void> Function() job) =>
      _entering = _entering.then((_) => job());

  /// Ждёт, пока телефон сам увидит пометку: следующая запись строится на ней.
  Future<void> _marked(Room room, String peer) async {
    final until = DateTime.now().add(const Duration(seconds: 6));
    while (DateTime.now().isBefore(until)) {
      final marked = client.directChats[peer];
      if ((marked as List?)?.contains(room.id) ?? false) return;
      try {
        await client.onSync.stream.first.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        // Проверим ещё раз.
      }
    }
  }

  final _healed = <String>{};

  /// Чат на двоих без названия, потерявший пометку в прежних версиях.
  /// У группы название есть всегда, поэтому спутать их нельзя.
  void _healPairs() {
    for (final room in client.rooms) {
      if (room.membership != Membership.join ||
          room.isSpace ||
          room.isDirectChat ||
          room.name.trim().isNotEmpty ||
          !room.encrypted ||
          room.summary.mJoinedMemberCount != 2 ||
          (room.summary.mInvitedMemberCount ?? 0) != 0 ||
          _isService(room) ||
          _healed.contains(room.id)) {
        continue;
      }
      _healed.add(room.id);
      _enter(() async {
        try {
          final others = [
            for (final user in await room.requestParticipants(const [
              Membership.join,
              Membership.invite,
            ]))
              if (user.id != client.userID) user.id,
          ];
          if (others.length != 1 || room.isDirectChat) return;
          await room.addToDirectChat(UserId(others.single));
          await _marked(room, others.single);
        } catch (e) {
          _healed.remove(room.id);
          Logs().w('Личный чат не помечен', e);
        }
      });
    }
  }

  /// Кого человек может выбрать. Тот, кто следит за сервером, видит всех.
  /// Остальные видят только тех, с кем уже есть общий чат: нового человека
  /// находят по логину, см. [findByLogin].
  ///
  /// [everyone]: нужен ли администратору весь сервер. Там живёт не одна семья,
  /// поэтому в списке родных ему чужие ни к чему.
  Future<List<Profile>> people({bool everyone = true}) async {
    try {
      return await _loadPeople(everyone);
    } catch (e, s) {
      Logs().w('Список людей не загрузился', e, s);
      rethrow;
    }
  }

  Future<List<Profile>> _loadPeople(bool everyone) async {
    await _adminChecked;
    final ids = <String>{};
    for (final room in client.rooms) {
      if (room.membership != Membership.join || _isService(room)) continue;
      if (room.peer case final peer?) {
        ids.add(peer);
        continue;
      }
      const inside = [Membership.join, Membership.invite];
      try {
        ids.addAll([
          for (final user in await room.requestParticipants(inside)) user.id,
        ]);
      } catch (_) {
        // Без связи хватит тех, кого телефон уже знает.
        ids.addAll([for (final user in room.getParticipants(inside)) user.id]);
      }
    }
    final near = {...ids};
    if (everyone && isAdmin) {
      try {
        final answer = await _admin(
          'GET',
          'users?limit=500&deactivated=false',
          null,
          2,
        );
        ids.addAll([
          for (final user in (answer['users'] as List).cast<Map>())
            user['name'] as String,
        ]);
      } catch (e) {
        // Сервер ещё не обновлён или нет связи: остаются знакомые.
        Logs().w('Полный список людей не получен', e);
      }
    }
    ids
      ..remove(client.userID)
      ..removeWhere((id) => id.localpart == 'conduit');
    final found = await Future.wait([
      for (final id in ids) client.getProfileFromUserId(UserId(id)),
    ]);
    found.sort(
      (a, b) => nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase()),
    );
    // Запоминаются только знакомые: из этого списка берут поиск и «Родные».
    _people = [
      for (final p in found)
        if (near.contains(p.userId)) p,
    ];
    return found;
  }

  /// Человек по точному логину. null, если такого на сервере нет.
  Future<Profile?> findByLogin(String typed) async {
    final login = typed
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp('^@'), '')
        .split(':')
        .first;
    if (!RegExp(r'^[a-z0-9._=\-/+]+$').hasMatch(login)) return null;
    final id = '@$login:${client.userID!.domain}';
    if (id == client.userID) return null;
    try {
      final info = await client.getUserProfile(id, maxCacheAge: Duration.zero);
      return Profile(
        userId: UserId(id),
        displayName: info.displayname,
        avatarUrl: info.avatarUrl,
      );
    } on MatrixException catch (e) {
      if (e.errcode == 'M_NOT_FOUND') return null;
      rethrow;
    }
  }

  /// Последний известный список: без связи показывать пустоту незачем.
  List<Profile> _people = const [];
  List<Profile> get knownPeople => _people;

  static String nameOf(Profile p) =>
      Prefs.instance.nicknames[p.userId] ?? p.displayName ?? p.userId.localpart;

  Future<Room> openDirectChat(String userId) async {
    final id = await client.startDirectChat(
      UserId(userId),
      enableEncryption: true,
    );
    final room = client.getRoomById(id)!;
    // Что чат личный, телефон узнаёт из следующей новости сервера. До неё он
    // назывался бы «Группа».
    final until = DateTime.now().add(const Duration(seconds: 6));
    while (room.peer == null && DateTime.now().isBefore(until)) {
      try {
        await client.onSync.stream.first.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        // Проверим ещё раз.
      }
    }
    // Пометку «личный чат» хранит сервер. Если в чате есть кто-то ещё,
    // написанное и ключ звонка ушли бы и ему.
    final inside = {
      for (final user in room.getParticipants([
        Membership.join,
        Membership.invite,
      ]))
        user.id,
    }..removeAll([client.userID, userId]);
    if (inside.isNotEmpty) {
      throw const UserError('В этом чате есть кто-то ещё. Откройте группу.');
    }
    return room;
  }

  Future<Room> createGroup(String name, List<String> members) async {
    final id = await client.createGroupChat(
      groupName: name,
      enableEncryption: true,
      invite: members,
      // Хозяин группы один: только он убирает людей и меняет название.
      preset: CreateRoomPreset.privateChat,
      federated: false,
      // Закрепить сообщение может каждый, остальное осталось за хозяином.
      powerLevelContentOverride: {
        // Этот список сервер берёт целиком, вместо своего.
        'events': {
          EventTypes.RoomPinnedEvents: 0,
          EventTypes.Encryption: 100,
          EventTypes.HistoryVisibility: 100,
          EventTypes.RoomPowerLevels: 100,
          'm.room.server_acl': 100,
          EventTypes.RoomTombstone: 150,
        },
      },
    );
    final room = client.getRoomById(id)!;
    await guard.expect(room, members);
    return room;
  }

  /// Следит ли этот человек за сервером: первый зарегистрированный.
  bool isAdmin = false;

  Future<void> _adminChecked = Future.value();

  Future<void> _checkIfAdmin() => _adminChecked = () async {
    try {
      await _admin('GET', 'registration_tokens');
      isAdmin = true;
    } on UserError {
      isAdmin = false;
    } catch (_) {
      // Сервер не ответил вовсе. Это не значит «не администратор»: спросим
      // ещё раз, иначе до перезапуска пропали бы приглашения и сброс пароля.
      Timer(const Duration(seconds: 20), () {
        if (client.isLogged() && stage == Stage.home) {
          unawaited(_checkIfAdmin());
        }
      });
    }
    notifyListeners();
  }();

  Future<Map<String, Object?>> _admin(
    String method,
    String path, [
    Map<String, Object?>? body,
    int version = 1,
  ]) async {
    final request =
        http.Request(
            method,
            client.homeserver!.resolve('/_synapse/admin/v$version/$path'),
          )
          ..headers['authorization'] = 'Bearer ${client.accessToken}'
          ..headers['content-type'] = 'application/json';
    if (body != null) request.body = jsonEncode(body);
    final answer = await http.Response.fromStream(
      await client.httpClient
          .send(request)
          .timeout(const Duration(seconds: 20)),
    );
    if (answer.statusCode != 200) {
      throw const UserError('Сервер не ответил как надо. Попробуйте позже.');
    }
    return jsonDecode(utf8.decode(answer.bodyBytes)) as Map<String, Object?>;
  }

  /// Забытый пароль. Новый временный видит только тот, кто следит за
  /// сервером, и передаёт его лично. Переписку пароль не открывает: для неё
  /// нужен ключ восстановления.
  ///
  /// [signOut]: телефон потерян. Все телефоны человека выходят из аккаунта,
  /// как только окажутся в сети; войти снова можно только с новым паролем.
  Future<String> resetPassword(String userId, {bool signOut = false}) async {
    const letters = 'abcdefghjkmnpqrstuvwxyz23456789';
    final random = Random.secure();
    final fresh = [
      for (var i = 0; i < 12; i++) letters[random.nextInt(letters.length)],
    ].join();
    await _admin('POST', 'reset_password/${Uri.encodeComponent(userId)}', {
      'new_password': fresh,
      'logout_devices': signOut,
    });
    return fresh;
  }

  Future<void> createInvite() => _admin('POST', 'registration_tokens/new', {
    'uses_allowed': 1,
    'expiry_time': DateTime.now()
        .add(const Duration(days: 7))
        .millisecondsSinceEpoch,
  });

  Future<void> revokeInvite(IssuedInvite invite) => _admin(
    'DELETE',
    'registration_tokens/${Uri.encodeComponent(invite.code)}',
  );

  /// Только одноразовые: служебный код сервера сюда не попадает.
  Future<List<IssuedInvite>> invites() async {
    final answer = await _admin('GET', 'registration_tokens');
    return [
      for (final token
          in (answer['registration_tokens'] as List)
              .cast<Map<String, Object?>>())
        if (token['uses_allowed'] == 1 && token['completed'] == 0)
          IssuedInvite(
            client.homeserver!.host,
            token['token'] as String,
            token['expiry_time'] is int
                ? DateTime.fromMillisecondsSinceEpoch(
                    token['expiry_time'] as int,
                  )
                : null,
            client.userID?.localpart,
          ),
    ].where((i) => i.until?.isAfter(DateTime.now()) ?? true).toList();
  }

  /// Разовый пропуск в звонок. Сервер выдаёт его только участникам чата.
  Future<({String url, String token})> callAccess(
    String roomId,
    String callId,
  ) async {
    final transports = await client.request(
      RequestType.GET,
      '/client/v1/rtc/transports',
    );
    final url =
        (transports['transports'] as List).cast<Map>().firstWhere(
              (t) => t['type'] == 'livekit',
            )['url']
            as String;
    final answer = await client.request(
      RequestType.POST,
      '/client/v1/rtc/livekit/get_token',
      contentType: 'application/json',
      data: jsonEncode({
        'url': url,
        'room_id': roomId,
        'slot_id': 'svoi#$callId',
        'member_id': client.generateUniqueTransactionId(),
      }),
    );
    return (url: url, token: answer['jwt'] as String);
  }
}

/// «В сети» человек только с открытым приложением. Android держит связь и при
/// закрытом экране: без этого он был бы «в сети» круглые сутки, и ему звонили
/// бы ночью.
class _Seen with WidgetsBindingObserver {
  _Seen(this._client) {
    _set(WidgetsBinding.instance.lifecycleState);
    Prefs.instance.addListener(_tell);
    // Приложение могут закрыть без предупреждения, поэтому отметка обновляется
    // и по ходу дела. Чаще незачем: каждую сервер рассылает всем родным.
    Timer.periodic(const Duration(minutes: 5), (_) {
      if (!_away) unawaited(_mark());
    });
  }
  final Client _client;

  /// Приложения нет на экране. Пока система молчит, считаем, что нет: iPhone
  /// и Android запускают его и без экрана, ради уведомлений.
  bool _away = !kIsWeb;
  String? _told;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _set(state);

  void _set(AppLifecycleState? state) {
    // Шторка поверх приложения или запрос разрешения: человек ещё здесь.
    if (state != null && state != AppLifecycleState.inactive) {
      _away = state != AppLifecycleState.resumed;
    }
    _tell();
  }

  void _tell() {
    final show = Prefs.instance.showOnline;
    _client.syncPresence = _away || !show ? PresenceType.offline : null;
    final now = '$_away $show';
    if (_told == now) return;
    final first = _told == null;
    _told = now;
    // Запуск без экрана ничего не говорит о человеке: прежняя отметка верна.
    if (first && _away) return;
    unawaited(_mark());
  }

  Future<void> _mark() async {
    final me = _client.userID;
    if (me == null || !_client.isLogged()) return;
    final show = Prefs.instance.showOnline;
    try {
      await _client.setPresence(
        me,
        _away || !show ? PresenceType.offline : PresenceType.online,
        statusMsg: LastSeen.write(show ? DateTime.now() : null),
      );
    } catch (e) {
      Logs().v('Отметка о заходе не ушла', e);
    }
  }
}
