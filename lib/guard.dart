import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/matrix.dart';

import 'trust.dart';

/// Связывает книгу ключей с чатами: проверяет их перед отправкой и отличает
/// настоящие сообщения от подставленных сервером.
class Guard extends ChangeNotifier {
  static const _place = 'trust';
  final Client _client;
  final FlutterSecureStorage _secure;
  TrustBook _book = TrustBook();
  final _rooms = <String, RoomTrust>{};
  final _genuine = <String, bool>{};
  final _asked = <String>{};
  Future<void> _saving = Future.value();

  Guard(this._client, this._secure);

  Future<void> load() async {
    final saved = await _secure.read(key: _place);
    if (saved == null) return;
    _book = TrustBook.fromJson(jsonDecode(saved) as Map<String, Object?>);
  }

  Future<void> forget() async {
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
  Future<RoomTrust> check(Room room) async {
    final people = {
      ...await _members(room),
      ?room.directChatMatrixID,
      _client.userID!,
    };
    await _client.updateUserDeviceKeys(additionalUsers: people);
    final before = jsonEncode(_book);
    final trust = _book.check(room.id, {
      for (final person in people) person: keyOf(person),
    });
    // Второй заслон: на заблокированный ключ библиотека не шифрует вовсе.
    for (final person in trust.changed) {
      final key = _master(person);
      if (key != null && !key.blocked) await key.setBlocked(true);
    }
    if (jsonEncode(_book) != before) await _save();
    _rooms[room.id] = trust;
    notifyListeners();
    return trust;
  }

  Future<void> expect(Room room, Iterable<String> people) {
    _book.expect(room.id, {...people, _client.userID!});
    return _save();
  }

  Future<void> acceptPerson(Room room, String person) async {
    _book.acceptPerson(room.id, person);
    await _save();
    await check(room);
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
    await _save();
    _genuine.clear();
    _asked.clear();
    for (final id in _rooms.keys.toList()) {
      final room = _client.getRoomById(RoomId(id));
      if (room != null) await check(room);
    }
    notifyListeners();
  }

  /// Свой ключ после его создания или восстановления.
  Future<void> acceptOwnKey() async {
    await _client.updateUserDeviceKeys(additionalUsers: {_client.userID!});
    await acceptKey(_client.userID!);
  }

  String? codeWith(String person) {
    final mine = keyOf(_client.userID!);
    final theirs = keyOf(person);
    if (mine == null || theirs == null) return null;
    return safetyCode(_client.userID!, mine, person, theirs);
  }

  /// Пришло ли событие зашифрованным. Свои неотправленные ещё не шифрованы.
  static bool wasEncrypted(Event event) =>
      event.redacted ||
      !event.status.isSynced ||
      event.type == EventTypes.Encrypted ||
      event.originalSource?.type == EventTypes.Encrypted;

  /// Настоящее ли сообщение. Проверка устройства идёт в фоне: пока она не
  /// закончилась, сообщение считается настоящим.
  bool looksGenuine(Event event) {
    if (!wasEncrypted(event)) {
      if (event.senderId != _client.userID) return false;
      // Если ответ на отправку пришёл позже самой синхронизации, библиотека
      // подменяет в открытом чате своё сообщение черновиком без пометки о
      // шифровании. Настоящий вид сообщения остаётся в базе.
      final id = 'own ${event.eventId}';
      if (_asked.add(id)) {
        unawaited(
          _storedEncrypted(event).then((genuine) {
            _genuine[id] = genuine;
            if (!genuine) notifyListeners();
          }, onError: (Object _) => _asked.remove(id)),
        );
      }
      return _genuine[id] ?? true;
    }
    if (event.type == EventTypes.Encrypted || event.redacted) return true;
    if (!event.status.isSynced) return true;
    if (_asked.add(event.eventId)) {
      unawaited(
        isFromOwner(event).then((genuine) {
          _genuine[event.eventId] = genuine;
          if (!genuine) notifyListeners();
        }, onError: (Object _) => _asked.remove(event.eventId)),
      );
    }
    return _genuine[event.eventId] ?? true;
  }

  Future<bool> _storedEncrypted(Event shown) async {
    final stored = await _client.database.getEventById(
      shown.eventId,
      shown.room,
    );
    return stored != null &&
        stored.originalSource?.type == EventTypes.Encrypted &&
        stored.type == shown.type &&
        const DeepCollectionEquality().equals(stored.content, shown.content) &&
        await isFromOwner(stored);
  }

  /// Отправлено ли событие с устройства, которое подтвердил сам владелец.
  /// Устройство могли давно удалить: для старых сообщений это не ошибка,
  /// а для звонка ([strict]) повод не доверять.
  Future<bool> isFromOwner(Event event, {bool strict = false}) async {
    if (!wasEncrypted(event)) return false;
    final session = event.originalSource?.content.tryGet<String>('session_id');
    final keys = _client.encryption?.keyManager;
    if (session == null || keys == null) return !strict;
    final senderKey = (await keys.loadInboundGroupSession(
      event.room.id,
      session,
    ))?.senderKey;
    if (senderKey == null || senderKey.isEmpty) return !strict;
    var device = _client.getUserDeviceKeysByCurve25519Key(senderKey);
    if (device == null || !_signed(device)) {
      await _client.updateUserDeviceKeys(additionalUsers: {event.senderId});
      device = _client.getUserDeviceKeysByCurve25519Key(senderKey);
    }
    if (device == null) return !strict;
    return device.userId == event.senderId && _signed(device);
  }

  bool _signed(DeviceKeys device) =>
      device.hasValidSignatureChain(verifiedByTheirMasterKey: true);
}
