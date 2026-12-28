import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/encryption/utils/base64_unpadded.dart';
import 'package:matrix/matrix.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import 'personal.dart';
import 'trust.dart';

/// Кто на самом деле прислал сообщение.
enum Origin {
  /// Устройство подтвердил сам отправитель.
  genuine,

  /// Доказать нельзя: незнакомое устройство или непринятая смена ключа.
  unsure,

  /// Подставлено сервером.
  fake,
}

/// Связывает книгу ключей с чатами: проверяет их перед отправкой и отличает
/// настоящие сообщения от подставленных сервером.
class Guard extends ChangeNotifier {
  static const _place = 'trust';
  final Client _client;
  final FlutterSecureStorage _secure;
  TrustBook _book = TrustBook();
  final _rooms = <String, RoomTrust>{};
  final _genuine = <String, Origin>{};
  final _asked = <String>{};
  Future<void> _saving = Future.value();

  Guard(this._client, this._secure);

  /// Собеседник чата, который хозяин телефона начинал как личный.
  String? soleOther(Room room) =>
      _book.soleOther(room.id, _client.userID ?? '');

  Future<void> load() async {
    final saved = await _secure.read(key: _place);
    if (saved == null) return;
    try {
      _book = TrustBook.fromJson(jsonDecode(saved) as Map<String, Object?>);
    } catch (e) {
      // Запись испорчена. С пустой книгой приложение спросит о каждом заново,
      // а без неё переписка не открылась бы совсем.
      Logs().e('Книга ключей не прочиталась', e);
      await _secure.write(key: '$_place-old', value: saved);
      _book = TrustBook();
    }
    if (_book.since == null) await _startNow();
  }

  /// Слушает ключи и сообщения с сервера. [seen]: этот телефон уже получал
  /// переписку раньше, то есть первая порция не история.
  void listen({required bool seen}) {
    var live = seen;
    _client.onToDeviceEvent.stream.listen((event) {
      if (event.type != EventTypes.RoomKey) return;
      final from = event.encryptedContent?.tryGet<String>('sender_key');
      final room = event.content.tryGet<String>('room_id');
      final session = event.content.tryGet<String>('session_id');
      if (from == null || room == null || session == null) return;
      if (!_book.rememberReceived(room, session, from)) return;
      _saveSoon();
      if (_genuine.containsValue(Origin.unsure)) {
        _forgetOrigins();
        notifyListeners();
      }
    });
    _client.onSync.stream.listen((sync) {
      if (!live) {
        live = true;
        return;
      }
      final since = _book.since?.subtract(const Duration(hours: 1));
      if (since == null) return;
      for (final joined in sync.rooms?.join?.values ?? <JoinedRoomUpdate>[]) {
        for (final event in joined.timeline?.events ?? <MatrixEvent>[]) {
          if (event.type == EventTypes.Encrypted &&
              event.originServerTs.isBefore(since)) {
            _book.rememberBackdated(event.eventId);
            _saveSoon();
          }
        }
      }
    });
    _client.onLoginStateChanged.stream.listen((state) {
      if (state == LoginState.loggedOut) live = false;
    });
  }

  Timer? _saveTimer;

  /// Ключи приходят пачками, записывать каждый отдельно незачем.
  void _saveSoon() => _saveTimer ??= Timer(const Duration(seconds: 1), () {
    _saveTimer = null;
    unawaited(_save());
  });

  Future<void> _startNow() {
    _book.since = DateTime.now();
    return _save();
  }

  /// Сервер отключил телефон. Закреплённые ключи и сверки остаются: иначе
  /// после нового входа он подставил бы свои, и никто бы этого не заметил.
  Future<void> rest() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    _rooms.clear();
    _genuine.clear();
    _asked.clear();
    _book.renew();
    await _save();
  }

  Future<void> forget() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    _book = TrustBook();
    _rooms.clear();
    _genuine.clear();
    _asked.clear();
    await _saving;
    await _secure.delete(key: _place);
  }

  // Записи идут по очереди, чтобы старая не легла поверх новой.
  Future<void> _save() => _saving = _saving
      .catchError((Object _) {})
      .then((_) => _secure.write(key: _place, value: jsonEncode(_book)));

  CrossSigningKey? _master(String person) =>
      _client.userDeviceKeys[person]?.masterKey;

  String? keyOf(String person) => _master(person)?.ed25519Key;

  bool isVerified(String person) => _book.isVerified(person, keyOf(person));

  bool isChanged(String person) => _book.isChanged(person, keyOf(person));

  /// Можно ли писать, не дожидаясь новой проверки. Ключи всё равно получат
  /// только закреплённые люди, поэтому проверка здесь для человека, а не для
  /// защиты.
  bool ready(Room room) {
    if (!room.encrypted ||
        !(_rooms[room.id]?.ok ?? true) ||
        !_book.isOpened(room.id)) {
      return false;
    }
    // Вступление могло прийти так, что новой проверки ещё не было: тогда
    // сначала проверка, потом отправка.
    final here = room
        .getParticipants([Membership.join, Membership.invite])
        .map((user) => user.id);
    return !_book.hasStrangers(room.id, here);
  }

  /// Последний итог проверки, для показа на экране.
  RoomTrust? of(Room room) => _rooms[room.id];

  Future<Iterable<String>> _members(Room room) async {
    if (_book.knows(room.id)) {
      return (await room.requestParticipants()).map((user) => user.id);
    }
    // У только что открытого чата местный список бывает неполным, и родные
    // показались бы новыми людьми. Первый раз состав берётся с сервера.
    final events = await _client.getMembersByRoom(room.id);
    return [
      for (final event in events ?? const <MatrixEvent>[])
        if (const {'join', 'invite'}.contains(event.content['membership']))
          event.stateKey!,
    ];
  }

  /// Сверяет ключи и состав чата. Без этой проверки ничего не отправляется.
  /// [opened]: чат открыл человек. Сообщение или вызов, пришедшие сами,
  /// доверия никому не дают.
  Future<RoomTrust> check(Room room, {required bool opened}) async {
    // Сервер мог подставить открытый чат вместо настоящего. Туда не уходит
    // ничего: ни текст, ни ключ звонка.
    if (!room.encrypted) {
      const open = RoomTrust({}, {}, open: true);
      _rooms[room.id] = open;
      notifyListeners();
      return open;
    }
    final me = _client.userID!;
    final members = await _members(room);
    // Пометку «личный чат» ставит сервер. Верим ей, только если кроме нас в
    // чате один собеседник: иначе он выдал бы лишнего за знакомого.
    // И только если экран покажет этот чат личным: число участников и
    // местный список приходят отдельно и могут расходиться со списком.
    final marked = room.peer;
    final partner =
        marked != null && members.every((p) => p == marked || p == me)
        ? marked
        : null;
    if (partner != null && !_book.knows(room.id)) {
      // В личном чате двое. Третий, которого добавил сервер, должен быть
      // замечен и при самом первом открытии.
      _book.expect(room.id, {partner, me});
    } else if (partner == null && !_book.knows(room.id)) {
      // Группу создали не на этом телефоне: её состав пришёл с сервера, и он
      // мог добавить лишнего. Человек один раз подтверждает список сам.
      _book.expect(room.id, {me});
    }
    if (partner != null && _book.hasPerson(room.id, partner)) {
      _book.markPair(room.id);
    }
    final people = {...members, ?partner, me};
    await _client.updateUserDeviceKeys(additionalUsers: people);
    final before = jsonEncode(_book);
    final trust = _book.check(
      room.id,
      {for (final person in people) person: keyOf(person)},
      opened: opened,
      me: _client.userID,
      gone: [
        for (final user in room.getParticipants(const [
          Membership.leave,
          Membership.ban,
        ]))
          user.id,
      ],
    );
    // Второй заслон: на заблокированный ключ библиотека не шифрует вовсе.
    for (final person in trust.changed) {
      final key = _master(person);
      if (key != null && !key.blocked) await key.setBlocked(true);
    }
    if (jsonEncode(_book) != before) await _save();
    for (final person in people) {
      await _vouch(person);
    }
    if (trust.changed.isNotEmpty) _forgetOrigins();
    _rooms[room.id] = trust;
    notifyListeners();
    return trust;
  }

  /// Библиотека отдаёт ключи сообщений только людям с отметкой о доверии, а
  /// ставится она лишь закреплённому в книге ключу. Поэтому человек, которого
  /// сервер добавит в последний миг, ничего не прочитает.
  Future<void> _vouch(String person) async {
    final key = _master(person);
    if (key == null) return;
    final trusted = _book.mayRead(person, key.ed25519Key);
    if (key.directVerified != trusted) await key.setVerified(trusted, false);
  }

  void _forgetOrigins() {
    _genuine.clear();
    _asked.clear();
  }

  Future<void> expect(Room room, Iterable<String> people) {
    _book.expect(room.id, {...people, _client.userID!});
    return _save();
  }

  Future<void> acceptPerson(Room room, String person) async {
    _book.acceptPerson(room.id, person);
    await _save();
    await check(room, opened: true);
    _freshOrigins();
  }

  /// До согласия сообщения человека помечены «Отправитель не подтверждён».
  /// После него их надо проверить заново: пометка осталась бы до перезапуска.
  void _freshOrigins() {
    _forgetOrigins();
    notifyListeners();
  }

  /// Человек посмотрел на список группы и узнал всех.
  Future<void> acceptPeople(Room room, Iterable<String> people) async {
    for (final person in people) {
      _book.acceptPerson(room.id, person);
    }
    await _save();
    await check(room, opened: true);
    _freshOrigins();
  }

  Future<void> removePerson(Room room, String person) async {
    _book.removePerson(room.id, person);
    await _save();
  }

  Future<void> acceptKey(String person) => _accept(person, null);

  Future<void> setVerified(String person, bool value) => _accept(person, value);

  Future<void> _accept(String person, bool? verified) async {
    final key = _master(person);
    final value = key?.ed25519Key;
    if (key == null || value == null) return;
    verified == null
        ? _book.acceptKey(person, value)
        : _book.setVerified(person, value, verified);
    if (key.blocked) await key.setBlocked(false);
    await _vouch(person);
    await _save();
    _forgetOrigins();
    for (final id in _rooms.keys.toList()) {
      final room = _client.getRoomById(RoomId(id));
      if (room != null) await check(room, opened: false);
    }
    notifyListeners();
  }

  /// Закреплён ли свой ключ. Без этого чаты не открываются.
  bool get knowsOwnKey {
    final me = _client.userID!;
    return _book.isPinned(me, keyOf(me));
  }

  /// Свой ключ после его создания или восстановления. Закрепляется только
  /// тот, чья секретная половина лежит на этом телефоне: ответ сервера на
  /// вопрос «какой у меня ключ» ничего не доказывает.
  Future<void> acceptOwnKey(String recoveryKey) async {
    final me = _client.userID!;
    final vault = _client.encryption!.ssss.open(
      EventTypes.CrossSigningMasterKey,
    );
    await vault.unlock(recoveryKey: recoveryKey, postUnlock: false);
    final secret = base64decodeUnpadded(
      await vault.getStored(EventTypes.CrossSigningMasterKey),
    );
    final mine = vod.PkSigning.fromSecretKey(base64Encode(secret)).publicKey
        .toBase64();
    await _client.updateUserDeviceKeys(additionalUsers: {me});
    if (keyOf(me) == null) {
      throw TimeoutException('Свой ключ ещё не пришёл с сервера');
    }
    if (keyOf(me) != mine) {
      throw const AlienKey();
    }
    await acceptKey(me);
    await _startNow();
  }

  String? codeWith(String person) {
    final mine = keyOf(_client.userID!);
    final theirs = keyOf(person);
    if (mine == null || theirs == null) return null;
    return safetyCode(_client.userID!, mine, person, theirs);
  }

  /// Своё сообщение, которое ещё в пути. Отметку об отправке мог приписать и
  /// сервер, поэтому чужим сообщениям она ничего не даёт.
  bool _onItsWay(Event event) =>
      event.senderId == _client.userID && !event.status.isSynced;

  static bool _wasEncrypted(Event event) =>
      event.type == EventTypes.Encrypted ||
      event.originalSource?.type == EventTypes.Encrypted;

  /// Можно ли показывать сообщение. Подставленное сервером нельзя.
  bool looksGenuine(Event event) => _originOf(event) != Origin.fake;

  /// Показывать ли пометку «Отправитель не подтверждён».
  bool isUnsure(Event event) => _originOf(event) == Origin.unsure;

  /// Проверка устройства идёт в фоне: пока она не закончилась, сообщение
  /// показывается без пометки.
  Origin _originOf(Event event) {
    if (event.redacted || _onItsWay(event)) return Origin.genuine;
    if (event.type == EventTypes.Encrypted) return Origin.genuine;
    final encrypted = _wasEncrypted(event);
    if (!encrypted && event.senderId != _client.userID) return Origin.fake;
    // Если ответ на отправку пришёл позже самой синхронизации, библиотека
    // подменяет в открытом чате своё сообщение черновиком без пометки о
    // шифровании. Настоящий вид сообщения остаётся в базе.
    final id = encrypted ? event.eventId : 'own ${event.eventId}';
    if (_asked.add(id)) {
      unawaited(
        (encrypted ? origin(event) : _storedOrigin(event)).then((found) {
          _genuine[id] = found;
          if (found != Origin.genuine) notifyListeners();
        }, onError: (Object _) => _asked.remove(id)),
      );
    }
    return _genuine[id] ?? Origin.genuine;
  }

  Future<Origin> _storedOrigin(Event shown) async {
    final stored = await _client.database.getEventById(
      shown.eventId,
      shown.room,
    );
    return stored != null &&
            _wasEncrypted(stored) &&
            stored.type == shown.type &&
            const DeepCollectionEquality().equals(stored.content, shown.content)
        ? origin(stored)
        : Origin.fake;
  }

  /// Точно ли событие отправлено с устройства, которое подтвердил владелец.
  Future<bool> isFromOwner(Event event) async =>
      await origin(event) == Origin.genuine;

  /// Подлинное сообщение ещё и должно быть от человека из этого чата: ключ
  /// постороннего сервер мог закрепить через другой чат, а потом положить
  /// его сообщение в переписку с родным, где имя отправителя не пишется.
  Future<Origin> origin(Event event) async {
    final found = await _originByKeys(event);
    if (found != Origin.genuine) return found;
    final room = event.room;
    final sender = event.senderId;
    if (sender == _client.userID) return found;
    if (!_book.knows(room.id)) await check(room, opened: false);
    // Чат на двоих по своей книге остаётся личным, даже если сервер снял
    // пометку: третий в нём не «не подтверждён», а чужой.
    final sole = _book.soleOther(room.id, _client.userID!);
    if (room.personal || sole != null) {
      return sender == (sole ?? room.peer) ? found : Origin.fake;
    }
    if (_book.hasPerson(room.id, sender)) return found;
    // Старые сообщения того, кто потом вышел из группы. Запись «вышел»
    // на сервере открытая, поэтому верим своей книге: человек должен был
    // раньше состоять в этом чате с согласия хозяина телефона.
    return _book.wasPerson(room.id, sender) ? found : Origin.unsure;
  }

  Future<Origin> _originByKeys(Event event) async {
    if (!_wasEncrypted(event)) return Origin.fake;
    final session = event.originalSource?.content.tryGet<String>('session_id');
    final keys = _client.encryption?.keyManager;
    if (session == null || keys == null) return Origin.unsure;
    final found = await keys.loadInboundGroupSession(event.room.id, session);
    // Сервер волен вернуть под этим номером другой ключ из копии, а потом
    // подменить его настоящим. Поэтому сообщение расшифровывается заново:
    // показанное должно открываться именно тем ключом, который лежит сейчас.
    if (found?.inboundGroupSession case final opened?) {
      if (opened.sessionId != session || !_opens(opened, event)) {
        return Origin.fake;
      }
    }
    final received = _book.receivedFrom(event.room.id, session);
    final senderKey = received ?? found?.senderKey;
    if (found == null || senderKey == null || senderKey.isEmpty) {
      return Origin.unsure;
    }
    // Ключ из резервной копии: положить её мог и сервер, вместе с чужим
    // именем. Для истории до входа другого источника нет, для новых
    // сообщений это повод не верить.
    final copied = received == null && found.content.containsKey('sender_key');
    final since = _book.since;
    if (copied &&
        since != null &&
        (event.originServerTs.isAfter(since) ||
            _book.isBackdated(event.eventId))) {
      return Origin.unsure;
    }
    final known = _book.ownerOf(senderKey);
    if (known != null) {
      return known == event.senderId ? Origin.genuine : Origin.fake;
    }
    var device = _client.getUserDeviceKeysByCurve25519Key(senderKey);
    if (device == null || !_signed(device)) {
      await _client.updateUserDeviceKeys(additionalUsers: {event.senderId});
      device = _client.getUserDeviceKeysByCurve25519Key(senderKey);
    }
    // Устройство могли давно удалить: для старых сообщений это не подмена.
    if (device == null) return copied ? Origin.genuine : Origin.unsure;
    if (device.userId != event.senderId || !_signed(device)) return Origin.fake;
    // Первый звонок или сообщение в чате, который ещё не открывали: ключи
    // закрепляются так же, как при открытии.
    if (!_book.knows(event.room.id)) await check(event.room, opened: false);
    // Запоминать можно только устройство человека, чей ключ уже закреплён.
    if (!_book.isPinned(event.senderId, keyOf(event.senderId))) {
      return Origin.unsure;
    }
    if (_book.rememberDevice(senderKey, event.senderId)) await _save();
    return Origin.genuine;
  }

  static bool _opens(vod.InboundGroupSession session, Event event) {
    final sealed = event.originalSource?.content['ciphertext'];
    // Показана ещё нерасшифрованная строка: сверять нечего.
    if (event.type == EventTypes.Encrypted) return true;
    if (sealed is! String) return false;
    try {
      final plain = jsonDecode(session.decrypt(sealed).plaintext) as Map;
      // Связь с другим сообщением лежит снаружи шифра.
      Map<String, Object?> bare(Object? content) =>
          {...(content as Map).cast<String, Object?>()}..remove('m.relates_to');
      return plain['type'] == event.type &&
          const DeepCollectionEquality().equals(
            bare(plain['content']),
            bare(event.content),
          );
    } catch (e) {
      Logs().w('Сообщение не открылось своим ключом', e);
      return false;
    }
  }

  bool _signed(DeviceKeys device) =>
      device.hasValidSignatureChain(verifiedByTheirMasterKey: true);
}
