import 'package:material_ui/material_ui.dart';

import '../prefs.dart';
import 'theme.dart';
import 'icons.dart';

/// Перелив своих сообщений. К углу, где стоит время, цвет темнеет: на светлом
/// конце белые время и галочки терялись.
LinearGradient shine(Color base) => LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: _flow(base),
);

List<Color> _flow(Color base) {
  final i = Prefs.bubbles.indexOf(base);
  return i < 0 ? [base, base] : Prefs.flows[i];
}

/// Свои сообщения окрашены одним переливом на весь экран: при прокрутке
/// пузырь проплывает сквозь него и меняет оттенок.
class Tide extends StatelessWidget {
  final Color base;
  final Widget child;
  const Tide({super.key, required this.base, required this.child});

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _TidePainter(
      context,
      _flow(base),
      MediaQuery.sizeOf(context),
      Scrollable.maybeOf(context)?.position,
    ),
    child: child,
  );
}

class _TidePainter extends CustomPainter {
  final BuildContext context;
  final List<Color> colors;
  final Size screen;
  final ScrollPosition? scroll;
  _TidePainter(this.context, this.colors, this.screen, this.scroll)
    : super(repaint: scroll);

  @override
  void paint(Canvas canvas, Size size) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return;
    final at = box.localToGlobal(Offset.zero);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ).createShader(Offset(0, -at.dy) & screen),
    );
  }

  @override
  bool shouldRepaint(_TidePainter old) =>
      old.colors != colors || old.screen != screen || old.scroll != scroll;
}

/// Скруглённая карточка с несколькими строками: настройки, карточка человека.
class Panel extends StatelessWidget {
  final List<Widget> children;
  final String? title;
  final String? note;
  final EdgeInsets margin;
  const Panel({
    super.key,
    required this.children,
    this.title,
    this.note,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 18),
  });

  static Color fill(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF181A24)
      : Colors.white;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final small = TextStyle(
      fontSize: 14,
      height: 1.35,
      color: scheme.onSurfaceVariant,
    );
    return Padding(
      padding: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 7),
              child: Text(title!, style: small),
            ),
          Material(
            color: fill(context),
            borderRadius: BorderRadius.circular(26),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [...children],
            ),
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 7, 16, 0),
              child: Text(note!, style: small),
            ),
        ],
      ),
    );
  }
}

/// Строка карточки: цветной значок, название и текущее значение справа.
class GroupRow extends StatelessWidget {
  final IconData? icon;
  final Color color;
  final String title;
  final String? subtitle;

  /// Что выбрано сейчас: «тёмная», «замок стоит».
  final String? value;
  final Color? ink;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Для строк с выбором: диктор говорит, что выбрано.
  final bool? selected;
  const GroupRow({
    this.selected,
    super.key,
    this.icon,
    this.color = cobalt,
    required this.title,
    this.subtitle,
    this.value,
    this.ink,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Крупному тексту рядом со значением тесно: оно встаёт под названием.
    final big = MediaQuery.textScalerOf(context).scale(10) > 13;
    final under = subtitle ?? (big ? value : null);
    return ListTile(
      selected: selected ?? false,
      minTileHeight: 58,
      minVerticalPadding: 9,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      horizontalTitleGap: 14,
      minLeadingWidth: 36,
      leading: icon == null ? null : RowIcon(icon!, color),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w400,
          letterSpacing: -.2,
          color: ink ?? scheme.onSurface,
        ),
      ),
      subtitle: under == null ? null : Text(under),
      trailing:
          trailing ??
          (value == null || big
              ? null
              : Text(
                  value!,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w400,
                    color: scheme.onSurfaceVariant,
                  ),
                )),
      onTap: onTap,
    );
  }
}

class RowIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  const RowIcon(this.icon, this.color, {super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: color.withValues(
        alpha: Theme.of(context).brightness == Brightness.dark ? .24 : .13,
      ),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Icon(
      icon,
      size: 21,
      color: Theme.of(context).brightness == Brightness.dark
          ? Color.lerp(color, Colors.white, .45)
          : color,
    ),
  );
}

/// Круглая стеклянная кнопка со значком.
class GlassButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color? color;
  final Color? ink;
  final double iconSize;
  const GlassButton(
    this.icon, {
    super.key,
    required this.tooltip,
    required this.onTap,
    this.color,
    this.ink,
    this.iconSize = 25,
  });

  @override
  Widget build(BuildContext context) => Glass(
    radius: 24,
    color: color,
    shadow: color == null,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      color: ink ?? Theme.of(context).colorScheme.onSurface,
      icon: Icon(icon, size: iconSize),
    ),
  );
}

/// Стеклянная кнопка со словом: «Изм.», «Готово».
class GlassWord extends StatelessWidget {
  final String text;
  final VoidCallback onTap;
  final Color? color;
  final Color? ink;
  const GlassWord(
    this.text, {
    super.key,
    required this.onTap,
    this.color,
    this.ink,
  });

  @override
  Widget build(BuildContext context) => Glass(
    radius: 24,
    color: color,
    shadow: color == null,
    child: InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: onTap,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 17),
        child: Center(
          widthFactor: 1,
          child: Text(
            text,
            maxLines: 1,
            textScaler: MediaQuery.textScalerOf(context)
                .clamp(maxScaleFactor: 1.25),
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w500,
              color: ink ?? Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Нижняя парящая панель разделов и круглая кнопка поиска рядом.
class GlassTabs extends StatelessWidget {
  final int index;
  final ValueChanged<int> onChanged;

  /// Раздел: значок линией, он же залитый для открытого раздела, подпись.
  final List<(IconData, IconData, String)> tabs;

  /// Сколько непрочитанного под значком раздела.
  final List<int> badges;
  final VoidCallback onSearch;
  const GlassTabs({
    super.key,
    required this.index,
    required this.onChanged,
    required this.tabs,
    required this.badges,
    required this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Expanded(
              child: Glass(
                radius: 32,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final size = _labelSize(
                        context,
                        scaler,
                        box.maxWidth / tabs.length - 6,
                      );
                      return Row(
                        children: [
                          for (final (i, (line, full, label)) in tabs.indexed)
                            Expanded(
                              child: _tab(
                                scheme,
                                size,
                                i,
                                i == index ? full : line,
                                label,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Glass(
              radius: 32,
              child: SizedBox.square(
                dimension: 62,
                child: IconButton(
                  tooltip: 'Найти чат',
                  onPressed: onSearch,
                  color: scheme.onSurface,
                  icon: const Icon(Ic.search, size: 27),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Подписи одного размера: ужиматься должны все вместе, а не самая длинная.
  double _labelSize(BuildContext context, TextScaler scaler, double room) {
    final size = scaler.scale(11);
    var widest = 0.0;
    for (final (_, _, label) in tabs) {
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: DefaultTextStyle.of(context).style.merge(_label(size)),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    return widest > room ? size * room / widest : size;
  }

  static TextStyle _label(double size) => TextStyle(
    fontSize: size,
    fontWeight: FontWeight.w600,
    letterSpacing: -.1,
  );

  Widget _tab(
    ColorScheme scheme,
    double size,
    int i,
    IconData icon,
    String label,
  ) {
    final color = i == index
        ? chosenInk(scheme)
        : scheme.onSurface.withValues(alpha: .72);
    return Semantics(
      button: true,
      selected: i == index,
      label: label,
      excludeSemantics: true,
      onTap: () => onChanged(i),
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: () => onChanged(i),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: 54,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            color: i == index
                ? scheme.primary.withValues(alpha: .14)
                : scheme.primary.withValues(alpha: 0),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                isLabelVisible: badges[i] > 0,
                backgroundColor: coral,
                textColor: Colors.white,
                label: Text('${badges[i]}'),
                child: Icon(icon, size: 25, color: color),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    textScaler: TextScaler.noScaling,
                    style: _label(size).copyWith(
                      fontWeight: i == index ? null : FontWeight.w500,
                      color: color,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Круглая кнопка действия в строке: значок на бледной подложке.
class SoftButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const SoftButton(
    this.icon, {
    super.key,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      icon: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: scheme.primary.withValues(
            alpha: scheme.brightness == Brightness.dark ? .22 : .1,
          ),
        ),
        child: SizedBox.square(
          dimension: 40,
          child: Icon(icon, size: 21, color: chosenInk(scheme)),
        ),
      ),
    );
  }
}
