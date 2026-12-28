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

/// Картинка фона для нынешней темы.
Image wallImage(BuildContext context, [int? which]) => Image.asset(
  'assets/walls/${Prefs.walls[which ?? Prefs.instance.wall]}'
  '${Theme.of(context).brightness == Brightness.dark ? '_dark' : ''}.webp',
  fit: BoxFit.cover,
  excludeFromSemantics: true,
  gaplessPlayback: true,
);

/// Фон переписки.
class Wall extends StatelessWidget {
  const Wall({super.key});

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Prefs.instance.picture
        ? wallImage(context)
        : ColoredBox(
            color: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF0B0D14)
                : const Color(0xFFE9EBF6),
          ),
  );
}

/// Тот же фон сверху экрана: он тает книзу и связывает главные разделы с
/// перепиской.
class Dawn extends StatelessWidget {
  final double height;
  const Dawn({super.key, this.height = 340});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: SizedBox(
      height: height,
      width: double.infinity,
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (box) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xD9000000), Color(0x8C000000), Color(0x00000000)],
          stops: [0, .45, 1],
        ).createShader(box),
        child: wallImage(context),
      ),
    ),
  );
}
