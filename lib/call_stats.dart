// Замеры берутся из соединений библиотеки звонков. Её копия лежит у нас
// в third_party, так что внутренние поля не сменятся без нашего ведома.
// ignore_for_file: invalid_use_of_internal_member

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

/// По мобильной сети видео идёт легче: её канал наружу узкий, и тяжёлая
/// картинка задерживает вместе с собой и голос.
Future<bool> onCellular() async {
  if (kIsWeb) return false;
  try {
    final now = await Connectivity().checkConnectivity().timeout(
      const Duration(seconds: 2),
    );
    return now.contains(ConnectivityResult.mobile) &&
        !now.contains(ConnectivityResult.wifi) &&
        !now.contains(ConnectivityResult.ethernet);
  } catch (_) {
    return false;
  }
}

/// Сообщает, когда телефон переходит с Wi-Fi на мобильную сеть и обратно.
Stream<bool> cellularChanges() {
  if (kIsWeb) return const Stream.empty();
  return Connectivity().onConnectivityChanged
      .map(
        (now) =>
            now.contains(ConnectivityResult.mobile) &&
            !now.contains(ConnectivityResult.wifi) &&
            !now.contains(ConnectivityResult.ethernet),
      )
      .handleError((Object _) {});
}

/// Сообщает, что телефон вышел в сеть другим путём: с Wi-Fi на мобильную,
/// обратно или после пропажи связи.
Stream<void> networkChanges() {
  if (kIsWeb) return const Stream.empty();
  String? last;
  return Connectivity().onConnectivityChanged
      .map((now) => (now.map((e) => e.name).toList()..sort()).join(','))
      .where((now) {
        final changed = last != null && now != last;
        last = now;
        return changed && now != ConnectivityResult.none.name;
      })
      .handleError((Object _) {});
}

/// Как шла связь в звонке. Нужна, чтобы разобрать жалобу «не слышно» или
/// «подлагивает» по отчёту: телефон человека нам не виден.
class CallStats {
  /// Каким путём идут звук и видео: напрямую (udp) или в обход (tcp, relay).
  String path = '?';
  int? rttMs;
  int worstRttMs = 0;
  int? upKbps;
  int? downKbps;
  int? sentHeight;
  int? gotHeight;

  /// Что мешает отправке видео: сеть (bandwidth) или сам телефон (cpu).
  String limit = '';
  int? audioDelayMs;
  int worstAudioDelayMs = 0;
  double lossUp = 0;
  double lossDown = 0;
  double worstLossUp = 0;
  double worstLossDown = 0;

  /// Сколько принятого звука телефону пришлось додумать: пакеты не дошли.
  double patched = 0;
  bool heard = false;
  int samples = 0;

  /// Пакеты звука за последний замер: сколько пришло и сколько ушло.
  int audioIn = 0;
  int audioOut = 0;

  /// Сколько звука дошло до динамика за замер. Пакеты могут приходить и
  /// тогда, когда телефон ничего не воспроизводит.
  int audioPlayed = 0;
  bool everPlayed = false;

  final _last = <String, num>{};
  DateTime? _at;

  static num? _n(Object? v) => v is num ? v : num.tryParse('$v');

  /// Прирост счётчика с прошлого замера.
  num _step(String key, Object? now) {
    final value = _n(now);
    if (value == null) return 0;
    final before = _last[key];
    _last[key] = value;
    return before == null || value < before ? 0 : value - before;
  }

  Future<void> sample(lk.Room room) async {
    final now = DateTime.now();
    final seconds = _at == null
        ? 0.0
        : now.difference(_at!).inMilliseconds / 1000;
    _at = now;
    num sent = 0, got = 0, lost = 0, arrived = 0;
    num delay = 0, emitted = 0, concealed = 0, total = 0, spoken = 0;
    double? up;
    var top = 0, seen = 0;
    rttMs = null;
    final pcs = {
      room.engine.publisher?.pc,
      room.engine.subscriber?.pc,
    }.nonNulls.toList();
    for (var i = 0; i < pcs.length; i++) {
      final reports = await pcs[i].getStats().timeout(
        const Duration(seconds: 3),
      );
      String? pairId;
      final byId = {for (final r in reports) r.id: r};
      for (final r in reports) {
        final v = r.values;
        final kind = '${v['kind'] ?? v['mediaType'] ?? ''}';
        switch (r.type) {
          case 'transport':
            pairId = v['selectedCandidatePairId'] as String? ?? pairId;
          case 'candidate-pair':
            if (v['selected'] == true) pairId ??= r.id;
          case 'outbound-rtp':
            sent += _step('$i out ${r.id}', v['bytesSent']);
            if (kind == 'audio') {
              spoken += _step('$i apk ${r.id}', v['packetsSent']);
            }
            if (kind == 'video') {
              final h = _n(v['frameHeight'])?.toInt() ?? 0;
              if (h >= top) {
                top = h;
                final why = '${v['qualityLimitationReason'] ?? ''}';
                limit = why == 'none' ? '' : why;
              }
            }
          case 'remote-inbound-rtp':
            final f = _n(v['fractionLost'])?.toDouble();
            if (f != null && f > (up ?? -1)) up = f;
          case 'inbound-rtp':
            got += _step('$i in ${r.id}', v['bytesReceived']);
            if (kind == 'audio') {
              lost += _step('$i lost ${r.id}', v['packetsLost']);
              arrived += _step('$i pk ${r.id}', v['packetsReceived']);
              delay += _step('$i jb ${r.id}', v['jitterBufferDelay']);
              emitted += _step('$i je ${r.id}', v['jitterBufferEmittedCount']);
              concealed += _step('$i cs ${r.id}', v['concealedSamples']);
              total += _step('$i ts ${r.id}', v['totalSamplesReceived']);
              if ((_n(v['totalAudioEnergy']) ?? 0) > 0) heard = true;
            } else if (kind == 'video') {
              final h = _n(v['frameHeight'])?.toInt() ?? 0;
              if (h > seen) seen = h;
            }
        }
      }
      final pair = byId[pairId]?.values;
      if (pair == null) continue;
      final rtt = _n(pair['currentRoundTripTime']);
      if (rtt != null) {
        rttMs = (rtt * 1000).round();
        if (rttMs! > worstRttMs) worstRttMs = rttMs!;
      }
      final local = byId[pair['localCandidateId']]?.values;
      final remote = byId[pair['remoteCandidateId']]?.values;
      if (local != null) {
        final relay = '${local['relayProtocol'] ?? ''}';
        path = [
          '${local['protocol'] ?? '?'}',
          '${local['candidateType'] ?? '?'}',
          if (relay.isNotEmpty) 'через $relay',
          if (remote != null) '>${remote['candidateType'] ?? '?'}',
        ].join(' ');
      }
    }
    sentHeight = top == 0 ? null : top;
    gotHeight = seen == 0 ? null : seen;
    if (seconds > 0) {
      upKbps = (sent * 8 / seconds / 1000).round();
      downKbps = (got * 8 / seconds / 1000).round();
    }
    // Числа без свежего замера обнуляются: иначе после выключенного видео
    // или тишины старая беда числилась бы за связью ещё долго.
    lossUp = up ?? 0;
    if (lossUp > worstLossUp) worstLossUp = lossUp;
    lossDown = lost + arrived > 0
        ? (lost / (lost + arrived)).clamp(0, 1).toDouble()
        : 0;
    if (lossDown > worstLossDown) worstLossDown = lossDown;
    audioDelayMs = emitted > 0 ? (delay / emitted * 1000).round() : null;
    if ((audioDelayMs ?? 0) > worstAudioDelayMs) {
      worstAudioDelayMs = audioDelayMs!;
    }
    if (total > 0) patched = (concealed / total).clamp(0, 1).toDouble();
    audioIn = arrived.toInt();
    audioOut = spoken.toInt();
    audioPlayed = emitted.toInt();
    if (audioPlayed > 0) everPlayed = true;
    samples++;
  }

  static String _pct(double v) => '${(v * 100).round()}%';

  /// Одна строка для отчёта. Имён, адресов и содержания разговора в ней нет.
  String line() => [
    'путь $path',
    'отклик ${rttMs ?? '?'} мс (худший $worstRttMs)',
    'потери туда ${_pct(lossUp)} (до ${_pct(worstLossUp)})',
    'сюда ${_pct(lossDown)} (до ${_pct(worstLossDown)})',
    'отправка ${upKbps ?? '?'} кбит ${sentHeight ?? '-'}p'
        '${limit.isEmpty ? '' : ' мешает $limit'}',
    'приём ${downKbps ?? '?'} кбит ${gotHeight ?? '-'}p',
    'запас звука ${audioDelayMs ?? '?'} мс (до $worstAudioDelayMs)',
    'додумано ${_pct(patched)}',
    heard ? 'звук приходил' : 'звук не приходил',
  ].join(', ');
}
