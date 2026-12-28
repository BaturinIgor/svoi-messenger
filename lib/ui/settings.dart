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

/// Страница одного раздела настроек.
class _Page extends StatelessWidget {
  final String title;
  final List<Widget> Function(BuildContext context, Prefs prefs) children;
  const _Page(this.title, this.children);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: BarTitle(title)),
    body: ListenableBuilder(
      listenable: Listenable.merge([Prefs.instance, AppLock.instance]),
      builder: (context, _) => ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 40),
        children: children(context, Prefs.instance),
      ),
    ),
  );
}

class LookSettingsPage extends StatelessWidget {
  const LookSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => _Page(
    'Оформление',
    (context, prefs) => [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 18),
        child: _Sample(),
      ),
      Panel(
        title: 'Размер текста',
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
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
          ),
        ],
      ),
      Panel(
        title: 'Цвет моих сообщений',
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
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
                      child: Ink(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: shine(Prefs.bubbles[i]),
                        ),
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
          ),
        ],
      ),
      _Pick(
        title: 'Тема',
        value: prefs.theme,
        options: const {
          ThemeMode.system: 'Как в телефоне',
          ThemeMode.light: 'Светлая',
          ThemeMode.dark: 'Тёмная',
        },
        onChanged: (v) => prefs.change(() => prefs.theme = v),
      ),
      Panel(
        children: [
          _Switch(
            title: 'Узор на фоне чата',
            value: prefs.picture,
            onChanged: (v) => prefs.change(() => prefs.picture = v),
          ),
        ],
      ),
    ],
  );
}

class ReactionSettingsPage extends StatelessWidget {
  const ReactionSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => _Page(
    'Быстрая реакция',
    (context, prefs) => [
      Panel(
        note: 'Ставится двойным касанием сообщения.',
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                for (final e in Prefs.reactions)
                  Semantics(
                    button: true,
                    selected: e == prefs.quickReaction,
                    label: e,
                    excludeSemantics: true,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => prefs.change(() => prefs.quickReaction = e),
                      child: Ink(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Theme.of(context).colorScheme.primary
                              .withValues(
                                alpha: e == prefs.quickReaction ? .2 : 0,
                              ),
                        ),
                        child: Center(
                          child: Text(
                            e,
                            textScaler: TextScaler.noScaling,
                            style: const TextStyle(fontSize: 28),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ],
  );
}

class SafetySettingsPage extends StatelessWidget {
  const SafetySettingsPage({super.key});

  @override
  Widget build(BuildContext context) => _Page(
    'Защита',
    (context, prefs) => [
      if (AppLock.instance.available)
        Panel(
          note:
              'Чтобы открыть «Свои», понадобится отпечаток, лицо или код '
              'телефона.',
          children: [
            _Switch(
              title: 'Замок на входе',
              value: AppLock.instance.enabled,
              onChanged: (v) => unawaited(AppLock.instance.setEnabled(v)),
            ),
          ],
        ),
      if (AppLock.instance.enabled)
        _Pick(
          title: 'Когда закрывать',
          value: prefs.lockMinutes,
          options: const {
            0: 'Сразу',
            1: 'Через минуту',
            5: 'Через 5 минут',
            30: 'Через 30 минут',
          },
          onChanged: (v) => prefs.change(() => prefs.lockMinutes = v),
        ),
      Panel(
        title: 'Что видят родные',
        children: [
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
          _Switch(
            title: 'Показывать, который у меня час',
            value: prefs.showTime,
            onChanged: (v) => prefs.change(() => prefs.showTime = v),
          ),
        ],
      ),
    ],
  );
}

class NoticeSettingsPage extends StatelessWidget {
  const NoticeSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => _Page(
    'Уведомления и звуки',
    (context, prefs) => [
      if (Phone.ios || Phone.android)
        Panel(
          note: Phone.ios
              ? 'Текста сообщений в уведомлениях нет. Имя проходит через '
                    'серверы Apple.'
              : 'Текста сообщений в уведомлениях нет.',
          children: [
            _Switch(
              title: 'Показывать имя отправителя',
              value: prefs.pushNames,
              onChanged: (v) {
                prefs.change(() => prefs.pushNames = v);
                unawaited(Phone.instance.refresh());
              },
            ),
          ],
        ),
      if (Phone.ios || Phone.android) const _TestPanel(),
      // На iPhone звонит сама система, выключить её отсюда нельзя.
      if (!Phone.ios)
        Panel(
          children: [
            _Switch(
              title: 'Мелодия звонка',
              value: prefs.ringtone,
              onChanged: (v) => prefs.change(() => prefs.ringtone = v),
            ),
          ],
        ),
      const Panel(
        title: 'Отдельный чат',
        children: [
          Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Чтобы заглушить один чат, откройте его карточку и нажмите на '
              'колокольчик.',
              style: TextStyle(fontSize: 16, height: 1.35),
            ),
          ),
        ],
      ),
    ],
  );
}

/// Пробное уведомление и пробный звонок. Главный страх с любым мессенджером:
/// «а вдруг мне позвонят, а телефон промолчит».
class _TestPanel extends StatefulWidget {
  const _TestPanel();

  @override
  State<_TestPanel> createState() => _TestPanelState();
}

class _TestPanelState extends State<_TestPanel> {
  bool _busy = false;
  String _note =
      'Нажмите и сразу заблокируйте телефон. Проверка придёт через 5 секунд '
      'тем же путём, что и настоящие сообщения и звонки.';

  @override
  void initState() {
    super.initState();
    Phone.instance.testAnswered.addListener(_answered);
  }

  @override
  void dispose() {
    Phone.instance.testAnswered.removeListener(_answered);
    super.dispose();
  }

  void _answered() {
    if (mounted && Phone.instance.testAnswered.value) {
      setState(
        () => _note = 'Звонок дошёл, вы на него ответили. Всё работает.',
      );
    }
  }

  Future<void> _test({required bool call}) async {
    setState(() {
      _busy = true;
      _note = 'Заблокируйте телефон: осталось 5 секунд.';
    });
    final trouble = await Phone.instance.test(call: call);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (Phone.instance.testAnswered.value) return;
      _note = switch (trouble) {
        null when call =>
          'Звонок отправлен. Если телефон не зазвонил, проверьте, не включён '
              'ли режим «Не беспокоить».',
        null =>
          'Уведомление отправлено. Если оно не пришло, проверьте режим «Не '
              'беспокоить» и громкость.',
        'old' =>
          'Сервер пока не умеет проверку. Её включит обновление сервера.',
        'often' => 'Подождите несколько секунд и попробуйте ещё раз.',
        'apple' =>
          'Apple не приняла уведомление. Отправьте отчёт родному, который '
              'следит за сервером.',
        'token' =>
          'Телефон ещё не получил адрес для уведомлений. Перезапустите '
              '«Свои» и попробуйте снова.',
        'server' => 'Сервер не ответил. Проверьте связь и попробуйте снова.',
        _ =>
          'Уведомления запрещены в настройках телефона. Вернитесь в «Чаты» и '
              'нажмите «Исправить».',
      };
    });
  }

  @override
  Widget build(BuildContext context) => Panel(
    title: 'Проверка',
    note: _note,
    children: [
      GroupRow(
        icon: Icons.notifications_active_rounded,
        color: const Color(0xFFE5484D),
        title: 'Проверить уведомление',
        onTap: _busy ? null : () => unawaited(_test(call: false)),
      ),
      GroupRow(
        icon: Icons.call_rounded,
        color: const Color(0xFF2E9E4F),
        title: 'Проверить звонок',
        onTap: _busy ? null : () => unawaited(_test(call: true)),
      ),
    ],
  );
}

class HelpSettingsPage extends StatelessWidget {
  const HelpSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => _Page(
    'Помощь и отчёт',
    (context, _) => [
      Panel(
        title: 'Если что-то не работает',
        note:
            'В отчёте технические ошибки с последнего запуска и итоги '
            'недавних звонков: сколько длились, какая была сеть и шёл ли '
            'звук. Сообщений, имён, фото и ключей в нём нет.',
        children: [
          GroupRow(
            icon: Icons.send_rounded,
            title: 'Отправить отчёт родному',
            onTap: () => unawaited(sendReport(context, troubleReport())),
          ),
          GroupRow(
            icon: Icons.copy_rounded,
            color: const Color(0xFF63636B),
            title: 'Скопировать отчёт',
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: troubleReport()));
              if (context.mounted) showMessage(context, 'Отчёт скопирован');
            },
          ),
        ],
      ),
    ],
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
    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
    title: Text(
      title,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w400),
    ),
    value: value,
    onChanged: onChanged,
  );
}

/// Выбор одного из нескольких: строки с галочкой.
class _Pick<T> extends StatelessWidget {
  final String title;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  const _Pick({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Panel(
    title: title,
    children: [
      for (final MapEntry(key: option, value: label) in options.entries)
        Semantics(
          selected: option == value,
          child: GroupRow(
            title: label,
            trailing: option == value
                ? Icon(
                    Icons.check_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  )
                : const SizedBox.shrink(),
            onTap: () => onChanged(option),
          ),
        ),
    ],
  );
}
