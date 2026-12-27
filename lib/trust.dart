import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Что мешает безопасно писать в чат.
class RoomTrust {
  /// Люди, у которых сменился ключ.
  final Set<String> changed;

  /// Люди, которых не было при прошлом открытии чата.
  final Set<String> newcomers;
  const RoomTrust(this.changed, this.newcomers);

  bool get ok => changed.isEmpty && newcomers.isEmpty;
}

/// Помнит ключи родных. Сервер раздаёт ключи, поэтому именно он мог бы
/// подставить чужой: первый увиденный ключ запоминается, а любая замена
/// останавливает отправку, пока человек её не подтвердит.
class TrustBook {
  final Map<String, String> _keys;
  final Set<String> _verified;
  final Map<String, Set<String>> _rooms;

  TrustBook() : _keys = {}, _verified = {}, _rooms = {};

  TrustBook.fromJson(Map<String, Object?> json)
    : _keys = (json['keys'] as Map).cast<String, String>(),
      _verified = (json['verified'] as List).cast<String>().toSet(),
      _rooms = (json['rooms'] as Map).map(
        (room, people) =>
            MapEntry(room as String, (people as List).cast<String>().toSet()),
      );

  Map<String, Object?> toJson() => {
    'keys': _keys,
    'verified': _verified.toList(),
    'rooms': _rooms.map((room, people) => MapEntry(room, people.toList())),
  };

  bool knows(String roomId) => _rooms.containsKey(roomId);

  /// [members]: участник чата и его нынешний ключ. Нет ключа у того, кто ещё
  /// не закончил регистрацию; если ключ раньше был, это тоже подмена.
  RoomTrust check(String roomId, Map<String, String?> members) {
    final known = _rooms[roomId] ??= members.keys.toSet();
    final changed = <String>{};
    final newcomers = <String>{};
    for (final MapEntry(key: person, value: key) in members.entries) {
      final pinned = _keys[person];
      if (pinned != null && pinned != key) {
        changed.add(person);
      } else if (!known.contains(person)) {
        newcomers.add(person);
      } else if (pinned == null && key != null) {
        _keys[person] = key;
      }
    }
    return RoomTrust(changed, newcomers);
  }

  /// Состав чата, который создал сам хозяин телефона.
  void expect(String roomId, Iterable<String> people) =>
      _rooms[roomId] = people.toSet();

  void acceptPerson(String roomId, String person) =>
      (_rooms[roomId] ??= {}).add(person);

  void acceptKey(String person, String key) {
    if (_keys[person] == key) return;
    _keys[person] = key;
    _verified.remove(person);
  }

  void setVerified(String person, String key, bool value) {
    acceptKey(person, key);
    value ? _verified.add(person) : _verified.remove(person);
  }

  bool isVerified(String person, String? key) =>
      key != null && _keys[person] == key && _verified.contains(person);

  bool isChanged(String person, String? key) =>
      _keys[person] != null && _keys[person] != key;
}

/// Код для сверки двух людей: одинаковый на обоих телефонах, шесть групп по
/// пять цифр. Зависит от ключей обоих, поэтому подмена любого меняет код.
String safetyCode(String personA, String keyA, String personB, String keyB) {
  final sides = ['$personA|$keyA', '$personB|$keyB']..sort();
  final hash = sha256.convert(utf8.encode('svoi-code-1\n${sides.join('\n')}'));
  final number = hash.bytes.fold(
    BigInt.zero,
    (sum, byte) => (sum << 8) + BigInt.from(byte),
  );
  final digits = (number % BigInt.from(10).pow(30)).toString().padLeft(30, '0');
  return [for (var i = 0; i < 30; i += 5) digits.substring(i, i + 5)].join(' ');
}
