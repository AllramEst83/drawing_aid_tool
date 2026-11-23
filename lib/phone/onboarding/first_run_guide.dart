import 'package:flutter/material.dart';

import '../theme/phone_theme.dart';

class _Step {
  const _Step(this.icon, this.title, this.text);
  final IconData icon;
  final String title;
  final String text;
}

const _steps = [
  _Step(
    Icons.tv,
    'Your TV is the picture frame',
    'Drawing Aid shows a reference image on the big screen. You draw on '
        'paper. This phone is the remote: it picks the image and moves it.',
  ),
  _Step(
    Icons.settings_remote,
    'Show the pairing code on the TV',
    'On the TV press Back, then Pair a phone.',
  ),
  _Step(
    Icons.qr_code_scanner,
    'Scan the QR code',
    'Point this phone at the QR code on the TV. You only do this once.',
  ),
];

/// Three screens: what the app does, how to open pairing on the TV, scan the
/// QR code. Skip is possible at every step; [onDone] runs on finish and skip.
class FirstRunGuide extends StatefulWidget {
  const FirstRunGuide({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<FirstRunGuide> createState() => _FirstRunGuideState();
}

class _FirstRunGuideState extends State<FirstRunGuide> {
  int _index = 0;

  bool get _last => _index == _steps.length - 1;

  @override
  Widget build(BuildContext context) {
    final step = _steps[_index];
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const ValueKey('guide-skip'),
                  onPressed: widget.onDone,
                  child: const Text('Skip'),
                ),
              ),
              const Spacer(),
              Center(
                child: Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(Radii.xl),
                  ),
                  child: Icon(step.icon, size: 56, color: scheme.primary),
                ),
              ),
              const SizedBox(height: Gap.xl),
              Text(
                step.title,
                textAlign: TextAlign.center,
                style: DarkroomText.display,
              ),
              const SizedBox(height: Gap.m),
              Text(
                step.text,
                textAlign: TextAlign.center,
                style: DarkroomText.body.copyWith(color: Neutral.i700),
              ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < _steps.length; i++)
                    Container(
                      margin: const EdgeInsets.all(4),
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i == _index
                            ? scheme.primary
                            : scheme.surfaceContainerHighest,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: Gap.l),
              Row(
                children: [
                  if (_index > 0)
                    Expanded(
                      child: OutlinedButton(
                        key: const ValueKey('guide-back'),
                        onPressed: () => setState(() => _index--),
                        child: const Text('Back'),
                      ),
                    ),
                  if (_index > 0) const SizedBox(width: Gap.m),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('guide-next'),
                      onPressed: _last
                          ? widget.onDone
                          : () => setState(() => _index++),
                      child: Text(_last ? 'Get started' : 'Next'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
