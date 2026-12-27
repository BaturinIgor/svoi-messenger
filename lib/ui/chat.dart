import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:matrix/matrix.dart';

import '../calls.dart';
import '../guard.dart';
import '../photos.dart';
import '../prefs.dart';
import '../reactions.dart';
import '../session.dart';
import '../stickers.dart';
import 'scene.dart';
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
  Event? _editing;
  bool _loadingHistory = false;
  bool _typing = false;
  Timer? _typingTimer;
  String? _lastRead;
  final _opened = DateTime.now();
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
      _timeline!
          .setReadMarker(public: Prefs.instance.showRead)
          .catchError((Object _) => _lastRead = null),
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
    if (value && !Prefs.instance.showTyping) return;
    if (_typing == value) return;
    _typing = value;
    unawaited(room.setTyping(value, timeout: 8000).catchError((Object _) {}));
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final reply = _replyTo;
    final editing = _editing;
    if (!await _check() || !mounted || _input.text.trim() != text) return;
    _input.clear();
    _setTyping(false);
    setState(() => _replyTo = _editing = null);
    if (editing == null && _scroll.hasClients) _scroll.jumpTo(0);
    await room.sendTextEvent(
      text,
      inReplyTo: editing == null ? reply : null,
      editEventId: editing?.eventId,
      parseMarkdown: false,
      parseCommands: false,
    );
  }

  Future<void> _sendSticker(String id) async {
    if (!await _check() || !mounted) return;
    final reply = _replyTo;
    setState(() => _replyTo = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    Prefs.instance.usedSticker(id);
    await room.sendEvent(Stickers.content(id), inReplyTo: reply);
  }

  void _pickSticker() {
    _focus.unfocus();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => _StickerSheet(
        onPick: (id) {
          Navigator.pop(sheet);
          unawaited(_sendSticker(id));
        },
      ),
    );
  }

  Future<void> _react(Event event, String emoji) async {
    if (!event.status.isSynced || !await _check()) return;
    final mine = _reactions()[event.eventId]?[room.client.userID];
    unawaited(HapticFeedback.lightImpact());
    await Reactions.send(room, event.eventId, mine == emoji ? '' : emoji);
  }

  Map<String, Map<String, String>> _reactions() => Reactions.collect([
    for (final e in _timeline?.events ?? const <Event>[])
      if (e.type == Reactions.type &&
          !e.redacted &&
          (!room.encrypted || _guard.looksGenuine(e)))
        (
          sender: e.senderId,
          target: e.content['target'],
          emoji: e.content['emoji'],
        ),
  ]);

  /// Последняя настоящая правка. Открытую правку мог подставить сервер.
  String? _editOf(Event event) {
    final edits =
        event
            .aggregatedEvents(_timeline!, RelationshipTypes.edit)
            .where(
              (e) =>
                  e.senderId == event.senderId &&
                  e.type == EventTypes.Message &&
                  !e.redacted &&
                  (!room.encrypted || _guard.looksGenuine(e)),
            )
            .toList()
          ..sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
    return edits.lastOrNull?.content
        .tryGetMap<String, Object?>('m.new_content')
        ?.tryGet<String>('body');
  }

  Future<void> _sendPhotos(ImageSource source) async {
    final picker = ImagePicker();
    final List<XFile> picked;
    try {
      if (source == ImageSource.camera) {
        final shot = await picker.pickImage(
          source: source,
          maxWidth: 2048,
          maxHeight: 2048,
          imageQuality: 85,
        );
        picked = [?shot];
      } else {
        picked = await picker.pickMultiImage(
          maxWidth: 2048,
          maxHeight: 2048,
          imageQuality: 85,
          limit: 10,
        );
      }
    } on PlatformException catch (e) {
      Logs().w('Фото не открылись', e);
      if (mounted) {
        showMessage(
          context,
          source == ImageSource.camera
              ? 'Разрешите доступ к камере в настройках телефона'
              : 'Не получилось открыть фото',
        );
      }
      return;
    }
    if (picked.isEmpty || !await _check()) return;
    final reply = _replyTo;
    if (mounted) setState(() => _replyTo = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    // Фото уходят по одному и в том порядке, в каком их выбрали.
    for (final (i, file) in picked.indexed) {
      try {
        final photo = await Photos.prepare(
          await file.readAsBytes(),
          'photo.jpg',
        );
        final id = room.client.generateUniqueTransactionId();
        Photos.remember(id, photo);
        await room.sendFileEvent(
          photo.full,
          thumbnail: photo.small,
          txid: id,
          inReplyTo: i == 0 ? reply : null,
        );
      } catch (e) {
        // Само фото остаётся в чате с кнопкой повтора.
        Logs().w('Фото не отправилось', e);
        if (mounted) showMessage(context, sendProblem(e));
      }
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
              unawaited(_sendPhotos(ImageSource.gallery));
            },
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Сфотографировать'),
            onTap: () {
              Navigator.pop(sheet);
              unawaited(_sendPhotos(ImageSource.camera));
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
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: [
                for (final emoji in Prefs.reactions)
                  Expanded(
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () {
                        Navigator.pop(sheet);
                        unawaited(_react(event, emoji));
                      },
                      child: SizedBox(
                        height: 52,
                        child: Center(
                          child: Text(
                            emoji,
                            textScaler: TextScaler.noScaling,
                            style: const TextStyle(fontSize: 32),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.reply_rounded),
            title: const Text('Ответить'),
            onTap: () {
              Navigator.pop(sheet);
              setState(() => _replyTo = event);
              _focus.requestFocus();
            },
          ),
          if (event.messageType == MessageTypes.Text &&
              event.senderId == room.client.userID &&
              event.status.isSynced)
            ListTile(
              leading: const Icon(Icons.edit_rounded),
              title: const Text('Изменить'),
              onTap: () {
                Navigator.pop(sheet);
                setState(() {
                  _replyTo = null;
                  _editing = event;
                  _input.text = _editOf(event) ?? _bodyOf(event);
                });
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
                  Clipboard.setData(
                    ClipboardData(text: _editOf(event) ?? _bodyOf(event)),
                  ),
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
    final reactions = _reactions();
    final readFrom = _readFrom(events);
    return Stack(
      fit: StackFit.expand,
      children: [
        const Wall(),
        Scaffold(
          backgroundColor: Colors.transparent,
          extendBody: true,
          extendBodyBehindAppBar: true,
          appBar: _TopBar(room),
          // Нижняя панель сама поднимается над клавиатурой.
          bottomNavigationBar: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: _guard.of(room)?.ok == false
                ? TrustBanner(room)
                : _Composer(
                    input: _input,
                    focus: _focus,
                    replyTo: _replyTo,
                    editing: _editing != null,
                    onCancelReply: () => setState(() {
                      if (_editing != null) _input.clear();
                      _replyTo = _editing = null;
                    }),
                    onChanged: _onTyping,
                    onPhoto: _pickPhoto,
                    onSticker: Stickers.instance.packs.isEmpty
                        ? null
                        : _pickSticker,
                    onSend: _send,
                  ),
          ),
          body: _timeline == null
              ? const Center(child: CircularProgressIndicator())
              : events.isEmpty && !_loadingHistory
              ? _NoMessages(room)
              : Builder(
                  builder: (context) => ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    padding:
                        MediaQuery.paddingOf(context) +
                        const EdgeInsets.fromLTRB(10, 12, 10, 8),
                    itemCount: events.length + (_loadingHistory ? 1 : 0),
                    itemBuilder: (context, i) => i == events.length
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        : _message(events, i, readFrom, reactions),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _message(
    List<Event> events,
    int i,
    int readFrom,
    Map<String, Map<String, String>> reactions,
  ) {
    bool sameGroup(Event a, Event b) =>
        a.senderId == b.senderId &&
        a.type != CallEvents.end &&
        b.type != CallEvents.end &&
        DateUtils.isSameDay(a.originServerTs, b.originServerTs);
    final event = events[i];
    final older = i + 1 < events.length ? events[i + 1] : null;
    final newDay =
        older == null ||
        !DateUtils.isSameDay(older.originServerTs, event.originServerTs);
    return Column(
      key: ValueKey(event.transactionId ?? event.eventId),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (newDay) _Day(event.originServerTs),
        _Arrive(
          animate: event.originServerTs.isAfter(_opened),
          child: event.type == CallEvents.end
              ? _CallRow(event)
              : _SwipeToReply(
                  onReply: () {
                    setState(() => _replyTo = event);
                    _focus.requestFocus();
                  },
                  child: _Bubble(
                    event: event,
                    edit: _editOf(event),
                    reactions: reactions[event.eventId] ?? const {},
                    onReact: (emoji) => _react(event, emoji),
                    timeline: _timeline!,
                    read: i >= readFrom,
                    joined: older != null && sameGroup(older, event),
                    last: i == 0 || !sameGroup(events[i - 1], event),
                    showName: !room.isDirectChat,
                    onLongPress: () => _openMenu(event),
                    onRetry: () async {
                      if (await _check()) await event.sendAgain();
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class _TopBar extends StatelessWidget implements PreferredSizeWidget {
  final Room room;
  const _TopBar(this.room);

  @override
  Size get preferredSize => const Size.fromHeight(72);

  @override
  Widget build(BuildContext context) {
    final name = roomTitle(room);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Glass(
            radius: 30,
            child: Row(
              children: [
                const BackButton(),
                Expanded(
                  child: Semantics(
                    button: true,
                    container: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(24),
                      onTap: () => openRoomInfo(context, room),
                      child: Row(
                        children: [
                          Avatar(name: name, photo: room.avatar, size: 42),
                          const SizedBox(width: 10),
                          Expanded(
                            child: MediaQuery.withClampedTextScaling(
                              maxScaleFactor: 1.3,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      height: 1.2,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  _Status(room),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Позвонить',
                  onPressed: () => Calls.instance.start(room, video: false),
                  icon: const Icon(Icons.call_rounded),
                ),
                IconButton(
                  tooltip: 'Видеозвонок',
                  onPressed: () => Calls.instance.start(room, video: true),
                  icon: const Icon(Icons.videocam_rounded, size: 27),
                ),
                const SizedBox(width: 6),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NoMessages extends StatelessWidget {
  final Room room;
  const _NoMessages(this.room);

  @override
  Widget build(BuildContext context) {
    final name = roomTitle(room);
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(name: name, photo: room.avatar, size: 112),
            const SizedBox(height: 16),
            const Text(
              'Напишите первым',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

/// Новое сообщение мягко всплывает. Старые при прокрутке не двигаются.
class _Arrive extends StatelessWidget {
  final bool animate;
  final Widget child;
  const _Arrive({required this.animate, required this.child});

  @override
  Widget build(BuildContext context) =>
      !animate || MediaQuery.disableAnimationsOf(context)
      ? child
      : TweenAnimationBuilder(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          child: child,
          builder: (context, t, child) => Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, 24 * (1 - t)),
              child: child,
            ),
          ),
        );
}

/// Сдвиньте сообщение влево, чтобы ответить.
class _SwipeToReply extends StatefulWidget {
  final VoidCallback onReply;
  final Widget child;
  const _SwipeToReply({required this.onReply, required this.child});

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  static const _enough = 52.0;
  double _shift = 0;
  bool _dragging = false;

  void _move(DragUpdateDetails details) {
    final next = (_shift - details.delta.dx).clamp(0.0, 76.0);
    if (_shift < _enough && next >= _enough) {
      unawaited(HapticFeedback.lightImpact());
    }
    setState(() {
      _dragging = true;
      _shift = next;
    });
  }

  void _finish({required bool reply}) {
    if (reply && _shift >= _enough) widget.onReply();
    setState(() {
      _dragging = false;
      _shift = 0;
    });
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onHorizontalDragUpdate: _move,
    onHorizontalDragEnd: (_) => _finish(reply: true),
    onHorizontalDragCancel: () => _finish(reply: false),
    child: Stack(
      alignment: Alignment.centerRight,
      children: [
        if (_shift > 0)
          Opacity(
            opacity: (_shift / _enough).clamp(0, 1),
            child: const CircleAvatar(
              radius: 17,
              backgroundColor: cobalt,
              child: Icon(Icons.reply_rounded, size: 20, color: Colors.white),
            ),
          ),
        AnimatedContainer(
          duration: Duration(milliseconds: _dragging ? 0 : 180),
          curve: Curves.easeOut,
          transform: Matrix4.translationValues(-_shift, 0, 0),
          child: widget.child,
        ),
      ],
    ),
  );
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
    child: Center(
      child: _Pill(
        child: Text(
          dayTitle(day),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
    ),
  );
}

class _Pill extends StatelessWidget {
  final Widget child;
  const _Pill({required this.child});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      shape: const StadiumBorder(),
      color: ChatColors.of(context).glass,
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: child,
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
      child: Center(
        child: _Pill(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                event.content['video'] == true
                    ? Icons.videocam_rounded
                    : missed
                    ? Icons.phone_missed_rounded
                    : Icons.call_rounded,
                size: 18,
                color: color,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '${callSummary(event)} · '
                  '${DateFormat.Hm().format(event.originServerTs)}',
                  style: TextStyle(fontSize: 14, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _bodyOf(Event event) => event.calcUnlocalizedBody(
  hideReply: true,
  hideEdit: true,
  plaintextBody: true,
);

class _Bubble extends StatelessWidget {
  final Event event;
  final Timeline timeline;
  final bool read;
  final bool joined;
  final bool last;
  final bool showName;
  final VoidCallback onLongPress;
  final VoidCallback onRetry;
  final String? edit;
  final Map<String, String> reactions;
  final ValueChanged<String> onReact;
  const _Bubble({
    required this.edit,
    required this.reactions,
    required this.onReact,
    required this.onRetry,
    required this.event,
    required this.timeline,
    required this.read,
    required this.joined,
    required this.last,
    required this.showName,
    required this.onLongPress,
  });

  // Анализатор не знает свойств Юникода, само выражение верное.
  static final _onlyEmoji = RegExp(
    // ignore: valid_regexps
    r'^(?:\p{Extended_Pictographic}|\p{Emoji_Modifier}|\p{Regional_Indicator}|\u200d|\ufe0f|\s)+$',
    unicode: true,
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = ChatColors.of(context);
    final mine = event.senderId == event.room.client.userID;
    final genuine =
        !event.room.encrypted || Session.instance.guard.looksGenuine(event);
    final photo =
        genuine &&
        !event.redacted &&
        event.messageType == MessageTypes.Image &&
        (event.hasAttachment || !event.status.isSent);
    final plain =
        genuine &&
        !event.redacted &&
        event.type == EventTypes.Message &&
        event.messageType != MessageTypes.BadEncrypted;
    final failed = event.status == EventStatus.error;
    final body = edit ?? _bodyOf(event);
    final sticker = plain ? Stickers.instance.assetOf(event) : null;
    final bigEmoji =
        plain &&
        event.messageType == MessageTypes.Text &&
        body.characters.length <= 3 &&
        _onlyEmoji.hasMatch(body);
    // Стикеры и крупные эмодзи лежат прямо на фоне, без пузыря.
    final bare = sticker != null || bigEmoji;
    final onBubble = mine && !bare;
    final text = onBubble ? colors.onMine : scheme.onSurface;
    final muted = onBubble
        ? colors.onMine.withValues(alpha: .82)
        : scheme.onSurfaceVariant;
    final warning = onBubble ? const Color(0xFFFFD9D2) : scheme.error;
    final meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${edit == null ? '' : 'изменено '}'
          '${DateFormat.Hm().format(event.originServerTs)}',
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
                ? warning
                : read && !onBubble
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
            color: bare
                ? Colors.transparent
                : mine
                ? colors.mine
                : colors.theirs,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(!mine && joined ? 8 : 22),
              topRight: Radius.circular(mine && joined ? 8 : 22),
              bottomLeft: Radius.circular(!mine ? (last ? 5 : 8) : 22),
              bottomRight: Radius.circular(mine ? (last ? 5 : 8) : 22),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onLongPress: plain ? onLongPress : null,
              onDoubleTap: plain && !photo && !failed
                  ? () => onReact(Prefs.instance.quickReaction)
                  : null,
              onTap: failed
                  ? onRetry
                  : photo
                  ? () => _openPhoto(context)
                  : null,
              child: Padding(
                padding: bare
                    ? const EdgeInsets.symmetric(vertical: 4)
                    : photo
                    ? const EdgeInsets.all(4)
                    : const EdgeInsets.fromLTRB(14, 9, 12, 8),
                child: Column(
                  crossAxisAlignment: bare && mine
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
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
                      _Quote(
                        event: event,
                        timeline: timeline,
                        ink: onBubble ? colors.onMine : scheme.primary,
                        text: text,
                      ),
                    if (photo) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Photo(event, preview: true),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 6, 2),
                        child: meta,
                      ),
                    ] else if (bare) ...[
                      if (sticker != null)
                        Stack(
                          alignment: Alignment.bottomRight,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: Image.asset(
                                sticker,
                                width: 176,
                                height: 176,
                                semanticLabel: 'Стикер',
                              ),
                            ),
                            _Pill(child: meta),
                          ],
                        )
                      else ...[
                        Text(
                          body,
                          style: const TextStyle(fontSize: 56, height: 1.2),
                        ),
                        _Pill(child: meta),
                      ],
                    ] else
                      Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.end,
                        spacing: 10,
                        children: [
                          Text(
                            plain ? body : preview(event),
                            style: TextStyle(
                              fontSize: 17 * Prefs.instance.textScale,
                              height: 1.35,
                              color: plain ? text : muted,
                            ),
                          ),
                          meta,
                        ],
                      ),
                    if (reactions.isNotEmpty && plain)
                      _ReactionRow(
                        reactions: reactions,
                        me: event.room.client.userID!,
                        light: onBubble,
                        onReact: onReact,
                      ),
                    if (failed)
                      Text(
                        'Не отправлено. Нажмите, чтобы повторить.',
                        style: TextStyle(fontSize: 13, color: warning),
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

class _ReactionRow extends StatelessWidget {
  final Map<String, String> reactions;
  final String me;
  final bool light;
  final ValueChanged<String> onReact;
  const _ReactionRow({
    required this.reactions,
    required this.me,
    required this.light,
    required this.onReact,
  });

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final emoji in reactions.values) {
      counts[emoji] = (counts[emoji] ?? 0) + 1;
    }
    final base = light ? Colors.white : Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 6, 0, 2),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final MapEntry(key: emoji, value: count) in counts.entries)
            Semantics(
              button: true,
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: () => onReact(emoji),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    color: base.withValues(
                      alpha: reactions[me] == emoji ? .32 : .14,
                    ),
                  ),
                  child: Text(
                    count == 1 ? emoji : '$emoji $count',
                    style: TextStyle(
                      fontSize: 15,
                      color: light ? Colors.white : null,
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

class _Quote extends StatelessWidget {
  final Event event;
  final Timeline timeline;
  final Color ink;
  final Color text;
  const _Quote({
    required this.event,
    required this.timeline,
    required this.ink,
    required this.text,
  });

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: event.getReplyEvent(timeline),
    builder: (context, snapshot) {
      final original = snapshot.data;
      if (original == null) return const SizedBox.shrink();
      return Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
        decoration: BoxDecoration(
          color: ink.withValues(alpha: .16),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              original.senderFromMemoryOrFallback.calcDisplayname(),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
            Text(
              preview(original),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: text),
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

  Future<Uint8List> _load() =>
      Photos.load(widget.event, small: widget.preview).catchError((Object e) {
        Logs().w('Фото не открылось', e);
        throw e;
      });

  @override
  Widget build(BuildContext context) {
    final info = widget.event.infoMap;
    final w = (info['w'] as num?)?.toDouble() ?? 4;
    final h = (info['h'] as num?)?.toDouble() ?? 3;
    final ratio = (w > 0 && h > 0 ? w / h : 4 / 3).clamp(.6, 2.2);
    final image = FutureBuilder(
      future: _bytes,
      initialData: Photos.cached(widget.event, small: widget.preview),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null && snapshot.hasError) {
          return Center(
            child: TextButton.icon(
              onPressed: () => setState(() => _bytes = _load()),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Загрузить ещё раз'),
            ),
          );
        }
        if (bytes == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return Image.memory(
          bytes,
          fit: widget.preview ? BoxFit.cover : BoxFit.contain,
          gaplessPlayback: true,
          semanticLabel: 'Фото',
          errorBuilder: (_, _, _) =>
              const Center(child: Icon(Icons.broken_image_outlined, size: 40)),
        );
      },
    );
    if (!widget.preview) return image;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: AspectRatio(
        aspectRatio: ratio.toDouble(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            image,
            if (widget.event.status == EventStatus.sending)
              const Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0x8C000000),
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox.square(
                      dimension: 26,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: Colors.white,
                        semanticsLabel: 'Отправляется',
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  final TextEditingController input;
  final FocusNode focus;
  final Event? replyTo;
  final bool editing;
  final VoidCallback onCancelReply;
  final ValueChanged<String> onChanged;
  final VoidCallback onPhoto;
  final VoidCallback? onSticker;
  final VoidCallback onSend;
  const _Composer({
    required this.input,
    required this.focus,
    required this.replyTo,
    required this.editing,
    required this.onCancelReply,
    required this.onChanged,
    required this.onPhoto,
    required this.onSticker,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reply = replyTo;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Glass(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (reply != null || editing)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 4, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          reply == null
                              ? 'Изменить сообщение'
                              : 'Ответ: ${preview(reply)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: scheme.primary),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Отмена',
                        onPressed: onCancelReply,
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 5, 5, 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    IconButton(
                      tooltip: 'Отправить фото',
                      onPressed: onPhoto,
                      icon: const Icon(Icons.add_photo_alternate_rounded),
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
                          filled: false,
                          border: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 13,
                          ),
                        ),
                      ),
                    ),
                    if (onSticker != null)
                      IconButton(
                        tooltip: 'Стикеры',
                        onPressed: onSticker,
                        icon: const Icon(Icons.emoji_emotions_rounded),
                      ),
                    ValueListenableBuilder(
                      valueListenable: input,
                      builder: (context, value, _) => IconButton.filled(
                        tooltip: 'Отправить',
                        style: IconButton.styleFrom(
                          backgroundColor: cobalt,
                          foregroundColor: Colors.white,
                        ),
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
      ),
    );
  }
}

class _StickerSheet extends StatefulWidget {
  final ValueChanged<String> onPick;
  const _StickerSheet({required this.onPick});

  @override
  State<_StickerSheet> createState() => _StickerSheetState();
}

class _StickerSheetState extends State<_StickerSheet> {
  final _packs = [
    // Стикер мог уйти из новой версии приложения.
    if (Prefs.instance.recentStickers.where(Stickers.instance.has).toList()
        case final recent when recent.isNotEmpty)
      StickerPack('recent', 'Недавние', recent),
    ...Stickers.instance.packs,
  ];
  late StickerPack _pack = _packs.first;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .5,
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (final pack in _packs)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(pack.title),
                      selected: pack == _pack,
                      showCheckmark: false,
                      onSelected: (_) => setState(() {
                        _pack = pack;
                      }),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 130,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemCount: _pack.stickers.length,
              itemBuilder: (context, i) {
                final id = _pack.stickers[i];
                return Semantics(
                  button: true,
                  label: '${_pack.title}, стикер ${i + 1}',
                  excludeSemantics: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => widget.onPick(id),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Image.asset(Stickers.path(id), cacheWidth: 360),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
