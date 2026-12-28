import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../personal.dart';
import '../prefs.dart';
import '../quiet.dart';
import '../lock.dart';
import '../media.dart';
import '../calls.dart';
import '../session.dart';
import 'attachments.dart';
import 'crop.dart';
import 'photo.dart';
import 'glass.dart';
import 'theme.dart';
import 'trust.dart';
import 'widgets.dart';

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
          'Появится новый временный пароль, старый перестанет '
          'подходить. Сообщения он не откроет: для них нужен ключ '
          'восстановления.\n\n'
          'Отключайте телефоны, только если телефон потерян или украден. '
          'Он выйдет из аккаунта, и переписка на нём сотрётся. Вернуть её '
          'на новом телефоне можно только ключом восстановления: если '
          'человек его не записал, старые сообщения пропадут.\n\n'
          'Человек просто забыл пароль, а телефон у него в руках? '
          'Выбирайте «Только пароль».',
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
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Временный пароль'),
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
              const SizedBox(height: 12),
              Text(
                'Передайте его лично или по телефону: больше он нигде не '
                'записан. После входа пусть $name сменит пароль: «Профиль», '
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
              child: const Text('Я передал'),
            ),
          ],
        ),
      );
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
    return Scaffold(
      body: Glow(
        child: StreamBuilder(
          stream: room.client.onSync.stream,
          builder: (context, _) {
            final name = roomTitle(room);
            final pictures = _pictures();
            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: SafeArea(
                    bottom: false,
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const Padding(
                              padding: EdgeInsets.all(4),
                              child: BackButton(),
                            ),
                            const Spacer(),
                            if (peer != null)
                              IconButton(
                                tooltip: 'Назвать по-своему',
                                onPressed: () => _nickname(peer),
                                icon: const Icon(Icons.edit_rounded),
                              ),
                            if (canEdit)
                              IconButton(
                                tooltip: 'Изменить название',
                                onPressed: _rename,
                                icon: const Icon(Icons.edit_rounded),
                              ),
                            const SizedBox(width: 8),
                          ],
                        ),
                        Semantics(
                          button: canEdit,
                          label: canEdit ? 'Сменить фото группы' : null,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: canEdit ? _photo : null,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                              ),
                              child: Avatar(
                                name: name,
                                photo: room.avatar,
                                size: 124,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            name,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: nameHeadline(name).copyWith(fontSize: 24),
                          ),
                        ),
                        const SizedBox(height: 4),
                        if (peer != null &&
                            Prefs.instance.nicknames[peer] != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                            child: Text(
                              'Для остальных: '
                              '${room.unsafeGetUserFromMemoryOrFallback(UserId(peer)).calcDisplayname()}',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        if (peer != null)
                          PresenceText(peer, color: scheme.onSurfaceVariant)
                        else
                          Text(
                            _count(room.summary.mJoinedMemberCount ?? 1),
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        const SizedBox(height: 18),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          // Плитки одной высоты, даже если подпись одной
                          // из них ушла на вторую строку.
                          child: IntrinsicHeight(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _Action(
                                  Icons.call_rounded,
                                  'Звонок',
                                  () => _call(video: false),
                                ),
                                _Action(
                                  Icons.videocam_rounded,
                                  'Видео',
                                  () => _call(video: true),
                                ),
                                _Action(
                                  muted
                                      ? Icons.notifications_off_rounded
                                      : Icons.notifications_rounded,
                                  // Подпись называет то, что сейчас: выключенный
                                  // звук виден светлой плашкой.
                                  muted ? 'Без звука' : 'Звук есть',
                                  () => unawaited(
                                    toggleQuiet(context, room).whenComplete(() {
                                      if (mounted) setState(() {});
                                    }),
                                  ),
                                  on: muted,
                                  hint: muted
                                      ? 'Включить уведомления этого чата'
                                      : 'Выключить уведомления этого чата',
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                      ],
                    ),
                  ),
                ),
                if (_busy)
                  const SliverToBoxAdapter(
                    child: LinearProgressIndicator(minHeight: 3),
                  ),
                if (peer != null) ...[
                  SliverToBoxAdapter(child: _SafetyRow(peer, name)),
                  if (Session.instance.isAdmin)
                    SliverToBoxAdapter(
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                        ),
                        leading: const Icon(Icons.lock_reset_rounded),
                        title: const Text('Сбросить пароль'),
                        subtitle: const Text('Если человек его забыл'),
                        onTap: () => _resetPassword(peer, name),
                      ),
                    ),
                ] else ...[
                  SliverToBoxAdapter(child: MembersList(room)),
                  SliverToBoxAdapter(
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                      ),
                      leading: Icon(Icons.logout_rounded, color: scheme.error),
                      title: Text(
                        'Выйти из группы',
                        style: TextStyle(color: scheme.error),
                      ),
                      onTap: _leave,
                    ),
                  ),
                ],
                if (pictures.isNotEmpty) ...[
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(20, 20, 20, 10),
                      child: Text(
                        'Фото и видео',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverGrid.builder(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 150,
                            mainAxisSpacing: 4,
                            crossAxisSpacing: 4,
                          ),
                      itemCount: pictures.length,
                      itemBuilder: (context, i) => ClipRRect(
                        key: ValueKey(pictures[i].eventId),
                        borderRadius: BorderRadius.circular(10),
                        child: _Cell(pictures[i], photos: pictures),
                      ),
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
  Widget build(BuildContext context) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Semantics(
        button: true,
        hint: hint,
        child: Pane(
          radius: BorderRadius.circular(22),
          strength: on ? .95 : .72,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: onTap,
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    children: [
                      Icon(
                        icon,
                        size: 26,
                        color: on
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(height: 4),
                      // Один размер у всех трёх плиток: своя подгонка у
                      // каждой делала ряд кривым. Длинная подпись
                      // переносится на вторую строку.
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textScaler: MediaQuery.textScalerOf(context)
                              .clamp(maxScaleFactor: 1.25),
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.15,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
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
        padding: const EdgeInsets.only(top: 8),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: Icon(
            changed
                ? Icons.gpp_maybe_rounded
                : verified
                ? Icons.verified_user_rounded
                : Icons.lock_rounded,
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
          trailing: const Icon(Icons.chevron_right_rounded),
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
                child: Icon(
                  Icons.play_circle_fill_rounded,
                  size: 36,
                  color: Colors.white,
                ),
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
  const PresenceText(this.person, {super.key, this.color});

  @override
  State<PresenceText> createState() => _PresenceTextState();
}

class _PresenceTextState extends State<PresenceText> {
  CachedPresence? _presence;
  StreamSubscription<CachedPresence>? _changes;

  @override
  void initState() {
    super.initState();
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    presenceLine(_presence),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: 14,
      color: widget.color ?? Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

String presenceLine(CachedPresence? presence) {
  if (presence == null) return 'сообщения зашифрованы';
  if (presence.presence == PresenceType.online) return 'в сети';
  final at = presence.lastActiveTimestamp;
  if (at == null) return 'сообщения зашифрованы';
  final ago = DateTime.now().difference(at);
  if (ago.inMinutes < 2) return 'был(а) только что';
  final day = dayTitle(at).toLowerCase();
  final time = shortClock(at);
  return day == 'сегодня' ? 'был(а) в $time' : 'был(а) $day в $time';
}

/// Звонок из шапки чата и из карточки. В группе телефоны зазвонят у всех,
/// поэтому один промах пальцем не должен поднимать всю семью: сначала вопрос.
Future<void> startCall(
  BuildContext context,
  Room room, {
  required bool video,
}) async {
  // В группе уже разговаривают: это вход в разговор, никто не зазвонит.
  if (!room.personal && Calls.instance.ongoingIn(room) == null) {
    final people = (room.summary.mJoinedMemberCount ?? 1) - 1;
    final sure = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SheetBody(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
            child: Text(
              video ? 'Позвонить всем по видео?' : 'Позвонить всем?',
              textAlign: TextAlign.center,
              style: headline.copyWith(fontSize: 20),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Text(
              'Телефон зазвонит у каждого в чате «${room.getLocalizedDisplayname()}»: ${_ringCount(people)}.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, height: 1.35),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: FilledButton.icon(
              onPressed: () => Navigator.pop(sheet, true),
              icon: Icon(video ? Icons.videocam_rounded : Icons.call_rounded),
              label: const Text('Позвонить всем'),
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
    );
    if (sure != true) return;
  }
  await Calls.instance.start(room, video: video);
}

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
            leading: Icon(
              time == forever
                  ? Icons.notifications_off_rounded
                  : Icons.schedule_rounded,
            ),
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
      'Звук вернётся, когда вы откроете «Свои» после срока.',
    );
  }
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
