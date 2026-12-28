import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../personal.dart';
import '../session.dart';
import 'widgets.dart';

/// От кого переслано. Имя едет внутри зашифрованного сообщения.
const forwardedKey = 'ru.svoi.forwarded';

/// Выбор чата, куда переслать. Файл второй раз не загружается: уходит только
/// его адрес и ключ, как и в самом исходном сообщении.
Future<void> forwardMessage(
  BuildContext context,
  Event event, {
  String? edited,
}) async {
  final room = await showModalBottomSheet<Room>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => const _Targets(),
  );
  if (room == null || !context.mounted) return;
  try {
    if (!(await Session.instance.guard.check(room, opened: true)).ok) {
      if (context.mounted) {
        showMessage(context, 'Сначала ответьте на вопрос внизу того чата');
      }
      return;
    }
    final sent = await room.sendEvent({
      for (final MapEntry(:key, :value) in event.content.entries)
        if (!const {'m.relates_to', 'm.new_content'}.contains(key)) key: value,
      if (event.messageType == MessageTypes.Text) 'body': edited ?? event.body,
      forwardedKey:
          event.content[forwardedKey] ??
          event.senderFromMemoryOrFallback.calcDisplayname(),
    });
    if (context.mounted) {
      showMessage(
        context,
        sent == null
            ? 'Нет связи. Отправим, когда она появится'
            : 'Переслано: ${roomTitle(room)}',
      );
    }
  } catch (e) {
    Logs().w('Не переслалось', e);
    if (context.mounted) showMessage(context, 'Не получилось переслать');
  }
}

/// Отчёт о неполадках одним касанием: выбрать родного, который следит за
/// приложением. Уходит обычным зашифрованным сообщением.
Future<void> sendReport(BuildContext context, String report) async {
  final room = await showModalBottomSheet<Room>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    // Отчёт длинный и служебный: в общий чат семьи ему не нужно.
    builder: (sheet) =>
        const _Targets(title: 'Кому отправить отчёт', personalOnly: true),
  );
  if (room == null || !context.mounted) return;
  final sure = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text('Отправить отчёт: ${roomTitle(room)}?'),
      content: const Text(
        'В вашем чате появится длинное служебное сообщение. Переписки, имён '
        'и ключей в нём нет.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Отправить'),
        ),
      ],
    ),
  );
  if (sure != true || !context.mounted) return;
  showMessage(context, 'Отправляем отчёт…');
  try {
    if (!(await Session.instance.guard.check(room, opened: true)).ok) {
      if (context.mounted) {
        showMessage(context, 'Сначала ответьте на вопрос внизу того чата');
      }
      return;
    }
    // Длинный журнал в одном сообщении сервер может не принять.
    final text = report.length > 5000
        ? '${report.substring(0, 5000)}\n…'
        : report;
    final sent = await room.sendTextEvent('Отчёт «Своих»\n\n$text');
    if (context.mounted) {
      showMessage(
        context,
        sent == null
            ? 'Нет связи. Отправим, когда она появится'
            : 'Отчёт отправлен: ${roomTitle(room)}',
      );
    }
  } catch (e) {
    Logs().w('Отчёт не отправился', e);
    if (context.mounted) showMessage(context, 'Не получилось отправить отчёт');
  }
}

class _Targets extends StatelessWidget {
  const _Targets({this.title = 'Кому переслать', this.personalOnly = false});

  final String title;
  final bool personalOnly;

  @override
  Widget build(BuildContext context) {
    final rooms = [
      for (final room in Session.instance.chats)
        if (!personalOnly || room.personal) room,
    ];
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                title,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (rooms.isEmpty)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 8, 20, 24),
                      child: Text('Сначала напишите кому-нибудь из родных.'),
                    ),
                  for (final room in rooms)
                    ListTile(
                      leading: Avatar(
                        name: roomTitle(room),
                        photo: room.avatar,
                        size: 46,
                      ),
                      title: Text(roomTitle(room)),
                      onTap: () => Navigator.pop(context, room),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
