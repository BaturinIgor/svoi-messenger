import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:matrix/matrix.dart';

import '../calls.dart';
import '../guard.dart';
import '../session.dart';
import 'theme.dart';
import 'trust.dart';
import 'widgets.dart';

void openChat(BuildContext context, Room room) =>
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => ChatPage(room)));

class ChatPage extends StatefulWidget {
  final Room room;
  const ChatPage(this.room, {super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  Timeline? _timeline;
  Event? _replyTo;
  bool _loadingHistory = false;
  bool _typing = false;
  Timer? _typingTimer;
  String? _lastRead;
  StreamSubscription<SyncUpdate>? _keysWatch;

  Room get room => widget.room;
  Guard get _guard => Session.instance.guard;

  @override
  void initState() {
    super.initState();
    _guard.addListener(_onGuard);
    _keysWatch = room.client.onSync.stream
        .where(
          (sync) =>
              (sync.deviceLists?.changed?.isNotEmpty ?? false) ||
              (sync.rooms?.join?[room.id]?.timeline?.events?.any(
                    (e) => e.type == EventTypes.RoomMember,
                  ) ??
                  false),
        )
        .listen((_) => unawaited(_check()));
    unawaited(_check());
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    unawaited(_load());
  }

  void _onGuard() {
    if (mounted) setState(() {});
  }

  /// Можно ли сейчас отправлять. Причину отказа показывает баннер.
  Future<bool> _check() async {
    try {
      return (await _guard.check(room)).ok;
    } catch (e) {
      Logs().w('Ключи не проверились', e);
      // Без связи с сервером остаётся последний известный итог.
      return _guard.of(room)?.ok ?? false;
    }
  }

  Future<void> _load() async {
    final timeline = await room.getTimeline(onUpdate: _onUpdate);
    if (!mounted) return timeline.cancelSubscriptions();
    setState(() => _timeline = timeline);
    _markRead();
    if (_visible().length < 20) unawaited(_loadHistory());
  }

  void _onUpdate() {
    if (!mounted) return;
    setState(() {});
    _markRead();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _markRead();
  }

  /// Прочитано только то, что действительно на экране открытого приложения.
  void _markRead() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    final newest = _timeline?.events
        .where((e) => e.status == EventStatus.synced)
        .firstOrNull;
    if (newest == null || newest.eventId == _lastRead) return;
    if (room.notificationCount == 0 && newest.senderId == room.client.userID) {
      return;
    }
    _lastRead = newest.eventId;
    unawaited(
      _timeline!.setReadMarker().catchError((Object _) => _lastRead = null),
    );
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 600) unawaited(_loadHistory());
  }

  Future<void> _loadHistory() async {
    final timeline = _timeline;
    if (timeline == null || _loadingHistory || !timeline.canRequestHistory) {
      return;
    }
    setState(() => _loadingHistory = true);
    try {
      await timeline.requestHistory();
    } catch (e) {
      Logs().w('История не загрузилась', e);
    }
    if (mounted) setState(() => _loadingHistory = false);
  }

  List<Event> _visible() => [
    for (final e in _timeline?.events ?? const <Event>[])
      if (e.type == EventTypes.Message ||
          e.type == EventTypes.Encrypted ||
          e.type == CallEvents.end)
        if (e.relationshipType != RelationshipTypes.edit) e,
  ];

  /// Сколько верхних (новых) событий собеседники ещё не прочитали.
  int _readFrom(List<Event> events) {
    final others = room.receiptState.global.otherUsers.values;
    if (others.isEmpty) return events.length;
    final latest = others.map((r) => r.ts).reduce((a, b) => a > b ? a : b);
    final byTime = events.indexWhere(
      (e) => e.originServerTs.millisecondsSinceEpoch <= latest,
    );
    return byTime < 0 ? events.length : byTime;
  }

  void _onTyping(String text) {
    _typingTimer?.cancel();
    if (text.isEmpty) return _setTyping(false);
    _setTyping(true);
    _typingTimer = Timer(const Duration(seconds: 6), () => _setTyping(false));
  }

  void _setTyping(bool value) {
    if (_typing == value) return;
    _typing = value;
    unawaited(room.setTyping(value, timeout: 8000).catchError((Object _) {}));
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final reply = _replyTo;
    if (!await _check() || !mounted || _input.text.trim() != text) return;
    _input.clear();
    _setTyping(false);
    setState(() => _replyTo = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await room.sendTextEvent(
      text,
      inReplyTo: reply,
      parseMarkdown: false,
      parseCommands: false,
    );
  }

  Future<void> _sendPhoto(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 85,
      );
      if (picked == null || !await _check()) return;
      final file = await MatrixImageFile.create(
        bytes: await picked.readAsBytes(),
        name: 'photo.jpg',
        mimeType: picked.mimeType ?? 'image/jpeg',
        nativeImplementations: room.client.nativeImplementations,
      );
      await room.sendFileEvent(file);
    } on PlatformException {
      if (mounted) {
        showMessage(context, 'Разрешите доступ к фото в настройках телефона');
      }
    } catch (e) {
      Logs().w('Фото не отправилось', e);
      if (mounted) showMessage(context, 'Фото не отправилось');
    }
  }

  void _pickPhoto() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Выбрать фото'),
            onTap: () {
              Navigator.pop(sheet);
              unawaited(_sendPhoto(ImageSource.gallery));
            },
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Сфотографировать'),
            onTap: () {
              Navigator.pop(sheet);
              unawaited(_sendPhoto(ImageSource.camera));
            },
          ),
        ],
      ),
    ),
  );

  void _openMenu(Event event) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.reply_rounded),
            title: const Text('Ответить'),
            onTap: () {
              Navigator.pop(sheet);
              setState(() => _replyTo = event);
              _focus.requestFocus();
            },
          ),
          if (event.messageType == MessageTypes.Text)
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Скопировать'),
              onTap: () {
                Navigator.pop(sheet);
                unawaited(
                  Clipboard.setData(ClipboardData(text: event.plaintextBody)),
                );
              },
            ),
          if (event.senderId == room.client.userID)
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Удалить у всех'),
              onTap: () async {
                Navigator.pop(sheet);
                try {
                  await event.redactEvent();
                } catch (_) {
                  if (mounted) showMessage(context, 'Не удалось удалить');
                }
              },
            ),
        ],
      ),
    ),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _guard.removeListener(_onGuard);
    unawaited(_keysWatch?.cancel());
    _typingTimer?.cancel();
    _setTyping(false);
    _timeline?.cancelSubscriptions();
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final events = _visible();
    final readFrom = _readFrom(events);
    final name = room.getLocalizedDisplayname();
    final colors = ChatColors.of(context);
    return Scaffold(
      backgroundColor: colors.wall,
      appBar: AppBar(
        titleSpacing: 0,
        title: Semantics(
          button: true,
          container: true,
          child: InkWell(
            onTap: () => openRoomInfo(context, room),
            child: Row(
              children: [
                Avatar(name: name, photo: room.avatar, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17),
                      ),
                      _Status(room),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Позвонить',
            onPressed: () => Calls.instance.start(room, video: false),
            icon: const Icon(Icons.call_outlined),
          ),
          IconButton(
            tooltip: 'Видеозвонок',
            onPressed: () => Calls.instance.start(room, video: true),
            icon: const Icon(Icons.videocam_outlined),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _timeline == null
                ? const Center(child: CircularProgressIndicator())
                : events.isEmpty && !_loadingHistory
                ? const Center(child: Text('Напишите первым'))
                : ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    padding: const EdgeInsets.fromLTRB(10, 12, 10, 8),
                    itemCount: events.length + (_loadingHistory ? 1 : 0),
                    itemBuilder: (context, i) {
                      if (i == events.length) {
                        return const Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      final event = events[i];
                      final older = i + 1 < events.length
                          ? events[i + 1]
                          : null;
                      final newDay =
                          older == null ||
                          !DateUtils.isSameDay(
                            older.originServerTs,
                            event.originServerTs,
                          );
                      return Column(
                        key: ValueKey(event.transactionId ?? event.eventId),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (newDay) _Day(event.originServerTs),
                          event.type == CallEvents.end
                              ? _CallRow(event)
                              : _Bubble(
                                  event: event.getDisplayEvent(_timeline!),
                                  timeline: _timeline!,
                                  read: i >= readFrom,
                                  joined:
                                      !newDay &&
                                      older.senderId == event.senderId &&
                                      older.type != CallEvents.end,
                                  showName: !room.isDirectChat,
                                  onLongPress: () => _openMenu(event),
                                  onRetry: () async {
                                    if (await _check()) await event.sendAgain();
                                  },
                                ),
                        ],
                      );
                    },
                  ),
          ),
          if (_guard.of(room)?.ok == false)
            TrustBanner(room)
          else
            _Composer(
              input: _input,
              focus: _focus,
              replyTo: _replyTo,
              onCancelReply: () => setState(() => _replyTo = null),
              onChanged: _onTyping,
              onPhoto: _pickPhoto,
              onSend: _send,
            ),
        ],
      ),
    );
  }
}

class _Status extends StatelessWidget {
  final Room room;
  const _Status(this.room);

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: Session.instance.client.onSync.stream,
    builder: (context, _) {
      final typing = room.typingUsers
          .where((u) => u.id != room.client.userID)
          .toList();
      final text = typing.isEmpty
          ? !room.encrypted
                ? 'Не зашифрован'
                : room.isDirectChat &&
                      Session.instance.guard.isVerified(
                        room.directChatMatrixID!,
                      )
                ? 'Зашифрован, код сверен'
                : 'Зашифрован'
          : room.isDirectChat
          ? 'печатает…'
          : '${typing.first.calcDisplayname()} печатает…';
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w400,
          color: typing.isEmpty
              ? Theme.of(context).colorScheme.onSurfaceVariant
              : Theme.of(context).colorScheme.primary,
        ),
      );
    },
  );
}

class _Day extends StatelessWidget {
  final DateTime day;
  const _Day(this.day);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 14),
    child: Text(
      dayTitle(day),
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 13,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _CallRow extends StatelessWidget {
  final Event event;
  const _CallRow(this.event);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final missed = event.content['reason'] == 'missed';
    final color = missed ? scheme.error : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            event.content['video'] == true
                ? Icons.videocam_outlined
                : missed
                ? Icons.phone_missed_outlined
                : Icons.call_outlined,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 8),
          Text(
            '${callSummary(event)} · '
            '${DateFormat.Hm().format(event.originServerTs)}',
            style: TextStyle(fontSize: 14, color: color),
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final Event event;
  final Timeline timeline;
  final bool read;
  final bool joined;
  final bool showName;
  final VoidCallback onLongPress;
  final VoidCallback onRetry;
  const _Bubble({
    required this.onRetry,
    required this.event,
    required this.timeline,
    required this.read,
    required this.joined,
    required this.showName,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = ChatColors.of(context);
    final mine = event.senderId == event.room.client.userID;
    final muted = scheme.onSurfaceVariant;
    final genuine =
        !event.room.encrypted || Session.instance.guard.looksGenuine(event);
    final photo =
        genuine &&
        !event.redacted &&
        event.messageType == MessageTypes.Image &&
        event.hasAttachment;
    final plain =
        genuine &&
        !event.redacted &&
        event.type == EventTypes.Message &&
        event.messageType != MessageTypes.BadEncrypted;
    final failed = event.status == EventStatus.error;
    final meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          DateFormat.Hm().format(event.originServerTs),
          style: TextStyle(fontSize: 12, color: muted),
        ),
        if (mine) ...[
          const SizedBox(width: 4),
          Icon(
            failed
                ? Icons.error_outline_rounded
                : event.status == EventStatus.sending
                ? Icons.schedule_rounded
                : read
                ? Icons.done_all_rounded
                : Icons.done_rounded,
            size: 16,
            color: failed
                ? scheme.error
                : read
                ? scheme.primary
                : muted,
            semanticLabel: failed
                ? 'Не отправлено'
                : read
                ? 'Прочитано'
                : 'Отправлено',
          ),
        ],
      ],
    );
    final sender = event.senderFromMemoryOrFallback.calcDisplayname();
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width.clamp(0, 640) * .8,
        ),
        child: Padding(
          padding: EdgeInsets.only(top: joined ? 3 : 10),
          child: Material(
            color: mine ? colors.mine : colors.theirs,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onLongPress: plain ? onLongPress : null,
              onTap: failed
                  ? onRetry
                  : photo
                  ? () => _openPhoto(context)
                  : null,
              child: Padding(
                padding: photo
                    ? const EdgeInsets.all(4)
                    : const EdgeInsets.fromLTRB(14, 9, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showName && !mine && !joined)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          photo ? 8 : 0,
                          photo ? 4 : 0,
                          8,
                          3,
                        ),
                        child: Text(
                          sender,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    if (event.inReplyToEventId() != null && plain)
                      _Quote(event: event, timeline: timeline),
                    if (photo) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Photo(event, preview: true),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 6, 2),
                        child: meta,
                      ),
                    ] else
                      Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.end,
                        spacing: 10,
                        children: [
                          Text(
                            plain
                                ? event.calcUnlocalizedBody(
                                    hideReply: true,
                                    hideEdit: true,
                                    plaintextBody: true,
                                  )
                                : preview(event),
                            style: TextStyle(
                              fontSize: 17,
                              height: 1.35,
                              color: plain ? null : muted,
                            ),
                          ),
                          meta,
                        ],
                      ),
                    if (failed)
                      Text(
                        'Не отправлено. Нажмите, чтобы повторить.',
                        style: TextStyle(fontSize: 13, color: scheme.error),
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

  void _openPhoto(BuildContext context) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
        ),
        body: InteractiveViewer(
          maxScale: 5,
          child: Center(child: Photo(event, preview: false)),
        ),
      ),
    ),
  );
}

class _Quote extends StatelessWidget {
  final Event event;
  final Timeline timeline;
  const _Quote({required this.event, required this.timeline});

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: event.getReplyEvent(timeline),
    builder: (context, snapshot) {
      final original = snapshot.data;
      if (original == null) return const SizedBox.shrink();
      final scheme = Theme.of(context).colorScheme;
      return Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              original.senderFromMemoryOrFallback.calcDisplayname(),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: scheme.primary,
              ),
            ),
            Text(
              preview(original),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14),
            ),
          ],
        ),
      );
    },
  );
}

/// Фото расшифровывается на телефоне; в ленте показывается уменьшенная копия.
class Photo extends StatefulWidget {
  final Event event;
  final bool preview;
  const Photo(this.event, {super.key, required this.preview});

  @override
  State<Photo> createState() => _PhotoState();
}

class _PhotoState extends State<Photo> {
  late Future<Uint8List> _bytes = _load();

  Future<Uint8List> _load() async =>
      (await widget.event.downloadAndDecryptAttachment(
        getThumbnail: widget.preview && widget.event.hasThumbnail,
      )).bytes;

  @override
  Widget build(BuildContext context) {
    final info = widget.event.infoMap;
    final w = (info['w'] as num?)?.toDouble() ?? 4;
    final h = (info['h'] as num?)?.toDouble() ?? 3;
    final ratio = (w > 0 && h > 0 ? w / h : 4 / 3).clamp(.6, 2.2);
    final image = FutureBuilder(
      future: _bytes,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: IconButton(
              tooltip: 'Загрузить ещё раз',
              onPressed: () => setState(() => _bytes = _load()),
              icon: const Icon(Icons.refresh_rounded),
            ),
          );
        }
        final bytes = snapshot.data;
        if (bytes == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return Image.memory(
          bytes,
          fit: widget.preview ? BoxFit.cover : BoxFit.contain,
          gaplessPlayback: true,
          semanticLabel: 'Фото',
        );
      },
    );
    if (!widget.preview) return image;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: AspectRatio(aspectRatio: ratio.toDouble(), child: image),
    );
  }
}

class _Composer extends StatelessWidget {
  final TextEditingController input;
  final FocusNode focus;
  final Event? replyTo;
  final VoidCallback onCancelReply;
  final ValueChanged<String> onChanged;
  final VoidCallback onPhoto;
  final VoidCallback onSend;
  const _Composer({
    required this.input,
    required this.focus,
    required this.replyTo,
    required this.onCancelReply,
    required this.onChanged,
    required this.onPhoto,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reply = replyTo;
    return ColoredBox(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (reply != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 4, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Ответ: ${preview(reply)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: scheme.primary),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Не отвечать',
                      onPressed: onCancelReply,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: 'Отправить фото',
                    onPressed: onPhoto,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                  ),
                  Expanded(
                    child: TextField(
                      controller: input,
                      focusNode: focus,
                      onChanged: onChanged,
                      minLines: 1,
                      maxLines: 6,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(fontSize: 17),
                      decoration: const InputDecoration(
                        hintText: 'Сообщение',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ValueListenableBuilder(
                    valueListenable: input,
                    builder: (context, value, _) => IconButton.filled(
                      tooltip: 'Отправить',
                      onPressed: value.text.trim().isEmpty ? null : onSend,
                      icon: const Icon(Icons.arrow_upward_rounded),
                    ),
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
