---
title: 'Phone composite editing'
type: 'feature'
created: '2026-11-22'
status: 'done'
route: 'dispatch'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** The TV can hold a composite (story 4) but the phone cannot build or arrange one (CAP-20).

**Approach:** Add "Add to canvas", tap-to-select layers with gestures on the selected layer, and a layers list for show/hide, mirror, turn, crop, order and remove (`composite-layers.md` §Interaction).

</frozen-after-approval>

## Code Map

- `packages/drawing_scene/lib/src/layer_gesture.dart` -- `screenToCanvas`/`canvasToScreen` (view + crop + frame), `hitLayer`, `layerCorners`, `layerFromGesture` (one finger drags, two scale and turn about their midpoint)
- `packages/drawing_scene/lib/src/composite_image.dart` -- `update(frame:)` pins the frame during a drag
- `lib/phone/phone_controller.dart` -- `selectedLayer`, `addToCanvas`, `setLayer`, `removeLayer`, `reorderLayer`, `sendLayerLive`; `scene` setter keeps `liveLayers` and the selection valid
- `lib/phone/scene/scene_preview.dart` -- layer mode (tap selects, drag/pinch moves the layer, commit on release, cancel restores), selection outline, "Done" chip
- `lib/phone/tools/layers_section.dart` -- the layers list in the Image tab; `lib/phone/library/library_sheet.dart` -- "Add to canvas" in the long-press menu

## Implementation Notes

- Selection needs two or more layers; one image alone keeps the old behaviour and shows only the "Add to canvas" button (no thumbnails fetched).
- Reorder uses up/down buttons rather than drag handles; layer crop uses centred shape presets rather than the free crop editor (the editor works on the whole-scene crop).
- A failed `layer.set` puts the dragged picture back (`setLayer`). A cancelled gesture sends the start geometry back to the TV.
- Tests: `layer_gesture_test` (math), `layers_phone_test` (controller events and API, panel, tap-select, drag and pinch through the real preview).
- Not verified on device: feel of two-finger layer gestures on the Pixel; layer drag latency to the TV.
