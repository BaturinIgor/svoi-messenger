import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';
import 'package:url_launcher/url_launcher.dart';

import '../calls.dart';
import '../guard.dart';
import '../links.dart';
import '../media.dart';
import '../photos.dart';
import '../prefs.dart';
import '../reactions.dart';
import '../session.dart';
import '../stickers.dart';
import '../voice.dart';
import 'attachments.dart';
import 'forward.dart';
import 'info.dart';
import 'photo.dart';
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
  final _recorder = VoiceRecorder();

  /// Записанные голосовые, которые пока нельзя отправить: чат ждёт ответа о
  /// новом телефоне собеседника.
  static final _held = <String, Recorded>{};

  /// Где человек остановился в прошлый раз: там черта «Новые сообщения».
  late final String _readBefore = room.fullyRead;
  late final bool _hadUnread = room.notificationCount > 0;
  bool _farDown = false;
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
    _readBefore;
    _hadUnread;
    _input.text = Prefs.instance.drafts[room.id] ?? '';
    _recorder.addListener(_onGuard);
    _scroll.addListener(_onScroll);
    unawaited(_load());
  }

  void _onGuard() {
    if (!mounted) return;
    setState(() {});
    if (_guard.of(room)?.ok ?? false) {
      if (_held.remove(room.id) case final voice?) {
        unawaited(_sendRecorded(voice));
      }
    }
  }

  void _keepDraft() {
    if (_editing == null) Prefs.instance.saveDraft(room.id, _input.text);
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
    if (state == AppLifecycleState.paused) _keepDraft();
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
    final far = _scroll.position.pixels > 500;
    if (far != _farDown) setState(() => _farDown = far);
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
          e.type == CallEvents.end && _guard.looksGenuine(e))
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
    if (editing == null) Prefs.instance.saveDraft(room.id, '');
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
          _guard.looksGenuine(e) &&
          !_guard.isUnsure(e))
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
                  _guard.looksGenuine(e) &&
                  !_guard.isUnsure(e),
            )
            .toList()
          ..sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
    return edits.lastOrNull?.content
        .tryGetMap<String, Object?>('m.new_content')
        ?.tryGet<String>('body');
  }

  Future<void> _pickMedia(ImageSource source, {bool film = false}) async {
    final picker = ImagePicker();
    try {
      final picked = switch (source) {
        ImageSource.camera => [
          ?film
              ? await picker.pickVideo(
                  source: source,
                  maxDuration: const Duration(minutes: 3),
                )
              : await picker.pickImage(
                  source: source,
                  maxWidth: 2048,
                  maxHeight: 2048,
                  imageQuality: 85,
                ),
        ],
        ImageSource.gallery => await picker.pickMultipleMedia(
          maxWidth: 2048,
          maxHeight: 2048,
          imageQuality: 85,
          limit: 10,
        ),
      };
      await _sendFiles([
        for (final file in picked)
          (
            path: file.path,
            name: file.name,
            type: file.mimeType ?? lookupMimeType(file.path),
            read: file.readAsBytes,
            size: file.length,
          ),
      ]);
    } on PlatformException catch (e) {
      Logs().w('Камера или галерея не открылись', e);
      if (!mounted) return;
      showMessage(
        context,
        source == ImageSource.camera
            ? 'Разрешите доступ к камере в настройках телефона'
            : 'Не получилось открыть галерею',
      );
    }
  }

  Future<void> _pickFiles() async {
    try {
      final picked = await FilePicker.pickFiles();
      await _sendFiles([
        for (final file in picked)
          (
            path: file.path ?? '',
            name: file.name,
            type: lookupMimeType(file.name),
            read: file.readAsBytes,
            size: () async => await file.length() ?? 0,
          ),
      ], asIs: true);
    } on PlatformException catch (e) {
      Logs().w('Файлы не открылись', e);
      if (mounted) showMessage(context, 'Не получилось открыть файлы');
    }
  }

  /// Отправляет по одному и в том порядке, в каком выбрали. [asIs]: не
  /// показывать как фото, отдать файлом.
  Future<void> _sendFiles(List<_Picked> files, {bool asIs = false}) async {
    if (files.isEmpty || !await _check()) return;
    final reply = _replyTo;
    if (mounted) setState(() => _replyTo = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    for (final (i, file) in files.indexed) {
      try {
        // Размер проверяем до чтения: большое видео не влезет в память.
        if (await file.size() > Media.limit) {
          if (mounted) showMessage(context, 'Файл больше 95 МБ не отправить');
          continue;
        }
        final bytes = await file.read();
        final id = room.client.generateUniqueTransactionId();
        final MatrixFile full;
        MatrixImageFile? small;
        if (!asIs && (file.type?.startsWith('video/') ?? false)) {
          final video = await Media.video(
            file.path,
            bytes,
            Media.safeName(file.name),
          );
          (full, small) = (video.full, video.small);
          if (small != null) Photos.rememberSmall(id, small.bytes);
        } else if (!asIs) {
          final photo = await Photos.prepare(bytes, 'photo.jpg');
          (full, small) = (photo.full, photo.small);
          Photos.remember(id, photo);
        } else {
          full = PlainFile(bytes: bytes, name: Media.safeName(file.name));
        }
        unawaited(Media.forget(file.path));
        final sending = _upload(
          id,
          () => room.sendFileEvent(
            full,
            thumbnail: small,
            txid: id,
            inReplyTo: i == 0 ? reply : null,
          ),
        );
        // Снимки сразу видны в чате и сохранены на телефоне, а уходят по
        // очереди. Большие файлы ждут друг друга, чтобы хватило памяти.
        if (bytes.length > 8 * 1024 * 1024) await sending;
      } catch (e) {
        Logs().w('Файл не открылся', e);
        if (mounted) showMessage(context, 'Файл не открылся: ${file.name}');
      }
    }
  }

  /// Не ушедшее остаётся в чате и уйдёт само, когда вернётся связь.
  Future<void> _upload(String id, Future<EventId?> Function() body) async {
    try {
      await Session.instance.outbox.send(room, id, body);
    } catch (e) {
      Logs().w('Файл не отправился', e);
      if (mounted) showMessage(context, sendProblem(e));
    }
  }

  Future<void> _record() async {
    if (Calls.instance.current != null) {
      return showMessage(context, 'Сначала завершите звонок');
    }
    _focus.unfocus();
    await VoicePlayer.instance.stop();
    try {
      if (await _recorder.start()) {
        unawaited(HapticFeedback.mediumImpact());
      } else if (mounted) {
        showMessage(context, 'Разрешите микрофон в настройках телефона');
      }
    } catch (e) {
      Logs().w('Запись не началась', e);
      if (mounted) showMessage(context, 'Запись не началась');
    }
  }

  Future<void> _sendVoice() async {
    final Recorded? voice;
    try {
      voice = await _recorder.stop();
    } catch (e) {
      Logs().w('Запись не сохранилась', e);
      if (mounted) showMessage(context, 'Запись не сохранилась');
      return;
    }
    // Случайное касание: такое сообщение никому не нужно.
    if (voice == null || voice.length < const Duration(milliseconds: 700)) {
      return;
    }
    if (await _check()) return _sendRecorded(voice);
    _held[room.id] = voice;
    if (mounted) showMessage(context, 'Голосовое уйдёт, когда вы ответите');
  }

  Future<void> _sendRecorded(Recorded voice) async {
    final reply = _replyTo;
    if (mounted) setState(() => _replyTo = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final id = room.client.generateUniqueTransactionId();
    await _upload(
      id,
      () => room.sendFileEvent(
        MatrixAudioFile(
          bytes: voice.bytes,
          name: 'voice.m4a',
          mimeType: 'audio/mp4',
          duration: voice.length.inMilliseconds,
        ),
        txid: id,
        inReplyTo: reply,
        extraContent: Voice.extra(voice.length, voice.wave),
      ),
    );
  }

  /// Выход из чата не должен молча стереть недосказанное.
  Future<void> _leaveRecording() async {
    final drop = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить запись?'),
        content: const Text('Голосовое ещё не отправлено.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Продолжить'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (drop != true) return;
    await _recorder.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  void _attach() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (icon, title, action) in [
            (
              Icons.photo_library_rounded,
              'Фото и видео',
              () => _pickMedia(ImageSource.gallery),
            ),
            (
              Icons.photo_camera_rounded,
              'Сфотографировать',
              () => _pickMedia(ImageSource.camera),
            ),
            (
              Icons.videocam_rounded,
              'Снять видео',
              () => _pickMedia(ImageSource.camera, film: true),
            ),
            (Icons.insert_drive_file_rounded, 'Файл', _pickFiles),
          ])
            ListTile(
              leading: Icon(icon),
              title: Text(title),
              onTap: () {
                Navigator.pop(sheet);
                unawaited(action());
              },
            ),
        ],
      ),
    ),
  );

  void _openMenu(Event event) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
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
          if (event.status.isSynced)
            ListTile(
              leading: const Icon(Icons.shortcut_rounded),
              title: const Text('Переслать'),
              onTap: () {
                Navigator.pop(sheet);
                unawaited(
                  forwardMessage(context, event, edited: _editOf(event)),
                );
              },
            ),
          if (event.hasAttachment &&
              const {
                MessageTypes.Image,
                MessageTypes.Video,
              }.contains(event.messageType))
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: const Text('Сохранить в галерею'),
              onTap: () {
                Navigator.pop(sheet);
                unawaited(saveToGallery(context, event));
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
              title: Text(
                event.status.isSent ? 'Удалить у всех' : 'Не отправлять',
              ),
              onTap: () async {
                Navigator.pop(sheet);
                try {
                  if (event.status.isSent) {
                    await event.redactEvent();
                  } else {
                    await Session.instance.outbox.cancel(event);
                  }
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
    _keepDraft();
    _recorder.dispose();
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
    return PopScope(
      canPop: !_recorder.active,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_leaveRecording());
      },
      child: Stack(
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
              child: _recorder.active
                  ? RecordingBar(
                      recorder: _recorder,
                      onCancel: () => unawaited(_recorder.cancel()),
                      onSend: () => unawaited(_sendVoice()),
                    )
                  : _guard.of(room)?.ok == false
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
                      onPhoto: _attach,
                      onVoice: () => unawaited(_record()),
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
                    builder: (context) => Stack(
                      children: [
                        ListView.builder(
                          controller: _scroll,
                          reverse: true,
                          padding:
                              MediaQuery.paddingOf(context) +
                              const EdgeInsets.fromLTRB(10, 12, 10, 8),
                          itemCount: events.length + (_loadingHistory ? 1 : 0),
                          // Без этого новое сообщение сбивало бы играющее
                          // голосовое и открытое фото в соседних строках.
                          findChildIndexCallback: (key) {
                            final i = events.indexWhere(
                              (e) => _keyOf(e) == key,
                            );
                            return i < 0 ? null : i;
                          },
                          itemBuilder: (context, i) => i == events.length
                              ? const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                )
                              : _message(events, i, readFrom, reactions),
                        ),
                        Positioned(
                          top: MediaQuery.paddingOf(context).top + 8,
                          left: 12,
                          right: 12,
                          child: _OngoingCall(room),
                        ),
                        if (_farDown)
                          Positioned(
                            right: 12,
                            bottom: MediaQuery.paddingOf(context).bottom + 12,
                            child: _ToBottom(
                              count: room.notificationCount,
                              onTap: () => unawaited(
                                _scroll.animateTo(
                                  0,
                                  duration: const Duration(milliseconds: 300),
                                  curve: Curves.easeOutCubic,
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

  static ValueKey<String> _keyOf(Event event) =>
      ValueKey(event.transactionId ?? event.eventId.toString());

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
      key: _keyOf(event),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (newDay) _Day(event.originServerTs),
        if (_hadUnread && older != null && older.eventId == _readBefore)
          const _NewLine(),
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
                      if (!await _check()) return;
                      final sent = await Session.instance.outbox.retry(event);
                      if (!sent && mounted) {
                        showMessage(context, 'Пока не отправилось');
                      }
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

typedef _Picked = ({
  String path,
  String name,
  String? type,
  Future<Uint8List> Function() read,
  Future<int> Function() size,
});

/// Файл, выбранный как файл: картинка тоже уходит без сжатия и показа.
class PlainFile extends MatrixFile {
  PlainFile({required super.bytes, required super.name});

  @override
  String get msgType => MessageTypes.File;
}

class _ToBottom extends StatelessWidget {
  final int count;
  final VoidCallback onTap;
  const _ToBottom({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) => Badge(
    isLabelVisible: count > 0,
    label: Text('$count'),
    backgroundColor: cobalt,
    offset: const Offset(-2, 2),
    child: Glass(
      radius: 24,
      child: IconButton(
        tooltip: 'К последним сообщениям',
        onPressed: onTap,
        icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 28),
      ),
    ),
  );
}

/// В группе разговор можно застать на середине.
class _OngoingCall extends StatelessWidget {
  final Room room;
  const _OngoingCall(this.room);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Calls.instance,
    builder: (context, _) => Calls.instance.ongoingIn(room) == null
        ? const SizedBox.shrink()
        : Center(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: mint,
                foregroundColor: Colors.white,
              ),
              onPressed: () => unawaited(Calls.instance.joinOngoing(room)),
              icon: const Icon(Icons.call_rounded),
              label: const Text('Идёт звонок. Войти'),
            ),
          ),
  );
}

class _NewLine extends StatelessWidget {
  const _NewLine();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 12),
    child: Center(
      child: _Pill(
        child: Text(
          'Новые сообщения',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
    ),
  );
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
      final peer = room.directChatMatrixID;
      if (typing.isEmpty && room.encrypted && peer != null) {
        return Row(
          children: [
            Icon(
              Session.instance.guard.isVerified(peer)
                  ? Icons.verified_user_rounded
                  : Icons.lock_rounded,
              size: 13,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              semanticLabel: Session.instance.guard.isVerified(peer)
                  ? 'Зашифрован, код сверен'
                  : 'Зашифрован',
            ),
            const SizedBox(width: 4),
            Expanded(child: PresenceText(peer)),
          ],
        );
      }
      final text = typing.isEmpty
          ? (room.encrypted ? 'Группа зашифрована' : 'Не зашифрован')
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
    final genuine = Session.instance.guard.looksGenuine(event);
    final unsure = genuine && Session.instance.guard.isUnsure(event);
    final photo =
        genuine &&
        !event.redacted &&
        event.messageType == MessageTypes.Image &&
        (event.hasAttachment || !event.status.isSent);
    final video =
        genuine && !event.redacted && event.messageType == MessageTypes.Video;
    final file =
        genuine &&
        !event.redacted &&
        const {
          MessageTypes.File,
          MessageTypes.Audio,
        }.contains(event.messageType);
    final picture = photo || video;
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
                : event.status == EventStatus.sending
                ? 'Отправляется'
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
              onDoubleTap: plain && !picture && !file && !failed
                  ? () => onReact(Prefs.instance.quickReaction)
                  : null,
              onTap: failed
                  ? onRetry
                  : photo
                  ? () => openPhoto(context, event)
                  : video && event.hasAttachment
                  ? () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        fullscreenDialog: true,
                        builder: (_) => VideoPage(event),
                      ),
                    )
                  : null,
              child: Padding(
                padding: bare
                    ? const EdgeInsets.symmetric(vertical: 4)
                    : picture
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
                          picture ? 8 : 0,
                          picture ? 4 : 0,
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
                    if (unsure)
                      Padding(
                        padding: EdgeInsets.fromLTRB(picture ? 8 : 0, 0, 8, 4),
                        child: Text(
                          'Отправитель не подтверждён',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: warning,
                          ),
                        ),
                      ),
                    if (plain && event.content[forwardedKey] is String)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          picture ? 8 : 0,
                          picture ? 4 : 0,
                          8,
                          4,
                        ),
                        child: Text(
                          'Переслано от ${event.content[forwardedKey]}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: muted),
                        ),
                      ),
                    if (event.inReplyToEventId() != null && plain)
                      _Quote(
                        event: event,
                        timeline: timeline,
                        ink: onBubble ? colors.onMine : scheme.primary,
                        text: text,
                      ),
                    if (picture) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: video
                            ? VideoTile(event)
                            : Hero(
                                tag: photoTag(event),
                                child: Photo(event, preview: true),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 6, 2),
                        child: meta,
                      ),
                    ] else if (file) ...[
                      Voice.isVoice(event)
                          ? VoiceTile(event, ink: text)
                          : FileTile(event, ink: text),
                      Align(
                        alignment: Alignment.centerRight,
                        widthFactor: 1,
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
                          _Words(
                            plain ? body : preview(event),
                            links: plain,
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
}

/// Текст сообщения. Ссылки подчёркнуты и открываются касанием.
class _Words extends StatefulWidget {
  final String text;
  final bool links;
  final TextStyle style;
  const _Words(this.text, {required this.links, required this.style});

  @override
  State<_Words> createState() => _WordsState();
}

class _WordsState extends State<_Words> {
  late List<(Piece, TapGestureRecognizer?)> _pieces = _split();

  List<(Piece, TapGestureRecognizer?)> _split() => [
    for (final piece
        in widget.links
            ? findLinks(widget.text)
            : <Piece>[(text: widget.text, link: null)])
      (
        piece,
        piece.link == null
            ? null
            : (TapGestureRecognizer()..onTap = () => _open(piece.link!)),
      ),
  ];

  Future<void> _open(Uri link) async {
    try {
      if (await launchUrl(link, mode: LaunchMode.externalApplication)) return;
    } on PlatformException {
      // Скажем ниже.
    }
    if (mounted) showMessage(context, 'Ссылка не открылась');
  }

  void _drop() {
    for (final (_, tap) in _pieces) {
      tap?.dispose();
    }
  }

  @override
  void didUpdateWidget(_Words old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text && old.links == widget.links) return;
    _drop();
    _pieces = _split();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final (piece, tap) in _pieces)
          TextSpan(
            text: piece.text,
            recognizer: tap,
            style: tap == null
                ? null
                : TextStyle(
                    decoration: TextDecoration.underline,
                    decorationColor: widget.style.color,
                  ),
          ),
      ],
    ),
    style: widget.style,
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

class _Composer extends StatelessWidget {
  final TextEditingController input;
  final FocusNode focus;
  final Event? replyTo;
  final bool editing;
  final VoidCallback onCancelReply;
  final ValueChanged<String> onChanged;
  final VoidCallback onPhoto;
  final VoidCallback onVoice;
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
    required this.onVoice,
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
                      tooltip: 'Прикрепить',
                      onPressed: onPhoto,
                      icon: const Icon(Icons.add_circle_outline_rounded),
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
                      builder: (context, value, _) {
                        final empty = value.text.trim().isEmpty;
                        return IconButton.filled(
                          tooltip: empty ? 'Записать голосовое' : 'Отправить',
                          style: IconButton.styleFrom(
                            backgroundColor: empty && editing
                                ? Colors.grey
                                : cobalt,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: !empty
                              ? onSend
                              : editing
                              ? null
                              : onVoice,
                          icon: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 140),
                            transitionBuilder: (child, animation) =>
                                ScaleTransition(scale: animation, child: child),
                            child: Icon(
                              empty && !editing
                                  ? Icons.mic_rounded
                                  : Icons.arrow_upward_rounded,
                              key: ValueKey(empty && !editing),
                            ),
                          ),
                        );
                      },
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
                  onTap: () => widget.onPick(id),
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
