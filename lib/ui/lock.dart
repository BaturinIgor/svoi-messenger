import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../lock.dart';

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
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(AppLock.instance.unlock()),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.lock_outline_rounded,
                size: 56,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 20),
              const Text(
                'Приложение закрыто',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 28),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: FilledButton(
                  onPressed: AppLock.instance.unlock,
                  child: const Text('Открыть'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
