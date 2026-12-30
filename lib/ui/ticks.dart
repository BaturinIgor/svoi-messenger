import 'package:material_ui/material_ui.dart';

/// ПРОБА: вид галочек на цветном пузыре берётся из адреса.
final tickCut = int.tryParse(Uri.base.queryParameters['tick'] ?? '') ?? 0;

enum Fate {
  sent('Отправлено'),
  reached('Дошло до телефона'),
  read('Прочитано');

  final String words;
  const Fate(this.words);
}

/// Галочки как в WhatsApp: одна серая, две серые, две синие.
class Ticks extends StatelessWidget {
  final Fate fate;
  final Color grey;
  final Color blue;
  final double size;
  const Ticks(
    this.fate, {
    super.key,
    required this.grey,
    required this.blue,
    this.size = 12,
  });

  /// Синий для обычного фона: в тёмной теме светлее.
  static Color blueOn(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFF53BDEB)
      : const Color(0xFF0A84E8);

  @override
  Widget build(BuildContext context) => Semantics(
    label: fate.words,
    child: CustomPaint(
      size: Size(fate == Fate.sent ? size * 1.08 : size * 1.5, size),
      painter: _TicksPainter(
        two: fate != Fate.sent,
        color: fate == Fate.read ? blue : grey,
      ),
    ),
  );
}

class _TicksPainter extends CustomPainter {
  final bool two;
  final Color color;
  const _TicksPainter({required this.two, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.height;
    final brush = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = u * .145
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      Path()
        ..moveTo(u * .09, u * .56)
        ..lineTo(u * .36, u * .83)
        ..lineTo(u * .98, u * .18),
      brush,
    );
    if (!two) return;
    // У второй галочки короткое плечо спрятано за первой.
    canvas.drawPath(
      Path()
        ..moveTo(u * .69, u * .74)
        ..lineTo(u * .78, u * .83)
        ..lineTo(u * 1.40, u * .18),
      brush,
    );
  }

  @override
  bool shouldRepaint(_TicksPainter old) => old.two != two || old.color != color;
}
