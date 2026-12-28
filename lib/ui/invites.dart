import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../session.dart';
import 'widgets.dart';

/// Одноразовые приглашения. Видны только тому, кто следит за сервером.
class InvitesPage extends StatefulWidget {
  const InvitesPage({super.key});

  @override
  State<InvitesPage> createState() => _InvitesPageState();
}

class _InvitesPageState extends State<InvitesPage> {
  late Future<List<IssuedInvite>> _invites = Session.instance.invites();
  bool _busy = false;

  Future<void> _change(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Не получилось. Проверьте интернет.');
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _invites = Session.instance.invites();
    });
  }

  Future<void> _copy(IssuedInvite invite) async {
    await Clipboard.setData(ClipboardData(text: invite.letter));
    if (mounted) {
      showMessage(context, 'Скопировано. Вставьте в сообщение родным.');
    }
  }

  @override
  Widget build(BuildContext context) => FormPage(
    appBar: AppBar(title: const BarTitle('Приглашения')),
    children: [
      const Text(
        'Каждое приглашение подходит одному человеку и действует 7 дней. '
        'Скопируйте его и отправьте лично. Подсказка, что делать дальше, '
        'добавится сама.',
        style: TextStyle(fontSize: 16, height: 1.45),
      ),
      const SizedBox(height: 20),
      BusyButton(
        label: 'Создать приглашение',
        busy: _busy,
        onPressed: () => _change(Session.instance.createInvite),
      ),
      const SizedBox(height: 16),
      FutureBuilder(
        future: _invites,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const ErrorText('Список не загрузился.');
          }
          return Column(
            children: [
              for (final invite in snapshot.data ?? const <IssuedInvite>[])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(invite.text),
                  subtitle: invite.until == null
                      ? null
                      : Text(
                          'До ${DateFormat('d MMMM', 'ru').format(invite.until!)}',
                        ),
                  onTap: () => _copy(invite),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Скопировать',
                        onPressed: () => _copy(invite),
                        icon: const Icon(Icons.copy_rounded),
                      ),
                      IconButton(
                        tooltip: 'Отозвать',
                        onPressed: _busy
                            ? null
                            : () => _change(
                                () => Session.instance.revokeInvite(invite),
                              ),
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}
