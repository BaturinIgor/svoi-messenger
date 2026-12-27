import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../session.dart';
import 'widgets.dart';

String _name(Room room, String person) =>
    room.unsafeGetUserFromMemoryOrFallback(UserId(person)).calcDisplayname();

void openRoomInfo(BuildContext context, Room room) {
  final peer = room.isDirectChat ? room.directChatMatrixID : null;
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => peer == null
          ? MembersPage(room)
          : SafetyPage(person: peer, name: _name(room, peer)),
    ),
  );
}

class MembersPage extends StatelessWidget {
  final Room room;
  const MembersPage(this.room, {super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(room.getLocalizedDisplayname())),
    body: FutureBuilder(
      future: room.requestParticipants(),
      builder: (context, snapshot) {
        final people = snapshot.data;
        if (people == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListenableBuilder(
          listenable: Session.instance.guard,
          builder: (context, _) => ListView(
            children: [
              for (final user in people)
                if (user.id != room.client.userID)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    leading: Avatar(
                      name: user.calcDisplayname(),
                      photo: user.avatarUrl,
                      size: 48,
                    ),
                    title: Text(user.calcDisplayname()),
                    subtitle: Text(_state(user.id)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SafetyPage(
                          person: user.id,
                          name: user.calcDisplayname(),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        );
      },
    ),
  );

  String _state(String person) {
    final guard = Session.instance.guard;
    if (guard.isChanged(person)) return 'Ключ сменился';
    return guard.isVerified(person) ? 'Код сверен' : 'Код не сверен';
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
          Text(
            verified ? 'Код сверен' : 'Сверьте код',
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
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
  const TrustBanner(this.room, {super.key});

  @override
  Widget build(BuildContext context) {
    final guard = Session.instance.guard;
    final trust = guard.of(room)!;
    final changed = trust.changed.firstOrNull;
    final person = changed ?? trust.newcomers.first;
    final mine = person == room.client.userID;
    final name = _name(room, person);
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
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
                    : '$name: сменился ключ шифрования',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                changed == null
                    ? 'Он увидит новые сообщения. Если вы его не знаете, '
                          'ничего не пишите и спросите родных.'
                    : mine
                    ? 'Так бывает, если вы вошли на другом телефоне без '
                          'ключа восстановления. Если это были не вы, '
                          'смените пароль.'
                    : 'Так бывает, если человек сменил телефон без ключа '
                          'восстановления. Спросите его обычным звонком. '
                          'Пока сообщения не отправляются.',
                style: TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              if (changed != null && !mine)
                FilledButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SafetyPage(person: person, name: name),
                    ),
                  ),
                  child: const Text('Сверить код'),
                ),
              TextButton(
                onPressed: () => changed == null
                    ? guard.acceptPerson(room, person)
                    : guard.acceptKey(person),
                child: Text(
                  changed == null
                      ? 'Я знаю этого человека'
                      : mine
                      ? 'Это был я'
                      : 'Я уже спросил, всё в порядке',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
