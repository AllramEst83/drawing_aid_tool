# Layers, per-image setups and the fixed canvas (CAP-32, CAP-36, CAP-37)

## Today (why it changes)

| Area | Today | Code |
|---|---|---|
| Images | `Layer`: up to 6, with x/y/scale/rot/flip/crop/visible | `packages/drawing_scene/lib/src/scene.dart:948` |
| Guides | `OverlaySpec`: up to 12, kind + space (image/screen) + params, no transform, scene-wide | `scene.dart:249`, `overlay_geometry.dart:20` |
| Values | One `Filters` for the whole scene | `scene.dart:322` |
| Guide list | Icon + text label per row, edited inline | `lib/phone/tools/guides_panel.dart:157` |
| Image switch | Resets layers/view/crop, keeps scene-wide guides and filters | `lib/tv/scene/scene_module.dart:518` |
| Frame | Bounding box of all shown layers, recomputed on change | `layers.dart:34` |

## Layers (CAP-32)

- **Model:** an image layer owns zero or more guide layers. Guide kinds include the measuring kinds (`kGuideKinds`).
- **Each layer** has its own transform (move, scale, rotate), visibility and lock.
- **Guides follow their image:** a guide's transform is relative to its image, so moving the image carries its guides.
- **Order:** all guides draw above all images. Images reorder among themselves, and each image's guides reorder among themselves.
- **Measuring kinds** (ruler, angle, plumb, pins): scaling or rotating moves their points. Measured lengths and angles stay true to the paper calibration.

### Layers drawer
- Slides in from the canvas edge. It sits on the right, or on the left when left-handed is on.
- **Rows:** each image as a thumbnail, with its guides indented beneath it. Each guide row shows a mini render of its shape in its own colour.
- **Per-row actions:** drag to reorder (within the group rules above), eye toggle, lock, and tap to select.
- **Capacity:** must stay readable at up to 6 images + 12 guides, scrolling when needed.

### Selection on the canvas
- A tap selects the topmost layer under the finger. Thin lines use a ~24dp hit tolerance.
- Tapping again on the same spot cycles through the overlapping layers.
- **A selected layer** shows an outline. Pinch and drag *anywhere* on the canvas transform it.
- **Nothing selected:** gestures pan and zoom the view, as today.
- **Locked layers** can't be selected by a tap on the canvas, only from the drawer.
- **Modes that own taps** (pin placement, colour picker) take precedence while active and show that they are active.

### Context bar (selected layer)
- **Guide:** its settings (count, colour, line width, as each kind allows), plus Remove and Done.
- **Image:** Bring inside (CAP-37), Remove and Done. Values for that image stay in the Values tab, which edits the selected image.
- **Adding a guide** (Guides tab) attaches it to the selected image, or to the topmost image when none is selected, and lands it selected on the canvas.

## Per-image setups (CAP-36)

- **Setup:** an image's guides, values (filters), transform and crop.
- **Stored on the TV, keyed by image id.** It autosaves as edited (no Save button) and is deleted with the image.
- **Showing an image** loads its setup: lock-mode Next/Previous (`scene.step`), library pick, Recent tap and timer gesture poses. With no saved setup, the image opens clean: no guides, default values, fitted.
- **Shared canvas:** every image keeps its own setup. Values render per image layer.
- **Global** (not saved per image): background colour, timer, Hide all guides.
- **Undo:** an image switch is one undo step, and undoing it brings back the previous image with its setup. Layer moves and guide edits are undoable steps.
- **Migration** of saved scenes: scene-wide guides and filters attach to the first image layer.

## Fixed canvas (CAP-37)

- **The canvas** is a fixed 16:9 area matching the TV screen, in fixed canvas units. It replaces the computed bounding-box frame. View Fit = the whole canvas.
- **Bounds rule:** an image layer's centre stays within the canvas, so at most half of it hangs off an edge. In a corner, at least a quarter stays visible.
  - The rule applies to move, scale and rotate.
  - The phone gives a haptic tick when an image hits the limit.
  - The TV clamps every incoming transform, and the phone clamps locally to match.
- **Display:** content outside the canvas is cropped on phone and TV. A drag never clips against a stale frame, and a release never changes the view.
- **Bring inside** moves and, if needed, scales the image so it sits fully on the canvas.
- **Everything that refers to the old frame** moves to canvas or image coordinates: view, guides, crop, measuring, and new-layer placement (`placeNewLayer`).
- **Migration:** a saved composition breaking the rule is clamped when opened. A single unmoved image looks as today, fitted and centred.
