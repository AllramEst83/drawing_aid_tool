# Live control (CAP-6)

## Hot frames carry absolute state

```
phone → <target>.live {seq, …full state}        hot, no rid, at most one per display frame
phone → <target>.set  {rid, op, …full state}    on gesture end, revisioned, persisted
tv    → (other phones) <target>.live {by, seq, …}
tv    → (all) event {kind:"<target>.changed", data:{…, by}}
```

- **Full state every time**, so a lost or reordered frame can't cause drift.
- **The phone coalesces:** at most one live frame per display frame (~16 ms), always the latest state, never a backlog.
- `seq` increases per phone. The TV drops a live frame whose `seq` is not higher than the last from that device.
- Only the `.set` at gesture end bumps `rev` and is persisted (debounced).
- Hot handlers use the connection's cached identity (`HubHandlerSpec(hot: true)`), do no DB access and never `await` before broadcasting.

## Two phones at once

Last writer wins, plus a **gesture claim**: while a device has sent live frames for a target in the last **300 ms**, live frames for that target from other devices are dropped. The claim lapses on its own, with no lock messages.

## Phone feedback is local

The phone applies the gesture to its own preview first, so it stays under the finger. Live frames from other phones are applied as they arrive. Phone and TV render with one shared package, so they match.

## TV rendering rules

1. A live frame repaints only the layer that changed. A dedicated `ValueNotifier` drives it, and the rest of the UI updates on events only.
2. Expensive work (decoding, layout of large content) never runs per live frame.
3. Decodes run one at a time and always end on the newest request. Parallel decodes finish out of order.
4. Vector overlays are `CustomPainter`s in a `RepaintBoundary`.
5. Per-pixel work runs on the GPU (`ColorFilter`, `FragmentShader`), never on the CPU UI thread.

## Latency budget

| Step | Target |
| --- | --- |
| Finger → phone preview | next frame (≤ 16 ms) |
| Phone → TV over Wi-Fi | 2–20 ms typical (watch for Wi-Fi power-save spikes) |
| TV frame received → drawn | ≤ 16 ms |
| **Finger → TV** | **< 50 ms typical, < 100 ms worst** |

Verify on the real TV with a profiling overlay showing frame time and the time between received live frames.

## Lessons from Family Hub

| Symptom | Cause | Rule |
| --- | --- | --- |
| Updates trickled onto the TV | Each frame awaited SQLite before broadcast, in the ordered queue | Broadcast first, persist later |
| Lag on every frame | Per-frame identity lookup in the DB | Cached identity for hot handlers |
| TV lagged behind the finger | Every live frame rebuilt the whole widget tree on a 32-bit CPU | Only the changed layer repaints |
| Content flickered | Parallel decodes finishing out of order | One decode at a time, newest wins |
| Drag started late | Flutter drag detection waits ~18 px and competes with pinch | Raw pointer events (`Listener`); count pointers |
| Artificial delay between inputs | A cooldown nobody asked for | No rate limit on the user's own input, only a high flood cap |
