import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Светлое поле главных экранов: холодный свет сверху, тёплый снизу.
/// На нём лежат стеклянные панели.
class Glow extends StatelessWidget {
  final Widget child;
  const Glow({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, .55, 1],
          colors: dark
              ? const [Color(0xFF111A4A), Color(0xFF0B1030), Color(0xFF1A1532)]
              : const [Color(0xFFE4EAFF), Color(0xFFF4F3FC), Color(0xFFFDEFE6)],
        ),
      ),
      child: child,
    );
  }
}

/// Стеклянная панель: размывает то, что под ней, и светится по краю.
class Pane extends StatelessWidget {
  final Widget child;
  final BorderRadius radius;
  final EdgeInsetsGeometry padding;

  /// Плотность заливки. Под текстом стекло плотнее, под значками легче.
  final double strength;
  final bool shadow;
  const Pane({
    super.key,
    required this.child,
    this.radius = const BorderRadius.all(Radius.circular(28)),
    this.padding = EdgeInsets.zero,
    this.strength = .72,
    this.shadow = true,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fill = dark ? const Color(0xFF1A2250) : Colors.white;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: (dark ? Colors.black : const Color(0xFF1B2A7A))
                      .withValues(alpha: dark ? .35 : .10),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              color: fill.withValues(alpha: strength),
              border: Border.all(
                color: Colors.white.withValues(alpha: dark ? .10 : .85),
              ),
            ),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Перелив главных кнопок и своих сообщений. К углу, где стоит время, цвет
/// темнеет: на светлом конце белые время и галочки терялись.
LinearGradient shine(Color base) {
  final hsl = HSLColor.fromColor(base);
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      base,
      hsl
          .withHue((hsl.hue + 14) % 360)
          .withLightness((hsl.lightness - .06).clamp(0, 1))
          .toColor(),
    ],
  );
}

/// Нижняя парящая панель разделов.
class GlassTabs extends StatelessWidget {
  final int index;
  final ValueChanged<int> onChanged;
  final List<(IconData, String)> tabs;

  /// Сколько непрочитанного под значком раздела.
  final List<int> badges;
  const GlassTabs({
    super.key,
    required this.index,
    required this.onChanged,
    required this.tabs,
    required this.badges,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    return Pane(
      radius: BorderRadius.circular(36),
      padding: const EdgeInsets.all(6),
      strength: .78,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, (icon, label)) in tabs.indexed)
            Semantics(
              button: true,
              selected: i == index,
              label: label,
              excludeSemantics: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(30),
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  constraints: const BoxConstraints(
                    minWidth: 92,
                    minHeight: 56,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(30),
                    color: i == index
                        ? scheme.primary.withValues(alpha: .14)
                        : Colors.transparent,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Badge(
                        isLabelVisible: badges[i] > 0,
                        backgroundColor: coral,
                        label: Text('${badges[i]}'),
                        child: Icon(
                          icon,
                          size: 26,
                          color: i == index
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        label,
                        textScaler: scaler,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: i == index
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
