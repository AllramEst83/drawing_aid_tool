---
id: SPEC-phone-tv-connection
companions:
  - architecture.md
  - protocol.md
  - pairing-and-security.md
  - live-control.md
  - file-transfer.md
  - tv-platform.md
  - testing.md
sources: []
---

> **Canonical contract.** This SPEC and the files in `companions:` are the complete, preservation-validated contract for what to build, test, and validate. Source documents listed in frontmatter are for traceability — consult them only if you need narrative rationale or prose color this contract intentionally omits.

# Phone ↔ TV connection

## Why

Reusable infrastructure for any app where an Android phone is the remote and editor and an Android TV app is the display. The pattern was proven in Family Hub (`tv_app_exploration`) and hardened in Drawing Aid on the Sony X90K. It covers finding the TV, pairing, staying connected with several phones, low-latency live gestures, file transfer and Wi-Fi updates. Each new TV app reuses this layer and only defines its own modules and messages.

## Capabilities

- **CAP-1**
  - **intent:** A phone finds the TV by scanning the LAN or by scanning a QR code on the TV.
  - **success:** mDNS scan lists the TV with its name within ~6 s on a multicast-capable LAN. The QR code alone connects when multicast is blocked (`pairing-and-security.md`).
- **CAP-2**
  - **intent:** A phone pairs with the TV once, by scanning a single-use QR code or typing a 4-digit PIN, and keeps a long-lived token.
  - **success:** A QR scan pairs with no further input. A reused QR code is refused. A PIN pairs after one correct entry. 3 wrong PINs give a 60 s lockout and rotate the credentials.
- **CAP-3**
  - **intent:** A paired phone reconnects on its own after a dropped connection or a TV IP change.
  - **success:** It tries the last address, then mDNS by hub id, then shows offline. Retries back off at 1, 2, 3, 5 and 8 s. A device answering with the wrong hub id is refused.
- **CAP-4**
  - **intent:** Up to 8 phones are connected at once, with owner and controller roles; the owner can forget one phone or all.
  - **success:** The 9th phone gets `conflict`. The same token connecting again replaces its old socket, which gets `replaced` and does not reconnect. A controller gets `forbidden` on owner actions. "Forget all" closes every socket and the tokens stop working.
- **CAP-5**
  - **intent:** Phones change TV state through requests and stay in sync through revisioned events and snapshots.
  - **success:** Each request gets `ok` or `err` by `rid` within 6 s. A retried `op` is not run twice. After a dropped event the phone sends `sync` and ends with the same state as the TV (`protocol.md`).
- **CAP-6**
  - **intent:** Live gestures on a phone reach the TV and other phones fast enough that the TV follows the finger.
  - **success:** Finger to TV takes under 50 ms typical and under 100 ms worst case on the X90K, measured with the profiling overlay. 1,000 hot frames relay in order with no DB writes. Stale `seq` frames are dropped (`live-control.md`).
- **CAP-7**
  - **intent:** Phones upload and download files to and from the TV without disturbing live control.
  - **success:** A request with no token gets 401 and a valid upload gets 201. A body over the size limit gets 413. A duplicate hash is detected before transfer. Live frames keep their latency during a 10 MB upload (`file-transfer.md`).
- **CAP-8**
  - **intent:** Phone and TV agree on time, so both show the same countdowns.
  - **success:** The offset is computed from the smallest-RTT pong. The phone and TV countdowns differ by under 100 ms.
- **CAP-9**
  - **intent:** Phones and TVs on different app versions keep working or say clearly what to update.
  - **success:** A newer phone gets `upgrade_tv` and points the user to the TV update. A newer TV serves an older phone. Unknown frame types are ignored.
- **CAP-10**
  - **intent:** The TV app updates itself over Wi-Fi from the developer PC.
  - **success:** With `serve_tv_update` running, the TV finds the new version, downloads it with progress, verifies sha256 and opens the Android installer (`tv-platform.md`).
- **CAP-11**
  - **intent:** The TV's own UI and remote drive the same state as phones, with no phone connected.
  - **success:** A TV UI action goes through the same handler as the phone request and emits the same event. It works with zero sockets open.

## Constraints

- The TV is authoritative: it holds the state, files and database. Phones send intents and render what the TV sends back.
- LAN only: no internet backend, accounts, relay or cloud.
- Each app has its own mDNS service type, port and QR scheme, so several apps coexist on one TV (`protocol.md` §App parameters).
- Frames from one phone are handled in order, so a slow handler delays every later frame from that phone. Hot handlers never await disk or DB work before broadcasting.
- WebSocket frames are at most 64 KB. Anything larger goes over HTTP.
- Tokens are 256-bit, stored as a SHA-256 hash on the TV and in secure storage on the phone, and never put in URLs or logs. Every HTTP route except `/health` requires the token.
- Targets: Android 8.0+ phones; Sony XR-55X90K (Google TV, Android 12, 32-bit ARM, weak CPU). One Flutter project per app, with `main_phone.dart` and `main_tv.dart` entry points and one app id.

## Non-goals

- TLS or encryption on the LAN, internet or remote access, NAT traversal.
- iOS phones, web clients, non-Android TVs.
- App modules and message catalogues. Each app defines its own on top of this layer (Drawing Aid: `../spec-drawing-aid/scene-protocol.md`).
- Family Hub's family members and parent/child roles. Devices with owner/controller roles replace them.
- A background service that keeps the server alive while the TV app is closed.

## Success signal

- A fresh app built on this layer pairs a phone by QR in one scan. A second phone pairs by PIN. Both follow a live pinch on the TV under 100 ms. One uploads a 10 MB file while the other keeps gesturing with no visible lag. After the TV's IP changes, both reconnect with no user action. The TV then updates itself from `serve_tv_update`.

## Assumptions

- The Drawing Aid code (`lib/lan`, `lib/tv/server`, `lib/tv/update`, `tool/serve_tv_update.dart`, `test/support`) is the reference implementation. A new app copies it and changes only the app parameters and modules (`architecture.md`).
