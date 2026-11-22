# Phone UX (CAP-14)

## Principles

1. **One main screen.** The live preview fills the top; every tool is reachable from it in one tap. No deep menus.
2. **Touch the picture to change the picture.** Gestures on the preview move the image; the TV follows.
3. **Icons with words.** Every toolbar button has a label; no jargon without a one-line explanation (e.g. "Notan: shows only light and dark shapes").
4. **Safe to try.** Undo is always visible; every tool panel has a "Reset" for that tool.
5. **Show state.** Active tools appear as chips over the preview ("Grid 4×4 ×", "Greyscale ×"); tap × to switch off.
6. **Big targets, one hand.** Targets ≥ 48 dp; primary controls in the lower half; left-handed mirror layout in settings.
7. **Feedback.** Haptic tick on snaps; connection status always visible; errors say what to do next.

## Screen map

```
Connect ──(paired)──▶ Main ──┬─ Library (sheet)      grid of thumbnails · Recent · Favourites · Albums · search · + add
   │                         ├─ Tool panel (sheet)   one per toolbar tab
   │                         ├─ Lock mode            big buttons, no preview
   └─ First-run guide        └─ Settings
```

## Main screen layout

```
┌──────────────────────────────┐
│ ● Living room TV       ↶ ↷ ⚙ │  status chip (tap → reconnect / switch TV), undo, redo, settings
│ ┌──────────────────────────┐ │
│ │                          │ │
│ │     live preview         │ │  pinch / drag / twist; double-tap = fit
│ │  [Grid 4×4 ×][Grey ×]    │ │  active-tool chips
│ └──────────────────────────┘ │
│ [ ⇆ Mirror ] [ ◐ Compare ]   │  quick actions: mirror H, hold-to-compare original
├──────────────────────────────┤
│ Image  Frame  Guides  Values  Timer │  bottom toolbar → opens tool panel as half-height sheet
└──────────────────────────────┘
```

| Tab | Contents |
| --- | --- |
| Image | Library sheet, add from gallery/camera |
| Frame | Rotate ±90°, mirror H/V, fit/fill/reset, crop, background |
| Guides | Overlays and measuring tools; "hide all guides" |
| Values | Filters, presets, picker, palette |
| Timer | Stopwatch, gesture playlist, break reminder |

## Key flows

- **First run:** 3 screens max: what the app does → "Show the QR code on your TV (Back on the remote → Pair a phone)" → scan. Then a single coach mark on the preview ("Pinch to zoom; the TV follows").
- **Add image:** Image tab → "+" → gallery picker (multi-select) → upload progress per image → first image shows on TV automatically if none is showing.
- **Shared from another app:** app opens on a confirm sheet ("Send 3 images to Living room TV?").
- **Lock mode:** for when the phone lies on the desk: gestures off, large buttons for next/prev image, mirror, compare, timer pause. Toggle in the top bar.
- **Offline:** preview stays visible but greyed; banner "TV not found" with "Try again" and "Scan QR code". When the TV app is closed or in the background, the banner says "Drawing Aid isn't open on the TV. Open it with the remote." and the phone reconnects on its own once it is.
- **Two phones:** another phone's change shows a short toast ("Anna's phone changed the grid").
