import 'dart:async';
import 'dart:io' show File;
import 'dart:math' show min;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gal/gal.dart';
import 'package:matrix/matrix.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../personal.dart';
import '../media.dart';
import '../net.dart';
import '../photos.dart';
import '../voice.dart';
import 'photo.dart';
import 'theme.dart';
import 'widgets.dart';
import 'icons.dart';

bool _waiting(Event event) => event.status == EventStatus.sending;

/// Открывает системное окно: сохранить, переслать или открыть в программе.
Future<void> shareFile(BuildContext context, Event event) async {
  final box = context.findRenderObject() as RenderBox?;
  try {
    final file = await Media.open(event);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        sharePositionOrigin: box == null || !box.hasSize
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  } catch (e) {
    Logs().w('Файл не открылся', e);
    if (context.mounted) showMessage(context, 'Файл не загрузился');
  }
}

Future<void> saveToGallery(BuildContext context, List<Event> events) async {
  try {
    for (final event in events) {
      final path = (await Media.open(event)).path;
      await (event.messageType == MessageTypes.Video
          ? Gal.putVideo(path)
          : Gal.putImage(path));
    }
    if (context.mounted) showMessage(context, 'Сохранено в галерею');
  } on GalException catch (e) {
    if (!context.mounted) return;
    showMessage(
      context,
      e.type == GalExceptionType.permissionDenied
          ? 'Разрешите доступ к фото в настройках телефона'
          : 'Не получилось сохранить',
    );
  } catch (e) {
    Logs().w('Не сохранилось в галерею', e);
    if (context.mounted) showMessage(context, 'Не получилось сохранить');
  }
}

/// Голосовое: кнопка, рисунок громкости, под ним длительность, скорость и
/// время сообщения. Две строки вместо трёх: два голосовых подряд не занимают
/// пол-экрана.
class VoiceTile extends StatelessWidget {
  final Event event;
  final Color ink;

  /// Цвет кнопки и значка на ней. Кнопка залита, чтобы было видно, куда
  /// нажимать.
  final Color fill;
  final Color onFill;

  /// Время и галочки сообщения: стоят в одной строке с длительностью.
  final Widget? meta;
  const VoiceTile(
    this.event, {
    super.key,
    required this.ink,
    required this.fill,
    required this.onFill,
    this.meta,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: VoicePlayer.instance,
    builder: (context, _) {
      final player = VoicePlayer.instance;
      final current = player.isCurrent(event);
      final length = Voice.lengthOf(event);
      final at = current ? player.position : Duration.zero;
      final part = length.inMilliseconds == 0
          ? 0.0
          : (at.inMilliseconds / length.inMilliseconds).clamp(0.0, 1.0);
      final busy = _waiting(event) || (current && player.loading);
      // Длинное голосовое шире короткого: длину видно с первого взгляда.
      // С крупным шрифтом время длиннее, и волне нужно место.
      final width = min(
        (184 + 64 * (length.inSeconds.clamp(0, 60) / 60)) *
            (MediaQuery.textScalerOf(context).scale(10) / 10).clamp(1.0, 1.5),
        MediaQuery.sizeOf(context).width * .66,
      );
      return SizedBox(
        width: width,
        child: Row(
          children: [
            Semantics(
              button: true,
              label: current && player.playing ? 'Пауза' : 'Слушать голосовое',
              excludeSemantics: true,
              onTap: _waiting(event) ? null : () => _toggle(context),
              child: Material(
                color: fill,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _waiting(event) ? null : () => _toggle(context),
                  child: SizedBox.square(
                    dimension: 46,
                    child: busy
                        ? Padding(
                            padding: const EdgeInsets.all(13),
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: onFill,
                            ),
                          )
                        : Icon(
                            current && player.playing ? Ic.pause : Ic.play,
                            size: 30,
                            color: onFill,
                          ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LayoutBuilder(
                    builder: (context, box) {
                      void seek(Offset at) => unawaited(
                        player.seek(
                          length * (at.dx / box.maxWidth).clamp(0.0, 1.0),
                        ),
                      );
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: current
                            ? (d) => seek(d.localPosition)
                            : null,
                        onHorizontalDragUpdate: current
                            ? (d) => seek(d.localPosition)
                            : null,
                        child: SizedBox(
                          height: 28,
                          child: CustomPaint(
                            painter: WavePainter(
                              Voice.waveOf(event),
                              part,
                              ink,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        // На паузе видно, сколько осталось дослушать.
                        duration((length - at).inSeconds),
                        semanticsLabel: current
                            ? 'Осталось ${duration((length - at).inSeconds)}'
                            : null,
                        style: TextStyle(
                          fontSize: 13,
                          color: ink.withValues(alpha: .82),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (current && player.playing)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Semantics(
                            button: true,
                            label: 'Скорость',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => unawaited(player.nextSpeed()),
                              child: Container(
                                constraints: const BoxConstraints(minWidth: 36),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: ink.withValues(alpha: .16),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '${player.speed.toString().replaceAll('.0', '').replaceAll('.', ',')}×',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      const Spacer(),
                      ?meta,
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Future<void> _toggle(BuildContext context) async {
    try {
      await VoicePlayer.instance.toggle(event);
    } catch (e) {
      Logs().w('Голосовое не открылось', e);
      if (context.mounted) showMessage(context, 'Голосовое не загрузилось');
    }
  }
}

class WavePainter extends CustomPainter {
  final List<double> wave;
  final double part;
  final Color ink;
  const WavePainter(this.wave, this.part, this.ink);

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / wave.length;
    for (final (i, level) in wave.indexed) {
      final height = (level * size.height).clamp(4.0, size.height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset((i + .5) * step, size.height / 2),
            width: step * .55,
            height: height,
          ),
          Radius.circular(step),
        ),
        Paint()
          ..color = (i + .5) / wave.length <= part
              ? ink
              : ink.withValues(alpha: .45),
      );
    }
  }

  @override
  bool shouldRepaint(WavePainter old) =>
      old.part != part || old.ink != ink || old.wave != wave;
}

class FileTile extends StatefulWidget {
  final Event event;
  final Color ink;
  const FileTile(this.event, {super.key, required this.ink});

  @override
  State<FileTile> createState() => _FileTileState();
}

class _FileTileState extends State<FileTile> {
  bool _busy = false;

  Future<void> _open() async {
    if (_busy || _waiting(widget.event)) return;
    setState(() => _busy = true);
    var shown = false;
    try {
      shown = await Media.show(await Media.open(widget.event));
    } catch (e) {
      Logs().w('Файл не показался', e);
    }
    // Нечем открыть: пусть человек сам выберет программу или сохранит.
    if (!shown && mounted) await shareFile(context, widget.event);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.event.infoMap.tryGet<num>('size');
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        // Касание неушедшего повторяет отправку, это делает весь пузырь.
        onTap: widget.event.status.isError ? null : _open,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: widget.ink.withValues(alpha: .18),
                borderRadius: BorderRadius.circular(14),
              ),
              child: _busy || _waiting(widget.event)
                  ? Padding(
                      padding: const EdgeInsets.all(14),
                      child: ValueListenableBuilder(
                        valueListenable: Media.loaded(widget.event),
                        builder: (_, part, _) => CircularProgressIndicator(
                          value: part,
                          strokeWidth: 2.5,
                          color: widget.ink,
                        ),
                      ),
                    )
                  : Icon(Ic.file, color: widget.ink),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    Media.nameOf(widget.event),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: widget.ink,
                    ),
                  ),
                  if (size != null)
                    Text(
                      fileSize(size),
                      style: TextStyle(
                        fontSize: 14,
                        color: widget.ink.withValues(alpha: .8),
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

/// Кадр видео в ленте. Само видео загружается по касанию.
class VideoTile extends StatelessWidget {
  final Event event;
  const VideoTile(this.event, {super.key});

  @override
  Widget build(BuildContext context) {
    final length = event.infoMap.tryGet<int>('duration');
    final framed =
        event.hasThumbnail || Photos.cached(event, small: true) != null;
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: framed
              ? Photo(event, preview: true)
              : const ColoredBox(color: callNight),
        ),
        if (_waiting(event) && !framed)
          SendingMark(event)
        else if (!_waiting(event))
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: Color(0x8C000000),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Ic.play,
              size: 34,
              color: Colors.white,
              semanticLabel: 'Смотреть видео',
            ),
          ),
        if (length != null)
          Positioned(
            left: 8,
            top: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: const ShapeDecoration(
                shape: StadiumBorder(),
                color: Color(0x8C000000),
              ),
              child: Text(
                duration(length ~/ 1000),
                style: const TextStyle(fontSize: 13, color: Colors.white),
              ),
            ),
          ),
      ],
    );
  }
}

/// Видео на весь экран. Закрывается движением, как и фото.
class VideoPage extends StatefulWidget {
  final Event event;
  const VideoPage(this.event, {super.key});

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _player;
  bool _failed = false;

  /// Скачанное видео. Есть, но не открылось: дело в самом файле.
  File? _file;
  double _shift = 0;

  @override
  void initState() {
    super.initState();
    unawaited(VoicePlayer.instance.stop());
    // Только видео удобно смотреть, повернув телефон.
    unawaited(SystemChrome.setPreferredOrientations(const []));
    unawaited(_load());
  }

  Future<void> _load() async {
    VideoPlayerController? player;
    try {
      final file = await Media.open(widget.event);
      if (!mounted) return;
      _file = file;
      player = VideoPlayerController.file(file);
      await player.initialize();
      if (!mounted) {
        await player.dispose();
        return;
      }
      setState(() => _player = player);
      await player.play();
    } catch (e) {
      Logs().w('Видео не открылось', e);
      unawaited(player?.dispose());
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    unawaited(
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
    );
    unawaited(_player?.dispose());
    super.dispose();
  }

  Future<void> _elsewhere() async {
    var shown = false;
    try {
      shown = await Media.show(_file!);
    } catch (e) {
      Logs().w('Видео не открылось снаружи', e);
    }
    if (!shown && mounted) {
      showMessage(context, 'На телефоне нет программы для этого видео');
    }
  }

  void _toggle() {
    final player = _player;
    if (player == null) return;
    unawaited(player.value.isPlaying ? player.pause() : player.play());
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        onVerticalDragUpdate: (d) => setState(() => _shift += d.delta.dy),
        onVerticalDragEnd: (d) {
          if (_shift.abs() > 110 || (d.primaryVelocity ?? 0).abs() > 700) {
            Navigator.of(context).pop();
          } else {
            setState(() => _shift = 0);
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            Transform.translate(
              offset: Offset(0, _shift),
              child: Center(
                child: player != null
                    ? AspectRatio(
                        aspectRatio: player.value.aspectRatio,
                        child: VideoPlayer(player),
                      )
                    : _failed
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _file == null
                                ? 'Видео не загрузилось'
                                : 'Телефон не смог показать это видео',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 17,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: () {
                              setState(() => _failed = false);
                              unawaited(_load());
                            },
                            child: const Text('Повторить'),
                          ),
                          // Плеер телефона или другое приложение иногда
                          // понимает то, чего не понимаем мы.
                          if (_file != null)
                            TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white,
                              ),
                              onPressed: () => unawaited(_elsewhere()),
                              child: const Text('Открыть в другом приложении'),
                            ),
                        ],
                      )
                    : _Loading(widget.event),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: IconButton(
                      tooltip: 'Закрыть',
                      color: Colors.white,
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Ic.left),
                    ),
                  ),
                  const Spacer(),
                  if (player != null)
                    ValueListenableBuilder(
                      valueListenable: player,
                      builder: (context, value, _) => _Controls(
                        value: value,
                        onToggle: _toggle,
                        onSeek: player.seekTo,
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

/// Большое видео качается не сразу: видно, сколько осталось.
class _Loading extends StatelessWidget {
  final Event event;
  const _Loading(this.event);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Media.loaded(event),
    builder: (context, part, _) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircularProgressIndicator(value: part, color: Colors.white),
        if (part != null) ...[
          const SizedBox(height: 14),
          Text(
            '${(part * 100).round()}%',
            style: const TextStyle(fontSize: 16, color: Colors.white),
          ),
        ],
        // Без этих слов медленная загрузка посреди разговора выглядит
        // поломкой.
        ValueListenableBuilder(
          valueListenable: Net.inCall,
          builder: (context, talking, _) => talking
              ? const Padding(
                  padding: EdgeInsets.fromLTRB(24, 10, 24, 0),
                  child: Text(
                    'Идёт звонок: файл загружается медленнее, чтобы не '
                    'мешать голосу',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: Colors.white),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    ),
  );
}

/// Голосовое играет и после выхода из чата. Здесь его можно остановить.
class VoiceLine extends StatelessWidget {
  const VoiceLine({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: VoicePlayer.instance,
    builder: (context, _) {
      final voice = VoicePlayer.instance;
      final event = voice.event;
      final scheme = Theme.of(context).colorScheme;
      return AnimatedSize(
        duration: const Duration(milliseconds: 200),
        child:
            event == null || voice.position == Duration.zero && !voice.playing
            ? const SizedBox(width: double.infinity)
            : Material(
                color: scheme.secondaryContainer,
                child: Row(
                  children: [
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: voice.playing ? 'Пауза' : 'Слушать',
                      onPressed: () => unawaited(
                        voice.toggle(event).catchError((Object _) {}),
                      ),
                      icon: Icon(voice.playing ? Ic.pause : Ic.play),
                    ),
                    Expanded(
                      child: Text(
                        'Голосовое: '
                        '${event.senderFromMemoryOrFallback.shown}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: scheme.onSecondaryContainer),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Остановить',
                      onPressed: () => unawaited(voice.stop()),
                      icon: const Icon(Ic.close),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
      );
    },
  );
}

class _Controls extends StatelessWidget {
  final VideoPlayerValue value;
  final VoidCallback onToggle;
  final ValueChanged<Duration> onSeek;
  const _Controls({
    required this.value,
    required this.onToggle,
    required this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    final length = value.duration.inMilliseconds.toDouble();
    const small = TextStyle(
      fontSize: 14,
      color: Colors.white,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 16, 12),
      child: Row(
        children: [
          IconButton(
            tooltip: value.isPlaying ? 'Пауза' : 'Смотреть',
            color: Colors.white,
            iconSize: 34,
            onPressed: onToggle,
            icon: Icon(value.isPlaying ? Ic.pause : Ic.play),
          ),
          Text(duration(value.position.inSeconds), style: small),
          Expanded(
            child: Slider(
              activeColor: Colors.white,
              inactiveColor: Colors.white30,
              max: length <= 0 ? 1 : length,
              value: value.position.inMilliseconds.toDouble().clamp(
                0,
                length <= 0 ? 1 : length,
              ),
              onChanged: (v) => onSeek(Duration(milliseconds: v.round())),
            ),
          ),
          Text(duration(value.duration.inSeconds), style: small),
        ],
      ),
    );
  }
}

/// Панель записи вместо поля ввода.
class RecordingBar extends StatelessWidget {
  final VoiceRecorder recorder;
  final bool holding;
  final VoidCallback onCancel;
  final VoidCallback onSend;
  const RecordingBar({
    super.key,
    required this.recorder,
    this.holding = false,
    required this.onCancel,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Glass(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 5, 5, 5),
            child: ListenableBuilder(
              listenable: recorder,
              builder: (context, _) {
                final last = recorder.levels.length > Voice.bars
                    ? recorder.levels.sublist(
                        recorder.levels.length - Voice.bars,
                      )
                    : [
                        ...List.filled(Voice.bars - recorder.levels.length, 0),
                        ...recorder.levels,
                      ];
                return Row(
                  children: [
                    IconButton(
                      tooltip: 'Удалить запись',
                      color: scheme.error,
                      onPressed: onCancel,
                      icon: const Icon(Ic.trash),
                    ),
                    if (recorder.paused && !recorder.full)
                      IconButton(
                        tooltip: 'Продолжить запись',
                        color: scheme.error,
                        onPressed: () => unawaited(recorder.resume()),
                        icon: const Icon(Ic.mic),
                      )
                    else
                      Semantics(
                        liveRegion: true,
                        child: Icon(
                          Ic.dot,
                          size: 14,
                          color: recorder.paused
                              ? scheme.onSurfaceVariant
                              : scheme.error,
                          semanticLabel: recorder.paused
                              ? 'Запись окончена'
                              : 'Идёт запись',
                        ),
                      ),
                    const SizedBox(width: 6),
                    Text(
                      duration(recorder.length.inSeconds),
                      style: const TextStyle(
                        fontSize: 17,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: holding
                          ? Text(
                              'Влево: отмена',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            )
                          : recorder.full
                          ? const Text('10 минут, это предел')
                          : recorder.paused
                          ? const Text(
                              'На паузе',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : SizedBox(
                              height: 32,
                              child: CustomPaint(
                                painter: WavePainter(
                                  [for (final v in last) v / 1024],
                                  1,
                                  scheme.primary,
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(width: 10),
                    IconButton.filled(
                      tooltip: 'Отправить голосовое',
                      style: IconButton.styleFrom(
                        backgroundColor: cobalt,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: onSend,
                      icon: const Icon(Ic.send),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
