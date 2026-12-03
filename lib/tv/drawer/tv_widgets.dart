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
    this.danger = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool autofocus;
  final FocusNode? focusNode;
  final IconData? icon;

  /// Filled red: only on the final confirm of a destructive step.
  final bool danger;

  @override
  Widget build(BuildContext context) => TvFocusable(
    autofocus: autofocus,
    focusNode: focusNode,
    onTap: onTap,
    focusedColor: TvColors.focusFill,
    child: Container(
      constraints: const BoxConstraints(minHeight: 52),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(
        color: onTap == null
            ? TvColors.row
            : danger
            ? TvColors.dangerFill
            : (primary ? TvColors.accent : TvColors.row),
        borderRadius: BorderRadius.circular(14),
        border: primary || danger ? null : Border.all(color: TvColors.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 22),
            const SizedBox(width: 10),
          ],
          Text(
            label,
            style: TvText.item.copyWith(
              fontWeight: FontWeight.w600,
              color: onTap == null
                  ? TvColors.disabled
                  : danger
                  ? Colors.white
                  : primary
                  ? TvColors.onAccent
                  : TvColors.text,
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
    child: Text(text, style: TvText.title),
  );
}

/// Asks a yes/no question. Cancel is focused first so a stray OK press never
/// confirms a destructive action.
Future<bool> showTvConfirm(
  BuildContext context, {
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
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
      backgroundColor: TvColors.row,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: Container(
        width: 640,
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message, style: TvText.dialog),
            const SizedBox(height: 24),
            Row(
              children: [
                TvButton(
                  label: cancelLabel,
                  autofocus: true,
                  onTap: () => finish(ctx, false),
                ),
                const SizedBox(width: 12),
                TvButton(
                  label: confirmLabel,
                  danger: true,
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
