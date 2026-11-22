# Image management (CAP-22)

A pruning view of the images stored on the TV. It adds to the library (CAP-4) and to the storage settings ("Remove oldest unused…", "Delete all").

## Shown per image

| Field | Notes |
| --- | --- |
| Thumbnail and name | As in the library |
| Size on disk | All stored files for the image (full, preview, thumb) |
| Resolution | Stored pixel size, e.g. 4096×3072 |
| Used in scenes | Badge "On screen" (current scene) or "In 2 scenes" (named scenes) |

Header: total used vs the cap ("2.1 of 3 GB · 412 images") and the space the current selection frees. Sort: date added (default), size, name.

## Phone: Library → "Manage"

- Owner only. Controllers don't see the "Manage" entry.
- Multi-select by tapping thumbnails, plus "Select all in view". Delete selected → one confirm: "Delete 12 images? Frees 48 MB." If any selected image is used in a scene: "3 are used in scenes. They'll show as missing there."

## TV: drawer → "Images"

- Thumbnail grid browsed with the D-pad. OK marks or unmarks the focused image. A "Delete marked" button sits at the top of the grid.
- The confirm dialog matches the phone's. Focus starts on "Cancel".
- The TV remote counts as owner. Add an "Images" item to the drawer in base `tv-ui.md`, above Settings.

## Wire and effects

- `library.delete {ids: [...]}` (owner) → one `library.deleted {id}` event per image. A single `id` is still accepted.
- `library.list` entries add `bytes`, `w`, `h` and `sceneRefs`. `library.stats` supplies the header totals.
- A deleted image's layer leaves the current scene. Named scenes show the missing-image placeholder (`composite-layers.md`).
