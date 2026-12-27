import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../session.dart';
import 'chat.dart';
import 'widgets.dart';

/// Выбор родных: один человек открывает личный чат, несколько собирают группу.
class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key});

  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  late Future<List<Profile>> _people = Session.instance.people();
  final _groupName = TextEditingController(text: 'Семья');
  final _chosen = <String>{};
  bool _group = false;
  bool _busy = false;

  @override
  void dispose() {
    _groupName.dispose();
    super.dispose();
  }

  Future<void> _open(Future<Room> Function() create) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final room = await create();
      if (!mounted) return;
      Navigator.of(context).pop();
      openChat(context, room);
    } catch (e) {
      Logs().w('Чат не создан', e);
      if (!mounted) return;
      setState(() => _busy = false);
      showMessage(context, 'Не получилось открыть чат. Проверьте интернет.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_group ? 'Новая группа' : 'Кому написать'),
      bottom: _busy
          ? const PreferredSize(
              preferredSize: Size.fromHeight(3),
              child: LinearProgressIndicator(minHeight: 3),
            )
          : null,
    ),
    bottomNavigationBar: !_group
        ? null
        : SafeArea(
            minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: FilledButton(
              onPressed: _chosen.isEmpty || _busy
                  ? null
                  : () => _open(
                      () => Session.instance.createGroup(
                        _groupName.text.trim().isEmpty
                            ? 'Семья'
                            : _groupName.text.trim(),
                        _chosen.toList(),
                      ),
                    ),
              child: const Text('Создать группу'),
            ),
          ),
    body: FutureBuilder(
      future: _people,
      builder: (context, snapshot) {
        final known = Session.instance.knownPeople;
        if (snapshot.connectionState != ConnectionState.done && known.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        final people =
            snapshot.data ??
            (snapshot.hasError && known.isEmpty ? null : known);
        if (people == null || people.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  people == null
                      ? 'Список не загрузился.'
                      : 'Пока здесь только вы. Пригласите родных.',
                  style: const TextStyle(fontSize: 16),
                ),
                TextButton(
                  onPressed: () =>
                      setState(() => _people = Session.instance.people()),
                  child: const Text('Обновить'),
                ),
              ],
            ),
          );
        }
        return ListView(
          children: [
            if (_group)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: TextField(
                  controller: _groupName,
                  decoration: const InputDecoration(
                    labelText: 'Название группы',
                  ),
                ),
              )
            else
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                leading: const SizedBox.square(
                  dimension: 48,
                  child: Icon(Icons.group_add_outlined, size: 28),
                ),
                title: const Text('Создать группу'),
                onTap: () => setState(() => _group = true),
              ),
            for (final person in people)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                leading: Avatar(
                  name: Session.nameOf(person),
                  photo: person.avatarUrl,
                  size: 48,
                ),
                title: Text(
                  Session.nameOf(person),
                  style: const TextStyle(fontSize: 17),
                ),
                trailing: !_group
                    ? null
                    : Checkbox(
                        value: _chosen.contains(person.userId),
                        onChanged: (_) => _toggle(person.userId),
                      ),
                onTap: _group
                    ? () => _toggle(person.userId)
                    : () => _open(
                        () => Session.instance.openDirectChat(person.userId),
                      ),
              ),
          ],
        );
      },
    ),
  );

  void _toggle(String id) => setState(
    () => _chosen.contains(id) ? _chosen.remove(id) : _chosen.add(id),
  );
}
