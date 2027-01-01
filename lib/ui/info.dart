import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../personal.dart';
import '../phone.dart';
import '../last_seen.dart';
import '../prefs.dart';
import '../quiet.dart';
import '../lock.dart';
import '../media.dart';
import '../arrivals.dart';
import '../calls.dart';
import '../session.dart';
import 'attachments.dart';
import 'chat.dart' show openChat;
import 'crop.dart';
import 'photo.dart';
import 'glass.dart';
import 'scene.dart';
import 'theme.dart';
import 'trust.dart';
import 'forward.dart';
import 'widgets.dart';
import 'face.dart';
import 'icons.dart';

void openRoomInfo(BuildContext context, Room room) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => InfoPage(room)));

/// Карточка собеседника или группы: кто это, звонок, фото, безопасность.
class InfoPage extends StatefulWidget {
  final Room room;
  const InfoPage(this.room, {super.key});

  @override
  State<InfoPage> createState() => _InfoPageState();
}

class _InfoPageState extends State<InfoPage> {
  Room get room => widget.room;
  Timeline? _timeline;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPictures());
  }

  @override
  void dispose() {
    _timeline?.cancelSubscriptions();
    super.dispose();
  }

  Future<void> _loadPictures() async {
    final timeline = await room.getTimeline(
      onUpdate: () {
        if (mounted) setState(() {});
      },
    );
    if (!mounted) return timeline.cancelSubscriptions();
    setState(() => _timeline = timeline);
    try {
      // Несколько страниц истории: этого хватает на свежие снимки.
      for (var i = 0; i < 4 && timeline.canRequestHistory && mounted; i++) {
        await timeline.requestHistory(historyCount: 100);
      }
    } catch (e) {
      Logs().w('Старые фото не загрузились', e);
    }
  }

  List<Event> _pictures() => [
    for (final e in _timeline?.events ?? const <Event>[])
      if (!e.redacted &&
          e.hasAttachment &&
          const {
            MessageTypes.Image,
            MessageTypes.Video,
          }.contains(e.messageType) &&
          Session.instance.guard.looksGenuine(e))
        e,
  ];

  Future<void> _do(Future<void> Function() action, String problem) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      Logs().w(problem, e);
      if (mounted) showMessage(context, problem);
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Своё имя для родного: Ольга для одного «Мама», для другого «Тётя Оля».
  Future<void> _nickname(String peer) async {
    final own = room
        .unsafeGetUserFromMemoryOrFallback(UserId(peer))
        .calcDisplayname();
    final field = TextEditingController(
      text: Prefs.instance.nicknames[peer] ?? '',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Как вы зовёте этого человека?'),
        content: TextField(
          controller: field,
          autofocus: true,
          maxLength: 30,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            hintText: 'Например, Мама',
            helperText:
                'Видите только вы. Сам человек назвался: $own. Пустое '
                'поле вернёт это имя.',
            helperMaxLines: 6,
          ),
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
    if (name == null || !mounted) return;
    Prefs.instance.setNickname(peer, name);
    setState(() {});
  }

  Future<void> _rename() async {
    final field = TextEditingController(text: roomTitle(room));
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Название группы'),
        content: TextField(
          controller: field,
          autofocus: true,
          maxLength: 40,
          textCapitalization: TextCapitalization.sentences,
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
    if (name == null || name.isEmpty) return;
    await _do(() => room.setName(name), 'Название не сохранилось');
  }

  Future<void> _photo() => _do(() async {
    final face = await pickFace(context);
    if (face == null) return;
    await room.setAvatar(MatrixImageFile(bytes: face, name: 'group.jpg'));
  }, 'Фото не сохранилось');

  Future<void> _resetPassword(String person, String name) async {
    // null: передумал; true: телефон потерян, отключить и его.
    final signOut = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Сбросить пароль: $name?'),
        content: const Text(
          'Пароль просто забыт? Нажмите «Только пароль»: телефоны останутся '
          'в «Своих».\n\n'
          'Телефон потерян или украден? Нажмите «Пароль и отключить '
          'телефоны»: переписка на них сотрётся. На новом телефоне старые '
          'сообщения откроет только ключ восстановления.',
        ),
        actionsOverflowAlignment: OverflowBarAlignment.end,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Только пароль'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Пароль и отключить телефоны'),
          ),
        ],
      ),
    );
    if (signOut == null || !mounted) return;
    // Открытый на минуту телефон администратора не должен выдавать чужие
    // пароли: спрашиваем хозяина так же, как перед показом ключа.
    if (!await AppLock.instance.confirmIfEnabled(
      'Сбросить пароль',
      onProblem: (text) {
        if (mounted) showMessage(context, text);
      },
    )) {
      return;
    }
    if (!mounted) return;
    await _do(() async {
      final fresh = await Session.instance.resetPassword(
        person,
        signOut: signOut,
      );
      if (!mounted) return;
      await showTemporaryPassword(context, person, fresh);
    }, 'Пароль не сбросился. Проверьте интернет');
  }

  Future<void> _leave() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Выйти из группы?'),
        content: const Text(
          'Новые сообщения приходить не будут. Вернуться можно, если вас '
          'снова добавят.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Остаться'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Выйти',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _do(() async {
      await room.leave();
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    }, 'Не получилось выйти');
  }

  void _call({required bool video}) =>
      unawaited(startCall(context, room, video: video));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final peer = room.peer;
    final muted = Quiet.isMuted(room);
    final canEdit =
        peer == null && room.canChangeStateEvent(EventTypes.RoomName);
    return AnnotatedRegion(
      value: Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: StreamBuilder(
          stream: room.client.onSync.stream,
          builder: (context, _) {
            final name = roomTitle(room);
            final pictures = _pictures();
            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: _header(name, peer, canEdit: canEdit, muted: muted),
                ),
                if (_busy)
                  const SliverToBoxAdapter(
                    child: LinearProgressIndicator(minHeight: 3),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 18)),
                if (peer != null) ...[
                  SliverToBoxAdapter(
                    child: Panel(
                      children: [
                        ListTile(
                          leading: const Icon(Ic.edit),
                          title: const Text('Назвать по-своему'),
                          subtitle: const Text('Имя увидите только вы'),
                          onTap: () => _nickname(peer),
                        ),
                        if (Prefs.instance.nicknames[peer] != null)
                          _Fact(
                            'имя для остальных',
                            room
                                .unsafeGetUserFromMemoryOrFallback(UserId(peer))
                                .calcDisplayname(),
                          ),
                        _Fact('логин', '@${UserId(peer).localpart}'),
                        if (Arrivals.instance.clockOf(peer) case final clock?)
                          _Fact('время там', shortClock(clock)),
                      ],
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Panel(
                      children: [
                        ListTile(
                          leading: const Icon(Ic.contact),
                          title: const Text('Отправить контакт'),
                          subtitle: const Text('Родной сразу сможет написать'),
                          onTap: () => sendContact(
                            context,
                            peer,
                            room
                                .unsafeGetUserFromMemoryOrFallback(UserId(peer))
                                .calcDisplayname(),
                          ),
                        ),
                        _SafetyRow(peer, name),
                        if (Session.instance.isAdmin)
                          ListTile(
                            leading: const Icon(Ic.lockReset),
                            title: const Text(
                              'Забыт пароль или потерян телефон',
                            ),
                            subtitle: const Text(
                              'Новый пароль, можно отключить телефоны',
                            ),
                            onTap: () => _resetPassword(peer, name),
                          ),
                      ],
                    ),
                  ),
                ] else ...[
                  SliverToBoxAdapter(
                    child: Panel(children: [MembersList(room)]),
                  ),
                ],
                if (pictures.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(32, 4, 32, 7),
                      child: Text(
                        'Фото и видео',
                        style: TextStyle(
                          fontSize: 14,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverGrid.builder(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 150,
                            mainAxisSpacing: 3,
                            crossAxisSpacing: 3,
                          ),
                      itemCount: pictures.length,
                      itemBuilder: (context, i) => ClipRRect(
                        key: ValueKey(pictures[i].eventId),
                        borderRadius: BorderRadius.circular(12),
                        child: _Cell(pictures[i], photos: pictures),
                      ),
                    ),
                  ),
                ],
                if (peer == null) ...[
                  const SliverToBoxAdapter(child: SizedBox(height: 14)),
                  SliverToBoxAdapter(
                    child: Panel(
                      children: [
                        ListTile(
                          leading: Icon(Ic.logout, color: scheme.error),
                          title: Text(
                            'Выйти из группы',
                            style: TextStyle(color: scheme.error),
                          ),
                          onTap: _leave,
                        ),
                      ],
                    ),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 40)),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Шапка цвета самого человека: карточки родных не спутать.
  Widget _header(
    String name,
    String? peer, {
    required bool canEdit,
    required bool muted,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        const Positioned.fill(child: Dawn(height: double.infinity)),
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 20),
            child: Column(
              children: [
                Row(
                  children: [
                    GlassButton(
                      Ic.back,
                      tooltip: 'Назад',
                      iconSize: 21,
                      onTap: () => Navigator.maybePop(context),
                    ),
                    const Spacer(),
                    if (peer != null || canEdit)
                      Semantics(
                        label: peer != null
                            ? 'Назвать по-своему'
                            : 'Изменить название',
                        button: true,
                        excludeSemantics: true,
                        onTap: () => peer != null ? _nickname(peer) : _rename(),
                        child: GlassWord(
                          'Изм.',
                          onTap: () =>
                              peer != null ? _nickname(peer) : _rename(),
                        ),
                      ),
                  ],
                ),
                Semantics(
                  button: roomPhoto(room) != null || canEdit,
                  label: roomPhoto(room) != null
                      ? 'Открыть фото'
                      : canEdit
                      ? 'Поставить фото группы'
                      : null,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: switch (roomPhoto(room)) {
                      final photo? => () => openFace(
                        context,
                        name: name,
                        photo: photo,
                        onChange: canEdit ? _photo : null,
                      ),
                      null => canEdit ? _photo : null,
                    },
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0x99FFFFFF),
                      ),
                      child: Avatar(
                        id: peer ?? room.id,
                        name: name,
                        photo: roomPhoto(room),
                        size: 116,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.3),
                  style: nameHeadline(name).copyWith(fontSize: 29),
                ),
                const SizedBox(height: 3),
                if (peer != null)
                  PresenceText(peer, color: scheme.onSurfaceVariant)
                else
                  Text(
                    _count(room.summary.mJoinedMemberCount ?? 1),
                    style: TextStyle(
                      fontSize: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(height: 18),
                // Плитки одной высоты, даже если подпись одной из них ушла на
                // вторую строку.
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Action(
                        Ic.chat,
                        'Чат',
                        // Карточку открывают и из группы: там под ней другой чат.
                        () => Phone.instance.openRoom == room.id
                            ? Navigator.maybePop(context)
                            : openChat(context, room),
                      ),
                      _Action(Ic.call, 'Звонок', () => _call(video: false)),
                      _Action(Ic.video, 'Видео', () => _call(video: true)),
                      _Action(
                        muted ? Ic.bellOff : Ic.bell,
                        // Подпись называет то, что сейчас: выключенный звук
                        // виден светлой плашкой.
                        !muted ? 'Звук есть' : quietShort(room) ?? 'Без звука',
                        () => unawaited(
                          toggleQuiet(context, room).whenComplete(() {
                            if (mounted) setState(() {});
                          }),
                        ),
                        on: muted,
                        hint: muted
                            ? 'Уведомления выключены. Включить'
                            : 'Выключить уведомления этого чата',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static String _count(int n) => membersCount(n);
}

/// «4 участника», «12 участников».
String membersCount(int n) {
  final tail = n % 100 > 10 && n % 100 < 20 ? 0 : n % 10;
  return '$n ${switch (tail) {
    1 => 'участник',
    2 || 3 || 4 => 'участника',
    _ => 'участников',
  }}';
}

class _Action extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Плашка-переключатель во включённом состоянии: светлая, с тёмным
  /// значком.
  final bool on;
  final String? hint;
  const _Action(
    this.icon,
    this.label,
    this.onTap, {
    this.on = false,
    this.hint,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = on ? Colors.white : chosenInk(scheme);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Semantics(
          button: true,
          hint: hint,
          child: Material(
            color: on ? cobalt : ChatColors.of(context).glass,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(3, 11, 3, 10),
                child: Column(
                  children: [
                    Icon(icon, size: 25, color: color),
                    const SizedBox(height: 5),
                    // Один размер у всех плиток: своя подгонка у каждой делала
                    // ряд кривым.
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textScaler: MediaQuery.textScalerOf(context)
                          .clamp(maxScaleFactor: 1.2),
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.15,
                        fontWeight: FontWeight.w500,
                        color: color,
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
}

/// Мелкая подпись и значение под ней: логин, настоящее имя.
class _Fact extends StatelessWidget {
  final String label;
  final String value;
  const _Fact(this.label, this.value);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 11),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        SelectableText(value, style: const TextStyle(fontSize: 17)),
      ],
    ),
  );
}

class _SafetyRow extends StatelessWidget {
  final String person;
  final String name;
  const _SafetyRow(this.person, this.name);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Session.instance.guard,
    builder: (context, _) {
      final guard = Session.instance.guard;
      final verified = guard.isVerified(person);
      final changed = guard.isChanged(person);
      return Padding(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: Icon(
            changed
                ? Ic.shieldWarning
                : verified
                ? Ic.verified
                : Ic.lock,
            color: changed
                ? Theme.of(context).colorScheme.error
                : verified
                ? mint
                : null,
          ),
          title: Text(
            changed
                ? 'Ключ сменился'
                : verified
                ? 'Код сверен'
                : 'Чат зашифрован',
          ),
          subtitle: Text(
            changed
                ? 'Проверьте по телефону, что это $name'
                : verified
                ? 'Это точно $name, вас никто не подслушивает'
                : 'Сверьте код, чтобы убедиться, что это $name',
          ),
          trailing: const Icon(Ic.next),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SafetyPage(person: person, name: name),
            ),
          ),
        ),
      );
    },
  );
}

class _Cell extends StatelessWidget {
  final Event event;

  /// Все снимки карточки: в открытом фото их можно листать.
  final List<Event> photos;
  const _Cell(this.event, {required this.photos});

  @override
  Widget build(BuildContext context) {
    final video = event.messageType == MessageTypes.Video;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: () => video
            ? Navigator.of(context).push(
                MaterialPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) => VideoPage(event),
                ),
              )
            : openPhoto(context, event, photos: photos),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (!video || event.hasThumbnail)
              Photo(event, preview: true)
            else
              const ColoredBox(color: callNight),
            if (video)
              const Center(
                child: Icon(Ic.playCircle, size: 36, color: Colors.white),
              ),
          ],
        ),
      ),
    );
  }
}

/// «В сети» или когда человек заходил последний раз.
class PresenceText extends StatefulWidget {
  final String person;
  final Color? color;

  /// В списке родных второй строкой стоит время у человека.
  final bool stacked;
  const PresenceText(
    this.person, {
    super.key,
    this.color,
    this.stacked = false,
  });

  @override
  State<PresenceText> createState() => _PresenceTextState();
}

class _PresenceTextState extends State<PresenceText> {
  CachedPresence? _presence;
  StreamSubscription<CachedPresence>? _changes;
  Timer? _minute;

  @override
  void initState() {
    super.initState();
    // Часы на экране и «только что» не должны отставать.
    _minute = Timer.periodic(const Duration(seconds: 30), (_) {
      setState(() {});
    });
    final client = Session.instance.client;
    _changes = client.onPresenceChanged.stream
        .where((p) => p.userid == widget.person)
        .listen((p) => setState(() => _presence = p));
    unawaited(
      client
          .fetchCurrentPresence(UserId(widget.person))
          .then<void>((p) {
            if (mounted) setState(() => _presence ??= p);
          })
          .catchError((Object _) {}),
    );
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    _minute?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Arrivals.instance,
    builder: (context, _) {
      final clock = Arrivals.instance.clockOf(widget.person);
      final line = presenceLine(_presence);
      final there = clock == null || !widget.stacked
          ? null
          : 'там ${shortClock(clock)}';
      return Text(
        // Важнее, когда человек был в сети. Который у него час, видно в его
        // карточке отдельной строкой.
        there == null ? line : '$line\n$there',
        maxLines: there == null ? 1 : 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          color: widget.color ?? Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );
    },
  );
}

String presenceLine(CachedPresence? presence) {
  if (presence == null) return 'сообщения зашифрованы';
  if (presence.presence == PresenceType.online) return 'в сети';
  final at = LastSeen.of(presence);
  if (at == null) return 'не в сети';
  final ago = DateTime.now().difference(at);
  if (ago.inMinutes < 2) return 'был(а) только что';
  final day = dayTitle(at).toLowerCase();
  final time = shortClock(at);
  return day == 'сегодня' ? 'был(а) в $time' : 'был(а) $day в $time';
}

/// Кого уже решились будить: второй раз за ночь не спрашиваем.
final _woken = <String, DateTime>{};

/// Похоже ли, что родной сейчас не спит: он в сети или только что писал.
Future<bool> _awake(Room room, String peer) async {
  bool recent(DateTime? at) =>
      at != null && DateTime.now().difference(at).inMinutes < 10;
  final last = room.lastEvent;
  if (last?.senderId == peer && recent(last!.originServerTs)) return true;
  try {
    final now = await room.client
        .fetchCurrentPresence(UserId(peer))
        .timeout(const Duration(seconds: 1));
    return now.presence == PresenceType.online || recent(LastSeen.of(now));
  } catch (_) {
    return false;
  }
}

/// Второй звонок поверх первого не начнётся: молчащая кнопка выглядела бы
/// поломкой.
bool busyWithCall(BuildContext context) {
  final call = Calls.instance.current;
  if (call == null) return false;
  showMessage(context, 'Сначала завершите разговор: ${call.title}');
  return true;
}

/// Групповой звонок будит сразу нескольких: если у кого-то ночь, спрашиваем
/// один раз и называем всех.
Future<bool> okToWake(BuildContext context, List<Room> rooms) async {
  if (Prefs.instance.askCall == 2) return true;
  final asleep = <Room>[];
  final names = <String>[];
  for (final room in rooms) {
    final peer = room.peer;
    final there = peer == null ? null : Arrivals.instance.clockOf(peer);
    if (there == null || !Arrivals.isNight(there)) continue;
    if (_woken[peer] case final at?
        when DateTime.now().difference(at).inHours < 8) {
      continue;
    }
    if (await _awake(room, peer!)) continue;
    asleep.add(room);
    names.add('${roomTitle(room)} (${shortClock(there)})');
  }
  if (asleep.isEmpty) return true;
  if (!context.mounted) return false;
  final sure = await _sureToCall(
    context,
    title: 'У родных сейчас ночь',
    text: 'Возможно, спят: ${names.join(', ')}. Звонок может разбудить.',
    button: 'Всё равно позвать',
    video: false,
  );
  if (sure) {
    for (final room in asleep) {
      _woken[room.peer!] = DateTime.now();
    }
  }
  return sure;
}

/// Звонок из шапки чата, карточки и списков. В группе телефоны зазвонят у
/// всех, поэтому один промах пальцем не должен поднимать всю семью. Вопрос
/// перед обычным звонком человек настраивает сам.
Future<void> startCall(
  BuildContext context,
  Room room, {
  required bool video,
}) async {
  if (Calls.instance.current?.room.id == room.id) {
    return Calls.instance.restore();
  }
  if (busyWithCall(context)) return;
  // Разговор уже идёт: это вход в него, никто не зазвонит.
  if (Calls.instance.ongoingIn(room) == null) {
    final ask = Prefs.instance.askCall;
    final peer = room.peer;
    if (!room.personal) {
      final people = (room.summary.mJoinedMemberCount ?? 1) - 1;
      if (!await _sureToCall(
        context,
        title: video ? 'Позвонить всем по видео?' : 'Позвонить всем?',
        text:
            'Телефон зазвонит у каждого в чате '
            '«${room.getLocalizedDisplayname()}»: ${_ringCount(people)}.',
        button: 'Позвонить всем',
        video: video,
      )) {
        return;
      }
    } else if (peer != null && ask != 2) {
      final clock = Arrivals.instance.clockOf(peer);
      final woken = _woken[peer];
      final night =
          clock != null &&
          Arrivals.isNight(clock) &&
          (woken == null || DateTime.now().difference(woken).inHours >= 8) &&
          !await _awake(room, peer);
      if (!context.mounted) return;
      if (night || ask == 1) {
        if (!await _sureToCall(
          context,
          title: night
              ? 'Там сейчас ${shortClock(clock)}'
              : video
              ? 'Позвонить по видео?'
              : 'Позвонить?',
          text: night
              ? '${roomTitle(room)}: возможно, спит. Телефон зазвонит в '
                    'полный звук.'
              : roomTitle(room),
          button: night ? 'Всё равно позвонить' : 'Позвонить',
          video: video,
        )) {
          return;
        }
        if (night) _woken[peer] = DateTime.now();
      }
    }
  }
  await Calls.instance.start(room, video: video);
}

Future<bool> _sureToCall(
  BuildContext context, {
  required String title,
  required String text,
  required String button,
  required bool video,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SheetBody(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: headline.copyWith(fontSize: 20),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, height: 1.35),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: FilledButton.icon(
              onPressed: () => Navigator.pop(sheet, true),
              icon: Icon(video ? Ic.video : Ic.call),
              label: Text(button),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: TextButton(
              onPressed: () => Navigator.pop(sheet, false),
              child: const Text('Не звонить'),
            ),
          ),
        ],
      ),
    ) ??
    false;

String _ringCount(int n) {
  final last = n % 10, tens = n % 100;
  if (last == 1 && tens != 11) return '$n человек';
  if (last >= 2 && last <= 4 && (tens < 12 || tens > 14)) return '$n человека';
  return '$n человек';
}

/// «Без звука»: на вечер, на пару дней или пока человек сам не включит.
/// Если чат уже без звука, одним касанием возвращает звук.
Future<void> toggleQuiet(BuildContext context, Room room) async {
  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (context.mounted) showMessage(context, 'Не получилось сохранить');
    }
  }

  if (Quiet.isMuted(room)) return run(() => Quiet.unmute(room));
  const forever = Duration(days: 36500);
  final time = await showModalBottomSheet<Duration>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SheetBody(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            'Без звука',
            textAlign: TextAlign.center,
            style: headline.copyWith(fontSize: 20),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            'Уведомлений о сообщениях этого чата не будет. Звонки '
            'по-прежнему зазвонят.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, height: 1.35),
          ),
        ),
        for (final (title, time) in const [
          ('На 8 часов', Duration(hours: 8)),
          ('На 2 дня', Duration(days: 2)),
          ('Пока не включу', forever),
        ])
          ListTile(
            leading: Icon(time == forever ? Ic.bellOff : Ic.clock),
            title: Text(title),
            onTap: () => Navigator.pop(sheet, time),
          ),
      ],
    ),
  );
  if (time == null) return;
  await run(() => Quiet.mute(room, time == forever ? null : time));
  if (context.mounted && Quiet.needsOpening(room)) {
    showMessage(
      context,
      'Звук сам не включится: когда срок выйдет, откройте «Свои».',
    );
  }
}

/// На плитке карточки: «До 21:30» или «До 30.12».
String? quietShort(Room room) {
  final until = Quiet.until(room);
  if (until == null) return null;
  String two(int n) => n.toString().padLeft(2, '0');
  // «До 00:30» ночью понятнее, чем завтрашнее число.
  return until.difference(DateTime.now()) < const Duration(hours: 20)
      ? 'До ${two(until.hour)}:${two(until.minute)}'
      : 'До ${two(until.day)}.${two(until.month)}';
}

/// «Без звука до 21:30» или «до 30 декабря».
String? quietLine(Room room) {
  final until = Quiet.until(room);
  if (until == null) return null;
  final sameDay = DateUtils.isSameDay(until, DateTime.now());
  final hh = until.hour.toString().padLeft(2, '0');
  final mm = until.minute.toString().padLeft(2, '0');
  const months = [
    'января',
    'февраля',
    'марта',
    'апреля',
    'мая',
    'июня',
    'июля',
    'августа',
    'сентября',
    'октября',
    'ноября',
    'декабря',
  ];
  return sameDay
      ? 'Без звука до $hh:$mm'
      : 'Без звука до ${until.day} ${months[until.month - 1]}, $hh:$mm';
}

/// Новый пароль показывается один раз, вместе со всем, что нужно для входа.
Future<void> showTemporaryPassword(
  BuildContext context,
  String person,
  String fresh, {
  bool own = false,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(own ? 'Ваш новый пароль' : 'Временный пароль'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            fresh,
            semanticsLabel: 'Пароль: $fresh',
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 16),
          // Для входа нужны все три строки, а логин люди забывают первым.
          SelectableText('Логин: ${person.localpart}'),
          const SizedBox(height: 4),
          SelectableText('Адрес сервера: ${person.domain}'),
          const SizedBox(height: 16),
          Text(
            own
                ? 'Запишите его: больше он нигде не показан. Сменить на свой '
                      'можно здесь же, строкой «Сменить пароль».'
                : 'Передайте лично или по телефону: пароль больше нигде не '
                      'записан. После входа его нужно сменить: «Настройки», '
                      '«Мои телефоны».',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Media.copySecret(fresh);
            if (context.mounted) showMessage(context, 'Пароль скопирован');
          },
          child: const Text('Скопировать'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(own ? 'Пароль записан' : 'Пароль передан'),
        ),
      ],
    ),
  );
}
