# Water & protein tile (Wear OS)

A second Wear OS tile, next to the existing workout tile (`GymTileService`).
It shows today's water and protein with the same filling vessels the phone app
draws (`VesselLook.water` and `VesselLook.shake`), and lets the user log a glass
of water or their default shake without opening the app.

It builds on the Today panel (see `WATCH_TODAY.md`): the phone owns the data, the
watch sends ops, and the phone applies each op id once.

## Pieces

| Side | File | Job |
|---|---|---|
| Native | `NutritionTileService.kt` | The tile: layout, frame images, taps |
| Native | `NutritionTileStore.kt` | Tile state in SharedPreferences `gymmane_nutri_tile`, pending taps, direct send, view parsing |
| Native | `WearSurfaces.kt` | Channel `gymmane/wear`: new methods `nutri`, `takeTile`; keeps the channel to call Dart |
| Native | `PeerListenerService.kt` | When Flutter is not attached, feeds `nutri` messages to the store |
| Native | `PeerBridge.kt` | Public `sendRaw(ctx, path, data)` helper (the existing `send` logic) |
| Dart | `lib/wear/wear_tile.dart` | `NutriTile`: pushes numbers, renders frames, adopts tile taps |
| Dart | `lib/services/watch_today.dart` | `adopt(ops)` |
| Dart | `lib/wear/wear_shell.dart` | Open route `today` |
| Dart | `lib/widgets/nutrition_art.dart` | `shakeTone(name, id)` |

## Channel `gymmane/wear` (existing)

Dart to native:

- `update` (existing, workout tile): unchanged.
- `nutri` (map): the tile's base numbers, pushed whenever they change.

  ```
  on:      bool    // false: no view yet, or both parts off
  day:     String  // WatchToday.dayKey(now), "YYYY-MM-DD"
  cutoff:  int     // dayCutoffHour (0..6)
  dec:     String  // decimalSeparator, "." or ","
  water:   {ml:int, goal:int, step:int, mode:"L"|"oz"} | null   // null: water tracker off
  protein: {g:int, goal:int, shake:{id:String, name:String, g:int} | null} | null  // null: no totals
  frames:  {water:String, protein:String, n:int, key:String} | null  // null until rendered
  ```

  `water.ml` and `protein.g` already include the watch's pending ops
  (`WatchToday.waterMl`, `WatchToday.totals.protein`). `step` is `glassMl`.
  `shake` is the first entry of `WatchToday.shakes` (the phone's default shake).
  `frames.water` / `frames.protein` are absolute path prefixes: frame `i` is
  `"$prefix$i.png"` for `i` in `0..n`.

- `takeTile` (no args) returns `List<Map>`: the pending tile ops, and clears them
  natively. Dart adopts them into the Today queue.

Native to Dart:

- `tilePending` (no args): a tile tap was stored while Flutter is attached. Dart
  calls `takeTile` and adopts.

## Tile ops

The same shape as `WATCH_TODAY.md` ops, so the phone needs no change:

```
{id, t:"water", at, ml}      // ml = water.step
{id, t:"shake", at, food}    // food = protein.shake.id
```

`id` is `"<tileDev>-<at>-<seq>"`. `tileDev` is `"tile"` plus 8 random hex
characters, created once and kept in the store. `at` is epoch ms.

## Native store

`NutritionTileStore` keeps the last `nutri` map (base), `pending` (JSON list of
ops), `tileDev`, `seq` and `lastStamp`.

- **Shown values.** `today` is `dayStamp(logical day of now with cutoff)`.
  - Water shown = `base.water.ml` if `base.day == today`, else 0, plus the `ml` of
    pending water ops whose logical day is today.
  - Protein shown = `base.protein.g` if `base.day == today`, else 0, plus
    `shake.g` for each pending shake op today whose `food == shake.id`.
  - Level = shown / goal, clamped to 0..1. Frame = `round(level * n)`.
- **Tap.** Append the op to `pending` and drop ops older than 2 days. Send every
  pending op to the phone (below), buzz once, request a tile update, and if
  `WearSurfaces` holds a Dart channel, invoke `tilePending` on the main thread.
- **Direct send.** Message on path `/gm/peer` to the reachable nodes with
  capability `gymmane_plus`:
  `{"v":1,"kind":"intake","dev":tileDev,"rev":0,"at":now,"ops":[...pending]}`.
  It is best effort: no DataItem, and failures are ignored. Ops stay pending
  until acknowledged or taken by Dart, and the phone ledger ignores repeated ids.
- **Phone view while Flutter is detached.** In `PeerListenerService.handle`, in
  the not-attached branch, call `NutritionTileStore.onPeerData(ctx, data)`. When
  the JSON has `kind == "nutri"`, it reads `view` and replaces the base:
  - `day` comes from the view.
  - `water` comes from `view.water` (`ml`, `goal`, `glass` as `step`), or null.
    `mode` is `"oz"` if `view.imperial`, else `"L"`.
  - `protein` comes from `view.totals` (`protein` as `g`, `proteinGoal` as
    `goal`), or null. `shake` is `view.shakes[0]` (`id`, `name`, `protein`
    rounded as `g`), or null.
  - `on` is true when water or protein is non-null.
  - `dec`, `cutoff` and `frames` keep their last values.
  - Pending ops whose id is in `view.acked` are dropped.

  Then it requests a tile update.

## Tile layout

The style matches `GymTileService`: plain protolayout, with black background
implied.

- **Title:** "Today" / "Hoy", 12sp, grey `#9A9A9A`.
- **Columns:** one per part that is on (water, protein). The row is centered and
  holds a single column if only one part is on. Each column has, top to bottom:
  - The vessel frame image, 56dp tall, with width from the frame's aspect ratio.
  - The value, 18sp bold, white, or sage `#8FA377` once it reaches the goal.
    Water: `L` mode shows liters with up to 2 decimals, trailing zeros trimmed,
    using `dec` (`1.25 L`). `oz` mode shows whole fl oz (`ml / 29.5735`, as
    `42 oz`). Protein shows `92 g`.
  - The goal line, 11sp grey: `/ 2.5 L`, `/ 85 oz` or `/ 150 g`.
  - A pill button, 30dp tall and about 64dp wide, with 11–12sp bold dark text
    `#0A0A0A`.
    - Water pill: "+ glass" / "+ vaso", background `#7FA8C9`.
    - Protein pill: `+ <shake.g> g`, background `#D9A184`. It only shows when
      `shake` is non-null.
- **Missing frames:** if `frames` is null or a file is missing, skip the image
  and keep the text and pill.
- **No data:** if `on` is false or there is no base, show the centered text
  "Open GymMane+ on your watch" / "Abre GymMane+ en el reloj". The whole tile
  then opens the app.
- **Clickables:**
  - The image, value and goal of a column use `LaunchAction` to `MainActivity`
    with extra `gymmane_open` = `"today"`.
  - A pill uses `LoadAction` with clickable id `"add_water:<stamp>"` or
    `"add_shake:<stamp>"`, where `<stamp>` is the layout's build time in ms.
- **Handling a tap.** In `onTileRequest`, read
  `requestParams.currentState.lastClickableId`. If it starts with `add_` and its
  stamp differs from the stored `lastStamp`, store the stamp and apply the tap
  before building the layout. This means a click is never applied twice, even if
  a later request repeats the id.
- **Resources:**
  - The version is `"<key hash>-w<waterFrame>-p<proteinFrame>"`.
    `onTileResourcesRequest` parses its own version string, reads the PNG files,
    and returns `InlineImageResource` ids `"water"` and `"protein"`: format
    `IMAGE_FORMAT_UNDEFINED`, with width and height in px from a bounds-only
    decode.
- **Freshness:** milliseconds until the next logical day starts, plus 60 s, so
  the tile resets at the day change.

## Manifest and resources

- **Service.** Declare a new `.NutritionTileService` with the same permission and
  intent filter as `.GymTileService`. Its label is `@string/tile_nutri_label`
  ("Water & protein" / "Agua y proteína"). Its preview is
  `@drawable/tile_nutri_preview`, a vector with a dark round background, a
  blue glass and a tan shaker.
- **Strings** (in `res/values/wear.xml` and `res/values-es/wear.xml`):
  `tile_nutri_label`, `tile_nutri_today`, `tile_nutri_glass`, `tile_nutri_empty`.
- **Dependencies:** none new. tiles 1.4.1, protolayout 1.2.1, guava and
  concurrent-futures are already there.

## Dart side

`NutriTile` (`lib/wear/wear_tile.dart`), watch only:

- **`init()`.** `main.dart` calls it after `WatchToday.instance.init()`. It:
  - listens to `WatchToday.instance`;
  - sets the Dart handler for `gymmane/wear` (`tilePending`);
  - takes and adopts the tile ops once;
  - adopts again on every app resume (`WidgetsBindingObserver`);
  - schedules frame rendering after the first frame.
- **Pushing.** `payload(...)` is a pure `@visibleForTesting` static that builds
  the `nutri` map. A push happens only when the map's JSON changes.
- **Frames.**
  - Render with `paintVesselFrame`: `n = 20` levels, 112 px tall, scale 1, into
    `<appSupport>/tile_frames/water_<i>.png` and `protein_<i>.png`.
  - The protein liquid color comes from `shakeTone(name, id)` of the default
    shake.
  - Cache key per vessel: `asset|liquid argb|n|112|1`, stored in
    SharedPreferences. Re-render only when the key changes or the last frame file
    is missing, then push again.
  - Render one frame at a time, without blocking the UI.
- **`WatchToday.adopt(ops)`.**
  - Keeps ops whose `t` is `water` or `shake`, with a non-empty String `id` and a
    num `at`.
  - Skips ids already queued or listed in the current view's `acked`.
  - Commits (saves, publishes, notifies) once if anything was added.
  - Does not touch `_lastAdd`, so undo stays watch-only.
- **Open route.** `WearShell._openRoute` handles `"today"`:
  `fit.pushRoute('wearToday')` unless that is already the route. The existing
  `"play"` behavior is unchanged.
