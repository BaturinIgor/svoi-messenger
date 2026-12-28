import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:matrix/matrix.dart';

import 'calls.dart' show CallEvents;
import 'guard.dart';
import 'net.dart';

/// Досылает неотправленное, как только вернулась связь. Человеку не нужно
/// заходить в чат и нажимать на каждое сообщение.
class Outbox {
  Outbox(this._client, this._guard);
  final Client _client;
  final Guard _guard;

  /// Само не ушло с трёх раз: дальше решает человек, пока связь не прервётся
  /// и не вернётся.
  static const _limit = 3;
  final _tries = <String, int>{};

  /// Растёт, когда очередь перестала досылать какое-то сообщение: открытый
  /// чат должен сменить «Уйдёт само» на «Не отправлено».
  final stopped = ValueNotifier<int>(0);
  bool _running = false;
  bool _wasDown = true;
  bool _listening = false;

  void listen() {
    if (_listening) return;
    _listening = true;
    _client.onSyncStatus.stream.listen((update) {
      if (update.status == SyncStatus.error) {
        _wasDown = true;
      } else if (update.status == SyncStatus.finished && _wasDown) {
        _wasDown = false;
        _tries.clear();
        unawaited(flush());
      }
    });
    Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_wasDown) unawaited(flush());
    });
  }

  static String _idOf(Event event) =>
      event.transactionId ?? event.eventId.toString();

  Future<void> flush() async {
    if (_running || !_client.isLogged()) return;
    _running = true;
    try {
      for (final room in _client.rooms.toList()) {
        if (room.membership == Membership.join) await _flushRoom(room);
      }
    } catch (e) {
      Logs().w('Досылка прервалась', e);
    } finally {
      _running = false;
    }
  }

  Future<void> _flushRoom(Room room) async {
    final events = await _client.database.getEventList(room, onlySending: true);
    final stuck = [
      for (final event in events)
        if (event.senderId == _client.userID &&
            !event.status.isSent &&
            !Net.isActive(_idOf(event)))
          if (event.status.isError ||
              // Приложение закрыли посреди отправки.
              !room.sendingQueueEventsByTxId.contains(_idOf(event)))
            event,
    ]..sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
    if (stuck.isEmpty || !(await _guard.check(room, opened: false)).ok) return;
    for (final event in stuck) {
      final id = _idOf(event);
      // Вызов, который не ушёл вовремя, никому уже не нужен.
      // «Разговор окончен» нужен и позже: без него родных зовут войти в пустой.
      final over = event.content['over'] == true;
      if (Net.isCancelled(id) ||
          !over &&
              const {
                CallEvents.start,
                CallEvents.join,
                CallEvents.move,
                CallEvents.decline,
              }.contains(event.type)) {
        await _drop(event);
        continue;
      }
      final tries = _tries[id] = (_tries[id] ?? 0) + 1;
      if (tries == _limit + 1) stopped.value++;
      if (tries <= _limit && !await retry(event)) return;
    }
  }

  /// Отправляет файл под именем [id]. Отменённый человеком исчезает из чата.
  /// Возвращает true, только если сообщение ушло с этой попытки.
  Future<bool> send(
    Room room,
    String id,
    Future<Object?> Function() body,
  ) async {
    Object? done;
    try {
      done = await Net.sending(id, body);
    } catch (_) {
      if (!Net.isCancelled(id)) rethrow;
    }
    // Библиотека кладёт отменённое обратно в чат, как неудачное.
    if (!Net.isCancelled(id)) return done != null;
    final event = await room.getEventById(EventId(id));
    if (event != null && !event.status.isSent) await _drop(event);
    return false;
  }

  /// Само больше не уйдёт, нужен человек.
  bool gaveUp(Event event) => (_tries[_idOf(event)] ?? 0) > _limit;

  /// Возвращает false, если и на этот раз не ушло.
  Future<bool> retry(Event event) async {
    final id = _idOf(event);
    if (Net.isActive(id)) return true;
    try {
      // Приложение закрыли посреди отправки: библиотека повторяет только то, что
      // считает ошибкой.
      // ignore: invalid_use_of_internal_member
      event.status = EventStatus.error;
      // Библиотека повторяет всё как обычное сообщение: реакция превратилась
      // бы в пустой пузырь.
      // Уже загруженный файл библиотека ищет на телефоне заново, не находит и
      // стирает сообщение. Досылать нужно только само сообщение.
      final again = event.type == EventTypes.Message && !event.hasAttachment
          ? event.sendAgain
          : () =>
                event.room.sendEvent(event.content, type: event.type, txid: id);
      return await Net.sending(id, again) != null;
    } catch (e) {
      if (Net.isCancelled(id)) {
        await _drop(event);
        return true;
      }
      Logs().w('Повтор не удался', e);
      return false;
    }
  }

  /// Убирает сообщение, которое ещё не ушло.
  /// false: сообщение успело уйти, пока человек решал, и отменять нечего.
  Future<bool> cancel(Event event) async {
    // У ушедшего сообщения уже другой номер: под прежним его в базе нет.
    final now = await _client.database.getEventById(event.eventId, event.room);
    if (now == null || now.status.isSent) return false;
    Net.cancel(_idOf(event));
    await _drop(now);
    return true;
  }

  Future<void> _drop(Event event) async {
    await event.cancelSend();
    for (final kind in const ['file', 'thumbnail']) {
      await _client.database.deleteFile(
        Uri(scheme: 'cache', host: kind, path: _idOf(event)),
      );
    }
  }
}
