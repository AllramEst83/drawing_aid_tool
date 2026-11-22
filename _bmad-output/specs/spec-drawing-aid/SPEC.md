---
id: SPEC-drawing-aid
companions:
  - ../spec-phone-tv-connection/SPEC.md
  - scene-protocol.md
  - image-tools.md
  - phone-ux.md
  - tv-ui.md
  - settings.md
sources: []
---

> **Canonical contract.** This SPEC and the files in `companions:` are the complete, preservation-validated contract for what to build, test, and validate. Source documents listed in frontmatter are for traceability — consult them only if you need narrative rationale or prose color this contract intentionally omits.

# Drawing Aid: TV reference display with a phone remote

## Why

A vision to realize, built on a proven connection layer. The 4K TV becomes a big window onto reference images and sceneries; the artist draws them on **paper**, never in the app. The phone chooses what the window shows and how: framing, guides, value views, timed sequences, the tools artists use to read a reference. The phone is the remote and editor; the TV is the display and the source of truth. The phone/TV connection spec (`../spec-phone-tv-connection/SPEC.md`, proven in Family Hub on the target Sony X90K) already covers pairing, multi-phone sync, low-latency live gestures and Wi-Fi updates, so this work reuses that layer and spends its effort on the tools and on a phone UI a first-time user understands without help.

## Capabilities

- **CAP-1**
  - **intent:** A user pairs a phone with the TV by scanning a QR code or typing a PIN, and later reconnects without repeating it.
  - **success:** QR scan pairs with no further input; PIN path pairs after one correct entry; after a TV IP change the phone reconnects through mDNS with no user action (connection spec `pairing-and-security.md`).
- **CAP-2**
  - **intent:** Up to 8 phones can be connected at once; the first paired phone is owner, later ones controllers; the owner can forget one phone or all.
  - **success:** 9th phone gets `conflict`; a controller gets `forbidden` on owner actions; "Forget all phones" closes every socket and their tokens stop working.
- **CAP-3**
  - **intent:** A user adds images to the TV library from the phone gallery, camera, or another app's Share menu.
  - **success:** Uploaded file has no EXIF/GPS, long edge ≤ 2560 px (4K TV), appears on every phone via `library.added`; re-uploading the same image skips the transfer.
- **CAP-4**
  - **intent:** A user finds and manages library images by recent use, favourites, albums and name search; the owner can delete.
  - **success:** Each of the four views returns the expected images in a test library; when the storage cap is hit the owner gets "library full" with a cleanup action and nothing is deleted silently.
- **CAP-5**
  - **intent:** A user shows an image on the TV and zooms, pans, rotates and mirrors it with gestures on the phone, with the TV following the fingers.
  - **success:** Finger → TV under 50 ms typical and under 100 ms worst case on the X90K, measured with the profiling overlay; release persists the view.
- **CAP-6**
  - **intent:** A user crops the reference to the area they are drawing.
  - **success:** Crop survives restart; image-space overlays align to the cropped image.
- **CAP-7**
  - **intent:** A user lays composition guides over the image (grid, paper grid, thirds, golden grid and spiral, diagonals, centre lines, custom lines).
  - **success:** Overlay geometry from the shared package matches golden values at several view transforms; paper grid reports the correct cell size for a given paper size.
- **CAP-8**
  - **intent:** A user measures the reference: angles between points, true vertical/horizontal plumb lines, and lengths relative to a chosen unit length.
  - **success:** Angle, plumb and ratio readouts match the geometric truth within 0.5° / 1% on test images, on phone and TV alike.
- **CAP-9**
  - **intent:** A user studies values and colour through non-destructive filters and can flip back to the original instantly.
  - **success:** Every filter in `image-tools.md` renders on the TV at display frame rate with GPU only; holding "compare" shows the unfiltered image while held.
- **CAP-10**
  - **intent:** A user taps a point on the phone preview to read its colour and value, and sees the image's dominant palette.
  - **success:** Picker reports hex and value step 1–10 for a known test image; computed on the phone with no TV round trip.
- **CAP-11**
  - **intent:** A user runs timed sessions: a stopwatch, gesture-drawing playlists that auto-advance images, and break reminders.
  - **success:** Phone and TV countdowns differ by under 100 ms; the playlist advances on time with no phone connected.
- **CAP-12**
  - **intent:** A user undoes and redoes scene changes, saves and recalls named scenes, and finds the last scene restored when the TV app opens.
  - **success:** Undo restores the exact previous scene state; a named scene reloads identically after TV restart.
- **CAP-14**
  - **intent:** A first-time user operates the phone app without instructions.
  - **success:** In a hallway test, 4 of 5 new users pair, put an image up, add a grid, switch to greyscale and undo, unaided, within 3 minutes (`phone-ux.md`).
- **CAP-15**
  - **intent:** The TV is usable with its remote alone for the basics during a session.
  - **success:** Next/previous image, toggle grid, toggle greyscale, reset view and pause timer all work by D-pad with no phone connected (`tv-ui.md`).
- **CAP-16**
  - **intent:** A user opens a drawer on the TV with the remote to reach pairing, connected phones, settings, update check, about and exit.
  - **success:** Drawer opens and closes with the remote from the viewer; "Exit app" asks for confirmation, warns that phones go offline, then closes the app.
- **CAP-17**
  - **intent:** The TV app updates itself over the LAN from the dev PC.
  - **success:** With `serve_tv_update` running, "Check for updates" in the drawer shows the new version, downloads with progress, verifies sha256 and opens the installer; a phone receiving `upgrade_tv` points the user to this action.
- **CAP-18**
  - **intent:** The owner adjusts TV settings that are not drawing tools (display, screen, storage, pairing, language, update source, diagnostics, reset).
  - **success:** Every setting in `settings.md` §TV persists across restart and takes effect without reinstall.
- **CAP-19**
  - **intent:** Each user adjusts phone settings that are not drawing tools (appearance, handedness, haptics, units, paper defaults, upload quality, paired TVs, help).
  - **success:** Every setting in `settings.md` §Phone persists across app restart.

## Constraints

- Connection, pairing, protocol, hot-path, file transfer and security rules follow `../spec-phone-tv-connection/SPEC.md`; this app adds its modules, messages and scene model in `scene-protocol.md` and overrides nothing in the connection spec.
- TV is a Sony XR-55X90K: 32-bit ARM, weak CPU. All filters are GPU (`ColorFilter` / `FragmentShader`); a live frame repaints only the changed layer; no per-pixel CPU work on the TV UI thread.
- All tools are non-destructive: the stored original is never modified; tools are scene state.
- Phone-only computation (colour picker, palette) stays on the phone.
- TV is 4K: images are stored with a long edge of 2560 px and decoded once at that size.
- Phone and TV render the scene with one shared Dart package, so the preview matches the TV.
- LAN only: no internet backend, no accounts, no cloud; updates come from the dev PC, not a store.
- Phones: Android 8.0+. One Flutter project, entry points `main_phone.dart` / `main_tv.dart`, app id `com.codedbykay.drawing_poc`, release keystore from day one.
- Owner-only (or TV remote): deleting images, forgetting phones, changing TV-wide settings, installing updates. Scene display state is open to any role.

## Non-goals

- Drawing or painting on the phone or TV, or bringing the user's own drawing into the app (no photographing the paper, no drawing overlay); the app only shows images, the artist draws on paper.
- Editing or saving modified copies of images (exporting a filtered image is out).
- iOS, web, or non-Android-TV displays.
- Family members, profiles or parent/child roles from Family Hub.
- Internet image search, cloud sync, Play Store distribution.
- Controlling two TVs at the same time from one phone (several saved, one active).

## Success signal

- An artist with no instructions pairs a phone by QR, sends a photo from the gallery, adds a 4×4 paper grid, switches to 3-value notan, mirrors the image, and runs a 10 × 1-minute gesture playlist, with the TV following every pinch under 100 ms. Afterwards the owner, using only the TV remote, opens the drawer, installs a newer build served by `serve_tv_update`, and exits the app.

## Assumptions

- TV drawer opens with **Back** on the viewer (Back in the drawer closes it); the Menu key also opens it where the remote has one.
- The phone stays a preview-based editor, plus a preview-less lock mode.
- UI language is English with externalized strings; Family Hub's Swedish updater messages are translated.
- The update source URL is entered once on the TV and saved; the TV checks quietly at start and only speaks up when an update exists.
- Paper grid, share-to-app and gesture-drawing playlists are v1.

## Decisions on former open questions

- The server lives only while the TV app is open; no foreground service. When the TV answers but the app is closed or gone, the phone says "Drawing Aid isn't open on the TV. Open it with the remote." Restore-last-scene makes reopening cheap.
- Per-scene display state (background, overlays, filters) is any role; TV-wide defaults and calibration (overscan, default background, language, storage, update source) are owner or TV remote only.
- Undo history is session only and cleared on TV start; restore-last-scene and named scenes cover persistence.
