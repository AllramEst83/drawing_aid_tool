# Phone screens (CAP-23–26, 28–30)

Each section names its board in `docs/design/` (`.dc.html`). The board is the visual reference; the notes below are the load-bearing rules and changes. Limits shown on boards are replaced by the code's (8 phones, 12 guides, 6 layers).

## Components (S2)

- **Top bar** (64 dp): status chip (TV name + state), Lock, Settings. Labelled icon buttons are 48×48 with a 22 icon and an 11 label. Tapping the chip opens Settings when online and retries when offline. The left-handed layout mirrors the top bar and the quick row; the toolbar keeps its order.
- **Toolbar** (72 dp): Image, Frame, Guides, Values, Timer. Tapping the open tab closes its sheet. A running timer adds an amber dot to Timer.
- **Docked sheet:** non-modal with no scrim, snapping to peek 30 %, half 50 % or full 92 %. Header: tab icon, title, Reset. The Back gesture closes it. Peek shows one row.
- **Full-screen editor** (crop, QR scanner): Cancel left, title centre, Apply right. It covers the toolbar. Corner and edge handles are 48 dp.
- **Preview:** radius 14 with the picture glow. Layer selection is a 2 px accent line between two 1 px black lines, shown on the phone only. Guide handles are 22 dp rings with a 48 dp hit area.
- **Active-tool strip:** below the picture, never on it. It scrolls sideways when it overflows. Each chip's × reads "Switch off <tool>" to a screen reader and has a 48 dp hit area.
- **Coach mark:** shown once and gone on first touch.
- **Inputs:** segmented control 48 dp; switch tile 64 dp where the whole row toggles; slider (24 thumb, 48 hit area, tabular figure that never moves, signed sliders fill from centre, a 40 % halo while dragging); stepper Fewer/More; choice chips (32 look, 48 hit); colour swatches; dropdown; text fields 52 dp at 16 sp; PIN as four cells.
- **Lists:** thumbnail tile 64 dp; checkbox tile with badges; thumbnail grid tile (normal, favourite, selected, broken with "Reload thumbnail"); layer row (Mirror, Turn 90°, Crop, Bring forward, Send back, Remove; limits disable buttons; hidden layers dim).
- **Buttons:** 48 standard, 52 full-width, radius 12. Danger is outlined at row level. Filled red appears only on a final confirm.
- **Upload rows:** Waiting, Preparing, Sending N %, Sent, Already on TV, Couldn't send + Try again, Library full. The owner sees "Remove oldest unused"; controllers see "Ask the owner to free space".
- **Feedback:** snackbar 2.4 s above the toolbar. Progress bar neutral, amber over 90 %, red when full. Every list has loading, empty and error states. Error copy is "Couldn't X. Try again." with a retry where one helps.
- **Dialogs:** radius 28, ink-200 on a 62 % scrim. Cancel is a text button left of the action. Dialogs with a keyboard sit high so the keyboard never covers them.

## First run and Connect (P1)

- Three onboarding steps. Skip is always top right. Back appears from step 2, outlined. The last step's button reads "Get started" and opens Connect. Replay lives in Settings › About.
- Connect: the "Scan QR code on the TV" button is the largest control. Discovered TVs list under it. "Search again" is a tonal app-bar action. "Type the address" opens from the foot so the fields sit above the keyboard. The empty list explains how to check the Wi-Fi.
- QR scanner: full screen, camera only, Close tonal top left. A good scan pairs at once.
- PIN dialog: four cells with the active one rimmed in accent. Pair enables at four digits.
- The six pairing messages keep their current words: a coral alert icon, a plain sentence and one action, shown inline in the dialog or as a banner on Connect or Main.

## Main (P2) — CAP-24

- Layout, top to bottom: top bar, preview, active-tool strip, quick row (Undo, Redo, Mirror, Fit), Recent filmstrip (last 6 images + Library link), toolbar.
- **Changes:** chips move off the preview. Undo/Redo move from the top bar to the quick row. Recent is new. Sheets become docked and non-modal.
- With nothing showing: picture-dependent tools are disabled, and Add images and Camera sit inside the empty preview. The Recent empty state reads "No pictures yet".
- With a layer selected: Done replaces Mirror and Fit, with the caption "Layer N of M". The frame holds still during a drag and re-fits on release.
- A change from another phone shows a snackbar naming that phone.
- Share into the app opens a "Send N images to <TV>?" confirm. Progress then appears in the Image tab's upload list.

## Connection states (S1, P2) — CAP-25

| State | Colour · icon | Copy | Actions | Preview |
| --- | --- | --- | --- | --- |
| Connected | ok · TV | "Connected" | — | Live |
| Reconnecting | warn · spinning | "Reconnecting to <TV>..." | none | Visible, TV-bound controls disabled |
| Offline | danger · wifi-slash | "TV not found" | Try again, Scan QR code; chip tap retries | Last frame dimmed, disabled |
| App closed | neutral grey | "Drawing Aid isn't open on the TV. Open it with the remote." | Try again, Scan QR code | "Preview unavailable · Tap to retry" |

## Image and Library (P3)

- Image tab (half): three equal actions (Add images, Camera, Library), then what is on the TV. "Add layer" is the only way into composite mode. With layers: "On the canvas (N of 6)", drag grip to reorder, eye to hide, Crop layer, and Remove outlined in coral.
- Upload list opens by itself while sending: one thin bar per file, cancel on the right, and on failure the reason plus Retry on the same row.
- Library opens full, with tabs Recent / Favourites / Albums (plus existing search and On TV). The image on the TV is rimmed in accent and labelled. Favourites carry an amber star. Tap shows; long press selects.
- Item menu: a bottom sheet with 56 dp rows. Delete is last, set apart by a rule and drawn in coral text.
- Selection: rings mark what can be picked and accent ticks what is picked. An action bar (Album, Favourite, Delete) takes the foot.
- Albums: two columns with a square cover and a count. "New album" is a dashed tile at the end, not a FAB.
- The "Add to album" radio list is shared with the timer's album picker. Pick mode reuses the grid with a "Choose an image" header.

## Frame, crop, scenes, storage (P4)

- Frame (half): a segmented control for fit (Fit whole, Fill screen, Actual size), Turn Left/Right/Mirror, and the zoom figure in Space Grotesk with Reset.
- Crop: full screen on pure black with a fixed grid of white at 55 %. Aspect chips (Free and presets), Rotate, pixel size, Reset.
- Saved scenes: "Save the current view" plus rows showing name, tools and layer count. Tap restores; the overflow menu has Rename and Delete. The save dialog sits high and has switches for "Include the guides" and "Include the values" (if the code supports them; otherwise omit).
- Manage storage (full): summary card with used at 40 px, one bar and free space, then a Largest-first list and Select. The footer explains that deletion is total.
- Delete confirm: "Delete N images?" naming the space freed and the albums and scenes affected. Buttons "Keep them" / "Delete N images" (filled red).
- Storage states: loading, empty, error (sizes from the last time online) and almost full. "The TV is full" dialog: Manage storage is primary, Not now secondary. It never deletes anything by itself.

## Guides (P5)

- List: one row per guide with type icon, name, colour dot and eye. The counter reads "N of 12 guides".
- Add a guide: a 2×3 grid of 84 dp tiles. Measure is a separate row. Types missing from the board (golden grid and spiral, diagonals, centre lines, thirds) use the same tile.
- Editors at half height: Grid (column/row steppers, paper grid, diagonals), Angle line (40 px figure plus a black label on the picture, angle chips), Plumb line, Proportion ruler (numbers on black chips), Landmark pins (numbered discs with a black outline; remove without confirm, because Undo covers it). The colour row sits in the same place in every editor.
- Edge states: an amber banner when Notan hides the guides, and Add disabled at the limit, with an ink-500 label.

## Values and picker (P6)

- Preset chips on top (Original, Greyscale, Notan 2/3/4 and the user's saved presets), then switch tiles and sliders for the existing filters. "Hold to compare" is pinned at the foot of the sheet. While held, the preview carries a black "Showing the original" label.
- Notan swaps the sliders for one split per boundary, with a neutral note that guides are hidden.
- If the TV lacks a capability, its controls stay visible but dim, with an amber note saying what is missing. Nothing is silently hidden.
- Picker mode: a taller preview, a loupe offset above the finger (4×, pixel centre square), and a readout card led by value. Hex, RGB and the dominant palette row (5–8 computed colours) are secondary. Existing actions only.

## Timer, eye rest, lock (P7) — CAP-29

- Timer: a segmented control for the existing modes, a 64 px reading and one large filled Start. While running, the top bar gains an elapsed chip, Pause is tonal and Stop is outlined coral.
- Eye rest uses lavender on phone and TV. During a rest the picture dims to 40 % on both screens and the only action is a tonal Skip.
- Session stop confirm: "Keep going" is the cancel side.
- **Lock:** a pure black surround with the picture unchanged, big tonal buttons (96 dp) and a 72 dp **slide-to-unlock** bar that replaces press-and-hold. The screen stays awake.

## Settings (P8) — CAP-26

- One full-screen list. The connected TV is a card at the top. Rows are 60 dp in rounded groups with icon tiles and the value on the right. Groups: Preferences (Feel, Drawing defaults), Devices (Saved TVs, This phone), Help (Tips, About).
- **Feel** (new group): Interface dimming 0–60 % (dims everything except the picture), Left-handed layout, Haptic feedback, Keep the screen awake. **Appearance is removed** (dark only).
- Drawing defaults: an opening line saying defaults apply to new pictures; fit, default grid, default guide colour (the same swatches as the editors) and the sending options that exist today.
- Saved TVs: the connected TV in its own group with a green icon, others with a tonal Connect. Overflow has Rename (dialog says the name is local) and Forget ("Keep it" / filled "Forget TV").
- Tips are plain cards with icon tiles: accent for features, lavender for rest.
- About shows the phone and TV app versions side by side, the phone ID, Replay the welcome and Open source licences.
