# Story Steps core: what is built (version 0.1.0, 2026-11-24)

The core is built and passes its offline tests. **Nothing of it has run in the game yet**; the facts it is built on come from CSP's game
turns (CSP report §6 and §8, branch `claude/chapter-select-plus-4b459b` of FFVII-Modding) and Boss Rematch's grafts.

## Parts

| Part | Files | Status |
| --- | --- | --- |
| Step catalogue | `StoryStepsCore/catalogue.tsv`, built by `tools/build_catalogue.py` from the vanilla export and `data/` | Built. 14 chapters, 374 steps; 9 in a start area with a known start point; 112 developer rows; 5 with the whistle gap |
| Cleaned steps (the shared pak) | `data/cleaning_rules.json`, `tools/build_pak_spec.py`, `tools/Build-Pak.ps1` → `StoryStepsCore_P` | Built offline: 362 of 407 `Chapter` rows changed, only the `Chapter` table. Not yet loaded in the game as a whole (the same cleaning of `Chapt_0002_030` was proven in game by pak and in memory) |
| Jump and place | `Scripts/storysteps/jump.lua` | Built and tested with a fake game. The sequence is the one that worked in the game by hand on 2026-11-24 |
| Rules | `Scripts/storysteps/rules.lua`, `docs/RULES.md`, `data/ownership.json`, `data/save_map.json` | Hard rule and the set-up comparison built; the ownership and save maps are data for the mods' own checks |
| Handshake | `Scripts/storysteps/handshake.lua`, `Scripts/main.lua`, `docs/HANDSHAKE.md` | Marker reading, start-up action and the live flag built. **Blocking saves, the Load menu and Chapter Select is not built**: the hooks are still to be found in the game |
| One copy runs | `Scripts/main.lua` | Built: a copy that finds an equal or newer `StoryStepsCore.Version` stays passive. UE4SS shared variables are untested in this game |
| Game adapter | `Scripts/storysteps/game_ue4ss.lua` | Built. Calls seen working in the game: `GetChapterProgress`, `ChangeChapter`, `GetEndTargetPointLocation`, `K2_TeleportTo`, `K2_GetActorLocation`, `IsGamePaused`, `BPGetPlayer*`, `GetItemNumBP`. **Untried:** `IsStable`, `IsDuringBattle`, `IsEnableFieldControler`, `GetCurrentLocation_End2` (the level check) |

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
   not stable or without field control, the progress counter is already at the step, is in another chapter, or the
   current level isn't the step's.
2. Snapshots the player's records (all seven members' level, EXP and 12 stats; gil; the whistle).
3. `ChangeChapter(step, Debug=true, None, false, None, false)` on the cleaned row.
4. Waits (10 s) for `GetChapterProgress()` to read the step's `SortValue`.
5. Teleports the controlled character 1 m above the step's `Start_` point and waits (10 s) for it to stand there.
6. Snapshots again; any difference is `setup_changed` (loud: the jump has happened by then).
7. Always reports `open = {"party_members_not_moved"}` (below).

## Known gaps and open items

- **The other party members aren't moved by the teleport** (seen 2026-11-24: Cloud at the swamp, the rest still in
  Kalm after 5 minutes). Mods offer only steps in their chapter's start area (`in_start_area`, within 300 m of the
  chapter start on the same level) until this is solved. Candidates: teleport each party actor beside the leader; find
  the game's own regroup; use the menu path (a menu entry pointed at the step plus a `ChapterReset` clone placed the
  player at the step's start point in P1b, but doesn't apply the step's state).
- **Whistle (`Chapt_0002_140` and four other Chapter 2 steps):** the step jump ignores `AddKeyItem_Array`, no Lua item
  grant exists, and the reward route that worked in memory needs the Resident `Action` or `Reward` table, which Junon
  Colosseum and No Popups replace whole. Listed as gap `whistle` in the catalogue; refused unless `allow_gaps`.
- **76 non-developer steps have no known start point**: their levels (cargo ship, Gold Saucer, Midgar, Zack's
  prologue) weren't loaded when the points were read. One read per level in the game fills them in.
- **`same_level` is coarse**: it compares `ShowFilterLocationId`, and dungeons such as the Mythril Mine may still be
  filed under `0001-WORLD`.
- **The level check calls `GetCurrentLocation_End2`, untried.** It fails safe: the raw value is always reported
  (`result.level_value`). When it looks like a location ID it must equal the step's level (`wrong_level`). When it
  doesn't, the check falls back to the live test (`level_check = fallback_start_point`). Either way, the step's
  start point must resolve in the loaded world: the game answers (-400000, -200000, 0) for an unloaded level
  (`start_point_not_loaded`).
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
