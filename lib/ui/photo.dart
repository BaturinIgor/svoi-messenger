import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../call_stats.dart' show onCellular;
import '../personal.dart';
import '../net.dart';
import '../photos.dart';
import '../prefs.dart';
import '../session.dart';
import 'attachments.dart';
import 'forward.dart';
import 'pictures.dart' show captionOf;
import 'widgets.dart';
import 'icons.dart';

String photoTag(Event event) => 'photo-${event.transactionId ?? event.eventId}';

void openPhoto(
  BuildContext context,
  Event event, {
  List<Event> photos = const [],
}) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    opaque: false,
    transitionDuration: const Duration(milliseconds: 240),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (_, _, _) => PhotoPage(event, photos: photos),
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  ),
);

/// Фото на весь экран. Закрывается движением вверх или вниз, вбок листается.
class PhotoPage extends StatefulWidget {
  final Event event;
  final List<Event> photos;
  const PhotoPage(this.event, {super.key, this.photos = const []});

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
  late final _photos = widget.photos.contains(widget.event)
      ? widget.photos
      : [widget.event];
  late int _at = _photos.indexOf(widget.event);
  late final _pages = PageController(initialPage: _at);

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
    _pages.dispose();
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
    final event = _photos[_at];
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
        child: PageView.builder(
          controller: _pages,
          // Увеличенный снимок двигают, а не листают.
          physics: _zoomed || _dragging
              ? const NeverScrollableScrollPhysics()
              : null,
          itemCount: _photos.length,
          onPageChanged: (i) => setState(() => _at = i),
          itemBuilder: (context, i) => HeroMode(
            enabled: i == _at,
            child: Hero(
              tag: photoTag(_photos[i]),
              child: Photo(
                _photos[i],
                key: ValueKey(photoTag(_photos[i])),
                preview: false,
              ),
            ),
          ),
        ),
      ),
    );
    return AnnotatedRegion(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black.withValues(alpha: 1 - away * .8),
        body: Stack(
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
                              icon: const Icon(Ic.left),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    event.senderFromMemoryOrFallback.shown,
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
            AnimatedOpacity(
              opacity: _bars && !_dragging ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: IgnorePointer(
                ignoring: !_bars,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: _PhotoBar(event),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Подпись и действия под фото.
class _PhotoBar extends StatelessWidget {
  final Event event;
  const _PhotoBar(this.event);

  @override
  Widget build(BuildContext context) {
    final caption = captionOf(event);
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xB3000000), Color(0x00000000)],
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 28, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (caption.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    caption,
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17, color: Colors.white),
                  ),
                ),
              if (event.status.isSynced)
                TextButtonTheme(
                  data: TextButtonThemeData(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      minimumSize: const Size(48, 48),
                    ),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    children: [
                      TextButton.icon(
                        onPressed: () =>
                            unawaited(forwardMessage(context, event)),
                        icon: const Icon(Ic.forward),
                        label: const Text('Переслать'),
                      ),
                      TextButton.icon(
                        onPressed: () =>
                            unawaited(saveToGallery(context, [event])),
                        icon: const Icon(Ic.download),
                        label: const Text('Сохранить'),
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

/// Круг, который заполняется по мере отправки. Касание предлагает её
/// отменить: на слабой связи круг висит долго, и случайный палец не должен
/// молча убирать снимок.
class SendingMark extends StatelessWidget {
  final Event event;
  const SendingMark(this.event, {super.key});

  Future<void> _ask(BuildContext context) async {
    final stop = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SheetBody(
        children: [
          ListTile(
            leading: const Icon(Ic.close),
            title: const Text('Отменить отправку'),
            onTap: () => Navigator.pop(sheet, true),
          ),
          ListTile(
            leading: const Icon(Ic.send),
            title: const Text('Пусть отправляется'),
            onTap: () => Navigator.pop(sheet, false),
          ),
        ],
      ),
    );
    if (stop != true) return;
    final stopped = await Session.instance.outbox.cancel(event);
    if (!stopped && context.mounted) {
      showMessage(context, 'Уже отправлено. Отменить не получилось.');
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Отправляется. Отменить',
    excludeSemantics: true,
    onTap: () => unawaited(_ask(context)),
    child: Material(
      color: const Color(0x8C000000),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => unawaited(_ask(context)),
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
              const Icon(Ic.close, size: 22, color: Colors.white),
            ],
          ),
        ),
      ),
    ),
  );
}

class _OnHold implements Exception {
  const _OnHold();
}

/// Фото расшифровывается на телефоне; в ленте показывается уменьшенная копия.
class Photo extends StatefulWidget {
  final Event event;
  final bool preview;
  const Photo(this.event, {super.key, required this.preview});

  @override
  State<Photo> createState() => _PhotoState();
}

class _PhotoState extends State<Photo> {
  late Future<Uint8List> _bytes = _load();

  /// Строка альбома живёт долго, и на это место может встать другой снимок.
  /// Показать прежний нельзя: касание и удаление относятся к новому.
  @override
  void didUpdateWidget(Photo old) {
    super.didUpdateWidget(old);
    if (photoTag(old.event) != photoTag(widget.event)) _bytes = _load();
  }

  Future<Uint8List> _load({bool asked = false}) async {
    if (!asked && widget.preview && await _onHold()) throw const _OnHold();
    try {
      return await Photos.load(widget.event, small: widget.preview);
    } catch (e) {
      Logs().w('Фото не открылось', e);
      rethrow;
    }
  }

  /// Человек бережёт интернет: чужое фото ждёт касания.
  Future<bool> _onHold() async =>
      Prefs.instance.photoLoad != 0 &&
      widget.event.hasAttachment &&
      Photos.cached(widget.event, small: true) == null &&
      (Prefs.instance.photoLoad == 2 || await onCellular());

  @override
  Widget build(BuildContext context) {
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
              onPressed: () => setState(() => _bytes = _load(asked: true)),
              icon: Icon(snapshot.error is _OnHold ? Ic.download : Ic.refresh),
              label: Text(
                snapshot.error is _OnHold ? 'Показать' : 'Загрузить ещё раз',
              ),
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
              const Center(child: Icon(Ic.brokenImage, size: 40)),
        );
      },
    );
    if (!widget.preview) return image;
    return Stack(
      fit: StackFit.expand,
      children: [
        image,
        if (widget.event.status == EventStatus.sending)
          Center(child: SendingMark(widget.event)),
      ],
    );
  }
}
