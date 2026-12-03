import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../images/uploader.dart';
import '../library/library_sheet.dart';
import '../library/manage_sheet.dart';
import '../phone_controller.dart';
import '../scenes/scenes_sheet.dart';
import '../theme/phone_theme.dart';
import 'layers_section.dart';
import 'tool_panel_registry.dart';

/// The Image tab: open the library, add from the gallery or camera, watch the
/// uploads.
ToolPanel imagePanel({ImagePicker? picker}) {
  final p = picker ?? ImagePicker();
  return ToolPanel(
    tab: ToolTab.image,
    title: 'Image',
    builder: (context, tools) => ImagePanel(tools: tools, picker: p),
  );
}

class ImagePanel extends StatelessWidget {
  const ImagePanel({super.key, required this.tools, required this.picker});

  final ToolPanelContext tools;
  final ImagePicker picker;

  PhoneAppController get _c => tools.controller;

  void _toast(BuildContext context, String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _pickGallery(BuildContext context) async {
    try {
      final files = await picker.pickMultiImage();
      if (files.isNotEmpty) {
        _c.uploader.add(files.map(PickedUploadSource.new));
      }
    } catch (_) {
      if (context.mounted) _toast(context, "Couldn't open the gallery");
    }
  }

  Future<void> _pickCamera(BuildContext context) async {
    try {
      final file = await picker.pickImage(source: ImageSource.camera);
      if (file != null) _c.uploader.add([PickedUploadSource(file)]);
    } catch (_) {
      if (context.mounted) _toast(context, "Couldn't open the camera");
    }
  }

  /// Three equal actions; they stack one per line at large text sizes.
  Widget _equalActions(BuildContext context, List<Widget> actions) =>
      LayoutBuilder(
        builder: (context, box) {
          final big = MediaQuery.textScalerOf(context).scale(1) > 1.3;
          final per = big ? 1 : actions.length;
          final w = (box.maxWidth - Gap.s * (per - 1)) / per;
          return Wrap(
            spacing: Gap.s,
            runSpacing: Gap.s,
            children: [for (final a in actions) SizedBox(width: w, child: a)],
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final enabled = tools.online;
    return ListenableBuilder(
      listenable: _c.uploader,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _equalActions(context, [
            FilledButton.tonalIcon(
              key: const ValueKey('open-library'),
              onPressed: enabled
                  ? () => showLibrarySheet(
                      context,
                      _c,
                      onAdd: () => _pickGallery(context),
                    )
                  : null,
              icon: const Icon(Icons.collections),
              label: const Text('Library'),
            ),
            FilledButton.tonalIcon(
              key: const ValueKey('add-gallery'),
              onPressed: enabled ? () => _pickGallery(context) : null,
              icon: const Icon(Icons.photo_library),
              label: const Text('Add images'),
            ),
            FilledButton.tonalIcon(
              key: const ValueKey('add-camera'),
              onPressed: enabled ? () => _pickCamera(context) : null,
              icon: const Icon(Icons.photo_camera),
              label: const Text('Camera'),
            ),
          ]),
          LayersSection(controller: _c, online: enabled),
          if (_c.isOwner)
            ListTile(
              key: const ValueKey('open-manage'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.storage_outlined),
              title: const Text('Manage storage'),
              subtitle: const Text('See what the TV holds and delete images'),
              trailing: const Icon(Icons.chevron_right),
              enabled: enabled,
              onTap: enabled ? () => showManageSheet(context, _c) : null,
            ),
          ListTile(
            key: const ValueKey('open-scenes'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.bookmarks_outlined),
            title: const Text('Saved scenes'),
            subtitle: const Text('Save, load and delete named scenes'),
            trailing: const Icon(Icons.chevron_right),
            enabled: enabled,
            onTap: enabled ? () => showScenesSheet(context, _c) : null,
          ),
          for (final item in _c.uploader.items)
            _UploadRow(item: item, uploader: _c.uploader, controller: _c),
        ],
      ),
    );
  }
}

class _UploadRow extends StatelessWidget {
  const _UploadRow({
    required this.item,
    required this.uploader,
    required this.controller,
  });

  final PhoneAppController controller;
  final UploadItem item;
  final ImageUploader uploader;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: item,
    builder: (context, _) {
      final Widget trailing;
      switch (item.status) {
        case UploadStatus.failed:
          if (item.libraryFull && controller.isOwner) {
            trailing = TextButton(
              key: const ValueKey('upload-remove-oldest'),
              onPressed: () async {
                final deleted = await runLibraryCleanup(context, controller);
                if (deleted != null && deleted.isNotEmpty) {
                  uploader.retry(item);
                }
              },
              child: const Text('Remove oldest unused'),
            );
          } else if (item.libraryFull) {
            trailing = const Text('Ask the owner to free space');
          } else {
            trailing = TextButton(
              onPressed: () => uploader.retry(item),
              child: const Text('Try again'),
            );
          }
        case UploadStatus.done:
          trailing = Text(item.alreadyOnTv ? 'Already on TV' : 'Sent');
        case UploadStatus.waiting:
          trailing = const Text('Waiting');
        case UploadStatus.preparing:
          trailing = const Text('Preparing');
        case UploadStatus.uploading:
          trailing = Text('${(item.progress * 100).round()}%');
      }
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(item.name, overflow: TextOverflow.ellipsis),
        subtitle: item.status == UploadStatus.failed
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const UploadBar(status: UploadStatus.failed, value: 1),
                  const SizedBox(height: Gap.xs),
                  Text(
                    item.error ?? ImageUploader.failedMessage,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              )
            : UploadBar(
                status: item.status,
                value: item.status == UploadStatus.uploading
                    ? item.progress
                    : (item.status == UploadStatus.done ? 1 : null),
              ),
        trailing: trailing,
      );
    },
  );
}

/// An upload's progress bar: 6dp with rounded ends. The track is the same grey
/// as the storage bar; the fill is the progress accent, green when done and the
/// error colour when failed. A null [value] is the moving bar for waiting and
/// preparing.
class UploadBar extends StatelessWidget {
  const UploadBar({super.key, required this.status, required this.value});

  /// Height of the bar.
  static const double height = 6;

  final UploadStatus status;
  final double? value;

  /// The fill colour for [status].
  static Color fillFor(BuildContext context, UploadStatus status) =>
      switch (status) {
        UploadStatus.done =>
          Theme.of(context).extension<DarkroomColors>()?.ok ??
              DarkroomColors.dark.ok,
        UploadStatus.failed => Theme.of(context).colorScheme.error,
        _ => kProgressFill,
      };

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height / 2),
    child: LinearProgressIndicator(
      key: const ValueKey('upload-bar'),
      minHeight: height,
      value: value,
      backgroundColor: Neutral.i300,
      color: fillFor(context, status),
      borderRadius: BorderRadius.circular(height / 2),
    ),
  );
}
