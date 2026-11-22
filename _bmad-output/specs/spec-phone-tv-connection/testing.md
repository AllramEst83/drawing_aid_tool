# Testing

**Rig** (`test/support/`): a real `HubServer` on a random port, an in-memory drift DB, a fake clock, and scripted phone clients that speak the real protocol.

## Must-have tests

1. Pairing: QR code single use, PIN lockout after 3 tries, token reconnect, wrong hub id refused, `replaced`, 9th phone `conflict`.
2. Hot path: 1,000 live frames from one phone relay in order to a second phone with **no DB writes**. Only `.set` persists.
3. Stale frames: a live frame with an older `seq` is dropped.
4. Gesture claim: phone B's live frames are ignored within 300 ms of phone A's.
5. HTTP: no token → 401; valid upload → 201 plus the `added` event; duplicate hash detected; over the limit → 413; owner-only → 403 for a controller.
6. Resync: a dropped event triggers `sync`, and the phone ends with the same state as the TV.
7. Idempotency: a repeated `op` returns the cached result without running the handler again.
8. Clock: the offset with simulated asymmetric delay stays within the budget.
9. On device: the profiling overlay on the TV shows frame time and time between live frames while pinching.
