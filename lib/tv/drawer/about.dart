import 'package:flutter/material.dart';

import '../display_report.dart';
import '../library/image_store.dart';
import '../server/hub_server.dart';
import '../tv_theme.dart';
import 'tv_widgets.dart';

/// Installed version as the drawer needs it.
class AppVersion {
  const AppVersion(this.name, this.code);
  final String name;
  final int code;
  @override
  String toString() => '$name ($code)';
}

/// Version, address, hub id, library usage and licences.
class AboutPanel extends StatefulWidget {
  const AboutPanel({
    super.key,
    required this.server,
    required this.images,
    required this.version,
    required this.lanResolver,
  });

  final HubServer server;
  final ImageStore images;
  final Future<AppVersion> Function() version;
  final Future<String?> Function() lanResolver;

  @override
  State<AboutPanel> createState() => _AboutPanelState();
}

class _AboutPanelState extends State<AboutPanel> {
  late final Future<List<(String, String)>> _rows = _load();

  Future<List<(String, String)>> _load() async {
    Future<T> safe<T>(Future<T> Function() f, T fallback) async {
      try {
        return await f();
      } catch (_) {
        return fallback;
      }
    }

    final v = await safe<AppVersion?>(widget.version, null);
    final host = await safe<String?>(widget.lanResolver, null);
    final stats = await safe<LibraryStats?>(widget.images.stats, null);
    final mb = stats == null ? 0 : stats.bytes / (1024 * 1024);
    return [
      ('Version', v == null ? 'unknown' : '${v.name} (code ${v.code})'),
      (
        'Address',
        host == null ? 'Not connected to Wi-Fi' : '$host:${widget.server.port}',
      ),
      ('Hub id', widget.server.hubId),
      ('Screen', DisplayReport.read()?.summary ?? 'unknown'),
      (
        'Library',
        stats == null
            ? 'unknown'
            : '${stats.count} images, ${mb.toStringAsFixed(1)} MB used',
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const TvPanelTitle('About'),
      FutureBuilder<List<(String, String)>>(
        future: _rows,
        builder: (context, snap) {
          final rows = snap.data;
          if (rows == null) {
            return const Text('Loading...', style: TextStyle(fontSize: 22));
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (k, v) in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '$k: ',
                          style: const TextStyle(color: TvColors.textMid),
                        ),
                        TextSpan(text: v),
                      ],
                    ),
                    style: const TextStyle(fontSize: 22),
                  ),
                ),
            ],
          );
        },
      ),
      const SizedBox(height: 16),
      TvButton(
        label: 'Licences',
        autofocus: true,
        onTap: () =>
            showLicensePage(context: context, applicationName: 'Drawing Aid'),
      ),
    ],
  );
}
