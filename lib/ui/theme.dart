import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../prefs.dart';

const cobalt = Color(0xFF2B4BF2);
const peach = Color(0xFFFFB995);
const ink = Color(0xFF0E1433);
const coral = Color(0xFFE5484D);
const mint = Color(0xFF1E9E6A);
const callNight = Color(0xFF0B1130);

/// Шрифт заголовков: широкий и округлый, только для коротких крупных строк.
/// Весь остальной текст набран «Голосом»: он спокойнее и легче читается.
const displayFont = 'Unbounded';

/// Заголовок экрана или формы.
const headline = TextStyle(
  fontFamily: displayFont,
  fontSize: 22,
  height: 1.2,
  fontWeight: FontWeight.w700,
  letterSpacing: -.4,
  fontFamilyFallback: ['Golos'],
);

/// Имя человека или чата крупно: всегда жирным «Голосом». В Unbounded нет
/// казахских букв (Ә, Ғ, Қ, Ң, Ө, Ұ, Ү, Һ), а два разных шрифта для имён
/// родных на одном экране выглядят ошибкой. Unbounded остаётся заголовкам
/// экранов и слову «Свои».
TextStyle nameHeadline(String name) => const TextStyle(
  fontFamily: 'Golos',
  fontSize: 22,
  height: 1.2,
  fontWeight: FontWeight.w700,
  letterSpacing: -.2,
);

/// Часы, счётчики и длительности: цифры одной ширины не прыгают.
const steadyDigits = [FontFeature.tabularFigures()];

/// Стандартная разрядка рассчитана на латиницу в Roboto. Кириллице в
/// «Голосе» она вредит: слова рассыпаются на буквы.
const _tight = TextStyle(letterSpacing: 0);
const _text = TextTheme(
  displayLarge: _tight,
  displayMedium: _tight,
  displaySmall: _tight,
  headlineLarge: _tight,
  headlineMedium: _tight,
  headlineSmall: _tight,
  titleLarge: _tight,
  titleMedium: _tight,
  titleSmall: _tight,
  bodyLarge: _tight,
  bodyMedium: _tight,
  bodySmall: _tight,
  labelLarge: _tight,
  labelMedium: _tight,
  labelSmall: _tight,
);

/// Цвета, которых нет в стандартной схеме: пузыри сообщений.
@immutable
class ChatColors extends ThemeExtension<ChatColors> {
  final Color mine;
  final Color onMine;
  final Color theirs;
  final Color glass;
  const ChatColors({
    required this.mine,
    required this.onMine,
    required this.theirs,
    required this.glass,
  });

  static ChatColors of(BuildContext context) =>
      Theme.of(context).extension<ChatColors>()!;

  @override
  ChatColors copyWith() => this;

  @override
  ChatColors lerp(ChatColors? other, double t) => t < .5 ? this : other ?? this;
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: cobalt, brightness: brightness)
      .copyWith(
        primary: dark ? const Color(0xFFA9B8FF) : cobalt,
        onPrimary: dark ? const Color(0xFF0B1440) : Colors.white,
        error: dark ? const Color(0xFFFF9A86) : const Color(0xFFC22F35),
        surface: dark ? const Color(0xFF0E1329) : Colors.white,
        onSurface: dark ? const Color(0xFFF0F2FF) : ink,
        onSurfaceVariant: dark
            ? const Color(0xFFA6AECF)
            : const Color(0xFF5A6285),
        outlineVariant: dark
            ? const Color(0xFF262E52)
            : const Color(0xFFE3E6F5),
      );
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Golos',
    textTheme: _text,
    // Тот же холодный свет, что на главных экранах, только ровный.
    scaffoldBackgroundColor: dark
        ? const Color(0xFF0D1230)
        : const Color(0xFFF1F3FD),
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF0D1230) : const Color(0xFFF1F3FD),
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: headline.copyWith(
        fontSize: 18,
        letterSpacing: -.3,
        color: scheme.onSurface,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: dark ? const Color(0xFF3F5CFF) : cobalt,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(56),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: 'Golos',
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        textStyle: const TextStyle(
          fontFamily: 'Golos',
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF1B2244) : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      // Подсказки под полями того же размера, что остальной мелкий текст.
      helperStyle: TextStyle(
        fontSize: 13,
        height: 1.3,
        color: scheme.onSurfaceVariant,
      ),
      errorStyle: TextStyle(fontSize: 13, height: 1.3, color: scheme.error),
      helperMaxLines: 3,
      errorMaxLines: 3,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? const Color(0xFF161D3D) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? const Color(0xFF161D3D) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      titleTextStyle: TextStyle(
        fontFamily: 'Golos',
        fontSize: 20,
        height: 1.25,
        fontWeight: FontWeight.w700,
        letterSpacing: -.2,
        color: scheme.onSurface,
      ),
      contentTextStyle: TextStyle(
        fontFamily: 'Golos',
        fontSize: 16,
        height: 1.4,
        color: scheme.onSurfaceVariant,
      ),
    ),
    listTileTheme: ListTileThemeData(
      minVerticalPadding: 12,
      titleTextStyle: TextStyle(
        fontFamily: 'Golos',
        fontSize: 17,
        fontWeight: FontWeight.w500,
        color: scheme.onSurface,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: 'Golos',
        fontSize: 14,
        color: scheme.onSurfaceVariant,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: dark ? const Color(0xFF1B2244) : Colors.white,
      selectedColor: dark ? const Color(0xFF3F5CFF) : cobalt,
      side: BorderSide(
        color: dark ? const Color(0xFF3A447A) : const Color(0xFFC9CEE6),
      ),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      labelStyle: TextStyle(
        fontFamily: 'Golos',
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.white
              : scheme.onSurface,
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF2B3668) : const Color(0xFF10163A),
      contentTextStyle: const TextStyle(
        fontFamily: 'Golos',
        fontSize: 15,
        height: 1.35,
        color: Colors.white,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    ),
    extensions: [
      ChatColors(
        mine: dark
            ? Prefs.bubblesDark[Prefs.instance.bubble]
            : Prefs.instance.bubbleColor,
        onMine: Colors.white,
        theirs: dark ? const Color(0xFF2B3668) : Colors.white,
        glass: dark ? const Color(0xD9161D3D) : const Color(0xE0FFFFFF),
      ),
    ],
  );
}

/// Кобальтовое поле с тёплым светом: шапка главных экранов.
class SkyField extends StatelessWidget {
  final Widget child;

  /// Откуда идёт тёплый свет. Он не должен прятаться под соседним листом.
  final Alignment light;
  const SkyField({
    super.key,
    required this.child,
    this.light = const Alignment(1.1, 1.1),
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF1B2FAE), Color(0xFF14206E)]
              : const [Color(0xFF3553FF), Color(0xFF6A4FE6)],
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: light,
            radius: 1.1,
            colors: [
              peach.withValues(alpha: dark ? .26 : .4),
              peach.withValues(alpha: 0),
            ],
          ),
        ),
        child: child,
      ),
    );
  }
}

/// Полупрозрачная плавающая панель поверх переписки.
class Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  const Glass({super.key, required this.child, this.radius = 28});

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
      child: Material(color: ChatColors.of(context).glass, child: child),
    ),
  );
}
