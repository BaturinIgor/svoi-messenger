import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:matrix/matrix.dart';

import '../arrivals.dart';
import '../personal.dart';
import '../calls.dart';
import '../media.dart';
import '../reactions.dart';
import '../session.dart';
import '../stickers.dart';
import '../voice.dart';
import 'pictures.dart' show captionOf;

final _avatarCache = <Uri, Future<Uint8List?>>{};

Future<Uint8List?> _loadAvatar(Uri mxc) => _avatarCache[mxc] ??= () async {
  try {
    final file = await Session.instance.client.getContentThumbnail(
      mxc.host,
      mxc.pathSegments.first,
      192,
      192,
      method: Method.crop,
    );
    return file.data;
  } catch (_) {
    _avatarCache.remove(mxc);
    return null;
  }
}();

/// Кружок с фотографией или первой буквой имени.
class Avatar extends StatelessWidget {
  final String name;
  final Uri? photo;
  final double size;

  /// Кому принадлежит кружок. По нему выбран цвет: он не меняется, если
  /// человека переименовали.
  final String? id;
  const Avatar({
    super.key,
    required this.name,
    this.id,
    this.photo,
    this.size = 52,
  });

  static const _tones = [
    // Белая буква читается на каждом: контраст в середине не ниже 3:1.
    (Color(0xFFB4A2FF), Color(0xFF6D5BEE)),
    (Color(0xFFFF8572), Color(0xFFEC3D5F)),
    (Color(0xFFFFA100), Color(0xFFBD5210)),
    (Color(0xFF43D4A5), Color(0xFF1B7767)),
    (Color(0xFF64BFFF), Color(0xFF1A6CE6)),
    (Color(0xFFEE95E6), Color(0xFFAD45D2)),
    (Color(0xFFA0B4E2), Color(0xFF5B6FAF)),
  ];

  /// Цвет человека: кружок с буквой и шапка его карточки.
  static (Color, Color) toneOf(String name) =>
      _tones[name.trim().codeUnits.fold(0, (a, b) => a + b) % _tones.length];

  /// Тот же цвет, но темнее: на нём читается белый текст.
  static Color deep(Color color) {
    var hsl = HSLColor.fromColor(color);
    // Полная насыщенность на всю шапку режет глаз.
    hsl = hsl.withSaturation(hsl.saturation.clamp(0, .58));
    while (1.05 / (hsl.toColor().computeLuminance() + .05) < 4.5) {
      hsl = hsl.withLightness((hsl.lightness - .02).clamp(0, 1));
    }
    return hsl.toColor();
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = name.trim();
    final letter = trimmed.isEmpty
        ? '?'
        : trimmed.characters.first.toUpperCase();
    final tone = toneOf(id ?? name);
    final initials = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tone.$1, tone.$2],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        letter,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * .42,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    final uri = photo;
    return ExcludeSemantics(
      child: ClipOval(
        child: uri == null
            ? initials
            : FutureBuilder(
                future: _loadAvatar(uri),
                builder: (context, snapshot) {
                  final bytes = snapshot.data;
                  if (bytes == null) return initials;
                  return Image.memory(
                    bytes,
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => initials,
                  );
                },
              ),
      ),
    );
  }
}

String shortTime(DateTime time) {
  final now = DateTime.now();
  if (DateUtils.isSameDay(now, time)) return DateFormat.Hm().format(time);
  if (now.difference(time).inDays < 6) return DateFormat.E('ru').format(time);
  return DateFormat('dd.MM.yy').format(time);
}

String shortClock(DateTime time) => DateFormat.Hm().format(time);

String dayTitle(DateTime time) {
  final now = DateTime.now();
  if (DateUtils.isSameDay(now, time)) return 'Сегодня';
  if (DateUtils.isSameDay(now.subtract(const Duration(days: 1)), time)) {
    return 'Вчера';
  }
  return DateFormat(
    now.year == time.year ? 'd MMMM' : 'd MMMM y',
    'ru',
  ).format(time);
}

String duration(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

/// Текст сообщения для списка чатов и цитат.
String preview(Event event) {
  if (event.redacted) return 'Сообщение удалено';
  if (!Session.instance.guard.looksGenuine(event)) {
    return 'Скрыто: отправитель не подтверждён';
  }
  return switch (event.type) {
    CallEvents.start =>
      event.content['video'] == true ? 'Видеозвонок' : 'Звонок',
    CallEvents.end => callSummary(event),
    EventTypes.Encrypted => 'Сообщение пока не расшифровано',
    EventTypes.Message => switch (event.messageType) {
      MessageTypes.Image => _withCaption('Фото', event),
      MessageTypes.Video => _withCaption('Видео', event),
      MessageTypes.Audio =>
        Voice.isVoice(event) ? 'Голосовое сообщение' : 'Аудио',
      MessageTypes.File => 'Файл: ${Media.nameOf(event)}',
      Stickers.messageType => 'Стикер',
      _ =>
        event.content
                .tryGetMap<String, Object?>('m.new_content')
                ?.tryGet<String>('body') ??
            event.plaintextBody,
    },
    // После пропуска в сети последним в чате может оказаться и не сообщение:
    // строка в списке при этом не должна пустеть.
    Reactions.type => switch (event.content.tryGet<String>('emoji')) {
      final emoji? when emoji.isNotEmpty && emoji.length <= 16 =>
        'Реакция $emoji',
      _ => 'Реакция',
    },
    CallEvents.join || CallEvents.move => 'Звонок',
    _ => '',
  };
}

String _withCaption(String what, Event event) {
  final caption = captionOf(event);
  return caption.isEmpty ? what : '$what: $caption';
}

/// Цвет имени в группе: у каждого человека свой и всегда один и тот же.
Color personColor(BuildContext context, String id) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final tones = dark ? _namesDark : _namesLight;
  return tones[id.codeUnits.fold(0, (a, b) => (a * 31 + b) & 0xffff) %
      tones.length];
}

const _namesLight = [
  Color(0xFF2B4BF2),
  Color(0xFFB4412F),
  Color(0xFF0B7560),
  Color(0xFFB02A68),
  Color(0xFF8A5200),
  Color(0xFF6B3FD1),
  Color(0xFF0A6A9C),
];
const _namesDark = [
  Color(0xFFA9B8FF),
  Color(0xFFFFAA94),
  Color(0xFF6FDDB9),
  Color(0xFFFF9FC6),
  Color(0xFFF2C063),
  Color(0xFFCDB5FF),
  Color(0xFF7CCBF5),
];

/// Мой ли это был звонок. Конец присылает тот, кто положил трубку, поэтому
/// верим записи о звонившем, а в старых звонках судим по причине. null:
/// по старому звонку уже не узнать.
bool? callIsMine(Event event) {
  final me = event.room.client.userID;
  if (event.content.tryGet<String>('caller') case final caller?) {
    return caller == me;
  }
  return switch (event.content['reason']) {
    'missed' => event.senderId == me,
    'declined' || 'busy' when event.room.personal => event.senderId != me,
    _ => null,
  };
}

/// Звонили мне, а я не ответил.
bool callMissed(Event event) =>
    callIsMine(event) == false &&
    const ['missed', 'busy'].contains(event.content['reason']);

String callSummary(Event event) {
  final video = event.content['video'] == true;
  final what = event.content['group'] == true
      ? 'Групповой звонок'
      : (video ? 'Видеозвонок' : 'Звонок');
  final seconds = event.content.tryGet<int>('seconds') ?? 0;
  return switch (event.content['reason']) {
    'missed' when callIsMine(event) ?? true => '$what, нет ответа',
    'missed' => 'Пропущенный ${what.toLowerCase()}',
    'declined' => '$what отклонён',
    'busy' => '$what: было занято',
    _ => seconds > 0 ? '$what, ${duration(seconds)}' : what,
  };
}

/// Выходит из аккаунта. Без связи ничего не стирает, пока человек не
/// подтвердит. Возвращает, вышли ли.
Future<bool> leaveAccount(BuildContext context) async {
  final unsent = await Session.instance.unsentChats();
  if (!context.mounted) return false;
  if (unsent > 0 && !await _sureToLose(context, unsent)) return false;
  if (!context.mounted) return false;
  try {
    await _whileLeaving(context, Session.instance.logout());
    return true;
  } on Unreachable {
    if (!context.mounted) return false;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Нет связи с сервером'),
        content: const Text(
          'Переписка пока на месте. Если выйти сейчас, она сотрётся с этого '
          'телефона, а войти снова получится, только когда сервер ответит.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Остаться'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Стереть и выйти',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return false;
    await _whileLeaving(context, Session.instance.logout(offline: true));
    return true;
  }
}

Future<bool> _sureToLose(BuildContext context, int chats) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Есть неотправленное'),
        content: Text(
          'Сообщения ещё не ушли, чатов с ними: $chats. Если выйти сейчас, '
          'они пропадут.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Остаться'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Всё равно выйти',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    ) ??
    false;

/// На слабой связи выход занимает время: видно, что он идёт. Окно закрывается
/// при любом исходе, иначе приложение осталось бы запертым под ним.
Future<void> _whileLeaving(BuildContext context, Future<void> leaving) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final waiting = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Expanded(child: Text('Выходим…')),
          ],
        ),
      ),
    ),
  );
  unawaited(navigator.push(waiting));
  try {
    await leaving;
  } finally {
    if (navigator.mounted && waiting.isActive) navigator.removeRoute(waiting);
  }
}

void showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          // Длинную подсказку за четыре секунды не дочитать, особенно
          // крупным шрифтом.
          duration: Duration(
            milliseconds: (text.length * 90).clamp(4000, 10000),
          ),
        ),
      );

/// Почему файл не ушёл, словами для человека.
String sendProblem(Object e) => switch (e) {
  FileTooBigMatrixException() => 'Файл слишком большой',
  _ => 'Уйдёт само, когда появится связь',
};

/// Страница с полями: прокручивается, не шире удобной для чтения.
class FormPage extends StatelessWidget {
  final PreferredSizeWidget? appBar;
  final List<Widget> children;
  const FormPage({super.key, this.appBar, required this.children});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: appBar,
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: AutofillGroup(
            onDisposeAction: AutofillContextAction.cancel,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: children,
            ),
          ),
        ),
      ),
    ),
  );
}

class BusyButton extends StatelessWidget {
  final String label;
  final bool busy;
  final VoidCallback? onPressed;
  const BusyButton({
    super.key,
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: busy ? null : onPressed,
    child: busy
        ? const SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          )
        : Text(label),
  );
}

class ErrorText extends StatelessWidget {
  final String? text;
  const ErrorText(this.text, {super.key});

  @override
  Widget build(BuildContext context) => text == null
      ? const SizedBox(height: 16)
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Semantics(
            liveRegion: true,
            child: Text(
              text!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 15,
              ),
            ),
          ),
        );
}

/// Кто открыл чат после этого времени.
Set<String> readersOf(Room room, DateTime sent) => {
  for (final MapEntry(:key, :value)
      in room.receiptState.global.otherUsers.entries)
    if (value.ts >= sent.millisecondsSinceEpoch) key,
};

/// До чьих телефонов дошло. Прочитавшие получили тем более.
Set<String> reachedIn(Room room, DateTime sent) => {
  ...Arrivals.instance.reached(room.id, sent),
  ...readersOf(room, sent),
};

/// Сколько людей в чате кроме меня.
int othersIn(Room room) =>
    room.personal ? 1 : (room.summary.mJoinedMemberCount ?? 1) - 1;

/// В группе галочка меняется, когда дело дошло до всех: «прочитано» за одного
/// из десяти обмануло бы.
bool everyone(Room room, Set<String> who) =>
    who.isNotEmpty && who.length >= othersIn(room);

/// Название чата. Пока второй человек не вошёл, показываем его, а не
/// служебное «Empty chat» библиотеки.
String roomTitle(Room room) {
  // Пометку «личный чат» сервер может снять, а взамен поставить своё имя
  // чата, например «Мама». Кто здесь на самом деле, помнит книга телефона.
  final peer = room.peer ?? Session.instance.guard.soleOther(room);
  if (peer != null) {
    return room.unsafeGetUserFromMemoryOrFallback(UserId(peer)).shown;
  }
  final name = room.name.trim();
  return name.isEmpty ? 'Группа' : name;
}

/// Лицо чата: у личного фото самого человека, даже если чату поставили своё.
Uri? roomPhoto(Room room) {
  final peer = room.peer ?? Session.instance.guard.soleOther(room);
  return peer == null
      ? room.avatar
      : room.unsafeGetUserFromMemoryOrFallback(UserId(peer)).avatarUrl;
}

/// Содержимое листа снизу. При крупном шрифте оно выше экрана и должно
/// прокручиваться.
class SheetBody extends StatelessWidget {
  final List<Widget> children;
  const SheetBody({super.key, required this.children});

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

/// Заголовок экрана в шапке. При крупном системном шрифте он сжимается,
/// а не обрезается многоточием: «Новый аккау…» читать нельзя.
class BarTitle extends StatelessWidget {
  final String text;
  const BarTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: Text(text, maxLines: 1, softWrap: false),
  );
}
