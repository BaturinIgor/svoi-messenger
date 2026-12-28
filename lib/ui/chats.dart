import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../personal.dart';
import '../calls.dart';
import '../guard.dart' show Origin;
import '../phone.dart';
import '../prefs.dart';
import '../quiet.dart';
import '../session.dart';
import 'attachments.dart' show VoiceLine;
import 'chat.dart';
import 'glass.dart';
import 'info.dart' show toggleQuiet, quietLine, startCall;
import 'people.dart';
import 'profile.dart';
import 'theme.dart';
import 'widgets.dart';

/// Главный экран: три раздела и парящая панель внизу.
class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key});

  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  int _tab = 0;
  String _query = '';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _go(int tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (tab == _tab) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _tab = tab);
  }

  @override
  Widget build(BuildContext context) {
    final client = Session.instance.client;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return AnnotatedRegion(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      // «Назад» из «Звонков» и «Профиля» ведёт в «Чаты», а не прочь из
      // приложения.
      child: PopScope(
        canPop: _tab == 0,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _go(0);
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          body: Glow(
            child: StreamBuilder(
              stream: client.onSync.stream,
              builder: (context, _) {
                final rooms = Session.instance.chats;
                final unread = rooms
                    .where((r) => r.notificationCount > 0 && !Quiet.isMuted(r))
                    .length;
                return Stack(
                  children: [
                    IndexedStack(
                      index: _tab,
                      children: [
                        _chats(context, rooms),
                        _CallsTab(
                          rooms,
                          shown: _tab == 1,
                          onProfile: () => _go(2),
                        ),
                        const ProfilePage(),
                      ],
                    ),
                    if (_tab == 0 && !keyboard)
                      Positioned(
                        right: 16,
                        bottom: 96,
                        child: SafeArea(child: _write(context)),
                      ),
                    if (!keyboard)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 12,
                        child: SafeArea(
                          child: Center(
                            child: GlassTabs(
                              index: _tab,
                              onChanged: _go,
                              badges: [unread, 0, 0],
                              tabs: const [
                                (Icons.chat_bubble_rounded, 'Чаты'),
                                (Icons.call_rounded, 'Звонки'),
                                (Icons.person_rounded, 'Профиль'),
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
      ),
    );
  }

  Widget _write(BuildContext context) => Semantics(
    button: true,
    label: 'Написать',
    excludeSemantics: true,
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        gradient: shine(cobalt),
        boxShadow: [
          BoxShadow(
            color: cobalt.withValues(alpha: .35),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(30),
          onTap: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const PeoplePage())),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 22, vertical: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.edit_rounded, color: Colors.white),
                SizedBox(width: 10),
                Text(
                  'Написать',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _chats(BuildContext context, List<Room> all) {
    final scheme = Theme.of(context).colorScheme;
    final query = _query.trim().toLowerCase();
    final rooms = query.isEmpty
        ? all
        : all.where((r) => roomTitle(r).toLowerCase().contains(query)).toList();
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _Title('Чаты', onProfile: () => _go(2)),
          if (all.length > 5 || query.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Pane(
                radius: BorderRadius.circular(24),
                shadow: false,
                strength: .6,
                child: TextField(
                  controller: _search,
                  onChanged: (text) => setState(() => _query = text),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Поиск',
                    filled: false,
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Очистить',
                            onPressed: () => setState(() {
                              _search.clear();
                              _query = '';
                            }),
                            icon: const Icon(Icons.close_rounded),
                          ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    border: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            ),
          const ConnectionLine(),
          const NoticeLine(),
          const VoiceLine(),
          Expanded(
            child: all.isEmpty
                ? const _Empty()
                : rooms.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'Никого не нашлось. Проверьте, как написано имя.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 190),
                    child: Pane(
                      radius: BorderRadius.circular(30),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Material(
                        type: MaterialType.transparency,
                        child: Column(
                          children: [
                            for (final room in rooms)
                              _ChatRow(room, key: ValueKey(room.id)),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Крупный заголовок раздела и своё лицо справа.
class _Title extends StatefulWidget {
  final String text;
  final VoidCallback onProfile;
  const _Title(this.text, {required this.onProfile});

  @override
  State<_Title> createState() => _TitleState();
}

class _TitleState extends State<_Title> {
  Profile? _me;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final me = await Session.instance.client.fetchOwnProfile();
      if (mounted) setState(() => _me = me);
    } catch (_) {
      // Без связи останется первая буква логина.
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 14, 16, 14),
    child: Row(
      children: [
        Expanded(
          child: Text(
            widget.text,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontFamily: displayFont,
              fontSize: 32,
              height: 1.1,
              fontWeight: FontWeight.w700,
              letterSpacing: -1,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
        ExcludeSemantics(
          child: GestureDetector(
            onTap: widget.onProfile,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: Avatar(
                name: _me == null
                    ? Session.instance.client.userID?.localpart ?? ''
                    : _me!.displayName ?? _me!.userId.localpart,
                photo: _me?.avatarUrl,
                size: 44,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Раздел «Звонки»: лица родных для звонка в одно касание и последние звонки.
class _CallsTab extends StatefulWidget {
  final List<Room> rooms;
  final bool shown;
  final VoidCallback onProfile;
  const _CallsTab(this.rooms, {required this.shown, required this.onProfile});

  @override
  State<_CallsTab> createState() => _CallsTabState();
}

class _CallsTabState extends State<_CallsTab> {
  List<({Event call, bool without})>? _calls;
  bool _loading = false;
  DateTime _loaded = DateTime(2000);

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
      final calls = <({Event call, bool without})>[];
      for (final call in found.take(40)) {
        // Поддельный звонок в чате скрыт, в журнале ему тоже не место.
        if (await guard.origin(call) == Origin.fake) continue;
        final id = call.content['call_id'];
        calls.add((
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
          _Title('Звонки', onProfile: widget.onProfile),
          const ConnectionLine(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 130),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Faces(widget.rooms.where((r) => r.personal).toList()),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Pane(
                      radius: BorderRadius.circular(30),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Material(
                        type: MaterialType.transparency,
                        child: calls == null
                            ? const Padding(
                                padding: EdgeInsets.all(28),
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              )
                            : calls.isEmpty
                            ? Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  'Звонков пока не было. Нажмите на лицо '
                                  'родного, чтобы позвонить.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 16,
                                    height: 1.35,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              )
                            : Column(
                                children: [
                                  for (final (:call, :without) in calls)
                                    _CallRow(call, without: without),
                                ],
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CallRow extends StatelessWidget {
  final Event call;

  /// Группа поговорила, а я в звонок не входил.
  final bool without;
  const _CallRow(this.call, {required this.without});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final room = call.room;
    final name = roomTitle(room);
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
      onTap: () => openChat(context, room),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
        child: Row(
          children: [
            Avatar(name: name, photo: room.avatar, size: big ? 44 : 52),
            const SizedBox(width: 14),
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
                                ? Icons.call_missed_rounded
                                : mine!
                                ? Icons.call_made_rounded
                                : Icons.call_received_rounded,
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
                  if (big) time,
                ],
              ),
            ),
            IconButton(
              tooltip: video ? 'Перезвонить по видео' : 'Перезвонить',
              color: scheme.primary,
              onPressed: () =>
                  unawaited(startCall(context, room, video: video)),
              icon: Icon(video ? Icons.videocam_rounded : Icons.call_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

/// Крупные лица всех родных: одно касание до звонка. Чат с человеком
/// заводится сам, когда понадобится.
class _Faces extends StatefulWidget {
  final List<Room> rooms;
  const _Faces(this.rooms);

  @override
  State<_Faces> createState() => _FacesState();
}

class _FacesState extends State<_Faces> with WidgetsBindingObserver {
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
  void didUpdateWidget(_Faces old) {
    super.didUpdateWidget(old);
    // Новый чат часто значит, что в семью вошёл новый человек.
    if (old.rooms.length != widget.rooms.length) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final people = await Session.instance.people();
      if (mounted) setState(() => _people = people);
    } catch (_) {
      // Без связи останутся те, с кем уже есть чат, остальные чуть позже.
      _again?.cancel();
      _again = Timer(const Duration(seconds: 20), () => unawaited(_load()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final known = {for (final r in widget.rooms) r.peer ?? r.id: r};
    // Порядок по имени, а не по последнему сообщению: лицо всегда там же, где
    // его запомнила рука.
    final faces = [
      for (final MapEntry(key: id, value: room) in known.entries)
        _Kin(id, roomTitle(room), room.avatar, room),
      for (final p in _people)
        if (!known.containsKey(p.userId))
          _Kin(p.userId, Session.nameOf(p), p.avatarUrl, null),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    if (faces.isEmpty) return const SizedBox.shrink();
    return Container(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final kin in faces)
              _Face(
                name: kin.name,
                photo: kin.photo,
                fresh: (kin.room?.notificationCount ?? 0) > 0,
                onTap: () => _choose(context, kin),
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

  void _choose(BuildContext context, _Kin kin) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) {
      final name = kin.name;
      return SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Avatar(name: name, photo: kin.photo, size: 96),
                const SizedBox(height: 12),
                Text(
                  name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: nameHeadline(name),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    _Act(Icons.call_rounded, 'Позвонить', mint, () {
                      Navigator.pop(sheet);
                      unawaited(
                        _with(
                          kin,
                          (room) => Calls.instance.start(room, video: false),
                        ),
                      );
                    }),
                    _Act(Icons.videocam_rounded, 'Видео', cobalt, () {
                      Navigator.pop(sheet);
                      unawaited(
                        _with(
                          kin,
                          (room) => Calls.instance.start(room, video: true),
                        ),
                      );
                    }),
                    _Act(
                      Icons.chat_bubble_rounded,
                      'Открыть чат',
                      const Color(0xFF7A55E0),
                      () {
                        Navigator.pop(sheet);
                        unawaited(
                          _with(kin, (room) => openChat(context, room)),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Родной человек в верхнем ряду. Чата с ним может ещё не быть.
class _Kin {
  final String id;
  final String name;
  final Uri? photo;
  final Room? room;
  const _Kin(this.id, this.name, this.photo, this.room);
}

class _Face extends StatelessWidget {
  final String name;
  final Uri? photo;
  final bool fresh;
  final VoidCallback onTap;
  const _Face({
    required this.name,
    required this.photo,
    required this.onTap,
    this.fresh = false,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: onTap,
      child: SizedBox(
        width: 88,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: fresh ? coral : Colors.white,
                  shape: BoxShape.circle,
                ),
                child: Avatar(name: name, photo: photo, size: 66),
              ),
              const SizedBox(height: 6),
              // Каждое слово на своей строке и целиком: длинное чуть
              // уменьшается, а не рвётся посередине.
              for (final word in name.trim().split(RegExp(r'\s+')).take(2))
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      word,
                      maxLines: 1,
                      textScaler: MediaQuery.textScalerOf(context)
                          .clamp(maxScaleFactor: 1.3),
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        color: Theme.of(context).colorScheme.onSurface,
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

class _Act extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const _Act(this.icon, this.label, this.color, this.onTap);

  @override
  Widget build(BuildContext context) => Expanded(
    child: Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: color,
                child: Icon(icon, size: 28, color: Colors.white),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    ),
  );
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
            Icons.forum_rounded,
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
            'Нажмите «Написать», чтобы начать.',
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

class _ChatRow extends StatelessWidget {
  final Room room;
  const _ChatRow(this.room, {super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final last = room.lastEvent;
    final name = roomTitle(room);
    final unread = room.notificationCount;
    final muted = Quiet.isMuted(room);
    final draft = Prefs.instance.drafts[room.id];
    final call = last?.type == CallEvents.end;
    final missed = call && !mineOf(last!) && last.content['reason'] == 'missed';
    final mine = last != null && mineOf(last);
    final text = last == null ? '' : preview(last);
    final prefix = text.isEmpty || call
        ? ''
        : mine
        ? 'Вы: '
        : room.personal || last == null
        ? ''
        : '${last.senderFromMemoryOrFallback.shown}: ';
    return InkWell(
      onTap: () => openChat(context, room),
      onLongPress: () => _menu(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        child: Row(
          children: [
            Avatar(name: name, photo: room.avatar, size: 58),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          // С крупным шрифтом на узком экране в одну строку
                          // остаётся «Айгүл Н…»: похожие имена не различить.
                          maxLines:
                              MediaQuery.textScalerOf(context).scale(10) > 13
                              ? 2
                              : 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (muted)
                        Icon(
                          Icons.notifications_off_rounded,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                          semanticLabel: 'Без звука',
                        ),
                      if (room.isFavourite)
                        Icon(
                          Icons.push_pin_rounded,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                          semanticLabel: 'Закреплён',
                        ),
                      const SizedBox(width: 8),
                      if (last != null)
                        Text(
                          shortTime(last.originServerTs),
                          style: TextStyle(
                            fontSize: 13,
                            fontFeatures: steadyDigits,
                            fontWeight: unread > 0
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: unread > 0
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: ListenableBuilder(
                          listenable: Calls.instance,
                          builder: (context, _) => Text.rich(
                            TextSpan(
                              children: [
                                if (Calls.instance.ongoingIn(room) != null)
                                  TextSpan(
                                    text: 'Идёт звонок  ',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color:
                                          scheme.brightness == Brightness.dark
                                          ? const Color(0xFF5ED6A6)
                                          : const Color(0xFF14785A),
                                    ),
                                  ),
                                if (draft != null)
                                  TextSpan(
                                    text: 'Черновик: ',
                                    style: TextStyle(color: scheme.error),
                                  ),
                                TextSpan(text: draft ?? '$prefix$text'),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              color: missed && draft == null
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      if (last != null &&
                          !last.status.isSent &&
                          !Session.instance.outbox.gaveUp(last))
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Icon(
                            Icons.schedule_rounded,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                            semanticLabel: 'Отправляется',
                          ),
                        ),
                      if (muted &&
                          unread == 0 &&
                          last != null &&
                          !mine &&
                          room.hasNewMessages)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: scheme.onSurfaceVariant,
                          ),
                          child: Semantics(label: 'Есть новое'),
                        ),
                      if (last != null && Session.instance.outbox.gaveUp(last))
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Icon(
                            Icons.error_rounded,
                            size: 20,
                            color: scheme.error,
                            semanticLabel: 'Не отправлено',
                          ),
                        ),
                      if (unread > 0)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          constraints: const BoxConstraints(minWidth: 22),
                          decoration: ShapeDecoration(
                            shape: const StadiumBorder(),
                            color: muted ? scheme.onSurfaceVariant : null,
                            gradient: muted ? null : shine(cobalt),
                          ),
                          child: Text(
                            '$unread',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: muted ? scheme.surface : Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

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
            leading: const Icon(Icons.push_pin_rounded),
            title: Text(room.isFavourite ? 'Открепить' : 'Закрепить наверху'),
            onTap: () => run(() => room.setFavourite(!room.isFavourite)),
          ),
          ListTile(
            leading: Icon(
              muted
                  ? Icons.notifications_active_rounded
                  : Icons.notifications_off_rounded,
            ),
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
        ],
      );
    },
  );
}
