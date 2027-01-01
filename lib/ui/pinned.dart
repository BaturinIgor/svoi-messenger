import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../session.dart';
import 'theme.dart';
import 'icons.dart';
import 'widgets.dart';

/// Закреплённое сообщение чата: адрес, код домофона, список покупок. Оно
/// одно: новое встаёт на место прежнего. Сервер знает только номер
/// сообщения, а не его текст.
abstract class Pins {
  static String? of(Room room) => room.pinnedEventIds.lastOrNull;

  /// В группах, созданных до 1.11, закреплять может только её хозяин.
  static bool allowed(Room room) =>
      room.canChangeStateEvent(EventTypes.RoomPinnedEvents);

  static Future<void> put(Room room, String? id) =>
      room.setPinnedEvents([if (id != null) EventId(id)]);
}

/// Полоска под шапкой чата. Касание ведёт к самому сообщению.
class PinnedBar extends StatefulWidget {
  final Room room;
  final ValueChanged<String> onOpen;

  /// Текст после правки, если сообщение правили.
  final String? Function(Event event) editOf;
  const PinnedBar(
    this.room, {
    super.key,
    required this.onOpen,
    required this.editOf,
  });

  @override
  State<PinnedBar> createState() => _PinnedBarState();
}

class _PinnedBarState extends State<PinnedBar> {
  StreamSubscription<void>? _watch;
  String? _id;
  Event? _event;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _watch = widget.room.client.onSync.stream.listen((_) => _look());
    _look();
  }

  @override
  void dispose() {
    unawaited(_watch?.cancel());
    super.dispose();
  }

  /// Смотрит, не сменилось ли закреплённое. Не прочитавшееся пробуем снова
  /// со следующей новостью сервера.
  Future<void> _look() async {
    final id = Pins.of(widget.room);
    if (id == null) {
      if (_id != null && mounted) setState(() => _id = _event = null);
      return;
    }
    if (_busy || id == _id && _ready(_event)) return;
    _busy = true;
    try {
      final event = await widget.room.getEventById(EventId(id));
      if (mounted && (id != _id || event != _event)) {
        setState(() {
          _id = id;
          _event = event;
        });
      }
    } catch (e) {
      Logs().w('Закреплённое не прочиталось', e);
    } finally {
      _busy = false;
    }
  }

  static bool _ready(Event? event) =>
      event != null &&
      event.type != EventTypes.Encrypted &&
      event.messageType != MessageTypes.BadEncrypted;

  Future<void> _unpin() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Открепить сообщение?'),
        content: const Text(
          'Оно останется в переписке, но сверху его не будет ни у кого.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Оставить'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Открепить'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await Pins.put(widget.room, null);
    } catch (e) {
      Logs().w('Не открепилось', e);
      if (mounted) {
        showMessage(context, 'Не получилось. Проверьте интернет.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final event = _event;
    // Удалённое и неподтверждённое сверху не показываем.
    if (event == null ||
        !_ready(event) ||
        event.redacted ||
        !Session.instance.guard.looksGenuine(event)) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Glass(
      radius: 18,
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                hint: 'Показать это сообщение',
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => widget.onOpen(event.eventId),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
                    child: Row(
                      children: [
                        Icon(Ic.pin, size: 20, color: scheme.primary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Закреплено',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.primary,
                                ),
                              ),
                              Text(
                                (widget.editOf(event) ?? preview(event))
                                    .replaceAll(RegExp(r'\s+'), ' '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 16),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (Pins.allowed(widget.room))
              IconButton(
                tooltip: 'Открепить',
                onPressed: () => unawaited(_unpin()),
                icon: const Icon(Ic.close, size: 18),
              ),
          ],
        ),
      ),
    );
  }
}
