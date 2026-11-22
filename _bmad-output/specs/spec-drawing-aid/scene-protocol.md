# Drawing Aid protocol on the connection layer

App-specific part of the phone/TV protocol. Transport, pairing, hot path, file-transfer pattern and versioning follow `../spec-phone-tv-connection/SPEC.md`. App parameters: `_drawaid._tcp`, port 8771, `drawaid://`.

## Modules

| Module | Holds |
| --- | --- |
| `scene` | Current image, view, crop, overlays, filters, timer, background |
| `library` | Images: list, rename, favourites, albums, delete, stats, cleanup |
| `settings` | TV-wide settings (`settings.md` §TV) |
| `devices` | From the connection layer |

## Image upload (phone)

1. Pick from the gallery or camera, or receive images through share-to-app.
2. Apply the EXIF orientation and **strip all metadata** (location!).
3. Downscale so the long edge is at most **2560 px**, JPEG quality about 88. Use PNG only for transparency or line art.
4. SHA-256 the result. `image.exists {sha256}` → skip if the TV already has it.

## Image routes

| Route | Auth | Body / response |
| --- | --- | --- |
| `POST /images` | token | Raw `image/jpeg` or `image/png`, `X-Image-Name`, `X-Image-Sha256`. Max **20 MB**. `201 {id, w, h, sha256}` |
| `GET /images/<id>/thumb.jpg` | token | 320 px thumbnail for the library grid |
| `GET /images/<id>/preview.jpg` | token | ~1280 px copy for the phone preview |
| `GET /images/<id>/full.jpg` | token | Stored image |
| `DELETE /images/<id>` | owner | Same as `library.delete` |

The upload broadcasts `library.added {id, name, w, h}`. Thumb and preview are made in a background isolate.
Storage: `images/<id>.jpg`, `_thumb.jpg`, `_preview.jpg` in the private files dir. Table `images (id, name, w, h, sha256, bytes, created_at, last_used_at)`. Cap 500 images / 1.5 GB, with "library full" plus "remove oldest unused". Nothing is deleted silently.

## Scene model

```jsonc
{
  "imageId": "img_42",
  "view":    { "scale": 1.0, "cx": 0.5, "cy": 0.5, "rot": 0, "flipH": false, "flipV": false },
  "crop":    { "x": 0, "y": 0, "w": 1, "h": 1 },
  "overlays": [ { "id": "ov1", "kind": "grid", "space": "image", "params": { "cols": 4, "rows": 4, "color": "#FFFFFF", "opacity": 0.6, "width": 2 } } ],
  "filters": { "greyscale": true, "posterize": 0, "blur": 0, "contrast": 1.0, "invert": false },
  "timer":   { "mode": "off" },
  "rev": 128
}
```

- **Image space:** `(0,0)`–`(1,1)` of the cropped image. Overlays there move and zoom with the image.
- **Screen space:** `(0,0)`–`(1,1)` of the visible TV area after overscan calibration.
- **View:** `scale` is relative to fit (1.0). `cx, cy` is the image point at the screen centre. `rot` in degrees around the screen centre, then the flips.
- **One renderer:** the scene model, view math, overlay painters and filters live in the shared package `drawing_scene`. The phone preview (~1280 px) uses the same code as the TV.
- **Persistence:** the current scene saves debounced (~1 s) after the last discrete change and on pause, never per live frame. Named scenes via `scene.save/load/delete`.
- **TV decode:** each image decodes once at ≤ 2560 px. Zoom and pan only transform it.

## Message catalogue

All requests answer `ok`/`err`. "Event" = the revisioned broadcast that follows.

| `t` | Kind | Role | Payload | Event |
| --- | --- | --- | --- | --- |
| `image.select` | request | any | `{imageId}` | `scene.image` |
| `view.live` | hot | any | `{seq, v}` | relayed hot |
| `view.set` / `view.reset` | request | any | `{v}` / `{}` | `view.changed` |
| `crop.set` | request | any | `{x, y, w, h}` | `crop.changed` |
| `overlay.add` | request | any | `{kind, space, params}` → `{id}` | `overlay.added` |
| `overlay.live` | hot | any | `{id, seq, params}` | relayed hot |
| `overlay.update` / `overlay.remove` | request | any | `{id, params}` / `{id}` | `overlay.updated` / `overlay.removed` |
| `filters.set` | request | any | partial filters | `filters.changed` |
| `filters.peek` | hot | any | `{on}` | relayed hot |
| `timer.start` / `timer.stop` | request | any | `{mode, seconds, playlist?}` | `timer.changed` (absolute `endsAt`) |
| `scene.undo` / `scene.redo` | request | any | `{}` | `scene.restored` (full scene) |
| `scene.save` / `scene.load` / `scene.delete` | request | any / any / owner | | `scene.saved` / `scene.restored` / `scene.deleted` |
| `image.exists` | request | any | `{sha256}` → `{id?}` | — |
| `library.list` | request | any | `{cursor?}` → `{items, next?}` | — |
| `library.rename` | request | any | `{id, name}` | `library.updated` |
| `library.delete` | request | owner | `{id}` | `library.deleted` |
| `library.stats` / `library.cleanup` | request | any / owner | | — / `library.deleted` per image |
| `settings.set` | request | owner | partial TV settings | `settings.changed` |

## Overlay kinds

| `kind` | Parameters |
| --- | --- |
| `grid` | `cols, rows` or paper grid (paper size, orientation), colour, opacity, width, `diagonals` |
| `thirds` | colour, opacity |
| `golden_grid` | phi lines (0.382 / 0.618) |
| `golden_spiral` | `corner` (tl/tr/bl/br), `rot`, colour |
| `diagonals` | baroque/sinister, reciprocal diagonals (dynamic symmetry) |
| `centre` | crosshair / centre lines |
| `custom_lines` | user lines in image space |
| `angle`, `plumb`, `ruler`, `pins` | measuring tools (`image-tools.md`) |

## App platform notes

- **Picture mode:** tell the user to use Graphics / PC / Game mode. Default modes sharpen and boost colour, which distorts the values the artist is studying.
- Remote-only basics: `tv-ui.md`.
