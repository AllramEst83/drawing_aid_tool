import 'package:flutter/material.dart';

import '../remote/remote_shortcuts.dart';
import '../tv_theme.dart';

/// Lists the remote's viewer shortcuts (drawer, under Settings).
class RemoteShortcutsPanel extends StatelessWidget {
  const RemoteShortcutsPanel({super.key});

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    key: const ValueKey('remote-shortcuts'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Remote shortcuts',
          style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        const Text(
          'On the image, with the drawer closed.',
          style: TextStyle(fontSize: 20, color: TvColors.textMid),
        ),
        const SizedBox(height: 16),
        for (final r in kRemoteShortcuts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 170,
                  child: Text(
                    r.keyText,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(r.text, style: const TextStyle(fontSize: 20)),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
