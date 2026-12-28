// Copyright 2024 LiveKit, Inc.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'dart:typed_data' show Uint8List;

import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:meta/meta.dart';

import '../core/room.dart';
import '../events.dart';
import '../extensions.dart';
import '../logger.dart';
import '../managers/event.dart';
import '../participant/local.dart';
import '../track/remote/video.dart';
import '../track/track.dart';
import '../utils.dart';
import 'events.dart';
import 'key_provider.dart';
import 'options.dart';

class E2EEManager {
  Room? _room;
  final Map<Map<String, String>, FrameCryptor> _frameCryptors = {};
  final BaseKeyProvider _keyProvider;
  final Algorithm _algorithm = Algorithm.kAesGcm;
  DataPacketCryptor? _dataPacketCryptor;
  bool _enabled = true;
  bool _encryptionEnabled = false;
  EventsListener<RoomEvent>? _listener;
  E2EEManager(this._keyProvider, {bool dcEncryptionEnabled = false}) {
    _encryptionEnabled = dcEncryptionEnabled;
  }

  @internal
  Future<void> setup(Room room) async {
    if (_room != room) {
      await _cleanUp();
      _room = room;
      _listener = _room!.createListener();
      _listener!
        ..on<LocalTrackPublishedEvent>((event) async {
          if (event.publication.encryptionType == EncryptionType.kNone ||
              isAV1Codec(event.publication.track?.codec ?? '')) {
            // no need to setup frame cryptor
            return;
          }
          // СВОИ: шифратор уже поставлен в protectSender, здесь он только
          // получает настоящий номер дорожки.
          final early = _frameCryptors.remove(_earlyKey(event.publication.track!));
          final FrameCryptor frameCryptor;
          if (early != null) {
            _frameCryptors[{event.participant.identity: event.publication.sid}] = early;
            frameCryptor = early;
          } else {
            frameCryptor = await _addRtpSender(
              sender: event.publication.track!.sender!,
              identity: event.participant.identity,
              sid: event.publication.sid,
            );
          }
          if (kIsWeb && event.publication.track!.codec != null) {
            await frameCryptor.updateCodec(event.publication.track!.codec!);
          }
          frameCryptor.onFrameCryptorStateChanged = (trackId, state) {
            if (kDebugMode) {
              print('Sender::onFrameCryptorStateChanged: $state, trackId:  $trackId');
            }
            final participant = event.participant;
            [event.participant.events, participant.room.events].emit(
              TrackE2EEStateEvent(
                participant: participant,
                publication: event.publication,
                state: _e2eeStateFromFrameCryptoState(state),
              ),
            );
          };
        })
        ..on<LocalTrackUnpublishedEvent>((event) async {
          for (var key in _frameCryptors.keys.toList()) {
            if (key.keys.first == event.participant.identity && key.values.first == event.publication.sid) {
              final frameCryptor = _frameCryptors.remove(key);
              await frameCryptor?.setEnabled(false);
              await frameCryptor?.dispose();
            }
          }
        })
        ..on<TrackSubscribedEvent>((event) async {
          final codec = event.publication.mimeType.split('/').last;
          // СВОИ: пометку «без шифрования» присылает сервер, верить ей нельзя.
          // Расшифровщик ставится всегда, а AV1 он не умеет: такую дорожку
          // не воспроизводим.
          // Название кодека тоже даёт сервер: звук он так не обойдёт, а у
          // видео дорожка гасится сама, stop() чужую на телефоне не глушит.
          if (event.track is RemoteVideoTrack && isAV1Codec(codec)) {
            event.track.mediaStreamTrack.enabled = false;
            await event.track.stop();
            return;
          }
          final frameCryptor = _receiver(event.participant.identity, event.publication.sid) ??
              await _addRtpReceiver(
                receiver: event.track.receiver!,
                identity: event.participant.identity,
                sid: event.publication.sid,
              );
          if (kIsWeb) {
            await frameCryptor.updateCodec(codec.toLowerCase());
          }
          frameCryptor.onFrameCryptorStateChanged = (trackId, state) {
            if (kDebugMode) {
              print('Receiver::onFrameCryptorStateChanged: $state, trackId: $trackId');
            }
            final participant = event.participant;
            [event.participant.events, participant.room.events].emit(
              TrackE2EEStateEvent(
                participant: participant,
                publication: event.publication,
                state: _e2eeStateFromFrameCryptoState(state),
              ),
            );
          };
        })
        ..on<TrackUnsubscribedEvent>((event) async {
          for (var key in _frameCryptors.keys.toList()) {
            if (key.keys.first == event.participant.identity && key.values.first == event.publication.sid) {
              final frameCryptor = _frameCryptors.remove(key);
              await frameCryptor?.setEnabled(false);
              await frameCryptor?.dispose();
            }
          }
        });
      _dataPacketCryptor ??= await dataPacketCryptorFactory.createDataPacketCryptor(
        algorithm: _algorithm,
        keyProvider: _keyProvider.keyProvider,
      );
    }
  }

  BaseKeyProvider get keyProvider => _keyProvider;

  final Map<Track, Map<String, String>> _earlyKeys = {};

  Map<String, String>? _earlyKey(Track track) => _earlyKeys.remove(track);

  /// СВОИ: ставит шифратор до согласования соединения. В исходной библиотеке
  /// он ставится после публикации, и первые кадры могут уйти открытыми.
  /// Ошибка здесь прерывает публикацию: без шифрования ничего не отправляем.
  @internal
  Future<void> protectSender(LocalParticipant participant, Track track) async {
    if (!_enabled) throw StateError('Encryption is off');
    final old = _frameCryptors.remove(_earlyKeys.remove(track));
    await old?.dispose();
    final cid = track.getCid();
    await _addRtpSender(sender: track.sender!, identity: participant.identity, sid: cid);
    _earlyKeys[track] = _frameCryptors.keys.firstWhere(
      (key) => key[participant.identity] == cid,
    );
  }

  final Map<FrameCryptor, RTCRtpReceiver> _receivers = {};
  final List<FrameCryptor> _replaced = [];

  FrameCryptor? _receiver(String identity, String sid) {
    for (final MapEntry(:key, :value) in _frameCryptors.entries) {
      if (key[identity] == sid) return value;
    }
    return null;
  }

  /// СВОИ: ставит расшифровщик до того, как дорожка зазвучит. Иначе первые
  /// мгновения сервер мог бы проиграть собеседнику открытый звук.
  @internal
  Future<void> protectReceiver({
    required RTCRtpReceiver receiver,
    required String identity,
    required String sid,
  }) async {
    final old = _receiver(identity, sid);
    if (old != null) {
      if (identical(_receivers[old], receiver)) return;
      // Номер дорожки называет сервер. Вторая с тем же номером идёт через
      // другой приёмник, и прежний расшифровщик её не касается. Он остаётся
      // работать, пока звучит старая дорожка.
      _frameCryptors.removeWhere((_, cryptor) => cryptor == old);
      _replaced.add(old);
    }
    final cryptor = await _addRtpReceiver(receiver: receiver, identity: identity, sid: sid);
    _receivers[cryptor] = receiver;
  }

  Future<void> ratchetKey({String? participantId, int? keyIndex}) async {
    if (participantId != null) {
      await _keyProvider.ratchetKey(participantId, keyIndex);
    } else {
      await _keyProvider.ratchetSharedKey(keyIndex: keyIndex);
    }
  }

  Future<void> _cleanUp() async {
    await _listener?.cancelAll();
    await _listener?.dispose();
    _listener = null;
    for (var frameCryptor in _frameCryptors.values.toList()) {
      await frameCryptor.dispose();
    }
    for (final frameCryptor in _replaced) {
      await frameCryptor.dispose();
    }
    _replaced.clear();
    _receivers.clear();
    _frameCryptors.clear();
    _earlyKeys.clear();

    await _dataPacketCryptor?.dispose();
    _dataPacketCryptor = null;
  }

  Future<FrameCryptor> _addRtpSender({
    required RTCRtpSender sender,
    required String identity,
    required String sid,
  }) async {
    final frameCryptor = await frameCryptorFactory.createFrameCryptorForRtpSender(
      participantId: identity,
      sender: sender,
      algorithm: _algorithm,
      keyProvider: _keyProvider.keyProvider,
    );
    _frameCryptors[{identity: sid}] = frameCryptor;
    await frameCryptor.setEnabled(_enabled);
    logger.info('_addRtpSender, setKeyIndex: ${_keyProvider.getLatestIndex(identity)}');
    await frameCryptor.setKeyIndex(_keyProvider.getLatestIndex(identity));
    return frameCryptor;
  }

  Future<FrameCryptor> _addRtpReceiver({
    required RTCRtpReceiver receiver,
    required String identity,
    required String sid,
  }) async {
    final frameCryptor = await frameCryptorFactory.createFrameCryptorForRtpReceiver(
      participantId: identity,
      receiver: receiver,
      algorithm: _algorithm,
      keyProvider: _keyProvider.keyProvider,
    );
    _frameCryptors[{identity: sid}] = frameCryptor;
    await frameCryptor.setEnabled(_enabled);
    logger.info('_addRtpReceiver, setKeyIndex: ${_keyProvider.getLatestIndex(identity)}');
    await frameCryptor.setKeyIndex(_keyProvider.getLatestIndex(identity));
    return frameCryptor;
  }

  /// Enable/Disable frame crypto for the sender and receiver.
  /// @param enabled true to enable, false to disable
  /// if false, the frame cryptor will pass through frames and
  /// without encryption/decryption
  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    for (var frameCryptor in _frameCryptors.entries.toList()) {
      await frameCryptor.value.setEnabled(enabled);
    }
  }

  /// Sets the key index for the encryptors of the participant.
  /// @param keyIndex the key index to set
  /// @param participantIdentity the identity of the participant,
  /// if null, use local participant.
  Future<void> setKeyIndex(int keyIndex, {String? participantIdentity}) async {
    participantIdentity ??= _room?.localParticipant?.identity;
    for (var item in _frameCryptors.entries.toList()) {
      if (item.key.keys.first == participantIdentity) {
        await item.value.setKeyIndex(keyIndex);
      }
    }
  }

  /// Get the key index for the encryptors of the participant.
  /// @param identity the identity of the participant,
  /// if null, use local participant.
  /// @return the key index and -1 if not found
  Future<int> getKeyIndex(String? participantIdentity) async {
    participantIdentity ??= _room?.localParticipant?.identity;
    for (var item in _frameCryptors.entries.toList()) {
      if (item.key.keys.first == participantIdentity) {
        return await item.value.keyIndex;
      }
    }
    return -1;
  }

  E2EEState _e2eeStateFromFrameCryptoState(FrameCryptorState state) {
    switch (state) {
      case FrameCryptorState.FrameCryptorStateNew:
        return E2EEState.kNew;
      case FrameCryptorState.FrameCryptorStateOk:
        return E2EEState.kOk;
      case FrameCryptorState.FrameCryptorStateMissingKey:
        return E2EEState.kMissingKey;
      case FrameCryptorState.FrameCryptorStateEncryptionFailed:
        return E2EEState.kEncryptionFailed;
      case FrameCryptorState.FrameCryptorStateDecryptionFailed:
        return E2EEState.kDecryptionFailed;
      case FrameCryptorState.FrameCryptorStateInternalError:
        return E2EEState.kInternalError;
      case FrameCryptorState.FrameCryptorStateKeyRatcheted:
        return E2EEState.kKeyRatcheted;
    }
  }

  bool get isDataChannelEncryptionEnabled => _enabled && _encryptionEnabled;

  @internal
  Future<Uint8List?> handleEncryptedData({
    required Uint8List data,
    required Uint8List iv,
    required String participantIdentity,
    required int keyIndex,
  }) async {
    if (_dataPacketCryptor == null) {
      throw Exception('DataPacketCryptor is not initialized');
    }
    try {
      final decryptedData = await _dataPacketCryptor!.decrypt(
        participantId: participantIdentity,
        encryptedPacket: EncryptedPacket(data: data, keyIndex: keyIndex, iv: iv),
      );
      return decryptedData;
    } catch (e) {
      logger.warning('handleEncryptedData error: $e');
      return null;
    }
  }

  @internal
  Future<EncryptedPacket> encryptData({required Uint8List data}) async {
    final participantId = _room?.localParticipant?.identity;
    if (participantId == null || _dataPacketCryptor == null) {
      throw Exception('DataPacketCryptor is not initialized');
    }
    return await _dataPacketCryptor!.encrypt(
      participantId: participantId,
      keyIndex: _keyProvider.getLatestIndex(participantId),
      data: data,
    );
  }
}
