---
title: 'Per-layer decode within a memory budget'
type: 'feature'
created: '2026-11-22'
status: 'done'
route: 'dispatch'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** The TV decoded every image once at a fixed 2560 px, so a 4K panel showed an enlarged picture and zoom only stretched it (CAP-21).

**Approach:** Decode each layer at the size it is shown at (its pixels on screen at the current zoom, never above its stored size) within one 160 MB budget, decode again once the view rests, and swap without a flash (`image-fidelity.md` §Decoding).

</frozen-after-approval>

## Code Map

- `lib/tv/scene/decode_plan.dart` -- `planDecodeEdges` (screen px per canvas unit × layer scale × stored size; hidden layers 256 px; budget scaling by √(budget/total)), `needsRedecode` (up when 5 % more is wanted, down when 2× too much is held)
- `lib/tv/scene/viewer.dart` -- `TvSizedImageDecoder`, `storeSizedDecoder` (`allowUpscaling: false`), `sizedDecoder` + `redecodeDelay` (300 ms) on `TvViewer`; single-flight `_pump` picks missing images first, then re-decodes; old decode is retired post-frame
- `lib/main_tv.dart` -- the real TV passes `storeSizedDecoder`; without one the viewer keeps the old single `decoder`

## Implementation Notes

- A re-decode waits until `module.view`, the scene or the screen size stop changing for `redecodeDelay`; live frames never decode. The first decode of an image is not delayed.
- Default budget 160 MB decoded RGBA over all layers (assumption in the spec, tune on device); a layer used twice gets the sharper decode once. At fit, 4096×3072 on 3840×2160 now decodes at 2880 px (was 2560).
- A failed sharper decode keeps the picture on screen and is not retried until the plan changes.
- **Known limit:** a composite is drawn into one image of at most 3840 px on its long edge (`kCompositeMaxEdge`), so zooming into a composite does not gain detail beyond the panel resolution; a single image zoomed in does. Drawing layers straight to the screen (or tiling the composite) would lift this; not done to stay inside the TV's memory.
- Tests: `decode_plan_test` (sizes, budget, redecode rule), `tv_viewer_decode_test` (size at fit, no decode during live zoom, one sharper decode after rest, old picture stays until the new is ready and is released, smaller on zoom-out, six layers in budget, plain decoder unchanged), sized decoder cases in `tv_decoder_test`.
- Not verified on device: the test-chart check at 1× and 3× zoom, the 30-minute six-layer session and memory use on the X90K (needs the TV).
