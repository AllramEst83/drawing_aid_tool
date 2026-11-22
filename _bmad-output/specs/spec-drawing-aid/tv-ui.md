# TV UI (CAP-15, CAP-16, CAP-17)

Every focusable element uses `TvFocusable` (Family Hub). The TV UI talks to `HubServer` in-process (connection spec `architecture.md`).

## Viewer (default screen)

Full-screen scene. Small status strip (TV name, connected phone count, timer) that auto-hides after 5 s; setting in `settings.md`.
With no image yet: a welcome card with the pairing QR and "Send an image from your phone".

### Remote control on the viewer

| Key | Action |
| --- | --- |
| ◀ / ▶ | Previous / next image (recent order, or playlist order while a playlist runs) |
| ▲ | Toggle grid (last-used grid, or 3×3 if none) |
| ▼ | Toggle greyscale |
| OK | Pause / resume timer; if no timer, toggle "hide all guides" |
| OK long-press | Reset view |
| Back / Menu | Open drawer |

## Drawer

Left-side panel over the dimmed viewer. Back closes it. Focus starts on the first item.

| Item | Contents | Role |
| --- | --- | --- |
| Pair a phone | QR code + 4-digit PIN (connection spec `pairing-and-security.md`); rotates on open | any (on TV) |
| Connected phones | List with role and last seen; forget one; "Forget all phones" | owner actions need confirm |
| Settings | `settings.md` §TV | — |
| Check for updates | See below | — |
| About | Version name/code, IP and port, hub id, storage used, licences | — |
| Exit app | Confirm dialog: "Close Drawing Aid? Connected phones will go offline." → finishes the Activity | — |

The TV remote counts as owner (physical presence), so drawer actions need no phone.

## Check for updates (reuses `TvUpdater`, `UpdateManifest`, `tool/serve_tv_update.dart`)

- Shows installed version and the saved update source (`http://<pc-ip>:<port>/update.json`); "Change address" with on-screen keyboard, `http://` added if missing.
- **Check now** → states: up to date (with version) · update available (new version) → **Install** → download with progress bar → sha256 check → Android installer opens · error with reason and "Try again".
- Auto-check at app start, quiet unless an update exists (then a small badge on the drawer item and a one-time toast).
- `serve_tv_update.dart` adapted: APK route name `drawing-aid-tv.apk`, port default 8099, package import path.
- First install needs "Install unknown apps" allowed for the app; the drawer explains this if the installer is blocked.
