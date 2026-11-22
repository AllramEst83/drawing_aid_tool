import 'dart:async';

import 'package:flutter/material.dart';

import '../../lan/protocol.dart';
import '../../tv/server/hub_module.dart';
import '../phone_controller.dart';
import '../theme/phone_theme.dart';

/// Opens the saved scenes as a bottom sheet: save the current scene under a
/// name, load one, delete one (owner only).
Future<void> showScenesSheet(
  BuildContext context,
  PhoneAppController controller,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (ctx) => FractionallySizedBox(
    heightFactor: 0.8,
    child: ScenesSheet(
      controller: controller,
      onLoaded: () {
        if (ctx.mounted && (ModalRoute.of(ctx)?.isCurrent ?? false)) {
          Navigator.pop(ctx);
        }
      },
    ),
  ),
);

class ScenesSheet extends StatefulWidget {
  const ScenesSheet({super.key, required this.controller, this.onLoaded});

  final PhoneAppController controller;

  /// Called after a scene was loaded on the TV.
  final VoidCallback? onLoaded;

  @override
  State<ScenesSheet> createState() => _ScenesSheetState();
}

class _ScenesSheetState extends State<ScenesSheet> {
  final _name = TextEditingController();
  List<SavedSceneInfo>? _scenes;
  bool _failed = false;
  bool _busy = false;

  PhoneAppController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.scenesRevision.addListener(_reload);
    _c.addListener(_rebuild);
    _name.addListener(() => setState(() {}));
    unawaited(_reload());
  }

  @override
  void dispose() {
    _c.scenesRevision.removeListener(_reload);
    _c.removeListener(_rebuild);
    _name.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  int _reloadSeq = 0;

  Future<void> _reload() async {
    final mine = ++_reloadSeq;
    try {
      final list = await _c.listScenes();
      if (!mounted || mine != _reloadSeq) return;
      setState(() {
        _scenes = list;
        _failed = false;
      });
    } catch (_) {
      if (mounted && mine == _reloadSeq) setState(() => _failed = true);
    }
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  String _why(Object e, String fallback) =>
      e is HubError && (e.message ?? '').isNotEmpty ? e.message! : fallback;

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<bool> _confirmReplace(String name) => _confirm(
    'Replace "$name"?',
    'A saved scene with this name exists. It will be replaced.',
    'Replace',
  );

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _busy) return;
    final exists = _scenes?.any((s) => s.name == name) ?? false;
    if (exists && !await _confirmReplace(name)) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      try {
        await _c.saveScene(name, overwrite: exists);
      } on HubError catch (e) {
        if (e.code != HubErrorCode.conflict || exists) rethrow;
        if (!mounted || !await _confirmReplace(name)) return;
        await _c.saveScene(name, overwrite: true);
      }
      if (!mounted) return;
      _name.clear();
      _say('Saved "$name"');
      await _reload();
    } catch (e) {
      _say(_why(e, "Couldn't save the scene"));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load(SavedSceneInfo s) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final same = await _c.loadScene(s.id);
      if (same) _say('Already showing this scene');
      widget.onLoaded?.call();
    } catch (e) {
      _say(_why(e, "Couldn't load the scene"));
      await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(SavedSceneInfo s) async {
    if (_busy) return;
    if (!await _confirm(
      'Delete "${s.name}"?',
      'This saved scene is removed from the TV for everyone.',
      'Delete',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await _c.deleteScene(s.id);
      await _reload();
    } on HubError catch (e) {
      if (e.code == HubErrorCode.notFound) {
        await _reload();
      } else {
        _say(_why(e, "Couldn't delete the scene"));
      }
    } catch (_) {
      _say("Couldn't delete the scene");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scenes = _scenes;
    final canSave =
        _c.scene.imageId != null && _name.text.trim().isNotEmpty && !_busy;
    return Padding(
      padding: const EdgeInsets.all(Gap.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Saved scenes', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: Gap.s),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('scene-name'),
                  controller: _name,
                  maxLength: 40,
                  decoration: const InputDecoration(
                    labelText: 'Name for this scene',
                    counterText: '',
                  ),
                  onSubmitted: (_) => unawaited(_save()),
                ),
              ),
              const SizedBox(width: Gap.s),
              FilledButton(
                key: const ValueKey('scene-save'),
                onPressed: canSave ? () => unawaited(_save()) : null,
                child: const Text('Save'),
              ),
            ],
          ),
          if (_c.scene.imageId == null)
            const Padding(
              padding: EdgeInsets.only(top: Gap.s),
              child: Text('Show an image first to save a scene.'),
            ),
          const SizedBox(height: Gap.s),
          Expanded(
            child: _failed
                ? Center(
                    child: TextButton(
                      onPressed: _reload,
                      child: const Text("Couldn't load scenes. Try again"),
                    ),
                  )
                : scenes == null
                ? const Center(child: CircularProgressIndicator())
                : scenes.isEmpty
                ? const Center(child: Text('No saved scenes yet'))
                : ListView(
                    children: [
                      for (final s in scenes)
                        ListTile(
                          key: ValueKey('scene-${s.id}'),
                          title: Text(s.name, overflow: TextOverflow.ellipsis),
                          subtitle: s.missing
                              ? const Text('Its image is no longer on the TV')
                              : null,
                          onTap: s.missing || _busy ? null : () => _load(s),
                          trailing: _c.isOwner
                              ? IconButton(
                                  key: ValueKey('scene-delete-${s.id}'),
                                  tooltip: 'Delete',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: _busy ? null : () => _delete(s),
                                )
                              : null,
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
