import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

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

class _Targets extends StatelessWidget {
  const _Targets();

  @override
  Widget build(BuildContext context) {
    final rooms = Session.instance.chats;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Кому переслать',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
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
