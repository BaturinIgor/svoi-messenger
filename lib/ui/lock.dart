import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../calls.dart';
import '../lock.dart';
import 'scene.dart';
import 'theme.dart';
import 'icons.dart';

/// Закрывает приложение, но не звонок: ответить можно и на заблокированном.
class LockLayer extends StatelessWidget {
  final Widget child;
  const LockLayer({super.key, required this.child});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppLock.instance,
    builder: (context, _) {
      final lock = AppLock.instance;
      final hidden = lock.locked || lock.covered;
      return Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: hidden,
            child: ExcludeSemantics(excluding: hidden, child: child),
          ),
          if (lock.locked)
            const Positioned.fill(child: _LockPage())
          else if (lock.covered)
            Positioned.fill(
              child: ColoredBox(color: Theme.of(context).colorScheme.surface),
            ),
        ],
      );
    },
  );
}

class _LockPage extends StatefulWidget {
  const _LockPage();

  @override
  State<_LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<_LockPage> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    Calls.instance.addListener(_ask);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  /// Во время звонка запрос отпечатка только мешал бы: спросим после.
  void _ask() {
    if (Calls.instance.current == null) unawaited(_unlock());
  }

  bool _asking = false;
  bool _away = false;
  DateTime? _asked;

  Future<void> _unlock() async {
    if (_asking) return;
    _asking = true;
    try {
      await AppLock.instance.unlock();
    } finally {
      _asking = false;
      _asked = DateTime.now();
    }
  }

  /// Уход из приложения снимает системный запрос. Вернулся: спрашиваем снова.
  /// Ввод кода телефона на Android тоже выглядит уходом, поэтому сразу после
  /// отказа не повторяем.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _away = true;
    if (state != AppLifecycleState.resumed || !_away) return;
    _away = false;
    final asked = _asked;
    if (asked == null ||
        DateTime.now().difference(asked) > const Duration(seconds: 2)) {
      _ask();
    }
  }

  @override
  void dispose() {
    Calls.instance.removeListener(_ask);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: ink,
    body: Stack(
      fit: StackFit.expand,
      children: [
        const HomesScene(),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
            child: Column(
              children: [
                const Icon(Ic.lock, size: 44, color: Colors.white),
                const SizedBox(height: 16),
                const Text(
                  'Это вы?',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: displayFont,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.4,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 12),
                // Причина отказа приходит уже после показа страницы.
                ListenableBuilder(
                  listenable: AppLock.instance,
                  builder: (context, _) => Text(
                    AppLock.instance.problem ??
                        'Переписка закрыта. Приложите палец, посмотрите в '
                            'телефон или введите его код.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16,
                      height: 1.4,
                      color: Colors.white,
                    ),
                  ),
                ),
                const Spacer(),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 412),
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: peach,
                      foregroundColor: ink,
                    ),
                    onPressed: AppLock.instance.unlock,
                    child: const Text('Открыть'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
