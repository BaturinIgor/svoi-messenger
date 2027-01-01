import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../home.dart';
import '../media.dart';
import '../session.dart';
import 'codes.dart';
import 'scene.dart';
import 'theme.dart';
import 'widgets.dart';
import 'icons.dart';

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
    value: SystemUiOverlayStyle.light,
    child: Scaffold(
      backgroundColor: ink,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const HomesScene(),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                // При крупном шрифте на маленьком экране страница прокручивается.
                child: CustomScrollView(
                  slivers: [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 40, 24, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ListenableBuilder(
                              listenable: Session.instance,
                              builder: (context, _) =>
                                  Session.instance.kicked &&
                                      !Session.instance.kickedNoteHidden
                                  ? const _Kicked()
                                  : const SizedBox.shrink(),
                            ),
                            const Text(
                              'Свои',
                              textScaler: TextScaler.noScaling,
                              style: TextStyle(
                                fontFamily: displayFont,
                                fontSize: 60,
                                height: 1,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -2.4,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              'Сообщения и звонки только для вашей семьи. '
                              'Прочитать и услышать их можете только вы.',
                              textScaler: MediaQuery.textScalerOf(context)
                                  .clamp(maxScaleFactor: 1.2),
                              style: const TextStyle(
                                fontSize: 18,
                                height: 1.4,
                                color: Color(0xF2FFFFFF),
                              ),
                            ),
                            const SizedBox(height: 24),
                            const Spacer(),
                            // У отключённого телефона аккаунт уже есть: ему
                            // нужен вход, а не приглашение.
                            ListenableBuilder(
                              listenable: Session.instance,
                              builder: (context, _) {
                                final back = Session.instance.kicked;
                                final invite = (
                                  'У меня есть приглашение',
                                  const RegisterPage() as Widget,
                                );
                                final login = (
                                  'Войти в свой аккаунт',
                                  const LoginPage() as Widget,
                                );
                                final main = back ? login : invite;
                                final other = back ? invite : login;
                                return Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    FilledButton(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: peach,
                                        foregroundColor: ink,
                                      ),
                                      onPressed: () => _open(context, main.$2),
                                      child: Text(
                                        main.$1,
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: Colors.white,
                                      ),
                                      onPressed: () => _open(context, other.$2),
                                      child: Text(
                                        other.$1,
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                    TextButton.icon(
                                      style: TextButton.styleFrom(
                                        foregroundColor: Colors.white,
                                      ),
                                      onPressed: () => scanToEnter(context),
                                      icon: const Icon(Ic.qr, size: 22),
                                      label: const Text('Сканировать QR-код'),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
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
  );

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
}

const _latin = {
  'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'е': 'e', 'ё': 'e', //
  'ж': 'zh', 'з': 'z', 'и': 'i', 'й': 'i', 'к': 'k', 'л': 'l', 'м': 'm',
  'н': 'n', 'о': 'o', 'п': 'p', 'р': 'r', 'с': 's', 'т': 't', 'у': 'u',
  'ф': 'f', 'х': 'h', 'ц': 'c', 'ч': 'ch', 'ш': 'sh', 'щ': 'sch', 'ъ': '',
  'ы': 'y', 'ь': '', 'э': 'e', 'ю': 'yu', 'я': 'ya', 'ә': 'a', 'ғ': 'g',
  'қ': 'k', 'ң': 'n', 'ө': 'o', 'ұ': 'u', 'ү': 'u', 'һ': 'h', 'і': 'i',
  ' ': '.',
};

/// Логин из имени: «Тётя Гүлнар» → «tetya.gulnar».
String loginFromName(String name) => name
    .trim()
    .toLowerCase()
    .split('')
    .map((c) => _latin[c] ?? c)
    .join()
    .replaceAll(RegExp(r'[^a-z0-9._-]'), '');

class RegisterPage extends StatefulWidget {
  /// Приглашение, прочитанное камерой.
  final Invite? invite;
  const RegisterPage({super.key, this.invite});

  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  final _invite = TextEditingController();
  final _name = TextEditingController();
  final _login = TextEditingController();
  final _password = TextEditingController();
  bool _loginEdited = false;

  @override
  void initState() {
    super.initState();
    if (widget.invite case final invite?) _fill(invite);
  }

  /// Логин пригласившего в конце нужен: с ним у новичка сразу есть чат.
  void _fill(Invite invite) =>
      _invite.text = [invite.server, invite.code, ?invite.from].join('/');
  bool _busy = false;
  String? _error;

  /// Ошибка вставки стоит у самого поля: внизу её под клавиатурой не видно.
  String? _pasteError;

  @override
  void dispose() {
    for (final field in [_invite, _name, _login, _password]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _paste() async {
    final copied = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final invite = Invite.parse(copied?.text ?? '');
    setState(() {
      _pasteError = invite == null
          ? 'Сначала скопируйте сообщение с приглашением.'
          : null;
      if (invite != null) _fill(invite);
    });
  }

  Future<void> _submit() async {
    final invite = Invite.parse(_invite.text);
    final login = _login.text.trim().toLowerCase();
    final problem = invite == null
        ? 'Это не похоже на приглашение. Скопируйте сообщение от родных '
              'целиком и нажмите «Вставить».'
        : _name.text.trim().isEmpty
        ? 'Напишите, как вас зовут.'
        : !RegExp(r'^[a-z0-9._-]{2,}$').hasMatch(login)
        ? 'Логин: минимум 2 знака, латинские буквы и цифры.'
        : _password.text.length < minPassword
        ? 'Пароль нужен не короче $minPassword знаков.'
        : null;
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      await Session.instance.register(
        invite: invite!,
        name: _name.text.trim(),
        login: login,
        password: _password.text,
      );
      TextInput.finishAutofillContext();
      navigator.popUntil((route) => route.isFirst);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is UserError
            ? e.message
            : 'Не получилось. Проверьте интернет.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => FormPage(
    appBar: AppBar(title: const BarTitle('Новый аккаунт')),
    children: [
      TextField(
        controller: _invite,
        autocorrect: false,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          labelText: 'Приглашение',
          helperText: 'Скопируйте сообщение от родных',
          helperMaxLines: 3,
          errorText: _pasteError,
          errorMaxLines: 3,
          suffixIcon: _pasteFits(context) ? _PasteInside(_paste) : null,
        ),
      ),
      if (!_pasteFits(context)) _PasteBelow(_paste),
      const SizedBox(height: 24),
      TextField(
        controller: _name,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.next,
        onChanged: (value) {
          if (!_loginEdited) _login.text = loginFromName(value);
        },
        decoration: const InputDecoration(labelText: 'Ваше имя'),
      ),
      const SizedBox(height: 24),
      TextField(
        controller: _login,
        autocorrect: false,
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.newUsername],
        onChanged: (_) => _loginEdited = true,
        decoration: const InputDecoration(
          labelText: 'Логин',
          helperText: 'Нужен, чтобы войти с другого телефона',
          helperMaxLines: 3,
        ),
      ),
      const SizedBox(height: 24),
      PasswordField(
        controller: _password,
        onSubmitted: _submit,
        help: 'Придумайте и запишите на бумаге. Не короче $minPassword знаков',
        fresh: true,
      ),
      ErrorText(_error),
      BusyButton(label: 'Создать аккаунт', busy: _busy, onPressed: _submit),
      const SizedBox(height: 8),
      // Сюда попадают и со второго телефона, а там приглашение не поможет.
      TextButton(
        onPressed: _busy
            ? null
            : () => Navigator.of(context).pushReplacement(
                MaterialPageRoute<void>(builder: (_) => const LoginPage()),
              ),
        child: const Text('Уже есть аккаунт? Войти'),
      ),
    ],
  );
}

/// Помещается ли «Вставить» внутри поля: при крупном шрифте от названия и
/// вставленного оставались бы обрывки.
bool _pasteFits(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= 360 &&
    MediaQuery.textScalerOf(context).scale(10) <= 13;

class _PasteInside extends StatelessWidget {
  final VoidCallback onTap;
  const _PasteInside(this.onTap);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: TextButton(onPressed: onTap, child: const Text('Вставить')),
  );
}

class _PasteBelow extends StatelessWidget {
  final VoidCallback onTap;
  const _PasteBelow(this.onTap);

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(onPressed: onTap, child: const Text('Вставить')),
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _server = TextEditingController();
  final _login = TextEditingController();
  final _password = TextEditingController();

  /// Адрес спрашиваем, только когда взять его неоткуда: человек помнит логин
  /// и пароль, а поле с адресом принимали за новое приглашение.
  bool _askServer = Home.server.isEmpty;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _server.text = Home.server;
    // Чей это телефон, известно и после выхода: человеку остаётся пароль.
    unawaited(_recall());
  }

  Future<void> _paste() async {
    final copied = await Clipboard.getData(Clipboard.kTextPlain);
    final text = copied?.text?.trim() ?? '';
    if (!mounted) return;
    if (!_take(text)) {
      setState(
        () => _error = 'В скопированном нет приглашения, заметки или адреса.',
      );
    }
  }

  /// Раскладывает вставленное по полям. Ключ из заметки в поле адреса не
  /// попадает: он понадобится на следующем экране.
  bool _take(String text) {
    final note = noteIn(text);
    final server =
        note?.server ?? Invite.parse(text)?.server ?? Home.hostIn(text);
    if (server == null) return false;
    _server.text = server;
    if (note?.login case final login?) _login.text = login;
    if (_error != null) setState(() => _error = null);
    return true;
  }

  Future<void> _recall() async {
    final owner = await Session.instance.lastOwner();
    if (owner == null || !mounted) return;
    final at = owner.indexOf(':');
    if (!owner.startsWith('@') || at < 2) return;
    setState(() {
      if (_server.text == Home.server) {
        _server.text = owner.substring(at + 1);
        _askServer = false;
      }
      if (_login.text.isEmpty) _login.text = owner.substring(1, at);
    });
  }

  @override
  void dispose() {
    for (final field in [_server, _login, _password]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    // Сюда часто вставляют приглашение или заметку целиком.
    if (noteIn(_server.text) != null) _take(_server.text);
    final server =
        Invite.parse(_server.text)?.server ??
        Home.hostIn(_server.text) ??
        _server.text.trim();
    if (server.isEmpty || _login.text.trim().isEmpty) {
      return setState(
        () => _error = server.isEmpty
            ? 'Впишите адрес сервера. Новое приглашение не нужно.'
            : 'Введите логин.',
      );
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      await Session.instance.login(
        server: server,
        login: _login.text.trim().toLowerCase(),
        password: _password.text,
      );
      TextInput.finishAutofillContext();
      navigator.popUntil((route) => route.isFirst);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is UserError
            ? e.message
            : 'Не получилось. Проверьте интернет.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => FormPage(
    appBar: AppBar(title: const BarTitle('Вход')),
    children: [
      if (_askServer) ...[
        const Text(
          'Новое приглашение не нужно. Понадобятся адрес сервера, логин и '
          'пароль.',
          style: TextStyle(fontSize: 16, height: 1.45),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _server,
          autocorrect: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: 'Адрес сервера',
            helperText:
                'Он на прежнем телефоне: «Настройки», под именем, после '
                'логина. Подойдёт и старое приглашение.',
            helperMaxLines: 4,
            suffixIcon: _pasteFits(context) ? _PasteInside(_paste) : null,
          ),
        ),
        if (!_pasteFits(context)) _PasteBelow(_paste),
      ] else
        const Text(
          'Введите логин и пароль, с которыми вы входили раньше. Приглашение '
          'не нужно.',
          style: TextStyle(fontSize: 16, height: 1.45),
        ),
      const SizedBox(height: 20),
      TextField(
        controller: _login,
        autocorrect: false,
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.username],
        decoration: const InputDecoration(
          labelText: 'Логин',
          helperText: 'На прежнем телефоне: «Настройки», под именем',
          helperMaxLines: 3,
        ),
      ),
      const SizedBox(height: 16),
      PasswordField(controller: _password, onSubmitted: _submit),
      ErrorText(_error),
      BusyButton(label: 'Войти', busy: _busy, onPressed: _submit),
      const SizedBox(height: 4),
      // Прежний телефон под рукой: вводить ничего не нужно.
      TextButton.icon(
        onPressed: _busy ? null : () => scanToEnter(context),
        icon: const Icon(Ic.qr, size: 22),
        label: const Text('Войти по QR-коду с прежнего телефона'),
      ),
      const SizedBox(height: 8),
      Text(
        'Забыли пароль? Новый даст тот, кто следит за сервером.',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 14,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      if (!_askServer)
        TextButton(
          onPressed: _busy ? null : () => setState(() => _askServer = true),
          child: const Text('Другой сервер'),
        ),
    ],
  );
}

const minPassword = 10;

class PasswordField extends StatefulWidget {
  final TextEditingController controller;
  final VoidCallback onSubmitted;
  final String label;
  final String? help;

  /// Новый пароль телефон предложит запомнить, прежний подставит.
  final bool fresh;
  const PasswordField({
    super.key,
    required this.controller,
    required this.onSubmitted,
    this.label = 'Пароль',
    this.help,
    this.fresh = false,
  });

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    obscureText: _hidden,
    autocorrect: false,
    enableSuggestions: false,
    autofillHints: [
      widget.fresh ? AutofillHints.newPassword : AutofillHints.password,
    ],
    onSubmitted: (_) => widget.onSubmitted(),
    decoration: InputDecoration(
      labelText: widget.label,
      helperText: widget.help,
      suffixIcon: IconButton(
        tooltip: _hidden ? 'Показать пароль' : 'Скрыть пароль',
        onPressed: () => setState(() => _hidden = !_hidden),
        icon: Icon(_hidden ? Ic.eye : Ic.eyeOff),
      ),
    ),
  );
}

/// Ключ, без которого на новом телефоне не прочитать старую переписку.
class RecoveryKeyCard extends StatelessWidget {
  final String recoveryKey;
  const RecoveryKeyCard(this.recoveryKey, {super.key});

  static List<String> _groups(String key) =>
      key.split(RegExp(r'\s+')).where((part) => part.isNotEmpty).toList();

  static String get _login => '@${Session.instance.client.userID?.localpart}';
  static String get _server => Session.instance.client.userID?.domain ?? '';

  /// На новом телефоне понадобятся все три строки сразу.
  String get _note =>
      'Свои\nАдрес сервера: $_server\nЛогин: $_login\n'
      'Ключ восстановления: $recoveryKey\nПароль записан отдельно';

  @override
  Widget build(BuildContext context) {
    // Крупный шрифт выбирают те, кому мелкое не разобрать, а ключ надо
    // переписать без ошибки: два столбца вместо трёх, и знаки крупнее.
    final big = MediaQuery.textScalerOf(context).scale(10) > 13;
    final columns = big ? 2 : 3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(22),
          ),
          // Ключ переписывают на бумагу: ровная сетка по четыре знака не даёт
          // сбиться со строки, а знаки одной ширины не путают «l» и «I».
          child: Semantics(
            label: 'Ключ восстановления',
            value: recoveryKey,
            child: ExcludeSemantics(
              child: Table(
                children: [
                  for (
                    var row = 0;
                    row < (_groups(recoveryKey).length / columns).ceil();
                    row++
                  )
                    TableRow(
                      children: [
                        for (var col = 0; col < columns; col++)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    // Номер показывает порядок: слева направо,
                                    // строка за строкой, а не по столбцам.
                                    if (row * columns + col <
                                        _groups(recoveryKey).length)
                                      TextSpan(
                                        text: '${row * columns + col + 1} ',
                                        style: TextStyle(
                                          fontSize: big ? 16 : 12,
                                          fontWeight: FontWeight.w500,
                                          letterSpacing: 0,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                      ),
                                    TextSpan(
                                      text:
                                          row * columns + col <
                                              _groups(recoveryKey).length
                                          ? _groups(recoveryKey)[row * columns +
                                                col]
                                          : '',
                                    ),
                                  ],
                                ),
                                textScaler: TextScaler.noScaling,
                                style: TextStyle(
                                  fontFamily: 'Menlo',
                                  fontFamilyFallback: const [
                                    'monospace',
                                    'Courier New',
                                  ],
                                  fontSize: big ? 28 : 21,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 1.5,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Переписывайте по номерам, строка за строкой. Большие и маленькие '
          'буквы различаются.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: () async {
            await Media.copySecret(recoveryKey);
            if (context.mounted) showMessage(context, 'Ключ скопирован');
          },
          icon: const Icon(Ic.copy),
          label: const Text('Скопировать'),
        ),
        if (!kIsWeb)
          TextButton.icon(
            onPressed: () =>
                unawaited(SharePlus.instance.share(ShareParams(text: _note))),
            icon: const Icon(Ic.share),
            label: const Text('Сохранить в заметки или файл'),
          ),
      ],
    );
  }
}

class ShowKeyPage extends StatefulWidget {
  const ShowKeyPage({super.key});

  @override
  State<ShowKeyPage> createState() => _ShowKeyPageState();
}

/// Ключ теряют чаще всего потому, что нажали «сохранён» не глядя. Поэтому
/// последние четыре знака надо ввести с того места, куда его записали.
class _ShowKeyPageState extends State<ShowKeyPage> {
  final _tail = TextEditingController();
  bool _checking = false;
  String? _error;

  String get _key => Session.instance.recoveryKey ?? '';

  @override
  void dispose() {
    _tail.dispose();
    super.dispose();
  }

  void _confirm() {
    // Большие и маленькие буквы в ключе различаются.
    String plain(String text) => text.replaceAll(RegExp(r'\s'), '');
    final typed = plain(_tail.text);
    if (typed.length != 4 || !plain(_key).endsWith(typed)) {
      setState(() => _error = 'Не совпало. Посмотрите конец своей записи');
      return;
    }
    unawaited(Session.instance.confirmKeySaved());
  }

  @override
  Widget build(BuildContext context) => FormPage(
    // Проверка начинается сверху, а не с места, докуда пролистали ключ.
    key: ValueKey(_checking),
    children: _checking
        ? [
            const Text('Проверим запись', style: headline),
            const SizedBox(height: 12),
            const Text(
              'Введите последние 4 знака ключа оттуда, куда вы его '
              'сохранили.',
              style: TextStyle(fontSize: 16, height: 1.45),
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _tail,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => _confirm(),
              decoration: InputDecoration(
                labelText: 'Последние 4 знака',
                errorText: _error,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _confirm, child: const Text('Готово')),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => setState(() {
                _checking = false;
                _error = null;
                _tail.clear();
              }),
              child: const Text('Показать ключ ещё раз'),
            ),
          ]
        : [
            const Text('Сохраните этот ключ', style: headline),
            const SizedBox(height: 16),
            RecoveryKeyCard(_key),
            const SizedBox(height: 8),
            const SizedBox(height: 8),
            const Text(
              'Без ключа на новом телефоне не прочитать старые сообщения: их '
              'не откроет никто, даже хозяин сервера. Запишите ключ на бумаге '
              'или сохраните в менеджере паролей.',
              style: TextStyle(fontSize: 16, height: 1.45),
            ),
            const SizedBox(height: 12),
            Text(
              'Рядом запишите адрес ${RecoveryKeyCard._server} и логин '
              '${RecoveryKeyCard._login}.',
              style: const TextStyle(fontSize: 16, height: 1.45),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => setState(() => _checking = true),
              child: const Text('Ключ сохранён'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () =>
                  unawaited(Session.instance.confirmKeySaved(later: true)),
              child: const Text('Сделаю позже'),
            ),
          ],
  );
}

class RestoreKeyPage extends StatefulWidget {
  const RestoreKeyPage({super.key});

  @override
  State<RestoreKeyPage> createState() => _RestoreKeyPageState();
}

class _RestoreKeyPageState extends State<RestoreKeyPage> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = e is UserError
            ? e.message
            : 'Не получилось. Выйдите из аккаунта и войдите снова.',
      );
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _startOver() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Начать без старых сообщений?'),
        content: const Text(
          'Прежняя переписка пропадёт навсегда, вернуть её будет нельзя. '
          'Родным придётся заново подтвердить, что это вы. '
          'Если прежний телефон под рукой, посмотрите ключ на нём.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Начать заново',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (sure == true) await _run(Session.instance.createKey);
  }

  @override
  Widget build(BuildContext context) => FormPage(
    children: [
      const Text('Введите свой ключ', style: headline),
      const SizedBox(height: 12),
      const Text(
        'Тот, что вы сохранили при регистрации. Он также есть на вашем '
        'прежнем телефоне: «Настройки», затем «Ключ восстановления».',
        style: TextStyle(fontSize: 16, height: 1.45),
      ),
      const SizedBox(height: 24),
      TextField(
        controller: _key,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.visiblePassword,
        minLines: 2,
        maxLines: 8,
        style: const TextStyle(
          fontSize: 17,
          height: 1.5,
          letterSpacing: .6,
          fontFeatures: steadyDigits,
        ),
        decoration: InputDecoration(labelText: 'Ключ восстановления'),
      ),
      // Ключу нужна вся ширина: его сверяют с бумагой по четвёркам.
      _PasteBelow(() async {
        final copied = await Clipboard.getData(Clipboard.kTextPlain);
        final key = copied?.text?.trim() ?? '';
        if (key.isNotEmpty) _key.text = key;
      }),
      ErrorText(_error),
      BusyButton(
        label: 'Продолжить',
        busy: _busy,
        onPressed: () => _run(() => Session.instance.restoreKey(_key.text)),
      ),
      const SizedBox(height: 8),
      TextButton(
        onPressed: _busy ? null : _startOver,
        child: const Text('Ключа нет'),
      ),
      TextButton(
        onPressed: _busy ? null : () => _run(() => leaveAccount(context)),
        child: const Text('Выйти из аккаунта'),
      ),
    ],
  );
}

/// Почему человек снова на экране входа, хотя сам не выходил.
class _Kicked extends StatelessWidget {
  const _Kicked();

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFC9A8),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Expanded(
            child: Text(
              'Этот телефон отключили от «Своих», поэтому переписка с него '
              'убрана. Войдите снова со своим паролем. Если приложение '
              'спросит ключ восстановления, введите его: тогда старые '
              'сообщения вернутся.',
              style: TextStyle(
                fontSize: 15,
                height: 1.35,
                color: Color(0xFF0B1130),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Скрыть',
            onPressed: Session.instance.forgetKicked,
            icon: const Icon(Ic.close, color: Color(0xFF0B1130)),
          ),
        ],
      ),
    ),
  );
}
