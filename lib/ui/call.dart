import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' show Room;
import 'package:livekit_client/livekit_client.dart' as lk;

import '../calls.dart';
import '../personal.dart';
import '../touch.dart';
import 'theme.dart';
import 'widgets.dart';
import 'icons.dart';

/// Приложение под экраном звонка. Его не видно, поэтому и рисовать его вместе
/// с каждым кадром видео незачем: от этого телефон греется.
class _Behind extends StatefulWidget {
  final bool covered;
  final Widget child;
  const _Behind({required this.covered, required this.child});

  @override
  State<_Behind> createState() => _BehindState();
}

class _BehindState extends State<_Behind> {
  Timer? _timer;
  bool _asleep = false;

  @override
  void initState() {
    super.initState();
    if (widget.covered) _wait();
  }

  /// Экран звонка появляется плавно, до конца под ним видно приложение.
  void _wait() => _timer = Timer(const Duration(milliseconds: 300), () {
    if (mounted) setState(() => _asleep = true);
  });

  @override
  void didUpdateWidget(_Behind old) {
    super.didUpdateWidget(old);
    if (widget.covered == old.covered) return;
    _timer?.cancel();
    _asleep = false;
    if (widget.covered) _wait();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    excluding: widget.covered,
    child: TickerMode(
      enabled: !_asleep,
      child: Offstage(offstage: _asleep, child: widget.child),
    ),
  );
}

/// Экран звонка. Лежит поверх всего приложения, пока звонок идёт.
class CallLayer extends StatelessWidget {
  final Widget child;

  /// Открывает выбор людей для идущего разговора.
  final VoidCallback? onInvite;
  const CallLayer({super.key, required this.child, this.onInvite});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Calls.instance,
    child: child,
    builder: (context, child) {
      final call = Calls.instance.current;
      final small = call != null && Calls.instance.minimized;
      final hidden = call != null && !small;
      return Stack(
        children: [
          _Behind(
            covered: hidden,
            child: ExcludeSemantics(
              excluding: hidden,
              // Полоска рисуется последней: иначе экран приложения прятал бы
              // её от программ чтения вслух.
              child: Column(
                verticalDirection: VerticalDirection.up,
                children: [
                  Expanded(
                    // Место под часами уже занято полоской.
                    // Чат под ней съезжает плавно, а не рывком.
                    child: TweenAnimationBuilder(
                      tween: Tween(end: small ? 0.0 : 1.0),
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: child,
                      builder: (context, t, child) {
                        final media = MediaQuery.of(context);
                        return MediaQuery(
                          data: media.copyWith(
                            padding: media.padding.copyWith(
                              top: media.padding.top * t,
                            ),
                            viewPadding: media.viewPadding.copyWith(
                              top: media.viewPadding.top * t,
                            ),
                          ),
                          child: child!,
                        );
                      },
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: small
                        ? _Strip(call)
                        : const SizedBox(width: double.infinity),
                  ),
                ],
              ),
            ),
          ),
          if (small && !call.group)
            if (call.media?.remoteParticipants.values
                    .map(_videoOf)
                    .nonNulls
                    .firstOrNull
                case final face?)
              Positioned.fill(child: _Floating(face)),
          // Экран не выскакивает рывком, а поднимается и гаснет.
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !hidden,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                reverseDuration: const Duration(milliseconds: 160),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                child: hidden
                    ? _CallScreen(call, onInvite, key: ValueKey(call.id))
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Лицо собеседника поверх чата, пока видеозвонок свёрнут. Окошко можно
/// перетащить, касание возвращает на экран звонка.
class _Floating extends StatefulWidget {
  final lk.VideoTrack face;
  const _Floating(this.face);

  @override
  State<_Floating> createState() => _FloatingState();
}

class _FloatingState extends State<_Floating> {
  static const _size = Size(108, 152);
  static const _edge = 12.0;

  /// Левый верхний угол. Пока не двигали, окошко стоит справа под шапкой.
  Offset? _at;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final safe = MediaQuery.paddingOf(context);
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      final right = box.maxWidth - _size.width - _edge;
      final top = safe.top + 44 + 76;
      final bottom = math.max(
        top,
        box.maxHeight - math.max(safe.bottom, keyboard) - _size.height - 84,
      );
      final at = _at ?? Offset(right, top);
      final shown = Offset(
        at.dx.clamp(_edge, math.max(_edge, right)),
        at.dy.clamp(top, bottom),
      );
      return Stack(
        children: [
          AnimatedPositioned(
            duration: Duration(milliseconds: _dragging ? 0 : 200),
            curve: Curves.easeOut,
            left: shown.dx,
            top: shown.dy,
            width: _size.width,
            height: _size.height,
            child: Semantics(
              button: true,
              label: 'Видео собеседника. Вернуться к звонку',
              child: GestureDetector(
                onTap: Calls.instance.restore,
                onPanStart: (_) => setState(() {
                  _at = shown;
                  _dragging = true;
                }),
                onPanUpdate: (move) => setState(() => _at = _at! + move.delta),
                onPanEnd: (_) => setState(() {
                  _dragging = false;
                  final middle = shown.dx + _size.width / 2;
                  _at = Offset(
                    middle < box.maxWidth / 2 ? _edge : right,
                    shown.dy,
                  );
                }),
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: callNight,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: const [
                      BoxShadow(blurRadius: 18, color: Color(0x40000000)),
                    ],
                  ),
                  child: lk.VideoTrackRenderer(
                    widget.face,
                    fit: lk.VideoViewFit.cover,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Свёрнутый звонок: полоска над чатом, касание возвращает на экран звонка.
class _Strip extends StatelessWidget {
  final ActiveCall call;
  const _Strip(this.call);

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
    value: SystemUiOverlayStyle.light,
    child: Material(
      // Темнее обычного зелёного: белый текст на нём читается и на солнце.
      color: const Color(0xFF14785A),
      textStyle: const TextStyle(
        color: Colors.white,
        fontFamily: 'Inter',
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      // Без своей рамки чтец экрана считал бы кнопкой весь экран.
      child: Semantics(
        container: true,
        button: true,
        child: InkWell(
          onTap: Calls.instance.restore,
          child: SafeArea(
            bottom: false,
            // Полоска в одну строку: дальше имя теряло бы буквы.
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.2,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      const Icon(Ic.call, size: 20, color: Colors.white),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          call.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 10),
                      _Status(call, short: true),
                      const SizedBox(width: 10),
                      MediaQuery.sizeOf(context).width < 360
                          ? const Icon(
                              Ic.forward,
                              size: 18,
                              color: Colors.white,
                              semanticLabel: 'Вернуться',
                            )
                          : const Text('Вернуться', maxLines: 1),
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

class _CallScreen extends StatefulWidget {
  final ActiveCall call;
  final VoidCallback? onInvite;
  const _CallScreen(this.call, this.onInvite, {super.key});

  @override
  State<_CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<_CallScreen> {
  ActiveCall get call => widget.call;

  /// В видеозвонке имя и кнопки уходят сами, чтобы не закрывать лицо.
  /// Касание возвращает их.
  bool _hidden = false;
  Timer? _hide;

  void _wait() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _hidden = true);
    });
  }

  void _touch() {
    if (_hidden) setState(() => _hidden = false);
    _wait();
  }

  bool _hadVideo = false;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  Widget _fading(bool away, Widget child) => AnimatedOpacity(
    opacity: away ? 0 : 1,
    duration: const Duration(milliseconds: 220),
    child: IgnorePointer(ignoring: away, child: child),
  );

  @override
  Widget build(BuildContext context) {
    final calls = Calls.instance;
    final media = call.media;
    final me = media?.localParticipant;
    final others = media?.remoteParticipants.values.toList() ?? const [];
    final cameraOn = me?.isCameraEnabled() ?? false;
    final anyVideo = others.any((p) => _videoOf(p) != null);
    final group = call.group;
    final incoming = call.phase == CallPhase.incoming;
    // Пока никто не ответил, видно каждого, кого зовём, а не одно лицо.
    // Ответивший остаётся на своём месте, пока соединяется.
    final here = calls.presentPeers;
    final waiting = [
      if (group && !incoming)
        for (final room in call.guests)
          if (!here.contains(room.peer) &&
              (call.pending.contains(room.id) ||
                  call.joining.contains(room.id) ||
                  call.talkingSince == null && call.came.contains(room.id)))
            room,
    ];
    final calling = call.guests.length > 1 && waiting.isNotEmpty;
    // Подсказка стоит под именем: сетка уступает ей место.
    final hinted =
        calls.banner != null ||
        calls.soundTrouble != SoundTrouble.none ||
        calls.weak;
    final grid = group && (others.isNotEmpty || calling);
    // Экранному диктору прятать нечего: он кнопок просто не найдёт.
    // Отсчёт идёт с появления лица: после долгих гудков кнопки иначе гасли
    // бы в ту же секунду, что и начался разговор.
    final seeing = anyVideo && call.phase == CallPhase.talking;
    if (seeing != _hadVideo) {
      _hadVideo = seeing;
      _hidden = false;
      if (seeing) _wait();
    }
    final away =
        _hidden &&
        anyVideo &&
        call.phase == CallPhase.talking &&
        // Подсказка просит завершить звонок: кнопка должна быть под рукой.
        Calls.instance.soundTrouble == SoundTrouble.none &&
        !Calls.instance.weakMine &&
        !MediaQuery.accessibleNavigationOf(context);
    // На маленьком экране кнопка «Завершить» важнее крупного портрета.
    final small = MediaQuery.sizeOf(context).height < 720;
    // С кнопкой подсказка выше: иначе она легла бы на верхний ряд лиц.
    final tall =
        calls.weak &&
        calls.weakMine &&
        cameraOn &&
        !small &&
        calls.soundTrouble == SoundTrouble.none;
    // До соединения микрофон ещё не включён: показываем намерение.
    final connected =
        call.media?.connectionState == lk.ConnectionState.connected;
    final micOn = connected
        ? (me?.isMicrophoneEnabled() ?? true) && !Calls.instance.muted
        : !Calls.instance.muted;
    final silent =
        !group &&
        others.length == 1 &&
        others.first.hasAudio &&
        others.first.isMuted;
    return AnnotatedRegion(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: buildTheme(Brightness.dark),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: Material(
            color: callNight,
            textStyle: const TextStyle(
              color: Colors.white,
              fontFamily: 'Inter',
            ),
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => _touch(),
              child: Stack(
                children: [
                  const Positioned.fill(child: _Night()),
                  if (grid || anyVideo)
                    // В группе лица стоят между именем и кнопками.
                    Positioned.fill(
                      left: group ? 6 : 0,
                      right: group ? 6 : 0,
                      top: group
                          ? MediaQuery.paddingOf(context).top +
                                (hinted ? (tall ? 208 : 154) : 92)
                          : 0,
                      bottom: group
                          ? math.max(12, MediaQuery.paddingOf(context).bottom) +
                                (small ? 110 : 134)
                          : 0,
                      child: _Grid(
                        others,
                        waiting: waiting,
                        me: group && cameraOn ? _videoOf(me!) : null,
                      ),
                    ),
                  SafeArea(
                    minimum: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      children: [
                        if (!small && !anyVideo && !grid)
                          const _Sealed()
                        else
                          const SizedBox(height: 24),
                        if (!anyVideo && !grid) ...[
                          const Spacer(),
                          _Pulse(
                            on: call.phase != CallPhase.talking,
                            child: Avatar(
                              id: call.room.peer ?? call.room.id,
                              name: call.title,
                              photo: call.guests.length > 1
                                  ? null
                                  : roomPhoto(call.room),
                              size: small ? 92 : 160,
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        _fading(
                          away,
                          _Title(call, small: small, atTop: anyVideo || grid),
                        ),
                        if (calls.banner != null)
                          _Hint(calls.banner!)
                        // Выключил микрофон, чтобы слушать, а звук пропал: о
                        // пропаже сказать важнее.
                        else if (!micOn &&
                            // В группе подсказка легла бы на лица, а кнопка
                            // микрофона и так перечёркнута.
                            !grid &&
                            calls.soundTrouble != SoundTrouble.cantHear)
                          const _Hint('Ваш микрофон выключен')
                        else if (silent)
                          const _Hint('У собеседника выключен микрофон')
                        else if (calls.soundTrouble == SoundTrouble.cantHear)
                          _Hint(
                            group
                                ? (small
                                      ? 'Не слышно других. Перезайдите'
                                      : 'Звук не доходит. Завершите звонок '
                                            'и присоединитесь ещё раз')
                                : 'Не слышно собеседника',
                            warn: true,
                            beside: small,
                            action: group ? null : 'Перезвонить',
                            onAction: () => unawaited(calls.redial()),
                          )
                        else if (calls.soundTrouble == SoundTrouble.cantBeHeard)
                          _Hint(
                            group
                                ? (small
                                      ? 'Вас не слышат. Перезайдите'
                                      : 'Вас могут не слышать. Завершите '
                                            'звонок и присоединитесь ещё раз')
                                : (small
                                      ? 'Вас не слышат'
                                      : 'Вас могут не слышать'),
                            warn: true,
                            beside: small,
                            action: group ? null : 'Перезвонить',
                            onAction: () => unawaited(calls.redial()),
                          )
                        else if (calls.weak)
                          _Hint(
                            !calls.weakMine
                                ? (group
                                      ? 'Слабая связь: ${calls.weakWho ?? 'у кого-то'}'
                                      : 'У собеседника слабая связь')
                                : cameraOn && !small
                                ? 'У вас слабая связь. Без видео голос '
                                      'будет чище'
                                : 'У вас слабая связь',
                            action: calls.weakMine && cameraOn
                                ? (small ? 'Без видео' : 'Выключить видео')
                                : null,
                            onAction: calls.toggleCamera,
                            // На низком экране рядом стоит окошко своего
                            // видео: подсказка не должна под него уходить.
                            beside: small && cameraOn,
                          ),
                        const Spacer(flex: 2),
                        // В группе своё видео стоит в общей сетке: поверх
                        // неё оно закрыло бы чужое лицо.
                        if (cameraOn && _videoOf(me!) != null && !grid)
                          _Myself(
                            _videoOf(me)!,
                            onFlip: calls.flipCamera,
                            size: small
                                ? const Size(81, 114)
                                : const Size(108, 152),
                          ),
                        _fading(
                          away,
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              12,
                              0,
                              12,
                              small ? 4 : 28,
                            ),
                            child: incoming
                                ? _Answers(call.video, [
                                    _Round(
                                      icon: Ic.hangUp,
                                      label: 'Отклонить',
                                      color: coral,
                                      big: true,
                                      onTap: calls.decline,
                                    ),
                                    _Round(
                                      icon: call.video ? Ic.video : Ic.call,
                                      label: 'Ответить',
                                      color: mint,
                                      big: true,
                                      onTap: calls.accept,
                                    ),
                                  ])
                                : _Dock(
                                    over: anyVideo,
                                    child: Row(
                                      // Подписи стоят на одной линии, хотя
                                      // «Завершить» крупнее соседей.
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceEvenly,
                                      children: [
                                        Expanded(
                                          child: _Round(
                                            icon: call.speaker
                                                ? Ic.loud
                                                : Ic.quiet,
                                            label: 'Динамик',
                                            active: call.speaker,
                                            onTap: calls.toggleSpeaker,
                                          ),
                                        ),
                                        Expanded(
                                          child: _Round(
                                            icon: cameraOn
                                                ? Ic.video
                                                : Ic.videoOff,
                                            label: 'Камера',
                                            active: cameraOn,
                                            onTap: calls.toggleCamera,
                                          ),
                                        ),
                                        Expanded(
                                          child: _Round(
                                            icon: micOn ? Ic.mic : Ic.micOff,
                                            label: 'Микрофон',
                                            active: micOn,
                                            onTap: calls.toggleMic,
                                          ),
                                        ),
                                        Expanded(
                                          child: _Round(
                                            icon: Ic.hangUp,
                                            label: 'Завершить',
                                            color: coral,
                                            wide: true,
                                            onTap: calls.hangUp,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (calls.canInvite && widget.onInvite != null)
                    SafeArea(
                      child: Align(
                        alignment: Alignment.topRight,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: _Corner(
                            label: 'Добавить в звонок',
                            onTap: () {
                              calls.minimize();
                              widget.onInvite!();
                            },
                            icon: const Icon(
                              Ic.invite,
                              size: 28,
                              color: Colors.white,
                              shadows: [Shadow(blurRadius: 12)],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (!incoming)
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: _Corner(
                          label: 'Свернуть звонок',
                          onTap: calls.minimize,
                          icon: const Icon(
                            Ic.down,
                            size: 34,
                            color: Colors.white,
                            shadows: [Shadow(blurRadius: 12)],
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
    );
  }
}

/// Кнопка в углу экрана звонка. Без `tooltip`: экран звонка стоит выше
/// навигатора, слоя для подсказок над ним нет, и долгое нажатие роняло кнопку.
class _Corner extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final Icon icon;
  const _Corner({required this.label, required this.onTap, required this.icon});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: IconButton(onPressed: onTap, icon: icon),
  );
}

/// Своё окошко. Его можно отвести к другому краю, если закрывает лицо.
class _Myself extends StatefulWidget {
  final lk.VideoTrack track;
  final Size size;
  final VoidCallback onFlip;
  const _Myself(this.track, {required this.size, required this.onFlip});

  @override
  State<_Myself> createState() => _MyselfState();
}

class _MyselfState extends State<_Myself> {
  static bool _left = false;

  @override
  Widget build(BuildContext context) => AnimatedAlign(
    duration: const Duration(milliseconds: 220),
    curve: Curves.easeOutCubic,
    alignment: _left ? Alignment.centerLeft : Alignment.centerRight,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Semantics(
        label: 'Моё видео',
        child: GestureDetector(
          onHorizontalDragUpdate: (details) {
            final left = details.delta.dx < 0;
            if (details.delta.dx.abs() > 1 && left != _left) {
              setState(() => _left = left);
            }
          },
          child: SizedBox(
            width: widget.size.width,
            height: widget.size.height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Container(
                  clipBehavior: Clip.antiAlias,
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: const Color(0x99FFFFFF),
                      width: 1.5,
                    ),
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: lk.VideoTrackRenderer(
                    widget.track,
                    fit: lk.VideoViewFit.cover,
                  ),
                ),
                // Поворот камеры живёт на самом окошке: в нижнем ряду
                // остаются только четыре кнопки, и «Завершить» стоит
                // отдельно от остальных.
                Align(
                  alignment: Alignment.bottomRight,
                  child: Semantics(
                    button: true,
                    label: 'Сменить камеру',
                    excludeSemantics: true,
                    onTap: widget.onFlip,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onFlip,
                      child: const SizedBox.square(
                        dimension: 48,
                        child: Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Color(0x99000000),
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(7),
                              child: Icon(
                                Ic.flip,
                                size: 20,
                                color: Colors.white,
                              ),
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
  );
}

/// Короткая строка под именем: чей микрофон выключен и что случилось.
class _Hint extends StatelessWidget {
  final String text;

  /// Что можно сделать прямо сейчас, одной кнопкой.
  final String? action;
  final VoidCallback? onAction;

  /// Экран низкий: кнопка встаёт сбоку от текста, а не под ним, и подсказка
  /// занимает всю ширину.
  final bool beside;

  /// Разговор сломан, а не просто идёт хуже: это должно бросаться в глаза.
  final bool warn;
  const _Hint(
    this.text, {
    this.action,
    this.onAction,
    this.beside = false,
    this.warn = false,
  });

  @override
  Widget build(BuildContext context) {
    final words = Text(
      text,
      textAlign: beside || warn ? TextAlign.start : TextAlign.center,
      style: TextStyle(
        fontSize: 15,
        fontWeight: warn ? FontWeight.w600 : FontWeight.w400,
        color: warn ? const Color(0xFF0B1130) : null,
      ),
    );
    final button = action == null
        ? null
        : FilledButton(
            onPressed: onAction,
            style: FilledButton.styleFrom(
              minimumSize: const Size(44, 48),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              // На персиковой плашке кнопка тёмная, иначе её не видно.
              backgroundColor: warn
                  ? const Color(0xFF0B1130)
                  : const Color(0xFFFFC9A8),
              foregroundColor: warn ? Colors.white : const Color(0xFF0B1130),
              shape: const StadiumBorder(),
            ),
            child: Text(
              action!,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          );
    final row = warn || (beside && button != null);
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: EdgeInsets.fromLTRB(beside ? 12 : 24, 12, beside ? 12 : 24, 0),
        padding: EdgeInsets.fromLTRB(
          14,
          7,
          row && button != null ? 7 : 14,
          button == null || row ? 7 : 10,
        ),
        decoration: BoxDecoration(
          color: warn ? const Color(0xFFFFC9A8) : const Color(0xB30B1130),
          borderRadius: BorderRadius.circular(18),
        ),
        child: row
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (warn) ...[
                    const Icon(Ic.silent, size: 22, color: Color(0xFF0B1130)),
                    const SizedBox(width: 8),
                  ],
                  Flexible(child: words),
                  if (button != null) ...[const SizedBox(width: 8), button],
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  words,
                  if (button != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: button,
                    ),
                ],
              ),
      ),
    );
  }
}

class _Answers extends StatelessWidget {
  final bool video;
  final List<Widget> buttons;
  const _Answers(this.video, this.buttons);

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (video)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: () => Calls.instance.accept(camera: false),
            child: const Text('Ответить без камеры'),
          ),
        ),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: buttons),
    ],
  );
}

lk.VideoTrack? _videoOf(lk.Participant participant) {
  for (final publication in participant.videoTrackPublications) {
    final track = publication.track;
    if (track is lk.VideoTrack && !publication.muted) return track;
  }
  return null;
}

class _Status extends StatefulWidget {
  final ActiveCall call;
  final TextStyle? style;

  /// В полоске над чатом рядом ещё имя и «Вернуться».
  final bool short;
  const _Status(this.call, {this.style, this.short = false});

  @override
  State<_Status> createState() => _StatusState();
}

class _StatusState extends State<_Status> {
  late final Timer _tick = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final call = widget.call;
    final since = call.talkingSince;
    final status = switch (call.phase) {
      CallPhase.incoming =>
        !call.group
            ? (call.video ? 'Видеозвонок' : 'Звонит вам')
            : call.hall != null
            ? (call.video ? 'Групповой видеозвонок' : 'Групповой звонок')
            : 'Звонит ${call.callerName}',
      CallPhase.connecting when widget.short => 'Ждём',
      CallPhase.connecting => 'Соединяемся',
      CallPhase.ringing when widget.short => 'Ждём',
      CallPhase.ringing =>
        call.answered ? 'Отвечает. Соединяемся' : 'Ждём ответа',
      CallPhase.reconnecting when widget.short => 'Нет связи',
      CallPhase.reconnecting =>
        call.moving
            ? 'Ждём собеседника'
            : !Calls.instance.partnerGone
            ? 'Восстанавливаем связь'
            : !call.group
            ? 'Собеседник отключился. Ждём'
            : 'Все вышли. Ждём',
      // Прежний разговор уже молчит, новый ещё не начался.
      CallPhase.talking when Calls.instance.moving =>
        widget.short ? 'Ждём' : 'Переходим в общий разговор',
      CallPhase.talking =>
        since == null
            ? ''
            : duration(DateTime.now().difference(since).inSeconds),
    };
    return Semantics(
      // Ответили, соединяемся, связь пропала: это надо услышать. Секунды нет.
      liveRegion: call.phase != CallPhase.talking || Calls.instance.moving,
      child: Text(
        status,
        style: (widget.style ?? const TextStyle()).copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Звонок всегда зашифрован на телефонах: ключ знают только собеседники.
class _Sealed extends StatelessWidget {
  const _Sealed();

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(60, 12, 60, 0),
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
    decoration: const ShapeDecoration(
      shape: StadiumBorder(),
      color: Color(0x26FFFFFF),
    ),
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Ic.lock, size: 15, color: Colors.white),
        SizedBox(width: 6),
        Flexible(
          child: Text(
            'Звонок зашифрован',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    ),
  );
}

class _Title extends StatelessWidget {
  final ActiveCall call;

  /// На низком экране имя в одну строку: место нужно подсказке и кнопкам.
  final bool small;

  /// Имя стоит у верхнего края, а не под портретом.
  final bool atTop;
  const _Title(this.call, {this.small = false, this.atTop = false});

  @override
  Widget build(BuildContext context) {
    const shadow = [Shadow(blurRadius: 12, color: Colors.black54)];
    // Над сеткой лиц места ровно на одну строку имени.
    final tight = small || call.group && call.phase != CallPhase.incoming;
    return Padding(
      // Наверху по бокам стоят кнопки: длинное имя не должно на них ложиться.
      padding: EdgeInsets.symmetric(horizontal: atTop ? 60 : 24),
      child: Column(
        children: [
          Text(
            Calls.instance.heading(call),
            textAlign: TextAlign.center,
            maxLines: atTop && tight ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: nameHeadline(Calls.instance.heading(call)).copyWith(
              fontSize: small ? 20 : (tight ? 22 : 26),
              shadows: shadow,
            ),
          ),
          const SizedBox(height: 6),
          _Status(
            call,
            style: const TextStyle(
              fontSize: 17,
              color: Colors.white,
              fontWeight: FontWeight.w500,
              shadows: shadow,
            ),
          ),
        ],
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  final List<lk.Participant> people;

  /// Личные чаты тех, у кого ещё звонит телефон.
  final List<Room> waiting;
  final lk.VideoTrack? me;
  const _Grid(this.people, {this.waiting = const [], this.me});

  @override
  Widget build(BuildContext context) {
    final alone = people.length + waiting.length == 1 && me == null;
    // В группе и один собеседник подписан: видно, кто это.
    final single = alone && !(Calls.instance.current?.group ?? false);
    // Вошедший, но ещё не назвавшийся уже стоит в сетке как тот, кого звали.
    var unnamed = waiting.length;
    final tiles = [
      for (final p in people)
        if (Calls.instance.idOf(p) != null ||
            _videoOf(p) != null ||
            unnamed-- <= 0)
          _Tile(p, single: single),
      for (final room in waiting) _Waiting(room),
      if (me case final track?) _Mine(track),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth > box.maxHeight;
        final columns = switch (tiles.length) {
          1 => 1,
          2 => wide ? 2 : 1,
          <= 6 => wide ? 3 : 2,
          _ => wide ? 4 : 3,
        };
        final rows = (tiles.length / columns).ceil();
        return Column(
          children: [
            for (var r = 0; r < rows; r++)
              Expanded(
                child: Row(
                  children: [
                    for (final tile in tiles.skip(r * columns).take(columns))
                      Expanded(child: tile),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Плитка того, кого зовём: видно, что телефон у него ещё звонит.
class _Waiting extends StatelessWidget {
  final Room room;
  const _Waiting(this.room);

  @override
  Widget build(BuildContext context) {
    final rings = Calls.instance.current?.pending.contains(room.id) ?? false;
    return Container(
      margin: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0x1FFFFFFF),
        borderRadius: BorderRadius.circular(24),
      ),
      // Лицо и подпись там же, где у ответившего: плитка не прыгает.
      child: Stack(
        fit: StackFit.expand,
        children: [
          LayoutBuilder(
            builder: (context, box) => Padding(
              padding: EdgeInsets.only(bottom: box.maxHeight < 190 ? 36 : 0),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0x80FFFFFF),
                      width: 2,
                    ),
                  ),
                  child: Avatar(
                    id: room.peer ?? room.id,
                    name: roomTitle(room),
                    photo: roomPhoto(room),
                    size: (box.maxHeight * .46).clamp(36.0, 104.0) - 12,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: 11,
            // Имя отдельной строкой: на узкой плитке его съедала приставка.
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  roomTitle(room),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  rings ? 'Зовём' : 'Отвечает',
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.2,
                    color: Color(0xCCFFFFFF),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Своё видео в общей сетке группового звонка.
class _Mine extends StatelessWidget {
  final lk.VideoTrack track;
  const _Mine(this.track);

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.all(4),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(24)),
    child: Stack(
      fit: StackFit.expand,
      children: [
        lk.VideoTrackRenderer(track, fit: lk.VideoViewFit.cover),
        const Positioned(
          left: 14,
          bottom: 11,
          child: Text(
            'Вы',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              shadows: [Shadow(blurRadius: 8, color: Colors.black)],
            ),
          ),
        ),
        Positioned(
          right: 2,
          bottom: 0,
          child: _Corner(
            label: 'Сменить камеру',
            onTap: Calls.instance.flipCamera,
            icon: const Icon(
              Ic.flip,
              size: 22,
              color: Colors.white,
              shadows: [Shadow(blurRadius: 8)],
            ),
          ),
        ),
      ],
    ),
  );
}

class _Tile extends StatelessWidget {
  final lk.Participant person;
  final bool single;
  const _Tile(this.person, {required this.single});

  @override
  Widget build(BuildContext context) {
    final video = _videoOf(person);
    final name = Calls.instance.nameOf(person);
    final round = BorderRadius.circular(single ? 0 : 24);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      margin: EdgeInsets.all(single ? 0 : 4),
      clipBehavior: single ? Clip.none : Clip.antiAlias,
      decoration: BoxDecoration(
        color: single ? null : const Color(0x1FFFFFFF),
        borderRadius: round,
      ),
      // Рамка поверх картинки: говорящего видно и на видео.
      foregroundDecoration: BoxDecoration(
        borderRadius: round,
        border: Border.all(
          color: person.isSpeaking && !single ? mint : const Color(0x00000000),
          width: 3,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (video != null)
            lk.VideoTrackRenderer(
              video,
              fit: lk.VideoViewFit.cover,
              // Пока нет первого кадра, видно лицо, а не пустой экран.
              placeholderBuilder: (_) => _face(name),
            )
          else
            _face(name),
          if (!single)
            Positioned(
              left: 14,
              bottom: 11,
              right: 14,
              child: Row(
                children: [
                  if (person.hasAudio && person.isMuted)
                    const Padding(
                      padding: EdgeInsets.only(right: 4),
                      child: Icon(
                        Ic.micOff,
                        size: 18,
                        color: Colors.white,
                        semanticLabel: 'Микрофон выключен',
                      ),
                    ),
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        shadows: [Shadow(blurRadius: 8, color: Colors.black)],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Лицо вместо видео. На маленькой плитке оно меньше и стоит выше имени.
  Widget _face(String name) => LayoutBuilder(
    builder: (context, box) {
      final size = (box.maxHeight * (single ? .5 : .46)).clamp(36.0, 104.0);
      return Padding(
        padding: EdgeInsets.only(
          bottom: !single && box.maxHeight < 170 ? 22 : 0,
        ),
        child: Center(
          // Буква из слова «Подключается» выдавала бы его за чьё-то имя.
          child: Calls.instance.idOf(person) == null
              ? CircleAvatar(
                  radius: size / 2,
                  backgroundColor: const Color(0x33FFFFFF),
                  child: Icon(
                    Ic.people,
                    size: size * .5,
                    color: const Color(0xCCFFFFFF),
                  ),
                )
              : Avatar(
                  id: Calls.instance.idOf(person),
                  name: name,
                  photo: Calls.instance.photoOf(person),
                  size: size,
                ),
        ),
      );
    },
  );
}

class _Round extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? color;
  final bool active;
  final bool big;

  /// Главная кнопка ряда: крупнее соседей, чтобы палец не путал её
  /// с микрофоном.
  final bool wide;
  final VoidCallback onTap;
  const _Round({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.active = false,
    this.big = false,
    this.wide = false,
  });

  @override
  Widget build(BuildContext context) {
    final size = big ? 76.0 : 64.0;
    // Телефон у уха или взгляд на лице: нажатие надо почувствовать.
    void press() {
      unawaited(color == null ? Touch.click() : Touch.medium());
      onTap();
    }

    return Semantics(
      button: true,
      toggled: color == null ? active : null,
      label: label,
      excludeSemantics: true,
      onTap: press,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<Color?>(
            tween: ColorTween(
              end: color ?? (active ? Colors.white : const Color(0x33FFFFFF)),
            ),
            duration: const Duration(milliseconds: 160),
            builder: (context, fill, face) => Material(
              color: fill,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: face,
            ),
            child: InkWell(
              onTap: press,
              child: SizedBox.square(
                dimension: size,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 140),
                  transitionBuilder: (child, turn) => ScaleTransition(
                    scale: Tween(begin: .7, end: 1.0).animate(turn),
                    child: FadeTransition(opacity: turn, child: child),
                  ),
                  child: Icon(
                    icon,
                    key: ValueKey((icon, active)),
                    size: big ? 32 : (wide ? 32 : 28),
                    color: color == null && active ? callNight : Colors.white,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                // Подпись растёт вместе с крупным шрифтом, насколько
                // пускает ширина кнопки.
                textScaler: MediaQuery.textScalerOf(context)
                    .clamp(maxScaleFactor: 1.4),
                style: const TextStyle(
                  fontSize: 13,
                  shadows: [Shadow(blurRadius: 8, color: Colors.black)],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Dock extends StatelessWidget {
  final Widget child;

  /// Поверх видео кнопкам нужна тёмная подложка, на своём фоне нет.
  final bool over;
  const _Dock({required this.child, required this.over});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: over ? const Color(0x8C0B1130) : null,
        borderRadius: BorderRadius.circular(32),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 12),
        child: child,
      ),
    ),
  );
}

class _Night extends StatelessWidget {
  const _Night();

  @override
  Widget build(BuildContext context) => const Image(
    image: AssetImage('assets/walls/silk_dark.webp'),
    fit: BoxFit.cover,
    excludeFromSemantics: true,
    gaplessPlayback: true,
  );
}

/// Круги расходятся, пока ждём ответа.
class _Pulse extends StatefulWidget {
  final bool on;
  final Widget child;
  const _Pulse({required this.on, required this.child});

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  void _sync() {
    if (widget.on && !MediaQuery.disableAnimationsOf(context)) {
      if (!_wave.isAnimating) unawaited(_wave.repeat());
    } else {
      _wave
        ..stop()
        ..value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Pulse old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _PulsePainter(_wave),
    child: Padding(padding: const EdgeInsets.all(44), child: widget.child),
  );
}

class _PulsePainter extends CustomPainter {
  final Animation<double> wave;
  _PulsePainter(this.wave) : super(repaint: wave);

  @override
  void paint(Canvas canvas, Size size) {
    final inner = size.width / 2 - 44;
    // Два тихих кольца видны всегда, волна идёт поверх них.
    for (final ring in const [22.0, 44.0]) {
      canvas.drawCircle(
        size.center(Offset.zero),
        inner + ring,
        Paint()..color = Colors.white.withValues(alpha: .07),
      );
    }
    if (wave.value == 0) return;
    for (final shift in const [0.0, .5]) {
      final t = (wave.value + shift) % 1;
      canvas.drawCircle(
        size.center(Offset.zero),
        inner + 44 * t,
        Paint()..color = Colors.white.withValues(alpha: .16 * (1 - t)),
      );
    }
  }

  @override
  bool shouldRepaint(_PulsePainter old) => old.wave != wave;
}
