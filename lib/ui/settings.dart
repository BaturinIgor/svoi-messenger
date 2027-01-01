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
import 'icons.dart';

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
        note:
            'Для старших: вместо списка чатов крупные лица родных, под каждым '
            '«Позвонить» и «Написать». Буквы станут крупнее.',
        children: [
          _Switch(
            title: 'Простой режим',
            value: prefs.simple,
            onChanged: (v) {
              // Новый вид сразу перед глазами, искать его не нужно.
              final navigator = Navigator.of(context);
              prefs.change(() => prefs.simple = v);
              navigator.popUntil((route) => route.isFirst);
            },
          ),
        ],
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
                            ? const Icon(Ic.check, color: Colors.white)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      const Panel(title: 'Фон чата', children: [_Walls()]),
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
      _Pick(
        title: 'Углы сообщений',
        value: prefs.corner,
        options: const {0: 'Круглые', 1: 'Мягкие', 2: 'Строгие'},
        onChanged: (v) => prefs.change(() => prefs.corner = v),
      ),
      Panel(
        children: [
          _Switch(
            title: 'Объёмные эмодзи',
            value: prefs.richEmoji,
            onChanged: (v) => prefs.change(() => prefs.richEmoji = v),
          ),
          _Switch(
            title: 'Жирный текст',
            value: prefs.boldText,
            onChanged: (v) => prefs.change(() => prefs.boldText = v),
          ),
          _Switch(
            title: 'Плотный список чатов',
            value: prefs.denseList,
            onChanged: (v) => prefs.change(() => prefs.denseList = v),
          ),
          _Switch(
            title: 'Меньше движения',
            value: prefs.calm,
            onChanged: (v) => prefs.change(() => prefs.calm = v),
          ),
        ],
      ),
      _Pick(
        title: 'Что открывать при запуске',
        value: prefs.startTab,
        options: const {0: 'Чаты', 1: 'Звонки', 2: 'Родные'},
        onChanged: (v) => prefs.change(() => prefs.startTab = v),
      ),
    ],
  );
}

class ChatSettingsPage extends StatelessWidget {
  const ChatSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => _Page(
    'Переписка',
    (context, prefs) => [
      Panel(
        title: 'Сообщения',
        children: [
          _Switch(
            title: 'Отвечать сдвигом влево',
            value: prefs.swipeReply,
            onChanged: (v) => prefs.change(() => prefs.swipeReply = v),
          ),
          _Switch(
            title: 'Enter отправляет сообщение',
            value: prefs.enterSends,
            onChanged: (v) => prefs.change(() => prefs.enterSends = v),
          ),
          _Switch(
            title: 'Подписывать галочки словами',
            value: prefs.statusWords,
            onChanged: (v) => prefs.change(() => prefs.statusWords = v),
          ),
          _Switch(
            title: 'Вибрация при касаниях',
            value: prefs.touch,
            onChanged: (v) => prefs.change(() => prefs.touch = v),
          ),
        ],
      ),
      Panel(
        note:
            'Если выключить, вместо текста будет слово «Сообщение»: рядом '
            'сидящие не прочитают.',
        children: [
          _Switch(
            title: 'Текст в списке чатов',
            value: prefs.listPreview,
            onChanged: (v) => prefs.change(() => prefs.listPreview = v),
          ),
        ],
      ),
      _Pick(
        title: 'Загружать фото',
        value: prefs.photoLoad,
        options: const {0: 'Всегда', 1: 'Только по Wi-Fi', 2: 'По касанию'},
        onChanged: (v) => prefs.change(() => prefs.photoLoad = v),
      ),
      _Pick(
        title: 'Качество моих фото',
        note: 'Чем выше качество, тем дольше фото уходит на слабой связи.',
        value: prefs.photoQuality,
        options: const {0: 'Экономное', 1: 'Обычное', 2: 'Лучшее'},
        onChanged: (v) => prefs.change(() => prefs.photoQuality = v),
      ),
    ],
  );
}

class CallSettingsPage extends StatelessWidget {
  const CallSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => _Page(
    'Настройки звонков',
    (context, prefs) => [
      _Pick(
        title: 'Спрашивать перед звонком',
        note: 'Перед звонком всей группе вопрос будет всегда.',
        value: prefs.askCall,
        options: const {
          0: 'Только если у родного ночь',
          1: 'Каждый раз',
          2: 'Никогда',
        },
        onChanged: (v) => prefs.change(() => prefs.askCall = v),
      ),
      if (prefs.askCall != 2)
        _Pick(
          title: 'Ночь у родных',
          value: prefs.night,
          options: {
            for (final (i, (from, to)) in Prefs.nights.indexed)
              i: 'С $from:00 до $to:00',
          },
          onChanged: (v) => prefs.change(() => prefs.night = v),
        ),
      Panel(
        note: 'Экономия делает видео проще. Звук остаётся прежним.',
        children: [
          _Switch(
            title: 'Экономить интернет',
            value: prefs.callSaver,
            onChanged: (v) => prefs.change(() => prefs.callSaver = v),
          ),
          _Switch(
            title: 'Сразу громкая связь',
            value: prefs.speakerFirst,
            onChanged: (v) => prefs.change(() => prefs.speakerFirst = v),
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
    'Реакции',
    (context, prefs) => [
      Panel(
        title: 'Двойное касание сообщения',
        children: [
          _Switch(
            title: 'Ставить реакцию',
            value: prefs.quickReaction.isNotEmpty,
            onChanged: (v) => prefs.change(
              () => prefs.quickReaction = v ? prefs.reactionRow.first : '',
            ),
          ),
          if (prefs.quickReaction.isNotEmpty)
            _EmojiGrid(
              chosen: {prefs.quickReaction},
              onTap: (e) => prefs.change(() => prefs.quickReaction = e),
            ),
        ],
      ),
      Panel(
        title: 'Ряд в меню сообщения',
        note:
            'Выберите от трёх до шести. Сейчас: '
            '${prefs.reactionRow.join(' ')}',
        children: [
          _EmojiGrid(
            chosen: prefs.reactionRow.toSet(),
            onTap: prefs.toggleReaction,
          ),
        ],
      ),
    ],
  );
}

class _EmojiGrid extends StatelessWidget {
  final Set<String> chosen;
  final ValueChanged<String> onTap;
  const _EmojiGrid({required this.chosen, required this.onTap});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: Wrap(
      children: [
        for (final e in Prefs.allReactions)
          Semantics(
            button: true,
            selected: chosen.contains(e),
            label: e,
            excludeSemantics: true,
            onTap: () => onTap(e),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onTap(e),
              child: Ink(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Theme.of(context).colorScheme.primary
                      .withValues(alpha: chosen.contains(e) ? .2 : 0),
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
  );
}

class SafetySettingsPage extends StatelessWidget {
  const SafetySettingsPage({super.key});

  @override
  Widget build(BuildContext context) => _Page(
    'Приватность и защита',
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
            title: 'Показывать, что я в сети',
            value: prefs.showOnline,
            onChanged: (v) => prefs.change(() => prefs.showOnline = v),
          ),
          _Switch(
            title: 'Показывать, что сообщения прочитаны',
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
      if (Phone.ios || Phone.android) const _TestPanel(),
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
  String _note = Phone.ios
      ? 'Нажмите и сразу заблокируйте телефон. Проверка придёт через 5 секунд '
            'тем же путём, что и настоящие сообщения и звонки.'
      : 'Нажмите и сразу заблокируйте телефон. Через 5 секунд увидите, '
            'разрешены ли уведомления и слышен ли звонок. Связь с сервером '
            'эта проверка не трогает.';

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
        icon: Ic.bellRinging,
        color: const Color(0xFFE5484D),
        title: 'Проверить уведомление',
        onTap: _busy ? null : () => unawaited(_test(call: false)),
      ),
      GroupRow(
        icon: Ic.call,
        color: const Color(0xFF2E9E4F),
        title: 'Проверить звонок',
        onTap: _busy ? null : () => unawaited(_test(call: true)),
      ),
    ],
  );
}

/// Возвращает вид и поведение к началу. Папки, имена и черновики остаются.
Future<void> resetSettings(BuildContext context) async {
  final sure = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: const Text('Вернуть настройки как были?'),
      content: const Text(
        'Вид, чаты, звонки, реакции и приватность станут как после установки. '
        'Размер текста, переписка, папки и ваши имена для родных останутся.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Вернуть'),
        ),
      ],
    ),
  );
  if (sure != true || !context.mounted) return;
  Prefs.instance.change(Prefs.instance.reset);
  unawaited(Phone.instance.refresh());
  showMessage(context, 'Настройки как после установки');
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
            icon: Ic.plane,
            title: 'Отправить отчёт родному',
            onTap: () => unawaited(sendReport(context, troubleReport())),
          ),
          GroupRow(
            icon: Ic.copy,
            color: const Color(0xFF63636B),
            title: 'Скопировать отчёт',
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: troubleReport()));
              if (context.mounted) showMessage(context, 'Отчёт скопирован');
            },
          ),
        ],
      ),
      Panel(
        children: [
          GroupRow(
            icon: Ic.reset,
            color: const Color(0xFF63636B),
            title: 'Вернуть настройки как были',
            onTap: () => unawaited(resetSettings(context)),
          ),
        ],
      ),
    ],
  );
}

/// Лента фонов: каждый показан как есть, последний без картинки.
class _Walls extends StatelessWidget {
  const _Walls();

  @override
  Widget build(BuildContext context) {
    final prefs = Prefs.instance;
    final scheme = Theme.of(context).colorScheme;
    Widget card(String name, {required bool chosen, int? wall}) => Semantics(
      button: true,
      selected: chosen,
      label: name,
      excludeSemantics: true,
      onTap: () => _choose(wall),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: GestureDetector(
          onTap: () => _choose(wall),
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 82,
                height: 122,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: chosen ? scheme.primary : Colors.transparent,
                    width: 2.5,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: wall == null
                      ? ColoredBox(
                          color: scheme.surfaceContainerHighest,
                          child: Icon(Ic.close, color: scheme.onSurfaceVariant),
                        )
                      : wallImage(context, wall),
                ),
              ),
              const SizedBox(height: 5),
              Text(name, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(9, 14, 9, 12),
      child: Row(
        children: [
          for (final (i, name) in Prefs.wallNames.indexed)
            card(name, wall: i, chosen: prefs.picture && prefs.wall == i),
          card('Без фона', chosen: !prefs.picture),
        ],
      ),
    );
  }

  void _choose(int? wall) => Prefs.instance.change(() {
    Prefs.instance.picture = wall != null;
    if (wall != null) Prefs.instance.wall = wall;
  });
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
          borderRadius: BorderRadius.circular(
            Prefs.corners[Prefs.instance.corner],
          ),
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
  final String? note;
  const _Pick({
    this.note,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Panel(
    title: title,
    note: note,
    children: [
      for (final MapEntry(key: option, value: label) in options.entries)
        GroupRow(
          title: label,
          selected: option == value,
          trailing: option == value
              ? Icon(Ic.check, color: Theme.of(context).colorScheme.primary)
              : const SizedBox.shrink(),
          onTap: () => onChanged(option),
        ),
    ],
  );
}
