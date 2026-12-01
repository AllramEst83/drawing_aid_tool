---
title: 'TV viewer and picture overlays'
type: 'feature'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
baseline_commit: '69156a2'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** TV overlays use ad-hoc sizes, monospace and navy tints, and the status pill sits at the top where the timer lives.

**Approach:** Per board T1: neutral black veil overlays with white text from the `TvText` scale (20 px floor), status pill at bottom centre, corner timer 280 px wide with a 56 px figure, lavender for breaks, failed card with a reason, welcome card with the banner style.

## Boundaries & Constraints

**Always:** Overlays add no per-frame work to the picture layer. Keys unchanged.

**Never:** Tint the picture; use navy.

</frozen-after-approval>

## Tasks & Acceptance

- [x] `viewer.dart` (status pill, IP line, tip, failed and welcome cards, profiling card), `timer_overlay.dart`, `shortcut_label.dart`

## Implementation Notes

- Not built (boards draw them, the code differs): the eye-rest 40 % dim break screen and the session-complete OK action; today's pose-break screen and Session complete card are restyled instead. Pose flash keeps its white border. The welcome card keeps its text without the QR/PIN split.
- Remaining sub-20 px text on drawer screens is handled in story 10, which adds the static text-size audit.
