# Live phone ↔ watch sync (GymMane+)

GymMane+ on the phone and on the Wear OS watch stay connected all the time
through the **Wear OS Data Layer** (Google Play services,
`com.google.android.gms:play-services-wearable`). A live workout started on
either device appears on the other, and every change (sets, rest, current
exercise, pause, finish) is mirrored within about a second. The watch streams
its heart rate to the phone while a workout runs.

Both devices run the same APK with the same app id and signing key, which the
Data Layer requires. The older Bluetooth RFCOMM link (`WatchLinkBridge`) still
syncs history and routines when both apps are open; this link does not
replace it.

## Native bridge — channel `gymmane/peer`

Kotlin: `PeerBridge.kt` (MethodChannel) and `PeerListenerService.kt`
(`WearableListenerService`). Capability advertised in
`res/values/wear.xml`: `android_wear_capabilities` = `gymmane_plus`.

Dart → native

| Method | Arguments | Result |
|---|---|---|
| `available` | — | `bool`: Play services Wearable API usable |
| `send` | `{path: String, data: String}` | `int`: reachable peer nodes the message was sent to |
| `put` | `{path: String, data: String}` | `bool`: DataItem stored (urgent) |
| `items` | `{path: String}` | `List<String>`: every DataItem payload at that path, all nodes |
| `pending` | — | `List<Map>` of `{path, data}` received while Flutter was not running; cleared after reading |
| `peers` | — | `int`: reachable nodes that advertise `gymmane_plus` |

Native → Dart (invokeMethod on the same channel, main thread)

| Method | Arguments |
|---|---|
| `message` | `{path: String, data: String, from: String}` |
| `data` | `{path: String, data: String}` |
| `peers` | `int` (reachable peer count changed) |

Paths: messages use `/gm/peer`; the persistent latest state uses the DataItem
`/gm/live`. When Flutter is not running, `PeerListenerService` stores
messages for `pending` and, for a `live` message, shows a notification
("Workout in progress — started on your other device. Tap to follow.") that
opens the app; an `end` message cancels it.

## Messages (UTF-8 JSON in `data`)

Every message: `{"v": 1, "kind": ..., "dev": <device id>, "rev": <int>, "at": <epoch ms>, "lid": <live session id>}`.

| kind | Extra fields | Sent by | Effect on the receiver |
|---|---|---|---|
| `live` | `snap`: `FitState.peerSnapshot()` | either | `applyPeerSnapshot(snap)`; adopts the session if none is open locally |
| `end` | `logged`: `LoggedSession.toJson()` or absent (discarded) | either | `endPeerSession(lid)`, then `upsertPeerLogged(logged)` |
| `logged` | `logged`: `LoggedSession.toJson()` | either | `upsertPeerLogged(logged)` (e.g. heart rate filed after finishing) |
| `hr` | `s`: `[[epoch ms, bpm], ...]` new samples, `kcal`: double or absent | watch | `HeartRate.peer` gets the samples and the watch kcal |
| `hello` | — | either, on start/resume | the receiver answers with `live` if it has an open session; the phone also answers with `nutri`, the watch republishes its `intake` queue if it is not empty |
| `nutri` | `view`: `NutritionState.watchView()` | phone | the watch calls `WatchToday.applyView(view)` (older `built` ignored, acknowledged ops dropped) |
| `intake` | `ops`: the watch's whole pending queue (`[]` when empty) | watch | the phone calls `applyWatchOps(ops)` (each op id applied once), then sends `nutri` |

`snap` = `{"lid", "session": WorkoutSession.toJson(), "elapsed": seconds, "paused": bool, "restLeft": seconds or null, "countdownMs": ms (only while the start countdown runs)}`.
Times are relative (`elapsed`, `restLeft`, `countdownMs`), so clock skew between devices does
not matter; the receiver adds the message age (`now - at`) to `elapsed` and
subtracts it from `restLeft` (unless paused) before applying, so a snapshot
read late from the DataItem is still on time.

**Start countdown.** While the 5 s start countdown runs, the workout clock
has not started (`elapsed` is 0), so the snapshot carries `countdownMs`, the
time left. The message age is taken from the countdown first; only what is
left over after it ends is added to `elapsed`. The receiver then runs the
same countdown: the phone shows its full-screen countdown, the watch shows
"Get ready N" in the session header, and a tap on either starts the workout
now. Ending or skipping it sends a new snapshot without `countdownMs`, so the
other device starts too. The outbound key counts `countdownMs` only as
running or not, so its ticking value does not send messages.

Every `live` and `end` message is also stored in the `/gm/live` DataItem, so
a device that joins late (app closed, screen off, out of range) reads the
latest state when it starts or resumes.

`nutri` and `intake` carry the Today panel on the watch (water, supplements,
shakes, fasting, body weight, totals); the view, the op types and the ledger are
in [WATCH_TODAY.md](WATCH_TODAY.md). Each is sent with `send` on `/gm/peer` and
also stored with `put` in its own DataItem, `/gm/nutri` (phone) and
`/gm/intake` (watch), latest only. The phone sends `nutri` 500 ms after the view
(ignoring `built`) changes, right after applying an `intake`, and on `hello`.
The watch sends `intake` after every tap and when the phone is reachable again.
Each device reads the other's DataItem on start and resume. Unlike `live`,
`end`, `logged` and `hr`, these two never go stale when read from a DataItem.

The water & protein tile ([WATCH_TILE.md](WATCH_TILE.md)) also sends `intake`,
natively, without Flutter. It uses its own `dev` (`tile` plus 8 hex
characters) and `rev` 0. It sends a message only, with no DataItem. Its ops are
also handed to the watch app's queue, so the phone may see the same op id twice,
and its ledger applies it once. While the watch app is closed, the tile reads
incoming `nutri` messages itself to stay current.

## Ordering and conflicts

- `rev` is a Lamport counter kept by `PeerLink`: a local change sends
  `rev = max(own, last seen) + 1`.
- A `live` message is applied only if its `rev` is higher than the highest
  rev known for that `lid` — sent *or* applied by this device — so a stale
  remote state never overwrites a newer local change; on a tie the higher
  `dev` wins. Exact duplicates (same `dev` and `rev`, e.g. the message and its
  DataItem copy) are applied once.
- While applying a remote message `PeerLink` does not re-broadcast.
- A device with a *different* open session ignores `live` messages for
  another `lid`.

## Dart pieces

| File | Role |
|---|---|
| `lib/services/peer_link.dart` | `PeerLink.instance`: channel wrapper, device id, rev, outbound diffing of `fit` changes, inbound dispatch, `connected` notifier, HR streaming |
| `lib/state/workout_state.dart` | `liveId`, `peerSnapshot`, `applyPeerSnapshot`, `endPeerSession`, `upsertPeerLogged` |
| `lib/services/heart_rate.dart` | `HeartRate.peer`: the watch heart rate on the phone |
| `lib/screens/session_screen.dart`, `lib/wear/wear_shell.dart` | connected indicator, watch heart rate on the phone, heart-rate status on the watch |
