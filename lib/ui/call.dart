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
    // На маленьком экране кнопка «Завершить» важнее крупного портрета.
    final small = MediaQuery.sizeOf(context).height < 660;
    return Theme(
      data: buildTheme(Brightness.dark),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Material(
          color: callNight,
          textStyle: const TextStyle(color: Colors.white, fontFamily: 'Golos'),
          child: Stack(
            children: [
              const Positioned.fill(child: _Night()),
              if (others.isNotEmpty && (anyVideo || group))
                // В группе кнопки не должны закрывать нижние имена.
                Positioned.fill(
                  bottom: others.length > 1 ? 150 : 0,
                  child: _Grid(others),
                ),
              SafeArea(
                minimum: const EdgeInsets.only(bottom: 12),
                child: Column(
                  children: [
                    const SizedBox(height: 24),
                    if (!anyVideo && !(group && others.isNotEmpty)) ...[
                      const Spacer(),
                      _Pulse(
                        on: call.phase != CallPhase.talking,
                        child: Avatar(
                          name: roomTitle(call.room),
                          photo: call.room.avatar,
                          size: small ? 88 : 148,
                        ),
                      ),
                      const SizedBox(height: 8),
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
                              width: small ? 81 : 108,
                              height: small ? 114 : 152,
                              child: lk.VideoTrackRenderer(
                                _videoOf(me)!,
                                fit: lk.VideoViewFit.cover,
                              ),
                            ),
                          ),
                        ),
                      ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(12, 0, 12, small ? 4 : 28),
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
                                  color: mint,
                                  big: true,
                                  onTap: calls.accept,
                                ),
                              ],
                            )
                          : _Dock(
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceEvenly,
                                children: [
                                  Expanded(
                                    child: _Round(
                                      icon: call.speaker
                                          ? Icons.volume_up_rounded
                                          : Icons.volume_down_rounded,
                                      label: 'Динамик',
                                      active: call.speaker,
                                      onTap: calls.toggleSpeaker,
                                    ),
                                  ),
                                  Expanded(
                                    child: _Round(
                                      icon: cameraOn
                                          ? Icons.videocam_rounded
                                          : Icons.videocam_off_rounded,
                                      label: 'Камера',
                                      active: cameraOn,
                                      onTap: calls.toggleCamera,
                                    ),
                                  ),
                                  if (cameraOn)
                                    Expanded(
                                      child: _Round(
                                        icon: Icons.cameraswitch_rounded,
                                        label: 'Сменить',
                                        onTap: calls.flipCamera,
                                      ),
                                    ),
                                  Expanded(
                                    child: _Round(
                                      icon: (me?.isMicrophoneEnabled() ?? true)
                                          ? Icons.mic_rounded
                                          : Icons.mic_off_rounded,
                                      label: 'Микрофон',
                                      active: me?.isMicrophoneEnabled() ?? true,
                                      onTap: calls.toggleMic,
                                    ),
                                  ),
                                  Expanded(
                                    child: _Round(
                                      icon: Icons.call_end_rounded,
                                      label: 'Завершить',
                                      color: coral,
                                      onTap: calls.hangUp,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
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
            roomTitle(call.room),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              shadows: shadow,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            status,
            style: const TextStyle(
              fontSize: 17,
              color: Color(0xFFD5DBFF),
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
          color: person.isSpeaking && !single ? peach : callNight,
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
    final size = big ? 76.0 : 54.0;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: color ?? (active ? Colors.white : const Color(0x33FFFFFF)),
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                textScaler: TextScaler.noScaling,
                style: const TextStyle(
                  fontSize: 12,
                  shadows: [Shadow(blurRadius: 8, color: Colors.black)],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Dock extends StatelessWidget {
  final Widget child;
  const _Dock({required this.child});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x8C0B1130),
        borderRadius: BorderRadius.circular(32),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 12),
        child: child,
      ),
    ),
  );
}

class _Night extends StatelessWidget {
  const _Night();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF1B2FAE), Color(0xFF141E5E), callNight],
        stops: [0, .5, 1],
      ),
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -.25),
          radius: .8,
          colors: [Color(0x66FFB995), Color(0x00FFB995)],
        ),
      ),
    ),
  );
}

/// Круги расходятся, пока ждём ответа.
class _Pulse extends StatefulWidget {
  final bool on;
  final Widget child;
  const _Pulse({required this.on, required this.child});

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  void _sync() {
    if (widget.on && !MediaQuery.disableAnimationsOf(context)) {
      if (!_wave.isAnimating) unawaited(_wave.repeat());
    } else {
      _wave
        ..stop()
        ..value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Pulse old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _PulsePainter(_wave),
    child: Padding(padding: const EdgeInsets.all(44), child: widget.child),
  );
}

class _PulsePainter extends CustomPainter {
  final Animation<double> wave;
  _PulsePainter(this.wave) : super(repaint: wave);

  @override
  void paint(Canvas canvas, Size size) {
    final inner = size.width / 2 - 44;
    for (final shift in const [0.0, .5]) {
      final t = (wave.value + shift) % 1;
      canvas.drawCircle(
        size.center(Offset.zero),
        inner + 44 * t,
        Paint()..color = Colors.white.withValues(alpha: .16 * (1 - t)),
      );
    }
  }

  @override
  bool shouldRepaint(_PulsePainter old) => old.wave != wave;
}
