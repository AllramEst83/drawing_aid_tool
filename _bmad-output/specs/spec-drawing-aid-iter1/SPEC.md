---
id: SPEC-drawing-aid-iter1
companions:
  - ../spec-drawing-aid/SPEC.md
  - ../spec-phone-tv-connection/SPEC.md
  - composite-layers.md
  - image-fidelity.md
  - image-management.md
sources: []
---

> **Canonical contract.** This SPEC and the files in `companions:` are the complete, preservation-validated contract for what to build, test, and validate. Source documents listed in frontmatter are for traceability — consult them only if you need narrative rationale or prose color this contract intentionally omits.

# Drawing Aid iteration 1: composites, image fidelity, pruning, rename

## Why

A pain to solve, found by testing v0.2.0 on the real Pixel 9 Pro XL and Sony X90K. Images on the 4K TV look visibly compressed. The artist wants to combine several references into one composite to draw from. The library can't be pruned conveniently. The project and app id also get a final name. This spec is a change set on top of `../spec-drawing-aid/SPEC.md`: everything there still holds unless a constraint below overrides it.

## Capabilities

IDs continue the base spec's sequence, so the product has one ID space.

- **CAP-3 (amended success)**
  - **intent:** Unchanged from the base spec.
  - **success:** Uploaded file has no EXIF/GPS, has a long edge ≤ 4096 px and has gone through at most one lossy encode. An upright JPEG ≤ 4096 px keeps its original pixel data. It appears on every phone via `library.added`. Re-uploading the same image skips the transfer (`image-fidelity.md`).
- **CAP-20**
  - **intent:** A user builds a composite on the TV from up to 6 library images, arranging each as a free layer (move, scale, rotate, mirror, crop, order, hide).
  - **success:** With 6 layers, changing one layer leaves the others untouched and the TV matches the phone preview. A 7th is refused with a message. Dragging a selected layer meets the CAP-5 latency budget. Guides and filters cover the whole composite. The composite survives TV restart and reloads as a named scene (`composite-layers.md`).
- **CAP-21**
  - **intent:** The TV shows each image sharp and free of compression artefacts at full screen and when zoomed, for single images and composites alike.
  - **success:** The X90K output surface size is recorded. On the X90K, a test chart shows the line pairs the stored file resolves at 1× and 3× zoom, with no JPEG block artefacts. The sharper decode appears within 1 s of releasing a zoom. 6 full-screen layers stay within the decode budget over a 30-minute session with no out-of-memory error (`image-fidelity.md`).
- **CAP-22**
  - **intent:** The owner sees the images stored on the TV, with size, resolution and scene usage, and deletes any selection of them from the phone or with the TV remote.
  - **success:** Phone Manage mode and the TV drawer's Images view list every stored image with size on disk, resolution and a scene-usage badge. Deleting a 12-image selection takes one confirm, which names the space freed, and storage used drops by that amount. A controller phone cannot delete (`image-management.md`).

## Constraints

- **Rename:** Dart package `drawing_aid_tool`, app id `com.codedbykay.drawing_aid_tool`. The visible title stays "Drawing Aid". The Kotlin package, namespace and `package:` imports follow. The release keystore is unchanged.
- The new id installs as a separate app. Each device needs one manual install; the self-updater can't cross the change. The library, scenes and pairings start fresh.
- **Overrides in the base spec:**
  - CAP-3 success, as above.
  - The constraint "images stored at 2560 px and decoded once" is replaced by `image-fidelity.md`: stored at ≤ 4096 px and compressed at most once. Each layer decodes at its on-screen size, re-decodes after a gesture is released and never per live frame. All layers share one decode budget.
  - The app id constraint, as above.
  - `scene-protocol.md`: image prep step 3, scene `imageId` → `layers[]`, and `library.delete {id}` → `{ids}`.
  - `settings.md`: the upload row (≤ 4096 px, compressed at most once) and the default storage cap (500 images / 3 GB).
- The protocol version is bumped. No compatibility with 0.2.0 builds is needed.
- The TV is 4K and 32-bit with limited RAM. The total decoded image memory has one budget that all layers share.
- Image deletion stays owner-only. The TV remote counts as owner.

## Non-goals

- Per-layer filters, layer opacity, blend modes or masks.
- Flattening, exporting or saving a composite as a new image.
- Migrating the library, scenes or pairings from the old `com.codedbykay.drawing_poc` install.
- Sorting or filtering the manage view by last use.

## Success signal

- After a fresh install of `com.codedbykay.drawing_aid_tool` on both devices, the artist uploads 3 phone photos and builds a composite of them on the TV. Zoomed into one photo, the TV shows no visible compression. Afterwards they open Images in the TV drawer with the remote, mark two images and delete them, and the storage used drops.

## Assumptions

- The target is true 4K output, based on "the TV is 4K". First check the X90K surface size (`adb shell wm size`, `dumpsys display`). If Flutter renders at 1920×1080, a native 4K output path is in scope.
- The decode budget is 160 MB of decoded RGBA across all layers; tune on device.
- Tapping a layer on the phone preview selects it, and gestures then move that layer. With nothing selected, gestures move the whole view. The selection shows on the phone only.
- Guides, fit and measuring use the composite frame (the bounding box of the visible layers), so a one-layer scene behaves as before.
- "Show" replaces the scene with one image and "Add to canvas" adds a layer. Remote ◀ ▶ and playlists show single images.
- Deleting a library image removes its layer from the current scene. Named scenes show a placeholder.
