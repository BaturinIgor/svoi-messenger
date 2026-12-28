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

/// Фон переписки: рассвет днём, ночь в тёмной теме.
class Wall extends StatelessWidget {
  const Wall({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (!Prefs.instance.picture) {
      return ColoredBox(
        color: dark ? const Color(0xFF0A0F22) : const Color(0xFFE9ECFA),
      );
    }
    final picture = Image.asset(
      'assets/images/wall-${dark ? 'dark' : 'light'}.webp',
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      gaplessPlayback: true,
    );
    if (!dark) return picture;
    // Ночная картинка местами светлее чужого пузыря: без затемнения его край
    // растворялся в фоне.
    return Stack(
      fit: StackFit.expand,
      children: [
        picture,
        const ColoredBox(color: Color(0xB30A0F22)),
      ],
    );
  }
}
