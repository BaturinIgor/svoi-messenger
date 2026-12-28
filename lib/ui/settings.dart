import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../lock.dart';
import '../phone.dart';
import '../prefs.dart';
import '../trouble.dart';
import 'forward.dart';
import 'glass.dart';
import 'scene.dart';
import 'theme.dart';
import 'widgets.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const BarTitle('Настройки')),
    body: ListenableBuilder(
      listenable: Listenable.merge([Prefs.instance, AppLock.instance]),
      builder: (context, _) {
        final prefs = Prefs.instance;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            const _Sample(),
            const _Title('Размер текста'),
            Row(
              children: [
                const Text('А', style: TextStyle(fontSize: 14)),
                Expanded(
                  child: Slider(
                    value: prefs.textScale,
                    min: .8,
                    max: 1.6,
                    divisions: 8,
                    label: '${(prefs.textScale * 100).round()}%',
                    onChanged: (v) => prefs.change(() => prefs.textScale = v),
                  ),
                ),
                const Text('А', style: TextStyle(fontSize: 26)),
              ],
            ),
            const _Title('Цвет моих сообщений'),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (var i = 0; i < Prefs.bubbles.length; i++)
                  Semantics(
                    button: true,
                    selected: i == prefs.bubble,
                    label: Prefs.bubbleNames[i],
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => prefs.change(() => prefs.bubble = i),
                      child: CircleAvatar(
                        radius: 24,
                        backgroundColor: Prefs.bubbles[i],
                        child: i == prefs.bubble
                            ? const Icon(
                                Icons.check_rounded,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
            const _Title('Тема'),
            _Choice(
              value: prefs.theme,
              options: const {
                ThemeMode.system: 'Как в телефоне',
                ThemeMode.light: 'Светлая',
                ThemeMode.dark: 'Тёмная',
              },
              onChanged: (v) => prefs.change(() => prefs.theme = v),
            ),
            _Switch(
              title: 'Картинка на фоне чата',
              value: prefs.picture,
              onChanged: (v) => prefs.change(() => prefs.picture = v),
            ),
            const _Title('Быстрая реакция'),
            const _Note('Ставится двойным касанием сообщения.'),
            _Choice(
              value: prefs.quickReaction,
              options: {for (final e in Prefs.reactions) e: e},
              onChanged: (v) => prefs.change(() => prefs.quickReaction = v),
            ),
            const _Title('Приватность'),
            _Switch(
              title: 'Показывать, что я прочитал',
              value: prefs.showRead,
              onChanged: (v) => prefs.change(() => prefs.showRead = v),
            ),
            _Switch(
              title: 'Показывать, что я печатаю',
              value: prefs.showTyping,
              onChanged: (v) => prefs.change(() => prefs.showTyping = v),
            ),
            if (AppLock.instance.enabled) ...[
              const _Title('Закрывать приложение'),
              _Choice(
                value: prefs.lockMinutes,
                options: const {
                  0: 'Сразу',
                  1: 'Через минуту',
                  5: 'Через 5 минут',
                  30: 'Через 30 минут',
                },
                onChanged: (v) => prefs.change(() => prefs.lockMinutes = v),
              ),
            ],
            if (Phone.ios || Phone.android) ...[
              const _Title('Уведомления'),
              _Switch(
                title: 'Показывать имя отправителя',
                value: prefs.pushNames,
                onChanged: (v) {
                  prefs.change(() => prefs.pushNames = v);
                  unawaited(Phone.instance.refresh());
                },
              ),
              _Note(
                Phone.ios
                    ? 'Текста сообщений в уведомлениях нет. Имя проходит через '
                          'серверы Apple.'
                    : 'Текста сообщений в уведомлениях нет.',
              ),
            ],
            // На iPhone звонит сама система, выключить её отсюда нельзя.
            if (!Phone.ios) ...[
              const _Title('Звонки'),
              _Switch(
                title: 'Мелодия звонка',
                value: prefs.ringtone,
                onChanged: (v) => prefs.change(() => prefs.ringtone = v),
              ),
            ],
            const _Title('Если что-то не работает'),
            const _Note(
              'В отчёте технические ошибки с последнего запуска и итоги '
              'недавних звонков: сколько длились, какая была сеть и шёл ли '
              'звук. Сообщений, имён, фото и ключей в нём нет.',
            ),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: troubleReport()));
                if (context.mounted) showMessage(context, 'Отчёт скопирован');
              },
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Скопировать отчёт'),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: () => unawaited(sendReport(context, troubleReport())),
              icon: const Icon(Icons.send_rounded),
              label: const Text('Отправить отчёт родному'),
            ),
          ],
        );
      },
    ),
  );
}

/// Кусочек переписки, на котором сразу видно все изменения.
class _Sample extends StatelessWidget {
  const _Sample();

  @override
  Widget build(BuildContext context) {
    final colors = ChatColors.of(context);
    Widget bubble(String text, {required bool mine}) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: mine ? null : colors.theirs,
          gradient: mine ? shine(colors.mine) : null,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 17,
            height: 1.35,
            color: mine ? colors.onMine : null,
          ),
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: Stack(
        children: [
          const Positioned.fill(child: Wall()),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                bubble('Доехали? Всё хорошо?', mine: false),
                bubble('Да, уже дома', mine: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  final String text;
  const _Title(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 10),
    child: Text(
      text,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );
}

class _Note extends StatelessWidget {
  final String text;
  const _Note(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 15,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _Switch extends StatelessWidget {
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _Switch({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    value: value,
    onChanged: onChanged,
  );
}

class _Choice<T> extends StatelessWidget {
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  const _Choice({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final MapEntry(key: option, value: label) in options.entries)
        ChoiceChip(
          label: Text(label),
          selected: option == value,
          showCheckmark: false,
          onSelected: (_) => onChanged(option),
        ),
    ],
  );
}
