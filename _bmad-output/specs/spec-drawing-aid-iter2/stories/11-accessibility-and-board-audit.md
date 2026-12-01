---
title: 'Accessibility and board audit'
type: 'chore'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
baseline_commit: 'c75ac49'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** CAP-30 needs the redesigned app proven at 200 % text, with reduce motion and labelled controls, and no stray chrome colours.

**Approach:** Audit literals and sizes, fix what fails, and lock it in with tests.

## Boundaries & Constraints

**Always:** Scene marks (guides, pins, picker, crop shade) keep their own colours: they are the user's, not the interface's.

**Never:** Weaken a test to pass.

</frozen-after-approval>

## Tasks & Acceptance

- [x] Replace remaining chrome literals (navy QR modules, amber picker ring, layer placeholder)
- [x] `test/accessibility_test.dart`: 200 % text on every tool tab in four connection states, Settings, Connect, PIN; reduce motion; semantic labels
- [x] Fixes found: quick row spans the width and wraps; top bar grows; below-preview group scrolls; Recent hides at large text; Image actions stack; guide tiles grow; Frame zoom row wraps; Hold to compare and Connect header wrap; Search again becomes an icon; sheet footer scrolls when short

## Implementation Notes

- Red fills: only `TvButton.danger`, the Manage footer and the Manage confirm. Row-level deletes are outlined or coral text.
- Not verifiable here: the on-device walkthrough (Pixel 9 Pro XL and X90K), 3 m focus legibility, and the Inter variable-font weights rendering. These need a device pass.
