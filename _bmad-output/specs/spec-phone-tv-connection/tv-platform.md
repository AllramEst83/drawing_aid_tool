# TV platform (Sony X90K and Android TV)

- **Build:** `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart`. The X90K is 32-bit only.
- **Server lifetime:** the server lives inside the TV app's Activity, with no foreground service. If the user switches apps, phones go offline until it is reopened. Apps make reopening cheap (e.g. restore last state).
- **Keep screen on** (`wakelock_plus`) while content shows, so Google TV's screensaver doesn't start mid-session.
- **Overscan:** some picture modes crop the edges. Apps that draw near the edges offer a calibration screen (four corner markers, D-pad) and store the visible area.
- **D-pad:** every focusable element uses `TvFocusable` (focus ring from Family Hub). The basics of each app must work with the remote alone.
- **App id:** each app has its own id so it installs next to the others. Changing an app's id makes a separate install: the self-updater can't cross the change, and data starts fresh.
- **Release keystore from day one,** backed up. Without it, the installed TV app can't be updated.

## Wi-Fi updates (CAP-10)

- On the dev PC, `tool/serve_tv_update.dart` serves `update.json` (version, versionCode, url, sha256) and the APK.
- On the TV, `TvUpdater` / `UpdateManifest` check the saved source, download with progress, verify sha256 and open the Android installer through the `installer` method channel.
- Bump `versionCode` in `pubspec.yaml` on every release. A phone that gets `upgrade_tv` points the user to the TV's update action.
