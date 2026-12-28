import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:matrix/matrix.dart'
    show MatrixException, messageSendingStatusKey;

/// Человек сам остановил отправку. Потомок [MatrixException], потому что на
/// остальные ошибки библиотека минутами повторяет попытку.
class SendCancelled extends MatrixException {
  SendCancelled()
    : super.fromJson({'errcode': 'SVOI_CANCELLED', 'error': 'cancelled'});
}

/// Ход отправки одного файла: сколько байт из скольких ушло.
typedef Progress = ({int sent, int total});

/// Отправляет файлы по одному, чтобы на слабой связи они не мешали друг другу,
/// считает отданные байты и не даёт запросам висеть без ответа.
class Net extends http.BaseClient {
  Net(this._inner);
  final http.Client _inner;

  static const _slot = #file;

  /// Обычный запрос отвечает быстро, ожидание новостей сервер держит 30 с.
  static const _patience = Duration(seconds: 75);

  static final _progress = <String, ValueNotifier<Progress?>>{};

  /// Идёт разговор. Файлы в это время идут не быстрее заданного темпа: на узком
  /// канале они забирали бы его у голоса, и звук опаздывал бы.
  static final inCall = ValueNotifier(false);
  static const _callPace = 48 * 1024;
  static const _callPaceWifi = 256 * 1024;

  /// Разговор идёт через мобильную сеть: там канал уже, и темп ниже.
  static bool callOnCellular = true;

  /// Сколько подождать после куска такого размера, чтобы уложиться в темп.
  /// Темп общий: несколько файлов сразу делят его между собой.
  static Duration _breath(int bytes) {
    final pace = callOnCellular ? _callPace : _callPaceWifi;
    return Duration(
      milliseconds: bytes * 1000 * max(1, _active.length) ~/ pace,
    );
  }

  static Stream<List<int>> _paced(Stream<List<int>> body) async* {
    await for (final piece in body) {
      yield piece;
      if (inCall.value) await Future<void>.delayed(_breath(piece.length));
    }
  }

  static final _cancelled = <String>{};
  static final _active = <String>{};

  /// Началась или закончилась отправка файлов.
  static void Function(bool busy)? onBusy;

  /// Всё, что [body] отправит внутри себя, относится к сообщению [id].
  static Future<T> sending<T>(String id, Future<T> Function() body) async {
    if (_active.isEmpty) onBusy?.call(true);
    _active.add(id);
    try {
      return await runZoned(body, zoneValues: {_slot: id});
    } finally {
      _active.remove(id);
      if (_active.isEmpty) onBusy?.call(false);
    }
  }

  /// Сообщение прямо сейчас отправляется, повторять его рано.
  static bool isActive(String id) => _active.contains(id);
  static bool isCancelled(String id) => _cancelled.contains(id);

  static ValueListenable<Progress?> progressOf(String id) =>
      _progress.putIfAbsent(id, () => ValueNotifier(null));

  static void cancel(String id) => _cancelled.add(id);

  final _waiting = <({int size, Completer<void> turn})>[];
  bool _busy = false;

  Future<void> _takeTurn(int size) {
    if (!_busy) {
      _busy = true;
      return Future.value();
    }
    // Маленькие превью проходят вперёд: родные раньше увидят, что пришло.
    final mine = (size: size, turn: Completer<void>());
    final small = size < 300 * 1024;
    final before = small
        ? _waiting.indexWhere((w) => w.size >= 300 * 1024)
        : -1;
    _waiting.insert(before < 0 ? _waiting.length : before, mine);
    return mine.turn.future;
  }

  void _giveTurn() {
    if (_waiting.isEmpty) {
      _busy = false;
    } else {
      _waiting.removeAt(0).turn.complete();
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final upload =
        request.method == 'POST' &&
        request.url.path.endsWith('/media/v3/upload');
    if (!upload || request is! http.Request) {
      final path = request.url.pathSegments;
      // Человек успел нажать «Не отправлять».
      if (request.method == 'PUT' &&
          path.contains('send') &&
          _cancelled.contains(path.last)) {
        throw SendCancelled();
      }
      // Короткое сообщение не должно минуту держать за собой остальные.
      final text = request.method == 'PUT' && path.contains('send');
      final answer = await _inner
          .send(request)
          .timeout(text ? const Duration(seconds: 30) : _patience);
      checkClock(answer.headers['date']);
      return _alive(
        answer,
        _withEvents.any(path.contains)
            ? Stream.fromFuture(
                http.ByteStream(answer.stream.timeout(_patience))
                    .toBytes()
                    .then(cleanEvents),
              )
            : path.contains('media') && request.method == 'GET'
            ? _paced(answer.stream.timeout(_patience))
            : answer.stream.timeout(_patience),
      );
    }
    final id = Zone.current[_slot] as String?;
    final bytes = request.bodyBytes;
    await _takeTurn(bytes.length);
    try {
      return await _upload(request, bytes, id);
    } finally {
      _giveTurn();
    }
  }

  /// Насколько часы телефона расходятся с сервером. Время сообщений ставит
  /// сервер, и с неверными часами свежий вызов казался бы давно прошедшим.
  static Duration _skew = Duration.zero;
  static DateTime now() => DateTime.now().add(_skew);

  static final _date = DateFormat('EEE, dd MMM yyyy HH:mm:ss', 'en_US');

  @visibleForTesting
  static void checkClock(String? date) {
    if (date == null) return;
    final server = _date.tryParse(date.replaceAll(' GMT', ''), true);
    if (server == null) return;
    final skew = server.difference(DateTime.now());
    // В заголовке только целые секунды.
    _skew = skew.abs() < const Duration(seconds: 3) ? Duration.zero : skew;
  }

  static const _withEvents = {
    'sync',
    'messages',
    'context',
    'event',
    'relations',
  };

  static http.StreamedResponse _alive(
    http.StreamedResponse answer,
    Stream<List<int>> body,
  ) => http.StreamedResponse(
    body,
    answer.statusCode,
    request: answer.request,
    headers: answer.headers,
    isRedirect: answer.isRedirect,
    persistentConnection: answer.persistentConnection,
    reasonPhrase: answer.reasonPhrase,
  );

  /// Отметку «ещё не отправлено» ставит только сам телефон. Сервер с её
  /// помощью мог бы выдать свой текст за недосланный, и телефон отправил бы
  /// его от имени хозяина.
  @visibleForTesting
  static Uint8List cleanEvents(Uint8List bytes) {
    final text = utf8.decode(bytes, allowMalformed: true);
    // Ключ можно спрятать за кодами знаков, поэтому они тоже повод разобрать.
    if (!text.contains(messageSendingStatusKey) && !text.contains(r'\u00')) {
      return bytes;
    }
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return bytes;
    }
    void clean(Object? part) {
      if (part is Map) {
        part
          ..remove(messageSendingStatusKey)
          ..values.forEach(clean);
      } else if (part is List) {
        part.forEach(clean);
      }
    }

    clean(json);
    return utf8.encode(jsonEncode(json));
  }

  Future<http.StreamedResponse> _upload(
    http.Request request,
    Uint8List bytes,
    String? id,
  ) async {
    void check() {
      if (id != null && _cancelled.contains(id)) throw SendCancelled();
    }

    check();
    final notifier = id == null
        ? null
        : _progress.putIfAbsent(id, () => ValueNotifier(null));
    var moved = DateTime.now();
    Stream<List<int>> pieces() async* {
      const piece = 32 * 1024;
      for (var at = 0; at < bytes.length; at += piece) {
        check();
        final end = min(at + piece, bytes.length);
        yield Uint8List.sublistView(bytes, at, end);
        moved = DateTime.now();
        notifier?.value = (sent: end, total: bytes.length);
        if (inCall.value && end < bytes.length) {
          await Future<void>.delayed(_breath(end - at));
          moved = DateTime.now();
        }
      }
    }

    final copy = http.StreamedRequest(request.method, request.url)
      ..headers.addAll(request.headers)
      ..contentLength = bytes.length;
    unawaited(
      copy.sink
          .addStream(pieces())
          .catchError((Object e, StackTrace s) => copy.sink.addError(e, s))
          .whenComplete(copy.sink.close),
    );
    // Большое видео на слабой связи грузится долго, и это не ошибка. Ошибка,
    // когда долго не уходит ничего.
    final stuck = Completer<http.StreamedResponse>();
    final watch = Timer.periodic(const Duration(seconds: 5), (_) {
      if (stuck.isCompleted) return;
      if (id != null && _cancelled.contains(id)) {
        stuck.completeError(SendCancelled());
      } else if (DateTime.now().difference(moved) > _patience) {
        stuck.completeError(TimeoutException('Загрузка остановилась'));
      }
    });
    try {
      return await Future.any([_inner.send(copy), stuck.future]);
    } finally {
      watch.cancel();
      notifier?.value = null;
    }
  }

  @override
  void close() => _inner.close();
}
