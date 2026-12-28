import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../lock.dart';
import '../session.dart';
import 'crop.dart';
import 'devices.dart';
import 'invites.dart';
import 'settings.dart';
import 'glass.dart';
import 'theme.dart';
import 'welcome.dart';
import 'widgets.dart';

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
    // На слабой связи выход занимает время: видно, что он идёт.
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              children: [
                CircularProgressIndicator(),
                SizedBox(width: 20),
                Expanded(child: Text('Выходим…')),
              ],
            ),
          ),
        ),
      ),
    );
    try {
      await Session.instance.logout();
    } catch (_) {
      if (mounted) showMessage(context, 'Сервер не ответил');
    }
    // При удачном выходе окно закрывается вместе со всеми экранами.
    if (!Session.instance.client.isLogged()) {
      navigator.popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.transparent,
      // Раздел живёт вместе со списком чатов: права администратора и замок
      // могут прийти уже после того, как он построен.
      body: ListenableBuilder(
        listenable: Listenable.merge([Session.instance, AppLock.instance]),
        builder: (context, _) => FutureBuilder(
          future: _me,
          builder: (context, snapshot) {
            final key = Session.instance.recoveryKey;
            final name = snapshot.data == null
                ? _client.userID!.localpart
                : Session.nameOf(snapshot.data!);
            final rows = <Widget>[
              if (Session.instance.isAdmin)
                _Row(
                  icon: Icons.person_add_alt_1_rounded,
                  color: coral,
                  title: 'Пригласить родных',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const InvitesPage(),
                    ),
                  ),
                ),
              _Row(
                icon: Icons.photo_camera_rounded,
                color: cobalt,
                title: 'Сменить фото',
                onTap: _changePhoto,
              ),
              _Row(
                icon: Icons.edit_rounded,
                color: const Color(0xFF7A55E0),
                title: 'Сменить имя',
                onTap: () => _rename(name),
              ),
              _Row(
                icon: Icons.tune_rounded,
                color: const Color(0xFF1F7083),
                title: 'Настройки',
                subtitle: 'Тема, фон, размер текста, приватность',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
                ),
              ),
              if (key != null)
                _Row(
                  icon: Icons.key_rounded,
                  color: const Color(0xFFB56A12),
                  title: 'Ключ восстановления',
                  subtitle: 'Нужен для входа на новом телефоне',
                  onTap: () => _showKey(key),
                ),
              _Row(
                icon: Icons.devices_rounded,
                color: const Color(0xFF2F6F4F),
                title: 'Мои телефоны',
                subtitle: 'Отключить потерянный, сменить пароль',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const DevicesPage()),
                ),
              ),
              if (AppLock.instance.available)
                ListenableBuilder(
                  listenable: AppLock.instance,
                  builder: (context, _) => SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    secondary: const _Badge(Icons.fingerprint_rounded, mint),
                    title: const Text('Блокировка'),
                    subtitle: const Text('Отпечаток, лицо или код телефона'),
                    value: AppLock.instance.enabled,
                    onChanged: AppLock.instance.setEnabled,
                  ),
                ),
              _Row(
                icon: Icons.logout_rounded,
                color: const Color(0xFF5A6285),
                title: 'Выйти',
                onTap: _logout,
              ),
            ];
            return SafeArea(
              bottom: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 130),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 14, 4, 6),
                    child: Text(
                      'Профиль',
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontFamily: displayFont,
                        fontSize: 32,
                        height: 1.1,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: cobalt.withValues(alpha: .22),
                            blurRadius: 30,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Semantics(
                        button: true,
                        label: 'Сменить фото',
                        excludeSemantics: true,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _changePhoto,
                          child: Avatar(
                            name: name,
                            photo: snapshot.data?.avatarUrl,
                            size: 116,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: nameHeadline(name).copyWith(fontSize: 24),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Логин: ${_client.userID!.localpart}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Сервер: ${_client.homeserver?.host ?? ''}',
                      style: TextStyle(
                        fontSize: 15,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Pane(
                    radius: BorderRadius.circular(30),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(children: rows),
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

class _Badge extends StatelessWidget {
  final IconData icon;
  final Color color;
  const _Badge(this.icon, this.color);

  @override
  Widget build(BuildContext context) => Container(
    width: 42,
    height: 42,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Icon(icon, size: 22, color: Colors.white),
  );
}

class _Row extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  const _Row({
    required this.icon,
    required this.color,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    leading: _Badge(icon, color),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
    onTap: onTap,
  );
}
