import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../prefs.dart';
import 'theme.dart';

/// Реакции под сообщением. Время стоит в той же строке справа: своя строка
/// под него оставляла в пузыре пустое место.
class ReactionRow extends StatelessWidget {
  final Map<String, String> reactions;
  final String me;
  final bool light;
  final ValueChanged<String> onReact;
  final bool inset;
  final VoidCallback onWho;
  final Widget? meta;

  /// Реакция, которую человек только что поставил сам: её плашка
  /// «выпрыгивает», остальные при прокрутке ленты стоят спокойно.
  static (String, DateTime)? justPut;
  const ReactionRow({
    super.key,
    required this.inset,
    required this.onWho,
    required this.reactions,
    required this.me,
    required this.light,
    required this.onReact,
    this.meta,
  });

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final emoji in reactions.values) {
      counts[emoji] = (counts[emoji] ?? 0) + 1;
    }
    final base = light ? Colors.white : Theme.of(context).colorScheme.primary;
    final pills = Wrap(
      spacing: 6,
      children: [
        for (final MapEntry(key: emoji, value: count) in counts.entries)
          _Pop(
            key: ValueKey(emoji),
            fresh:
                reactions[me] == emoji &&
                justPut?.$1 == emoji &&
                DateTime.now().difference(justPut!.$2).inSeconds < 3,
            child: Semantics(
              button: true,
              selected: reactions[me] == emoji,
              label: count == 1 ? 'Реакция $emoji' : 'Реакция $emoji, $count',
              excludeSemantics: true,
              onTap: () => onReact(emoji),
              onLongPress: onWho,
              child: GestureDetector(
                // Попасть должно быть легко: нажимается и место вокруг
                // плашки, а сама она остаётся небольшой.
                behavior: HitTestBehavior.opaque,
                onTap: () => onReact(emoji),
                onLongPress: onWho,
                child: Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 2),
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      // На цветном пузыре белое на светлом не читалось.
                      color: light
                          ? Colors.black.withValues(
                              alpha: reactions[me] == emoji ? .42 : .24,
                            )
                          : base.withValues(
                              alpha: reactions[me] == emoji ? .32 : .14,
                            ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _Glyph(emoji),
                          if (count > 1) ...[
                            const SizedBox(width: 5),
                            Text(
                              '$count',
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.2,
                                fontWeight: FontWeight.w600,
                                fontFeatures: steadyDigits,
                                color: light ? Colors.white : base,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    return Padding(
      padding: inset
          ? const EdgeInsets.fromLTRB(12, 0, 12, 6)
          : EdgeInsets.zero,
      child: meta == null
          ? pills
          : Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: pills),
                const SizedBox(width: 10),
                meta!,
              ],
            ),
    );
  }
}

/// Один эмодзи ровно посередине своего места.
class _Glyph extends StatelessWidget {
  final String emoji;
  const _Glyph(this.emoji);

  @override
  Widget build(BuildContext context) {
    final side = MediaQuery.textScalerOf(context).scale(17) * 1.2;
    return SizedBox(
      width: side,
      height: side,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          emoji,
          style: TextStyle(
            fontSize: 17,
            height: 1.2,
            leadingDistribution: TextLeadingDistribution.even,
            // Знак «цветной» в конце ❤️ обычный шрифт рисовал пустым местом
            // и сдвигал сердце от середины.
            fontFamily:
                !kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.iOS &&
                    !Prefs.instance.richEmoji
                ? 'Apple Color Emoji'
                : null,
          ),
        ),
      ),
    );
  }
}

/// Короткий «прыжок» только что появившейся реакции.
class _Pop extends StatefulWidget {
  final bool fresh;
  final Widget child;
  const _Pop({super.key, required this.fresh, required this.child});

  @override
  State<_Pop> createState() => _PopState();
}

class _PopState extends State<_Pop> {
  // Решается один раз, при появлении плашки: перерисовка ленты посреди
  // движения не должна его обрывать.
  late final bool _jump = widget.fresh;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(
      begin: _jump && !MediaQuery.disableAnimationsOf(context) ? .3 : 1,
      end: 1,
    ),
    duration: const Duration(milliseconds: 320),
    curve: Curves.easeOutBack,
    builder: (context, scale, child) =>
        Transform.scale(scale: scale, child: child),
    child: widget.child,
  );
}
