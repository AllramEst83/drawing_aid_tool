import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../timer_display.dart';
import '../library/library_sheet.dart';
import '../phone_controller.dart';
import '../theme/phone_theme.dart';
import 'tool_panel_registry.dart';

/// The Timer tab: stopwatch, gesture session and eye-rest reminder. The TV
/// runs the timer; this panel starts it, shows the same countdown (from the
/// absolute `endsAt` and the phone-to-TV clock offset) and controls it.
ToolPanel timerPanel() => ToolPanel(
  tab: ToolTab.timer,
  title: 'Timer',
  builder: (context, tools) => TimerPanel(tools: tools),
);

/// Asks before stopping a running timer. True when the user confirmed.
Future<bool> confirmStopTimer(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Stop the timer?'),
      content: const Text('The session ends. The image on the TV stays.'),
      actions: [
        TextButton(
          key: const ValueKey('timer-stop-cancel'),
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Keep going'),
        ),
        FilledButton(
          key: const ValueKey('timer-stop-confirm'),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Stop'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Pose lengths offered as chips, in seconds.
const kPoseChoices = [30, 60, 120, 300, 600];

/// Break lengths offered as chips, in seconds (0 is off).
const kBreakChoices = [0, 10, 30, 60];

/// Reminder intervals offered as chips, in minutes.
const kReminderChoices = [10, 20, 30, 60];

String _poseChipLabel(int s) => s < 60 ? '$s s' : '${s ~/ 60} min';

/// "1:30" style text for a custom pose length.
String _lengthLabel(int s) {
  if (s % 60 == 0) return '${s ~/ 60} min';
  if (s < 60) return '$s s';
  return '${s ~/ 60} min ${s % 60} s';
}

enum _Mode { stopwatch, gesture, reminder }

class TimerPanel extends StatefulWidget {
  const TimerPanel({super.key, required this.tools});

  final ToolPanelContext tools;

  @override
  State<TimerPanel> createState() => _TimerPanelState();
}

class _TimerPanelState extends State<TimerPanel> {
  _Mode _mode = _Mode.gesture;
  List<String> _ids = const [];
  String _source = '';
  int _poseSeconds = 60;
  bool _customPose = false;
  int _breakSeconds = 0;
  bool _shuffle = false;
  int _reminderChoice = 20;
  bool _busy = false;

  PhoneAppController get _c => widget.tools.controller;
  bool get _online => widget.tools.online;

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _guard(Future<bool> Function() run) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await run();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---- Choosing images ----

  void _setImages(List<String> ids, String source) {
    var list = ids;
    var text = source;
    if (list.length > kTimerMaxPlaylist) {
      list = list.sublist(0, kTimerMaxPlaylist);
      text = '$source (first $kTimerMaxPlaylist)';
    }
    setState(() {
      _ids = list;
      _source = text;
    });
  }

  Future<List<String>> _pageIds({
    required String view,
    String? albumId,
    required int limit,
  }) async {
    final out = <String>[];
    String? cursor;
    do {
      final before = out.length;
      final page = await _c.libraryList(
        view: view,
        albumId: albumId,
        cursor: cursor,
      );
      for (final i in page.items) {
        if (i.id.isNotEmpty && !out.contains(i.id)) out.add(i.id);
      }
      final next = page.next;
      // Stop when the TV gave nothing new or the cursor does not move.
      if (next == cursor || before == out.length) break;
      cursor = next;
    } while (cursor != null && out.length < limit);
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  Future<void> _chooseAlbum() async {
    try {
      final albums = await _c.libraryAlbums();
      if (!mounted) return;
      final choice = await showDialog<LibraryAlbum>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Use an album'),
          children: [
            if (albums.isEmpty)
              const Padding(
                padding: EdgeInsets.all(Gap.l),
                child: Text('No albums yet. Make one in the library.'),
              ),
            for (final a in albums)
              SimpleDialogOption(
                key: ValueKey('timer-album-${a.id}'),
                onPressed: () => Navigator.pop(ctx, a),
                child: Text('${a.name} (${a.count})'),
              ),
          ],
        ),
      );
      if (choice == null) return;
      final ids = await _pageIds(
        view: 'album',
        albumId: choice.id,
        limit: kTimerMaxPlaylist,
      );
      if (ids.isEmpty) {
        _toast('That album is empty');
        return;
      }
      if (!mounted) return;
      _setImages(ids, 'Album "${choice.name}"');
    } catch (_) {
      _toast("Couldn't load the album. Try again.");
    }
  }

  Future<void> _chooseRecent() async {
    try {
      final ids = await _pageIds(view: 'recent', limit: 20);
      if (ids.isEmpty) {
        _toast('No images yet. Add some first.');
        return;
      }
      if (!mounted) return;
      _setImages(ids, '${ids.length} recent images');
    } catch (_) {
      _toast("Couldn't load the images. Try again.");
    }
  }

  Future<void> _chooseLibrary() async {
    final ids = await showLibraryPicker(context, _c);
    if (ids == null || ids.isEmpty || !mounted) return;
    _setImages(ids, '${ids.length} selected');
  }

  Future<void> _askCustomPose() async {
    final seconds = await showDialog<int>(
      context: context,
      builder: (ctx) => _CustomPoseDialog(initial: _poseSeconds),
    );
    if (seconds == null) return;
    setState(() {
      _poseSeconds = seconds;
      _customPose = !kPoseChoices.contains(seconds);
    });
  }

  // ---- Actions ----

  Future<void> _startSession() => _guard(() async {
    final ok = await _c.startGesture(
      playlist: _ids,
      seconds: _poseSeconds,
      breakSeconds: _breakSeconds,
      shuffle: _shuffle,
    );
    if (!ok) _toast("Couldn't start the session. Try again.");
    return ok;
  });

  Future<void> _stop() async {
    if (!await confirmStopTimer(context)) return;
    await _guard(_c.stopTimer);
  }

  // ---- Build ----

  @override
  Widget build(BuildContext context) {
    final t = _c.timer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (t.isRunning) ..._running(context, t) else ..._idle(context),
        const Divider(height: Gap.xl),
        _reminderSection(context, t),
      ],
    );
  }

  Widget _readout(BuildContext context, {required String keyName}) {
    final big = DarkroomText.timer;
    return ValueListenableBuilder<int>(
      valueListenable: _c.timerTick,
      builder: (context, _, _) {
        final t = _c.timer;
        final ms = timerDisplayMs(t, _c.tvNowMs()) ?? 0;
        return Text(
          formatClock(ms, countdown: t.isGesture),
          key: ValueKey(keyName),
          textAlign: TextAlign.center,
          style: big,
        );
      },
    );
  }

  List<Widget> _running(BuildContext context, TimerState t) {
    final theme = Theme.of(context);
    final done = t.phase == TimerState.phaseDone;
    final onBreak = t.phase == TimerState.phaseBreak;
    final pose = 'Pose ${t.index + 1} of ${t.poseCount}';
    final paused = t.isPaused;
    return [
      if (t.isGesture)
        Text(
          done
              ? 'Session complete'
              : onBreak
              ? 'Break, next: ${pose.toLowerCase()}'
              : pose,
          key: const ValueKey('timer-pose-label'),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium,
        )
      else
        Text(
          'Stopwatch',
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium,
        ),
      const SizedBox(height: Gap.s),
      if (!done) _readout(context, keyName: 'timer-remaining'),
      if (paused)
        Text(
          'Paused',
          key: const ValueKey('timer-paused-label'),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleSmall,
        ),
      const SizedBox(height: Gap.m),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: Gap.s,
        runSpacing: Gap.s,
        children: [
          if (!done)
            FilledButton.tonalIcon(
              key: const ValueKey('timer-toggle-pause'),
              onPressed: _online && !_busy
                  ? () => _guard(_c.togglePauseTimer)
                  : null,
              icon: Icon(paused ? Icons.play_arrow : Icons.pause),
              label: Text(paused ? 'Resume' : 'Pause'),
            ),
          if (t.isGesture && !done)
            OutlinedButton.icon(
              key: const ValueKey('timer-skip'),
              onPressed: _online && !_busy ? () => _guard(_c.skipPose) : null,
              icon: const Icon(Icons.skip_next),
              label: const Text('Skip'),
            ),
          if (t.isStopwatch)
            OutlinedButton.icon(
              key: const ValueKey('timer-reset'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
                side: BorderSide(color: Theme.of(context).colorScheme.error),
              ),
              onPressed: _online && !_busy ? () => _guard(_c.stopTimer) : null,
              icon: const Icon(Icons.restart_alt),
              label: const Text('Reset'),
            )
          else
            OutlinedButton.icon(
              key: const ValueKey('timer-stop'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
                side: BorderSide(color: Theme.of(context).colorScheme.error),
              ),
              onPressed: _online && !_busy ? _stop : null,
              icon: const Icon(Icons.stop),
              label: const Text('Stop'),
            ),
        ],
      ),
    ];
  }

  List<Widget> _idle(BuildContext context) => [
    SegmentedButton<_Mode>(
      key: const ValueKey('timer-modes'),
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: _Mode.stopwatch, label: Text('Stopwatch')),
        ButtonSegment(value: _Mode.gesture, label: Text('Gesture')),
        ButtonSegment(value: _Mode.reminder, label: Text('Eye rest')),
      ],
      selected: {_mode},
      onSelectionChanged: (s) => setState(() => _mode = s.first),
    ),
    const SizedBox(height: Gap.l),
    switch (_mode) {
      _Mode.stopwatch => _stopwatchIdle(context),
      _Mode.gesture => _gestureIdle(context),
      _Mode.reminder => Text(
        'The TV shows "Rest your eyes" every few minutes. Set it below.',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    },
  ];

  Widget _stopwatchIdle(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('0:00', textAlign: TextAlign.center, style: DarkroomText.timer),
      const SizedBox(height: Gap.m),
      FilledButton.icon(
        key: const ValueKey('timer-start-stopwatch'),
        onPressed: _online && !_busy ? () => _guard(_c.startStopwatch) : null,
        icon: const Icon(Icons.play_arrow),
        label: const Text('Start'),
      ),
    ],
  );

  Widget _gestureIdle(BuildContext context) {
    final theme = Theme.of(context);
    Widget chipRow(List<Widget> chips) =>
        Wrap(spacing: Gap.s, runSpacing: Gap.xs, children: chips);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Images', style: theme.textTheme.titleSmall),
        const SizedBox(height: Gap.xs),
        Wrap(
          spacing: Gap.s,
          runSpacing: Gap.s,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('timer-src-album'),
              onPressed: _online ? _chooseAlbum : null,
              icon: const Icon(Icons.photo_album),
              label: const Text('Album'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('timer-src-recent'),
              onPressed: _online ? _chooseRecent : null,
              icon: const Icon(Icons.history),
              label: const Text('Recent'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('timer-src-library'),
              onPressed: _online ? _chooseLibrary : null,
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Choose...'),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.s),
          child: Text(
            _ids.isEmpty
                ? 'No images chosen yet'
                : '${_ids.length} images: '
                      '$_source',
            key: const ValueKey('timer-source-summary'),
            style: theme.textTheme.bodyMedium,
          ),
        ),
        Text('Time per pose', style: theme.textTheme.titleSmall),
        chipRow([
          for (final s in kPoseChoices)
            ChoiceChip(
              key: ValueKey('pose-chip-$s'),
              label: Text(_poseChipLabel(s)),
              selected: !_customPose && _poseSeconds == s,
              onSelected: (_) => setState(() {
                _poseSeconds = s;
                _customPose = false;
              }),
            ),
          ChoiceChip(
            key: const ValueKey('pose-chip-custom'),
            label: Text(_customPose ? _lengthLabel(_poseSeconds) : 'Custom'),
            selected: _customPose,
            onSelected: (_) => _askCustomPose(),
          ),
        ]),
        SwitchListTile(
          key: const ValueKey('timer-shuffle'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Shuffle'),
          value: _shuffle,
          onChanged: (v) => setState(() => _shuffle = v),
        ),
        Text('Break between poses', style: theme.textTheme.titleSmall),
        chipRow([
          for (final s in kBreakChoices)
            ChoiceChip(
              key: ValueKey('break-chip-$s'),
              label: Text(s == 0 ? 'Off' : '$s s'),
              selected: _breakSeconds == s,
              onSelected: (_) => setState(() => _breakSeconds = s),
            ),
        ]),
        const SizedBox(height: Gap.l),
        FilledButton.icon(
          key: const ValueKey('timer-start-session'),
          onPressed: _online && !_busy && _ids.isNotEmpty
              ? _startSession
              : null,
          icon: const Icon(Icons.play_arrow),
          label: const Text('Start session'),
        ),
      ],
    );
  }

  Widget _reminderSection(BuildContext context, TimerState t) {
    final on = t.remindEveryMin > 0;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const ValueKey('timer-reminder-switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Eye-rest reminder'),
          subtitle: Text(
            on
                ? 'Every ${t.remindEveryMin} min the TV says "Rest your eyes"'
                : 'Off',
          ),
          value: on,
          onChanged: _online && !_busy
              ? (v) => _guard(() => _c.setReminder(v ? _reminderChoice : 0))
              : null,
        ),
        Wrap(
          spacing: Gap.s,
          runSpacing: Gap.xs,
          children: [
            for (final m in kReminderChoices)
              ChoiceChip(
                key: ValueKey('reminder-chip-$m'),
                label: Text('$m min'),
                selected: on ? t.remindEveryMin == m : _reminderChoice == m,
                onSelected: _online && !_busy
                    ? (_) {
                        setState(() => _reminderChoice = m);
                        if (on) _guard(() => _c.setReminder(m));
                      }
                    : null,
              ),
          ],
        ),
        if (!on)
          Padding(
            padding: const EdgeInsets.only(top: Gap.xs),
            child: Text(
              'Choose a time, then switch it on.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: Gap.s),
          child: Row(
            children: [
              Icon(
                Icons.self_improvement,
                size: 18,
                color: DarkroomColors.dark.rest,
              ),
              const SizedBox(width: Gap.xs),
              Expanded(
                child: Text(
                  'Rest reminders use lavender on the TV and the phone.',
                  key: const ValueKey('timer-rest-note'),
                  style: DarkroomText.caption.copyWith(
                    color: DarkroomColors.dark.rest,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Asks for a pose length in seconds (5 to 3600).
class _CustomPoseDialog extends StatefulWidget {
  const _CustomPoseDialog({required this.initial});

  final int initial;

  @override
  State<_CustomPoseDialog> createState() => _CustomPoseDialogState();
}

class _CustomPoseDialogState extends State<_CustomPoseDialog> {
  late final TextEditingController _text = TextEditingController(
    text: '${widget.initial}',
  );
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Pose length in seconds'),
    content: TextField(
      key: const ValueKey('pose-custom-field'),
      controller: _text,
      autofocus: true,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      decoration: InputDecoration(
        helperText: '5 to 3600 seconds',
        errorText: _error,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('pose-custom-ok'),
        onPressed: () {
          final n = int.tryParse(_text.text);
          if (n != null && TimerState.validPoseSeconds(n)) {
            Navigator.pop(context, n);
          } else {
            setState(() => _error = 'Enter 5 to 3600 seconds');
          }
        },
        child: const Text('Use'),
      ),
    ],
  );
}
