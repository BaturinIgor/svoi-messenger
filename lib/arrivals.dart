import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import 'personal.dart';
import 'prefs.dart';
import 'store.dart';

/// «Дошло до телефона» и часы родных.
///
/// Получив сообщение, телефон коротко отвечает отправителю: «получил всё до
/// такого-то времени, у меня сейчас такой часовой сдвиг». Содержимого в ответе
/// нет, а о том, кто кому пишет, сервер знает и без него. Верить ответу можно
/// настолько же, насколько галочке «прочитано»: её тоже передаёт сервер.
class Arrivals extends ChangeNotifier {
  Arrivals._();
  static final instance = Arrivals._();

  static const type = 'ru.svoi.got';
  static const _place = 'arrivals';

  /// Чат → человек → время последнего сообщения, дошедшего до его телефона.
  final _got = <String, Map<String, int>>{};

  /// Сдвиг часов родных от всемирного времени в минутах.
  final _zones = <String, int>{};

  /// Кому и какой свой сдвиг этот телефон уже назвал. null: время скрыто.
  final _told = <String, int?>{};

  Client? _client;
  Timer? _saving;

  Future<void> load() async {
    try {
      final saved = await secureStore.read(key: _place);
      if (saved != null) read(jsonDecode(saved) as Map<String, Object?>);
    } catch (_) {
      // Без этой записи галочки станут точными со следующего сообщения.
    }
  }

  @visibleForTesting
  void read(Map<String, Object?> json) {
    if (json['got'] case final Map<String, Object?> rooms) {
      for (final MapEntry(:key, :value) in rooms.entries) {
        if (value is! Map<String, Object?>) continue;
        _got[key] = {
          for (final e in value.entries)
            if (e.value case final int ts) e.key: ts,
        };
      }
    }
    if (json['zones'] case final Map<String, Object?> zones) {
      for (final e in zones.entries) {
        if (e.value case final int zone) _zones[e.key] = zone;
      }
    }
    if (json['told'] case final Map<String, Object?> told) {
      for (final e in told.entries) {
        if (e.value case final int? zone) _told[e.key] = zone;
      }
    }
  }

  Map<String, Object?> toJson() => {
    'got': _got,
    'zones': _zones,
    'told': _told,
  };

  void listen(Client client) {
    _client = client;
    client.onSync.stream.listen(_onSync);
    client.onToDeviceEvent.stream
        .where((e) => e.type == type)
        .listen((e) => hear(e.senderId, e.content));
  }

  int? get _myZone =>
      Prefs.instance.showTime ? DateTime.now().timeZoneOffset.inMinutes : null;

  void _onSync(SyncUpdate sync) {
    final client = _client!;
    final me = client.userID;
    if (me == null || !client.isLogged()) return;
    // Отправитель → чат → время последнего полученного от него.
    final fresh = <String, Map<String, int>>{};
    for (final MapEntry(key: room, :value)
        in sync.rooms?.join?.entries ??
            const <MapEntry<String, JoinedRoomUpdate>>[]) {
      for (final event in value.timeline?.events ?? const <MatrixEvent>[]) {
        if (event.senderId == me ||
            event.stateKey != null ||
            event.type != EventTypes.Encrypted) {
          continue;
        }
        final ts = event.originServerTs.millisecondsSinceEpoch;
        final rooms = fresh[event.senderId] ??= {};
        if (ts > (rooms[room] ?? 0)) rooms[room] = ts;
      }
    }
    // Новому собеседнику и после переезда называем своё время, не дожидаясь
    // сообщения: оно нужно до первого звонка.
    final zone = _myZone;
    for (final room in client.rooms) {
      if (room.membership != Membership.join) continue;
      final peer = room.peer;
      if (peer == null || peer == me) continue;
      if (_told.containsKey(peer) && _told[peer] == zone) continue;
      // Скрытое время незачем объявлять тому, кто его и не знал.
      if (zone == null && !_told.containsKey(peer)) continue;
      fresh[peer] ??= {};
    }
    if (fresh.isEmpty) return;
    for (final person in fresh.keys) {
      _told[person] = zone;
    }
    _save();
    unawaited(
      client
          .sendToDevice(type, client.generateUniqueTransactionId(), {
            for (final MapEntry(:key, :value) in fresh.entries)
              key: {
                '*': {'rooms': value, 'zone': zone},
              },
          })
          .catchError((Object e) {
            Logs().w('Ответ «получил» уйдёт позже', e);
          }),
    );
  }

  /// Ответ с телефона [person].
  @visibleForTesting
  void hear(String person, Map<String, Object?> content) {
    var changed = false;
    if (content['rooms'] case final Map<Object?, Object?> rooms) {
      for (final MapEntry(:key, :value) in rooms.entries) {
        if (key is! String || value is! int) continue;
        if (!(_client?.rooms.any((r) => r.id == key) ?? true)) continue;
        final known = _got[key] ??= {};
        // Ответы могут прийти не по порядку.
        if (value <= (known[person] ?? 0)) continue;
        known[person] = value;
        changed = true;
      }
    }
    if (content.containsKey('zone')) {
      final zone = content['zone'];
      final fits = zone is int && zone >= -12 * 60 && zone <= 14 * 60;
      if (_zones[person] != (fits ? zone : null)) {
        fits ? _zones[person] = zone : _zones.remove(person);
        changed = true;
      }
    }
    if (!changed) return;
    _save();
    notifyListeners();
  }

  /// До чьих телефонов дошло сообщение, отправленное в [sent].
  Set<String> reached(String room, DateTime sent) => {
    for (final MapEntry(:key, :value) in (_got[room] ?? const {}).entries)
      if (value >= sent.millisecondsSinceEpoch) key,
  };

  /// Который час у человека. null, если неизвестно или часы идут как здесь.
  DateTime? clockOf(String? person, {DateTime? now}) {
    final zone = _zones[person];
    now ??= DateTime.now();
    if (zone == null || zone == now.timeZoneOffset.inMinutes) return null;
    // Время «как на стене»: сдвиг уже прибавлен, показывать без пересчёта.
    return now.toUtc().add(Duration(minutes: zone));
  }

  /// У человека сейчас ночь, хотя здесь часы показывают другое время.
  static bool isNight(DateTime clock) {
    final (from, to) = Prefs.nights[Prefs.instance.night];
    return from > to
        ? clock.hour >= from || clock.hour < to
        : clock.hour >= from && clock.hour < to;
  }

  void _save() {
    _saving ??= Timer(const Duration(seconds: 2), () {
      _saving = null;
      unawaited(
        secureStore
            .write(key: _place, value: jsonEncode(toJson()))
            .catchError((Object _) {}),
      );
    });
  }

  /// Выход из аккаунта: чужих часов и отметок на телефоне не остаётся.
  Future<void> forget() async {
    _saving?.cancel();
    _saving = null;
    _got.clear();
    _zones.clear();
    _told.clear();
    await secureStore.delete(key: _place);
  }
}
