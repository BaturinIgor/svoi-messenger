import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../personal.dart';
import '../calls.dart';
import '../phone.dart';
import '../prefs.dart';
import '../quiet.dart';
import '../session.dart';
import 'attachments.dart' show VoiceLine;
import 'chat.dart';
import 'info.dart' show toggleQuiet, quietLine;
import 'people.dart';
import 'profile.dart';
import 'theme.dart';
import 'widgets.dart';

class ChatsPage extends StatelessWidget {
  const ChatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final client = Session.instance.client;
    final surface = Theme.of(context).colorScheme.surface;
    // На низком экране лица родных отняли бы место у переписок.
    final tall = MediaQuery.sizeOf(context).height > 600;
    return AnnotatedRegion(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: peach,
          foregroundColor: ink,
          elevation: 3,
          shape: const StadiumBorder(),
          onPressed: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const PeoplePage())),
          icon: const Icon(Icons.edit_rounded),
          label: const Text(
            'Написать',
            style: TextStyle(
              fontFamily: 'Golos',
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        body: SkyField(
          light: const Alignment(1.15, -.75),
          child: StreamBuilder(
            stream: client.onSync.stream,
            builder: (context, _) {
              final rooms = Session.instance.chats;
              return Column(
                children: [
                  SafeArea(bottom: false, child: _Header(client)),
                  if (tall) _Faces(rooms.where((r) => r.personal).toList()),
                  Expanded(
                    child: Material(
                      color: surface,
                      clipBehavior: Clip.antiAlias,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(32),
                      ),
                      child: Column(
                        children: [
                          const ConnectionLine(),
                          const NoticeLine(),
                          const VoiceLine(),
                          Expanded(
                            child: rooms.isEmpty
                                ? const _Empty()
                                : ListView.builder(
                                    padding: const EdgeInsets.only(
                                      top: 12,
                                      bottom: 104,
                                    ),
                                    itemCount: rooms.length,
                                    itemBuilder: (context, i) => _ChatRow(
                                      rooms[i],
                                      key: ValueKey(rooms[i].id),
                                    ),
                                  ),
                          ),
                        ],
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
}

class _Header extends StatefulWidget {
  final Client client;
  const _Header(this.client);

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> {
  Profile? _me;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final me = await widget.client.fetchOwnProfile();
      if (mounted) setState(() => _me = me);
    } catch (_) {
      // Без связи останется первая буква логина.
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
    child: Row(
      children: [
        const Expanded(
          child: Text(
            'Чаты',
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontFamily: displayFont,
              fontSize: 30,
              height: 1.1,
              fontWeight: FontWeight.w700,
              letterSpacing: -1,
              color: Colors.white,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Профиль',
          onPressed: () async {
            await Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ProfilePage()),
            );
            if (mounted) unawaited(_load());
          },
          icon: Container(
            padding: const EdgeInsets.all(2),
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: Avatar(
              name: _me == null
                  ? widget.client.userID?.localpart ?? ''
                  : Session.nameOf(_me!),
              photo: _me?.avatarUrl,
              size: 38,
            ),
          ),
        ),
      ],
    ),
  );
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
                  color: fresh ? peach : const Color(0x4DFFFFFF),
                  shape: BoxShape.circle,
                ),
                child: Avatar(name: name, photo: photo, size: 66),
              ),
              const SizedBox(height: 6),
              Text(
                name,
                maxLines: 2,
                textAlign: TextAlign.center,
                textScaler: MediaQuery.textScalerOf(context)
                    .clamp(maxScaleFactor: 1.3),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.2,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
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
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.forum_rounded,
            size: 64,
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
            'Здесь появятся чаты с родными.\nНажмите «Написать», чтобы начать.',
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
        : '${last.senderFromMemoryOrFallback.calcDisplayname()}: ';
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
                            color: muted ? scheme.onSurfaceVariant : cobalt,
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
