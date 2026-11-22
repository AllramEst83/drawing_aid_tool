---
title: 'Scene layers model and TV composite rendering'
type: 'feature'
created: '2026-11-22'
status: 'done'
route: 'dispatch'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** A scene holds one image (`imageId`); the artist wants a composite of up to 6 images to draw from (CAP-20).

**Approach:** Replace `imageId` with `layers[]` in the shared scene model, add `layer.*` requests with undo and named scenes, and render the layers as one composite image on TV and phone so guides, fit, crop, filters and measuring work on the composite frame (`composite-layers.md`).

</frozen-after-approval>

## Code Map

- `packages/drawing_scene/lib/src/scene.dart` -- `Layer`, `kMaxLayers`; `Scene.layers`, `imageId` derived from the base layer, `Scene(imageId:)` / `copyWith(imageId:)` kept as one-unsized-layer shorthand
- `packages/drawing_scene/lib/src/layers.dart` -- `isDirectScene`, `compositeFrame`, `layerBounds`, `placeNewLayer`, `nextLayerId`
- `packages/drawing_scene/lib/src/composite_image.dart` -- `renderComposite`, `CompositeRenderer` (direct image for one unmoved layer, else a composite; live edge 1280, rest 3840)
- `packages/drawing_scene/lib/src/scene_history.dart` -- snapshot holds layers; `showsImage` for purge
- `lib/tv/scene/scene_module.dart` -- `layer.add/set/remove/reorder/live`, `layersLive`, `scene.layers` event, select makes a sized base layer, delete removes layers, restore/load fill sizes and keep missing images as placeholders
- `lib/tv/scene/viewer.dart` -- decodes every layer image (single flight), composite via `CompositeRenderer`
- `lib/phone/phone_controller.dart` -- `scene.layers`, `layer.live`, `liveLayers`, `scene` setter keeps `liveLayers` in sync
- `lib/phone/scene/scene_preview.dart` -- loads a preview per layer image, same composite

## Implementation Notes

- Layer centre `x,y` and `scale` (canvas units per stored pixel); base image pixels are the canvas units, so a one-layer scene is identical to v0.2.0 (direct path, no composite).
- Scene `crop` and `view` refer to the composite frame; the crop resets when the frame changes. New layers fit half the frame, offset per layer, inside the frame.
- A 7th layer: `conflict` "A composite holds up to 6 images". The last layer cannot be removed (`invalid`).
- Deleting a library image removes its layer (the next layer becomes the base; the last one empties the canvas). Named scenes keep a layer whose image is gone as a grey placeholder.
- Tests: `layers_test`, `composite_image_test` (real pixels), `layer_module_test` (TV protocol), composite case in `tv_viewer_test`.
- Not verified on device: composite redraw cost on the X90K while dragging.
