---
title: 'Image management on phone and TV'
type: 'feature'
created: '2026-11-22'
status: 'done'
route: 'dispatch'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** The owner cannot see what the TV stores or prune it in bulk; the library only deletes one image at a time (CAP-22).

**Approach:** Add a storage view on the phone and an Images view in the TV drawer, listing every image with size, resolution and scene use, with multi-select delete and one confirm that says what it frees (`image-management.md`).

</frozen-after-approval>

## Code Map

- `lib/tv/library/library_module.dart` -- `library.delete {ids}` (≤ 200, skips unknown, `deleteImages`), `library.list` `sort` + `bytes`/`onScreen`/`scenes`, `ImageUsageLookup`; `lib/tv/library/wiring.dart` passes `scene.imageUsage`
- `lib/tv/scene/scene_module.dart` -- `imageUsage()` (current layers + named scenes)
- `lib/tv/settings/storage_actions.dart` -- `managedImages()`, `deleteImages()`; `lib/tv/drawer/images_panel.dart` + `tv_drawer.dart` -- the Images panel
- `lib/phone/library/manage_sheet.dart` -- the storage manager; entry from `library_sheet.dart` (owner) and the Image tab; `lib/phone/phone_controller.dart` -- `LibraryItem` size/usage fields, `LibraryStats`, `libraryStats`, `deleteImages`
- `lib/format_bytes.dart` -- shared size text

## Implementation Notes

- Deleting an image removes its layer from the composite (story 4) and clears the screen when it was the only one; saved scenes keep a placeholder.
- The phone loads all pages (up to 5,000) so sorting and "Select all" cover the whole library; the TV grid shows 3 columns in the 600 px drawer panel and the drawer scrolls when 8 items do not fit a 540 px screen.
- Two layout overflows in the TV panel (button row, long delete label) were found by the widget tests and fixed (Wrap; "Frees X MB" on its own line).
- Tests: `library_module_test` (sort, fields, batch delete, owner only, layer removal), `manage_sheet_test`, `tv_images_panel_test`, `tv_drawer_test` (Images item).
- Not verified on device: D-pad movement between thumbnails and thumbnail loading speed with several hundred images on the X90K.
