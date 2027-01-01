import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../arrivals.dart';
import '../personal.dart';
import '../prefs.dart';
import '../session.dart';
import 'chat.dart';
import 'chats.dart';
import 'glass.dart';
import 'icons.dart';
import 'info.dart';
import 'people.dart';
import 'profile.dart';
import 'scene.dart';
import 'widgets.dart';

/// Простой режим для старших: вместо разделов крупные лица, и под каждым
/// «Позвонить» и «Написать». Порядок не меняется от сообщений: лицо всегда
/// там же, где его запомнила рука.
class SimpleHome extends StatelessWidget {
  const SimpleHome({super.key});

  /// Кого рука уже запомнила: сначала закреплённые, потом по имени, группы
  /// после людей.
  static List<Room> order(List<Room> rooms) {
    int rank(Room r) => (r.isFavourite ? 0 : 2) + (r.personal ? 0 : 1);
    return [...rooms]..sort((a, b) {
      final by = rank(a).compareTo(rank(b));
      return by != 0
          ? by
          : roomTitle(a).toLowerCase().compareTo(roomTitle(b).toLowerCase());
    });
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
    value: Theme.of(context).brightness == Brightness.dark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark,
    child: Scaffold(
      body: Stack(
        children: [
          const Dawn(),
          SafeArea(
            bottom: false,
            child: StreamBuilder(
              stream: Session.instance.client.onSync.stream,
              builder: (context, _) => ListenableBuilder(
                listenable: Listenable.merge([
                  Prefs.instance,
                  Arrivals.instance,
                ]),
                builder: (context, _) {
                  final rooms = order(Session.instance.chats);
                  return ListView(
                    padding: EdgeInsets.fromLTRB(
                      14,
                      12,
                      14,
                      MediaQuery.paddingOf(context).bottom + 20,
                    ),
                    children: [
                      const ConnectionLine(),
                      const NoticeLine(),
                      if (rooms.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(20),
                          child: Text(
                            'Здесь будут ваши родные.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 20),
                          ),
                        ),
                      for (final room in rooms) _Person(room),
                      const SizedBox(height: 6),
                      _Quiet(
                        Ic.groupAdd,
                        'Найти родных',
                        () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const PeoplePage(),
                          ),
                        ),
                      ),
                      _Quiet(
                        Ic.settings,
                        'Настройки',
                        () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const _Settings(),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Quiet extends StatelessWidget {
  final IconData icon;
  final String text;
  final VoidCallback onTap;
  const _Quiet(this.icon, this.text, this.onTap);

  @override
  Widget build(BuildContext context) => TextButton.icon(
    style: TextButton.styleFrom(minimumSize: const Size.fromHeight(54)),
    onPressed: onTap,
    icon: Icon(icon, size: 22),
    label: Text(text, style: const TextStyle(fontSize: 18)),
  );
}

class _Settings extends StatelessWidget {
  const _Settings();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        const Dawn(),
        const ProfilePage(),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
            child: GlassButton(
              Ic.back,
              tooltip: 'Назад',
              onTap: () => Navigator.pop(context),
            ),
          ),
        ),
      ],
    ),
  );
}

class _Person extends StatelessWidget {
  final Room room;
  const _Person(this.room);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = roomTitle(room);
    final count = room.notificationCount;
    final fresh = count > 0 || room.markedUnread;
    // Двум большим кнопкам с крупными буквами в ряд тесно.
    final stacked =
        MediaQuery.sizeOf(context).width <
        MediaQuery.textScalerOf(context).scale(10) * 29;
    final call = FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFF14785A),
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(58),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      onPressed: () => unawaited(startCall(context, room, video: false)),
      icon: const Icon(Ic.call, size: 24),
      label: const Text('Позвонить', maxLines: 1),
    );
    final write = FilledButton.icon(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(58),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      onPressed: () => openChat(context, room),
      icon: const Icon(Ic.chat, size: 24),
      label: Text(fresh ? 'Прочитать' : 'Написать', maxLines: 1),
    );
    return Panel(
      margin: const EdgeInsets.only(bottom: 14),
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => openChat(context, room),
                child: Row(
                  children: [
                    Avatar(
                      id: room.peer ?? room.id,
                      name: name,
                      photo: roomPhoto(room),
                      size: 84,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 23,
                              height: 1.2,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          if (fresh)
                            Text(
                              count > 0
                                  ? 'Новых сообщений: $count'
                                  : 'Не прочитано',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: scheme.primary,
                              ),
                            )
                          else if (room.peer case final peer?)
                            PresenceText(
                              peer,
                              color: scheme.onSurfaceVariant,
                              stacked: true,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (stacked) ...[
                call,
                const SizedBox(height: 10),
                write,
              ] else
                Row(
                  children: [
                    Expanded(child: call),
                    const SizedBox(width: 10),
                    Expanded(child: write),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}
