import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Перелив своих сообщений. К углу, где стоит время, цвет темнеет: на светлом
/// конце белые время и галочки терялись.
LinearGradient shine(Color base) {
  final hsl = HSLColor.fromColor(base);
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      base,
      hsl
          .withHue((hsl.hue + 5) % 360)
          .withLightness((hsl.lightness - .03).clamp(0, 1))
          .toColor(),
    ],
  );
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
      ? const Color(0xFF1C1C1E)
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
              children: [
                for (final (i, child) in children.indexed) ...[
                  if (i > 0)
                    Divider(
                      height: .7,
                      thickness: .7,
                      indent: 16,
                      color: scheme.outlineVariant,
                    ),
                  child,
                ],
              ],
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
  const GroupRow({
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
      minTileHeight: 52,
      minVerticalPadding: 9,
      contentPadding: const EdgeInsets.only(left: 14, right: 14),
      horizontalTitleGap: 14,
      minLeadingWidth: 30,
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
    width: 30,
    height: 30,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Icon(icon, size: 19, color: Colors.white),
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
  final List<(IconData, String)> tabs;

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
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Expanded(
              child: Glass(
                radius: 32,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      for (final (i, (icon, label)) in tabs.indexed)
                        Expanded(
                          child: _tab(context, scheme, scaler, i, icon, label),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Glass(
              radius: 32,
              child: SizedBox.square(
                dimension: 62,
                child: IconButton(
                  tooltip: 'Найти чат',
                  onPressed: onSearch,
                  color: scheme.onSurface,
                  icon: const Icon(Icons.search_rounded, size: 27),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tab(
    BuildContext context,
    ColorScheme scheme,
    TextScaler scaler,
    int i,
    IconData icon,
    String label,
  ) {
    final color = i == index ? chosenInk(scheme) : scheme.onSurface;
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
                    textScaler: scaler,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -.1,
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
