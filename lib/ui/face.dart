import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../session.dart';
import 'icons.dart';
import 'widgets.dart';

/// Фото профиля или группы на весь экран.
void openFace(
  BuildContext context, {
  required String name,
  required Uri photo,
  VoidCallback? onChange,
}) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    opaque: false,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, _, _) =>
        FacePage(name: name, photo: photo, onChange: onChange),
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  ),
);

/// Закрывается движением вверх или вниз, увеличивается двумя пальцами или
/// двойным касанием, как снимок из чата.
class FacePage extends StatefulWidget {
  final String name;
  final Uri photo;

  /// Сменить фото: только своё или фото группы, где это разрешено.
  final VoidCallback? onChange;
  const FacePage({
    super.key,
    required this.name,
    required this.photo,
    this.onChange,
  });

  @override
  State<FacePage> createState() => _FacePageState();
}

class _FacePageState extends State<FacePage> {
  final _view = TransformationController();
  late final Future<Uint8List?> _small = loadAvatar(widget.photo);
  late Future<Uint8List> _full = _load();
  TapDownDetails? _tap;
  double _shift = 0;
  bool _dragging = false;
  bool _zoomed = false;

  Future<Uint8List> _load() async {
    final file = await Session.instance.client.getContent(
      widget.photo.host,
      widget.photo.pathSegments.first,
    );
    return file.data;
  }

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
    if (_shift.abs() > 110 || fast) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _dragging = false;
      _shift = 0;
    });
  }

  Widget _picture() => LayoutBuilder(
    builder: (context, box) {
      final side = min(min(box.maxWidth, box.maxHeight), 720.0);
      Widget image(Uint8List bytes) => Image.memory(
        bytes,
        width: side,
        height: side,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
      return Center(
        child: SizedBox.square(
          dimension: side,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Пока едет большое фото, видно маленькое из списка чатов.
              FutureBuilder(
                future: _small,
                builder: (context, small) => small.data == null
                    ? const SizedBox.shrink()
                    : image(small.data!),
              ),
              FutureBuilder(
                future: _full,
                builder: (context, full) {
                  if (full.data case final bytes?) return image(bytes);
                  if (full.hasError &&
                      full.connectionState == ConnectionState.done) {
                    return Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: FilledButton.tonal(
                          onPressed: () => setState(() => _full = _load()),
                          child: const Text('Не загрузилось. Повторить'),
                        ),
                      ),
                    );
                  }
                  return const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  );
                },
              ),
            ],
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final away = (_shift.abs() / 320).clamp(0.0, 1.0);
    final change = widget.onChange;
    return AnnotatedRegion(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black.withValues(alpha: 1 - away * .8),
        body: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              image: true,
              label: 'Фото: ${widget.name}',
              child: GestureDetector(
                onDoubleTapDown: (details) => _tap = details,
                onDoubleTap: _zoom,
                child: AnimatedContainer(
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
                    child: _picture(),
                  ),
                ),
              ),
            ),
            if (!_dragging)
              Align(
                alignment: Alignment.topCenter,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 16, 0),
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
                          child: Text(
                            widget.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (change != null && !_dragging && !_zoomed)
              Align(
                alignment: Alignment.bottomCenter,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: const Color(0x33FFFFFF),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 13,
                        ),
                      ),
                      onPressed: () {
                        Navigator.pop(context);
                        change();
                      },
                      icon: const Icon(Ic.camera),
                      label: const Text('Сменить фото'),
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
