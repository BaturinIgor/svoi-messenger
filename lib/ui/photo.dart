import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../net.dart';
import '../photos.dart';
import '../session.dart';
import 'widgets.dart';

String photoTag(Event event) => 'photo-${event.transactionId ?? event.eventId}';

void openPhoto(BuildContext context, Event event) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    opaque: false,
    transitionDuration: const Duration(milliseconds: 240),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (_, _, _) => PhotoPage(event),
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  ),
);

/// Фото на весь экран. Закрывается движением вверх или вниз.
class PhotoPage extends StatefulWidget {
  final Event event;
  const PhotoPage(this.event, {super.key});

  @override
  State<PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends State<PhotoPage> {
  static const _enough = 110.0;
  final _view = TransformationController();
  TapDownDetails? _tap;
  double _shift = 0;
  bool _dragging = false;
  bool _zoomed = false;
  bool _bars = true;

  @override
  void initState() {
    super.initState();
    _view.addListener(() {
      final zoomed = _view.value.getMaxScaleOnAxis() > 1.02;
      if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
    });
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  void _zoom() {
    if (_zoomed) {
      _view.value = Matrix4.identity();
      return;
    }
    final at = _tap?.localPosition ?? Offset.zero;
    const scale = 2.5;
    _view.value = Matrix4.identity()
      ..translateByDouble(-at.dx * (scale - 1), -at.dy * (scale - 1), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  /// Увеличенное фото двигается само, закрывает только обычное.
  void _drag(ScaleUpdateDetails details) {
    if (_zoomed || details.pointerCount != 1) return;
    setState(() {
      _dragging = true;
      _shift += details.focalPointDelta.dy;
    });
  }

  void _finish(ScaleEndDetails details) {
    if (!_dragging) return;
    final fast = details.velocity.pixelsPerSecond.dy.abs() > 700;
    if (_shift.abs() > _enough || fast) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _dragging = false;
      _shift = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final away = (_shift.abs() / 320).clamp(0.0, 1.0);
    final photo = AnimatedContainer(
      duration: Duration(milliseconds: _dragging ? 0 : 180),
      curve: Curves.easeOut,
      transformAlignment: Alignment.center,
      transform: Matrix4.translationValues(0, _shift, 0)
        ..scaleByDouble(1 - away * .15, 1 - away * .15, 1, 1),
      child: InteractiveViewer(
        transformationController: _view,
        maxScale: 5,
        panEnabled: _zoomed,
        onInteractionUpdate: _drag,
        onInteractionEnd: _finish,
        child: SizedBox.expand(
          child: Hero(
            tag: photoTag(event),
            child: Photo(event, preview: false),
          ),
        ),
      ),
    );
    return AnnotatedRegion(
      value: SystemUiOverlayStyle.light,
      child: Material(
        color: Colors.black.withValues(alpha: 1 - away * .8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onTap: () => setState(() => _bars = !_bars),
              onDoubleTapDown: (details) => _tap = details,
              onDoubleTap: _zoom,
              child: photo,
            ),
            AnimatedOpacity(
              opacity: _bars && !_dragging ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: IgnorePointer(
                ignoring: !_bars,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x99000000), Color(0x00000000)],
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 4, 16, 24),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Закрыть',
                              color: Colors.white,
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.arrow_back_rounded),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    event.senderFromMemoryOrFallback
                                        .calcDisplayname(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    '${dayTitle(event.originServerTs)}, '
                                    '${DateFormat.Hm().format(event.originServerTs)}',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      color: Color(0xCCFFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Фото расшифровывается на телефоне; в ленте показывается уменьшенная копия.
/// Круг, который заполняется по мере отправки. Касание отменяет её.
class SendingMark extends StatelessWidget {
  final Event event;
  const SendingMark(this.event, {super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Отправляется. Отменить',
    excludeSemantics: true,
    child: Material(
      color: const Color(0x8C000000),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Session.instance.outbox.cancel(event),
        child: SizedBox.square(
          dimension: 52,
          child: Stack(
            alignment: Alignment.center,
            children: [
              ValueListenableBuilder(
                valueListenable: Net.progressOf(
                  event.transactionId ?? event.eventId.toString(),
                ),
                builder: (context, progress, _) => CircularProgressIndicator(
                  strokeWidth: 3,
                  color: Colors.white,
                  value: progress == null || progress.total == 0
                      ? null
                      : progress.sent / progress.total,
                ),
              ),
              const Icon(Icons.close_rounded, size: 22, color: Colors.white),
            ],
          ),
        ),
      ),
    ),
  );
}

class Photo extends StatefulWidget {
  final Event event;
  final bool preview;

  /// Для сетки снимков: заполняет клетку, а не держит пропорции.
  final bool square;
  const Photo(
    this.event, {
    super.key,
    required this.preview,
    this.square = false,
  });

  @override
  State<Photo> createState() => _PhotoState();
}

class _PhotoState extends State<Photo> {
  late Future<Uint8List> _bytes = _load();

  Future<Uint8List> _load() =>
      Photos.load(widget.event, small: widget.preview).catchError((Object e) {
        Logs().w('Фото не открылось', e);
        throw e;
      });

  @override
  Widget build(BuildContext context) {
    final info = widget.event.infoMap;
    final w = (info['w'] as num?)?.toDouble() ?? 4;
    final h = (info['h'] as num?)?.toDouble() ?? 3;
    final ratio = (w > 0 && h > 0 ? w / h : 4 / 3).clamp(.6, 2.2);
    final image = FutureBuilder(
      future: _bytes,
      // Пока грузится большое фото, видно маленькое из ленты.
      initialData:
          Photos.cached(widget.event, small: widget.preview) ??
          Photos.cached(widget.event, small: true),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null && snapshot.hasError) {
          return Center(
            child: TextButton.icon(
              onPressed: () => setState(() => _bytes = _load()),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Загрузить ещё раз'),
            ),
          );
        }
        if (bytes == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return Image.memory(
          bytes,
          fit: widget.preview ? BoxFit.cover : BoxFit.contain,
          gaplessPlayback: true,
          semanticLabel: 'Фото',
          errorBuilder: (_, _, _) =>
              const Center(child: Icon(Icons.broken_image_outlined, size: 40)),
        );
      },
    );
    if (!widget.preview || widget.square) return image;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: AspectRatio(
        aspectRatio: ratio.toDouble(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            image,
            if (widget.event.status == EventStatus.sending)
              Center(child: SendingMark(widget.event)),
          ],
        ),
      ),
    );
  }
}
