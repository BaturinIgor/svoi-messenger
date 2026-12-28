import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../session.dart';
import 'attachments.dart';
import 'photo.dart';
import 'icons.dart';

/// Общий номер снимков, выбранных за один раз. Едет внутри шифрования.
const albumKey = 'ru.svoi.album';

String? albumOf(Event event) =>
    event.redacted ? null : event.content.tryGet<String>(albumKey);

/// Подпись к снимку. Без подписи в тексте лежит имя файла.
String captionOf(Event event) {
  final name = event.content.tryGet<String>('filename');
  final body = event.content.tryGet<String>('body')?.trim() ?? '';
  return name == null || body == name ? '' : body;
}

void openPicture(BuildContext context, Event event, List<Event> photos) {
  if (event.messageType == MessageTypes.Video) {
    if (!event.hasAttachment) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => VideoPage(event),
      ),
    );
    return;
  }
  openPhoto(context, event, photos: photos);
}

/// Один снимок или сетка из нескольких, от края до края пузыря.
class Pictures extends StatelessWidget {
  final List<Event> events;
  final double width;
  final double maxHeight;

  /// Все фото чата по порядку, чтобы листать их вбок.
  final List<Event> Function() photos;
  final ValueChanged<Event> onLongPress;
  final ValueChanged<Event> onRetry;
  const Pictures({
    super.key,
    required this.events,
    required this.width,
    required this.maxHeight,
    required this.photos,
    required this.onLongPress,
    required this.onRetry,
  });

  static double _ratio(Event event) {
    final w = (event.infoMap['w'] as num?)?.toDouble() ?? 4;
    final h = (event.infoMap['h'] as num?)?.toDouble() ?? 3;
    return (w > 0 && h > 0 ? w / h : 4 / 3).clamp(.5, 2.2);
  }

  /// Ширина пузыря: высокий снимок уже, чтобы не занимал весь экран.
  static double widthFor(List<Event> events, double max, double maxHeight) =>
      events.length > 1
      ? max
      : (maxHeight * _ratio(events.single)).clamp(max * .62, max);

  @override
  Widget build(BuildContext context) {
    if (events.length == 1) {
      final height = (width / _ratio(events.single)).clamp(80.0, maxHeight);
      return SizedBox(
        width: width,
        height: height,
        child: _cell(context, events.single),
      );
    }
    const gap = 3.0;
    final rows = _rows(events);
    return SizedBox(
      width: width,
      child: Column(
        children: [
          for (final (r, row) in rows.indexed) ...[
            if (r > 0) const SizedBox(height: gap),
            SizedBox(
              height: row.length == 1 ? width * .62 : width / row.length,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, event) in row.indexed) ...[
                    if (i > 0) const SizedBox(width: gap),
                    Expanded(child: _cell(context, event)),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Неполный ряд стоит первым и крупнее остальных.
  static List<List<Event>> _rows(List<Event> events) {
    final per = events.length < 5 ? 2 : 3;
    final first = events.length % per;
    return [
      if (first > 0) events.sublist(0, first),
      for (var i = first; i < events.length; i += per)
        events.sublist(i, i + per),
    ];
  }

  Widget _cell(BuildContext context, Event event) {
    // Пока телефон досылает сам, рядом стоят часы: тревожить человека рано.
    final failed =
        event.status.isError && Session.instance.outbox.gaveUp(event);
    return Material(
      color: const Color(0x22808080),
      child: InkWell(
        onTap: () =>
            failed ? onRetry(event) : openPicture(context, event, photos()),
        onLongPress: () => onLongPress(event),
        child: Stack(
          fit: StackFit.expand,
          children: [
            event.messageType == MessageTypes.Video
                ? VideoTile(event, key: ValueKey(photoTag(event)))
                : Hero(
                    tag: photoTag(event),
                    child: Photo(
                      event,
                      // Клетка переезжает, когда приходит новый снимок.
                      key: ValueKey(photoTag(event)),
                      preview: true,
                    ),
                  ),
            // Одна галочка на весь альбом не говорит, какие снимки дошли.
            if (!failed && !event.status.isSent)
              const Align(
                alignment: Alignment.bottomRight,
                child: Padding(
                  padding: EdgeInsets.all(6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0x99000000),
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(
                        Ic.clock,
                        size: 16,
                        color: Colors.white,
                        semanticLabel: 'Ещё отправляется',
                      ),
                    ),
                  ),
                ),
              ),
            if (failed)
              const ColoredBox(
                color: Color(0x66000000),
                child: Icon(
                  Ic.refresh,
                  size: 34,
                  color: Colors.white,
                  semanticLabel: 'Не отправлено. Повторить',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
