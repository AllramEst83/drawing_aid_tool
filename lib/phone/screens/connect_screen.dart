import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../lan/hub_client.dart';
import '../../lan/hub_scanner.dart';
import '../../lan/multicast_lock.dart';
import '../../lan/protocol.dart';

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
    final scanned = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _QrScannerSheet(),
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

  @override
  Widget build(BuildContext context) {
    final st = widget.client.state.value;
    final scheme = Theme.of(context).colorScheme;
    final busy =
        st.phase == HubConnectionPhase.connecting ||
        st.phase == HubConnectionPhase.reconnecting;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Connect to a TV'),
        actions: [
          IconButton(
            tooltip: 'Search again',
            onPressed: _scanning ? null : _startScan,
            icon: _scanning
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'On the TV, open Drawing Aid and choose "Pair a phone". Then scan '
            'the QR code, or pick the TV below and type the PIN.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 56,
            child: FilledButton.icon(
              onPressed: busy ? null : _openQrScanner,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scan QR code on the TV'),
            ),
          ),
          if (st.lastError != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline, color: scheme.onErrorContainer),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      st.lastError!,
                      style: TextStyle(color: scheme.onErrorContainer),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
            const SizedBox(height: 6),
            Text(
              st.phase == HubConnectionPhase.reconnecting
                  ? 'Reconnecting to ${st.hubName ?? 'the TV'}...'
                  : 'Connecting to the TV...',
            ),
          ],
          const SizedBox(height: 24),
          Row(
            children: [
              Text(
                'TVs on this Wi-Fi',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Spacer(),
              if (_scanning) const Text('Searching...'),
            ],
          ),
          const SizedBox(height: 8),
          if (_discovered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _scanning
                    ? 'Looking for TVs...'
                    : 'No TV found. Check the Wi-Fi, scan the QR code, or '
                          'type the address below.',
              ),
            )
          else
            for (final ep in _discovered)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.tv),
                  title: Text(ep.name),
                  subtitle: Text('${ep.host}:${ep.port}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: busy ? null : () => widget.client.connectEndpoint(ep),
                ),
              ),
          const SizedBox(height: 8),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Type the address'),
            children: [
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _hostCtrl,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'TV address',
                        hintText: '192.168.0.24',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Port'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: busy ? null : _connectManual,
                  child: const Text('Connect with PIN'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 4-digit PIN entry dialog shown when pairing over mDNS or a typed address.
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
    return AlertDialog(
      title: const Text('Enter the PIN from the TV'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Type the 4-digit code shown on the TV screen.'),
          const SizedBox(height: 16),
          TextField(
            controller: _pinCtrl,
            autofocus: true,
            maxLength: 4,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 30, letterSpacing: 12),
            decoration: const InputDecoration(
              counterText: '',
              hintText: '----',
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (st.lastError != null) ...[
            const SizedBox(height: 8),
            Text(
              st.lastError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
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
        FilledButton(onPressed: _submit, child: const Text('Pair')),
      ],
    );
  }
}

class _QrScannerSheet extends StatefulWidget {
  const _QrScannerSheet();

  @override
  State<_QrScannerSheet> createState() => _QrScannerSheetState();
}

class _QrScannerSheetState extends State<_QrScannerSheet> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.72,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Text(
                  "Point the camera at the TV's QR code",
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: MobileScanner(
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
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
