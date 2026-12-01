# TV screens (CAP-23, 27, 28)

All frames are 1920×1080 logical. Boards: `docs/design/S3-TV-Components`, `T1-TV-Viewer`, `T2-TV-Drawer`, `T3-TV-Settings` (`.dc.html`).

## Changes from today

- Captions go from 14–15 px to 20 px, and drawer items to 26 px. Nothing on the TV is below 20.
- Focus becomes a 4 px accent ring plus a 14 % fill on every focusable element, with no scale (replacing the 3 px lilac ring).
- Navy and lilac are gone. Overlays are neutral black at 80 % with white text.
- The Images panel widens to 1100 px with 2-line captions.
- Rest and break use lavender.
- Destructive dialogs start focus on Cancel, with worded cancels ("Keep them", "Stay").

## Components (S3)

- Focusable states: default, focused (ring + fill), pressed (OK held), disabled.
- Buttons: 64 px, radius 14, label 26/600. Primary is the single likeliest action. Danger fill appears only in a confirm.
- Drawer: 320 px column over a 62 % scrim, with the picture visible behind. Items are 72 px (icon 32, label 26/500). An open panel shows a tonal fill plus a 6 px accent bar. An amber dot flags an update. "Exit app" is coral text. Side panels are 600–1100 px wide.
- Settings rows: 72 px, label 22, value in Space Grotesk 22. Row types: value, option (Left/Right cycle), stepper, toggle, action, group header (20 px caps), inline status.
- Picture overlays (veil-80, white text): status pill at bottom centre (Always / Auto-hide 5 s / Off), a shortcut label for 1.2 s after a key, a picture-mode tip pill, an IP line, an eye-rest banner with a lavender edge, an update toast, a corner timer (280 wide, 56 px), a welcome card, and a failed card with an amber edge. The only colour allowed on the picture is the tiny amber pause icon and the lavender banner edge.
- Thumbnail cell: 340 wide, caption 20 px over two lines (size, then badges). Focused, marked (tick top right plus accent edge), on screen (ring) and used in N scenes.
- Dialogs: confirm (focus on Cancel) and text entry with the on-screen keyboard.

## Viewer and overlays (T1)

- Welcome, nothing paired: what the app is and the one action ("Pair a phone", focused) on the left; the QR with a 96 px PIN and an expiry countdown on the right. The PIN refreshes itself.
- Welcome, connection failed: a coral panel with the reason and a fix. "Try again" takes focus. No QR.
- The picture is full bleed with no border. The status strip is a black pill shown for a few seconds after a change.
- Remote shortcut labels: one 20 px chip per edge, plus a centre tip that goes on the first key press. Both are optional in Settings. Labels show the configured actions.
- Address and profiling card (top left, address in Space Grotesk 40) on a key combination, never by default.
- Timer overlay: top right, 56 px, with a 20 px caption. It can be set to corner, minimal or hidden.
- Eye-rest break: the picture dims to 40 %, never black. Lavender icon, title and countdown. OK skips.
- Session complete: a single dialog (L3, radius 28) over a picture dimmed to 35 %. One focused action. It closes itself after a minute.
- Pose flash: a thin neutral progress line along the top plus a count chip.
- Update toast: top right. It is the only thing that can take focus while a picture shows, and it stays 8 s unless focused.
- Idle dim: the picture drops to 30 % with one "press any key" chip. Any key or phone action restores it.
- Phone gone: the status strip gets an amber dot and outline. The picture stays.
- Remote key map: a full-screen view from Remote shortcuts showing the five-way pad.

## Drawer and panels (T2)

- Drawer items: Pair a phone, Connected phones, Images, Settings, Remote shortcuts, Check for updates, About, Exit app. Focus starts on the first sensible control of every panel.
- Pair dialog: QR and PIN side by side, a bar draining as the code ages, and New code as the only control. States: Code expired (amber), Too many tries (coral, countdown), Paired (green, Done), Phone limit reached (coral, link to Connected phones). Each has an icon, a sentence and one action.
- Connected phones: "N of 8 paired", 88 px rows, a green or grey dot, last seen, and a plain Forget button that opens a confirm.
- Images: header "Images N · size", 1100 px wide, D-pad grid. OK opens; long OK marks. In marking mode the header turns into "N marked" with Clear marks and Delete marked (red, still confirms).
- Exit confirm: "Exit Drawing Aid?" with "Stay" / "Exit app".

## Settings, shortcuts, updates, about, calibration (T3)

- Settings groups: Display (TV name, status strip, shortcut labels), Library (cap, keep screen on, dim when idle), Timer (overlay, break screen), Screen (Screen edges → calibration), and a Danger zone last (Delete all images, Reset all settings) in coral text, each with a confirm naming the count and space. All existing TV settings from `../spec-drawing-aid/settings.md` stay, grouped into these headers.
- Remote shortcuts: each key as a keycap chip, its action, and Change (a short list). Reset to defaults is a plain button.
- Check for updates: eight state cards (checking, up to date, available, downloading N %, ready to install, check failed, download failed, permission needed), each with an icon, a colour and one action.
- About: version and build, name, address, paired phones "N of 8", Open source licences. Values in Space Grotesk 22.
- Screen edges: pure black with a white outline. The pixel offset is the 56 px hero figure. Left/Right nudge, OK confirms, plus Reset.
