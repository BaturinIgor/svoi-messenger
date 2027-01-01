import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../lock.dart';
import '../prefs.dart';
import '../session.dart';
import '../trouble.dart';
import 'crop.dart';
import 'codes.dart';
import 'devices.dart';
import 'invites.dart';
import 'settings.dart';
import 'glass.dart';
import 'theme.dart';
import 'welcome.dart';
import 'widgets.dart';
import 'face.dart';
import 'icons.dart';
import 'news.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  Client get _client => Session.instance.client;
  late Future<Profile> _me = _client.fetchOwnProfile();

  /// Библиотека помнит профиль сутки, поэтому после правки спрашиваем сервер.
  void _reload() => setState(
    () => _me = _client.getProfileFromUserId(
      _client.userID!,
      maxCacheAge: Duration.zero,
    ),
  );

  Future<void> _changePhoto() async {
    try {
      final face = await pickFace(context);
      if (face == null) return;
      await _client.setAvatar(MatrixImageFile(bytes: face, name: 'avatar.jpg'));
      if (mounted) _reload();
    } catch (e) {
      Logs().w('Аватар не сохранился', e);
      if (mounted) showMessage(context, 'Фото не сохранилось');
    }
  }

  Future<void> _rename(String current) async {
    final field = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Ваше имя'),
        content: TextField(
          controller: field,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, field.text.trim()),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == current) return;
    try {
      await _client.setProfileField(_client.userID!, 'displayname', {
        'displayname': name,
      });
      if (mounted) _reload();
    } catch (_) {
      if (mounted) showMessage(context, 'Имя не сохранилось');
    }
  }

  Future<void> _showKey(String key) async {
    if (!await AppLock.instance.confirmIfEnabled(
      'Показать ключ',
      onProblem: (text) {
        if (mounted) showMessage(context, text);
      },
    )) {
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: RecoveryKeyCard(key),
        ),
      ),
    );
  }

  Future<void> _logout() async {
    final unsaved = await Session.instance.unsavedKey();
    if (!mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(
          unsaved == null ? 'Выйти из аккаунта?' : 'Сначала запишите ключ',
        ),
        content: Text(
          unsaved == null
              ? 'Чтобы вернуться и прочитать старые сообщения, понадобятся '
                    'логин, пароль и ключ восстановления. Проверьте, что они '
                    'сохранены.'
              : 'Вы ещё не сохранили ключ восстановления. После выхода он '
                    'сотрётся с телефона, и старые сообщения без него не '
                    'открыть. Нажмите «Показать ключ» и запишите его.',
        ),
        actions: [
          if (unsaved ?? Session.instance.recoveryKey case final key?)
            TextButton(
              onPressed: () {
                Navigator.pop(context, false);
                unawaited(_showKey(key));
              },
              child: const Text('Показать ключ'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              unsaved == null ? 'Выйти' : 'Ключ записан, выйти',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final navigator = Navigator.of(context);
    try {
      await leaveAccount(context);
    } catch (_) {
      if (mounted) showMessage(context, 'Сервер не ответил');
    }
    // При удачном выходе окно закрывается вместе со всеми экранами.
    if (!Session.instance.client.isLogged()) {
      navigator.popUntil((route) => route.isFirst);
    }
  }

  /// Касание лица: посмотреть фото, а если его нет, поставить.
  void _face(String name, Uri? photo) => photo == null
      ? unawaited(_changePhoto())
      : openFace(
          context,
          name: name,
          photo: photo,
          onChange: () => unawaited(_changePhoto()),
        );

  /// «Изм.»: фото и имя.
  void _edit(String name) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SheetBody(
      children: [
        ListTile(
          leading: const Icon(Ic.camera),
          title: const Text('Сменить фото'),
          onTap: () {
            Navigator.pop(sheet);
            unawaited(_changePhoto());
          },
        ),
        ListTile(
          leading: const Icon(Ic.edit),
          title: const Text('Сменить имя'),
          onTap: () {
            Navigator.pop(sheet);
            unawaited(_rename(name));
          },
        ),
        const SizedBox(height: 8),
      ],
    ),
  );

  void _open(Widget page) => unawaited(
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.transparent,
      // Раздел живёт вместе со списком чатов: права администратора и замок
      // могут прийти уже после того, как он построен.
      body: ListenableBuilder(
        listenable: Listenable.merge([
          Session.instance,
          AppLock.instance,
          Prefs.instance,
        ]),
        builder: (context, _) => FutureBuilder(
          future: _me,
          builder: (context, snapshot) {
            final key = Session.instance.recoveryKey;
            final prefs = Prefs.instance;
            final name = snapshot.data == null
                ? _client.userID!.localpart
                : Session.nameOf(snapshot.data!);
            return SafeArea(
              bottom: false,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 120),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: GlassWord('Изм.', onTap: () => _edit(name)),
                    ),
                  ),
                  Center(
                    child: Semantics(
                      button: true,
                      label: snapshot.data?.avatarUrl == null
                          ? 'Поставить фото'
                          : 'Открыть фото',
                      excludeSemantics: true,
                      onTap: () => _face(name, snapshot.data?.avatarUrl),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => _face(name, snapshot.data?.avatarUrl),
                        child: Avatar(
                          id: _client.userID,
                          name: name,
                          photo: snapshot.data?.avatarUrl,
                          size: 104,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      name,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: nameHeadline(name).copyWith(fontSize: 26),
                    ),
                  ),
                  const SizedBox(height: 3),
                  // Адрес сервера нужен для входа на втором телефоне.
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      '@${_client.userID!.localpart} · '
                      '${_client.homeserver?.host ?? ''}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.35,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  if (Session.instance.isAdmin)
                    Panel(
                      children: [
                        GroupRow(
                          icon: Ic.invite,
                          color: coral,
                          title: 'Пригласить родных',
                          trailing: const Icon(Ic.next),
                          onTap: () => _open(const InvitesPage()),
                        ),
                      ],
                    ),
                  Panel(
                    children: [
                      GroupRow(
                        icon: Ic.brush,
                        title: 'Текст и оформление',
                        onTap: () => _open(const LookSettingsPage()),
                      ),
                      GroupRow(
                        icon: Ic.bell,
                        color: const Color(0xFFE5484D),
                        title: 'Уведомления и звуки',
                        onTap: () => _open(const NoticeSettingsPage()),
                      ),
                      GroupRow(
                        icon: Ic.chat,
                        color: const Color(0xFF2FA84F),
                        title: 'Переписка',
                        onTap: () => _open(const ChatSettingsPage()),
                      ),
                      GroupRow(
                        icon: Ic.call,
                        color: const Color(0xFF0E8FA8),
                        title: 'Настройки звонков',
                        onTap: () => _open(const CallSettingsPage()),
                      ),
                      GroupRow(
                        icon: Ic.heart,
                        color: const Color(0xFF9A4FE0),
                        title: 'Реакции',
                        value: prefs.quickReaction.isEmpty
                            ? null
                            : prefs.quickReaction,
                        onTap: () => _open(const ReactionSettingsPage()),
                      ),
                    ],
                  ),
                  Panel(
                    children: [
                      GroupRow(
                        icon: Ic.lock,
                        color: const Color(0xFF2FA84F),
                        title: 'Приватность и защита',
                        value: !AppLock.instance.available
                            ? null
                            : AppLock.instance.enabled
                            ? 'замок стоит'
                            : 'без замка',
                        onTap: () => _open(const SafetySettingsPage()),
                      ),
                      GroupRow(
                        icon: Ic.qr,
                        title: 'Мой QR-код',
                        onTap: () => _open(const MyCodePage()),
                      ),
                      if (key != null)
                        GroupRow(
                          icon: Ic.key,
                          color: const Color(0xFFE08600),
                          title: 'Ключ восстановления',
                          onTap: () => _showKey(key),
                        ),
                      GroupRow(
                        icon: Ic.devices,
                        color: const Color(0xFF0E8FA8),
                        title: 'Мои телефоны',
                        onTap: () => _open(const DevicesPage()),
                      ),
                    ],
                  ),
                  Panel(
                    children: [
                      GroupRow(
                        icon: Ic.gift,
                        color: const Color(0xFFD63A72),
                        title: 'Что нового',
                        onTap: () => _open(const NewsPage()),
                      ),
                      GroupRow(
                        icon: Ic.help,
                        color: const Color(0xFF63636B),
                        title: 'Помощь и отчёт',
                        onTap: () => _open(const HelpSettingsPage()),
                      ),
                      GroupRow(
                        icon: Ic.logout,
                        color: const Color(0xFF63636B),
                        title: 'Выйти',
                        ink: scheme.error,
                        onTap: _logout,
                      ),
                    ],
                  ),
                  Text(
                    'Свои $appVersion',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
