import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../server/hub_server.dart';
import '../tv_theme.dart';

/// TV pairing dialog: a QR code (scan = paired) beside a 4-digit PIN and the
/// TV address. Credentials rotate every 120 s while the dialog is open and the
/// QR code is never shown anywhere else.
class TvPairDialog extends StatefulWidget {
  const TvPairDialog({super.key, required this.server, required this.lanHost});

  final HubServer server;
  final String? lanHost;

  @override
  State<TvPairDialog> createState() => _TvPairDialogState();
}

class _TvPairDialogState extends State<TvPairDialog> {
  Timer? _ticker;
  StreamSubscription<Object>? _pairedSub;

  @override
  void initState() {
    super.initState();
    widget.server.openPairingSession();
    // A phone finished pairing: the dialog has done its job, close it.
    _pairedSub = widget.server.onDevicePaired.listen((_) {
      if (!mounted) return;
      _pairedSub?.cancel();
      _pairedSub = null;
      Navigator.of(context).maybePop();
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final creds = widget.server.pairingCredentials.value;
      if (creds != null &&
          !widget.server.currentTime.isBefore(creds.expiresAt)) {
        widget.server.rotatePairingCredentials();
      }
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _pairedSub?.cancel();
    _ticker?.cancel();
    widget.server.closePairingSession();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.lanHost; // null: no Wi-Fi address found.
    final port = widget.server.port;

    if (!widget.server.allowPairing) {
      return Dialog(
        backgroundColor: TvColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: TvColors.hairline, width: 2),
        ),
        child: Container(
          key: const ValueKey('pairing-off'),
          width: 640,
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pairing is turned off',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              const Text(
                'New phones cannot pair. Turn on "Allow new phones to pair" '
                'in Settings to add a phone.',
                style: TextStyle(fontSize: 20, color: TvColors.textMid),
              ),
              const SizedBox(height: 20),
              TvFocusable(
                autofocus: true,
                onTap: () => Navigator.of(context).pop(),
                focusedColor: TvColors.focusFill,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: TvColors.accent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Close',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Dialog(
      backgroundColor: TvColors.row,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: ValueListenableBuilder<ActivePairingCredentials?>(
          valueListenable: widget.server.pairingCredentials,
          builder: (context, creds, _) {
            final qrUri = host == null
                ? null
                : widget.server.currentQrUri(host);
            final pinText = creds == null
                ? '----'
                : creds.pin.split('').join(' ');
            final remainingSec = creds == null
                ? 0
                : creds.expiresAt
                      .difference(widget.server.currentTime)
                      .inSeconds
                      .clamp(0, 120);

            return Container(
              width: 760,
              padding: const EdgeInsets.all(28),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 260,
                    height: 260,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: qrUri == null
                        ? Center(
                            child: Text(
                              host == null
                                  ? 'Not connected to Wi-Fi'
                                  : 'Creating QR code...',
                              style: TextStyle(
                                color: Colors.black,
                                fontSize: 20,
                              ),
                            ),
                          )
                        : QrImageView(
                            data: qrUri,
                            errorCorrectionLevel: QrErrorCorrectLevel.M,
                            backgroundColor: Colors.white,
                            eyeStyle: const QrEyeStyle(
                              eyeShape: QrEyeShape.square,
                              color: Color(0xFF0E1120),
                            ),
                            dataModuleStyle: const QrDataModuleStyle(
                              dataModuleShape: QrDataModuleShape.square,
                              color: Color(0xFF0E1120),
                            ),
                          ),
                  ),
                  const SizedBox(width: 28),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Pair a phone',
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Scan this QR code with the Drawing Aid app, or pick '
                          'this TV in the app and enter the PIN:',
                          style: TextStyle(
                            fontSize: 20,
                            color: TvColors.textMid,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: TvColors.row,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: TvColors.focusRing.withValues(alpha: 0.6),
                            ),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  'PIN:',
                                  style: TextStyle(
                                    fontSize: 20,
                                    color: TvColors.textMid,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Text(
                                  pinText,
                                  style: const TextStyle(
                                    fontSize: 34,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 4,
                                    color: TvColors.warn,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          host == null
                              ? 'Not connected to Wi-Fi'
                              : 'Address: $host:$port  -  valid for ${remainingSec}s',
                          style: const TextStyle(
                            fontSize: 20,
                            color: TvColors.accent,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            TvFocusable(
                              autofocus: true,
                              onTap: () => Navigator.of(context).pop(),
                              focusedColor: TvColors.focusFill,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 22,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: TvColors.accent,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Text(
                                  'Close',
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            TvFocusable(
                              onTap: () {
                                widget.server.rotatePairingCredentials();
                                setState(() {});
                              },
                              focusedColor: TvColors.focusFill,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: TvColors.row,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: TvColors.hairline),
                                ),
                                child: const Text(
                                  'New code',
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
