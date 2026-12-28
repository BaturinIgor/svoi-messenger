import 'package:material_ui/material_ui.dart';

import '../prefs.dart';

/// Два дома и свет между ними: приветствие и экран блокировки.
class HomesScene extends StatelessWidget {
  const HomesScene({super.key});

  @override
  Widget build(BuildContext context) => const Image(
    image: AssetImage('assets/images/welcome.webp'),
    fit: BoxFit.cover,
    alignment: Alignment.bottomCenter,
    excludeFromSemantics: true,
    gaplessPlayback: true,
  );
}

/// Фон переписки: мягкий перелив с узором из домиков, лапок и чашек. В тёмной
/// теме светится сам узор, а поле почти чёрное.
class Wall extends StatelessWidget {
  const Wall({super.key});

  static const _doodle = Image(
    image: ExactAssetImage('assets/images/doodle.webp', scale: 3),
    repeat: ImageRepeat.repeat,
    fit: BoxFit.none,
    alignment: Alignment.topLeft,
    excludeFromSemantics: true,
    gaplessPlayback: true,
  );

  static Widget _light(Alignment at, Color color) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: RadialGradient(
        center: at,
        radius: 1.15,
        colors: [color, color.withValues(alpha: 0)],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (!Prefs.instance.picture) {
      return ColoredBox(
        color: dark ? const Color(0xFF0B0D14) : const Color(0xFFDCE6F8),
      );
    }
    return RepaintBoundary(
      child: dark
          ? Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Color(0xFF0B0D14)),
                Opacity(
                  opacity: .42,
                  child: ShaderMask(
                    blendMode: BlendMode.srcIn,
                    shaderCallback: (box) => const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xFF4C7DFF),
                        Color(0xFF8A5CFF),
                        Color(0xFFFF7A6B),
                      ],
                    ).createShader(box),
                    child: _doodle,
                  ),
                ),
              ],
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Color(0xFFCFDDF8)),
                _light(const Alignment(-.7, -.8), const Color(0xFFBFD9FF)),
                _light(const Alignment(.8, -.5), const Color(0xFFC9C2FF)),
                _light(const Alignment(.6, .8), const Color(0xFFFFD3C2)),
                _light(const Alignment(-.8, .7), const Color(0xFFB9ECE6)),
                const Opacity(opacity: .13, child: _doodle),
              ],
            ),
    );
  }
}
