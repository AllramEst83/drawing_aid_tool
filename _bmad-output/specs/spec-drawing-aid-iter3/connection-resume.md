# Connection resume (CAP-33)

## Likely cause (from code, not yet reproduced on device)

- **No lifecycle handling on the phone.** The phone app has none; the TV does (`lib/main_tv.dart:377`).
- **The heartbeat stalls in the background.** Android freezes the backgrounded app, so the heartbeat timer stops.
- **It drops the link on resume.** The heartbeat sees more than `deadAfter` (15 s) of silence (`lib/lan/hub_client.dart:844`) and closes the link.
- **The banner pushes the layout.** `_OfflineBanner` is inserted into the main Column (`main_screen.dart:256`), so the screen jumps.

## Behaviour

| Moment | Phone does | User sees |
|---|---|---|
| App backgrounded | Records the time. No service, no notification | — |
| Resumed, socket alive | Sends a ping, with ~2 s grace before judging the link. Time asleep never counts as silence | Nothing |
| Resumed, socket dead, away ≤ 2 min | Reconnects straight to the last address, then the normal fallback (mDNS, backoff) | Same layout. TV-bound controls dimmed and disabled. Spinner on the top-bar status icon |
| Reconnected, away ≤ 2 min | Restores the session. Sheet, selection and view kept | Controls re-enable. No note |
| Reconnected, away > 2 min | Same reconnect path | Brief "Reconnected" note |
| No link after ~6–8 s, or TV gone / app closed | Keeps retrying per iter2 | iter2 connection banner for that state, drawn as an **overlay**, never a layout insert |

## TV side

- **Session hold:** the TV holds a dropped phone's session slot for 2 minutes. A reconnect inside that window reclaims it, so it never counts against the 8-phone limit and never shows "TV full" or a duplicate.
- **Wording kept:** iter2's four connection states and their copy stay. Only when the banner shows, and how it is placed, change.
