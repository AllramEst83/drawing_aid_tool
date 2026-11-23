import 'dart:async';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../timer_display.dart';
import '../settings/tv_settings.dart';
import '../tv_theme.dart';
import 'scene_module.dart';

/// How long the eye-rest banner stays up.
const kReminderBannerTime = Duration(seconds: 10);

/// How long the end-of-pose flash lasts.
const kPoseFlashTime = Duration(milliseconds: 400);

/// What the session timer puts on the viewer: the corner timer, the break
/// screen, "Session complete", the eye-rest banner and the end-of-pose
/// flash. Times come from the absolute `endsAt` of `Scene.timer` and the
/// module's clock; one display ticker (no polling) re-arms itself for the next
/// second.
class TvTimerOverlay extends StatefulWidget {
  const TvTimerOverlay({
    super.key,
    required this.module,
    required this.settings,
    this.playAlert,
  });

  final SceneModule module;
  final TvSettingsController settings;

  /// The end-of-pose sound; the system alert sound when null.
  final VoidCallback? playAlert;

  @override
  State<TvTimerOverlay> createState() => _TvTimerOverlayState();
}

class _TvTimerOverlayState extends State<TvTimerOverlay> {
  late final SecondTicker _ticker = SecondTicker(
    delay: () => msUntilNextSecond(_timer, widget.module.nowMs),
    onTick: () {
      if (mounted) setState(() {});
    },
  );
  Timer? _bannerTimer;
  Timer? _flashTimer;
  bool _banner = false;
  bool _flash = false;
  int _poseEnds = 0;
  int _reminders = 0;

  TimerState get _timer => widget.module.sceneState.value.timer;

  @override
  void initState() {
    super.initState();
    _poseEnds = widget.module.poseEnded.value;
    _reminders = widget.module.reminderFired.value;
    widget.module.sceneState.addListener(_onScene);
    widget.module.poseEnded.addListener(_onPoseEnded);
    widget.module.reminderFired.addListener(_onReminder);
    _ticker.rearm();
  }

  @override
  void dispose() {
    widget.module.sceneState.removeListener(_onScene);
    widget.module.poseEnded.removeListener(_onPoseEnded);
    widget.module.reminderFired.removeListener(_onReminder);
    _ticker.dispose();
    _bannerTimer?.cancel();
    _flashTimer?.cancel();
    super.dispose();
  }

  void _onScene() {
    _ticker.rearm();
    if (mounted) setState(() {});
  }

  void _onPoseEnded() {
    if (widget.module.poseEnded.value == _poseEnds) return;
    _poseEnds = widget.module.poseEnded.value;
    switch (widget.settings.value.endOfPose) {
      case EndOfPose.flash:
        _flashTimer?.cancel();
        setState(() => _flash = true);
        _flashTimer = Timer(kPoseFlashTime, () {
          if (mounted) setState(() => _flash = false);
        });
      case EndOfPose.sound:
        try {
          (widget.playAlert ?? () => SystemSound.play(SystemSoundType.alert))();
        } catch (_) {
          // No sound is not worth a crash.
        }
      case EndOfPose.none:
        break;
    }
  }

  void _onReminder() {
    if (widget.module.reminderFired.value == _reminders) return;
    _reminders = widget.module.reminderFired.value;
    _bannerTimer?.cancel();
    setState(() => _banner = true);
    _bannerTimer = Timer(kReminderBannerTime, () {
      if (mounted) setState(() => _banner = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = _timer;
    final now = widget.module.nowMs;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (t.isGesture && t.phase == TimerState.phaseBreak)
          _BreakScreen(timer: t, nowMs: now)
        else if (t.isRunning && t.phase != TimerState.phaseDone)
          _CornerTimer(timer: t, nowMs: now),
        if (t.isGesture && t.phase == TimerState.phaseDone)
          const _CompleteCard(),
        if (_banner) const _ReminderBanner(),
        if (_flash) const _PoseFlash(),
      ],
    );
  }
}

String _poseLabel(TimerState t) => 'Pose ${t.index + 1} of ${t.poseCount}';

class _CornerTimer extends StatelessWidget {
  const _CornerTimer({required this.timer, required this.nowMs});

  final TimerState timer;
  final int nowMs;

  @override
  Widget build(BuildContext context) {
    final t = timer;
    final ms = timerDisplayMs(t, nowMs) ?? 0;
    final total = t.poseSeconds * 1000;
    final progress = t.isGesture && total > 0
        ? (1 - ms / total).clamp(0.0, 1.0)
        : null;
    return Positioned(
      top: 24,
      right: 24,
      child: IgnorePointer(
        child: Container(
          key: const ValueKey('timer-corner'),
          width: 220,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(
            color: const Color(0xCC000000),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (t.isPaused) ...[
                    const Icon(
                      Icons.pause,
                      key: ValueKey('timer-paused'),
                      color: TvColors.warn,
                      size: 36,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      formatClock(ms, countdown: t.isGesture),
                      key: const ValueKey('timer-time'),
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontSize: 44,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              if (t.isGesture)
                Text(
                  _poseLabel(t),
                  key: const ValueKey('timer-pose'),
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontSize: 22, color: TvColors.textMid),
                ),
              if (progress != null) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    key: const ValueKey('timer-progress'),
                    value: progress,
                    minHeight: 4,
                    color: TvColors.focusRing,
                    backgroundColor: TvColors.hairline,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BreakScreen extends StatelessWidget {
  const _BreakScreen({required this.timer, required this.nowMs});

  final TimerState timer;
  final int nowMs;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ColoredBox(
      key: const ValueKey('break-screen'),
      color: TvColors.canvas,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.self_improvement,
                size: 96,
                color: TvColors.rest,
              ),
              const SizedBox(height: 16),
              const Text(
                'Break',
                style: TextStyle(fontSize: 56, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 24),
              Text(
                'Next pose in '
                '${formatClock(timer.remainingMs(nowMs) ?? 0, countdown: true)}',
                key: const ValueKey('break-countdown'),
                style: const TextStyle(fontSize: 40, color: TvColors.textMid),
              ),
              const SizedBox(height: 8),
              Text(
                _poseLabel(timer),
                key: const ValueKey('break-pose'),
                style: const TextStyle(fontSize: 28, color: TvColors.textMid),
              ),
              if (timer.isPaused)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: Icon(Icons.pause, size: 48, color: TvColors.warn),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _CompleteCard extends StatelessWidget {
  const _CompleteCard();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Center(
      child: Container(
        key: const ValueKey('session-complete'),
        padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 28),
        decoration: BoxDecoration(
          color: TvColors.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: TvColors.hairline, width: 2),
        ),
        child: const Text(
          'Session complete',
          style: TextStyle(fontSize: 48, fontWeight: FontWeight.w800),
        ),
      ),
    ),
  );
}

class _ReminderBanner extends StatelessWidget {
  const _ReminderBanner();

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    bottom: 96,
    child: IgnorePointer(
      child: Center(
        child: Container(
          key: const ValueKey('reminder-banner'),
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 18),
          decoration: BoxDecoration(
            color: TvColors.veil,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: TvColors.rest, width: 2),
          ),
          child: const Text(
            'Rest your eyes for 20 seconds',
            style: TextStyle(fontSize: 34, color: Colors.white),
          ),
        ),
      ),
    ),
  );
}

class _PoseFlash extends StatelessWidget {
  const _PoseFlash();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      key: const ValueKey('pose-flash'),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.white, width: 40),
      ),
    ),
  );
}
