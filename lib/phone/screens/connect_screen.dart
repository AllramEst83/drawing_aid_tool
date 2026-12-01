import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../lan/hub_client.dart';
import '../../lan/hub_scanner.dart';
import '../../lan/multicast_lock.dart';
import '../../lan/protocol.dart';
import '../theme/phone_theme.dart';

/// Pairing screen: scan the TV's QR code, or pick a TV found on the Wi-Fi and
/// enter its PIN, or type the address by hand.
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.client, this.scanner});

  final HubClient client;
  final HubScanner? scanner;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final List<HubEndpoint> _discovered = [];
  StreamSubscription<HubEndpoint>? _scanSub;
  bool _scanning = false;
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '$kDefaultHubPort');
  bool _pinDialogOpen = false;
  bool _lockHeld = false;

  Future<void> _acquireLock() async {
    if (_lockHeld) return;
    _lockHeld = true;
    await MulticastLock.acquire();
  }

  void _releaseLock() {
    if (!_lockHeld) return;
    _lockHeld = false;
    unawaited(MulticastLock.release());
  }

  @override
  void initState() {
    super.initState();
    widget.client.state.addListener(_onClientState);
    _startScan();
    WidgetsBinding.instance.addPostFrameCallback((_) => _onClientState());
  }

  @override
  void dispose() {
    widget.client.state.removeListener(_onClientState);
    _scanSub?.cancel();
    _releaseLock();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  void _onClientState() {
    if (!mounted) return;
    final phase = widget.client.state.value.phase;
    if (phase == HubConnectionPhase.awaitingPin && !_pinDialogOpen) {
      _openPinDialog();
    }
    setState(() {});
  }

  Future<void> _startScan() async {
    await _scanSub?.cancel();
    _scanSub = null;
    if (!mounted) return;
    setState(() {
      _discovered.clear();
      _scanning = true;
    });
    await _acquireLock();
    final scanner =
        widget.scanner ?? HubScanner(timeout: const Duration(seconds: 8));
    _scanSub = scanner.scan().listen(
      (ep) {
        if (!mounted) return;
        if (!_discovered.any((e) => e.host == ep.host && e.port == ep.port)) {
          setState(() => _discovered.add(ep));
        }
      },
      onDone: () {
        _releaseLock();
        if (mounted) setState(() => _scanning = false);
      },
      onError: (_) {
        _releaseLock();
        if (mounted) setState(() => _scanning = false);
      },
    );
  }

  Future<void> _openQrScanner() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const _QrScannerPage(),
      ),
    );
    if (scanned != null && scanned.isNotEmpty) {
      await widget.client.connectFromQrUri(scanned);
    }
  }

  Future<void> _openPinDialog() async {
    _pinDialogOpen = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PinPromptDialog(client: widget.client),
    );
    _pinDialogOpen = false;
  }

  Future<void> _connectManual() async {
    final host = _hostCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? kDefaultHubPort;
    if (host.isEmpty) return;
    await widget.client.connectEndpoint(
      HubEndpoint(host: host, port: port, name: 'Drawing Aid TV ($host)'),
    );
  }

  Future<void> _typeAddress(bool busy) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: Gap.m,
          right: Gap.m,
          top: Gap.s,
          bottom: MediaQuery.viewInsetsOf(ctx).bottom + Gap.m,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Type the address', style: DarkroomText.title),
            const SizedBox(height: Gap.m),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: const ValueKey('manual-host'),
                    controller: _hostCtrl,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'TV address',
                      hintText: '192.168.0.24',
                    ),
                  ),
                ),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: TextField(
                    key: const ValueKey('manual-port'),
                    controller: _portCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Port'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Gap.m),
            FilledButton(
              key: const ValueKey('manual-connect'),
              onPressed: busy
                  ? null
                  : () {
                      Navigator.of(ctx).pop();
                      _connectManual();
                    },
              child: const Text('Connect with PIN'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.client.state.value;
    final scheme = Theme.of(context).colorScheme;
    final busy =
        st.phase == HubConnectionPhase.connecting ||
        st.phase == HubConnectionPhase.reconnecting;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Neutral.i100,
        title: Text('Connect to a TV', style: DarkroomText.title),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: Gap.s),
            child: MediaQuery.textScalerOf(context).scale(1) > 1.3
                ? IconButton.filledTonal(
                    key: const ValueKey('search-again'),
                    tooltip: 'Search again',
                    onPressed: _scanning ? null : _startScan,
                    icon: const Icon(Icons.refresh),
                  )
                : FilledButton.tonalIcon(
                    key: const ValueKey('search-again'),
                    onPressed: _scanning ? null : _startScan,
                    icon: _scanning
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                    label: const Text('Search again'),
                  ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(Gap.m),
        children: [
          Text(
            'On the TV, open Drawing Aid and choose "Pair a phone". Then scan '
            'the QR code, or pick the TV below and type the PIN.',
            style: DarkroomText.body.copyWith(color: Neutral.i700),
          ),
          const SizedBox(height: Gap.m),
          SizedBox(
            height: 72,
            child: FilledButton.icon(
              onPressed: busy ? null : _openQrScanner,
              icon: const Icon(Icons.qr_code_scanner, size: 28),
              label: const Text('Scan QR code on the TV'),
            ),
          ),
          if (st.lastError != null) ...[
            const SizedBox(height: Gap.m),
            Container(
              padding: const EdgeInsets.all(Gap.m),
              decoration: BoxDecoration(
                color: Neutral.i200,
                border: Border.all(color: scheme.error),
                borderRadius: BorderRadius.circular(Radii.m),
              ),
              child: Row(
                children: [
                  Icon(Icons.error_outline, color: scheme.error),
                  const SizedBox(width: Gap.s),
                  Expanded(
                    child: Text(
                      st.lastError!,
                      style: DarkroomText.body.copyWith(color: scheme.error),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (busy) ...[
            const SizedBox(height: Gap.m),
            const LinearProgressIndicator(),
            const SizedBox(height: Gap.xs),
            Text(
              st.phase == HubConnectionPhase.reconnecting
                  ? 'Reconnecting to ${st.hubName ?? 'the TV'}...'
                  : 'Connecting to the TV...',
              style: DarkroomText.body,
            ),
          ],
          const SizedBox(height: Gap.l),
          Row(
            children: [
              Expanded(
                child: Text(
                  'TVS ON THIS NETWORK',
                  style: DarkroomText.overline,
                ),
              ),
              if (_scanning) Text('Searching...', style: DarkroomText.caption),
            ],
          ),
          const SizedBox(height: Gap.s),
          if (_discovered.isEmpty)
            Container(
              padding: const EdgeInsets.all(Gap.m),
              decoration: BoxDecoration(
                color: Neutral.i150,
                borderRadius: BorderRadius.circular(Radii.l),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _scanning ? 'Looking for TVs...' : 'No TVs found',
                    style: DarkroomText.heading,
                  ),
                  if (!_scanning) ...[
                    const SizedBox(height: Gap.xs),
                    Text(
                      'Check that the phone and the TV are on the same Wi-Fi, '
                      'then search again or type the address.',
                      style: DarkroomText.body.copyWith(color: Neutral.i700),
                    ),
                  ],
                ],
              ),
            )
          else
            for (final ep in _discovered)
              Padding(
                padding: const EdgeInsets.only(bottom: Gap.s),
                child: Material(
                  color: Neutral.i200,
                  borderRadius: BorderRadius.circular(Radii.m),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    minTileHeight: 64,
                    leading: const Icon(Icons.tv),
                    title: Text(ep.name, style: DarkroomText.heading),
                    subtitle: Text(
                      '${ep.host}:${ep.port}',
                      style: DarkroomText.data.copyWith(color: Neutral.i600),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: busy
                        ? null
                        : () => widget.client.connectEndpoint(ep),
                  ),
                ),
              ),
          const SizedBox(height: Gap.s),
          Text(
            'Tapping a TV asks for the 4-digit PIN shown on it.',
            style: DarkroomText.caption,
          ),
          const SizedBox(height: Gap.s),
          TextButton(
            key: const ValueKey('type-address'),
            onPressed: () => _typeAddress(busy),
            child: const Text('Type the address'),
          ),
        ],
      ),
    );
  }
}

/// 4-digit PIN entry dialog shown when pairing over mDNS or a typed address.
/// Four cells, the active one rimmed in accent; a hidden field takes the
/// digits so the numeric keyboard and paste keep working.
class PinPromptDialog extends StatefulWidget {
  const PinPromptDialog({super.key, required this.client});
  final HubClient client;

  @override
  State<PinPromptDialog> createState() => _PinPromptDialogState();
}

class _PinPromptDialogState extends State<PinPromptDialog> {
  final _pinCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.client.state.addListener(_onState);
    _pinCtrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    widget.client.state.removeListener(_onState);
    _pinCtrl.dispose();
    super.dispose();
  }

  bool _popped = false;

  void _pop() {
    if (_popped || !mounted) return;
    _popped = true;
    Navigator.of(context).pop();
  }

  void _onState() {
    if (!mounted) return;
    if (widget.client.state.value.phase != HubConnectionPhase.awaitingPin) {
      _pop();
    } else {
      setState(() {});
    }
  }

  void _submit() {
    final pin = _pinCtrl.text.trim();
    if (pin.length == 4) widget.client.submitPin(pin);
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.client.state.value;
    final scheme = Theme.of(context).colorScheme;
    final text = _pinCtrl.text;
    final ready = text.trim().length == 4;
    return AlertDialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.fromLTRB(Gap.m, Gap.xl * 2, Gap.m, Gap.m),
      title: const Text('Enter the PIN from the TV'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Type the 4-digit code shown on the TV screen.'),
          const SizedBox(height: Gap.m),
          Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: TextField(
                  key: const ValueKey('pin-field'),
                  controller: _pinCtrl,
                  autofocus: true,
                  maxLength: 4,
                  showCursor: false,
                  enableInteractiveSelection: false,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.transparent),
                  decoration: const InputDecoration(
                    counterText: '',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              IgnorePointer(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < 4; i++)
                      Container(
                        key: ValueKey('pin-cell-$i'),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: 52,
                        height: 64,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: Neutral.i150,
                          borderRadius: BorderRadius.circular(Radii.m),
                          border: Border.all(
                            color: i == text.length.clamp(0, 3)
                                ? scheme.primary
                                : Neutral.i300,
                            width: i == text.length.clamp(0, 3) ? 2 : 1,
                          ),
                        ),
                        child: Text(
                          i < text.length ? text[i] : '-',
                          style: DarkroomText.numeric.copyWith(
                            fontSize: 28,
                            color: i < text.length
                                ? Neutral.i900
                                : Neutral.i500,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (st.lastError != null) ...[
            const SizedBox(height: Gap.s),
            Row(
              children: [
                Icon(Icons.error_outline, size: 18, color: scheme.error),
                const SizedBox(width: Gap.xs),
                Expanded(
                  child: Text(
                    st.lastError!,
                    style: TextStyle(color: scheme.error),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _pop();
            widget.client.disconnect();
          },
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: ready ? _submit : null,
          child: const Text('Pair'),
        ),
      ],
    );
  }
}

/// Full screen, camera only. A good scan pairs at once, with no PIN.
class _QrScannerPage extends StatefulWidget {
  const _QrScannerPage();

  @override
  State<_QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<_QrScannerPage> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Neutral.i000,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            onDetect: (capture) {
              if (_handled) return;
              for (final barcode in capture.barcodes) {
                final raw = barcode.rawValue;
                if (raw != null && PairQrData.tryParse(raw) != null) {
                  _handled = true;
                  Navigator.of(context).pop(raw);
                  return;
                }
              }
            },
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(Gap.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('scanner-close'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                    label: const Text('Close'),
                  ),
                  const Spacer(),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(Gap.m),
                    decoration: BoxDecoration(
                      color: const Color(0xCC000000),
                      borderRadius: BorderRadius.circular(Radii.m),
                    ),
                    child: Text(
                      "Point this phone at the TV's QR code",
                      textAlign: TextAlign.center,
                      style: DarkroomText.heading,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
