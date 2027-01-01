import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../prefs.dart';
import '../session.dart';
import 'codes.dart';
import 'glass.dart';
import 'widgets.dart';
import 'icons.dart';

/// Одноразовые приглашения. Видны только тому, кто следит за сервером.
class InvitesPage extends StatefulWidget {
  const InvitesPage({super.key});

  @override
  State<InvitesPage> createState() => _InvitesPageState();
}

class _InvitesPageState extends State<InvitesPage> {
  late Future<List<IssuedInvite>> _invites = Session.instance.invites();
  bool _busy = false;

  Future<void> _revoke(IssuedInvite invite) async {
    final name = Prefs.instance.inviteNames[invite.code];
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(
          name == null
              ? 'Отозвать приглашение?'
              : 'Отозвать приглашение: $name?',
        ),
        content: const Text(
          'Оно перестанет работать, даже если вы его уже отправили.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Оставить'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Отозвать'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _change(() => Session.instance.revokeInvite(invite));
  }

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

  /// Приглашение сразу уходит туда, где человек переписывается с родным.
  Future<void> _send(IssuedInvite invite) async {
    if (kIsWeb) return _copy(invite);
    try {
      await SharePlus.instance.share(ShareParams(text: invite.letter));
    } catch (_) {
      await _copy(invite);
    }
  }

  /// Спрашивает, для кого приглашение: потом в списке видно, чьё какое.
  Future<void> _create() async {
    final field = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Для кого приглашение?'),
        content: TextField(
          controller: field,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          maxLength: 40,
          decoration: const InputDecoration(
            hintText: 'Например, бабушка Айгуль',
            helperText: 'Имя увидите только вы, в этом списке',
            counterText: '',
          ),
          onSubmitted: (text) => Navigator.pop(dialog, text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, field.text),
            child: const Text('Создать'),
          ),
        ],
      ),
    );
    if (name == null || !mounted) return;
    setState(() => _busy = true);
    IssuedInvite? fresh;
    try {
      final before = {for (final i in await Session.instance.invites()) i.code};
      await Session.instance.createInvite();
      final after = await Session.instance.invites();
      fresh = after.where((i) => !before.contains(i.code)).firstOrNull;
      if (fresh != null && name.trim().isNotEmpty) {
        Prefs.instance.change(
          () => Prefs.instance.inviteNames[fresh!.code] = name.trim(),
        );
      }
    } catch (_) {
      if (mounted) showMessage(context, 'Не получилось. Проверьте интернет.');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _invites = Session.instance.invites();
    });
    if (fresh != null) await _send(fresh);
  }

  @override
  Widget build(BuildContext context) => FormPage(
    appBar: AppBar(title: const BarTitle('Приглашения')),
    children: [
      const Text(
        'Каждое приглашение подходит одному человеку и действует 7 дней. '
        'Отправьте его лично. Подсказка, что делать дальше, добавится сама.',
        style: TextStyle(fontSize: 16, height: 1.45),
      ),
      const SizedBox(height: 20),
      BusyButton(
        label: 'Создать приглашение',
        busy: _busy,
        onPressed: () => unawaited(_create()),
      ),
      const SizedBox(height: 16),
      FutureBuilder(
        future: _invites,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const ErrorText('Список не загрузился.');
          }
          if (snapshot.data?.isEmpty ?? true) return const SizedBox.shrink();
          return Panel(
            margin: EdgeInsets.zero,
            children: [
              for (final invite in snapshot.data!)
                ListTile(
                  contentPadding: const EdgeInsets.only(left: 16, right: 4),
                  title: Text(
                    Prefs.instance.inviteNames[invite.code] ?? 'Приглашение',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      if (invite.until != null)
                        'до ${DateFormat('d MMMM', 'ru').format(invite.until!)}',
                      'код кончается на ${invite.code.substring(invite.code.length > 4 ? invite.code.length - 4 : 0)}',
                    ].join(', '),
                  ),
                  onTap: () => unawaited(_send(invite)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Показать QR-код',
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => InviteCodePage(
                              invite,
                              name: Prefs.instance.inviteNames[invite.code],
                            ),
                          ),
                        ),
                        icon: const Icon(Ic.qr),
                      ),
                      IconButton(
                        tooltip: 'Скопировать',
                        onPressed: () => _copy(invite),
                        icon: const Icon(Ic.copy),
                      ),
                      IconButton(
                        tooltip: 'Отозвать',
                        onPressed: _busy
                            ? null
                            : () => unawaited(_revoke(invite)),
                        icon: const Icon(Ic.trash),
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
