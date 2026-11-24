# Story Steps core: what is built (version 0.1.1, 2026-11-24)

The core passes its offline tests, and 0.1.0 ran in the game once (2026-11-24, 02:45–03:04 UTC; evidence
`D:\FF7RebirthModding\Mods\ChapterSelectPlus\Evidence-20261124b`). 0.1.1 fixes what that turn found and has not run in the
game yet. Earlier facts come from CSP's game turns (CSP report §6 and §8) and Boss Rematch's grafts.

**Seen in the game with 0.1.0** (full shared pak, the core loaded as a library by a test mod):
- The running core started, found the pak and set its shared variables; another mod read them (`Version` 0.1.0,
  `ReturnPending` "", `PakInstalled` true). UE4SS shared variables work in this game.
- `IsStable`, `IsDuringBattle`, `IsEnableFieldControler` work (true/false/true in the field; with the main menu open
  `paused` is true and field control stays true). `GetCurrentLocation_End2` returns the **area** (`1300-JUNOA`,
  `1110-KALMT`, `1200-GRASA`, `1230-MYTHM`), not the level, so 0.1.1 tests the level by the start point instead.
- `core:jump` to `Chapt_0002_030` (73 m) and `Chapt_0002_120` (1,078 m, Grasslands): ok in about a second each,
  placed at the start point, set-up unchanged for all seven members, gil and the whistle.
- After the 120 teleport the active party (Aerith, Barret) stayed in Kalm until Cloud moved, then caught up at once;
  the reserve members (Tifa, Red XIII) stayed.
- `Chapt_0003_030` (Mythril Mine, a party switch): the game placed the new party itself and the mine section drew
  normally, but the core's callbacks died on a null pawn ("Tried calling a member function but the UObject instance
  is nullptr" in UE4SS.log) and no result came. 0.1.1 checks IsValid, accepts the game's own placement and has a
  watchdog (`jump_stalled`).
- Two things not explained: after the 2030 → 2120 jump, Esc opened only the Pause menu (no main menu, so no Chapter
  Select from there); after the mine jump the main menu opened by itself.

## Parts

| Part | Files | Status |
| --- | --- | --- |
| Step catalogue | `StoryStepsCore/catalogue.tsv`, built by `tools/build_catalogue.py` from the vanilla export and `data/` | Built. 14 chapters, 374 steps; 9 in a start area with a known start point; 112 developer rows; 5 with the whistle gap |
| Cleaned steps (the shared pak) | `data/cleaning_rules.json`, `tools/build_pak_spec.py`, `tools/Build-Pak.ps1` → `StoryStepsCore_P` | Built offline: 362 of 407 `Chapter` rows changed, only the `Chapter` table. Not yet loaded in the game as a whole (the same cleaning of `Chapt_0002_030` was proven in game by pak and in memory) |
| Jump and place | `Scripts/storysteps/jump.lua` | 0.1.0 worked in the game for two teleport steps; 0.1.1 adds game placement, the IsValid checks and the watchdog (offline tests only) |
| Rules | `Scripts/storysteps/rules.lua`, `docs/RULES.md`, `data/ownership.json`, `data/save_map.json` | Hard rule and the set-up comparison built; the ownership and save maps are data for the mods' own checks |
| Handshake | `Scripts/storysteps/handshake.lua`, `Scripts/main.lua`, `docs/HANDSHAKE.md` | Marker reading, start-up action and the live flag built. **Blocking saves, the Load menu and Chapter Select is not built**: the hooks are still to be found in the game |
| One copy runs | `Scripts/main.lua` | Built: a copy that finds an equal or newer `StoryStepsCore.Version` stays passive. Shared variables seen working across mods |
| Game adapter | `Scripts/storysteps/game_ue4ss.lua` | Built. Calls seen working in the game: `GetChapterProgress`, `ChangeChapter`, `GetEndTargetPointLocation`, `K2_TeleportTo`, `K2_GetActorLocation`, `IsGamePaused`, `BPGetPlayer*`, `GetItemNumBP`. `IsStable`, `IsDuringBattle`, `IsEnableFieldControler`, `GetCurrentLocation_End2` (the area) |

## How a mod uses it

Each UE4SS mod has its own Lua state, so the core is loaded as a library; the running `StoryStepsCore` mod only does
the start-up duties.

```lua
local core_dir = <ue4ss Mods folder> .. "StoryStepsCore\\"
package.path = core_dir .. "Scripts\\?.lua;" .. package.path
local core, why = require("storysteps.api").open{log = my_log, min_version = "0.1.0"}
if not core then return end                          -- catalogue missing or core too old: offer nothing

core:allows("csp_menu")                              -- false while a rematch return is pending
core.catalogue:offered("Chapt_0002")                 -- steps in the chapter's start area, no dev rows, no gaps
core:check("Chapt_0002_030")                         -- nil, reason when the jump would be refused
core:jump("Chapt_0002_030", nil, function(result)    -- result.ok / reason / detail / setup_diffs / open
end)
```

**CSP's sequence:** the player picks a chapter in the vanilla Chapter Select (reset, difficulty prompt, arrival at the
chapter's start), then a step in CSP's list; CSP calls `core:jump(step)`.

**The jump** (`jump.run`):
1. Refuses, changing nothing, when: a return is pending, the pak is missing, the step is unknown, a chapter row, a
   developer row or has a known gap (both can be allowed), has no known start point, the game is paused, in battle,
   not stable or without field control, the progress counter is already at the step or is in another chapter, or the
   step's start point doesn't resolve in the loaded world (another level).
2. Snapshots the player's records (all seven members' level, EXP and 12 stats; gil; the whistle).
3. `ChangeChapter(step, Debug=true, None, false, None, false)` on the cleaned row.
4. Waits (10 s) for `GetChapterProgress()` to read the step's `SortValue`.
5. Watches 3 s for the game placing the party itself (a party switch); otherwise teleports the controlled character
   1 m above the step's `Start_` point. Then waits (10 s) for it to stand still. A watchdog (45 s) reports
   `jump_stalled` if a callback never comes back.
6. Snapshots again; any difference is `setup_changed` (loud: the jump has happened by then).
7. Reports `placed_by` (`teleport` or `game`) and, after a teleport, `open = {"active_party_rejoins_on_first_move"}`.

## Known gaps and open items

- **Party after a teleport:** the active members catch up when the player first moves (seen once); reserve members
  stay where they were, as they do in normal play. Steps that switch the party are placed by the game itself.
- **Interiors:** one mine step (a party switch) drew normally. A teleport into an interior section without a party
  switch is untried (Boss Rematch saw a black screen once in the mine).
- **Whistle (`Chapt_0002_140` and four other Chapter 2 steps):** the step jump ignores `AddKeyItem_Array`, no Lua item
  grant exists, and the reward route that worked in memory needs the Resident `Action` or `Reward` table, which Junon
  Colosseum and No Popups replace whole. Listed as gap `whistle` in the catalogue; refused unless `allow_gaps`.
- **76 non-developer steps have no known start point**: their levels (cargo ship, Gold Saucer, Midgar, Zack's
  prologue) weren't loaded when the points were read. One read per level in the game fills them in.
- **`same_level` is coarse**: it compares `ShowFilterLocationId`, and dungeons such as the Mythril Mine may still be
  filed under `0001-WORLD`.
- **The main menu after a jump:** seen unavailable once (2030 → 2120 without a reset) and opening by itself once
  (mine jump). Causes unknown; CSP must check Chapter Select is reachable after each offered step.
- **Handshake blocking hooks** are not built (see above).

## Building and testing

```
python -m pip install lupa
python tools/build_catalogue.py --export <vanilla Resident CSV folder>
python tools/build_pak_spec.py --export <vanilla Resident CSV folder>
powershell -File tools/Build-Pak.ps1            # DataBuilder + UnrealReZen; output in build/pak/Package
python tests/run_tests.py
```

`tests/run_tests.py` compiles every Lua file with Lua 5.4, runs `tests/lua/core_test.lua` (catalogue, handshake, rules,
jump with a fake game and clock, API) and the Python tool tests. The tool tests use synthetic fixtures, plus checks
against the real export when it's present (skipped otherwise): the cleaning of `Chapt_0002_030` must equal the row
proven in the game, no step may keep a preset or a listed action, world-state actions must be kept, and the shipped
catalogue must not be stale.
