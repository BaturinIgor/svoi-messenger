import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../prefs.dart';
import 'icons.dart';

/// Главный цвет: индиго из фона «Шёлк». Белый текст на нём читается.
const cobalt = Color(0xFF4C5BEA);
const peach = Color(0xFFFFB995);
const ink = Color(0xFF0B0D12);
const coral = Color(0xFFFF3B30);
const mint = Color(0xFF1E9E6A);
const callNight = Color(0xFF0B1130);

/// Один шрифт на всё приложение, в нём есть казахские буквы.
const displayFont = 'Inter';

/// Заголовок экрана или формы.
const headline = TextStyle(
  fontFamily: displayFont,
  fontSize: 22,
  height: 1.2,
  fontWeight: FontWeight.w700,
  letterSpacing: -.5,
);

/// Имя человека или чата крупно.
TextStyle nameHeadline(String name) => const TextStyle(
  fontFamily: 'Inter',
  fontSize: 22,
  height: 1.2,
  fontWeight: FontWeight.w700,
  letterSpacing: -.2,
);

/// Часы, счётчики и длительности: цифры одной ширины не прыгают.
const steadyDigits = [FontFeature.tabularFigures()];

/// Стандартная разрядка рассчитана на Roboto. В Inter буквы и так стоят
/// просторно, поэтому строки чуть собраны.
const _tight = TextStyle(letterSpacing: -.2);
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
        primary: dark ? const Color(0xFF9AA6FF) : cobalt,
        onPrimary: dark ? Colors.black : Colors.white,
        error: dark ? const Color(0xFFFF6961) : const Color(0xFFD02B2B),
        surface: dark ? const Color(0xFF0A0B12) : Colors.white,
        onSurface: dark ? Colors.white : const Color(0xFF12131C),
        onSurfaceVariant: dark
            ? const Color(0xFF9A9AA1)
            : const Color(0xFF6C6C72),
        outlineVariant: dark
            ? const Color(0xFF242735)
            : const Color(0xFFDCDCE0),
        surfaceContainerHighest: dark
            ? const Color(0xFF262938)
            : const Color(0xFFE9E9EE),
      );
  final page = dark ? const Color(0xFF0A0B12) : const Color(0xFFF4F4FA);
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Inter',
    fontFamilyFallback: Prefs.instance.emojiFont,
    textTheme: _text,
    scaffoldBackgroundColor: page,
    // На iPhone ряби нет: там касание просто подсвечивает строку.
    splashFactory: defaultTargetPlatform == TargetPlatform.iOS
        ? NoSplash.splashFactory
        : InkSparkle.splashFactory,
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => const Icon(Ic.back, size: 22),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: page,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: true,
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
        backgroundColor: cobalt,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(56),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF181A24) : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      // Подпись заполненного поля остаётся внутри: на краю она разрезалась
      // бы белым полем и серым фоном.
      border: UnderlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
      focusedBorder: _InsideBorder(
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
      backgroundColor: dark ? const Color(0xFF181A24) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
    ),
    dialogTheme: DialogThemeData(
      // Не цвет поля ввода: иначе поле в окне не видно.
      backgroundColor: dark ? const Color(0xFF262938) : const Color(0xFFF2F2F7),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 20,
        height: 1.25,
        fontWeight: FontWeight.w700,
        letterSpacing: -.2,
        color: scheme.onSurface,
      ),
      contentTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 16,
        height: 1.4,
        color: scheme.onSurfaceVariant,
      ),
    ),
    // Переключатель без чёрной обводки, бегунок одного размера.
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? cobalt
            : dark
            ? const Color(0xFF3A3D4E)
            : const Color(0xFFD4D5E0),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      thumbIcon: const WidgetStatePropertyAll(
        Icon(Ic.check, color: Colors.transparent),
      ),
    ),
    listTileTheme: ListTileThemeData(
      minVerticalPadding: 12,
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 17,
        fontWeight: FontWeight.w500,
        color: scheme.onSurface,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 14,
        color: scheme.onSurfaceVariant,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: dark ? const Color(0xFF181A24) : Colors.white,
      selectedColor: cobalt,
      side: BorderSide(
        color: dark ? const Color(0xFF3A3A3D) : const Color(0xFFD5D5DA),
      ),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      labelStyle: TextStyle(
        fontFamily: 'Inter',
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
      backgroundColor: dark ? const Color(0xFF3A3A3D) : const Color(0xF21C1C1E),
      contentTextStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 15,
        height: 1.35,
        color: Colors.white,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    ),
    extensions: [
      ChatColors(
        mine: Prefs.instance.bubbleColor,
        onMine: Colors.white,
        theirs: dark ? const Color(0xFF2A2E40) : Colors.white,
        glass: dark ? const Color(0xB8242736) : const Color(0xC7FFFFFF),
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
              ? const [Color(0xFF14386F), Color(0xFF2A1E66)]
              : const [Color(0xFF2A8CFF), Color(0xFF5B62E8)],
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

/// Стеклянная кнопка или панель поверх содержимого: размытие, светлый край
/// и мягкая тень.
class Glass extends StatelessWidget {
  final Widget child;
  final double radius;

  /// Своя заливка, например белёсая на цветной шапке.
  final Color? color;
  final bool shadow;
  const Glass({
    super.key,
    required this.child,
    this.radius = 28,
    this.color,
    this.shadow = true,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: [
          if (shadow)
            BoxShadow(
              color: dark ? const Color(0x66000000) : const Color(0x1F141E3C),
              blurRadius: 22,
              offset: const Offset(0, 5),
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Material(
            color: color ?? ChatColors.of(context).glass,
            shape: RoundedRectangleBorder(
              borderRadius: shape,
              side: BorderSide(
                color: dark ? const Color(0x1FFFFFFF) : const Color(0x12000000),
                width: .7,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Рамка вокруг поля, при которой подпись остаётся внутри.
class _InsideBorder extends OutlineInputBorder {
  const _InsideBorder({super.borderRadius, super.borderSide});

  @override
  bool get isOutline => false;

  @override
  _InsideBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) => _InsideBorder(
    borderRadius: borderRadius ?? this.borderRadius,
    borderSide: borderSide ?? this.borderSide,
  );

  /// Библиотека рисует рамку по середине линии, и между ней и белым полем
  /// остаётся щель. Здесь она целиком лежит внутри поля.
  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) {
    final wide = borderSide.width;
    canvas.drawRRect(
      borderRadius.toRRect(rect).deflate(wide / 2),
      borderSide.toPaint(),
    );
  }
}

/// Выбранное на голубой подложке: обычный синий на ней бледнее соседей.
Color chosenInk(ColorScheme scheme) => scheme.brightness == Brightness.dark
    ? scheme.primary
    : const Color(0xFF3D4AD6);
