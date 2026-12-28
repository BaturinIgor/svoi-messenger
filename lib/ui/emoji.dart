import 'dart:async';
import 'dart:math' show max, min;

import 'package:material_ui/material_ui.dart';

import '../emoji.dart';
import '../prefs.dart';
import '../touch.dart';
import 'icons.dart';

const _icons = [
  Ic.emSmile,
  Ic.emPaw,
  Ic.emFood,
  Ic.emBall,
  Ic.emCar,
  Ic.emLamp,
  Ic.emHeart,
  Ic.emFlag,
];

/// Поднимает список эмодзи с поиском на весь экран и возвращает выбранное.
Future<String?> chooseEmoji(BuildContext context, {bool search = false}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _EmojiSheet(search: search),
    );

class _EmojiSheet extends StatefulWidget {
  final bool search;
  const _EmojiSheet({required this.search});

  @override
  State<_EmojiSheet> createState() => _EmojiSheetState();
}

class _EmojiSheetState extends State<_EmojiSheet> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void pick(String emoji) => Navigator.pop(context, emoji);
    final query = _typed.text.trim();
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final screen = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: SizedBox(
        height: min(screen * .62, screen - keyboard - 120),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: TextField(
                controller: _typed,
                autofocus: widget.search,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Поиск: сердце, кот, торт',
                  hintMaxLines: 1,
                  isDense: true,
                  // Лист того же цвета, что обычное поле: без тона его не видно.
                  fillColor: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: .07),
                  prefixIcon: const Icon(Ic.search),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить',
                          onPressed: () => setState(_typed.clear),
                          icon: const Icon(Ic.close),
                        ),
                ),
              ),
            ),
            Expanded(
              child: query.isEmpty
                  ? EmojiList(onPick: pick)
                  : _found(context, Emoji.find(query), pick),
            ),
          ],
        ),
      ),
    );
  }

  Widget _found(
    BuildContext context,
    List<Emoji> found,
    ValueChanged<String> pick,
  ) => found.isEmpty
      ? const Center(child: Text('Ничего не нашлось'))
      : LayoutBuilder(
          builder: (context, box) => GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: _columns(context, box.maxWidth),
            ),
            itemCount: found.length,
            itemBuilder: (_, i) => _Face(found[i].text, onPick: pick),
          ),
        );
}

double _zoom(BuildContext context) =>
    // Кому нужен крупный текст, тому и лица нужны крупнее.
    (MediaQuery.textScalerOf(context).scale(10) / 10).clamp(1.0, 1.4);

int _columns(BuildContext context, double width) =>
    max(5, ((width - 24) / (44 * _zoom(context))).floor());

/// Все эмодзи одной лентой: разделы сверху, под ними сетка.
class EmojiList extends StatefulWidget {
  final ValueChanged<String> onPick;

  /// Лупа перед разделами. Без неё поиск стоит отдельным полем.
  final VoidCallback? onSearch;
  final double bottom;
  const EmojiList({
    super.key,
    required this.onPick,
    this.onSearch,
    this.bottom = 24,
  });

  @override
  State<EmojiList> createState() => _EmojiListState();
}

class _EmojiListState extends State<EmojiList> {
  final _scroll = ScrollController();

  /// Ряд недавних не меняется под пальцем: новый порядок будет при следующем
  /// открытии.
  final _recent = Prefs.instance.recentEmoji;
  late final _sections = <(IconData, String, List<String>)>[
    if (_recent.isNotEmpty) (Ic.emClock, 'Недавние', _recent),
    for (final (i, title) in Emoji.titles.indexed)
      (_icons[i], title, [for (final e in Emoji.shown[i]) e.text]),
  ];
  final _at = ValueNotifier(0);
  var _starts = const <double>[];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_look);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _at.dispose();
    super.dispose();
  }

  void _look() {
    final here = _scroll.offset + 8;
    final i = _starts.lastIndexWhere((start) => start <= here);
    _at.value = max(0, i);
  }

  void _jump(int i) {
    unawaited(Touch.click());
    _scroll.jumpTo(min(_starts[i], _scroll.position.maxScrollExtent));
    _at.value = i;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        final columns = _columns(context, box.maxWidth);
        final cell = (box.maxWidth - 24) / columns;
        final head = 34 * _zoom(context);
        var from = 0.0;
        _starts = [
          for (final (_, _, all) in _sections)
            () {
              final start = from;
              from += head + (all.length / columns).ceil() * cell;
              return start;
            }(),
        ];
        return Column(
          children: [
            SizedBox(
              height: 46,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  children: [
                    if (widget.onSearch case final search?)
                      _tab(scheme, Ic.search, 'Поиск', false, search),
                    for (final (i, (icon, title, _)) in _sections.indexed)
                      Expanded(
                        child: ValueListenableBuilder(
                          valueListenable: _at,
                          builder: (_, at, _) => _button(
                            scheme,
                            icon,
                            title,
                            at == i,
                            () => _jump(i),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: scheme.outlineVariant),
            Expanded(
              child: CustomScrollView(
                controller: _scroll,
                slivers: [
                  for (final (_, title, all) in _sections) ...[
                    SliverToBoxAdapter(
                      child: Container(
                        height: head,
                        alignment: Alignment.bottomLeft,
                        padding: const EdgeInsets.fromLTRB(18, 0, 18, 5),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textScaler: TextScaler.linear(_zoom(context)),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      sliver: SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisExtent: cell,
                        ),
                        itemCount: all.length,
                        itemBuilder: (_, i) =>
                            _Face(all[i], onPick: widget.onPick),
                      ),
                    ),
                  ],
                  SliverToBoxAdapter(child: SizedBox(height: widget.bottom)),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _tab(
    ColorScheme scheme,
    IconData icon,
    String title,
    bool here,
    VoidCallback onTap,
  ) => Expanded(child: _button(scheme, icon, title, here, onTap));

  Widget _button(
    ColorScheme scheme,
    IconData icon,
    String title,
    bool here,
    VoidCallback onTap,
  ) => Semantics(
    button: true,
    selected: here,
    label: title,
    excludeSemantics: true,
    onTap: onTap,
    child: InkResponse(
      radius: 22,
      onTap: onTap,
      child: Center(
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.onSurface.withValues(alpha: here ? .1 : 0),
          ),
          child: Icon(
            icon,
            size: 23,
            color: here ? scheme.onSurface : scheme.onSurfaceVariant,
          ),
        ),
      ),
    ),
  );
}

class _Face extends StatelessWidget {
  final String emoji;
  final ValueChanged<String> onPick;
  const _Face(this.emoji, {required this.onPick});

  Future<void> _more(BuildContext context) async {
    final rows = Emoji.variants(emoji);
    if (rows.isEmpty) return;
    unawaited(Touch.light());
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final row in rows)
                Row(
                  children: [
                    for (final e in row)
                      Expanded(
                        child: SizedBox(
                          height: 58,
                          child: _Face(
                            e,
                            onPick: (e) => Navigator.pop(sheet, e),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null) onPick(chosen);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Эмодзи $emoji',
    excludeSemantics: true,
    onTap: () => onPick(emoji),
    onLongPress: () => unawaited(_more(context)),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => onPick(emoji),
      onLongPress: () => unawaited(_more(context)),
      child: Center(
        child: Text(
          emoji,
          textScaler: TextScaler.noScaling,
          style: TextStyle(fontSize: 31 * _zoom(context), height: 1.2),
        ),
      ),
    ),
  );
}
