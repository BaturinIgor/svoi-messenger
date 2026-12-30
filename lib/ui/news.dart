import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../calls.dart';
import '../news.dart';
import '../phone.dart';
import 'glass.dart';
import 'theme.dart';
import 'widgets.dart';

/// После обновления один раз открывает «Что нового». Звонку и чату, который
/// человек открывает из уведомления, не мешает: подождёт следующего раза.
Future<void> offerNews(BuildContext context) async {
  if (!await News.due() || !context.mounted) return;
  if (Calls.instance.current != null ||
      Phone.instance.wanted.value != null ||
      ModalRoute.of(context)?.isCurrent != true) {
    return;
  }
  unawaited(News.saw());
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => const NewsPage(updated: true),
    ),
  );
}

/// Что появилось в каждой версии, последняя сверху.
class NewsPage extends StatelessWidget {
  /// Открылся сам после обновления: внизу большая кнопка.
  final bool updated;
  const NewsPage({super.key, this.updated = false});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Что нового')),
      body: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 24),
        children: [
          for (final r in News.releases)
            Panel(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
                  child: Semantics(
                    header: true,
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Версия ${r.version}',
                          style: TextStyle(
                            fontFamily: displayFont,
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.3,
                            color: scheme.onSurface,
                          ),
                        ),
                        Text(
                          r.day,
                          style: TextStyle(
                            fontSize: 14,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (updated && News.fresh.contains(r.version))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: cobalt,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Text(
                              'новое',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                for (final (title, text) in r.items)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
                    child: MergeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -.2,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            text,
                            style: TextStyle(
                              fontSize: 16,
                              height: 1.4,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
              ],
            ),
        ],
      ),
      bottomNavigationBar: !updated
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Понятно'),
              ),
            ),
    );
  }
}
