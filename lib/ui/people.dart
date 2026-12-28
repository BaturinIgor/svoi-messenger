import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../session.dart';
import 'chat.dart';
import 'glass.dart';
import 'widgets.dart';
import 'icons.dart';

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
  final _login = TextEditingController();

  /// Найденные по логину: с ними ещё нет общего чата.
  final _found = <Profile>[];
  String? _searchNote;
  bool _searching = false;

  Future<void> _find() async {
    final typed = _login.text.trim();
    if (typed.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _searchNote = null;
    });
    Profile? person;
    String? note;
    try {
      person = await Session.instance.findByLogin(typed);
      if (person == null) note = 'Такого логина нет. Проверьте буквы';
    } catch (e) {
      Logs().w('Поиск по логину не удался', e);
      note = 'Не получилось найти. Проверьте интернет';
    }
    if (!mounted) return;
    setState(() {
      _searching = false;
      _searchNote = note;
      if (person != null) {
        _found
          ..removeWhere((p) => p.userId == person!.userId)
          ..insert(0, person);
        _login.clear();
      }
    });
  }

  bool _group = false;
  bool _busy = false;

  @override
  void dispose() {
    _groupName.dispose();
    _login.dispose();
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
      title: BarTitle(_group ? 'Новая группа' : 'Кому написать'),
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
        final listed =
            snapshot.data ??
            (snapshot.hasError && known.isEmpty ? null : known);
        final people = listed == null
            ? null
            : [
                ..._found,
                // В группу собирают своих: чужая «Мама» с того же сервера
                // попала бы туда по ошибке. Остальных находят по логину.
                for (final p in _group ? known : listed)
                  if (!_found.any((f) => f.userId == p.userId)) p,
              ];
        final search = Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            controller: _login,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _find(),
            decoration: InputDecoration(
              labelText: 'Найти по логину',
              helperText: 'Логин родного виден у него в «Настройках»',
              errorText: _searchNote,
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                    )
                  : IconButton(
                      tooltip: 'Найти',
                      onPressed: _find,
                      icon: const Icon(Ic.search),
                    ),
            ),
          ),
        );
        if (people == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Список не загрузился.',
                  style: TextStyle(fontSize: 16),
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
            // Сначала родные, ради которых сюда пришли; поиск по логину
            // нужен редко и стоит ниже. Пока никого нет, он первый.
            if (people.isEmpty) search,
            if (people.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: Text(
                  'Здесь появятся те, с кем у вас есть чат. Чтобы написать '
                  'впервые, найдите человека по логину.',
                  style: TextStyle(fontSize: 16, height: 1.45),
                ),
              ),
            if (_group)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: TextField(
                  controller: _groupName,
                  decoration: const InputDecoration(
                    labelText: 'Название группы',
                  ),
                ),
              )
            else if (people.isNotEmpty)
              Panel(
                margin: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                children: [
                  GroupRow(
                    icon: Ic.groupAdd,
                    title: 'Создать группу',
                    onTap: () => setState(() => _group = true),
                  ),
                ],
              ),
            if (people.isNotEmpty)
              Panel(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                children: [
                  for (final person in people)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      leading: Avatar(
                        id: person.userId,
                        name: Session.nameOf(person),
                        photo: person.avatarUrl,
                        size: 48,
                      ),
                      title: Text(
                        Session.nameOf(person),
                        style: const TextStyle(fontSize: 17),
                      ),
                      subtitle: Text(person.userId.localpart),
                      trailing: !_group
                          ? null
                          : Checkbox(
                              value: _chosen.contains(person.userId),
                              onChanged: (_) => _toggle(person.userId),
                            ),
                      onTap: _group
                          ? () => _toggle(person.userId)
                          : () => _open(
                              () => Session.instance.openDirectChat(
                                person.userId,
                              ),
                            ),
                    ),
                ],
              ),
            if (people.isNotEmpty) search,
          ],
        );
      },
    ),
  );

  void _toggle(String id) => setState(
    () => _chosen.contains(id) ? _chosen.remove(id) : _chosen.add(id),
  );
}
