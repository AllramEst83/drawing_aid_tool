# Build and deploy: Drawing Aid

One Flutter project, two apps built from two entry points, both with the application id `com.codedbykay.drawing_aid_tool` (a phone and a TV never share a device, and the id is distinct from Family Hub, so both can sit on the same TV).

| App | Entry point | Target | Output |
| --- | --- | --- | --- |
| TV (Sony XR-55X90K, Google TV, Android 12, **32-bit ARM**) | `lib/main_tv.dart` | `android-arm` | `build/app/outputs/flutter-apk/app-release.apk` (about 23 MB) |
| Phone (Android 8.0 / API 26 or newer) | `lib/main_phone.dart` | phone ABI | `build/app/outputs/flutter-apk/app-release.apk` |

Both builds write to the same output path, so **copy or rename each APK right after building it** (see the examples below).

## 1. Prerequisites

- Flutter stable (the project was built with 3.47) and the Android SDK; check with `flutter doctor`.
- `adb` on your PATH (part of Android platform-tools).
- The phone and the TV on the **same Wi-Fi network** (home Wi-Fi, no guest network or client isolation). A DHCP reservation for the TV in your router makes reconnecting almost instant, but is optional.
- First time only: `flutter pub get`. After changing the database schema or tables, run `dart run build_runner build --delete-conflicting-outputs`.

## 2. Create the release keystore (once, back it up)

Do this before your first real release. **Without the same keystore you can never update an installed app**: Android refuses an update signed with a different key, and you would have to uninstall (losing the TV's pairings, images and scenes).

```bash
keytool -genkey -v -keystore android/app/upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias drawing_poc
cp android/key.properties.example android/key.properties
```

Edit `android/key.properties` with the passwords you chose:

```
storePassword=<your password>
keyPassword=<your password>
keyAlias=drawing_poc
storeFile=upload-keystore.jks
```

- `key.properties`, `*.jks` and `*.keystore` are git-ignored. Never commit them.
- **Back up `upload-keystore.jks` and the passwords** somewhere safe (password manager plus an offline copy).
- If `android/key.properties` is missing, a release build still succeeds but is signed with the **debug key** and prints a warning. Such an APK can never be updated by a build signed with the real key. Use the real keystore for anything you install on the TV for good.

## 3. Versions

`pubspec.yaml` has `version: 0.1.0+1`: the part before `+` is the display name, the number after `+` is the **versionCode**. **Increase the versionCode for every release you want the TV to update to** (for example `0.1.1+2`). The TV only offers an update when the served versionCode is higher than the installed one.

## 4. Build

Always run from the project root.

**TV APK (32-bit ARM only):**

```bash
flutter build apk --release --target-platform android-arm -t lib/main_tv.dart
cp build/app/outputs/flutter-apk/app-release.apk build/drawing-aid-tv.apk
```

`--target-platform android-arm` is required: the Sony is 32-bit only, and the build strips the other ABIs to keep the APK small. The serve tool warns if the APK is over 35 MB.

**Phone APK:**

```bash
flutter build apk --release -t lib/main_phone.dart
cp build/app/outputs/flutter-apk/app-release.apk build/drawing-aid-phone.apk
```

For a quick test build on a phone you can use `flutter build apk --debug -t lib/main_phone.dart`, or run it directly with `flutter run -t lib/main_phone.dart`.

**Optional: profiling overlay on the TV** (frame time and gap between live frames, for latency checks). It is also a setting in the TV drawer, under Settings, Diagnostics. To default it on in a build:

```bash
flutter build apk --release --target-platform android-arm -t lib/main_tv.dart --dart-define=PROFILE_OVERLAY=true
```

## 5. Install the TV app (first install, over ADB)

The first install has to go over ADB. Later updates use Wi-Fi (section 7).

1. On the TV enable developer options: Settings, System, About, press "Android TV OS build" seven times. Then Settings, System, Developer options: turn on **USB debugging** (or network debugging).
2. Find the TV's IP address (Settings, Network) and connect:

   ```bash
   adb connect <tv-ip>:5555
   adb devices          # the TV should be listed as "device"; accept the prompt on the TV
   ```
3. Install and launch:

   ```bash
   adb -s <tv-ip>:5555 install -r build/drawing-aid-tv.apk
   adb -s <tv-ip>:5555 shell monkey -p com.codedbykay.drawing_aid_tool -c android.intent.category.LEANBACK_LAUNCHER 1
   ```
   The app is called **Drawing Aid** and appears in the TV's app row.
4. If the install fails with a signature error, an older build signed with a different key is installed: `adb uninstall com.codedbykay.drawing_aid_tool` first (this deletes its data).

**Picture mode:** set the TV to **Graphics, PC or Game** mode. The default modes sharpen and boost colour, which distorts the values you are studying.

**Overscan:** if your picture mode crops the edges, open the drawer (Back on the remote), Settings, Overscan, and line the markers up with the screen edges.

## 6. Install the phone app

Either:

- **ADB (USB cable, or Wi-Fi debugging):**
  ```bash
  adb devices
  adb -s <phone-serial> install -r build/drawing-aid-phone.apk
  ```
- **Without a computer:** copy `drawing-aid-phone.apk` to the phone, open it in a file manager and allow "Install unknown apps" for that file manager when asked.

The phone needs camera permission (to scan the pairing QR code and, optionally, to take photos) and Wi-Fi/multicast (to find the TV).

### Pair phone and TV

1. Open Drawing Aid on the TV.
2. On the TV press **Back** on the remote (the drawer opens), then **Pair a phone**: a QR code and a 4-digit PIN appear (they expire after 2 minutes and rotate).
3. Open Drawing Aid on the phone and follow the first-run guide: scan the QR code, or pick the TV from the list and type the PIN.
4. The **first** phone you pair becomes the **owner** (it can delete images, forget phones and change TV settings); later phones are **controllers**. "Forget all phones" in the TV drawer resets this.

If the phone cannot find the TV, the router may block multicast (guest Wi-Fi, AP isolation, some mesh systems). Use the QR code, or type the TV's address manually on the connect screen. The TV listens on port **8771** (a random port is used if it is taken; the QR code and the discovery announcement always carry the real one).

## 7. Update the TV over Wi-Fi (after the first install)

Run these on your development PC, which must be on the same network as the TV.

1. Bump the versionCode in `pubspec.yaml` (section 3).
2. Build the TV APK (section 4). Use the **same keystore** as the installed build.
3. Serve it:

   ```bash
   dart run tool/serve_tv_update.dart build/app/outputs/flutter-apk/app-release.apk
   # optional: a port and the TV address (to pick the right network interface)
   dart run tool/serve_tv_update.dart build/app/outputs/flutter-apk/app-release.apk 8099 --tv=<tv-ip>
   ```
   It prints something like `http://192.168.1.133:8099/update.json` and keeps serving until you press Ctrl+C. It serves `update.json` (versionCode, versionName, sha256) and `drawing-aid-tv.apk`. You can rebuild the APK while it runs; the checksum is recomputed.
4. On the TV: press **Back**, open **Check for updates**, and enter the printed address once (it is saved; `http://` and `/update.json` are added for you).
5. Choose **Install**. The TV downloads the APK with a progress bar, verifies the sha256 (an update without a checksum is refused), and opens the Android installer. Confirm the install.
6. The first time, Android asks you to allow Drawing Aid to **install unknown apps**; the drawer explains this. Allow it, then press Install again.

The TV also checks quietly at start (if an update address is saved and "Check at start" is on in Settings, Updates) and shows a badge on **Check for updates** plus one message when a newer version exists.

If a phone is newer than the TV app it shows "update the TV": use the steps above.

## 8. Daily use and good to know

- The TV app serves the connection while it is open. If you switch to another TV app the phones show "Drawing Aid isn't open on the TV. Open it with the remote." and reconnect by themselves when you reopen it.
- Close the app on purpose with **Back, Exit app** (confirm). Connected phones go offline.
- Photos never leave your local network. The phone removes location and other metadata and scales images to 2560 px before sending them. The TV stores them privately inside the app.
- The TV library holds at most 500 images or 1.5 GB by default (change under Settings, Storage). When full, nothing is deleted automatically: the owner phone gets a "Library full" message with **Remove oldest unused**.
- "Factory reset" in the TV Settings removes images, scenes, phones and settings.

## 9. Check a build before you ship it

```bash
flutter analyze
flutter test
(cd packages/drawing_scene && flutter test)
```

All three should pass. Verify the installed TV build with `adb shell dumpsys package com.codedbykay.drawing_aid_tool | grep -E "versionCode|versionName"`.

## 10. Troubleshooting

| Problem | What to try |
| --- | --- |
| `adb install` says "INSTALL_FAILED_UPDATE_INCOMPATIBLE" | The installed app was signed with a different key. `adb uninstall com.codedbykay.drawing_aid_tool` and install again (data is lost). |
| `adb install` says "INSTALL_FAILED_NO_MATCHING_ABIS" | You installed the phone build on the TV or the reverse. The TV needs the `android-arm` build. |
| TV shows no update | The versionCode in `pubspec.yaml` was not increased, or the PC and TV are not on the same network, or a firewall blocks the serve port (allow it for private networks). |
| "Download damaged, try again" | The APK changed while downloading, or the network dropped. Press Try again. |
| Phone cannot find the TV | Same Wi-Fi? Router multicast or client isolation off? Use the QR code or the manual address. |
| Phone says "TV not found" but the TV is on | The TV app may be closed (the message would say so) or the TV got a new IP. Pair again with the QR code, or give the TV a DHCP reservation. |
| Pairing refused | "Pairing is turned off" in TV Settings, Pairing: turn it on again. A phone already paired to another TV can be re-paired from the phone's Settings, Saved TVs, Pair another TV. |
| Image edges are cut off on the TV | Use a Graphics, PC or Game picture mode and run overscan calibration in TV Settings. |
| TV screen goes dim | Settings, Screen: "Dim after" and "Keep screen on while an image shows". Any key press or a phone connecting wakes it. |

## 11. What has not been verified on hardware

All 16 planned stories are built (version 0.2.0). Every story was reviewed and its tests pass, but the following has only been tested with simulated input, not on the real TV and phone:

- Pairing, the drawer focus selector and Back/Menu behaviour were checked on the Sony by hand; nothing newer has been.
- **Filters on the TV:** notan and outline use two shaders (`posterize.frag`, `edge.frag`). If a shader cannot load, the phone's Values panel says "Notan and Outline are not available on this device". Check this on the Sony, and watch for stutter while a filter is on and you pinch.
- **Latency:** finger-to-TV delay under 100 ms is a target; turn on Settings, Diagnostics, Profiling overlay to read it.
- **Self-update installer:** the "Install unknown apps" screen and the Android installer hand-off.
- **TV remote shortcuts:** ◀ ▶ change image, ▲ toggles a grid, ▼ toggles greyscale, OK pauses the timer (or hides guides), holding OK resets the view. Also listed in the TV drawer under "Remote shortcuts".
- **Overscan calibration, dimming, timer end-of-pose sound** (`SystemSound` may be silent on some TVs; the screen flash always works).
- The phone to TV photo upload with a large camera photo, and the share-to-app and camera flows.

See `_bmad-output/specs/spec-drawing-aid/` for the spec, the story list and each story's review log. Each story's "Auto Run Result" lists its own residual risks.
