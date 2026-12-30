import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';
import 'package:url_launcher/url_launcher.dart';

import '../personal.dart';
import '../arrivals.dart';
import '../calls.dart';
import '../guard.dart';
import '../held.dart';
import '../links.dart';
import '../lock.dart';
import '../media.dart';
import '../photos.dart';
import '../phone.dart';
import '../prefs.dart';
import '../quiet.dart';
import '../reactions.dart';
import '../session.dart';
import '../stickers.dart';
import '../touch.dart';
import '../voice.dart';
import 'attachments.dart';
import 'chats.dart' show ConnectionLine;
import 'forward.dart';
import 'info.dart';
import 'pictures.dart';
import 'scene.dart';
import 'send_page.dart';
import 'emoji.dart';
import 'glass.dart';
import 'theme.dart';
import 'ticks.dart';
import 'trust.dart';
import 'widgets.dart';
import 'icons.dart';

/// Значки внутри поля стоят на одной линии со скрепкой и кнопкой отправки.
final _low = IconButton.styleFrom(
  padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
);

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

  /// Что было набрано до правки: вернётся, когда она закончится.
  String _beforeEdit = '';
  bool _loadingHistory = false;
  bool _typing = false;
  Timer? _typingTimer;
  String? _lastRead;
  final _opened = DateTime.now();
  final _recorder = VoiceRecorder();

  /// Палец держит микрофон: отпустит, и голосовое уйдёт.
  bool _holding = false;

  DateTime _heldSince = DateTime.now();

  Future<void> _hold() async {
    _heldSince = DateTime.now();
    _dropEarly = false;
    setState(() => _holding = true);
    await _record();
    // Палец увели раньше, чем микрофон включился: писать уже нечего.
    if (_dropEarly) {
      _dropEarly = false;
      if (_recorder.active) await _recorder.cancel();
      return;
    }
    // Отпустил раньше, чем пошла запись (например, телефон спросил про
    // микрофон): запись продолжается как обычная, с кнопками.
  }

  bool _dropEarly = false;

  void _release({required bool send}) {
    if (!_holding) return;
    setState(() => _holding = false);
    if (!_recorder.active) {
      _dropEarly = !send;
      return;
    }
    // Запись прервал звонок или наушники: обрывок сам не уходит, человек
    // решит кнопками, отправить его или продолжить.
    if (send && _recorder.paused) return;
    // Нажал медленно, а не держал: обрывок не уходит и не пропадает, запись
    // идёт дальше как обычная, с кнопками «Удалить» и «Отправить».
    if (send &&
        DateTime.now().difference(_heldSince) <
            const Duration(milliseconds: 1500)) {
      return;
    }
    if (send) {
      unawaited(_sendVoice());
    } else {
      unawaited(Touch.medium());
      unawaited(_recorder.cancel());
      showMessage(context, 'Запись удалена');
    }
  }

  /// Записанное и снятое, что пока нельзя отправить: чат ждёт ответа о новом
  /// телефоне собеседника.
  static final _held =
      <String, List<Future<void> Function(_ChatPageState page)>>{};

  /// Сколько файлов ещё готовится к отправке, по чатам.
  static final _preparing = ValueNotifier(const <String, int>{});

  /// Где человек остановился в прошлый раз: там черта «Новые сообщения».
  late String _readBefore = room.fullyRead;
  bool _reloadWaiting = false;
  late final bool _hadUnread = room.notificationCount > 0;
  bool _farDown = false;
  StreamSubscription<SyncUpdate>? _keysWatch;
  StreamSubscription<SyncUpdate>? _gapWatch;
  StreamSubscription<SyncUpdate>? _readWatch;

  Room get room => widget.room;
  Guard get _guard => Session.instance.guard;

  @override
  void initState() {
    super.initState();
    _guard.addListener(_onGuard);
    AppLock.instance.addListener(_markRead);
    Session.instance.outbox.stopped.addListener(_redraw);
    _keysWatch = room.client.onSync.stream
        .where(
          (sync) =>
              (sync.deviceLists?.changed?.isNotEmpty ?? false) ||
              (sync.rooms?.join?[room.id]?.timeline?.events?.any(
                    (e) => e.type == EventTypes.RoomMember,
                  ) ??
                  false) ||
              // Вступление бывает и не в ленте, а в блоке состояния.
              (sync.rooms?.join?[room.id]?.state?.any(
                    (e) => e.type == EventTypes.RoomMember,
                  ) ??
                  false),
        )
        .listen((_) => unawaited(_check()));
    // После долгого молчания сервер присылает только последние сообщения, и
    // библиотека молча выбрасывает из открытой ленты всё остальное, вместе с
    // ещё не ушедшими своими. Ленту собираем заново.
    _gapWatch = room.client.onSync.stream
        .where((sync) => sync.rooms?.join?[room.id]?.timeline?.limited == true)
        .listen((_) => unawaited(_reload()));
    // Отметка о прочтении приходит отдельно от сообщений, и лента о ней не
    // знает: без этого галочки менялись бы только с новым сообщением.
    _readWatch = room.client.onSync.stream
        .where(
          (sync) =>
              sync.rooms?.join?[room.id]?.ephemeral?.any(
                (e) => e.type == 'm.receipt',
              ) ??
              false,
        )
        .listen((_) => _refreshTicks());
    Arrivals.instance.addListener(_refreshTicks);
    unawaited(_check());
    WidgetsBinding.instance.addObserver(this);
    Phone.instance.openRoom = room.id;
    unawaited(Phone.instance.clear(room));
    _readBefore;
    _hadUnread;
    _input.text = Prefs.instance.drafts[room.id] ?? '';
    _recorder.addListener(_onRecorder);
    _focus.addListener(_onFocus);
    _pickedReady.addListener(_onPicked);
    VoicePlayer.instance.next = _nextVoice;
    _scroll.addListener(_onScroll);
    unawaited(_load());
    unawaited(_restoreHeld());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_offerPicked());
      unawaited(
        room.markUnread(false).catchError((Object e) {
          Logs().w('Пометка «не прочитано» не снялась', e);
        }),
      );
    });
  }

  (bool, bool) _recorderWas = (false, false);

  /// Счётчик записи идёт десять раз в секунду, и его рисует сама полоска.
  /// Страница меняется, только когда запись началась, встала или кончилась.
  void _onRecorder() {
    final now = (_recorder.active, _recorder.paused);
    if (!mounted || now == _recorderWas) return;
    setState(() => _recorderWas = now);
  }

  void _onGuard() {
    if (!mounted) return;
    setState(() {});
    if (_guard.of(room)?.ok ?? false) {
      for (final send in _held.remove(room.id) ?? const []) {
        unawaited(send(this));
      }
    }
  }

  /// Голосовые подряд от одного человека слушаются одно за другим.
  Event? _nextVoice(String id) {
    final events = _visible();
    final at = events.indexWhere((e) => (e.transactionId ?? e.eventId) == id);
    if (at < 1) return null;
    final next = events[at - 1];
    return next.senderId == events[at].senderId &&
            !next.redacted &&
            Voice.isVoice(next) &&
            _guard.looksGenuine(next)
        ? next
        : null;
  }

  void _keepDraft() {
    // Пока правят старое сообщение, черновиком остаётся набранное до правки.
    Prefs.instance.saveDraft(
      room.id,
      _editing == null ? _input.text : _beforeEdit,
    );
  }

  /// Можно ли сейчас отправлять. Причину отказа показывает баннер.
  Future<bool> _check() async {
    // Знакомый чат не ждёт сервера: сообщение появляется сразу, а новый ответ
    // сервера догоняет.
    if (_guard.ready(room)) {
      unawaited(
        _guard
            .check(room, opened: true)
            .then(
              (_) {},
              onError: (Object e) {
                Logs().w('Ключи не проверились', e);
              },
            ),
      );
      return true;
    }
    try {
      return (await _guard.check(room, opened: true)).ok;
    } catch (e) {
      Logs().w('Ключи не проверились', e);
      if (mounted && _guard.of(room) == null) {
        showMessage(context, 'Нет связи с сервером. Попробуйте ещё раз');
      }
      return false;
    }
  }

  Future<void> _load() async {
    final timeline = await room.getTimeline(onUpdate: _onUpdate);
    if (!mounted) return timeline.cancelSubscriptions();
    setState(() => _timeline = timeline);
    unawaited(_fillScreen());
    // Пока чат не встал на место, где человек остановился, новое ещё никто
    // не видел.
    if (_hadUnread) await _showUnread();
    _settled = true;
    if (mounted) _markRead();
  }

  Future<void> _reload() async {
    // Человек читает старое: место под пальцем не трогаем, лента соберётся,
    // когда он вернётся вниз.
    if (_farDown) {
      _reloadWaiting = true;
      return;
    }
    _reloadWaiting = false;
    try {
      // Последнее, что было на экране до перерыва: с него начнётся новое.
      final back = _resumedAt;
      // Пока приложение свёрнуто и первые минуты после возврата новым
      // считается всё, что пришло после ухода.
      final hidden =
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
      final justBack =
          hidden && _seenAtPause != null ||
          back != null &&
              DateTime.now().difference(back) < const Duration(minutes: 2);
      final seen =
          (justBack ? _seenAtPause : null) ??
          _timeline?.events
              .where((e) => e.status == EventStatus.synced)
              .firstOrNull
              ?.eventId;
      _seenAtPause = null;
      final fresh = await room.getTimeline(onUpdate: _onUpdate);
      if (!mounted) return fresh.cancelSubscriptions();
      _timeline?.cancelSubscriptions();
      setState(() => _timeline = fresh);
      Logs().i('Лента собрана заново после перерыва');
      unawaited(_fillScreen());
      if (seen != null && fresh.events.every((e) => e.eventId != seen)) {
        // За перерыв пришло больше, чем отдал сервер: показываем черту и
        // встаём на первое непрочитанное, а не в самый низ.
        _readBefore = seen;
        await _showUnread();
        if (!mounted) return;
      }
      _markRead();
    } catch (e) {
      Logs().w('Лента не обновилась после перерыва', e);
    }
  }

  void _onUpdate() {
    if (!mounted) return;
    _holdPlace();
    setState(() {});
    _markRead();
  }

  bool _settled = false;

  /// Ключ строки: по нему видно, где она сейчас на экране.
  GlobalKey _rowKey(Event event) =>
      _rowKeys.putIfAbsent(_nameOf(event), GlobalKey.new);
  final _rowKeys = <String, GlobalKey>{};

  bool _shifting = false;

  double? _topOf(GlobalKey row) {
    final box = row.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize
        ? box.localToGlobal(Offset.zero).dy
        : null;
  }

  /// Кто читает старое, не должен терять строку, когда приходит новое.
  void _holdPlace() {
    if (!_farDown || !_scroll.hasClients || _target != null || _shifting) {
      return;
    }
    final middle = MediaQuery.sizeOf(context).height / 2;
    (GlobalKey, double)? anchor;
    for (final event in _visible()) {
      final row = _rowKey(event);
      final top = _topOf(row);
      if (top == null) continue;
      if (anchor == null || (top - middle).abs() < (anchor.$2 - middle).abs()) {
        anchor = (row, top);
      }
    }
    if (anchor == null) return;
    final (row, before) = anchor;
    // Два события за один кадр сдвинули бы ленту дважды.
    _shifting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shifting = false;
      if (!mounted || !_scroll.hasClients) return;
      final after = _topOf(row);
      // Во время прокрутки пальцем строка и так движется.
      if (after == null || _scroll.position.isScrollingNotifier.value) return;
      final moved = before - after;
      if (moved.abs() > 1) _scroll.jumpTo(_scroll.position.pixels + moved);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _resumedAt = DateTime.now();
      _markRead();
    }
    if (state == AppLifecycleState.paused) {
      _keepDraft();
      // Свёрнутое приложение микрофон может потерять, а время шло бы дальше.
      if (_recorder.active && !_recorder.paused) {
        _recorder.pause();
        if (_holding) _holding = false;
      }
      // Новое придёт раньше, чем лента соберётся заново: место, где человек
      // остановился, запоминаем сейчас.
      _seenAtPause = _timeline?.events
          .where((e) => e.status == EventStatus.synced)
          .firstOrNull
          ?.eventId;
    }
  }

  String? _seenAtPause;
  DateTime? _resumedAt;

  /// Прочитано только то, что действительно на экране открытого приложения.
  void _markRead() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    // Под замком переписку никто не видит.
    if (AppLock.instance.locked || !_settled) return;
    // Читает старое или открыл поверх другой экран: новое ещё не видел.
    if (_farDown || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final newest = _timeline?.events
        .where((e) => e.status == EventStatus.synced)
        .firstOrNull;
    if (newest == null || newest.eventId == _lastRead) return;
    if (room.notificationCount == 0 && newest.senderId == room.client.userID) {
      return;
    }
    _lastRead = newest.eventId;
    unawaited(Phone.instance.clear(room));
    unawaited(
      _timeline!
          .setReadMarker(public: Prefs.instance.showRead)
          .catchError((Object _) => _lastRead = null),
    );
  }

  void _onScroll() {
    final far = _scroll.position.pixels > 100;
    if (far != _farDown) {
      setState(() => _farDown = far);
      _markRead();
      if (!far && _reloadWaiting) unawaited(_reload());
    }
    // После сбоя вверху ленты стоит кнопка: не дёргаем сервер каждым кадром.
    if (_scroll.position.extentAfter < 600 && !_historyFailed) {
      _filling = false;
      unawaited(_loadHistory());
    }
  }

  Future<void>? _history;

  /// Последняя попытка достать старые сообщения сорвалась.
  bool _historyFailed = false;

  Future<void> _loadHistory() =>
      _history ??= _requestHistory().whenComplete(() => _history = null);

  /// В чате, где в основном звонят, порции заняты скрытыми событиями. Список
  /// короче экрана не прокрутить, поэтому старое догружаем сами.
  Future<void> _fillScreen() async {
    for (var tries = 0; tries < 8; tries++) {
      if (!mounted || _visible().length >= 20) return;
      if (!(_timeline?.canRequestHistory ?? false)) return;
      _filling = true;
      await _loadHistory();
      _filling = false;
      if (_historyFailed) return;
    }
  }

  /// Чат догружает историю сам: человек ничего не листал, и советовать ему
  /// нечего.
  bool _filling = false;

  Future<void> _requestHistory() async {
    final timeline = _timeline;
    if (timeline == null || !timeline.canRequestHistory) return;
    setState(() => _loadingHistory = true);
    try {
      await timeline.requestHistory();
      _historyFailed = false;
    } catch (e) {
      _historyFailed = true;
      Logs().w('История не загрузилась', e);
      // В пустом чате об этом говорит сам экран.
      if (mounted && !_filling && _visible().isNotEmpty) {
        showMessage(
          context,
          'Старые сообщения не загрузились. Проверьте интернет и '
          'пролистайте вверх ещё раз.',
        );
      }
    }
    if (mounted) setState(() => _loadingHistory = false);
  }

  /// Сообщение, к которому сейчас идём: по этому ключу видно, что дошли.
  String? _target;
  GlobalKey? _targetKey;
  bool _glow = false;

  String? _firstNew;

  /// Чат открывается там, где человек остановился в прошлый раз.
  Future<void> _showUnread() async {
    // Прочитанной могла быть и реакция, поэтому ищем среди всех событий.
    int seen() => _timeline!.events.indexWhere((e) => e.eventId == _readBefore);
    for (var tries = 0; tries < 4 && seen() < 0; tries++) {
      if (_readBefore.isEmpty || !_timeline!.canRequestHistory) break;
      await _loadHistory();
      if (!mounted) return;
    }
    final border = seen();
    if (border <= 0) return;
    final fresh = {
      for (final event in _timeline!.events.take(border)) event.eventId,
    };
    final first = _visible()
        .where(
          (e) => fresh.contains(e.eventId) && e.senderId != room.client.userID,
        )
        .lastOrNull;
    if (first == null) return;
    setState(() => _firstNew = _nameOf(first));
    await _goTo(first.eventId, align: .85);
  }

  /// Прокручивает к сообщению. Высоты строк заранее не известны, поэтому
  /// двигаемся экранами, пока нужная строка не появится.
  Future<void> _goTo(String id, {double align = .5}) async {
    for (var tries = 0; tries < 12; tries++) {
      if (_visible().any((e) => e.eventId == id)) break;
      final timeline = _timeline;
      if (timeline == null || !timeline.canRequestHistory) break;
      await _loadHistory();
      if (!mounted) return;
    }
    final album = _visible()
        .where((e) => e.eventId == id)
        .map(albumOf)
        .firstOrNull;
    final shown = _collapse(_visible()).events;
    final lead = shown.indexWhere(
      (e) => e.eventId == id || album != null && albumOf(e) == album,
    );
    if (lead < 0) {
      if (mounted) showMessage(context, 'Это сообщение уже не найти');
      return;
    }
    final targetKey = _targetKey = _rowKey(shown[lead]);
    setState(() => _target = shown[lead].eventId);
    await WidgetsBinding.instance.endOfFrame;
    for (var steps = 0; steps < 200; steps++) {
      if (!mounted || !_scroll.hasClients) return;
      final there = targetKey.currentContext;
      if (there != null && there.mounted) {
        await Scrollable.ensureVisible(
          there,
          alignment: align,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
        break;
      }
      final position = _scroll.position;
      final first = _firstBuilt ?? 0;
      final step = position.viewportDimension * (lead < first ? -.8 : .8);
      final next = (position.pixels + step).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (next == position.pixels) break;
      _firstBuilt = null;
      _scroll.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted) return;
    setState(() => _glow = align == .5);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (mounted && _targetKey == targetKey) {
      setState(() {
        _glow = false;
        _target = null;
      });
      _markRead();
    }
  }

  /// Самая новая строка, которую список построил при последней прокрутке.
  int? _firstBuilt;

  /// Снимки, отправленные вместе, занимают одну строку: последнюю из них.
  ({List<Event> events, Map<String, List<Event>> albums}) _collapse(
    List<Event> all,
  ) {
    final albums = <String, List<Event>>{};
    final events = <Event>[];
    for (final event in all) {
      final album = albumOf(event);
      if (album == null || !_guard.looksGenuine(event)) {
        events.add(event);
        continue;
      }
      // Чужой номер альбома не должен приклеить снимок к чужому сообщению.
      final key = '${event.senderId} $album';
      final together = albums[key];
      if (together == null) {
        albums[key] = [event];
        events.add(event);
      } else {
        together.insert(0, event);
      }
    }
    return (
      events: events,
      albums: {
        for (final group in albums.values)
          if (group.length > 1) group.last.eventId: group,
      },
    );
  }

  /// Фото чата от старых к новым.
  List<Event> _photos() => [
    for (final e in _visible().reversed)
      if (!e.redacted &&
          e.messageType == MessageTypes.Image &&
          e.hasAttachment &&
          _guard.looksGenuine(e))
        e,
  ];

  List<Event> _visible() => [
    for (final e in _timeline?.events ?? const <Event>[])
      if (e.type == EventTypes.Message ||
          e.type == EventTypes.Encrypted ||
          e.type == CallEvents.end && _guard.looksGenuine(e))
        if (e.relationshipType != RelationshipTypes.edit) e,
  ];

  void _refreshTicks() {
    if (mounted) setState(() {});
  }

  /// Сколько верхних (новых) событий собеседники ещё не прочитали. В группе
  /// прочитанным считается то, что открыли все.
  int _readFrom(List<Event> events) {
    final others = room.receiptState.global.otherUsers.values;
    if (others.length < othersIn(room) || others.isEmpty) return events.length;
    final times = others.map((r) => r.ts);
    final latest = room.personal ? times.reduce(max) : times.reduce(min);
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
    if (editing == null) {
      Prefs.instance.saveDraft(room.id, '');
    } else {
      _input.text = _beforeEdit;
    }
    _setTyping(false);
    setState(() => _replyTo = _editing = null);
    if (editing == null && _scroll.hasClients) _scroll.jumpTo(0);
    final id = room.client.generateUniqueTransactionId();
    await Session.instance.outbox.send(
      room,
      id,
      () => room.sendTextEvent(
        text,
        txid: id,
        inReplyTo: editing == null ? reply : null,
        editEventId: editing?.eventId,
        parseMarkdown: false,
        parseCommands: false,
      ),
    );
  }

  Future<void> _sendSticker(String id) async {
    if (!await _check() || !mounted) return;
    final reply = _replyTo;
    setState(() => _replyTo = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    Prefs.instance.usedSticker(id);
    final txid = room.client.generateUniqueTransactionId();
    await Session.instance.outbox.send(
      room,
      txid,
      () => room.sendEvent(Stickers.content(id), inReplyTo: reply, txid: txid),
    );
  }

  /// Ответ отменяет начатую правку: иначе его текст заменил бы у всех
  /// старое сообщение.
  void _startReply(Event event) {
    setState(() {
      if (_editing != null) {
        _input.text = _beforeEdit;
        _editing = null;
      }
      _replyTo = event;
    });
    _focus.requestFocus();
  }

  /// Эмодзи встаёт туда, где стоит курсор, а не всегда в конец.
  void _typeEmoji(String emoji) {
    final value = _input.value;
    final at = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _input.value = TextEditingValue(
      text: value.text.replaceRange(at.start, at.end, emoji),
      selection: TextSelection.collapsed(offset: at.start + emoji.length),
    );
    _onTyping(_input.text);
  }

  /// Стирает один знак перед курсором: эмодзи из нескольких частей уходит
  /// целиком.
  void _eraseOne() {
    final value = _input.value;
    final at = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    final before = value.text.substring(0, at.start);
    final kept = at.isCollapsed
        ? before.characters.skipLast(1).toString()
        : before;
    _input.value = TextEditingValue(
      text: kept + value.text.substring(at.end),
      selection: TextSelection.collapsed(offset: kept.length),
    );
    _onTyping(_input.text);
  }

  /// Панель эмодзи стоит на месте клавиатуры: поле ввода видно всё время.
  bool _panel = false;

  /// Касание или движение по ленте убирает панель, как и клавиатуру.
  void _closePanel() {
    if (_panel) setState(() => _panel = false);
  }

  void _togglePanel() {
    if (_panel) return _focus.requestFocus();
    _focus.unfocus();
    setState(() => _panel = true);
  }

  void _onFocus() {
    if (!_focus.hasFocus || !_panel) return;
    // Панель ждёт, пока клавиатура займёт её место.
    Timer(const Duration(milliseconds: 400), () {
      if (mounted && _focus.hasFocus && _panel) {
        setState(() => _panel = false);
      }
    });
  }

  Future<void> _reactOther(Event event) async {
    final emoji = await chooseEmoji(context);
    if (emoji != null && mounted) await _react(event, emoji);
  }

  Future<void> _react(Event event, String emoji) async {
    if (!event.status.isSynced || !await _check()) return;
    // Реакция на снимок из альбома относится ко всему альбому.
    final together = _collapse(_visible()).albums.values
        .where((group) => group.any((e) => e.eventId == event.eventId))
        .firstOrNull;
    final all = _reactions();
    final me = room.client.userID;
    final mine = _reactionsTo(together ?? [event], all)[me];
    // Прежняя реакция могла достаться другому снимку альбома: меняется она.
    final put = together?.where((e) => all[e.eventId]?[me] != null).lastOrNull;
    unawaited(Touch.light());
    _ReactionRow.justPut = (emoji, DateTime.now());
    await Reactions.send(
      room,
      (put ?? together?.last ?? event).eventId,
      mine == emoji ? '' : emoji,
    );
  }

  static Map<String, String> _reactionsTo(
    List<Event> pictures,
    Map<String, Map<String, String>> all,
  ) => {for (final picture in pictures) ...?all[picture.eventId]};

  /// Снятое камерой есть только здесь. Если оно не ушло, пусть останется в
  /// галерее.
  Future<void> _rescue(
    List<Picked> shots, [
    String told = 'Не отправлено, сохранено в галерею',
  ]) async {
    if (kIsWeb) return;
    for (final shot in shots) {
      try {
        await (isVideo(shot)
            ? Gal.putVideo(shot.path)
            : Gal.putImage(shot.path));
        if (mounted) showMessage(context, told);
      } catch (e) {
        Logs().w('Снятое не сохранилось в галерею', e);
      }
    }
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
    // Камера телефона забрала бы камеру и звук у идущего разговора.
    if (source == ImageSource.camera && Calls.instance.current != null) {
      return showMessage(context, 'Сначала завершите звонок');
    }
    // Снимки из облака качаются долго, а второй раз галерея не откроется.
    if (_picking) return showMessage(context, 'Снимки ещё загружаются');
    _picking = true;
    final picker = ImagePicker();
    final (side, quality) = const [
      (1280.0, 75),
      (2048.0, 85),
      (4096.0, 92),
    ][Prefs.instance.photoQuality];
    // Галерея закрывается сразу, а снимки из облака ещё качаются.
    final before = _preparing.value[room.id] ?? 0;
    void waiting(int count) =>
        _preparing.value = {..._preparing.value, room.id: count};
    try {
      if (source == ImageSource.gallery && before == 0) waiting(1);
      final picked = switch (source) {
        ImageSource.camera => [
          ?film
              ? await picker.pickVideo(
                  source: source,
                  maxDuration: const Duration(minutes: 3),
                )
              : await picker.pickImage(
                  source: source,
                  maxWidth: side,
                  maxHeight: side,
                  imageQuality: quality,
                ),
        ],
        ImageSource.gallery => await picker.pickMultipleMedia(
          maxWidth: side,
          maxHeight: side,
          imageQuality: quality,
          limit: 30,
        ),
      };
      if (before == 0) waiting(0);
      final files = <Picked>[
        for (final file in picked)
          (
            path: file.path,
            name: file.name,
            type: file.mimeType ?? lookupMimeType(file.path),
            read: file.readAsBytes,
            size: file.length,
          ),
      ];
      _picking = false;
      if (files.isEmpty) return;
      final shot = source == ImageSource.camera;
      if (!mounted) {
        _picked[room.id] = (files, shot);
        _pickedReady.value++;
        return;
      }
      await _offer(files, shot: shot);
    } on PlatformException catch (e) {
      Logs().w('Камера или галерея не открылись', e);
      if (before == 0) waiting(0);
      if (!mounted ||
          const {'multiple_request', 'already_active'}.contains(e.code)) {
        return;
      }
      showMessage(
        context,
        e.code == 'invalid_image'
            ? 'Один из снимков не открылся: возможно, он ещё в iCloud. '
                  'Проверьте интернет или выберите без него'
            : source == ImageSource.camera
            ? 'Разрешите доступ к камере в настройках телефона'
            : 'Не получилось открыть галерею',
      );
    } finally {
      _picking = false;
    }
  }

  static bool _picking = false;

  /// Стереть место съёмки не вышло: решает человек, а не приложение молча.
  Future<bool> _sureWithPlace() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('В видео может быть место съёмки'),
          content: const Text(
            'Убрать его не получилось. Получатель сможет узнать, где снято '
            'видео. Отправить всё равно?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Не отправлять'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Отправить'),
            ),
          ],
        ),
      ) ??
      false;

  /// Выбранное, пока человек успел уйти из чата: ждёт его возвращения.
  static final _picked = <String, (List<Picked>, bool)>{};

  /// Человек мог вернуться раньше, чем снимки скачались из iCloud.
  static final _pickedReady = ValueNotifier(0);

  void _onPicked() => unawaited(_offerPicked());

  Future<void> _offerPicked() async {
    if (!mounted) return;
    if (_picked.remove(room.id) case (final files, final shot)?) {
      await _offer(files, shot: shot);
    }
  }

  Future<void> _offer(List<Picked> files, {required bool shot}) async {
    final chosen = await reviewPictures(context, files, roomTitle(room));
    if (chosen == null) {
      if (shot) await _rescue(files);
      return;
    }
    await _sendFiles(chosen.files, caption: chosen.caption, shot: shot);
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
  Future<void> _sendFiles(
    List<Picked> files, {
    bool asIs = false,
    String caption = '',
    bool shot = false,
  }) async {
    if (files.isEmpty) return;
    if (!await _check()) {
      // Снятое ждёт только в памяти: закроют приложение, и второго
      // экземпляра нет.
      if (shot) await _rescue(files, 'Сохранено в галерею');
      return _keep(
        (page) =>
            page._sendFiles(files, asIs: asIs, caption: caption, shot: shot),
      );
    }
    final reply = _replyTo;
    if (mounted) setState(() => _replyTo = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final album = !asIs && files.length > 1
        ? room.client.generateUniqueTransactionId()
        : null;
    void preparing(int left) =>
        _preparing.value = {..._preparing.value, room.id: left};
    // Подпись и цитата достаются первому, кто действительно ушёл.
    var first = true;
    final onWay = <Future<void>>[];
    var heavy = 0;
    for (final (i, file) in files.indexed) {
      preparing(files.length - i);
      try {
        final video = !asIs && isVideo(file);
        final shrunk = video ? await Media.shrink(file.path) : null;
        final lighter = shrunk?.file;
        if (shrunk != null && shrunk.placeKept) {
          if (!mounted || !await _sureWithPlace()) {
            if (shot) await _rescue([file]);
            continue;
          }
        }
        // Размер проверяем до чтения: большое видео не влезет в память.
        if ((await lighter?.length() ?? await file.size()) > Media.limit) {
          if (mounted) showMessage(context, 'Файл больше 95 МБ не отправить');
          if (lighter != null) unawaited(Media.forget(lighter.path));
          if (shot) await _rescue([file]);
          continue;
        }
        final bytes = await (lighter?.readAsBytes() ?? file.read());
        final id = room.client.generateUniqueTransactionId();
        final MatrixFile full;
        MatrixImageFile? small;
        if (video) {
          final ready = await Media.video(
            lighter?.path ?? file.path,
            bytes,
            lighter == null ? Media.safeName(file.name) : 'video.mp4',
          );
          (full, small) = (ready.full, ready.small);
          if (small != null) Photos.rememberSmall(id, small.bytes);
        } else if (!asIs) {
          final photo = await Photos.prepare(
            bytes,
            'photo.jpg',
            side: album == null ? 1080 : 640,
          );
          (full, small) = (photo.full, photo.small);
          Photos.remember(id, photo);
        } else {
          full = PlainFile(bytes: bytes, name: Media.safeName(file.name));
        }
        if (!shot) unawaited(Media.forget(file.path));
        if (lighter != null) unawaited(Media.forget(lighter.path));
        final lead = first;
        first = false;
        final sending = _upload(
          id,
          () => room.sendFileEvent(
            full,
            thumbnail: small,
            txid: id,
            inReplyTo: lead ? reply : null,
            extraContent: {
              albumKey: ?album,
              if (lead && caption.isNotEmpty) 'body': caption,
              // Десять снимков звенят один раз, а не десять.
              if (!lead) ...CallEvents.mark,
            },
          ),
        );
        // Снимки сразу видны в чате и сохранены на телефоне, а уходят по
        // очереди. Ждут друг друга только большие, чтобы хватило памяти.
        onWay.add(
          shot ? sending.then((sent) => _keepShot(file, sent)) : sending,
        );
        heavy += bytes.length;
        if (heavy > 60 * 1024 * 1024) {
          await Future.wait(onWay);
          onWay.clear();
          heavy = 0;
        }
      } catch (e) {
        Logs().w('Файл не открылся', e);
        if (mounted) showMessage(context, 'Файл не открылся: ${file.name}');
        if (shot) await _rescue([file]);
      }
    }
    preparing(0);
  }

  /// Снятое камерой есть только здесь. Копия стирается, когда снимок ушёл.
  /// Не ушедший с первого раза сразу ложится в галерею: его досылку потом
  /// можно отменить одним касанием, а второго экземпляра снимка нет.
  Future<void> _keepShot(Picked file, bool sent) async {
    if (!sent) await _rescue([file], 'Пока не отправлено. Сохранено в галерею');
    await Media.forget(file.path);
  }

  /// Не ушедшее остаётся в чате и уйдёт само, когда вернётся связь.
  Future<bool> _upload(String id, Future<EventId?> Function() body) async {
    try {
      return await Session.instance.outbox.send(room, id, body);
    } catch (e) {
      Logs().w('Файл не отправился', e);
      if (mounted) showMessage(context, sendProblem(e));
      return false;
    }
  }

  Future<void> _record() async {
    if (Calls.instance.current != null) {
      return showMessage(context, 'Сначала завершите звонок');
    }
    _focus.unfocus();
    if (_panel) setState(() => _panel = false);
    await VoicePlayer.instance.stop();
    try {
      if (await _recorder.start()) {
        unawaited(Touch.medium());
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
    final kept = voice;
    final saved = await HeldVoices.save(room.id, kept);
    _keep((page) => page._sendHeld(kept, saved));
  }

  Future<void> _sendHeld(Recorded voice, String? saved) async {
    await _sendRecorded(voice);
    // С этого места запись лежит в очереди отправки и уйдёт сама.
    if (saved != null) await HeldVoices.remove(saved);
  }

  /// Голосовые, записанные до закрытия приложения, пока чат ждал ответа.
  Future<void> _restoreHeld() async {
    if (_held.containsKey(room.id)) return;
    final voices = await HeldVoices.of(room.id);
    if (voices.isEmpty || _held.containsKey(room.id)) return;
    _held[room.id] = [
      for (final held in voices) (page) => page._sendHeld(held.voice, held.id),
    ];
    if (mounted) _onGuard();
  }

  void _keep(Future<void> Function(_ChatPageState page) send) {
    (_held[room.id] ??= []).add(send);
    if (mounted) setState(() {});
    if (mounted) showMessage(context, 'Уйдёт, когда вы ответите внизу чата');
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

  /// Долгий рассказ не должен пропасть от случайного касания корзины.
  Future<void> _dropRecording() async {
    if (_recorder.length < const Duration(seconds: 5) || await _surelyDrop()) {
      await _recorder.cancel();
    }
  }

  /// Выход из чата не должен молча стереть недосказанное.
  Future<void> _leaveRecording() async {
    if (!await _surelyDrop()) return;
    await _recorder.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  Future<bool> _surelyDrop() async {
    final drop = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Удалить запись?'),
        content: const Text('Голосовое ещё не отправлено.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Оставить'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    return drop ?? false;
  }

  void _attach() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SheetBody(
      children: [
        for (final (icon, title, action) in [
          (Ic.gallery, 'Фото и видео', () => _pickMedia(ImageSource.gallery)),
          (Ic.camera, 'Сфотографировать', () => _pickMedia(ImageSource.camera)),
          (
            Ic.video,
            'Снять видео',
            () => _pickMedia(ImageSource.camera, film: true),
          ),
          (Ic.file, 'Файл', _pickFiles),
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
  );

  Future<bool> _sureToDelete({int count = 1}) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(
            count > 1
                ? 'Удалить весь альбом у всех: $count?'
                : 'Удалить у всех?',
          ),
          content: Text(
            count > 1
                ? 'Вернуть снимки будет нельзя.'
                : 'Вернуть сообщение будет нельзя.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Удалить'),
            ),
          ],
        ),
      ) ??
      false;

  /// Имена тех, кто открыл чат после этого сообщения.
  String _readers(Event event) {
    final sent = event.originServerTs.millisecondsSinceEpoch;
    return [
      for (final MapEntry(:key, :value)
          in room.receiptState.global.otherUsers.entries)
        if (value.ts >= sent)
          room.unsafeGetUserFromMemoryOrFallback(UserId(key)).shown,
    ].join(', ');
  }

  /// До чьих телефонов сообщение дошло, но чат они ещё не открывали.
  String _receivers(Event event) {
    final sent = event.originServerTs.millisecondsSinceEpoch;
    final read = room.receiptState.global.otherUsers;
    return [
      for (final id in Arrivals.instance.reached(room.id, event.originServerTs))
        if ((read[id]?.ts ?? 0) < sent)
          room.unsafeGetUserFromMemoryOrFallback(UserId(id)).shown,
    ].join(', ');
  }

  void _whoReacted(Map<String, String> reactions) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final MapEntry(:key, :value) in reactions.entries)
            ListTile(
              leading: Text(value, style: const TextStyle(fontSize: 26)),
              title: Text(
                key == room.client.userID
                    ? 'Вы'
                    : room.unsafeGetUserFromMemoryOrFallback(UserId(key)).shown,
              ),
            ),
        ],
      ),
    ),
  );

  /// Случайное касание при прокрутке не должно звонить человеку.
  void _callAgain() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SheetBody(
      children: [
        for (final (icon, title, video) in const [
          (Ic.call, 'Позвонить', false),
          (Ic.video, 'Позвонить по видео', true),
        ])
          ListTile(
            leading: Icon(icon),
            title: Text(title),
            onTap: () {
              Navigator.pop(sheet);
              unawaited(startCall(context, room, video: video));
            },
          ),
      ],
    ),
  );

  List<Event> _together(Event event) =>
      _collapse(_visible()).albums.values
          .where((group) => group.any((e) => e.eventId == event.eventId))
          .firstOrNull ??
      [event];

  void _openMenu(Event event) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SheetBody(
      children: [
        // Лист закрывает само сообщение, поэтому повторяет его: видно,
        // что именно сейчас удалят, перешлют или отметят.
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            decoration: BoxDecoration(
              color: Theme.of(sheet).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event.senderId == room.client.userID
                      ? 'Вы'
                      : event.senderFromMemoryOrFallback.shown,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(sheet).colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _editOf(event) ?? preview(event),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, height: 1.3),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Row(
            children: [
              for (final emoji in Prefs.instance.reactionRow)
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
              IconButton(
                tooltip: 'Другая реакция',
                onPressed: () {
                  Navigator.pop(sheet);
                  unawaited(_reactOther(event));
                },
                icon: const Icon(Ic.plus, size: 24),
              ),
            ],
          ),
        ),
        // У неушедшего ещё нет номера: родные увидели бы ответ без цитаты.
        if (event.status.isSent)
          ListTile(
            leading: const Icon(Ic.reply),
            title: const Text('Ответить'),
            onTap: () {
              Navigator.pop(sheet);
              _startReply(event);
            },
          ),
        if (event.messageType == MessageTypes.Text &&
            event.senderId == room.client.userID &&
            event.status.isSynced)
          ListTile(
            leading: const Icon(Ic.edit),
            title: const Text('Изменить'),
            onTap: () {
              Navigator.pop(sheet);
              setState(() {
                _replyTo = null;
                if (_editing == null) _beforeEdit = _input.text;
                _editing = event;
                _input.text = _editOf(event) ?? _bodyOf(event);
              });
              _focus.requestFocus();
            },
          ),
        if (event.status.isSynced)
          ListTile(
            leading: const Icon(Ic.forward),
            title: const Text('Переслать'),
            onTap: () {
              Navigator.pop(sheet);
              unawaited(
                forwardMessage(
                  context,
                  event,
                  edited: _editOf(event),
                  album: _together(event),
                ),
              );
            },
          ),
        if (event.hasAttachment &&
            const {
              MessageTypes.Image,
              MessageTypes.Video,
            }.contains(event.messageType))
          ListTile(
            leading: const Icon(Ic.download),
            title: const Text('Сохранить в галерею'),
            onTap: () {
              Navigator.pop(sheet);
              unawaited(saveToGallery(context, [event]));
            },
          ),
        if (event.messageType == MessageTypes.File && event.status.isSent)
          ListTile(
            leading: const Icon(Ic.share),
            title: const Text('Сохранить или поделиться'),
            onTap: () {
              Navigator.pop(sheet);
              unawaited(shareFile(context, event));
            },
          ),
        if (_together(event) case final album when album.length > 1)
          ListTile(
            leading: const Icon(Ic.gallery),
            title: Text('Сохранить все: ${album.length}'),
            onTap: () {
              Navigator.pop(sheet);
              unawaited(saveToGallery(context, album));
            },
          ),
        if (event.messageType == MessageTypes.Text)
          ListTile(
            leading: const Icon(Ic.copy),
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
        if (!room.personal &&
            event.senderId == room.client.userID &&
            event.status.isSent)
          ListTile(
            leading: const Icon(Ic.checks),
            title: Text(switch (_readers(event)) {
              '' => 'Пока никто не прочитал',
              final names => 'Прочитали: $names',
            }),
            subtitle: switch (_receivers(event)) {
              '' => null,
              final names => Text('Дошло, но не прочитано: $names'),
            },
          ),
        if (event.senderId == room.client.userID)
          if (_together(event) case final album
              when album.length > 1 && album.every((e) => e.status.isSent))
            ListTile(
              leading: const Icon(Ic.trashAll),
              title: Text('Удалить весь альбом у всех: ${album.length}'),
              onTap: () async {
                Navigator.pop(sheet);
                if (!await _sureToDelete(count: album.length)) return;
                try {
                  for (final picture in album) {
                    await picture.redactEvent();
                  }
                } catch (_) {
                  if (mounted) showMessage(context, 'Удалилось не всё');
                }
              },
            ),
        if (event.senderId == room.client.userID)
          ListTile(
            leading: const Icon(Ic.trash),
            title: Text(
              !event.status.isSent
                  ? 'Не отправлять'
                  : _together(event).length > 1
                  ? 'Удалить только этот снимок'
                  : 'Удалить у всех',
            ),
            onTap: () async {
              Navigator.pop(sheet);
              if (event.status.isSent && !await _sureToDelete()) return;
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
  );

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (Phone.instance.openRoom == room.id) Phone.instance.openRoom = null;
    WidgetsBinding.instance.removeObserver(this);
    _pickedReady.removeListener(_onPicked);
    _guard.removeListener(_onGuard);
    AppLock.instance.removeListener(_markRead);
    Session.instance.outbox.stopped.removeListener(_redraw);
    unawaited(_keysWatch?.cancel());
    unawaited(_gapWatch?.cancel());
    unawaited(_readWatch?.cancel());
    Arrivals.instance.removeListener(_refreshTicks);
    _typingTimer?.cancel();
    _keepDraft();
    _recorder.dispose();
    if (VoicePlayer.instance.next == _nextVoice) {
      VoicePlayer.instance.next = null;
    }
    _setTyping(false);
    _timeline?.cancelSubscriptions();
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = _visible();
    final (:events, :albums) = _collapse(all);
    final reactions = _reactions();
    final readFrom = _readFrom(events);
    // Подпись словами стоит только под последним своим сообщением, и только
    // пока на него не ответили: ответ и так говорит, что всё дошло.
    final newestMine =
        events.isNotEmpty && events.first.senderId == room.client.userID
        ? 0
        : -1;
    return PopScope(
      // На Android «Назад» сначала убирает панель, как клавиатуру.
      canPop: !_recorder.active && !(_panel && Phone.android),
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_recorder.active) {
          unawaited(_leaveRecording());
        } else {
          setState(() => _panel = false);
        }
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
            bottomNavigationBar: _AboveKeyboard(
              child: !_recorder.active && _guard.of(room)?.ok == false
                  ? TrustBanner(room, waiting: _held[room.id]?.length ?? 0)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _BottomPadding(
                          remove: _panel,
                          child: Stack(
                            alignment: Alignment.bottomCenter,
                            children: [
                              // Поле остаётся на месте и под записью: иначе палец,
                              // который держит микрофон, потерял бы свою кнопку.
                              Opacity(
                                opacity: _recorder.active ? 0 : 1,
                                child: IgnorePointer(
                                  ignoring: _recorder.active,
                                  child: ExcludeSemantics(
                                    excluding: _recorder.active,
                                    child: _Composer(
                                      input: _input,
                                      focus: _focus,
                                      replyTo: _replyTo,
                                      editOf: _editOf,
                                      editing: _editing != null,
                                      onCancelReply: () => setState(() {
                                        if (_editing != null) {
                                          _input.text = _beforeEdit;
                                        }
                                        _replyTo = _editing = null;
                                      }),
                                      onChanged: _onTyping,
                                      onPhoto: _attach,
                                      onVoice: () => unawaited(_record()),
                                      onHold: () => unawaited(_hold()),
                                      onRelease: _release,
                                      panel: _panel,
                                      onPanel: _togglePanel,
                                      onCamera: () => unawaited(
                                        _pickMedia(ImageSource.camera),
                                      ),
                                      onSend: _send,
                                    ),
                                  ),
                                ),
                              ),
                              if (_recorder.active)
                                ListenableBuilder(
                                  listenable: _recorder,
                                  builder: (context, _) => RecordingBar(
                                    recorder: _recorder,
                                    holding: _holding,
                                    onCancel: () => unawaited(_dropRecording()),
                                    onSend: () => unawaited(_sendVoice()),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (_panel)
                          _Rise(
                            child: _EmojiPanel(
                              onEmoji: _typeEmoji,
                              onErase: _eraseOne,
                              onPick: (id) => unawaited(_sendSticker(id)),
                            ),
                          ),
                      ],
                    ),
            ),
            body: _timeline == null
                ? const Center(child: CircularProgressIndicator())
                : events.isEmpty && !_loadingHistory && _historyFailed
                // История есть, но не пришла: звать «напишите первым» в
                // чате с годом переписки нельзя.
                ? Center(
                    child: SingleChildScrollView(
                      child: Panel(
                        margin: const EdgeInsets.symmetric(horizontal: 28),
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Ic.chat,
                                  size: 52,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                const SizedBox(height: 14),
                                const Text(
                                  'Сообщения пока не загрузились',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Проверьте интернет',
                                  style: TextStyle(fontSize: 16),
                                ),
                                const SizedBox(height: 18),
                                FilledButton(
                                  onPressed: () => unawaited(_fillScreen()),
                                  child: const Text('Загрузить ещё раз'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : events.isEmpty && !_loadingHistory
                ? _NoMessages(
                    room,
                    onHello: () {
                      if (_input.text.trim().isNotEmpty) return;
                      _input.text = 'Привет! 👋';
                      unawaited(_send());
                    },
                  )
                : Builder(
                    builder: (context) => Stack(
                      children: [
                        NotificationListener<ScrollStartNotification>(
                          onNotification: (start) {
                            if (start.dragDetails != null) _closePanel();
                            return false;
                          },
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: _closePanel,
                            child: ListView.builder(
                              controller: _scroll,
                              reverse: true,
                              // На iPhone нет кнопки «назад»: клавиатуру убирает
                              // движение по ленте, как в привычных мессенджерах.
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              padding:
                                  MediaQuery.paddingOf(context) +
                                  const EdgeInsets.fromLTRB(10, 12, 10, 8),
                              itemCount:
                                  events.length +
                                  (_loadingHistory || _historyFailed ? 1 : 0),
                              // Без этого новое сообщение сбивало бы играющее
                              // голосовое и открытое фото в соседних строках.
                              findChildIndexCallback: (key) {
                                final i = events.indexWhere(
                                  (e) => _keyOf(e) == key,
                                );
                                return i < 0 ? null : i;
                              },
                              itemBuilder: (context, i) => i == events.length
                                  ? _historyFailed && !_loadingHistory
                                        ? Center(
                                            child: TextButton.icon(
                                              onPressed: () =>
                                                  unawaited(_loadHistory()),
                                              icon: const Icon(Ic.refresh),
                                              label: const Text(
                                                'Загрузить старые сообщения',
                                              ),
                                            ),
                                          )
                                        : const Padding(
                                            padding: EdgeInsets.all(16),
                                            child: Center(
                                              child:
                                                  CircularProgressIndicator(),
                                            ),
                                          )
                                  : _message(
                                      events,
                                      i,
                                      readFrom,
                                      newestMine,
                                      reactions,
                                      albums,
                                    ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: MediaQuery.paddingOf(context).top + 8,
                          left: 12,
                          right: 12,
                          child: _OngoingCall(room),
                        ),
                        Positioned(
                          bottom: MediaQuery.paddingOf(context).bottom + 12,
                          left: 72,
                          right: 72,
                          child: ValueListenableBuilder(
                            valueListenable: _preparing,
                            builder: (_, all, _) =>
                                _Preparing(all[room.id] ?? 0),
                          ),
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

  /// Кто уже всплыл: после прокрутки туда и обратно повторять незачем.
  final _arrived = <String>{};

  /// Имя строки. У альбома оно общее: иначе с каждым новым снимком он всплывал
  /// бы заново.
  String _nameOf(Event event) {
    final album = albumOf(event);
    return album != null && _guard.looksGenuine(event)
        ? '${event.senderId} $album'
        : event.transactionId ?? event.eventId;
  }

  ValueKey<String> _keyOf(Event event) => ValueKey(_nameOf(event));

  Widget _message(
    List<Event> events,
    int i,
    int readFrom,
    int newestMine,
    Map<String, Map<String, String>> reactions,
    Map<String, List<Event>> albums,
  ) {
    _firstBuilt = min(_firstBuilt ?? i, i);
    bool sameGroup(Event a, Event b) =>
        a.senderId == b.senderId &&
        a.type != CallEvents.end &&
        b.type != CallEvents.end &&
        DateUtils.isSameDay(a.originServerTs, b.originServerTs) &&
        // Утреннее и вечернее сообщения одного человека написаны не
        // подряд: между ними полный зазор и отдельные «хвосты».
        a.originServerTs.difference(b.originServerTs).inMinutes.abs() <= 10;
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
        if (_nameOf(event) == _firstNew) const _NewLine(),
        _Arrive(
          key: _rowKey(event),
          animate:
              event.originServerTs.isAfter(_opened) &&
              _arrived.add(_nameOf(event)),
          glow: _glow && event.eventId == _target,
          child: event.type == CallEvents.end
              ? _CallRow(event, onCall: _callAgain)
              : _SwipeToReply(
                  onReply: event.status.isSent
                      ? () => _startReply(event)
                      : null,
                  child: _Bubble(
                    event: event,
                    edit: _editOf(event),
                    editOf: _editOf,
                    reactions: _reactionsTo(
                      albums[event.eventId] ?? [event],
                      reactions,
                    ),
                    onReact: (emoji) => _react(event, emoji),
                    onWhoReacted: _whoReacted,
                    onQuote: (id) => unawaited(_goTo(id)),
                    pictures: albums[event.eventId] ?? [event],
                    photos: _photos,
                    timeline: _timeline!,
                    read: i >= readFrom,
                    reached:
                        event.status.isSent &&
                        everyone(room, reachedIn(room, event.originServerTs)),
                    joined: older != null && sameGroup(older, event),
                    last: i == 0 || !sameGroup(events[i - 1], event),
                    showName: !room.personal,
                    onLongPress: _openMenu,
                    onRetry: (event) async {
                      if (!await _check()) return;
                      final sent = await Session.instance.outbox.retry(event);
                      if (!sent && mounted) {
                        showMessage(context, 'Пока не отправилось');
                      }
                    },
                  ),
                ),
        ),
        if (i == newestMine &&
            Prefs.instance.statusWords &&
            event.type != CallEvents.end &&
            event.status.isSent &&
            // Вторая плашка под стикером читалась как ещё одно сообщение.
            !_Bubble.isBare(event, _editOf(event) ?? _bodyOf(event)))
          Padding(
            padding: const EdgeInsets.only(top: 3, right: 12),
            child: Align(
              alignment: Alignment.centerRight,
              // В группе касание показывает имена.
              child: GestureDetector(
                onTap: room.personal ? null : () => _openMenu(event),
                child: _Pill(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: Text(
                      _fate(event),
                      key: ValueKey(_fate(event)),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Что стало с последним своим сообщением. Словами: две одинаковые галочки
  /// разной яркости сами себя не объясняют.
  String _fate(Event event) {
    final all = othersIn(room);
    final read = readersOf(room, event.originServerTs).length;
    final reached = reachedIn(room, event.originServerTs).length;
    if (room.personal || all < 2) {
      return read > 0
          ? 'Прочитано'
          : reached > 0
          ? 'Дошло до телефона'
          : 'Отправлено';
    }
    return read >= all
        ? 'Прочитали все'
        : read > 0
        ? 'Прочитали $read из $all'
        : reached > 0
        ? 'Дошло до $reached из $all'
        : 'Отправлено';
  }
}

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
    textColor: Colors.white,
    offset: const Offset(-2, 2),
    child: Glass(
      radius: 24,
      child: IconButton(
        tooltip: 'К последним сообщениям',
        onPressed: onTap,
        icon: const Icon(Ic.down, size: 28),
      ),
    ),
  );
}

/// Видео перед отправкой уменьшается, и это занимает время.
class _Preparing extends StatelessWidget {
  final int left;
  const _Preparing(this.left);

  @override
  Widget build(BuildContext context) => left == 0
      ? const SizedBox.shrink()
      : Center(
          child: _Pill(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    left == 1
                        ? 'Готовим к отправке'
                        : 'Готовим к отправке: $left',
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ],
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
                // Белый текст на светлой мяте читается плохо.
                backgroundColor: const Color(0xFF14785A),
                foregroundColor: Colors.white,
              ),
              onPressed: () => unawaited(Calls.instance.joinOngoing(room)),
              icon: const Icon(Ic.call),
              label: const Text('Идёт звонок. Присоединиться'),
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

/// Поднимает нижнюю панель над клавиатурой. Высоту клавиатуры читает только
/// он: иначе каждый кадр её выезда заново раскладывал бы всю ленту.
class _AboveKeyboard extends StatelessWidget {
  final Widget child;
  const _AboveKeyboard({required this.child});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: child,
  );
}

class _BottomPadding extends StatelessWidget {
  final bool remove;
  final Widget child;
  const _BottomPadding({required this.remove, required this.child});

  @override
  Widget build(BuildContext context) => MediaQuery.removePadding(
    context: context,
    removeBottom: remove,
    child: child,
  );
}

class _TopBar extends StatelessWidget implements PreferredSizeWidget {
  final Room room;
  const _TopBar(this.room);

  @override
  Size get preferredSize => const Size.fromHeight(66);

  @override
  Widget build(BuildContext context) {
    final name = roomTitle(room);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final haze = dark ? const Color(0xFF0B0D14) : const Color(0xFFF1F1FA);
    final wide = MediaQuery.sizeOf(context).width >= 360;
    // Стрелка, трубка и камера стоят плотнее обычных кнопок, иначе имени
    // не остаётся места.
    final tight = IconButton.styleFrom(
      minimumSize: const Size(44, 48),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: Theme.of(context).colorScheme.onSurface,
    );
    return AnnotatedRegion(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      // Лента уходит под шапку. Дымка закрывает её над шапкой и по бокам:
      // иначе обрезки сообщений видны под часами и зарядом телефона.
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              haze.withValues(alpha: dark ? 1 : .9),
              haze.withValues(alpha: dark ? .86 : .6),
              haze.withValues(alpha: 0),
            ],
            stops: const [0, 0.55, 1],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Row(
              children: [
                Glass(
                  radius: 25,
                  child: StreamBuilder(
                    stream: room.client.onSync.stream,
                    builder: (context, _) {
                      final others = Session.instance.chats
                          .where(
                            (r) =>
                                r.id != room.id &&
                                r.notificationCount > 0 &&
                                !Quiet.isMuted(r),
                          )
                          .length;
                      return IconButton(
                        tooltip: 'Назад',
                        style: tight,
                        onPressed: () => Navigator.maybePop(context),
                        icon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Ic.back, size: 21),
                            if (others > 0)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 4,
                                  right: 4,
                                ),
                                child: Text(
                                  '$others',
                                  textScaler: TextScaler.noScaling,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Glass(
                    radius: 25,
                    child: Semantics(
                      button: true,
                      container: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(25),
                        onTap: () => openRoomInfo(context, room),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 50),
                          padding: EdgeInsets.fromLTRB(wide ? 6 : 14, 4, 8, 4),
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.15,
                            child: Row(
                              children: [
                                if (wide) ...[
                                  ExcludeSemantics(
                                    child: Avatar(
                                      id: room.peer ?? room.id,
                                      name: name,
                                      photo: roomPhoto(room),
                                      size: 38,
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                ],
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          // Имя с фамилией важнее размера.
                                          fontSize: name.length > 14
                                              ? 15
                                              : 16.5,
                                          height: 1.2,
                                          letterSpacing: -.3,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      _Status(room),
                                    ],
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
                const SizedBox(width: 5),
                Glass(
                  radius: 25,
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Позвонить',
                        style: tight,
                        onPressed: () => startCall(context, room, video: false),
                        icon: const Icon(Ic.call, size: 24),
                      ),
                      IconButton(
                        tooltip: 'Видеозвонок',
                        style: tight,
                        onPressed: () => startCall(context, room, video: true),
                        icon: const Icon(Ic.video, size: 27),
                      ),
                    ],
                  ),
                ),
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

  /// Отправляет готовое приветствие: первое сообщение даётся труднее всех.
  final VoidCallback onHello;
  const _NoMessages(this.room, {required this.onHello});

  @override
  Widget build(BuildContext context) {
    // Внизу стоит вопрос, можно ли здесь писать: звать «напишите первым»
    // рядом с ним нельзя.
    if (Session.instance.guard.of(room)?.ok == false) {
      return const SizedBox.shrink();
    }
    final name = roomTitle(room);
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(
              id: room.peer ?? room.id,
              name: name,
              photo: roomPhoto(room),
              size: 112,
            ),
            const SizedBox(height: 16),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('Начните разговор', style: headline),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                room.personal
                    ? 'Сообщения и звонки здесь видите только вы двое.'
                    : 'Сообщения и звонки здесь видят только участники '
                          'этого чата.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 52),
                backgroundColor: peach,
                foregroundColor: ink,
              ),
              onPressed: onHello,
              child: const Text('Помахать рукой 👋'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Новое сообщение мягко всплывает. Старые при прокрутке не двигаются.
class _Arrive extends StatefulWidget {
  final bool animate;

  /// Подсветка сообщения, к которому привела цитата.
  final bool glow;
  final Widget child;
  const _Arrive({
    super.key,
    required this.animate,
    required this.glow,
    required this.child,
  });

  @override
  State<_Arrive> createState() => _ArriveState();
}

class _ArriveState extends State<_Arrive> {
  late final _animate = widget.animate;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 300),
    decoration: BoxDecoration(
      color: peach.withValues(alpha: widget.glow ? .45 : 0),
      borderRadius: BorderRadius.circular(22),
    ),
    child: _child(context),
  );

  Widget _child(BuildContext context) =>
      !_animate || MediaQuery.disableAnimationsOf(context)
      ? widget.child
      : TweenAnimationBuilder(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          child: widget.child,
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
  final VoidCallback? onReply;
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
      unawaited(Touch.light());
    }
    setState(() {
      _dragging = true;
      _shift = next;
    });
  }

  void _finish({required bool reply}) {
    if (reply && _shift >= _enough) widget.onReply?.call();
    setState(() {
      _dragging = false;
      _shift = 0;
    });
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onHorizontalDragUpdate: Prefs.instance.swipeReply && widget.onReply != null
        ? _move
        : null,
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
              child: Icon(Ic.reply, size: 20, color: Colors.white),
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
    stream: Session.instance.client.onSyncStatus.stream.where(
      (s) => s.status == SyncStatus.error || s.status == SyncStatus.finished,
    ),
    builder: (context, _) {
      final typing = room.typingUsers
          .where((u) => u.id != room.client.userID)
          .toList();
      final peer = room.peer;
      if (ConnectionLine.offline) {
        return Text(
          'Ждём сеть…',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w400,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        );
      }
      if (typing.isEmpty && room.encrypted && peer != null) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Session.instance.guard.isVerified(peer) ? Ic.verified : Ic.lock,
              size: 13,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              semanticLabel: Session.instance.guard.isVerified(peer)
                  ? 'Зашифрован, код сверен'
                  : 'Зашифрован',
            ),
            const SizedBox(width: 3),
            Flexible(child: PresenceText(peer, short: true)),
          ],
        );
      }
      final text = typing.isEmpty
          ? (room.encrypted
                // Число людей полезнее слова «зашифрована» и помещается на
                // узком экране; о шифровании говорит карточка группы.
                ? membersCount(room.summary.mJoinedMemberCount ?? 0)
                : 'Не зашифрован')
          : room.personal
          ? 'печатает…'
          : '${typing.first.shown} печатает…';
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
      child: DecoratedBox(
        decoration: const ShapeDecoration(
          shape: StadiumBorder(),
          color: Color(0xA8485780),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
          child: Text(
            dayTitle(day),
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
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
  final VoidCallback onCall;
  const _CallRow(this.event, {required this.onCall});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final missed = callMissed(event);
    final color = missed ? scheme.error : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Semantics(
          button: true,
          hint: 'Позвонить снова',
          child: GestureDetector(
            onTap: onCall,
            child: _Pill(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    event.content['video'] == true
                        ? Ic.video
                        : missed
                        ? Ic.missed
                        : Ic.call,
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

/// Заливка своего сообщения. Касание рисуется поверх неё.
class _Fill extends StatelessWidget {
  final Color? color;
  final Widget child;
  const _Fill({required this.color, required this.child});

  @override
  Widget build(BuildContext context) => color == null
      ? child
      : Tide(
          base: color!,
          child: Material(type: MaterialType.transparency, child: child),
        );
}

class _Bubble extends StatelessWidget {
  final Event event;
  final Timeline timeline;
  final bool read;

  /// Дошло до телефона хотя бы одного собеседника.
  final bool reached;
  final bool joined;
  final bool last;
  final bool showName;
  final ValueChanged<Event> onLongPress;
  final ValueChanged<Event> onRetry;
  final ValueChanged<Map<String, String>> onWhoReacted;
  final ValueChanged<String> onQuote;
  final List<Event> pictures;
  final List<Event> Function() photos;
  final String? edit;
  final String? Function(Event event) editOf;
  final Map<String, String> reactions;
  final ValueChanged<String> onReact;
  const _Bubble({
    required this.edit,
    required this.editOf,
    required this.reactions,
    required this.onReact,
    required this.onRetry,
    required this.event,
    required this.timeline,
    required this.read,
    required this.reached,
    required this.joined,
    required this.last,
    required this.showName,
    required this.onLongPress,
    required this.onWhoReacted,
    required this.onQuote,
    required this.pictures,
    required this.photos,
  });

  /// Крупный эмодзи или стикер: лежит на фоне, и время под ним уже в плашке.
  static bool isBare(Event event, String body) =>
      event.type == EventTypes.Message &&
      !event.redacted &&
      (Stickers.instance.assetOf(event) != null ||
          event.messageType == MessageTypes.Text &&
              body.characters.length <= 3 &&
              _onlyEmoji.hasMatch(body));

  // Анализатор не знает свойств Юникода, само выражение верное.
  static final _onlyEmoji = RegExp(
    // ignore: valid_regexps
    r'^(?:\p{Extended_Pictographic}|\p{Emoji_Modifier}|\p{Regional_Indicator}|\u200d|\ufe0f|[\u{e0020}-\u{e007f}]|\s)+$',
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
    // Пока связь может вернуться, это ожидание, а не ошибка.
    final waiting =
        event.status == EventStatus.error &&
        !Session.instance.outbox.gaveUp(event);
    final failed = event.status == EventStatus.error && !waiting;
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
    final caption = picture ? pictures.map(captionOf).join() : '';
    // На самом снимке время лежит тёмной плашкой, рамка ему не нужна.
    final onPhoto = picture && caption.isEmpty && reactions.isEmpty;
    final muted = onPhoto
        ? Colors.white
        : onBubble
        ? colors.onMine.withValues(alpha: .94)
        : scheme.onSurfaceVariant;
    final warning = onBubble ? Colors.white : scheme.error;
    final fate = read
        ? Fate.read
        : reached
        ? Fate.reached
        : Fate.sent;
    final meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${edit == null ? '' : 'изменено '}'
          '${DateFormat.Hm().format(event.originServerTs)}',
          style: TextStyle(
            fontSize: 12,
            fontFeatures: steadyDigits,
            color: muted,
          ),
        ),
        if (mine) ...[
          const SizedBox(width: 4),
          if (event.status.isSent && !failed && !waiting)
            if (onBubble && !onPhoto && tickCut == 1)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Ticks(
                  fate,
                  size: 11,
                  grey: const Color(0xFF7D828F),
                  blue: const Color(0xFF0A84E8),
                ),
              )
            else
              Ticks(
                fate,
                grey: onBubble || onPhoto
                    ? Colors.white.withValues(alpha: .72)
                    : scheme.onSurfaceVariant,
                blue: onBubble || onPhoto
                    ? const Color(0xFF8CF0FF)
                    : Ticks.blueOn(Theme.of(context).brightness),
              )
          else
            Icon(
              failed ? Ic.errorLine : Ic.clock,
              size: 16,
              color: failed ? warning : muted,
              semanticLabel: failed
                  ? 'Не отправлено'
                  : waiting
                  ? 'Уйдёт, когда появится связь'
                  : 'Отправляется',
            ),
        ],
      ],
    );
    final sender = event.senderFromMemoryOrFallback.shown;
    final faces = showName && !mine;
    final screen = MediaQuery.sizeOf(context);
    // Вдвоём лиц у сообщений нет: короткая фраза и время встают в строку.
    final widest =
        screen.width.clamp(0, 640) * (event.room.personal ? .86 : .8) -
        (faces ? 20 : 0);
    final round = Prefs.corners[Prefs.instance.corner];
    final pictureHeight = screen.height * .44;
    final pictureWidth = picture
        ? Pictures.widthFor(pictures, min(widest, 320), pictureHeight)
        : 0.0;
    final bubble = Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widest),
        child: Padding(
          padding: EdgeInsets.only(top: joined ? 2 : 8),
          child: Material(
            color: bare
                ? Colors.transparent
                : mine
                ? colors.mine
                : colors.theirs,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              // На светлых и тёмных фонах близкого тона чужой пузырь без
              // кромки терял края.
              side: mine || bare || picture
                  ? BorderSide.none
                  : BorderSide(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0x1FFFFFFF)
                          : const Color(0x14000000),
                      width: .7,
                    ),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(
                  !mine && joined ? min(7, round) : round,
                ),
                topRight: Radius.circular(
                  mine && joined ? min(7, round) : round,
                ),
                bottomLeft: Radius.circular(!mine ? min(7, round) : round),
                bottomRight: Radius.circular(mine ? min(7, round) : round),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: _Fill(
              color: mine && !bare ? colors.mine : null,
              child: InkWell(
                onLongPress: plain ? () => onLongPress(event) : null,
                onDoubleTap:
                    plain &&
                        !picture &&
                        event.status.isSynced &&
                        Prefs.instance.quickReaction.isNotEmpty
                    ? () => onReact(Prefs.instance.quickReaction)
                    : null,
                onTap: (failed || waiting) && !picture
                    ? () => onRetry(event)
                    : null,
                child: Padding(
                  padding: bare
                      ? const EdgeInsets.symmetric(vertical: 4)
                      : picture
                      ? EdgeInsets.zero
                      : const EdgeInsets.fromLTRB(14, 9, 13, 8),
                  child: _Snug(
                    // Цитата, имя и реакции бывают шире текста: время тогда
                    // всё равно стоит у края пузыря.
                    on:
                        !bare &&
                        !picture &&
                        !file &&
                        (reactions.isNotEmpty ||
                            event.inReplyToEventId() != null ||
                            unsure ||
                            event.content[forwardedKey] is String ||
                            showName && !mine && !joined),
                    end: bare && mine,
                    children: [
                      if (showName && !mine && !joined)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            picture ? 14 : 0,
                            picture ? 8 : 0,
                            8,
                            picture ? 6 : 3,
                          ),
                          child: Text(
                            sender,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: personColor(context, event.senderId),
                            ),
                          ),
                        ),
                      if (unsure)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            picture ? 14 : 0,
                            picture ? 6 : 0,
                            8,
                            4,
                          ),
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
                            picture ? 14 : 0,
                            picture ? 8 : 0,
                            8,
                            picture ? 6 : 4,
                          ),
                          child: Text(
                            'Переслано: ${event.content[forwardedKey]}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: muted),
                          ),
                        ),
                      if (event.inReplyToEventId() != null && plain)
                        _Quote(
                          editOf: editOf,
                          inset: picture,
                          onTap: onQuote,
                          event: event,
                          timeline: timeline,
                          ink: onBubble ? colors.onMine : scheme.primary,
                          text: text,
                        ),
                      if (picture) ...[
                        Stack(
                          alignment: Alignment.bottomRight,
                          children: [
                            Pictures(
                              events: pictures,
                              width: pictureWidth,
                              maxHeight: pictureHeight,
                              photos: photos,
                              onLongPress: onLongPress,
                              onRetry: onRetry,
                            ),
                            if (onPhoto)
                              IgnorePointer(
                                child: Container(
                                  margin: const EdgeInsets.all(8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: const ShapeDecoration(
                                    shape: StadiumBorder(),
                                    color: Color(0x8C000000),
                                  ),
                                  child: meta,
                                ),
                              ),
                          ],
                        ),
                        if (!onPhoto)
                          SizedBox(
                            width: pictureWidth,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
                              child: caption.isEmpty
                                  ? Align(
                                      alignment: Alignment.centerRight,
                                      child: meta,
                                    )
                                  : SizedBox(
                                      width: double.infinity,
                                      child: Stack(
                                        children: [
                                          _Words(
                                            caption,
                                            links: true,
                                            style: TextStyle(
                                              fontSize: 17,
                                              height: 1.35,
                                              color: text,
                                            ),
                                            tail: meta,
                                          ),
                                          Positioned(
                                            right: 0,
                                            bottom: 0,
                                            child: meta,
                                          ),
                                        ],
                                      ),
                                    ),
                            ),
                          ),
                      ] else if (file) ...[
                        if (Voice.isVoice(event))
                          VoiceTile(
                            event,
                            ink: text,
                            fill: onBubble ? Colors.white : scheme.primary,
                            onFill: onBubble ? colors.mine : scheme.onPrimary,
                            meta: meta,
                          )
                        else
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              FileTile(event, ink: text),
                              meta,
                            ],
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
                        // Время стоит в конце последней строки, как в привычных
                        // мессенджерах: отдельная строка под него делала каждый
                        // длинный пузырь выше.
                        Stack(
                          children: [
                            _Words(
                              plain ? body : preview(event),
                              links: plain,
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.3,
                                color: plain ? text : muted,
                              ),
                              tail: meta,
                            ),
                            Positioned(right: 0, bottom: 0, child: meta),
                          ],
                        ),
                      if (reactions.isNotEmpty && plain)
                        _ReactionRow(
                          inset: picture,
                          onWho: () => onWhoReacted(reactions),
                          reactions: reactions,
                          me: event.room.client.userID!,
                          light: onBubble,
                          onReact: onReact,
                        ),
                      if ((failed || waiting) && !picture)
                        Text(
                          failed
                              ? 'Не отправлено. Нажмите, чтобы повторить.'
                              : 'Уйдёт само, когда появится связь',
                          style: TextStyle(
                            fontSize: 13,
                            color: failed ? warning : muted,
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
    );
    // Не ушедшее видно издалека: красный знак рядом с пузырём, а не только
    // мелкая строка внутри него.
    if (failed && mine) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Flexible(child: bubble),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Icon(
              Ic.error,
              size: 26,
              color: scheme.error,
              semanticLabel: 'Не отправлено',
            ),
          ),
        ],
      );
    }
    if (!faces) return bubble;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        SizedBox(
          width: 40,
          child: last
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Avatar(
                    id: event.senderId,
                    name: sender,
                    photo: event.senderFromMemoryOrFallback.avatarUrl,
                    size: 34,
                  ),
                )
              : null,
        ),
        Expanded(child: bubble),
      ],
    );
  }
}

/// Текст сообщения. Ссылки подчёркнуты и открываются касанием.
class _Words extends StatefulWidget {
  final String text;
  final bool links;
  final TextStyle style;

  /// Что встанет поверх конца последней строки: под него оставляем место.
  final Widget? tail;
  const _Words(
    this.text, {
    required this.links,
    required this.style,
    this.tail,
  });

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

  /// Очень длинный текст (например, отчёт о неполадках) занимал бы много
  /// экранов подряд. Он свёрнут, пока человек сам его не откроет.
  bool _unfolded = false;

  @override
  Widget build(BuildContext context) {
    final length = _pieces.fold(0, (sum, piece) => sum + piece.$1.text.length);
    final folded = !_unfolded && length > 700;
    final text = _text(folded);
    if (!folded) return text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        text,
        InkWell(
          onTap: () => setState(() => _unfolded = true),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              'Показать полностью',
              style: widget.style.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }

  Widget _text(bool folded) => Text.rich(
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
        if (widget.tail case final tail?)
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: ExcludeSemantics(
              child: Opacity(
                opacity: 0,
                child: Padding(
                  padding: const EdgeInsets.only(left: 10),
                  // Вставку в текст Flutter увеличивает сам, второй раз не
                  // нужно.
                  child: MediaQuery.withNoTextScaling(child: tail),
                ),
              ),
            ),
          ),
      ],
    ),
    style: widget.style,
    // Пузырь по самой длинной строке, а не на всю доступную ширину.
    textWidthBasis: TextWidthBasis.longestLine,
    maxLines: folded ? 14 : null,
    overflow: folded ? TextOverflow.fade : null,
  );
}

class _ReactionRow extends StatelessWidget {
  final Map<String, String> reactions;
  final String me;
  final bool light;
  final ValueChanged<String> onReact;
  final bool inset;
  final VoidCallback onWho;

  /// Реакция, которую человек только что поставил сам: её плашка
  /// «выпрыгивает», остальные при прокрутке ленты стоят спокойно.
  static (String, DateTime)? justPut;
  const _ReactionRow({
    required this.inset,
    required this.onWho,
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
      padding: inset
          ? const EdgeInsets.fromLTRB(12, 0, 12, 3)
          : EdgeInsets.zero,
      child: Wrap(
        spacing: 6,
        runSpacing: 0,
        children: [
          for (final MapEntry(key: emoji, value: count) in counts.entries)
            _Pop(
              key: ValueKey(emoji),
              fresh:
                  reactions[me] == emoji &&
                  justPut?.$1 == emoji &&
                  DateTime.now().difference(justPut!.$2).inSeconds < 3,
              child: Semantics(
                button: true,
                selected: reactions[me] == emoji,
                label: count == 1 ? 'Реакция $emoji' : 'Реакция $emoji, $count',
                excludeSemantics: true,
                onTap: () => onReact(emoji),
                onLongPress: onWho,
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => onReact(emoji),
                  onLongPress: onWho,
                  // Попасть должно быть легко: касание сразу ставит или
                  // снимает реакцию. Сама плашка остаётся небольшой.
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 7),
                    constraints: const BoxConstraints(minWidth: 44),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      // На цветном пузыре белое на светлом не читалось.
                      color: light
                          ? Colors.black.withValues(
                              alpha: reactions[me] == emoji ? .42 : .24,
                            )
                          : base.withValues(
                              alpha: reactions[me] == emoji ? .32 : .14,
                            ),
                    ),
                    child: Text(
                      count == 1 ? emoji : '$emoji $count',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        color: light ? Colors.white : null,
                      ),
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

/// Короткий «прыжок» только что появившейся реакции.
class _Pop extends StatefulWidget {
  final bool fresh;
  final Widget child;
  const _Pop({super.key, required this.fresh, required this.child});

  @override
  State<_Pop> createState() => _PopState();
}

class _PopState extends State<_Pop> {
  // Решается один раз, при появлении плашки: перерисовка ленты посреди
  // движения не должна его обрывать.
  late final bool _jump = widget.fresh;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(
      begin: _jump && !MediaQuery.disableAnimationsOf(context) ? .3 : 1,
      end: 1,
    ),
    duration: const Duration(milliseconds: 320),
    curve: Curves.easeOutBack,
    builder: (context, scale, child) =>
        Transform.scale(scale: scale, child: child),
    child: widget.child,
  );
}

/// Столбик внутри пузыря. С [on] все строки шириной с самую длинную.
class _Snug extends StatelessWidget {
  final bool on;
  final bool end;
  final List<Widget> children;
  const _Snug({required this.on, required this.end, required this.children});

  @override
  Widget build(BuildContext context) {
    final column = Column(
      crossAxisAlignment: on
          ? CrossAxisAlignment.stretch
          : end
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: children,
    );
    return on ? IntrinsicWidth(child: column) : column;
  }
}

class _Quote extends StatefulWidget {
  final Event event;
  final Timeline timeline;
  final Color ink;
  final Color text;
  final bool inset;
  final ValueChanged<String> onTap;
  final String? Function(Event event) editOf;
  const _Quote({
    required this.editOf,
    required this.inset,
    required this.onTap,
    required this.event,
    required this.timeline,
    required this.ink,
    required this.text,
  });

  @override
  State<_Quote> createState() => _QuoteState();
}

class _QuoteState extends State<_Quote> {
  /// Один запрос на сообщение: заново на каждой перерисовке цитата мигала бы.
  late Future<Event?> _original = _find();

  /// Сообщение, которое уже в ленте, берём сразу: лента не прыгает.
  Event? _here;

  Future<Event?> _find() async {
    final id = widget.event.inReplyToEventId();
    _here = widget.timeline.events.where((e) => e.eventId == id).firstOrNull;
    if (_here != null) return _here;
    // Сеть могла пропасть на мгновение: без повтора цитата не появилась бы
    // до следующего входа в чат.
    for (var wait = 2; ; wait *= 2) {
      try {
        return await widget.event.getReplyEvent(widget.timeline);
      } catch (_) {
        if (wait > 16 || !mounted) return null;
        await Future<void>.delayed(Duration(seconds: wait));
      }
    }
  }

  @override
  void didUpdateWidget(_Quote old) {
    super.didUpdateWidget(old);
    if (old.event.eventId != widget.event.eventId ||
        old.timeline != widget.timeline) {
      _original = _find();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _original,
    initialData: _here,
    builder: (context, snapshot) {
      final original = snapshot.data;
      if (original == null) return const SizedBox.shrink();
      return Semantics(
        button: true,
        hint: 'Показать это сообщение',
        child: GestureDetector(
          onTap: () => widget.onTap(original.eventId),
          child: Container(
            margin: widget.inset
                ? const EdgeInsets.all(8)
                : const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
            decoration: BoxDecoration(
              color: widget.ink.withValues(alpha: .16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  original.senderFromMemoryOrFallback.shown,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: widget.ink,
                  ),
                ),
                Text(
                  widget.editOf(original) ?? preview(original),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: widget.text),
                ),
              ],
            ),
          ),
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
  final VoidCallback onHold;
  final void Function({required bool send}) onRelease;

  /// Открыта ли панель эмодзи вместо клавиатуры.
  final bool panel;
  final VoidCallback onPanel;
  final VoidCallback onCamera;
  final VoidCallback onSend;
  final String? Function(Event event) editOf;
  const _Composer({
    required this.editOf,
    required this.input,
    required this.focus,
    required this.replyTo,
    required this.editing,
    required this.onCancelReply,
    required this.onChanged,
    required this.onPhoto,
    required this.onVoice,
    required this.onHold,
    required this.onRelease,
    required this.panel,
    required this.onPanel,
    required this.onCamera,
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
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Glass(
              radius: 25,
              child: IconButton(
                tooltip: 'Прикрепить',
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(50),
                  foregroundColor: scheme.onSurface,
                ),
                onPressed: onPhoto,
                icon: const Icon(Ic.attach, size: 25),
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Glass(
                radius: 25,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (reply != null || editing)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 4, 0),
                        child: Row(
                          children: [
                            // На узком экране место нужнее словам.
                            if (MediaQuery.sizeOf(context).width >= 360) ...[
                              Icon(
                                reply == null ? Ic.edit : Ic.reply,
                                size: 22,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 10),
                            ],
                            Container(
                              width: 3,
                              height: 36,
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    reply == null
                                        ? 'Правка'
                                        : reply.senderId ==
                                              reply.room.client.userID
                                        ? 'Вы'
                                        : reply
                                              .senderFromMemoryOrFallback
                                              .shown,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: scheme.primary,
                                    ),
                                  ),
                                  if (reply != null)
                                    Text(
                                      editOf(reply) ?? preview(reply),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Отмена',
                              onPressed: onCancelReply,
                              icon: const Icon(Ic.close),
                            ),
                          ],
                        ),
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: input,
                            focusNode: focus,
                            onChanged: onChanged,
                            minLines: 1,
                            maxLines: 6,
                            keyboardType: Prefs.instance.enterSends
                                ? TextInputType.text
                                : null,
                            textInputAction: Prefs.instance.enterSends
                                ? TextInputAction.send
                                : null,
                            // Клавиатура остаётся: переписка идёт дальше.
                            onEditingComplete: Prefs.instance.enterSends
                                ? onSend
                                : null,
                            textCapitalization: TextCapitalization.sentences,
                            style: const TextStyle(fontSize: 17),
                            decoration: const InputDecoration(
                              hintText: 'Сообщение',
                              hintMaxLines: 1,
                              isDense: true,
                              filled: false,
                              border: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 14,
                              ),
                            ),
                          ),
                        ),
                        // Снять и послать: частое дело без лишнего меню. На
                        // узком экране место нужнее тексту.
                        if (!editing &&
                            Prefs.instance.cameraButton &&
                            MediaQuery.sizeOf(context).width >= 360)
                          ValueListenableBuilder(
                            valueListenable: input,
                            builder: (context, value, _) => value.text.isEmpty
                                ? IconButton(
                                    style: _low,
                                    tooltip: 'Снять фото',
                                    onPressed: onCamera,
                                    icon: const Icon(Ic.cameraLine),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        IconButton(
                          style: _low,
                          tooltip: panel ? 'Клавиатура' : 'Эмодзи и стикеры',
                          onPressed: onPanel,
                          icon: Icon(panel ? Ic.keyboard : Ic.smile),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 7),
            ValueListenableBuilder(
              valueListenable: input,
              builder: (context, value, _) {
                final empty = value.text.trim().isEmpty;
                final sends = !empty || editing;
                final button = IconButton(
                  tooltip: empty ? null : 'Отправить',
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(50),
                    foregroundColor: sends ? Colors.white : scheme.onSurface,
                    disabledForegroundColor: Colors.white70,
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
                      empty && !editing ? Ic.mic : Ic.send,
                      key: ValueKey(empty && !editing),
                      semanticLabel: empty ? 'Записать голосовое' : null,
                    ),
                  ),
                );
                final round = Glass(
                  radius: 25,
                  color: !sends
                      ? null
                      : empty
                      ? Colors.grey
                      : cobalt,
                  child: button,
                );
                // Касание: запись с кнопками. Удержание: отпустил,
                // и ушло, увёл влево, и отменил.
                // Обычные полсекунды удержания съедают начало
                // фразы, поэтому запись стартует быстрее.
                // С текстом в поле это кнопка «Отправить»: медленное
                // нажатие не должно уходить в удержание.
                if (!empty || editing) return round;
                return RawGestureDetector(
                  gestures: {
                    LongPressGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          LongPressGestureRecognizer
                        >(
                          () => LongPressGestureRecognizer(
                            duration: const Duration(milliseconds: 220),
                          ),
                          (hold) {
                            hold.onLongPressStart = (_) => onHold();
                            hold.onLongPressMoveUpdate = (d) {
                              if (d.offsetFromOrigin.dx < -90) {
                                onRelease(send: false);
                              }
                            };
                            hold.onLongPressEnd = (_) => onRelease(send: true);
                            hold.onLongPressCancel = () =>
                                onRelease(send: false);
                          },
                        ),
                  },
                  child: round,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Панель эмодзи и стикеров. Эмодзи вставляются в сообщение, и панель
/// остаётся открытой; стикер уходит сразу.
/// Пока клавиатура уезжает или выезжает, панель занимает только свободное от
/// неё место: поле ввода не прыгает.
class _BesideKeyboard extends StatelessWidget {
  final double height;
  final Widget child;
  const _BesideKeyboard({required this.height, required this.child});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: max(0, height - MediaQuery.viewInsetsOf(context).bottom),
    child: child,
  );
}

/// Выезжает снизу, как клавиатура: поле ввода не прыгает за один кадр.
class _Rise extends StatelessWidget {
  final Widget child;
  const _Rise({required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220),
    curve: Curves.easeOutCubic,
    builder: (_, part, child) => ClipRect(
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: part,
        child: child,
      ),
    ),
    child: child,
  );
}

class _EmojiPanel extends StatefulWidget {
  final ValueChanged<String> onPick;
  final ValueChanged<String> onEmoji;
  final VoidCallback onErase;
  const _EmojiPanel({
    required this.onPick,
    required this.onEmoji,
    required this.onErase,
  });

  @override
  State<_EmojiPanel> createState() => _EmojiPanelState();
}

class _EmojiPanelState extends State<_EmojiPanel> {
  static bool _stickersLast = false;
  bool _stickers = _stickersLast;
  final _scroll = ScrollController();
  final _anchors = <String, GlobalKey>{};

  late final _packs = [
    // Стикер мог уйти из новой версии приложения.
    if (Prefs.instance.recentStickers.where(Stickers.instance.has).toList()
        case final recent when recent.isNotEmpty)
      StickerPack('recent', 'Недавние', recent),
    ...Stickers.instance.packs,
  ];

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _jump(String id) {
    final target = _anchors[id]?.currentContext;
    if (target == null) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  Widget _head(String id, String title) => Padding(
    key: _anchors[id] ??= GlobalKey(),
    padding: const EdgeInsets.fromLTRB(6, 14, 6, 6),
    child: Text(
      title,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  void _type(String emoji) {
    unawaited(Touch.click());
    Prefs.instance.usedEmoji(emoji);
    widget.onEmoji(emoji);
  }

  Future<void> _find() async {
    final emoji = await chooseEmoji(context, search: true);
    if (emoji != null && mounted) _type(emoji);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final screen = MediaQuery.sizeOf(context).height;
    // На низком экране доля больше: иначе виден один ряд.
    final height = (screen * (screen < 640 ? .5 : .4)).clamp(230.0, 340.0);
    return Material(
      color: dark ? const Color(0xF51C1C1F) : const Color(0xF7F4F5F9),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      clipBehavior: Clip.antiAlias,
      child: _BesideKeyboard(
        height: height,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minHeight: height,
            maxHeight: height,
            child: !_stickers
                ? _switched(
                    EmojiList(
                      onPick: _type,
                      onSearch: () => unawaited(_find()),
                      bottom: 72 + MediaQuery.paddingOf(context).bottom,
                    ),
                  )
                : Column(
                    children: [
                      const SizedBox(height: 4),
                      // Быстрый переход к разделу.
                      SizedBox(
                        height: 52,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          children: [
                            for (final pack in _packs)
                              IconButton(
                                tooltip: pack.title,
                                onPressed: () => _jump(pack.id),
                                icon: pack.id == 'recent'
                                    ? const Icon(Ic.clock)
                                    : Image.asset(
                                        Stickers.path(pack.stickers.first),
                                        width: 34,
                                        height: 34,
                                        cacheWidth: 102,
                                      ),
                              ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: scheme.outlineVariant),
                      Expanded(
                        child: _switched(
                          SingleChildScrollView(
                            controller: _scroll,
                            padding: EdgeInsets.fromLTRB(
                              12,
                              0,
                              12,
                              72 + MediaQuery.paddingOf(context).bottom,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final pack in _packs) ...[
                                  _head(pack.id, pack.title),
                                  GridView.count(
                                    shrinkWrap: true,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    crossAxisCount:
                                        (MediaQuery.sizeOf(context).width / 96)
                                            .floor()
                                            .clamp(3, 8),
                                    mainAxisSpacing: 4,
                                    crossAxisSpacing: 4,
                                    children: [
                                      for (final (i, id)
                                          in pack.stickers.indexed)
                                        Semantics(
                                          button: true,
                                          label:
                                              '${pack.title}, стикер ${i + 1}',
                                          excludeSemantics: true,
                                          onTap: () => widget.onPick(id),
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(
                                              18,
                                            ),
                                            onTap: () => widget.onPick(id),
                                            child: Padding(
                                              padding: const EdgeInsets.all(5),
                                              child: Image.asset(
                                                Stickers.path(id),
                                                cacheWidth: 300,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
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

  /// Под сеткой парит переключатель «Эмодзи | Стикеры», справа «Стереть».
  Widget _switched(Widget list) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        list,
        Positioned(
          left: 64,
          right: 64,
          bottom: 8 + MediaQuery.paddingOf(context).bottom,
          child: Center(
            child: Glass(
              radius: 24,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (stickers, label) in const [
                      (false, 'Эмодзи'),
                      (true, 'Стикеры'),
                    ])
                      Flexible(
                        child: Semantics(
                          button: true,
                          selected: stickers == _stickers,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(20),
                            onTap: () => setState(() {
                              _stickers = _stickersLast = stickers;
                            }),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 40),
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                color: scheme.primary.withValues(
                                  alpha: stickers == _stickers ? .16 : 0,
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: stickers == _stickers
                                        ? scheme.primary
                                        : scheme.onSurface,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 10,
          bottom: 8 + MediaQuery.paddingOf(context).bottom,
          child: GlassButton(
            Ic.backspace,
            tooltip: 'Стереть',
            iconSize: 22,
            onTap: widget.onErase,
          ),
        ),
      ],
    );
  }
}
