import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Что мешает безопасно писать в чат.
class RoomTrust {
  /// Люди, у которых сменился ключ.
  final Set<String> changed;

  /// Люди, которых не было при прошлом открытии чата.
  final Set<String> newcomers;

  /// Чат без шифрования. Приложение таких не создаёт, его мог подставить
  /// только сервер.
  final bool open;
  const RoomTrust(this.changed, this.newcomers, {this.open = false});

  bool get ok => !open && changed.isEmpty && newcomers.isEmpty;
}

/// Сервер показывает не тот ключ, чья секретная половина у хозяина.
class AlienKey implements Exception {
  const AlienKey();
}

/// Помнит ключи родных. Сервер раздаёт ключи, поэтому именно он мог бы
/// подставить чужой: первый увиденный ключ запоминается, а любая замена
/// останавливает отправку, пока человек её не подтвердит.
class TrustBook {
  final Map<String, String> _keys;
  final Set<String> _verified;
  final Map<String, Set<String>> _rooms;

  /// Кто был принят в чат, а потом вышел. Статус «вышел» на сервере открытый,
  /// его может написать сам сервер про кого угодно; старым сообщениям верим
  /// только у тех, кого этот телефон сам видел в составе.
  final Map<String, Set<String>> _former;

  /// Устройства, которые хоть раз подтвердил владелец: по ним узнаются
  /// сообщения со старых, уже удалённых телефонов.
  final Map<String, String> _devices;

  /// Люди из чатов, которые открывал сам хозяин телефона. Ключ того, с кем
  /// чат завёл сервер, запоминается, но переписку такой человек не получает.
  final Set<String> _opened;

  /// С какого времени этот телефон получает ключи сообщений сам, а не из
  /// резервной копии.
  DateTime? since;

  /// Кто прислал ключ сообщений прямо этому телефону. Резервная копия потом
  /// может положить такой же ключ поверх, и сам он уже ничего не докажет.
  final Map<String, String> _received;

  /// Сообщения, которые сервер прислал только что, но с давней датой.
  final Set<String> _backdated;

  /// Чаты, заведённые как личные.
  final Set<String> _pairs;
  static const _limit = 1500;

  TrustBook()
    : _keys = {},
      _verified = {},
      _opened = {},
      _rooms = {},
      _former = {},
      _devices = {},
      _received = {},
      _backdated = {},
      _pairs = {};

  TrustBook.fromJson(Map<String, Object?> json)
    : _keys = (json['keys'] as Map).cast<String, String>(),
      _verified = (json['verified'] as List).cast<String>().toSet(),
      // В прежних версиях ключ закреплялся только вместе с открытым чатом.
      _opened = (json['opened'] as List? ?? (json['keys'] as Map).keys.toList())
          .cast<String>()
          .toSet(),
      _rooms = (json['rooms'] as Map).map(
        (room, people) =>
            MapEntry(room as String, (people as List).cast<String>().toSet()),
      ),
      _former = (json['former'] as Map? ?? const {}).map(
        (room, people) =>
            MapEntry(room as String, (people as List).cast<String>().toSet()),
      ),
      _devices = (json['devices'] as Map? ?? const {})
          .cast<String, String>()
          .map(MapEntry.new),
      _received = (json['received'] as Map? ?? const {})
          .cast<String, String>()
          .map(MapEntry.new),
      _backdated = (json['backdated'] as List? ?? const [])
          .cast<String>()
          .toSet(),
      // До этой отметки личным считался любой чат, где в книге двое.
      _pairs =
          (json['pairs'] as List?)?.cast<String>().toSet() ??
          {
            for (final MapEntry(key: room, value: people)
                in (json['rooms'] as Map).entries)
              if ((people as List).length == 2 &&
                  (((json['former'] as Map?)?[room] as List?) ?? const [])
                      .isEmpty)
                room as String,
          },
      since = json['since'] is int
          ? DateTime.fromMillisecondsSinceEpoch(json['since'] as int)
          : null;

  Map<String, Object?> toJson() => {
    'keys': _keys,
    'verified': _verified.toList(),
    'opened': _opened.toList(),
    'rooms': _rooms.map((room, people) => MapEntry(room, people.toList())),
    'former': _former.map((room, people) => MapEntry(room, people.toList())),
    'devices': _devices,
    'received': _received,
    'backdated': _backdated.toList(),
    'pairs': _pairs.toList(),
    'since': ?since?.millisecondsSinceEpoch,
  };

  /// Новый вход на том же телефоне: ключи людей и сверки прежние, а ключи
  /// сообщений телефон начинает получать заново.
  void renew() {
    since = null;
    _received.clear();
    _backdated.clear();
  }

  bool knows(String roomId) => _rooms.containsKey(roomId);

  /// Чат заведён как личный. Группа, из которой все вышли, личной не
  /// становится: в ней остались старые сообщения и могут прийти новые люди.
  void markPair(String roomId) {
    if ((_former[roomId] ?? const {}).isEmpty) _pairs.add(roomId);
  }

  /// Единственный собеседник, если хозяин телефона принял в чат только его.
  /// Пометку «личный чат» сервер может снять, а эту книгу он не меняет.
  String? soleOther(String roomId, String me) {
    if (!_pairs.contains(roomId)) return null;
    final others = _rooms[roomId]?.where((p) => p != me).toList();
    return others != null && others.length == 1 ? others.single : null;
  }

  /// Принят ли человек в этот чат: сам хозяин согласился на него.
  bool hasPerson(String roomId, String person) =>
      _rooms[roomId]?.contains(person) ?? false;

  /// Был ли человек принят в этот чат раньше, до того как вышел.
  bool wasPerson(String roomId, String person) =>
      _former[roomId]?.contains(person) ?? false;

  /// [members]: участник чата и его нынешний ключ. Нет ключа у того, кто ещё
  /// не закончил регистрацию; если ключ раньше был, это тоже подмена.
  /// [opened]: чат открыл сам человек, а не событие с сервера.
  /// [me]: хозяин телефона. Свой ключ сверяется с секретом, а не с сервером,
  /// поэтому здесь он никогда не закрепляется.
  RoomTrust check(
    String roomId,
    Map<String, String?> members, {
    required bool opened,
    String? me,
    Iterable<String> gone = const [],
  }) {
    final known = _rooms[roomId] ??= members.keys.toSet();
    // Кто вышел из чата, тот забыт: вернувшись, он снова будет новым. Иначе
    // сервер мог бы один раз показать человека в чате вдвоём, а потом молча
    // вернуть его в семейную группу уже «знакомым».
    // Забываем только тех, про кого известно, что они вышли: у только что
    // созданной группы список бывает неполным, и приглашённые пропали бы.
    final left = known
        .where((p) => p != me && !members.containsKey(p) && gone.contains(p))
        .toList();
    if (left.isNotEmpty) {
      known.removeAll(left);
      (_former[roomId] ??= {}).addAll(left);
    }
    final changed = <String>{};
    final newcomers = <String>{};
    for (final MapEntry(key: person, value: key) in members.entries) {
      final pinned = _keys[person];
      if (pinned != null && pinned != key) {
        changed.add(person);
      } else if (!known.contains(person)) {
        newcomers.add(person);
      } else if (pinned == null && key != null && person != me) {
        _keys[person] = key;
      }
    }
    if (opened) {
      _opened.addAll(
        members.keys.where(
          (p) => !changed.contains(p) && !newcomers.contains(p),
        ),
      );
    }
    return RoomTrust(changed, newcomers);
  }

  /// Всем ли в чате уже можно отдавать ключи сообщений.
  /// В личном чате собеседник без ключа ещё не закончил регистрацию: прочитать
  /// он не сможет, поэтому ключ сначала спрашивают у сервера.
  /// Есть ли среди [people] те, кого в этом чате ещё не проверяли.
  bool hasStrangers(String roomId, Iterable<String> people) {
    final known = _rooms[roomId];
    return known == null || people.any((p) => !known.contains(p));
  }

  bool isOpened(String roomId) {
    final people = _rooms[roomId];
    return people != null &&
        people.every(_opened.contains) &&
        (people.length > 2 || people.every(_keys.containsKey));
  }

  /// Состав чата, который создал сам хозяин телефона.
  void expect(String roomId, Iterable<String> people) =>
      _rooms[roomId] = people.toSet();

  void acceptPerson(String roomId, String person) {
    (_rooms[roomId] ??= {}).add(person);
    _former[roomId]?.remove(person);
    _opened.add(person);
  }

  /// Убранный из чата при возвращении снова считается новым.
  void removePerson(String roomId, String person) {
    if (_rooms[roomId]?.remove(person) ?? false) {
      (_former[roomId] ??= {}).add(person);
    }
  }

  void acceptKey(String person, String key) {
    _opened.add(person);
    if (_keys[person] == key) return;
    _keys[person] = key;
    _verified.remove(person);
  }

  /// Запоминает подтверждённое устройство. Возвращает true, если оно новое.
  bool rememberDevice(String deviceKey, String person) {
    // Первый владелец остаётся навсегда: ключ устройства не переходит к другим.
    if (_devices.containsKey(deviceKey)) return false;
    _devices[deviceKey] = person;
    return true;
  }

  String? ownerOf(String deviceKey) => _devices[deviceKey];

  bool isPinned(String person, String? key) =>
      key != null && _keys[person] == key;

  /// Можно ли отдавать этому человеку ключи сообщений.
  bool mayRead(String person, String? key) =>
      isPinned(person, key) && _opened.contains(person);

  /// Возвращает true, если раньше этого ключа не было.
  bool rememberReceived(String roomId, String session, String senderKey) {
    final id = '$roomId|$session';
    if (_received[id] == senderKey) return false;
    _received[id] = senderKey;
    while (_received.length > _limit) {
      _received.remove(_received.keys.first);
    }
    return true;
  }

  String? receivedFrom(String roomId, String session) =>
      _received['$roomId|$session'];

  void rememberBackdated(String eventId) {
    _backdated.add(eventId);
    while (_backdated.length > _limit) {
      _backdated.remove(_backdated.first);
    }
  }

  bool isBackdated(String eventId) => _backdated.contains(eventId);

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
