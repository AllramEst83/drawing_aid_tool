import 'package:flutter/material.dart';

import '../tv_theme.dart';

/// A filled or outlined D-pad button used across the drawer panels.
class TvButton extends StatelessWidget {
  const TvButton({
    super.key,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.autofocus = false,
    this.focusNode,
    this.icon,
  });

  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool autofocus;
  final FocusNode? focusNode;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => TvFocusable(
    autofocus: autofocus,
    focusNode: focusNode,
    onTap: onTap,
    focusedColor: TvColors.focusFill,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
      decoration: BoxDecoration(
        color: onTap == null
            ? TvColors.surfaceHi
            : (primary ? TvColors.primary : TvColors.surfaceHi),
        borderRadius: BorderRadius.circular(12),
        border: primary ? null : Border.all(color: TvColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 24),
            const SizedBox(width: 10),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: onTap == null ? TvColors.mist : null,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Panel heading.
class TvPanelTitle extends StatelessWidget {
  const TvPanelTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Text(
      text,
      style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
    ),
  );
}

/// Asks a yes/no question. Cancel is focused first so a stray OK press never
/// confirms a destructive action.
Future<bool> showTvConfirm(
  BuildContext context, {
  required String message,
  required String confirmLabel,
}) async {
  // Key repeat on OK must pop only once, or it removes the route below.
  var done = false;
  void finish(BuildContext ctx, bool value) {
    if (done) return;
    done = true;
    Navigator.of(ctx).pop(value);
  }

  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: TvColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: TvColors.border, width: 2),
      ),
      child: Container(
        width: 640,
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message, style: const TextStyle(fontSize: 26)),
            const SizedBox(height: 24),
            Row(
              children: [
                TvButton(
                  label: 'Cancel',
                  autofocus: true,
                  onTap: () => finish(ctx, false),
                ),
                const SizedBox(width: 12),
                TvButton(
                  label: confirmLabel,
                  primary: true,
                  onTap: () => finish(ctx, true),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  return result ?? false;
}
