import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../calls.dart';
import '../session.dart';
import 'chat.dart';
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
          child: StreamBuilder(
            stream: client.onSync.stream,
            builder: (context, _) {
              final rooms = Session.instance.chats;
              final family = rooms.where((r) => r.isDirectChat).toList();
              return Column(
                children: [
                  SafeArea(bottom: false, child: _Header(client)),
                  if (family.isNotEmpty && tall) _Faces(family),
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
              fontSize: 36,
              height: 1.1,
              fontWeight: FontWeight.w800,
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

/// Крупные лица родных: одно касание до звонка.
class _Faces extends StatelessWidget {
  final List<Room> rooms;
  const _Faces(this.rooms);

  @override
  Widget build(BuildContext context) => Container(
    alignment: Alignment.centerLeft,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 18),
      child: Row(
        children: [
          for (final room in rooms)
            Semantics(
              button: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(24),
                onTap: () => _choose(context, room),
                child: SizedBox(
                  width: 88,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: room.notificationCount > 0
                                ? peach
                                : const Color(0x4DFFFFFF),
                            shape: BoxShape.circle,
                          ),
                          child: Avatar(
                            name: roomTitle(room),
                            photo: room.avatar,
                            size: 66,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          roomTitle(room).split(' ').first,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  void _choose(BuildContext context, Room room) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) {
      final name = roomTitle(room);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Avatar(name: name, photo: room.avatar, size: 96),
              const SizedBox(height: 12),
              Text(
                name,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  _Act(Icons.call_rounded, 'Позвонить', mint, () {
                    Navigator.pop(sheet);
                    unawaited(Calls.instance.start(room, video: false));
                  }),
                  _Act(Icons.videocam_rounded, 'Видео', cobalt, () {
                    Navigator.pop(sheet);
                    unawaited(Calls.instance.start(room, video: true));
                  }),
                  _Act(
                    Icons.chat_bubble_rounded,
                    'Открыть чат',
                    const Color(0xFF7A55E0),
                    () {
                      Navigator.pop(sheet);
                      openChat(context, room);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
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

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: Session.instance.client.onSyncStatus.stream,
    builder: (context, snapshot) {
      final offline = snapshot.data?.status == SyncStatus.error;
      return AnimatedSize(
        duration: const Duration(milliseconds: 200),
        child: !offline
            ? const SizedBox(width: double.infinity)
            : Container(
                width: double.infinity,
                color: Theme.of(context).colorScheme.errorContainer,
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: const Text(
                  'Нет связи с сервером, пробуем снова',
                  textAlign: TextAlign.center,
                ),
              ),
      );
    },
  );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        'Здесь появятся чаты с родными.\nНажмите «Написать», чтобы начать.',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 16,
          height: 1.5,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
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
    final mine = last?.senderId == room.client.userID;
    final text = last == null ? '' : preview(last);
    final prefix = text.isEmpty
        ? ''
        : mine
        ? 'Вы: '
        : room.isDirectChat || last == null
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
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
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
                        child: Text(
                          '$prefix$text',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (last != null && last.status.isError)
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
                            color: cobalt,
                          ),
                          child: Text(
                            '$unread',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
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

  void _menu(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: ListTile(
        leading: const Icon(Icons.push_pin_rounded),
        title: Text(room.isFavourite ? 'Открепить' : 'Закрепить наверху'),
        onTap: () async {
          Navigator.pop(sheet);
          try {
            await room.setFavourite(!room.isFavourite);
          } catch (_) {
            if (context.mounted) showMessage(context, 'Не получилось');
          }
        },
      ),
    ),
  );
}
