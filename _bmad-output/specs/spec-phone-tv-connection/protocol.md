# Protocol (CAP-5, CAP-8, CAP-9)

## App parameters

Every app picks unique values, so apps coexist on one TV.

| App | mDNS service | Default port | QR scheme |
| --- | --- | --- | --- |
| Family Hub | `_familyhub._tcp` | 8770 | `familyhub://` |
| Drawing Aid | `_drawaid._tcp` | 8771 | `drawaid://` |
| IPTV Explorer | `_iptvexplorer._tcp` | 8765 | — |

Common constants: `kWsPath = '/ws'`, `kMaxFrameBytes = 64 * 1024`, QR `<scheme>pair?v=1&h=<ip>&p=<port>&id=<hubId>&c=<pairCode>`.
If the port is taken, the server binds a random port. **The advertised port (mDNS / QR) is the truth.**

## Framing

- One UTF-8 JSON object per WebSocket **text** frame, each with `"t": "<type>"`.
- Frames over 64 KB, invalid JSON, or a missing string `t` are ignored. **Unknown types are ignored.**
- The same HTTP server serves `/ws`, `GET /health` (`{ok, id, v, clients}`, no auth) and the app's file routes.
- Each connection has an **ordered queue**. Different phones run independently.

## Handshake

```
phone → hello {v, client, token?, pairCode?}
  token valid    → ready
  pairCode valid → paired {token}            (QR path)
  neither        → pair_required → phone: pair {pin} → paired {token} | pair_failed {retryInMs?}
tv → ready    {v, id, name, now, device:{id, name, role}}
tv → snapshot {rev, now, modules:{<module>:{…}, …}}
```

- The phone checks `ready.id` against the expected hub id and disconnects on mismatch.
- Before `ready`, only `hello`, `pair` and `ping` are accepted. Anything else closes the socket.

## Requests

```
phone → {t:"<module>.<action>", rid:17, op:"7f3c…", …payload}
tv    → {t:"ok", rid:17, result:{…}}
tv    → {t:"err", rid:17, code:"invalid"|"unauthorized"|"forbidden"|"not_found"|"conflict"|"rate_limited"|"upgrade_tv", msg?}
```

- `rid` is a per-connection counter. The default timeout is **6 s**.
- `op` is an optional client id for idempotency. The TV caches the last **500** results by `op` and replays them. Use it for anything that must not happen twice.
- A handler exception becomes `err {code: invalid}` and never crashes the server.

## State updates

| Kind | Frame | `rev` | Receivers | Use |
| --- | --- | --- | --- | --- |
| Snapshot | `snapshot {rev, now, modules}` | current | one phone | after `ready`, on `sync` |
| Event | `event {rev, module, kind, data}` | +1 | every ready phone + TV UI | discrete changes |
| Targeted | `{t, …}` | none | one device | progress, per-device errors |
| Hot | `{t, …}` | none | every ready phone except the sender | live gestures (`live-control.md`) |

**Gap:** `rev ≠ lastRev + 1` → phone sends `sync {sinceRev}` and gets a full snapshot. Module state must stay small enough that a full resync is cheap.

## Heartbeat and time

- Phone sends `ping {ts}` every **5 s**; TV answers `pong {ts, now}`.
- The TV closes a ready socket after **20 s** silent, and a still-pairing socket after **120 s**.
- `now` (TV epoch ms) comes in `ready`, `snapshot` and `pong`. Phone: `rtt = phoneNow − ts`, `offset = tvNow + rtt/2 − phoneNow`, and it keeps the smallest-RTT sample of the last few pongs.
- Timers travel as **absolute TV times** (`endsAt`), never "seconds left".

## Versioning

- `hello.v` is the phone's protocol version. A phone newer than the TV gets `err {code: upgrade_tv}` and suggests the Wi-Fi update.
- A newer TV accepts older phones, which hide features they don't know.
- New message types are backwards compatible. Changing the meaning of an existing field needs a version bump.
