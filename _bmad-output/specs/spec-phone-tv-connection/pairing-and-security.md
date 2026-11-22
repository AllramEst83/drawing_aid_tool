# Pairing and security (CAP-1 – CAP-4)

## Two ways in

| | mDNS scan + PIN | QR code on the TV |
| --- | --- | --- |
| Finds the TV | TV announces the service with TXT `v`, `name`, `id` | QR holds IP, port, hub id |
| Pairs | User types the 4-digit PIN shown on the TV | QR holds a one-time code: **scan = paired** |
| Breaks when | Router blocks multicast (guest Wi-Fi, AP isolation, some mesh) | No camera; TV changed IP since the scan |

Keep both: QR for the first pairing, mDNS for finding the TV after an IP change. The phone holds `MulticastLock` only while scanning.

## Credentials

| Item | Value |
| --- | --- |
| PIN | 4 digits on the TV pairing screen |
| QR pair code | 128 random bits, base64url, **single use** |
| Lifetime | 120 s. Rotated after use, on expiry and whenever the pairing screen opens |
| Lockout | 3 wrong attempts → 60 s (`pair_failed {retryInMs}`), credentials rotate |
| Comparison | Constant-time |
| Session token | 256 random bits (64 hex), sent once in `paired {token}` |
| TV storage | SHA-256 hash only (`pairings` table) |
| Phone storage | Token in secure storage, last host/port/name in `SharedPreferences`, keyed by **hub id**, never by IP |

The pairing QR shows only on demand, never permanently.

## Devices and roles

- After `paired`, the TV creates a device record (`client` name from `hello`) and sends `ready`.
- The first paired device is `owner`; later ones are `controller`. Owner-only actions are app-defined (e.g. delete files, forget devices, TV-wide settings). The TV remote counts as owner.
- `device.rename` (self), `device.forget {deviceId}` (owner), "Forget all phones" on the TV: deletes the pairings and closes the sockets.
- Up to **8** ready connections; the 9th gets `err {code: conflict}` and is closed.
- The same token connecting again **replaces** its old socket. The old one gets `replaced` and does not reconnect.

## Reconnecting

On app start and whenever the socket drops:
1. Last known address (2.5 s timeout), accepted only if `ready.id` matches.
2. mDNS scan (~6 s) for that hub id.
3. Offline, with "Scan the QR code again".

Back-off is 1, 2, 3, 5, 8 s, then it stays at 8 s. Each reconnect gets a fresh snapshot, so nothing is replayed. When the TV answers but the app is closed, the app shows its own "open it on the TV" message. A DHCP reservation for the TV makes step 1 nearly always succeed.

## Security summary

- Only paired devices can do anything, and pairing needs physical presence (PIN or QR on the TV).
- Tokens are never sent in URLs or written to logs. HTTP uses `Authorization: Bearer <token>`.
- `/health` exposes only id, version and client count.
- User files never leave the LAN. Apps strip sensitive metadata (e.g. EXIF GPS) on the phone before upload.
