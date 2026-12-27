import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../photos.dart';
import 'widgets.dart';

/// Выбор фото и нужной области. Возвращает готовый квадрат или null.
Future<Uint8List?> pickFace(BuildContext context) async {
  final navigator = Navigator.of(context);
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 2048,
    maxHeight: 2048,
    imageQuality: 92,
  );
  if (picked == null) return null;
  final image = await Photos.decode(await picked.readAsBytes());
  final face = await navigator.push<Uint8List>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => CropPage(image)),
  );
  image.dispose();
  return face;
}

/// Фото двигают и увеличивают пальцами под круглым окном.
class CropPage extends StatefulWidget {
  final ui.Image image;
  const CropPage(this.image, {super.key});

  @override
  State<CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<CropPage> {
  static const _result = 640.0;
  final _view = TransformationController();
  double _side = 0;
  bool _busy = false;

  /// Во сколько раз фото уменьшено на экране, когда заполняет окно.
  double get _fit => _side / min(widget.image.width, widget.image.height);

  void _center(double side) {
    if (side == _side) return;
    _side = side;
    _view.value = Matrix4.translationValues(
      (side - widget.image.width * _fit) / 2,
      // Лицо на портретном снимке обычно выше середины.
      (side - widget.image.height * _fit) / 3,
      0,
    );
  }

  Future<void> _done() async {
    setState(() => _busy = true);
    try {
      final corner = _view.toScene(Offset.zero) / _fit;
      final size = _side / _view.value.getMaxScaleOnAxis() / _fit;
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(
        widget.image,
        corner & Size.square(size),
        const Rect.fromLTWH(0, 0, _result, _result),
        Paint()..filterQuality = FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      final face = await picture.toImage(_result.toInt(), _result.toInt());
      picture.dispose();
      final bytes = await Photos.jpeg(face);
      face.dispose();
      if (mounted) Navigator.pop(context, bytes);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      showMessage(context, 'Не получилось обрезать фото');
    }
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: const Text('Фото профиля', style: TextStyle(color: Colors.white)),
    ),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final side = min(box.maxWidth, box.maxHeight);
                _center(side);
                return Center(
                  child: SizedBox.square(
                    dimension: side,
                    child: Stack(
                      children: [
                        InteractiveViewer(
                          transformationController: _view,
                          constrained: false,
                          minScale: 1,
                          maxScale: 6,
                          child: SizedBox(
                            width: widget.image.width * _fit,
                            height: widget.image.height * _fit,
                            child: RawImage(
                              image: widget.image,
                              fit: BoxFit.fill,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                        const Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(painter: _Window()),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 16, 24, 16),
            child: Text(
              'Двигайте фото и увеличивайте двумя пальцами',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: Colors.white70),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: BusyButton(
              label: 'Готово',
              busy: _busy,
              onPressed: () => unawaited(_done()),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Window extends CustomPainter {
  const _Window();

  @override
  void paint(Canvas canvas, Size size) {
    final circle = (Offset.zero & size).deflate(2);
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addOval(circle),
        Paint()..color = const Color(0xA6000000),
      )
      ..drawOval(
        circle,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white,
      );
  }

  @override
  bool shouldRepaint(_Window old) => false;
}
