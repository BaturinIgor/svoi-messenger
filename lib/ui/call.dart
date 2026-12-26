import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import '../calls.dart';
import 'theme.dart';
import 'widgets.dart';

/// Экран звонка. Лежит поверх всего приложения, пока звонок идёт.
class CallLayer extends StatelessWidget {
  final Widget child;
  const CallLayer({super.key, required this.child});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Calls.instance,
    child: child,
    builder: (context, child) {
      final call = Calls.instance.current;
      return Stack(
        children: [
          ExcludeFocus(excluding: call != null, child: child!),
          if (call != null) Positioned.fill(child: _CallScreen(call)),
        ],
      );
    },
  );
}

class _CallScreen extends StatelessWidget {
  final ActiveCall call;
  const _CallScreen(this.call);

  @override
  Widget build(BuildContext context) {
    final calls = Calls.instance;
    final media = call.media;
    final me = media?.localParticipant;
    final others = media?.remoteParticipants.values.toList() ?? const [];
    final cameraOn = me?.isCameraEnabled() ?? false;
    final anyVideo = others.any((p) => _videoOf(p) != null);
    final group = !call.room.isDirectChat;
    final incoming = call.phase == CallPhase.incoming;
    return Theme(
      data: buildTheme(Brightness.dark),
      child: Material(
        color: callNight,
        textStyle: const TextStyle(color: Colors.white, fontFamily: 'Golos'),
        child: Stack(
          children: [
            if (others.isNotEmpty && (anyVideo || group))
              // В группе кнопки не должны закрывать нижние имена.
              Positioned.fill(
                bottom: others.length > 1 ? 150 : 0,
                child: _Grid(others),
              ),
            SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 24),
                  if (!anyVideo && !(group && others.isNotEmpty)) ...[
                    const Spacer(),
                    Avatar(
                      name: call.room.getLocalizedDisplayname(),
                      photo: call.room.avatar,
                      size: 132,
                    ),
                    const SizedBox(height: 24),
                  ],
                  _Title(call),
                  const Spacer(flex: 2),
                  if (cameraOn && _videoOf(me!) != null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: SizedBox(
                            width: 108,
                            height: 152,
                            child: lk.VideoTrackRenderer(
                              _videoOf(me)!,
                              fit: lk.VideoViewFit.cover,
                            ),
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 28),
                    child: incoming
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              _Round(
                                icon: Icons.call_end_rounded,
                                label: 'Отклонить',
                                color: coral,
                                big: true,
                                onTap: calls.decline,
                              ),
                              _Round(
                                icon: call.video
                                    ? Icons.videocam_rounded
                                    : Icons.call_rounded,
                                label: 'Ответить',
                                color: const Color(0xFF2F9E73),
                                big: true,
                                onTap: calls.accept,
                              ),
                            ],
                          )
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              _Round(
                                icon: call.speaker
                                    ? Icons.volume_up_rounded
                                    : Icons.volume_down_rounded,
                                label: 'Динамик',
                                active: call.speaker,
                                onTap: calls.toggleSpeaker,
                              ),
                              _Round(
                                icon: cameraOn
                                    ? Icons.videocam_rounded
                                    : Icons.videocam_off_rounded,
                                label: 'Камера',
                                active: cameraOn,
                                onTap: calls.toggleCamera,
                              ),
                              if (cameraOn)
                                _Round(
                                  icon: Icons.cameraswitch_rounded,
                                  label: 'Сменить',
                                  onTap: calls.flipCamera,
                                ),
                              _Round(
                                icon: (me?.isMicrophoneEnabled() ?? true)
                                    ? Icons.mic_rounded
                                    : Icons.mic_off_rounded,
                                label: 'Микрофон',
                                active: me?.isMicrophoneEnabled() ?? true,
                                onTap: calls.toggleMic,
                              ),
                              _Round(
                                icon: Icons.call_end_rounded,
                                label: 'Завершить',
                                color: coral,
                                onTap: calls.hangUp,
                              ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

lk.VideoTrack? _videoOf(lk.Participant participant) {
  for (final publication in participant.videoTrackPublications) {
    final track = publication.track;
    if (track is lk.VideoTrack && !publication.muted) return track;
  }
  return null;
}

class _Title extends StatefulWidget {
  final ActiveCall call;
  const _Title(this.call);

  @override
  State<_Title> createState() => _TitleState();
}

class _TitleState extends State<_Title> {
  late final Timer _tick = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final call = widget.call;
    final since = call.talkingSince;
    final status = switch (call.phase) {
      CallPhase.incoming =>
        call.room.isDirectChat
            ? (call.video ? 'Видеозвонок' : 'Звонит вам')
            : 'Звонит ${call.callerName}',
      CallPhase.connecting => 'Соединяемся',
      CallPhase.ringing => 'Ждём ответа',
      CallPhase.reconnecting => 'Восстанавливаем связь',
      CallPhase.talking =>
        since == null
            ? ''
            : duration(DateTime.now().difference(since).inSeconds),
    };
    const shadow = [Shadow(blurRadius: 12, color: Colors.black54)];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          Text(
            call.room.getLocalizedDisplayname(),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w600,
              shadows: shadow,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            status,
            style: const TextStyle(
              fontSize: 17,
              color: Color(0xFFC5D8D0),
              shadows: shadow,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  final List<lk.Participant> people;
  const _Grid(this.people);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth > box.maxHeight;
      final columns = switch (people.length) {
        1 => 1,
        2 => wide ? 2 : 1,
        <= 4 => 2,
        _ => wide ? 4 : 3,
      };
      final rows = (people.length / columns).ceil();
      return Column(
        children: [
          for (var r = 0; r < rows; r++)
            Expanded(
              child: Row(
                children: [
                  for (final p in people.skip(r * columns).take(columns))
                    Expanded(child: _Tile(p, single: people.length == 1)),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _Tile extends StatelessWidget {
  final lk.Participant person;
  final bool single;
  const _Tile(this.person, {required this.single});

  @override
  Widget build(BuildContext context) {
    final video = _videoOf(person);
    final name = Calls.instance.nameOf(person);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(
          color: person.isSpeaking && !single
              ? const Color(0xFF7CCFB0)
              : callNight,
          width: 2,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (video != null)
            lk.VideoTrackRenderer(video, fit: lk.VideoViewFit.cover)
          else
            Center(child: Avatar(name: name, size: 88)),
          if (!single)
            Positioned(
              left: 10,
              bottom: 8,
              child: Text(
                name,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  shadows: [Shadow(blurRadius: 8, color: Colors.black)],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Round extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? color;
  final bool active;
  final bool big;
  final VoidCallback onTap;
  const _Round({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.active = false,
    this.big = false,
  });

  @override
  Widget build(BuildContext context) {
    final size = big ? 72.0 : 58.0;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color:
                color ?? (active ? Colors.white : const Color(0x33FFFFFF)),
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: SizedBox.square(
                dimension: size,
                child: Icon(
                  icon,
                  size: big ? 32 : 26,
                  color: color == null && active ? callNight : Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              shadows: [Shadow(blurRadius: 8, color: Colors.black)],
            ),
          ),
        ],
      ),
    );
  }
}
