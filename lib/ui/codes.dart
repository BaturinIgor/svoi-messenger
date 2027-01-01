import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr/qr.dart';

import '../codes.dart';
import '../session.dart';
import 'chat.dart';
import 'icons.dart';
import 'theme.dart';
import 'welcome.dart';
import 'widgets.dart';

/// Сам код. Поле вокруг всегда белое, и в тёмной теме тоже: иначе часть
/// камер его не видит.
class QrView extends StatelessWidget {
  final String text;
  final String label;
  const QrView(this.text, {super.key, required this.label});

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: label,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: AspectRatio(
          aspectRatio: 1,
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(28),
            ),
            child: CustomPaint(
              painter: _QrPainter(
                QrImage(
                  QrCode(
                    payload: QrPayload.fromString(text),
                    errorCorrectLevel: QrErrorCorrectLevel.medium,
                  ),
                ),
                text,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _QrPainter extends CustomPainter {
  final QrImage image;
  final String text;
  _QrPainter(this.image, this.text);

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final cell = size.width / count;
    final squares = Path();
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (!image.isDark(row, col)) continue;
        // Клетки чуть заходят друг на друга: иначе между ними видны щели.
        squares.addRect(
          Rect.fromLTWH(col * cell, row * cell, cell + .4, cell + .4),
        );
      }
    }
    canvas.drawPath(squares, Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.text != text;
}

/// Открывает камеру и ждёт код, который подходит. [accept] возвращает null,
/// если всё хорошо, или слова о том, что не так.
Future<SvoiCode?> scanCode(
  BuildContext context, {
  required String hint,
  required String? Function(SvoiCode code) accept,
}) => Navigator.of(context)
    .push(MaterialPageRoute<SvoiCode>(builder: (_) => _ScanPage(hint, accept)));

class _ScanPage extends StatefulWidget {
  final String hint;
  final String? Function(SvoiCode code) accept;
  const _ScanPage(this.hint, this.accept);

  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> {
  final MobileScannerController? _camera = kIsWeb
      ? null
      : MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  final _typed = TextEditingController();
  String? _problem;
  bool _done = false;

  @override
  void dispose() {
    unawaited(_camera?.dispose());
    _typed.dispose();
    super.dispose();
  }

  void _take(String? raw) {
    if (raw == null || raw.isEmpty || _done || !mounted) return;
    final code = SvoiCode.parse(raw);
    final problem = code == null
        ? 'Это код не из «Своих».'
        : widget.accept(code);
    if (problem != null) {
      if (problem != _problem) setState(() => _problem = problem);
      return;
    }
    _done = true;
    unawaited(HapticFeedback.mediumImpact());
    Navigator.pop(context, code);
  }

  @override
  Widget build(BuildContext context) => FormPage(
    appBar: AppBar(title: const BarTitle('Наведите камеру')),
    children: [
      Text(widget.hint, style: const TextStyle(fontSize: 16, height: 1.45)),
      const SizedBox(height: 20),
      if (_camera case final camera?)
        ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: AspectRatio(
            aspectRatio: .86,
            child: MobileScanner(
              controller: camera,
              onDetect: (found) {
                for (final code in found.barcodes) {
                  _take(code.rawValue);
                }
              },
              errorBuilder: (context, error) => ColoredBox(
                color: ink,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      error.errorCode == MobileScannerErrorCode.permissionDenied
                          ? 'Нет доступа к камере. Разрешите её для «Своих» в '
                                'настройках телефона и откройте этот экран '
                                'снова.'
                          : 'Камера не открылась. Закройте другие приложения '
                                'с камерой и попробуйте ещё раз.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.4,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        )
      else
        // В браузере камеры нет, код вставляют текстом.
        TextField(
          controller: _typed,
          decoration: const InputDecoration(labelText: 'Текст кода'),
          onSubmitted: _take,
        ),
      ErrorText(_problem),
    ],
  );
}

/// Открывает чат с человеком из визитки.
Future<void> scanPerson(BuildContext context) async {
  final me = Session.instance.client.userID!;
  final code = await scanCode(
    context,
    hint: 'У родного код в «Настройках»: «Мой QR-код».',
    accept: (code) => switch (code) {
      PersonCode(:final server, :final login) =>
        server != UserId(me).domain
            ? 'Этот человек на другом сервере. Написать ему отсюда нельзя.'
            : login == UserId(me).localpart
            ? 'Это ваш собственный код.'
            : null,
      EntryCode() =>
        'Это код для входа. Наведите на него новый телефон, с первого экрана '
            '«Своих».',
      InviteCode() =>
        'Это приглашение для нового человека. У вас аккаунт уже есть.',
    },
  );
  if (code is! PersonCode || !context.mounted) return;
  await writeTo(context, '@${code.login}:${code.server}');
}

/// Личный чат с человеком: прежний или новый.
Future<void> writeTo(BuildContext context, String id) async {
  try {
    final room = await Session.instance.openDirectChat(id);
    if (context.mounted) openChat(context, room);
  } catch (e) {
    Logs().w('Чат не создан', e);
    if (context.mounted) {
      showMessage(context, 'Не получилось открыть чат. Проверьте интернет.');
    }
  }
}

class MyCodePage extends StatelessWidget {
  const MyCodePage({super.key});

  @override
  Widget build(BuildContext context) {
    final me = UserId(Session.instance.client.userID!);
    return FormPage(
      appBar: AppBar(title: const BarTitle('Мой QR-код')),
      children: [
        QrView(
          PersonCode(me.domain ?? '', me.localpart).text,
          label: 'QR-код: написать мне',
        ),
        const SizedBox(height: 18),
        Text(
          '@${me.localpart}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 10),
        const Text(
          'Родной нажимает «Кому написать», потом «Сканировать QR-код», и у '
          'вас открывается чат.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 16, height: 1.45),
        ),
        const SizedBox(height: 22),
        FilledButton.icon(
          onPressed: () => scanPerson(context),
          icon: const Icon(Ic.scan),
          label: const Text('Сканировать чужой код'),
        ),
      ],
    );
  }
}

/// Приглашение для того, кто рядом: наводит камеру вместо копирования.
class InviteCodePage extends StatelessWidget {
  final IssuedInvite invite;
  final String? name;
  const InviteCodePage(this.invite, {super.key, this.name});

  @override
  Widget build(BuildContext context) => FormPage(
    appBar: AppBar(title: BarTitle(name ?? 'Приглашение')),
    children: [
      QrView(invite.text, label: 'QR-код приглашения'),
      const SizedBox(height: 18),
      const Text(
        'На новом телефоне откройте «Свои», нажмите «Сканировать QR-код» и '
        'наведите камеру. Код подходит одному человеку.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 16, height: 1.45),
      ),
    ],
  );
}

/// Прежний телефон показывает код, новый входит по нему сам.
class OfferEntryPage extends StatefulWidget {
  const OfferEntryPage({super.key});

  @override
  State<OfferEntryPage> createState() => _OfferEntryPageState();
}

class _OfferEntryPageState extends State<OfferEntryPage> {
  static const _life = 115;

  final _password = TextEditingController();
  EntryCode? _code;
  int _left = 0;
  bool _busy = false;
  bool _taken = false;
  String? _error;
  Timer? _clock;
  StreamSubscription<void>? _watch;

  @override
  void dispose() {
    _clock?.cancel();
    unawaited(_watch?.cancel());
    if (_code != null && !_taken) unawaited(Session.instance.closeEntry());
    _password.dispose();
    super.dispose();
  }

  Future<void> _show() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _watch?.cancel();
      _watch = null;
      final code = await Session.instance.offerEntry(_password.text);
      if (!mounted) return unawaited(Session.instance.closeEntry());
      _watch = Session.instance.entryTaken.listen((_) => _finish());
      _clock?.cancel();
      _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
      setState(() {
        _busy = false;
        _code = code;
        _left = _life;
      });
    } on UserError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  void _tick() {
    if (_left > 1) return setState(() => _left--);
    _clock?.cancel();
    unawaited(_watch?.cancel());
    _watch = null;
    unawaited(Session.instance.closeEntry());
    setState(() => _left = 0);
  }

  void _finish() {
    if (_taken || !mounted) return;
    _clock?.cancel();
    setState(() => _taken = true);
  }

  @override
  Widget build(BuildContext context) => FormPage(
    appBar: AppBar(title: const BarTitle('Вход на новом телефоне')),
    children: _taken
        ? [
            const SizedBox(height: 24),
            Icon(
              Ic.verified,
              size: 72,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            const Text(
              'Готово. Новый телефон вошёл в ваш аккаунт, переписка появится '
              'на нём сама.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, height: 1.4),
            ),
            const SizedBox(height: 10),
            const Text(
              'Если входили не вы, отключите чужой телефон в разделе «Мои '
              'телефоны» и смените пароль.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, height: 1.45),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Хорошо'),
            ),
          ]
        : _code == null
        ? [
            const Text(
              'Здесь появится код. Новый телефон наведёт на него камеру и '
              'войдёт сам, вместе с перепиской. Сначала введите свой пароль.',
              style: TextStyle(fontSize: 16, height: 1.45),
            ),
            const SizedBox(height: 20),
            PasswordField(controller: _password, onSubmitted: _show),
            ErrorText(_error),
            BusyButton(label: 'Показать код', busy: _busy, onPressed: _show),
          ]
        : [
            const Text(
              'На новом телефоне откройте «Свои» и нажмите «Сканировать '
              'QR-код».',
              style: TextStyle(fontSize: 16, height: 1.45),
            ),
            const SizedBox(height: 20),
            if (_left > 0) ...[
              QrView(_code!.text, label: 'QR-код для входа'),
              const SizedBox(height: 14),
              Text(
                'Действует ещё ${_left ~/ 60}:'
                '${(_left % 60).toString().padLeft(2, '0')}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Никому не пересылайте снимок этого кода: по нему входят в ваш '
                'аккаунт.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, height: 1.4),
              ),
            ] else ...[
              const Text(
                'Код больше не действует.',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              ErrorText(_error),
              BusyButton(
                label: 'Показать новый код',
                busy: _busy,
                onPressed: _show,
              ),
            ],
          ],
  );
}

/// Первый экран: один сканер и для входа, и для приглашения.
Future<void> scanToEnter(BuildContext context) async {
  final code = await scanCode(
    context,
    hint:
        'Подойдёт код с вашего прежнего телефона («Настройки», «Мои '
        'телефоны», «Войти на новом телефоне») или приглашение от родных.',
    accept: (code) => code is PersonCode
        ? 'Это код, чтобы написать человеку. Для входа нужен другой: '
              '«Войти на новом телефоне».'
        : null,
  );
  if (code == null || !context.mounted) return;
  unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => switch (code) {
          InviteCode(:final invite) => RegisterPage(invite: invite),
          EntryCode() => _EntryPage(code),
          PersonCode() => const LoginPage(),
        },
      ),
    ),
  );
}

class _EntryPage extends StatefulWidget {
  final EntryCode code;
  const _EntryPage(this.code);

  @override
  State<_EntryPage> createState() => _EntryPageState();
}

class _EntryPageState extends State<_EntryPage> {
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_enter());
  }

  Future<void> _enter() async {
    final navigator = Navigator.of(context);
    try {
      await Session.instance.enterByCode(widget.code);
      navigator.popUntil((route) => route.isFirst);
    } catch (e) {
      Logs().w('Вход по коду не удался', e);
      if (!mounted) return;
      setState(
        () => _error = e is UserError
            ? e.message
            : 'Не получилось. Проверьте интернет.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _error != null,
    child: FormPage(
      appBar: AppBar(
        automaticallyImplyLeading: _error != null,
        title: const BarTitle('Вход'),
      ),
      children: [
        if (_error == null) ...[
          const SizedBox(height: 60),
          const Center(child: CircularProgressIndicator()),
          const SizedBox(height: 24),
          const Text(
            'Входим в ваш аккаунт. Это займёт до минуты.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 17, height: 1.4),
          ),
        ] else ...[
          ErrorText(_error),
          FilledButton(
            onPressed: () {
              final navigator = Navigator.of(context)..pop();
              unawaited(scanToEnter(navigator.context));
            },
            child: const Text('Сканировать ещё раз'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => Navigator.of(context).pushReplacement(
              MaterialPageRoute<void>(builder: (_) => const LoginPage()),
            ),
            child: const Text('Войти с паролем'),
          ),
        ],
      ],
    ),
  );
}

/// Контакт в пузыре: имя, логин и кнопка, которая открывает чат.
class ContactTile extends StatelessWidget {
  final String id;
  final String name;
  final Color text;
  const ContactTile(this.id, this.name, {super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final mine = id == Session.instance.client.userID;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(id: id, name: name, size: 44),
            const SizedBox(width: 11),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: text,
                    ),
                  ),
                  Text(
                    '@${UserId(id).localpart}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      color: text.withValues(alpha: .78),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (!mine) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: text,
              side: BorderSide(color: text.withValues(alpha: .4)),
              minimumSize: const Size(200, 44),
            ),
            onPressed: () => unawaited(writeTo(context, id)),
            child: const Text('Написать'),
          ),
        ],
      ],
    );
  }
}
