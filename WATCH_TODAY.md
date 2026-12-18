# Today panel and Progress on the watch (GymMane+)

Contract for improvements #25 (Today panel) and #26 (Progress on the watch).
Two parts are built at the same time against this file: **sync** (phone state
and transport) and **watch UI**. Each part only edits the files listed for it.
The watch store `lib/services/watch_today.dart` is already written: use its
API as is; change it only to fix a real bug, and say so.

## Why

The watch home only starts workouts. The user wants to log the day's routine
items from the wrist: water, supplements, protein shakes, fasting, body weight,
and see the day's calories and protein.

Upstream's `WearSync` mirrors the phone's data to the watch but drops the
`nutrition` key on purpose (`_phoneOnly` in `lib/wear/wear_sync.dart`), so the
watch has no water goal, supplements or foods. It also only sends workout
sessions back. Therefore:

- **The phone owns the data.** It sends the watch a small **view** of today
  (`nutri` message).
- **The watch never edits nutrition data itself.** It keeps a durable queue of
  **ops** (`intake` message) and shows them on top of the last view, so taps
  show at once and work offline.
- **The phone applies each op once**, keyed by op id in a persisted ledger,
  and lists the ids it applied in the next view (`acked`). The watch then
  drops them from its queue.

## Phone → watch: the view

`NutritionState.watchView()` returns (all keys always present; a disabled part
is `null` or `[]`):

```json
{
  "day": "2026-12-18",
  "built": 1766080000000,
  "imperial": false,
  "water": {"ml": 1250, "goal": 2500, "glass": 250, "big": 500},
  "supps": [
    {"id": "s1", "name": "Creatine", "dose": "5 g",
     "due": {"2026-12-18": true, "2026-12-19": false}}
  ],
  "shakes": [{"id": "f9", "name": "Whey", "protein": 24.0, "kcal": 120.0}],
  "fast": {"start": 1766030000000, "goalH": 16},
  "weight": {"kg": 81.4, "lb": true},
  "totals": {"kcal": 1450, "kcalGoal": 2200, "protein": 95, "proteinGoal": 160},
  "acked": ["ab12cd34ef56-1766079000000-3"]
}
```

| Key | Content | `null` / `[]` when |
|---|---|---|
| `day` | `_dk(todayDate())` on the phone | never |
| `built` | epoch ms when built | never |
| `imperial` | `foodImperial` (fl oz instead of L) | never |
| `water` | `ml` = `waterOn(today)`, `goal` = `goalsFor(today).waterMl`, `glass` = `goalsFor(today).glassMl`, `big` = imperial ? 473 : 500 | `Tracker.water` off |
| `supps` | active supplements due on at least one of the next 7 days (today included), in list order; `due` maps each due day (`_dk`) to taken on that day | `Tracker.supplements` off → `[]` |
| `shakes` | `shakeFoodItems`, `shakeFoodId` first, at most 4; `protein`/`kcal` per serving | `Tracker.shake` off → `[]` |
| `fast` | `start` = `fastStart` (epoch ms or `null`), `goalH` = `fastGoalHours` | `Tracker.fasting` off |
| `weight` | `kg` = latest body weight (or `null`), `lb` = `isLb` | `Tracker.weight` off |
| `totals` | today's eaten kcal and protein (`totalOn(today)`, rounded), `kcalGoal` = `kcalBudgetOn(today)`, `proteinGoal` = `goalsFor(today).protein` | `Tracker.calories` off |
| `acked` | the last 100 op ids in the ledger | never (may be `[]`) |

With `nutritionBeta` off, every part is `null` / `[]`.

## Watch → phone: ops

Each op is a JSON object with `id` (`<device id>-<epoch ms>-<seq>`, unique),
`t` (type) and `at` (epoch ms when tapped on the watch):

| `t` | Extra fields | Phone effect (in `applyWatchOps`) |
|---|---|---|
| `water` | `ml` int | if the day of `at` is between today-7 and today: `waterLog.add(WaterSip(at, ml.clamp(1, 5000)))` |
| `supp` | `supp` id, `day` (`yyyy-mm-dd`), `taken` bool | `setSupplementTaken(id, day, taken)`; nothing if already in that state; stock moves like `toggleSupplement` |
| `shake` | `food` id | like the home widget (`takeWidgetLog`, kind `s`): `foodLog.add(entryFor(food, meal: mealForHour(at.hour, mealSlots)).copyWith(at: at))`, same day window; nothing if the food is gone |
| `fastStart` | — | if not fasting: `startFast(at: at)` |
| `fastEnd` | — | if fasting: `endFast(at: at)` (new optional `at`, default now; an `at` before the start ends at the start) |
| `weight` | `kg` double | if 20 ≤ kg ≤ 400: `addBodyweight(kg, at: at)` (new optional `at`, default now; `profile.weightKg` only follows it when it is the newest entry) |
| `undo` | `of` (`water` or `shake`), `addAt` (the add's `at`), `ml` (water) or `food` (shake) | removes the first `WaterSip` with the same epoch ms and `ml`, or the first `FoodEntry` with the same epoch ms and food id; nothing if none |

Rules:
- **Order and idempotency.** Ops are applied in queue order. An id already in
  the ledger is skipped. Unknown `t` values are ignored, but still recorded.
- **Ledger.** The ledger is `NutritionState.watchOps`: applied ids, oldest
  first, capped at 200. It is saved in `nutritionJson()` as `watchOps` and
  loaded back.
- **One save per batch.** `applyWatchOps(List<Map<String, dynamic>> ops)`
  persists and notifies once, and returns the ids now in the ledger out of
  `ops`.

## Transport (PeerLink, Data Layer, no native change)

PeerBridge already sends and stores any `/gm/...` path. The message envelope is
the same as in [PEER_SYNC.md](PEER_SYNC.md) (`v`, `kind`, `dev`, `rev`, `at`).

| kind | Extra field | DataItem | Sent by |
|---|---|---|---|
| `nutri` | `view` | `/gm/nutri` (latest only) | phone |
| `intake` | `ops`: the watch's whole pending queue (`[]` when empty) | `/gm/intake` (latest only) | watch |

Each message is sent with `send` on `/gm/peer` and also stored with `put` on its
own DataItem path.

**Phone**
- `_onFit` builds `fit.watchView()`. Its key is the JSON without `built`. If the
  key changed, a 500 ms debounce emits `nutri`.
- When `intake` arrives: `fit.applyWatchOps(ops)`, then emit `nutri` right away,
  even if the key did not change.
- When `hello` arrives: emit `nutri` too.
- On start and resume, read the `/gm/intake` DataItem.

**Watch**
- `WatchToday.instance.onPublish` sends and puts `intake` after every local
  change.
- On `hello` from the phone, or when peers come back, republish the queue if it
  is not empty.
- When `nutri` arrives: `WatchToday.instance.applyView(view)`.
- On start and resume, read the `/gm/nutri` DataItem.

**Both**
- The stale check in `_handle` (`item && now - at > _staleMs`) only applies to
  `live`, `end`, `logged` and `hr`, never to `nutri` or `intake`.
- `_readPending` treats a pending entry as a DataItem when its path is
  `/gm/live`, `/gm/nutri` or `/gm/intake`.

## Watch store: `lib/services/watch_today.dart`

Already written. UI-free `ChangeNotifier`, saved in SharedPreferences
(`gm_today_view`, `gm_today_ops`, `gm_today_seq`, `gm_today_last`,
`gm_today_dev`). "Today" means the watch's local date
(`todayDate()` with `clock`).

```dart
class WatchSupp {
  const WatchSupp({required this.id, required this.name, required this.dose, required this.taken});
  final String id, name, dose;
  final bool taken;
}

class WatchShake {
  const WatchShake({required this.id, required this.name, required this.protein, required this.kcal});
  final String id, name;
  final double protein, kcal;
}

class WatchToday extends ChangeNotifier {
  static final WatchToday instance = WatchToday._();

  Future<void> init();                                   // loads view, queue and seq
  void Function(List<Map<String, dynamic>> ops)? onPublish; // set by PeerLink on the watch
  void applyView(Map<String, dynamic> view);             // ignores a view with an older `built`; drops acked ops; saves; notifies
  List<Map<String, dynamic>> get pending;                // copy of the queue

  bool get hasView;            // a view was ever received
  DateTime? get viewBuilt;     // `built` of the current view
  bool get viewIsToday;        // view `day` == watch today

  // Water: `waterOn` false when view.water is null.
  bool get waterOn;
  int get waterMl;             // (viewIsToday ? view ml : 0) + pending water today - pending undo of water today
  int get waterGoalMl;
  int get glassMl;
  int get bigMl;
  bool get imperial;

  List<WatchSupp> get supps;   // due today (view `due` has today's key); taken = last pending supp op for (id, today) or the view value
  List<WatchShake> get shakes;

  bool get fastOn;             // view.fast != null
  DateTime? get fastStart;     // view start, then pending fastStart/fastEnd applied in order
  int get fastGoalHours;

  bool get weightOn;
  bool get weightLb;
  double? get lastWeightKg;    // newest pending weight, else view kg

  // null when view.totals is null or !viewIsToday; pending shakes today are added
  ({int kcal, int kcalGoal, int protein, int proteinGoal})? get totals;

  void addWater(int ml);
  void toggleSupp(String id);  // queues `supp` with taken = !current, day = today
  void addShake(String foodId);
  void startFast();
  void endFast();
  void logWeight(double kg);
  bool get canUndo;            // the last water or shake added from the watch today is not undone yet
  bool undoLast();             // queues `undo` for it; false when nothing to undo

  @visibleForTesting
  DateTime Function() clock = DateTime.now;
  @visibleForTesting
  Future<void> reset();        // clears memory, queue, seq and prefs; clears onPublish
}
```

Every action appends one op, saves, calls `onPublish(pending)` and notifies.

## Watch UI

- **Home (`WearHome`):** a `WearButton` labelled `t.wearToday`, placed after
  the planned routine name and before Routines. It opens route `wearToday`.
  Below it, a one-line summary when `hasView`: water (`1.25 / 2.5 L`) and
  supplements taken (`1/3`), whichever are on.
- **Route `wearToday`:** handled in `WearShell` (`_screen()` and `_back()`,
  where back goes home like `routines`). It shows `WearToday` from the new
  `lib/wear/wear_today.dart`, a `WearPage` with these sections, each only when on:
  1. **Water:** `waterMl / waterGoalMl` as L with up to 2 decimals (or fl oz,
     rounded, when `imperial`), a thin progress bar, and the buttons
     `+ glass` and `+ big` showing their amounts.
  2. **Undo:** a text action shown while `canUndo`.
  3. **Supplements:** a row per supplement with name, dose and a check circle;
     a tap toggles it.
  4. **Shakes:** a button per shake, `+ name`, with its protein in grams.
  5. **Fasting:** while fasting, the time since start (`h:mm`) out of
     `goalH` h and an end button; otherwise a start button.
  6. **Body weight:** a button with the last weight in kg or lb. It opens
     `WearWeightPicker` with tenths (add an optional `parts` parameter; the
     default keeps today's behaviour), and the pick goes to `logWeight` in kg.
  7. **Totals:** `kcal / kcalGoal kcal` and `protein / proteinGoal g`, read-only.
  - **No view yet** (`!hasView`): one line, `t.wearTodayEmpty`.
  - **Old view** (`hasView && !viewIsToday`): a small note, `t.wearTodayStale`.
- **Interaction:** a light haptic on every tap. No dialogs: the page must fit
  the 454 × 454 round test screen without overflow.

## Progress on the watch (#26)

The watch already has the phone's workout sessions (upstream `WearSync`
mirrors them), so this screen is watch-only and read-only: no sync work.

- **Home:** a `WearButton` labelled `t.progress` (existing key; use sentence
  case if the key is upper case, or add `wearProgress`), after the Today button.
  It opens route `wearProgress`.
- **Route `wearProgress`:** `WearProgress` in the new
  `lib/wear/wear_progress.dart`, a `WearPage` with:
  1. **Recovery:** a ring with `fit.overallRecovery()` in the middle, coloured
     with `recoveryColor(gc, overall / 100)` from `lib/widgets/body_map.dart`,
     and `t.recoveryOverall(overall)` under it. Then up to 4 rows from
     `fit.stillRecovering()`: `t.muscle(id)` and the hours left from
     `fit.hoursUntilRecovered(id)` (`18 h`), or `t.recoveryAllFresh` when none.
  2. **This week:** `fit.daysDoneThisWeek` / `fit.weeklyTarget` and, when > 0,
     `fit.prsThisWeek` PRs.
  3. **Recent workouts:** the last 5 of `fit.sessions` by `date`, newest first:
     name (`session.name`, else the routine's name, else an existing generic
     workout string), a short date (`today`, `yesterday` or `d MMM`), duration
     (`durationLabel`), sets (`shownSetCount`) and `kcalActive` when present.
     Empty: an existing "no workouts yet" string, or a new `wearNoWorkouts`.
- No dialogs; everything fits the 454 × 454 round test screen.

## Files

**Sync part**
- `lib/state/nutrition_state.dart`, `lib/state/stats_state.dart`
  (`addBodyweight` `at`), `lib/services/peer_link.dart`, `lib/main.dart`
  (on the watch, `await WatchToday.instance.init()` before PeerLink starts).
- `PEER_SYNC.md`: add the two kinds and paths.
- Tests: `test/watch_today_test.dart` (new), `test/watch_ops_test.dart` (new),
  and `test/peer_link_test.dart` if it adds static helpers.

**Watch UI part**
- `lib/wear/wear_today.dart` (new), `lib/wear/wear_progress.dart` (new),
  `lib/wear/wear_shell.dart`, `lib/wear/wear_weight_picker.dart` (`parts`).
- `lib/l10n/app_en.arb`, `lib/l10n/app_es.arb`,
  `test/pending_translation_keys.txt`.
- Tests: `test/wear_today_test.dart` (new), `test/wear_progress_test.dart` (new).

Strings: reuse existing keys where they fit (search the ARB files first: water,
supplements, undo, fasting, body weight). Add new `wear*` keys only for what is
missing, in English and Spanish, and list them in
`test/pending_translation_keys.txt`.
