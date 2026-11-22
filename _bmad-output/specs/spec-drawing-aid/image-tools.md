# Image tools catalogue

Every tool is scene state (`scene-protocol.md` §Scene model): non-destructive, rendered by the shared package on phone and TV,
undoable (CAP-12). "Live" = uses hot frames while dragging, revisioned request on release (connection spec `live-control.md`).

## View and framing (CAP-5, CAP-6)

| Tool | Behaviour | Notes |
| --- | --- | --- |
| Zoom / pan | Pinch and drag on preview | Live. Scale snaps to 1.0 (fit) with a haptic tick |
| Rotate | Two-finger twist | Live. Snaps to 0/90/180/270° within 3°; buttons for ±90° |
| Mirror H / V | One tap each | Lets the artist see the reference fresh, mirrored as they would check their paper in a mirror; one-tap toggle in the main toolbar |
| Fit / fill / reset | Buttons | Reset returns view to fit, no rotation, no flip |
| Crop | Drag handles on phone; aspect presets free, 1:1, 4:3, 3:2, A-series, paper | Image-space overlays follow the crop |
| Background | Black / 18 % grey / white behind the image | Surround changes perceived values; scene setting |

## Composition overlays (CAP-7)

Kinds and parameters as in `scene-protocol.md` §Overlay kinds, plus:

| Kind | Additions |
| --- | --- |
| `grid` | **Paper grid mode:** paper size (A5–A2, Letter, custom cm/in) + orientation; grid aspect matched to paper; phone shows "A3 landscape, 4×4 → 10.5 cm cells"; numbered/lettered cells (A1, B2…) so the artist can find a cell on paper |
| all | Colour, opacity, line width; auto-contrast colour option (light on dark areas, dark on light) |

Overlays can be shown/hidden individually and all at once ("hide guides", one tap).

## Measuring (CAP-8)

| Tool | Behaviour |
| --- | --- |
| Angle | Place 3 points (or 2 points vs horizontal); readout in degrees on phone and TV |
| Plumb / level line | Draggable true vertical or horizontal line in image space, to compare alignments as with a plumb line |
| Proportion ruler | Mark one segment as unit "1"; other segments show as ratio (e.g. 2.4×), the "sight-size / pencil measuring" method |
| Points | Numbered landmark pins on key points |

Wire format: overlay kinds `angle`, `plumb`, `ruler`, `pins` (params = points in image space), using
`overlay.add/live/update/remove`. No new message types needed.

## Values and colour (CAP-9)

| Filter | Range | Render |
| --- | --- | --- |
| Greyscale | on/off | `ColorFilter.matrix` |
| Notan / posterize | 2–5 value bands, adjustable thresholds | `FragmentShader` |
| Squint (blur) | 0–20 px | `FragmentShader` / `ImageFilter.blur` |
| Brightness / contrast | −1…1 / 0.5–2 | `ColorFilter.matrix` |
| Saturation | 0–2 | `ColorFilter.matrix` |
| Invert | on/off | `ColorFilter.matrix` |
| Edge outline | 0–1 strength | `FragmentShader` (Sobel) |

- **Hold to compare:** while pressed, phone and TV show the unfiltered image (hot frame `filters.peek {on}`).
- **Side by side:** TV splits screen, original left, filtered right (`filters.set {split: true}`).
- **Presets:** one-tap "Values (notan 3)", "Greyscale", "Squint"; user can save own presets on the phone.

## Picker and palette (CAP-10)

Phone-local, from the preview image: tap-and-hold shows a loupe, then hex, RGB, value step 1–10 (and a value scale strip
with the step marked). "Palette" lists 5–8 dominant colours. Optional: show the picked point as a marker on the TV
(`overlay.live` kind `pins`).

## Timers (CAP-11)

| Mode | Behaviour |
| --- | --- |
| Stopwatch | Counts session time; pause/resume |
| Gesture playlist | Pick images (album or selection), duration per pose (30 s, 1, 2, 5, 10 min, custom), shuffle, optional break between; TV advances on its own |
| Break reminder | Every N minutes (default off) the TV shows a short "rest your eyes" banner |

Timer state uses absolute TV times (`endsAt`, connection spec `protocol.md`). Sound/flash at the end of a pose is a TV setting.

## Scene history (CAP-12)

- `scene.undo` / `scene.redo` (request, any role) → `event` with the full restored scene. Live frames are not undo steps;
  each release is one step. Depth 50. Session only: cleared when the TV app starts.
- Named scenes: `scene.save/load/delete` (`scene-protocol.md`).
