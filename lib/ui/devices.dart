import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../lock.dart';
import '../session.dart';
import 'info.dart' show showTemporaryPassword;
import 'codes.dart';
import 'welcome.dart';
import 'glass.dart';
import 'widgets.dart';
import 'icons.dart';

/// Где открыт аккаунт, и что делать, если телефон потерян.
class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key});

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  late Future<List<Device>> _devices = Session.instance.devices();

  Future<void> _remove(Device device) async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _PasswordDialog(
        title: 'Отключить ${_name(device)}?',
        text:
            'Переписка на нём сотрётся, как только он выйдет в интернет. '
            'Введите свой пароль.',
        action: 'Отключить',
        run: (password, _) =>
            Session.instance.removeDevice(DeviceId(device.deviceId), password),
      ),
    );
    if (done != true || !mounted) return;
    showMessage(context, 'Отключено. Теперь смените пароль.');
    setState(() => _devices = Session.instance.devices());
  }

  Future<void> _changePassword() async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _PasswordDialog(
        title: 'Сменить пароль',
        action: 'Сохранить',
        fresh: true,
        run: Session.instance.changePassword,
      ),
    );
    if (done == true && mounted) showMessage(context, 'Пароль изменён');
  }

  bool _resetting = false;

  Future<void> _forgot() async {
    final me = Session.instance.client.userID;
    if (me == null || _resetting) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Выдать себе новый пароль?'),
        content: const Text(
          'Прежний пароль перестанет подходить. На телефонах, где вы уже '
          'вошли, ничего не изменится.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Выдать новый'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    if (!await AppLock.instance.confirmIfEnabled(
      'Новый пароль',
      onProblem: (text) {
        if (mounted) showMessage(context, text);
      },
    )) {
      return;
    }
    if (!mounted || _resetting) return;
    setState(() => _resetting = true);
    try {
      final fresh = await Session.instance.resetPassword(me);
      if (mounted) await showTemporaryPassword(context, me, fresh, own: true);
    } catch (e) {
      Logs().w('Свой пароль не сбросился', e);
      if (mounted) showMessage(context, 'Не получилось. Проверьте интернет.');
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  static String _name(Device device) => device.displayName ?? 'Без названия';

  String _seen(Device device) {
    if (device.deviceId == Session.instance.client.deviceID) {
      return 'Это устройство';
    }
    final seen = device.lastSeenTs;
    return seen == null
        ? 'Когда был на связи, неизвестно'
        : 'На связи: ${shortTime(DateTime.fromMillisecondsSinceEpoch(seen))}';
  }

  @override
  Widget build(BuildContext context) => FormPage(
    appBar: AppBar(title: const BarTitle('Мои телефоны')),
    children: [
      const Text(
        'Если телефон потерян или есть незнакомое устройство, отключите его '
        'и смените пароль.',
        style: TextStyle(fontSize: 16, height: 1.45),
      ),
      const SizedBox(height: 12),
      FutureBuilder(
        future: _devices,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const ErrorText('Список не загрузился. Проверьте интернет.');
          }
          final devices = snapshot.data;
          if (devices == null) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return Panel(
            margin: EdgeInsets.zero,
            children: [
              for (final device in devices)
                ListTile(
                  leading: Icon(
                    device.displayName == 'Браузер' ? Ic.laptop : Ic.phone,
                    size: 28,
                  ),
                  title: Text(_name(device)),
                  subtitle: Text(_seen(device)),
                  trailing: device.deviceId == Session.instance.client.deviceID
                      ? null
                      : TextButton(
                          onPressed: () => _remove(device),
                          child: Text(
                            'Отключить',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                ),
            ],
          );
        },
      ),
      const SizedBox(height: 20),
      Panel(
        margin: EdgeInsets.zero,
        children: [
          GroupRow(
            icon: Ic.qr,
            title: 'Войти на новом телефоне',
            subtitle: 'Покажет QR-код, новый телефон войдёт сам',
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const OfferEntryPage()),
              );
              if (!mounted) return;
              setState(() => _devices = Session.instance.devices());
            },
          ),
          GroupRow(
            icon: Ic.password,
            title: 'Сменить пароль',
            onTap: _changePassword,
          ),
          // Остальным новый пароль выдаёт администратор, а ему самому некому.
          if (Session.instance.isAdmin)
            GroupRow(
              icon: Ic.lockReset,
              title: _resetting ? 'Подождите' : 'Не помню пароль',
              onTap: _forgot,
            ),
        ],
      ),
    ],
  );
}

/// Спрашивает пароль и не закрывается, пока действие не удалось.
class _PasswordDialog extends StatefulWidget {
  final String title;
  final String? text;
  final String action;
  final bool fresh;
  final Future<void> Function(String password, String fresh) run;
  const _PasswordDialog({
    required this.title,
    required this.action,
    required this.run,
    this.text,
    this.fresh = false,
  });

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();
  final _fresh = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _fresh.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (widget.fresh && _fresh.text.length < minPassword) {
      return setState(
        () => _error = 'Новый пароль нужен не короче $minPassword знаков.',
      );
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.run(_password.text, _fresh.text);
      if (mounted) Navigator.pop(context, true);
    } on UserError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.text != null) ...[
            Text(widget.text!),
            const SizedBox(height: 16),
          ],
          PasswordField(
            controller: _password,
            onSubmitted: _submit,
            label: widget.fresh ? 'Нынешний пароль' : 'Пароль',
          ),
          if (widget.fresh) ...[
            const SizedBox(height: 12),
            PasswordField(
              controller: _fresh,
              onSubmitted: _submit,
              label: 'Новый пароль',
              help: 'Не короче $minPassword знаков',
            ),
          ],
          ErrorText(_error),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      TextButton(
        onPressed: _busy ? null : _submit,
        child: Text(_busy ? 'Подождите' : widget.action),
      ),
    ],
  );
}
