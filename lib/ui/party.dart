import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../calls.dart';
import '../personal.dart';
import '../session.dart';
import 'glass.dart';
import 'icons.dart';
import 'info.dart' show PresenceText, busyWithCall, okToWake;
import 'widgets.dart';

/// Кого позвать в звонок. В списке только те, с кем уже есть личный чат, даже
/// у администратора: на сервере живёт не одна семья. Остальных находят по
/// точному логину.
class PartyPage extends StatefulWidget {
  /// Зовём в уже идущий разговор, а не начинаем новый.
  final bool adding;

  /// Кто отмечен сразу: прошлый звонок повторяют теми же людьми.
  final Set<String> chosen;
  const PartyPage({super.key, this.adding = false, this.chosen = const {}});

  @override
  State<PartyPage> createState() => _PartyPageState();
}

typedef _Guest = ({String id, String name, Uri? photo, Room? room});

class _PartyPageState extends State<PartyPage> {
  /// Больше лиц на экран телефона не поместится, а канал не потянет видео.
  static const _most = 11;

  final _typed = TextEditingController();
  late final _chosen = {...widget.chosen};
  final _found = <_Guest>[];
  bool _searching = false;
  bool _busy = false;
  String? _note;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  List<_Guest> get _guests {
    final here = widget.adding ? Calls.instance.present : const <String>{};
    final known =
        [
          for (final room in Session.instance.chats)
            if (room.personal && !here.contains(room.peer))
              if (room.peer case final peer?)
                (
                  id: peer,
                  name: roomTitle(room),
                  photo: roomPhoto(room),
                  room: room,
                ),
        ]..sort((a, b) {
          // Кого позвали заранее, видно сразу, без прокрутки.
          final (first, second) = (
            widget.chosen.contains(a.id),
            widget.chosen.contains(b.id),
          );
          if (first != second) return first ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
    return [
      for (final guest in _found)
        if (!here.contains(guest.id) && !known.any((k) => k.id == guest.id))
          guest,
      ...known,
    ];
  }

  Future<void> _find() async {
    final typed = _typed.text.trim();
    if (typed.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _note = null;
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
      _note = note;
      if (person == null) return;
      final id = person.userId;
      if (!_guests.any((g) => g.id == id)) {
        _found.insert(0, (
          id: id,
          name: Session.nameOf(person),
          photo: person.avatarUrl,
          room: null,
        ));
      }
      if (_guests.any((g) => g.id == id)) _choose(id, true);
      _typed.clear();
    });
  }

  void _choose(String id, bool on) {
    if (on && _chosen.length >= _most) {
      return showMessage(context, 'В звонок можно позвать до $_most человек');
    }
    on ? _chosen.add(id) : _chosen.remove(id);
  }

  Future<void> _go({required bool video}) async {
    if (_busy || _chosen.isEmpty) return;
    setState(() => _busy = true);
    try {
      final rooms = [
        for (final guest in _guests)
          if (_chosen.contains(guest.id))
            guest.room ?? await Session.instance.openDirectChat(guest.id),
      ];
      if (!mounted) return;
      if (!await okToWake(context, rooms)) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      if (!mounted) return;
      if (!widget.adding && busyWithCall(context)) {
        return setState(() => _busy = false);
      }
      Navigator.pop(context);
      if (widget.adding) {
        Calls.instance.restore();
        await Calls.instance.invite(rooms);
      } else {
        await Calls.instance.startWith(rooms, video: video);
      }
    } catch (e) {
      Logs().w('Групповой звонок не начался', e);
      if (!mounted) return;
      setState(() => _busy = false);
      showMessage(context, 'Не получилось позвонить. Проверьте интернет.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final query = _typed.text.trim().toLowerCase();
    final guests = _guests;
    final shown = [
      for (final guest in guests)
        if (query.isEmpty ||
            guest.name.toLowerCase().contains(query) ||
            UserId(guest.id).localpart
                .toLowerCase()
                .contains(query.replaceFirst('@', '')))
          guest,
    ];
    return Scaffold(
      appBar: AppBar(
        title: BarTitle(
          widget.adding ? 'Добавить в звонок' : 'Групповой звонок',
        ),
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: widget.adding
            ? FilledButton(
                onPressed: _chosen.isEmpty || _busy
                    ? null
                    : () => unawaited(_go(video: false)),
                child: Text(
                  _chosen.length > 1 ? 'Позвать: ${_chosen.length}' : 'Позвать',
                ),
              )
            : Row(
                children: [
                  Expanded(
                    child: _button(
                      Ic.call,
                      _chosen.length > 1
                          ? 'Звонок: ${_chosen.length}'
                          : 'Звонок',
                      video: false,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _button(
                      Ic.video,
                      _chosen.length > 1 ? 'Видео: ${_chosen.length}' : 'Видео',
                      video: true,
                    ),
                  ),
                ],
              ),
      ),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              controller: _typed,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() => _note = null),
              onSubmitted: (_) => _find(),
              decoration: InputDecoration(
                hintText: 'Имя или логин',
                errorText: _note,
                prefixIcon: const Icon(Ic.search),
              ),
            ),
          ),
          if (shown.isNotEmpty)
            Panel(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              children: [for (final guest in shown) _row(scheme, guest)],
            ),
          if (query.isNotEmpty &&
              !shown.any((g) => UserId(g.id).localpart == query))
            Panel(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              children: [
                GroupRow(
                  icon: Ic.search,
                  title: _searching
                      ? 'Ищем…'
                      : 'Найти логин «${query.replaceFirst('@', '')}»',
                  onTap: _searching ? null : () => unawaited(_find()),
                ),
              ],
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 2, 28, 0),
            child: Text(
              guests.isEmpty
                  ? (widget.adding
                        ? 'Все, с кем у вас есть чат, уже в разговоре. Кого-то '
                              'ещё можно найти по логину.'
                        : 'Здесь появятся те, с кем у вас есть чат. Остальных '
                              'можно найти по логину.')
                  : 'Телефон зазвонит только у тех, кого вы отметили. Группа '
                        'в чатах не появится.',
              style: TextStyle(
                fontSize: 14,
                height: 1.4,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _button(IconData icon, String label, {required bool video}) =>
      FilledButton.icon(
        onPressed: _chosen.isEmpty || _busy
            ? null
            : () => unawaited(_go(video: video)),
        icon: Icon(icon, size: 21),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        label: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
      );

  Widget _row(ColorScheme scheme, _Guest guest) {
    final on = _chosen.contains(guest.id);
    final big = MediaQuery.textScalerOf(context).scale(10) > 13;
    return MergeSemantics(
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 3, 6, 3),
        horizontalTitleGap: big ? 10 : 14,
        leading: Avatar(
          id: guest.id,
          name: guest.name,
          photo: guest.photo,
          size: big ? 38 : 46,
        ),
        title: Text(
          guest.name,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        subtitle: guest.room == null
            ? Text(UserId(guest.id).localpart)
            : PresenceText(
                guest.id,
                color: scheme.onSurfaceVariant,
                stacked: true,
              ),
        trailing: Checkbox(
          value: on,
          visualDensity: VisualDensity.compact,
          shape: const CircleBorder(),
          onChanged: (_) => setState(() => _choose(guest.id, !on)),
        ),
        onTap: () => setState(() => _choose(guest.id, !on)),
      ),
    );
  }
}
