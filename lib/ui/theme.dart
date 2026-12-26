import 'package:material_ui/material_ui.dart';

const pine = Color(0xFF17604A);
const coral = Color(0xFFD5533D);
const callNight = Color(0xFF10231D);

/// Цвета, которых нет в стандартной схеме: пузыри сообщений.
@immutable
class ChatColors extends ThemeExtension<ChatColors> {
  final Color mine;
  final Color theirs;
  final Color wall;
  const ChatColors({
    required this.mine,
    required this.theirs,
    required this.wall,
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
  final scheme = ColorScheme.fromSeed(
    seedColor: pine,
    brightness: brightness,
  ).copyWith(
    primary: dark ? const Color(0xFF7CCFB0) : pine,
    onPrimary: dark ? const Color(0xFF06281D) : Colors.white,
    error: dark ? const Color(0xFFFF9A86) : const Color(0xFFB53A25),
    surface: dark ? const Color(0xFF121816) : Colors.white,
    onSurface: dark ? const Color(0xFFE7EEEA) : const Color(0xFF15211C),
    onSurfaceVariant: dark ? const Color(0xFFA3B2AB) : const Color(0xFF56665F),
    outlineVariant: dark ? const Color(0xFF2A3531) : const Color(0xFFDDE5E1),
  );
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Golos',
    scaffoldBackgroundColor: scheme.surface,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: 'Golos',
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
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
      fillColor: dark ? const Color(0xFF1C2522) : const Color(0xFFF0F4F2),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
    ),
    extensions: [
      ChatColors(
        mine: dark ? const Color(0xFF1F4A3B) : const Color(0xFFCFEBDD),
        theirs: dark ? const Color(0xFF222C28) : Colors.white,
        wall: dark ? const Color(0xFF0C110F) : const Color(0xFFEAF0ED),
      ),
    ],
  );
}
