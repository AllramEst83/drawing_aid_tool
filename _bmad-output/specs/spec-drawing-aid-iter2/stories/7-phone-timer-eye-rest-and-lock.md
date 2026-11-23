---
title: 'Phone Timer, eye rest and slide-to-unlock lock'
type: 'feature'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
baseline_commit: 'b9d548e'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Lock mode unlocks by long press, which a palm can do; the Timer uses default styling and no rest colour.

**Approach:** New `SlideToUnlock` (CAP-29) on a pure black lock screen; Timer reading at 64 sp Space Grotesk, Pause tonal, Stop/Reset outlined coral, and a lavender eye-rest note.

## Boundaries & Constraints

**Always:** Three timer modes stay (Stopwatch, Gesture session, Eye rest). Screen stays awake while locked.

**Never:** Add Countdown mode or save-session-to-album.

</frozen-after-approval>

## Tasks & Acceptance

- [x] `slide_to_unlock.dart`, `lock_screen.dart`; `timer_panel.dart`
- [x] `test/slide_to_unlock_test.dart`; lock test in `phone_main_screen_test.dart` updated (tap, long press, short drag stay locked; full slide unlocks)

## Implementation Notes

- The slide needs ≥ 90 % of the track. Screen readers unlock with the increase action.
- The phone-side dim-to-40 % rest overlay is left as is: it belongs to the TV break screen (story 9).
