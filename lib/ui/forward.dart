import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../contact.dart';
import '../personal.dart';
import '../session.dart';
import 'pictures.dart' show albumKey;
import 'theme.dart';
import 'widgets.dart';

/// От кого переслано. Имя едет внутри зашифрованного сообщения.
const forwardedKey = 'ru.svoi.forwarded';

/// Выбор чата, куда переслать. Файл второй раз не загружается: уходит только
/// его адрес и ключ, как и в самом исходном сообщении.
Future<void> forwardMessage(
  BuildContext context,
  Event event, {
  String? edited,

  /// Снимки одного альбома: пересылаются все разом, по порядку.
  List<Event>? album,
}) async {
  final all = album != null && album.length > 1 ? album : [event];
  final room = await showModalBottomSheet<Room>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => _Targets(
      // В листе видно, что именно уйдёт: промах по строке отправляет сразу.
      what: all.length > 1
          ? 'Фото и видео: ${all.length}'
          : edited ?? preview(event),
    ),
  );
  if (room == null || !context.mounted) return;
  try {
    final guard = Session.instance.guard;
    // Знакомый чат проверки не ждёт: на вялой связи она тянулась бы минуту.
    if (!guard.ready(room) && !(await guard.check(room, opened: true)).ok) {
      if (context.mounted) {
        showMessage(context, 'Сначала ответьте на вопрос внизу того чата');
      }
      return;
    }
    // Пересланный альбом получает свой номер: с прежним два одинаковых
    // альбома в одном чате слиплись бы в одну плитку.
    final album = 'f${DateTime.now().microsecondsSinceEpoch}';
    // Все сразу ложатся в очередь чата и уходят по порядку. Ждать каждое по
    // минуте без связи нельзя: закрытое приложение потеряло бы остальные.
    final sending = Future.wait([
      for (final event in all)
        room
            .sendEvent({
              for (final MapEntry(:key, :value) in event.content.entries)
                if (!const {'m.relates_to', 'm.new_content'}.contains(key))
                  key: key == albumKey ? album : value,
              if (event.messageType == MessageTypes.Text)
                'body': edited ?? event.body,
              forwardedKey:
                  event.content[forwardedKey] ??
                  event.senderFromMemoryOrFallback.calcDisplayname(),
            })
            .then<bool?>((id) => id != null)
            .catchError((Object e) {
              Logs().w('Не переслалось', e);
              return null;
            }),
    ]);
    // true: ушло, false: ждёт связи, null: сервер не принял.
    final results = await sending.timeout(
      const Duration(seconds: 6),
      onTimeout: () => [for (final _ in all) false],
    );
    if (!context.mounted) return;
    final refused = results.where((ok) => ok == null).length;
    showMessage(
      context,
      refused == all.length
          ? 'Не получилось переслать'
          : refused > 0
          ? 'Переслано не всё: ${all.length - refused} из ${all.length}'
          : results.contains(false)
          ? 'Связь слабая. Уйдёт само: ${roomTitle(room)}'
          : 'Переслано: ${roomTitle(room)}',
    );
  } catch (e) {
    Logs().w('Не переслалось', e);
    if (context.mounted) showMessage(context, 'Не получилось переслать');
  }
}

/// Отправляет родным контакт человека: им не придётся искать его по логину.
Future<void> sendContact(BuildContext context, String id, String name) async {
  final room = await showModalBottomSheet<Room>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) =>
        _Targets(title: 'Кому отправить контакт', what: name, except: id),
  );
  if (room == null || !context.mounted) return;
  try {
    final guard = Session.instance.guard;
    if (!guard.ready(room) && !(await guard.check(room, opened: true)).ok) {
      if (context.mounted) {
        showMessage(context, 'Сначала ответьте на вопрос внизу того чата');
      }
      return;
    }
    final sent = await room
        .sendEvent(ContactCard.content(id, name))
        .timeout(const Duration(seconds: 6), onTimeout: () => null);
    if (!context.mounted) return;
    showMessage(
      context,
      sent == null
          ? 'Связь слабая. Уйдёт само: ${roomTitle(room)}'
          : 'Контакт отправлен: ${roomTitle(room)}',
    );
  } catch (e) {
    Logs().w('Контакт не отправился', e);
    if (context.mounted) showMessage(context, 'Не получилось отправить');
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
      scrollable: true,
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
    final guard = Session.instance.guard;
    // Знакомый чат проверки не ждёт: на вялой связи она тянулась бы минуту.
    if (!guard.ready(room) && !(await guard.check(room, opened: true)).ok) {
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
  const _Targets({
    this.title = 'Кому переслать',
    this.personalOnly = false,
    this.what,
    this.except,
  });

  /// С кем чат не предлагать: самому человеку его контакт ни к чему.
  final String? except;

  final String title;
  final bool personalOnly;

  /// Что пересылается, коротко.
  final String? what;

  @override
  Widget build(BuildContext context) {
    final rooms = [
      for (final room in Session.instance.chats)
        if ((!personalOnly || room.personal) &&
            (except == null || room.peer != except))
          room,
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
              child: Text(title, style: headline.copyWith(fontSize: 18)),
            ),
            if (what case final what?)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    what,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, height: 1.3),
                  ),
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
                        id: room.peer ?? room.id,
                        name: roomTitle(room),
                        photo: roomPhoto(room),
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
