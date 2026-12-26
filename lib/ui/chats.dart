import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../session.dart';
import 'chat.dart';
import 'people.dart';
import 'profile.dart';
import 'widgets.dart';

class ChatsPage extends StatelessWidget {
  const ChatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final client = Session.instance.client;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Чаты'),
        actions: [
          IconButton(
            tooltip: 'Профиль',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ProfilePage()),
            ),
            icon: const Icon(Icons.account_circle_outlined, size: 28),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const PeoplePage()),
        ),
        icon: const Icon(Icons.edit_rounded),
        label: const Text('Написать'),
      ),
      body: StreamBuilder(
        stream: client.onSync.stream,
        builder: (context, _) {
          final rooms = client.rooms
              .where((r) => r.membership == Membership.join && !r.isSpace)
              .toList();
          return Column(
            children: [
              const ConnectionLine(),
              Expanded(
                child: rooms.isEmpty
                    ? const _Empty()
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 96),
                        itemCount: rooms.length,
                        itemBuilder: (context, i) =>
                            _ChatRow(rooms[i], key: ValueKey(rooms[i].id)),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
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
    final name = room.getLocalizedDisplayname();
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
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Avatar(name: name, photo: room.avatar),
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
                            color: scheme.primary,
                          ),
                          child: Text(
                            '$unread',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: scheme.onPrimary,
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
}
