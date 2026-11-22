import 'package:flutter/material.dart';

import '../phone_controller.dart';
import '../theme/phone_theme.dart';

/// Lock mode for a phone lying on the desk: no preview, no gestures, large
/// buttons. Unlocking needs a long press so a stray touch cannot leave it.
class LockScreen extends StatelessWidget {
  const LockScreen({
    super.key,
    required this.controller,
    required this.online,
    required this.onUnlock,
  });

  final PhoneAppController controller;
  final bool online;
  final VoidCallback onUnlock;

  /// Runs [action]; a failure tells the user what to do next.
  void _run(BuildContext context, Future<bool> Function() action) {
    action().then((ok) {
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Could not reach the TV, try again')),
          );
      }
    });
  }

  Widget _big(
    String key,
    IconData icon,
    String label,
    VoidCallback? onPressed,
  ) => SizedBox(
    height: 96,
    child: FilledButton.tonalIcon(
      key: ValueKey(key),
      onPressed: onPressed,
      icon: Icon(icon, size: 32),
      label: Text(label, style: const TextStyle(fontSize: 20)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(Gap.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.lock, color: scheme.primary),
                  const SizedBox(width: Gap.s),
                  Text(
                    online ? 'Locked' : 'Locked, TV not connected',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ],
              ),
              const SizedBox(height: Gap.l),
              Expanded(
                child: ListView(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _big(
                            'lock-prev',
                            Icons.skip_previous,
                            'Previous image',
                            online
                                ? () => _run(
                                    context,
                                    () => controller.stepImage(-1),
                                  )
                                : null,
                          ),
                        ),
                        const SizedBox(width: Gap.m),
                        Expanded(
                          child: _big(
                            'lock-next',
                            Icons.skip_next,
                            'Next image',
                            online
                                ? () => _run(
                                    context,
                                    () => controller.stepImage(1),
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: Gap.m),
                    Row(
                      children: [
                        Expanded(
                          child: _big(
                            'lock-mirror',
                            Icons.flip,
                            'Mirror',
                            online
                                ? () => _run(context, controller.mirror)
                                : null,
                          ),
                        ),
                        const SizedBox(width: Gap.m),
                        Expanded(
                          child: _big(
                            'lock-fit',
                            Icons.fit_screen,
                            'Fit',
                            online
                                ? () => _run(context, controller.fitView)
                                : null,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: Gap.m),
                    // Follows the TV's timer, also when another phone changes it.
                    ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) => _big(
                        'lock-pause',
                        controller.timer.isPaused
                            ? Icons.play_circle_outline
                            : Icons.pause_circle_outline,
                        controller.timer.isPaused
                            ? 'Resume timer'
                            : 'Pause timer',
                        online && controller.canPauseTimer
                            ? () => _run(context, controller.togglePauseTimer)
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Gap.m),
              SizedBox(
                height: 72,
                child: Semantics(
                  button: true,
                  label: 'Unlock. Press and hold.',
                  excludeSemantics: true,
                  child: FilledButton.icon(
                    key: const ValueKey('lock-unlock'),
                    onPressed: () {
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(
                            content: Text('Press and hold to unlock'),
                          ),
                        );
                    },
                    onLongPress: onUnlock,
                    icon: const Icon(Icons.lock_open),
                    label: const Text(
                      'Hold to unlock',
                      style: TextStyle(fontSize: 20),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
