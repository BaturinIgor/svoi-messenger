import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../personal.dart';
import '../session.dart';
import 'chat.dart';
import 'info.dart';
import 'theme.dart';
import 'widgets.dart';
import 'face.dart';
import 'icons.dart';

/// Имя присылает сервер: в вопросе о доверии оно не должно ни растянуть
/// строку, ни изобразить чужой логин переводом строки или невидимым знаком.
String _name(Room room, String person) {
  final raw = room.unsafeGetUserFromMemoryOrFallback(UserId(person)).shown;
  final clean = raw
      .replaceAll(
        RegExp(
          r'[\u0000-\u001F\u007F\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
        ),
        ' ',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll('·', ' ')
      .trim();
  if (clean.isEmpty) return UserId(person).localpart;
  return clean.length > 40 ? '${clean.substring(0, 40)}…' : clean;
}

/// Люди группы и добавление новых.
class MembersList extends StatefulWidget {
  final Room room;
  const MembersList(this.room, {super.key});

  @override
  State<MembersList> createState() => _MembersListState();
}

class _MembersListState extends State<MembersList> {
  Room get room => widget.room;
  late Future<List<User>> _people = _load();

  Future<List<User>> _load() async =>
      (await room.requestParticipants([Membership.join, Membership.invite]))
        ..sort((a, b) => a.shown.compareTo(b.shown));

  Future<void> _add(List<User> inside) async {
    final ids = {for (final user in inside) user.id};
    try {
      final others = [
        for (final p in await Session.instance.people(everyone: false))
          if (!ids.contains(p.userId)) p,
      ];
      if (!mounted) return;
      if (others.isEmpty) return showMessage(context, 'Все уже в группе');
      final person = await showModalBottomSheet<Profile>(
        context: context,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final p in others)
                ListTile(
                  leading: Avatar(
                    id: p.userId,
                    name: Session.nameOf(p),
                    photo: p.avatarUrl,
                    size: 46,
                  ),
                  title: Text(Session.nameOf(p)),
                  onTap: () => Navigator.pop(sheet, p),
                ),
            ],
          ),
        ),
      );
      if (person == null) return;
      await room.invite(person.userId);
      await Session.instance.guard.acceptPerson(room, person.userId);
      if (mounted) setState(() => _people = _load());
    } catch (e) {
      Logs().w('Человек не добавлен', e);
      if (mounted) showMessage(context, 'Не получилось добавить');
    }
  }

  Future<void> _remove(User user) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Убрать из группы: ${user.shown}?'),
        content: const Text('Новые сообщения группы этот человек не увидит.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Убрать',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await user.kick();
      await Session.instance.guard.removePerson(room, user.id);
      if (mounted) setState(() => _people = _load());
    } catch (e) {
      Logs().w('Человек не убран', e);
      if (mounted) showMessage(context, 'Не получилось убрать');
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _people,
    builder: (context, snapshot) {
      final people = snapshot.data;
      if (people == null) {
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: snapshot.hasError
                ? TextButton(
                    onPressed: () => setState(() => _people = _load()),
                    child: const Text('Список не загрузился. Повторить'),
                  )
                : const CircularProgressIndicator(),
          ),
        );
      }
      return ListenableBuilder(
        listenable: Session.instance.guard,
        builder: (context, _) => Column(
          children: [
            const SizedBox(height: 8),
            if (room.canInvite)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: const SizedBox.square(
                  dimension: 46,
                  child: Icon(Ic.invite),
                ),
                title: const Text('Добавить человека'),
                onTap: () => _add(people),
              ),
            for (final user in people)
              if (user.id != room.client.userID)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  leading: Avatar(
                    id: user.id,
                    name: user.shown,
                    photo: user.avatarUrl,
                    size: 46,
                  ),
                  title: Text(user.shown),
                  // Обычное состояние не подписываем, чтобы тревога была видна.
                  subtitle: switch (user.membership == Membership.invite
                      ? 'Приглашён'
                      : _state(user.id)) {
                    null => null,
                    final state => Text(
                      state,
                      style: Session.instance.guard.isChanged(user.id)
                          ? TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            )
                          : null,
                    ),
                  },
                  trailing: user.canKick
                      ? IconButton(
                          tooltip: 'Убрать из группы',
                          onPressed: () => unawaited(_remove(user)),
                          icon: const Icon(Ic.removePerson),
                        )
                      : const Icon(Ic.next),
                  onTap: () => _open(user),
                ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );

  /// Из группы чаще хотят позвонить или написать. Сверка кода есть там же.
  void _open(User user) {
    final id = room.client.getDirectChatFromUserId(user.id);
    final chat = id == null ? null : room.client.getRoomById(id);
    if (chat != null) return openRoomInfo(context, chat);
    // Чат ради одного взгляда на карточку не заводим: человек выбирает сам.
    final name = user.shown;
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (user.avatarUrl case final photo?)
                ListTile(
                  leading: const Icon(Ic.gallery),
                  title: const Text('Посмотреть фото'),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    if (mounted) openFace(context, name: name, photo: photo);
                  },
                ),
              ListTile(
                leading: const Icon(Ic.chat),
                title: Text('Написать: $name'),
                onTap: () async {
                  Navigator.of(sheet).pop();
                  try {
                    final chat = await Session.instance.openDirectChat(user.id);
                    if (mounted) openChat(context, chat);
                  } catch (e) {
                    Logs().w('Чат не открылся', e);
                    if (mounted) {
                      showMessage(
                        context,
                        'Не получилось открыть чат. Проверьте интернет.',
                      );
                    }
                  }
                },
              ),
              ListTile(
                leading: const Icon(Ic.verified),
                title: const Text('Сверить код'),
                onTap: () {
                  Navigator.of(sheet).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SafetyPage(person: user.id, name: name),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _state(String person) {
    final guard = Session.instance.guard;
    if (guard.isChanged(person)) return 'Ключ сменился';
    return guard.isVerified(person) ? 'Код сверен' : null;
  }
}

/// Сверка кода: единственный способ убедиться, что сервер не подменил ключи.
class SafetyPage extends StatelessWidget {
  final String person;
  final String name;
  const SafetyPage({super.key, required this.person, required this.name});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Session.instance.guard,
    builder: (context, _) {
      final guard = Session.instance.guard;
      final code = guard.codeWith(person);
      final verified = guard.isVerified(person);
      final scheme = Theme.of(context).colorScheme;
      return FormPage(
        appBar: AppBar(title: Text(name)),
        children: [
          Text(verified ? 'Код сверен' : 'Сверьте код', style: headline),
          const SizedBox(height: 12),
          Text(
            code == null
                ? 'У этого человека ещё нет ключа. Код появится, когда он '
                      'закончит регистрацию.'
                : 'Откройте этот же экран на обоих телефонах и сравните '
                      'цифры: рядом или вслух по телефону. Если они '
                      'одинаковые, вас никто не подслушивает.',
            style: const TextStyle(fontSize: 16, height: 1.45),
          ),
          if (code != null) ...[
            const SizedBox(height: 24),
            _Code(code),
            const SizedBox(height: 24),
            if (verified)
              TextButton(
                onPressed: () => guard.setVerified(person, false),
                child: const Text('Снять отметку'),
              )
            else ...[
              FilledButton(
                onPressed: () => guard.setVerified(person, true),
                child: const Text('Цифры совпали'),
              ),
              const SizedBox(height: 16),
              Text(
                'Если цифры разные, не пишите в этот чат ничего важного и '
                'сообщите тому, кто следит за сервером.',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ],
      );
    },
  );
}

class _Code extends StatelessWidget {
  final String code;
  const _Code(this.code);

  @override
  Widget build(BuildContext context) {
    final groups = code.split(' ');
    return Semantics(
      label: 'Код: $code',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(18),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            children: [
              for (var row = 0; row < 2; row++)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final group in groups.skip(row * 3).take(3))
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Text(
                          group,
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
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
  }
}

/// Встаёт вместо поля ввода, пока человек не решит, доверять ли перемене.
class TrustBanner extends StatelessWidget {
  final Room room;

  /// Сколько записанного и выбранного ждёт ответа.
  final int waiting;
  const TrustBanner(this.room, {this.waiting = 0, super.key});

  @override
  Widget build(BuildContext context) {
    final guard = Session.instance.guard;
    final trust = guard.of(room)!;
    if (trust.open) return const _OpenRoom();
    final changed = trust.changed.firstOrNull;
    if (changed == null && (trust.newcomers.length > 1 || !room.personal)) {
      // В списке все, кто будет читать, а не только новые: иначе человек,
      // которого сервер заранее выдал за знакомого, остался бы за кадром.
      final everyone = {
        ...room
            .getParticipants([Membership.join, Membership.invite])
            .map((user) => user.id),
        ...trust.newcomers,
      }..remove(room.client.userID);
      return _WhoIsHere(
        room,
        everyone,
        fresh: trust.newcomers,
        waiting: waiting,
      );
    }
    final person = changed ?? trust.newcomers.first;
    final mine = person == room.client.userID;
    final name = _name(room, person);
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      // В тёмной теме панель того же цвета, что и чат: без черты вопрос о
      // безопасности выглядит частью переписки.
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border(top: BorderSide(color: scheme.outline, width: 1.5)),
      ),
      child: SafeArea(
        top: false,
        // Крупный шрифт на маленьком экране: до кнопок можно долистать.
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                changed == null
                    ? 'Новый человек в чате: $name'
                    : mine
                    ? 'Ваш ключ шифрования сменился'
                    : '$name: новый телефон?',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                changed == null
                    ? 'Логин: ${UserId(person).localpart}. Этот человек увидит '
                          'новые сообщения. Если вы его не знаете, '
                          'ничего не пишите и спросите родных.'
                    : mine
                    ? 'Так бывает, если вы вошли на другом телефоне без '
                          'ключа восстановления. Если это были не вы, '
                          'смените пароль.'
                    : 'Позвоните по обычной связи и спросите: «Вы сейчас '
                          'заново входили в „Свои“?» Если да, всё в порядке. '
                          'Так приложение проверяет, что это не чужой '
                          'телефон. Пока сообщения не отправляются.',
                style: TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (waiting > 0) ...[
                const SizedBox(height: 8),
                Text(
                  'Ждёт отправки: $waiting. Уйдёт после вашего ответа.',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              if (changed != null && !mine)
                FilledButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SafetyPage(person: person, name: name),
                    ),
                  ),
                  child: const Text('Сверить код вместе'),
                ),
              TextButton(
                onPressed: () => changed == null
                    ? guard.acceptPerson(room, person)
                    : mine
                    ? _confirmMine(context)
                    : guard.acceptKey(person),
                child: Text(
                  changed == null
                      ? 'Я знаю этого человека'
                      : mine
                      ? 'Это мой вход'
                      : 'Спросили, всё в порядке',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _confirmMine(BuildContext context) async {
  try {
    await Session.instance.confirmMyKey();
  } on UserError catch (e) {
    if (context.mounted) showMessage(context, e.message);
  }
}

/// Первый взгляд на группу, которую создали не на этом телефоне: человек сам
/// подтверждает, что в ней только свои.
class _WhoIsHere extends StatelessWidget {
  final Room room;
  final Set<String> people;

  /// Кого в этом чате ещё не подтверждали.
  final Set<String> fresh;
  final int waiting;
  const _WhoIsHere(
    this.room,
    this.people, {
    required this.fresh,
    required this.waiting,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Помечать новых есть смысл, только когда рядом есть уже знакомые.
    final mark = fresh.length < people.length;
    // Новые идут первыми: в большой семье они не должны уйти под край.
    final sorted = people.toList()
      ..sort((a, b) {
        final first = (fresh.contains(a) ? 0 : 1) - (fresh.contains(b) ? 0 : 1);
        return first != 0 ? first : _name(room, a).compareTo(_name(room, b));
      });
    return DecoratedBox(
      // В тёмной теме панель того же цвета, что и чат: без черты она
      // выглядит частью переписки.
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border(top: BorderSide(color: scheme.outline, width: 1.5)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            // При крупном шрифте панели нужно больше места, иначе кнопка
            // ответа не поместится.
            maxHeight:
                MediaQuery.sizeOf(context).height *
                (MediaQuery.textScalerOf(context).scale(10) > 13 ? .75 : .6),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Заголовок и кнопка ответа видны всегда, сколько бы людей ни
              // было в группе. Пояснение листается вместе со списком: при
              // крупном шрифте оно иначе не оставило бы места именам.
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      mark
                          ? 'Проверьте, кто в этом чате. Новых: ${fresh.length}'
                          : 'Проверьте, кто в этом чате: ${people.length}',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                ),
              ),
              Flexible(
                child: Scrollbar(
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    primary: true,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            'Эти люди будут читать ваши сообщения здесь. '
                            'Если кого-то не знаете, ничего не пишите и '
                            'спросите родных.',
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.4,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        for (final person in sorted)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${_name(room, person)} · '
                                    '${UserId(person).localpart}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: mark && fresh.contains(person)
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                    ),
                                  ),
                                ),
                                if (mark && fresh.contains(person))
                                  Container(
                                    margin: const EdgeInsets.only(left: 8),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFFC9A8),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Text(
                                      'новый',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF0B1130),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (waiting > 0) ...[
                      Text(
                        'Ждёт отправки: $waiting. Уйдёт после вашего ответа.',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    FilledButton(
                      onPressed: () =>
                          Session.instance.guard.acceptPeople(room, fresh),
                      child: const Text('Да, здесь все свои'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OpenRoom extends StatelessWidget {
  const _OpenRoom();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      border: Border(
        top: BorderSide(
          color: Theme.of(context).colorScheme.outline,
          width: 1.5,
        ),
      ),
    ),
    child: const SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Text(
          'Этот чат не зашифрован, поэтому писать и звонить здесь нельзя. '
          'Приложение таких чатов не создаёт. Сообщите тому, кто следит за '
          'сервером, и начните новый чат кнопкой «Написать».',
          style: TextStyle(fontSize: 16, height: 1.4),
        ),
      ),
    ),
  );
}
