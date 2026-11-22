# Architecture

```
┌──────────────────────────── Android TV app ──────────────────────────────┐
│  HubServer  (HTTP + WebSocket on one port, mDNS announcement)            │
│   ├─ Pairing & auth (QR code / PIN → token, SHA-256 hash in DB)          │
│   ├─ Handler registry (module → handlers; `hot` flag for live frames)    │
│   ├─ DevicesModule (rename, forget, roles)                               │
│   ├─ App modules  (defined per app, e.g. scene, library, settings)       │
│   ├─ HTTP routes  (/health, app file routes)                             │
│   └─ drift SQLite + app files dir                                        │
│  TV UI: in-process listener (localEvents / invokeLocal), not a socket    │
└──────────────────────────────▲─────────────────────▲─────────────────────┘
                               │ WS JSON + HTTP      │
                          Phone A                Phone B … (≤ 8)
```

- **TV UI is not a network client.** It listens to `HubServer.localEvents` and calls handlers through `HubServer.invokeLocal`, so the remote works with no socket (CAP-11). The TV remote counts as owner (physical presence).
- An app adds modules by registering `HubHandlerSpec`s: `requireOwner`, `hot`, handler. Modules contribute their part of the `snapshot`.

## Reference implementation

| Path (drawing_poc) | Role |
| --- | --- |
| `lib/lan/protocol.dart` | Constants, `encodeFrame`/`decodeFrame`, `PairQrData` |
| `lib/lan/hub_client.dart` | Phone client: handshake, `request()`, `sendFireAndForget()`, heartbeat, reconnect |
| `lib/lan/clock_offset.dart` | RTT-corrected clock offset (CAP-8) |
| `lib/lan/hub_scanner.dart`, `multicast_lock.dart` | Phone mDNS discovery, `MulticastLock` while scanning |
| `lib/lan/advertiser.dart` | TV mDNS announcement (Android `NsdManager`) |
| `lib/lan/token_store.dart` | Token in `flutter_secure_storage`, host hint in `SharedPreferences`, keyed by hub id |
| `lib/tv/server/hub_server.dart`, `hub_module.dart`, `devices_module.dart` | Multi-client server, pairing, registry, fan-out, roles |
| `lib/tv/update/updater.dart`, `update_manifest.dart`, `tool/serve_tv_update.dart` | Wi-Fi updates (CAP-10) |
| `android/.../MainActivity.kt` | `multicast` and `installer` method channels |
| `test/support/` | Test rig (`testing.md`) |

Originally ported from Family Hub (`tv_app_exploration`), with members removed and HTTP auth added.
