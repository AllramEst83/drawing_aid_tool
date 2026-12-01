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

## Phone: "Manage storage"

- Owner only: a storage icon in the library header and a "Manage storage" row in the Image tab. Controllers don't see them.
- A list of every image: thumbnail, name, resolution and size, and "On screen" / "In N scenes" badges. Header: used vs cap with a bar. Sort: Newest, Size (largest first), Name.
- Tap rows to select, or "Select all" / "Clear". The delete button says what it frees ("Delete 12 (frees 48.0 MB)"). One confirm: "Delete 12 images? Frees 48.0 MB." plus "3 are used in saved scenes. They will show as missing there." and "One is on the TV screen now." when they apply.

## TV: drawer → "Images"

- A thumbnail grid browsed with the D-pad. OK marks or unmarks the focused image; "Mark all" / "Clear marks"; "Delete N marked" with "Frees X MB" shown under it.
- The confirm dialog carries the same text as the phone's. Focus starts on "Cancel".
- The TV remote counts as owner. "Images" sits above Settings in the drawer.

## Wire and effects

- `library.delete {ids: [...]}` (owner) → one `library.deleted {id}` event per image. A single `id` is still accepted; `ids` takes up to 200 and skips unknown ones, replying `{deleted: [ids]}`.
- `library.list` takes `sort` (`added`, `size`, `name`) and its entries add `bytes`, `onScreen` and `scenes` (named scenes using the image). `library.stats` supplies the header totals.
- A deleted image's layer leaves the current scene. Named scenes show the missing-image placeholder (`composite-layers.md`).
