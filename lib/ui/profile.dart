import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:matrix/matrix.dart';

import '../lock.dart';
import '../session.dart';
import 'invites.dart';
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

  void _reload() => setState(() => _me = _client.fetchOwnProfile());

  Future<void> _changePhoto() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 640,
      maxHeight: 640,
      imageQuality: 85,
    );
    if (picked == null) return;
    try {
      await _client.setAvatar(
        MatrixImageFile(bytes: await picked.readAsBytes(), name: 'avatar.jpg'),
      );
      if (mounted) _reload();
    } catch (_) {
      if (mounted) showMessage(context, 'Фото не сохранилось');
    }
  }

  Future<void> _rename(String current) async {
    final field = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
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
    if (!await AppLock.instance.confirmIfEnabled('Показать ключ')) return;
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: RecoveryKeyCard(key),
        ),
      ),
    );
  }

  Future<void> _logout() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выйти из аккаунта?'),
        content: const Text(
          'Чтобы вернуться и прочитать старые сообщения, понадобятся логин, '
          'пароль и ключ восстановления.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final navigator = Navigator.of(context);
    try {
      await Session.instance.logout();
      navigator.popUntil((route) => route.isFirst);
    } catch (_) {
      if (mounted) showMessage(context, 'Не получилось. Проверьте интернет.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final key = Session.instance.recoveryKey;
    return Scaffold(
      appBar: AppBar(title: const Text('Профиль')),
      body: FutureBuilder(
        future: _me,
        builder: (context, snapshot) {
          final name = snapshot.data == null
              ? _client.userID!.localpart
              : Session.nameOf(snapshot.data!);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              Row(
                children: [
                  Avatar(name: name, photo: snapshot.data?.avatarUrl, size: 80),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Логин: ${_client.userID!.localpart}',
                          style: TextStyle(fontSize: 15, color: muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Сменить фото'),
                onTap: _changePhoto,
              ),
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text('Сменить имя'),
                onTap: () => _rename(name),
              ),
              if (key != null)
                ListTile(
                  leading: const Icon(Icons.key_outlined),
                  title: const Text('Ключ восстановления'),
                  subtitle: const Text('Нужен для входа на новом телефоне'),
                  onTap: () => _showKey(key),
                ),
              if (AppLock.instance.available)
                ListenableBuilder(
                  listenable: AppLock.instance,
                  builder: (context, _) => SwitchListTile(
                    secondary: const Icon(Icons.fingerprint_rounded),
                    title: const Text('Блокировка'),
                    subtitle: const Text(
                      'Отпечаток, лицо или код телефона',
                    ),
                    value: AppLock.instance.enabled,
                    onChanged: AppLock.instance.setEnabled,
                  ),
                ),
              if (Session.instance.isAdmin)
                ListTile(
                  leading: const Icon(Icons.person_add_alt_rounded),
                  title: const Text('Пригласить родных'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const InvitesPage(),
                    ),
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.logout_rounded),
                title: const Text('Выйти'),
                onTap: _logout,
              ),
            ],
          );
        },
      ),
    );
  }
}
