import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../personal.dart';
import '../arrivals.dart';
import '../calls.dart';
import '../guard.dart' show Origin;
import '../phone.dart';
import '../prefs.dart';
import '../quiet.dart';
import '../session.dart';
import '../touch.dart';
import 'attachments.dart' show VoiceLine;
import 'chat.dart';
import 'glass.dart';
import 'info.dart'
    show PresenceText, toggleQuiet, quietLine, startCall, busyWithCall;
import 'party.dart';
import 'people.dart';
import 'profile.dart';
import 'scene.dart';
import 'theme.dart';
import 'ticks.dart';
import 'widgets.dart';
import 'icons.dart';
import 'news.dart';

/// Главный экран: четыре раздела и парящая панель внизу.
class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key});

  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  int _tab = Prefs.instance.startTab;
  String _query = '';
  final _search = TextEditingController();
  final _focus = FocusNode();
  bool _searching = false;

  /// Режим «Изм.»: касание строки открывает её меню, а не чат.
  bool _editing = false;

  /// Выбранная папка: 0 «Все», 1 «Личные», 2 «Группы», дальше свои.
  int _folder = 0;

  /// Обновление ставится и без перезапуска телефона, а свёрнутое приложение
  /// живёт долго: проверяем и при возвращении.
  late final _back = AppLifecycleListener(onResume: _offerNews);
  void _offerNews() => Timer(const Duration(milliseconds: 700), () {
    if (mounted) unawaited(offerNews(context));
  });

  @override
  void initState() {
    super.initState();
    _back;
    _offerNews();
  }

  @override
  void dispose() {
    _back.dispose();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Для кого имя уже спрошено.
  final _asked = <String>{};

  /// После запуска в памяти есть не все участники: пока имя не прочитано,
  /// вместо «Мама» стоял бы её логин.
  Future<void> _loadNames(List<Room> rooms) async {
    for (final room in rooms) {
      final peer = room.peer;
      if (peer == null ||
          room.getState(EventTypes.RoomMember, peer) != null ||
          !_asked.add(room.id)) {
        continue;
      }
      try {
        await room.requestUser(UserId(peer), ignoreErrors: true);
        if (mounted) setState(() {});
      } catch (e) {
        Logs().w('Имя не прочитано', e);
      }
    }
  }

  void _go(int tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (tab == _tab && !_searching) return;
    unawaited(Touch.click());
    setState(() {
      _tab = tab;
      _editing = false;
    });
    _closeSearch();
  }

  void _openSearch() {
    setState(() {
      _tab = 0;
      _editing = false;
      _searching = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void _closeSearch() {
    if (!_searching) return;
    _focus.unfocus();
    setState(() {
      _searching = false;
      _query = '';
      _search.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final client = Session.instance.client;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return AnnotatedRegion(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      // «Назад» из других разделов ведёт в «Чаты», а не прочь из приложения.
      child: PopScope(
        canPop: _tab == 0 && !_searching,
        onPopInvokedWithResult: (popped, _) {
          if (popped) return;
          _searching ? _closeSearch() : _go(0);
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          body: StreamBuilder(
            stream: client.onSync.stream,
            builder: (context, _) {
              final rooms = Session.instance.chats;
              unawaited(_loadNames(rooms));
              final unread = rooms
                  .where(
                    (r) =>
                        (r.notificationCount > 0 || r.markedUnread) &&
                        !Quiet.isMuted(r),
                  )
                  .length;
              return Stack(
                children: [
                  const Dawn(),
                  IndexedStack(
                    index: _tab,
                    children: [
                      // Скрытые разделы не должны ничего крутить: из-за этого
                      // весь экран рисовался заново без остановки.
                      for (final (i, page) in <Widget>[
                        ListenableBuilder(
                          listenable: Listenable.merge([
                            Prefs.instance,
                            Arrivals.instance,
                          ]),
                          builder: (context, _) => _chats(context, rooms),
                        ),
                        _CallsTab(rooms, shown: _tab == 1),
                        _KinTab(rooms),
                        const ProfilePage(),
                      ].indexed)
                        TickerMode(enabled: i == _tab, child: page),
                    ],
                  ),
                  // Под панелью список тает: строки не торчат обрезками.
                  if (!keyboard && !_searching)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: MediaQuery.paddingOf(context).bottom + 104,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0, .6, 1],
                              colors: [
                                for (final part in const [0.0, .8, 1.0])
                                  Theme.of(context).scaffoldBackgroundColor
                                      .withValues(alpha: part),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (!keyboard && !_searching)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 10,
                      child: SafeArea(
                        child: Center(
                          child: GlassTabs(
                            index: _tab,
                            onChanged: _go,
                            onSearch: _openSearch,
                            badges: [unread, 0, 0, 0],
                            tabs: const [
                              (Ic.chatLine, Ic.chat, 'Чаты'),
                              (Ic.callLine, Ic.call, 'Звонки'),
                              (Ic.peopleLine, Ic.people, 'Родные'),
                              (Ic.settingsLine, Ic.settings, 'Настройки'),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _searchField(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
    child: Row(
      children: [
        Expanded(
          child: Glass(
            radius: 24,
            child: TextField(
              controller: _search,
              focusNode: _focus,
              onChanged: (text) => setState(() => _query = text),
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: 'Поиск',
                filled: false,
                prefixIcon: Icon(Ic.search),
                contentPadding: EdgeInsets.symmetric(vertical: 13),
                border: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
          ),
        ),
        TextButton(onPressed: _closeSearch, child: const Text('Отмена')),
      ],
    ),
  );

  bool _opening = false;

  /// Родной, с которым чата ещё нет: он заведётся по касанию.
  Widget _newcomer(Profile person) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    leading: Avatar(
      id: person.userId,
      name: Session.nameOf(person),
      photo: person.avatarUrl,
    ),
    title: Text(
      Session.nameOf(person),
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
    ),
    subtitle: const Text('Начать разговор'),
    onTap: () async {
      if (_opening) return;
      _opening = true;
      try {
        final room = await Session.instance.openDirectChat(person.userId);
        if (mounted) openChat(context, room);
      } catch (_) {
        if (mounted) showMessage(context, 'Не получилось. Проверьте интернет.');
      } finally {
        _opening = false;
      }
    },
  );

  Widget _chats(BuildContext context, List<Room> all) {
    final scheme = Theme.of(context).colorScheme;
    final query = _query.trim().toLowerCase();
    final folders = _Folders.of(all);
    final folder = _folder < folders.length ? _folder : 0;
    final rooms = [
      for (final r in all)
        if (_searching
            ? roomTitle(r).toLowerCase().contains(query)
            : folders[folder].has(r))
          r,
    ];
    final others = [
      if (_searching && query.isNotEmpty)
        for (final p in Session.instance.knownPeople)
          if (Session.nameOf(p).toLowerCase().contains(query) &&
              !all.any((r) => r.personal && r.peer == p.userId))
            p,
    ];
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          if (_searching)
            _searchField(context)
          else ...[
            _Head(
              'Свои',
              left: all.isEmpty
                  ? null
                  : GlassWord(
                      _editing ? 'Готово' : 'Изм.',
                      onTap: () => setState(() => _editing = !_editing),
                    ),
              right: GlassButton(
                Ic.compose,
                tooltip: 'Написать',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const PeoplePage()),
                ),
              ),
            ),
            if (folders.length > 1)
              _Folders(
                folders: folders,
                index: folder,
                rooms: all,
                onChanged: (i) => setState(() => _folder = i),
              ),
          ],
          const ConnectionLine(),
          const NoticeLine(),
          const VoiceLine(),
          Expanded(
            child: all.isEmpty
                ? const _Empty()
                : rooms.isEmpty && others.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      _searching
                          ? 'Никого не нашлось. Проверьте, как написано имя.'
                          : 'В этой папке пока пусто. Откройте «Все», '
                                'нажмите «Изм.», выберите чат и «Добавить '
                                'в папку».',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.4,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : _Melting(
                    child: ListView.builder(
                      padding: const EdgeInsets.only(top: 8, bottom: 110),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: rooms.length + others.length,
                      itemBuilder: (context, i) => i < rooms.length
                          ? _Cell(
                              key: ValueKey(rooms[i].id),
                              first:
                                  i == 0 ||
                                  rooms[i].isFavourite !=
                                      rooms[i - 1].isFavourite,
                              last:
                                  i == rooms.length - 1 ||
                                  rooms[i].isFavourite !=
                                      rooms[i + 1].isFavourite,
                              child: _ChatRow(rooms[i], editing: _editing),
                            )
                          : _Cell(
                              key: ValueKey(others[i - rooms.length].userId),
                              first: i == rooms.length,
                              last: i == rooms.length + others.length - 1,
                              child: _newcomer(others[i - rooms.length]),
                            ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Папка списка чатов.
class _Folder {
  final String name;
  final bool Function(Room room) has;

  /// Своя папка: её можно переименовать и убрать.
  final int? own;
  const _Folder(this.name, this.has, {this.own});
}

/// Ряд папок под заголовком.
class _Folders extends StatelessWidget {
  final List<_Folder> folders;
  final int index;
  final List<Room> rooms;
  final ValueChanged<int> onChanged;
  const _Folders({
    required this.folders,
    required this.index,
    required this.rooms,
    required this.onChanged,
  });

  /// «Личные» и «Группы» появляются, когда есть и те и другие.
  static List<_Folder> of(List<Room> rooms) {
    final mixed = rooms.any((r) => r.personal) && rooms.any((r) => !r.personal);
    return [
      _Folder('Все', (_) => true),
      if (mixed) ...[
        _Folder('Личные', (r) => r.personal),
        _Folder('Группы', (r) => !r.personal),
      ],
      for (final (i, f) in Prefs.instance.folders.indexed)
        _Folder(f.name, (r) => f.rooms.contains(r.id), own: i),
    ];
  }

  Future<void> _edit(
    BuildContext context,
    int own,
  ) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SheetBody(
      children: [
        ListTile(
          leading: const Icon(Ic.edit),
          title: const Text('Переименовать папку'),
          onTap: () async {
            Navigator.pop(sheet);
            final old = Prefs.instance.folders[own];
            final name = await askFolderName(context, old.name);
            if (name == null) return;
            Prefs.instance.change(
              () =>
                  Prefs.instance.folders[own] = (name: name, rooms: old.rooms),
            );
          },
        ),
        ListTile(
          leading: Icon(Ic.trash, color: Theme.of(context).colorScheme.error),
          title: const Text('Убрать папку'),
          subtitle: const Text('Чаты останутся в списке'),
          onTap: () {
            Navigator.pop(sheet);
            onChanged(0);
            Prefs.instance.change(() => Prefs.instance.folders.removeAt(own));
          },
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
        child: Glass(
          radius: 24,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                for (final (i, f) in folders.indexed)
                  Semantics(
                    button: true,
                    selected: i == index,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => onChanged(i),
                      onLongPress: f.own == null
                          ? null
                          : () => unawaited(_edit(context, f.own!)),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        constraints: const BoxConstraints(minHeight: 40),
                        padding: const EdgeInsets.symmetric(horizontal: 15),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          color: scheme.primary.withValues(
                            alpha: i == index ? .14 : 0,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              f.name,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: i == index
                                    ? chosenInk(scheme)
                                    : scheme.onSurface,
                              ),
                            ),
                            if (_unread(f) case final n when n > 0)
                              Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: _Count(n, small: true),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  int _unread(_Folder f) => rooms
      .where(
        (r) =>
            (r.notificationCount > 0 || r.markedUnread) &&
            !Quiet.isMuted(r) &&
            f.has(r),
      )
      .length;
}

Future<String?> askFolderName(BuildContext context, [String now = '']) async {
  final field = TextEditingController(text: now);
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(now.isEmpty ? 'Новая папка' : 'Название папки'),
      content: TextField(
        controller: field,
        autofocus: true,
        maxLength: 16,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Например, Алматы'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, field.text.trim()),
          child: const Text('Сохранить'),
        ),
      ],
    ),
  );
  return name == null || name.isEmpty ? null : name;
}

/// Синий кружок с числом непрочитанного.
class _Count extends StatelessWidget {
  final int count;
  final bool muted;
  final bool small;
  const _Count(this.count, {this.muted = false, this.small = false});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      constraints: BoxConstraints(
        minWidth: small ? 19 : 23,
        minHeight: small ? 19 : 23,
      ),
      padding: EdgeInsets.symmetric(horizontal: small ? 5 : 7),
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        gradient: muted ? null : shine(Prefs.instance.bubbleColor),
        color: !muted
            ? null
            : dark
            ? const Color(0xFF5B5B60)
            : const Color(0xFF85858C),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          '$count',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: small ? 12 : 14,
            height: 1.35,
            fontWeight: FontWeight.w500,
            fontFeatures: steadyDigits,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

/// Шапка раздела: слово по центру и стеклянные кнопки по краям.
/// Список уходит под шапку мягко, а не срезается прямой линией.
class _Melting extends StatelessWidget {
  final Widget child;
  const _Melting({required this.child});

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (box) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [Color(0x00000000), Color(0xFF000000)],
      stops: [0, (12 / box.height).clamp(0, 1)],
    ).createShader(box),
    child: child,
  );
}

class _Head extends StatelessWidget {
  final String text;
  final Widget? left;
  final Widget? right;
  const _Head(this.text, {this.left, this.right});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 10, 14, 8),
    child: Row(
      children: [
        // Заголовок стоит на одной высоте и там, где рядом нет кнопок.
        const SizedBox(height: 48),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textScaler: MediaQuery.textScalerOf(context)
                .clamp(maxScaleFactor: 1.2),
            style: TextStyle(
              fontSize: 33,
              height: 1.15,
              fontWeight: FontWeight.w700,
              letterSpacing: -1.1,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
        ?left,
        if (left != null && right != null) const SizedBox(width: 8),
        ?right,
      ],
    ),
  );
}

/// Раздел «Звонки»: последние звонки, «перезвонить» в одно касание.
/// Строка журнала. У группового звонка без группы «конец» лежит в личном чате
/// каждого, кого звали: в журнале это одна строка со всеми [rooms].
typedef _Logged = ({Event call, bool without, List<Room> rooms});

class _CallsTab extends StatefulWidget {
  final List<Room> rooms;
  final bool shown;
  const _CallsTab(this.rooms, {required this.shown});

  @override
  State<_CallsTab> createState() => _CallsTabState();
}

class _CallsTabState extends State<_CallsTab> {
  List<_Logged>? _calls;
  bool _loading = false;
  DateTime _loaded = DateTime(2000);
  Timer? _after;
  bool _talking = false;

  @override
  void initState() {
    super.initState();
    Calls.instance.addListener(_onCall);
  }

  @override
  void dispose() {
    Calls.instance.removeListener(_onCall);
    _after?.cancel();
    super.dispose();
  }

  /// Звонок закончился: он появится в журнале, когда ляжет в память телефона.
  void _onCall() {
    final now = Calls.instance.current != null;
    if (now == _talking) return;
    _talking = now;
    if (now) return;
    _after?.cancel();
    _after = Timer(const Duration(seconds: 2), () => unawaited(_load()));
  }

  @override
  void didUpdateWidget(_CallsTab old) {
    super.didUpdateWidget(old);
    final stale = DateTime.now().difference(_loaded).inSeconds > 20;
    if (widget.shown && (!old.shown || stale)) unawaited(_load());
  }

  /// Звонки лежат в переписке, отдельного журнала нет: берём последние
  /// события каждого чата из памяти телефона.
  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final client = Session.instance.client;
      final guard = Session.instance.guard;
      final found = <Event>[];
      // Звонки, начало которых ещё в памяти, и те, в которые я входил.
      final started = <Object?>{};
      final joined = <Object?>{};
      for (final room in widget.rooms) {
        final events = await client.database.getEventList(room, limit: 80);
        for (final event in events) {
          final id = event.content['call_id'];
          if (event.type == CallEvents.end) found.add(event);
          if (event.type == CallEvents.start) started.add(id);
          if (event.type == CallEvents.join &&
              event.senderId == client.userID) {
            joined.add(id);
          }
        }
      }
      found.sort((a, b) => b.originServerTs.compareTo(a.originServerTs));
      final calls = <_Logged>[];
      final parties = <Object?, int>{};
      for (final call in found) {
        if (calls.length >= 40) break;
        // Поддельный звонок в чате скрыт, в журнале ему тоже не место.
        if (await guard.origin(call) == Origin.fake) continue;
        final id = call.content['call_id'];
        if (call.content['group'] == true && callIsMine(call) == true) {
          if (parties[id] case final at?) {
            final before = calls[at];
            if (before.rooms.contains(call.room)) continue;
            // Говорит о звонке тот гость, с кем поговорили.
            final talked =
                call.content['reason'] == 'ended' &&
                before.call.content['reason'] != 'ended';
            calls[at] = (
              call: talked ? call : before.call,
              without: false,
              rooms: [...before.rooms, call.room],
            );
            continue;
          }
          parties[id] = calls.length;
        }
        calls.add((
          rooms: [call.room],
          call: call,
          without:
              !call.room.personal &&
              callIsMine(call) == false &&
              (call.content.tryGet<int>('seconds') ?? 0) > 0 &&
              started.contains(id) &&
              !joined.contains(id),
        ));
      }
      _loaded = DateTime.now();
      if (mounted) setState(() => _calls = calls);
    } catch (e) {
      Logs().w('Журнал звонков не прочитан', e);
      if (mounted) setState(() => _calls ??= const []);
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final calls = _calls;
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Head('Звонки'),
          const ConnectionLine(),
          Panel(
            margin: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            children: [
              GroupRow(
                icon: Ic.groupAdd,
                title: 'Групповой звонок',
                subtitle: 'Выберите, кого позвать',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const PartyPage()),
                ),
              ),
            ],
          ),
          Expanded(
            child: calls == null
                ? Center(
                    child: widget.shown
                        ? const CircularProgressIndicator()
                        : null,
                  )
                : calls.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'Звонков пока не было. Откройте «Родные» и нажмите на '
                      'трубку рядом с именем.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.4,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : _Melting(
                    child: ListView(
                      padding: const EdgeInsets.only(top: 8, bottom: 110),
                      children: [
                        for (final (:call, :without, :rooms) in calls)
                          _CallRow(call, without: without, rooms: rooms),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Два лица внахлёст: звонок нескольким людям.
class _Pair extends StatelessWidget {
  final List<Room> rooms;
  final double size;
  const _Pair(this.rooms, {required this.size});

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(
      children: [
        for (final (i, room) in rooms.take(2).indexed)
          Align(
            alignment: i == 0 ? Alignment.topLeft : Alignment.bottomRight,
            child: Avatar(
              id: room.peer ?? room.id,
              name: roomTitle(room),
              photo: roomPhoto(room),
              size: size * .66,
            ),
          ),
      ],
    ),
  );
}

class _CallRow extends StatelessWidget {
  final Event call;

  /// Группа поговорила, а я в звонок не входил.
  final bool without;
  final List<Room> rooms;
  const _CallRow(this.call, {required this.without, required this.rooms});

  /// Групповой звонок собирал другой человек: здесь виден только он.
  bool get _guest =>
      rooms.length == 1 &&
      rooms.first.personal &&
      call.content['group'] == true &&
      Calls.instance.ongoingIn(rooms.first) == null;

  /// Нескольким сразу одним касанием не звоним: сначала видно, кому.
  Future<void> _again(BuildContext context, {required bool video}) async {
    if (rooms.length == 1 && !_guest) {
      return startCall(context, rooms.first, video: video);
    }
    if (busyWithCall(context)) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PartyPage(chosen: {for (final r in rooms) ?r.peer}),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final room = call.room;
    final party = rooms.length > 1;
    final name = rooms.map(roomTitle).join(', ');
    final video = call.content['video'] == true;
    final mine = callIsMine(call);
    final missed = without || callMissed(call);
    // При крупном шрифте строка в одну линию обрезалась бы на полуслове.
    final big = MediaQuery.textScalerOf(context).scale(10) > 13;
    final time = Text(
      shortTime(call.originServerTs),
      style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
    );
    final seconds = call.content.tryGet<int>('seconds') ?? 0;
    return InkWell(
      // У звонка нескольким людям одного чата нет: касание зовёт их снова.
      onTap: () => party
          ? unawaited(
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      PartyPage(chosen: {for (final r in rooms) ?r.peer}),
                ),
              ),
            )
          : openChat(context, room),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 9, 12, 9),
        child: Row(
          children: [
            SizedBox(
              width: big ? 44 : 60,
              child: Center(
                child: party
                    ? _Pair(rooms, size: big ? 44 : 52)
                    : Avatar(
                        id: room.peer ?? room.id,
                        name: name,
                        photo: roomPhoto(room),
                        size: big ? 44 : 52,
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: big ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: missed ? scheme.error : scheme.onSurface,
                          ),
                        ),
                      ),
                      if (!big) ...[const SizedBox(width: 8), time],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (missed || mine != null) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            missed
                                ? Ic.callMissed
                                : mine!
                                ? Ic.callOut
                                : Ic.callIn,
                            size: 16,
                            semanticLabel: missed
                                ? null
                                : mine!
                                ? 'Исходящий'
                                : 'Входящий',
                            color: missed
                                ? scheme.error
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          without
                              ? 'Поговорили без вас, ${duration(seconds)}'
                              : callSummary(call),
                          maxLines: big ? 3 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  // Имени нужна вся ширина: крупным шрифтом оно рвалось.
                  if (big) ...[const SizedBox(height: 2), time],
                ],
              ),
            ),
            const SizedBox(width: 8),
            SoftButton(
              video ? Ic.video : Ic.call,
              tooltip: party
                  ? 'Позвать тех же'
                  : _guest
                  ? 'Выбрать, кого позвать'
                  : video
                  ? 'Перезвонить по видео'
                  : 'Перезвонить',
              onTap: () => unawaited(_again(context, video: video)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Раздел «Родные»: касание строки открывает чат, трубка сразу звонит. Чат с
/// человеком заводится сам, когда понадобится.
class _KinTab extends StatefulWidget {
  final List<Room> rooms;
  const _KinTab(this.rooms);

  @override
  State<_KinTab> createState() => _KinTabState();
}

class _KinTabState extends State<_KinTab> with WidgetsBindingObserver {
  List<Profile> _people = Session.instance.knownPeople;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    _again?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  @override
  void didUpdateWidget(_KinTab old) {
    super.didUpdateWidget(old);
    // Новый чат часто значит, что в семью вошёл новый человек.
    if (old.rooms.length != widget.rooms.length) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final people = await Session.instance.people(everyone: false);
      if (mounted) setState(() => _people = people);
    } catch (_) {
      // Без связи останутся те, с кем уже есть чат, остальные чуть позже.
      _again?.cancel();
      _again = Timer(const Duration(seconds: 20), () => unawaited(_load()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final known = {
      for (final r in widget.rooms)
        if (r.personal) r.peer ?? r.id: r,
    };
    // Порядок по имени, а не по последнему сообщению: лицо всегда там же, где
    // его запомнила рука.
    final faces = [
      for (final MapEntry(key: id, value: room) in known.entries)
        _Kin(id, roomTitle(room), roomPhoto(room), room),
      for (final p in _people)
        if (!known.containsKey(p.userId))
          _Kin(p.userId, Session.nameOf(p), p.avatarUrl, null),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _Head(
            'Родные',
            right: GlassButton(
              Ic.invite,
              tooltip: 'Найти по логину',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const PeoplePage()),
              ),
            ),
          ),
          const ConnectionLine(),
          Expanded(
            child: faces.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'Здесь будут родные, с которыми у вас есть чат. '
                      'Нажмите на человечка с плюсом, чтобы найти их по '
                      'логину.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.4,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : _Melting(
                    child: ListView(
                      padding: const EdgeInsets.only(top: 8, bottom: 110),
                      children: [for (final kin in faces) _row(context, kin)],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, _Kin kin) {
    final scheme = Theme.of(context).colorScheme;
    final big = MediaQuery.textScalerOf(context).scale(10) > 13;
    return InkWell(
      onTap: () => unawaited(_with(kin, (room) => openChat(context, room))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 9, 12, 9),
        child: Row(
          children: [
            // Имена во всех разделах начинаются на одной линии.
            SizedBox(
              width: big ? 44 : 60,
              child: Center(
                child: Avatar(
                  id: kin.id,
                  name: kin.name,
                  photo: kin.photo,
                  size: big ? 44 : 52,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    kin.name,
                    maxLines: big ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.3,
                    ),
                  ),
                  const SizedBox(height: 1),
                  PresenceText(
                    kin.id,
                    color: scheme.onSurfaceVariant,
                    stacked: true,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SoftButton(
              Ic.call,
              tooltip: 'Позвонить: ${kin.name}',
              onTap: () => unawaited(
                _with(kin, (room) => startCall(context, room, video: false)),
              ),
            ),
            // Крупному имени нужно место: видео есть в карточке и в чате.
            if (!big)
              SoftButton(
                Ic.video,
                tooltip: 'Видео: ${kin.name}',
                onTap: () => unawaited(
                  _with(kin, (room) => startCall(context, room, video: true)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Чат заводится, только когда человек действительно звонит или пишет.
  Future<void> _with(_Kin kin, void Function(Room room) action) async {
    if (_opening) return;
    _opening = true;
    if (kin.room == null) showMessage(context, 'Открываем чат…');
    try {
      final room = kin.room ?? await Session.instance.openDirectChat(kin.id);
      if (mounted) action(room);
    } catch (_) {
      if (mounted) showMessage(context, 'Не получилось. Проверьте интернет.');
    } finally {
      _opening = false;
    }
  }

  bool _opening = false;
}

/// Родной человек. Чата с ним может ещё не быть.
class _Kin {
  final String id;
  final String name;
  final Uri? photo;
  final Room? room;
  const _Kin(this.id, this.name, this.photo, this.room);
}

/// Строка «Нет связи» под заголовком, пока сервер недоступен.
class ConnectionLine extends StatelessWidget {
  const ConnectionLine({super.key});

  // Между попытками приходят и другие состояния. Полоса ждёт удачной, иначе
  // она мигала бы.
  static bool offline = false;

  static final _offline = Session.instance.client.onSyncStatus.stream
      .where(
        (s) => s.status == SyncStatus.error || s.status == SyncStatus.finished,
      )
      .map((s) => offline = s.status == SyncStatus.error)
      .distinct()
      .asBroadcastStream();

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: _offline,
    builder: (context, snapshot) {
      final offline = snapshot.data ?? false;
      return AnimatedSize(
        duration: const Duration(milliseconds: 200),
        child: !offline
            ? const SizedBox(width: double.infinity)
            : Container(
                width: double.infinity,
                color: Theme.of(context).colorScheme.errorContainer,
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Semantics(
                  liveRegion: true,
                  child: const Text(
                    'Нет связи с сервером, пробуем снова',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
      );
    },
  );
}

/// Без разрешений человек не узнает ни о сообщении, ни о звонке, и сам об
/// этом не догадается.
class NoticeLine extends StatefulWidget {
  const NoticeLine({super.key});

  @override
  State<NoticeLine> createState() => _NoticeLineState();
}

class _NoticeLineState extends State<NoticeLine> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(Phone.instance.look());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(Phone.instance.look());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Phone.instance.trouble, Session.instance]),
    builder: (context, _) {
      final session = Session.instance;
      final phone = Phone.instance.trouble.value;
      // Телефон, который молчит, и ключ, без которого пропадёт история, не
      // заслоняют друг друга: показываем обе строки. Беды помягче уступают
      // ключу, чтобы строк не стало три.
      final loud = phone == 'off' || phone == 'screen';
      final troubles = [
        if (loud) phone,
        if (session.keyPending) 'key' else if (!loud) phone,
      ];
      return AnimatedSize(
        duration: const Duration(milliseconds: 200),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: double.infinity),
            for (final trouble in troubles) _line(context, trouble),
          ],
        ),
      );
    },
  );

  Widget _line(BuildContext context, String? trouble) {
    final session = Session.instance;
    final scheme = Theme.of(context).colorScheme;
    final text = switch (trouble) {
      'off' => 'Уведомления выключены: вы не узнаете о сообщениях',
      'screen' => 'Звонок не покажется на заблокированном экране',
      'key' => 'Ключ восстановления ещё не сохранён',
      'server' => 'Закрытый телефон пока не зазвонит: сервер не ответил',
      'battery' => 'Телефон экономит заряд: звонки могут опаздывать',
      _ => null,
    };
    if (text == null) return const SizedBox.shrink();
    return Material(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.only(left: 20, right: 8),
        child: Builder(
          builder: (context) {
            final words = Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                text,
                style: TextStyle(color: scheme.onSecondaryContainer),
              ),
            );
            final button = TextButton(
              onPressed: () => trouble == 'key'
                  ? session.showKeyAgain()
                  : unawaited(Phone.instance.fix()),
              child: Text(switch (trouble) {
                'server' => 'Повторить',
                'key' => 'Сохранить',
                _ => 'Исправить',
              }),
            );
            // Рядом с кнопкой крупному тексту остаётся узкий
            // столбик: тогда кнопка встаёт под ним.
            final tight =
                MediaQuery.textScalerOf(context).scale(10) > 13 ||
                MediaQuery.sizeOf(context).width < 340;
            if (tight) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: words,
                  ),
                  Align(alignment: Alignment.centerRight, child: button),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: words),
                button,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
    // Снизу место для кнопки «Написать» и панели разделов: на маленьком
    // экране с крупным шрифтом они закрывали подсказку.
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 8, 32, 190),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Ic.chats,
            size: MediaQuery.textScalerOf(context).scale(10) > 13 ? 40 : 64,
            color: Theme.of(context).colorScheme.primary.withValues(alpha: .7),
          ),
          const SizedBox(height: 16),
          Text(
            'Пока тихо',
            textAlign: TextAlign.center,
            style: headline.copyWith(fontSize: 20),
          ),
          const SizedBox(height: 8),
          Text(
            'Нажмите на карандаш вверху, чтобы начать разговор.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              height: 1.45,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Лицо в строке чата: меньше в плотном списке и при крупном шрифте.
double _faceSize(BuildContext context) => Prefs.instance.denseList
    ? 44
    : MediaQuery.textScalerOf(context).scale(10) > 13
    ? 48
    : 60;

/// Место строки в карточке: закреплённые лежат в своей, остальные в общей,
/// между соседями тонкая линия от имени.
class _Cell extends StatelessWidget {
  final bool first, last;
  final Widget child;
  const _Cell({
    super.key,
    required this.first,
    required this.last,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.fromLTRB(10, 0, 10, last ? 14 : 0),
      child: CustomPaint(
        foregroundPainter: _Edge(
          first: first,
          last: last,
          color: dark ? const Color(0x1FFFFFFF) : const Color(0x1412131C),
        ),
        child: Material(
          color: Panel.fill(context),
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(first ? 26 : 0),
            bottom: Radius.circular(last ? 26 : 0),
          ),
          clipBehavior: first || last ? Clip.antiAlias : Clip.hardEdge,
          child: Stack(
            children: [
              child,
              if (!last)
                Positioned(
                  left: 14 + _faceSize(context) + 12,
                  right: 14,
                  bottom: 0,
                  height: 1,
                  child: ColoredBox(
                    color: dark
                        ? const Color(0xFF3A3D49)
                        : const Color(0xFFD2D2DA),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Тонкий контур карточки, собранной из отдельных строк: у средних строк
/// рисуются только бока.
class _Edge extends CustomPainter {
  final bool first, last;
  final Color color;
  const _Edge({required this.first, required this.last, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawRRect(
      RRect.fromLTRBR(
        .5,
        first ? .5 : -40,
        size.width - .5,
        last ? size.height - .5 : size.height + 40,
        const Radius.circular(25.5),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_Edge old) =>
      old.first != first || old.last != last || old.color != color;
}

class _ChatRow extends StatelessWidget {
  final Room room;
  final bool editing;
  const _ChatRow(this.room, {required this.editing});

  /// Прочитали ли моё последнее сообщение. В группе: все ли.
  bool _seen(Event last) =>
      everyone(room, readersOf(room, last.originServerTs));

  bool _reached(Event last) =>
      everyone(room, reachedIn(room, last.originServerTs));

  @override
  Widget build(BuildContext context) {
    final dense = Prefs.instance.denseList;
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    // Лежит прямо на цветном фоне: светлее уже не читается.
    final green = dark ? const Color(0xFF4CD471) : const Color(0xFF0F6349);
    final last = room.lastEvent;
    final name = roomTitle(room);
    final unread = room.notificationCount;
    final muted = Quiet.isMuted(room);
    final draft = Prefs.instance.drafts[room.id];
    final call = last?.type == CallEvents.end;
    final missed = call && callMissed(last!);
    final mine = last != null && mineOf(last);
    final said = last == null ? '' : preview(last);
    final text = said.isEmpty
        ? 'Сообщений пока нет'
        : Prefs.instance.listPreview || call
        ? said
        : 'Сообщение';
    // В группе имя написавшего стоит своей строкой, как в личном чате стоит
    // сам собеседник.
    final author =
        said.isEmpty || dense || call || draft != null || room.personal
        ? null
        : mine
        ? 'Вы'
        : last!.senderFromMemoryOrFallback.shown;
    final gaveUp = last != null && Session.instance.outbox.gaveUp(last);
    final big = MediaQuery.textScalerOf(context).scale(10) > 13;
    final time = [
      if (mine && !call && last.status.isSent)
        Ticks(
          _seen(last)
              ? Fate.read
              : _reached(last)
              ? Fate.reached
              : Fate.sent,
          size: 13,
          grey: scheme.onSurfaceVariant,
          blue: Ticks.blueOn(scheme.brightness),
        ),
      if (last != null && !last.status.isSent && !gaveUp)
        Icon(
          Ic.clock,
          size: 16,
          color: scheme.onSurfaceVariant,
          semanticLabel: 'Отправляется',
        ),
      if (!big || (mine && !call)) const SizedBox(width: 4),
      if (last != null)
        Text(
          shortTime(last.originServerTs),
          textScaler: MediaQuery.textScalerOf(context)
              .clamp(maxScaleFactor: 1.3),
          style: TextStyle(
            fontSize: 14,
            fontFeatures: steadyDigits,
            color: scheme.onSurfaceVariant,
          ),
        ),
    ];
    return _swipes(
      context,
      InkWell(
        onTap: () => editing ? _menu(context) : openChat(context, room),
        onLongPress: () => _menu(context),
        child: Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Row(
            children: [
              Avatar(
                id: room.peer ?? room.id,
                name: name,
                photo: roomPhoto(room),
                size: _faceSize(context),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  constraints: BoxConstraints(minHeight: dense ? 58 : 80),
                  padding: const EdgeInsets.fromLTRB(0, 10, 14, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          name,
                                          // С крупным шрифтом на узком экране в одну
                                          // строку остаётся «Айгүл Н…»: похожие имена
                                          // не различить.
                                          maxLines: big ? 2 : 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 17,
                                            height: 1.25,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: -.3,
                                          ),
                                        ),
                                      ),
                                      if (muted)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            left: 4,
                                          ),
                                          child: Icon(
                                            Ic.bellOff,
                                            size: 15,
                                            color: scheme.onSurfaceVariant,
                                            semanticLabel: 'Без звука',
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                if (!big) ...time,
                              ],
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Expanded(
                                  child: ListenableBuilder(
                                    listenable: Calls.instance,
                                    builder: (context, _) => Text.rich(
                                      TextSpan(
                                        children: [
                                          if (Calls.instance.ongoingIn(room) !=
                                              null)
                                            TextSpan(
                                              text: 'Идёт звонок  ',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                color: green,
                                              ),
                                            ),
                                          if (draft != null)
                                            TextSpan(
                                              text: 'Черновик: ',
                                              style: TextStyle(
                                                color: scheme.error,
                                              ),
                                            ),
                                          if (author != null)
                                            TextSpan(
                                              text: '$author\n',
                                              style: TextStyle(
                                                color: scheme.onSurface,
                                              ),
                                            ),
                                          TextSpan(text: draft ?? text),
                                        ],
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        height: 1.28,
                                        color: missed && draft == null
                                            ? scheme.error
                                            : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (gaveUp)
                                  Icon(
                                    Ic.error,
                                    size: 22,
                                    color: scheme.error,
                                    semanticLabel: 'Не отправлено',
                                  )
                                else if (unread > 0)
                                  _Count(unread, muted: muted)
                                else if (room.markedUnread)
                                  Container(
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: shine(
                                        Prefs.instance.bubbleColor,
                                      ),
                                    ),
                                    child: Semantics(label: 'Не прочитано'),
                                  )
                                else if (muted &&
                                    last != null &&
                                    !mine &&
                                    room.hasNewMessages)
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                    child: Semantics(label: 'Есть новое'),
                                  )
                                else if (room.isFavourite)
                                  Icon(
                                    Ic.pin,
                                    size: 17,
                                    color: scheme.onSurfaceVariant,
                                    semanticLabel: 'Закреплён',
                                  ),
                              ],
                            ),
                            if (big) ...[
                              const SizedBox(height: 2),
                              Row(children: time),
                            ],
                          ],
                        ),
                      ),
                      if (editing)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Icon(Ic.more, color: scheme.primary),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _unread => room.notificationCount > 0 || room.markedUnread;

  Future<void> _markUnread() => room.markUnread(true);

  /// Короткий сдвиг строки не значит, что человек прочитал: родным об этом не
  /// сообщаем, отметка уйдёт, когда он откроет чат.
  void _markRead({bool seen = true}) {
    unawaited(
      room.markUnread(false).catchError((Object e) {
        Logs().w('Пометка «не прочитано» не снялась', e);
      }),
    );
    final last = room.lastEvent;
    if (last == null) return;
    unawaited(Phone.instance.clear(room));
    unawaited(
      room
          .setReadMarker(
            last.eventId,
            mRead: last.eventId,
            public: seen && Prefs.instance.showRead,
          )
          .catchError((Object e) {
            Logs().w('Не отметилось прочитанным', e);
          }),
    );
  }

  /// Сдвиг вправо: прочитано или нет. Влево: звук. Закрепление и всё
  /// остальное есть в меню.
  Widget _swipes(BuildContext context, Widget row) {
    if (editing) return row;
    final muted = Quiet.isMuted(room);
    return _Slide(
      right: (
        color: _unread ? const Color(0xFF0F6349) : cobalt,
        icon: _unread ? Ic.markRead : Ic.chat,
        text: _unread ? 'Прочитано' : 'Не прочитано',
        action: () => _unread
            ? _markRead(seen: false)
            : unawaited(
                _markUnread().catchError((Object _) {
                  if (context.mounted) showMessage(context, 'Не получилось');
                }),
              ),
      ),
      left: (
        color: const Color(0xFF5B6FAF),
        icon: muted ? Ic.bellRinging : Ic.bellOff,
        text: muted ? 'Со звуком' : 'Без звука',
        action: () => unawaited(toggleQuiet(context, room)),
      ),
      child: row,
    );
  }

  /// В какие свои папки входит чат.
  void _chooseFolders(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => ListenableBuilder(
      listenable: Prefs.instance,
      builder: (context, _) {
        final prefs = Prefs.instance;
        return SheetBody(
          children: [
            for (final folder in prefs.folders)
              CheckboxListTile(
                title: Text(folder.name),
                value: folder.rooms.contains(room.id),
                onChanged: (on) => prefs.change(
                  () => on == true
                      ? folder.rooms.add(room.id)
                      : folder.rooms.remove(room.id),
                ),
              ),
            ListTile(
              leading: const Icon(Ic.folderAdd),
              title: const Text('Новая папка'),
              onTap: () async {
                final name = await askFolderName(context);
                if (name == null) return;
                prefs.change(
                  () => prefs.folders = [
                    ...prefs.folders,
                    (name: name, rooms: {room.id}),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
          ],
        );
      },
    ),
  );

  bool mineOf(Event event) => event.senderId == room.client.userID;

  void _menu(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) {
      Future<void> run(Future<void> Function() action) async {
        Navigator.pop(sheet);
        try {
          await action();
        } catch (_) {
          if (context.mounted) showMessage(context, 'Не получилось');
        }
      }

      final muted = Quiet.isMuted(room);
      return SheetBody(
        children: [
          ListTile(
            leading: const Icon(Ic.pin),
            title: Text(room.isFavourite ? 'Открепить' : 'Закрепить наверху'),
            onTap: () => run(() => room.setFavourite(!room.isFavourite)),
          ),
          ListTile(
            leading: Icon(muted ? Ic.bellRinging : Ic.bellOff),
            title: Text(muted ? 'Включить звук' : 'Без звука'),
            subtitle: switch (quietLine(room)) {
              final line? => Text(line),
              null => null,
            },
            onTap: () {
              Navigator.pop(sheet);
              unawaited(toggleQuiet(context, room));
            },
          ),
          if (_unread)
            ListTile(
              leading: const Icon(Ic.markRead),
              title: const Text('Отметить прочитанным'),
              onTap: () {
                Navigator.pop(sheet);
                _markRead();
              },
            )
          else
            ListTile(
              leading: const Icon(Ic.chat),
              title: const Text('Отметить непрочитанным'),
              onTap: () => run(_markUnread),
            ),
          ListTile(
            leading: const Icon(Ic.folder),
            title: const Text('Добавить в папку'),
            onTap: () {
              Navigator.pop(sheet);
              _chooseFolders(context);
            },
          ),
        ],
      );
    },
  );
}

typedef _Move = ({
  Color color,
  IconData icon,
  String text,
  VoidCallback action,
});

/// Короткий сдвиг строки: дальше предела она не едет и всегда возвращается,
/// поэтому случайный взмах ничего не меняет.
class _Slide extends StatefulWidget {
  final _Move right;
  final _Move left;
  final Widget child;
  const _Slide({required this.right, required this.left, required this.child});

  @override
  State<_Slide> createState() => _SlideState();
}

class _SlideState extends State<_Slide> {
  static const _most = 96.0;
  static const _enough = 84.0;
  double _shift = 0;
  bool _dragging = false;

  void _drag(DragUpdateDetails details) {
    final next = (_shift + details.delta.dx).clamp(-_most, _most);
    if (_shift.abs() < _enough && next.abs() >= _enough) {
      unawaited(Touch.light());
    }
    setState(() {
      _dragging = true;
      _shift = next;
    });
  }

  void _finish({required bool act}) {
    final shift = _shift;
    setState(() {
      _dragging = false;
      _shift = 0;
    });
    if (act && shift.abs() >= _enough) {
      (shift > 0 ? widget.right : widget.left).action();
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    // Диктор принял бы сдвиг за прокрутку и менял отметки сам. Всё то же есть
    // в меню строки.
    excludeFromSemantics: true,
    onHorizontalDragUpdate: _drag,
    onHorizontalDragEnd: (_) => _finish(act: true),
    onHorizontalDragCancel: () => _finish(act: false),
    child: TweenAnimationBuilder<double>(
      tween: Tween(end: _shift),
      duration: Duration(milliseconds: _dragging ? 0 : 220),
      curve: Curves.easeOut,
      builder: (context, shift, row) => Stack(
        children: [
          if (shift != 0)
            Positioned(
              top: 0,
              bottom: 0,
              left: shift > 0 ? 0 : null,
              right: shift < 0 ? 0 : null,
              width: shift.abs(),
              child: _under(shift > 0 ? widget.right : widget.left),
            ),
          Transform.translate(offset: Offset(shift, 0), child: row),
        ],
      ),
      child: widget.child,
    ),
  );

  Widget _under(_Move move) => ExcludeSemantics(
    child: ClipRect(
      child: ColoredBox(
        color: move.color,
        child: OverflowBox(
          minWidth: _most,
          maxWidth: _most,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(move.icon, color: Colors.white, size: 24),
                  const SizedBox(height: 4),
                  Text(
                    move.text,
                    textScaler: TextScaler.noScaling,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
