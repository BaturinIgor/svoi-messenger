import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../calls.dart';
import '../lock.dart';
import 'scene.dart';
import 'theme.dart';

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

class _LockPageState extends State<_LockPage> {
  @override
  void initState() {
    super.initState();
    Calls.instance.addListener(_ask);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  /// Во время звонка запрос отпечатка только мешал бы: спросим после.
  void _ask() {
    if (Calls.instance.current == null) unawaited(AppLock.instance.unlock());
  }

  @override
  void dispose() {
    Calls.instance.removeListener(_ask);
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
                const Icon(Icons.lock_rounded, size: 44, color: Colors.white),
                const SizedBox(height: 16),
                const Text(
                  'Приложение закрыто',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                if (AppLock.instance.problem case final problem?) ...[
                  const SizedBox(height: 12),
                  Text(
                    problem,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 16, color: Colors.white),
                  ),
                ],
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
