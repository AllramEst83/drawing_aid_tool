---
title: 'Phone first run, connect and connection states'
type: 'feature'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
baseline_commit: 'd5a8458'
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid-iter2/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid-iter2/phone-screens.md'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Connect and pairing use default Material styling, the QR scanner is a half sheet, the PIN is one text field, and the connection state is one banner told mostly by colour.

**Approach:** Restyle onboarding and Connect per board P1 (72 dp QR button, tonal Search again, explanatory empty list, Type the address from the foot, four PIN cells, full-screen scanner) and show four distinct connection states with their own icon, colour, copy and actions.

## Boundaries & Constraints

**Always:** Pairing and error copy stays word for word. App closed is neutral grey. Reconnecting spins and offers no action.

**Never:** Change pairing logic or the protocol.

</frozen-after-approval>

## Tasks & Acceptance

- [x] `connect_screen.dart` -- Connect restyle, address sheet, PIN cells, full-screen QR page
- [x] `main_screen.dart` -- `ConnectionIcon`, state panel, `Preview unavailable` for app closed
- [x] `first_run_guide.dart` -- icon tile and type styles
- [x] `test/connection_states_test.dart`

## Implementation Notes

- The scanning spinner in tests needs the multicast channel mocked; tests use bounded pumps.
- `ScenePreview` already greys itself when disabled, so the offline preview needed no extra wrapper.
- The 4-digit PIN keeps a hidden `TextField` for the keyboard, paste and `enterText`.
