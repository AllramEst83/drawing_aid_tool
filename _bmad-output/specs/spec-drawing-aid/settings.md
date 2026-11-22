# Settings (CAP-18, CAP-19)

Settings that are not drawing tools. Drawing tools live in scene state (`image-tools.md`).

## TV (drawer → Settings; changes from a phone need owner, `settings.set` in `scene-protocol.md`)

| Group | Setting | Default |
| --- | --- | --- |
| General | TV name (shown on phones and in mDNS) | "Drawing Aid TV" |
| General | Language | system |
| Display | Overscan calibration (four corner markers, D-pad adjust) | full screen |
| Display | Status strip: always / auto-hide / off | auto-hide |
| Display | Picture-mode hint (shows "use Graphics/PC/Game mode" guide) | shown once |
| Display | Default background colour for new scenes | 18 % grey |
| Display | Default overlay colour and opacity | white, 60 % |
| Screen | Keep screen on while an image shows | on |
| Screen | Dim after N minutes with no image and no phone | 10 min |
| Screen | End-of-pose signal: sound / screen flash / none | flash |
| Session | Restore last scene on start | on |
| Storage | Library cap (images / GB), usage bar, "Remove oldest unused…" | 500 / 1.5 GB |
| Storage | Delete all images (confirm twice) | — |
| Pairing | Allow new phones to pair (off = pairing screen disabled) | on |
| Pairing | Forget all phones | — |
| Updates | Update source address; check at start on/off | empty; on |
| Diagnostics | Profiling overlay (frame time, time between live frames) | off |
| Diagnostics | Show IP/port on viewer | off |
| Reset | Reset settings / Factory reset (images, scenes, pairings) | — |

## Phone (gear icon on the main screen; local to the phone)

| Group | Setting | Default |
| --- | --- | --- |
| Appearance | Theme: system / light / dark | system |
| Appearance | Left-handed layout | off |
| Appearance | Language | system |
| Feel | Haptic feedback | on |
| Feel | Keep phone screen on while connected | off |
| Feel | Preview quality: high / data-saver | high |
| Drawing defaults | Units cm / in | from locale |
| Drawing defaults | Default paper size and orientation | A4 portrait |
| Upload | Size fixed at 2560 px long edge, metadata always stripped (shown as info, not toggles) | — |
| TVs | Saved TVs, switch active TV, rename, forget, "Pair another TV" | — |
| Device | This phone's name (`device.rename`) | phone model |
| Help | Replay first-run guide, tips, about/version | — |
