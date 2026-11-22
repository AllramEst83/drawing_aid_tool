# Composite layers (CAP-20)

A scene shows 1–6 images as free layers on one canvas. This replaces the scene `imageId` in `../spec-drawing-aid/scene-protocol.md`.

## Scene model

```json
"layers": [
  {"id": "L1", "imageId": "img_42", "iw": 4000, "ih": 3000, "x": 2000, "y": 1500, "scale": 1.0, "rot": 0,
   "flipH": false, "flipV": false, "crop": {"x": 0, "y": 0, "w": 1, "h": 1}, "visible": true}
]
```

- `iw` x `ih` is the stored image size. `x`, `y` is the layer's centre in canvas units; `scale` is canvas units per stored pixel. The base image's pixels are the canvas units, so one fitted layer's frame is exactly its image.
- Array order is z-order, first = back. Max 6; a 7th add is refused with "A composite holds up to 6 images".
- Layer transform is in canvas space; crop is normalized to the layer's image.
- The scene `view` (CAP-5) and the scene `crop` (CAP-6) refer to the composite frame; a crop resets when the frame changes. `Scene.imageId` stays as the base (first) layer's image.
- **Composite frame** = bounding box of the visible, cropped layers. Grids, paper grid, guides, measuring points and "fit" use this frame. A one-layer scene behaves exactly as v0.2.0.
- Filters (CAP-9) apply to the whole composite. Background shows through the gaps between layers.

## Interaction (phone)

| Action | Behaviour |
| --- | --- |
| Show (library) | Replaces the scene with one layer, same as before |
| Add to canvas (library) | Adds a layer on top, fitted to half the composite frame, offset so it doesn't hide the layer below |
| Tap a layer on the preview | Selects it: phone-only outline and handles; gestures move, scale and rotate that layer |
| Tap empty area / Done | Clears the selection; gestures move the whole view (CAP-5) |
| Layers panel (Image tab) | Thumbnail list: drag to reorder, show/hide, mirror, crop, rotate ±90°, remove |

- Live layer gestures use the hot path: `layer.live` (hot frame) while dragging, `layer.set` (revisioned request) on release. The latency budget is the same as CAP-5.
- New requests: `layer.add`, `layer.set`, `layer.remove`, `layer.reorder` (any role) → `scene.layers` event with the full layer list. Each release or discrete change is one undo step.

## Elsewhere

- TV remote ◀ ▶ and gesture playlists show single images (one-layer scenes). The composite they replace stays reachable through undo and named scenes.
- Deleting a library image removes its layer from the current scene. Named scenes show a "missing image" placeholder for it.
- The phone colour picker and palette (CAP-10) sample the rendered composite preview.
