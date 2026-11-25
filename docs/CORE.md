# Story Steps core: what is built (version 0.2.0, 2026-11-25)

**0.2.0 (offline only, not yet run in the game): the game's own location jump and the cover.** See
[LOCATION-JUMP.md](LOCATION-JUMP.md) for the findings, the design and the in-game test plan.
- `core:jump_via_location(step)` presses a per-step StoryJump row in the open vanilla Chapter Select, so the game
  rebuilds the world, the party and the level behind its loading screen; then it applies the step's own state.
  It needs no gather route and works for steps on other levels. The shared pak gains three rows per step
  (Chapter `<step>_L`, ChapterReset `<step>_L`, StoryJump `SSC_LJ_<step>`); still no Action or Reward rows.
- Every `core:jump` is covered: the game's loading screen (camera fade as the fallback) is up from before the
  first `ChangeChapter` until the player is placed and the area has streamed in, with a 90 s timeout.

The core passes its offline tests. 0.1.0 ran in the game on 2026-11-24 (02:45–03:04 UTC, evidence
`D:\FF7RebirthModding\Mods\ChapterSelectPlus\Evidence-20261124b`), and 0.1.1 and 0.1.2 ran on the same day (10:58–12:30 UTC,
evidence `...\Evidence-20261124c`). 0.1.3 fixes what the second turn found, and ran in the game the same day (12:33–12:40 UTC, evidence `...\Evidence-20261124d`): the Chapter 7 long jump (`Chapt_0007_410`, 2,232 m from the Costa del Sol arrival to Mount Corel) placed the player on the live start point (0 m), in daylight, with the step's objective and the set-up unchanged, and the next Chapter Select load (Chapter 2) was normal. Earlier facts
come from CSP's game turns (CSP report §6 and §8) and Boss Rematch's grafts.

**The main menu after a jump (0.1.4–0.1.5, 2026-11-24 12:42–12:58 UTC, evidence `...\Evidence-20261124e`):**
- **The "Esc opens only Pause" oddity was caused by 0.1.0/0.1.1 teleporting too early.** After those jumps to
  `Chapt_0002_120` the main menu stayed locked for minutes, even 1 km away. With the ready-wait (0.1.2 on) the same
  jump gives the menu back. A real Esc press opened the full main menu.
- **What remains is the game's own, and short:**
  - Every teleport locks the menu for about a second (seen polling once a second around a jump to 130).
  - At `Chapt_0002_120` it stays locked for up to about 20 s. The start point is inside the first chocobo sighting,
    an "action limit": forced walk and the camera held, `ActionLimit` row `lim_CamLookWalk_OverCinema`, interest
    radius 200 m.
  - 0.1.5 re-checks the lock for up to 30 s, reports `main_menu` (`enabled` or `locked`), and lists
    `main_menu_locked` under `open`. It never refuses for it. `data/step_notes.tsv` carries the per-step note into
    the catalogue's `note` column.
- **The owner's case** (a forced slow walk before a cutscene or boss, with no main menu) matches these action limits
  in the tables. Action type 207 points at an `ActionLimit` row:
  - `PlayerMoveType_Use` forces walking and `useDashMode` turns dash off (`lim_Walk_disableDashBtn`);
  - `CameraLookAt` and `InterestPointBind` hold the camera on a point within `InterestRadius` (80 m at the Mythril
    Mine boss approach, `lim1230_Boss1`).

  So "walk away" means leaving the interest radius, and "start the fight" ends the limit. The core detects the
  result directly (`IsEnableFieldFullScreenMainMenu`). The Turks step's own start point (`Chapt_0003_040`) is
  outside that zone: the jump landed with the menu free. Walking into the zone wasn't tried.
- `CharacterMovement.MaxWalkSpeed` reads 100 everywhere and doesn't show the forced walk. The menu flag is the usable
  signal.

**Seen in the game with 0.1.1 and 0.1.2:**
- **A crash, found and fixed.** With 0.1.1 the next vanilla Chapter Select load crashed after a jump, every time:
  three crashes, `EXCEPTION_ACCESS_VIOLATION` in the game's own code. Bisected:
  - a Chapter 2 → Chapter 3 control run, with no jumps, was fine;
  - a teleport alone was fine;
  - the jump alone was fine;
  - a jump then a teleport 15 s later was fine;
  - 0.1.1 teleported about half a second after the progress counter changed, while the game was still replacing
    the pawn and holding the controls.

  0.1.2 waits until the game is ready (not paused, field control back, the pawn the same object for 3 s, at least
  8 s after the jump). The same flow then loaded Chapter 3 with no crash.
- **The first menu oddity is the step's own state.** `IsEnableFieldFullScreenMainMenu` was false after the jump to
  `Chapt_0002_120` ("before the chocobo tracks"), even straight after a chapter reset, and true again after the jump
  to `Chapt_0002_130`. That step disables the main menu, so Chapter Select can't be reached until it is played on.
  No save is written by a jump (the autosave stayed the chapter-select one).
- **The second oddity isn't the core's.** The main menu opened by itself after two of three Mythril Mine jumps, and
  also right after a plain Chapter Select arrival in Chapter 7 with no jump at all. It is the test harness's
  cutscene auto-skip: it presses Menu to skip a scene, and when the scene has already ended or offers no Skip, that
  press opens the main menu and leaves it open. The watcher's log matches every case, and an input poller saw Esc
  then Enter with no agent input. Reported as CaitGPT/FFVII-Modding#799.
- **0.1.2 placed `Chapt_0002_030`, `Chapt_0002_120` and `Chapt_0002_130`** with the set-up unchanged. In the Mythril
  Mine the game moved the party after the core had placed it (accepted as `game_after_teleport`).
- **The world origin shifts between regions.** In Chapter 7 (arriving at Costa del Sol) every live start point was
  the catalogue's position plus (400,000, 200,000). 0.1.2 teleported to the catalogue's stale coordinates and left the
  player in a black void 7.9 km off. A teleport to the live point then put the player in Mount Corel, but the view
  stayed dark (unverified: a dark interior, or a section that didn't draw). 0.1.3 resolves the start point live,
  and fails with `placed_far_from_start` when the player ends more than 30 m from it.
- `GetCurrentLocation_End2` gave further areas: `2110-COSTT`, `2200-CORLA`, `2250-CORLM`.

**Seen in the game with 0.1.0:**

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
- Two things not explained then (explained above): after the 2030 → 2120 jump, Esc opened only the Pause menu; after
  the mine jump the main menu opened by itself.

## Parts

| Part | Files | Status |
| --- | --- | --- |
| Step catalogue | `StoryStepsCore/catalogue.tsv`, built by `tools/build_catalogue.py` from the vanilla export and `data/` | Built. 14 chapters, 374 steps; 9 in a start area with a known start point; 112 developer rows; 5 with the whistle gap |
| Cleaned steps (the shared pak; may widen to `ChapterReset`, `StoryJump`, `DebugPartyList`, `InitialParameter`, owner 2026-11-25, see DESIGN.md) | `data/cleaning_rules.json`, `tools/build_pak_spec.py`, `tools/Build-Pak.ps1` → `StoryStepsCore_P` | Built offline: 362 of 407 `Chapter` rows changed, only the `Chapter` table. Loaded in the game on 2026-11-24 (two turns, no problems traced to it) |
| Jump and place | `Scripts/storysteps/jump.lua` | 0.1.3 worked in the game for the Chapter 7 long jump; 0.1.2 for three Chapter 2 steps and the mine |
| Location jump | `Scripts/storysteps/locjump.lua`, `tools/location_jump.py`, catalogue columns `lj_row`, `lj_index`, `lj_flag` | 0.2.0, offline tests only; pak rows built and checked against the catalogue |
| Cover | `Scripts/storysteps/cover.lua` | 0.2.0, offline tests only |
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
5. Waits (up to 40 s) until the game is ready: not paused, field control back, the pawn the same object for 3 s,
   and at least 8 s since the jump. Teleporting sooner crashed the next Chapter Select load.
6. If the game has moved the player by then (a party switch), keeps that placement. Otherwise resolves the step's
   `Start_` point **live** (the world origin shifts between regions) and teleports the controlled character 1 m
   above it.
7. Waits (10 s) for the player to stand still. Ending more than 30 m from the start point fails as
   `placed_far_from_start`.
8. Snapshots again; any difference is `setup_changed` (loud: the jump has happened by then).
9. Re-checks the main menu for up to 30 s and reports `main_menu` (`enabled` or `locked`, with `main_menu_locked`
   under `open`).
10. Reports `placed_by` (`teleport`, `game` or `game_after_teleport`), `start_m`, and, after a teleport,
   `active_party_rejoins_on_first_move` under `open`.

A watchdog (75 s) reports `jump_stalled` if a callback never comes back. The caller should wait until the arrival
has settled before asking: straight after a Chapter Select arrival the core refuses with `no_field_control`.

## The Chapter Select (and save) crash after some jumps (cause found 2026-11-24; fixed in 0.1.6, 2026-11-25)

**What crashes.** After a jump into the Chocobo Ranch area early in Chapter 2 (steps 110, 120), the next vanilla
Chapter Select load often crashes the game (`PCallStackHash 4D716419…`, fault `ff7rebirth_+f4a3a3`, Epic 1.005). The
fault is in the field's save-data export, which Chapter Select runs before it leaves (the function's strings:
`SaveActionTransform`, `exportOnlySaveDataArray`, `LocationVolumeManager_ExportOnlySaveData`,
`SaveTerritoriesSaveStateInLocationWork`; caller chain through `FEndActionLocationJump` and `ChapterSelect`). It reads
`[entry+0x20]->+0xd0` from an object already freed. The minidumps hold no heap, so which object it is remains unknown.
No save is damaged: the crash comes before the new chapter's autosave.

**What sets it up: a long teleport into that area in Chapter 2, with or without a step jump.** Trials
(Evidence-20261124i, `crash-trials.tsv`; each followed by a vanilla Chapter Select into Chapter 2):

| Trial | Crashed |
| --- | --- |
| Jump to 120, no teleport (`ChangeChapter` only, Debug true or false; player stays in Kalm) | 0 of 6 |
| Teleport only, Kalm to the 120 start point (1 km), no jump | 1 of 2 |
| Core jump to 120 (1 km teleport), Chapter Select within ~15 s | 2 of 2 earlier runs; 0 of 2 today |
| Same, party members teleported along | 1 of 1 |
| Same, then a 15 m walk | 1 of 1 |
| Same, then 120 s before Chapter Select | 1 of 1 |
| Same, then `EntryLocation("1200-GRASA")` | 1 of 1 |
| Teleport only, then `EntryLocation` | 1 of 1 |
| Teleport there in 50 m hops 1.5 s apart (then jump, or not) | 2 of 2 |
| Teleport there first, then the jump (a short hop after it) | 1 of 2 |
| Steps 010–100 (teleports under 150 m) | 0 in every run |
| Steps 130, 135 (also ~1 km, ranch) | 0 of 2 |

Ruled out as the cause: the jump itself, the party left behind, the wait, the location bookkeeping (the game sets
`1200-GRASA` by itself a few seconds after the teleport), the size of each move. `ChangeChapter`'s
`nextLocationRequestCurrentLocationId` (`0001-WORLD`, `1200-GRASA`) does nothing on step rows.

**Cause found (2026-11-24 evening): the party left behind in Kalm.** A read-only review (`crash-review-20261124.md`
beside the evidence) decoded the export: the failing id is `object × 32 + slot` in the field manager's registry, and its
scan script names the entries live: 408868 is `opy0001_Aerith` slot 4, 408996/408997 `opy0001_RedXIII`. Their state
pointers point into Kalm's `StateChange` table, which unloads when the player is far enough away.
- The step's party set-up decides it. Chapter Select starts Chapter 2 with the party at its opening spots in Kalm;
  steps 110 and 120 don't move them (seen: 1 km behind Cloud, minutes later), step 100 gathers them around Cloud.
- Trials (Evidence-20261124i, `crash-trials-v2.tsv`, every row valid: Chapter Select ran and progress went back to
  2000): through step 100 then the core's jump to 120 (teleport 969 m) 0 of 4, party 2–8 m from Cloud;
  `ChangeChapter` to 100 only, then a 1 km teleport, 0 of 4. Plain jump to 120: about half crash. Walked and other
  step-100 trials 0 of 11. Saving crashes the same way (1 of 1).
- The game's party follow (`ForceTeleportFollowAIPartyMemberAll`) returns false at 120; moving the members with
  `K2_TeleportTo` changes no state and did not help.
- The scan's `stale=N` reads 0 before an export even when the party is stranded (the table is still mapped), so the
  live marker is the party's distance from Cloud.
- **Fixed in 0.1.6** (commit 751a932): every step needs a confirmed gather route (`data/gather.tsv`, catalogue
  column `gather`): `self`, or a step whose set-up brings the party, which the core jumps to first (no teleport) and
  waits for the party within 30 m. No route: refused (`no_gather_route`), never a plain jump. After placement a party
  member further than 200 m fails the jump (`party_left_behind`). Checked 2026-11-25 (Evidence-20261125,
  `crash-trials-v2.tsv`): 120 via 100, 4 Chapter Selects and 3 test saves, 0 crashes; 110 via 100, 4 and 4, 0 crashes;
  party 1-3 m from Cloud each time.
- `data/party_setup.tsv` (tools/party_setup.py) lists each step's party set-up: where it leaves each member, the
  strand risk and a proposed route (`data/gather_proposals.tsv`). Since 2026-11-25 it reads the party's states from
  the step's `AssignStateChange` sets, not only its Type 15 action, and reproduces Chapter 2 offline (110/120 strand
  in Kalm states, 100 the route). Proposals are candidates; routes are confirmed in vetting. See
  [GROUNDWORK.md](GROUNDWORK.md) and the per-chapter [RUN-PLAN.md](RUN-PLAN.md).

**A separate start-up crash, fixed in 0.1.5+ (commit 9ea1ab8):** `IsStable` (`+3c77718`) and
`GetCurrentLocation_End2` (`+3d2834a`) read game globals without a null check and crash the game when called during
start-up; the adapter now asks them only once a player pawn exists.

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
- **Temple of the Ancients, Fake Black Materia (lead from the coordinating session, unchecked):** step 600 gives
  `rwr3110_keyItem_FakeBlackMateria`; `Field/3110-TEMPL/Action.csv` also has `act3110_Reward_FakeBlackMateria_Off`
  (type 29, same reward) that no data table references, so the level's event scripting probably fires it, and the
  item has a "key item lost" message. Giving it at 600 may match the story; the risk is a player who jumps to 600
  and leaves by Chapter Select before the story takes it. To check at the Temple: what vanilla Chapter Select and
  ChapterReset do with key items, and whether the core should fire the `_Off` action when leaving a Temple step early. Two further leads (owner's question: how does vanilla handle a player who reaches "The escape" and then uses
  Chapter Select?): (a) whether Chapter Select is available at all during that stretch (a story lock or a
  mid-dungeon block on the System menu); (b) `Resident/InitialParameter.csv` group 999 (`InitParam_999_*`, 304 rows)
  lists every key item, both Black Materias included (rows 1089/1090: Type 0, IntArg 1), so it looks like a key-item
  reset list. Find what applies group 999; if Chapter Select does, our jumps get the reset after the vanilla chapter
  reset. `Chapter.AddKeyItem_Array` and `DeleteKeyItem_Array` are empty on every row.

- **Hide the world loading in (owner's request, 2026-11-24): built in 0.2.0 (`cover.lua`), not yet seen in the
  game.** The request was: fade to black, or better
  the game's own loading screen as vanilla Chapter Select and fast travel use, before the jump and teleport; fade back
  in only once the area has streamed in around the start point and the ready-wait has passed; a timeout so a stall
  never leaves a black screen. Look first for the game's transition widget, else `PlayerCameraManager`
  `StartCameraFade` / `SetManualCameraFade`. Check the harness's automatic screen checks still work.

## Building and testing

```
python -m pip install lupa
python tools/build_catalogue.py --export <vanilla Resident CSV folder>
python tools/build_pak_spec.py --export <vanilla Resident CSV folder>   # --no-location-jump: Chapter only
powershell -File tools/Build-Pak.ps1            # DataBuilder + UnrealReZen; output in build/pak/Package
                                                # tables: Chapter, StoryJump, ChapterReset
python tests/run_tests.py
```

`tests/run_tests.py` compiles every Lua file with Lua 5.4, runs `tests/lua/core_test.lua` (catalogue, handshake, rules,
jump, cover and location jump with a fake game and clock, API) and the Python tool tests. The tool tests use synthetic fixtures, plus checks
against the real export when it's present (skipped otherwise): the cleaning of `Chapt_0002_030` must equal the row
proven in the game, no step may keep a preset or a listed action, world-state actions must be kept, and the shipped
catalogue must not be stale.

## Chapter 3 (Mythril Mine) vetting, 2026-11-25 (CSP Evidence-20261125c, vet3)

- **040 passes** (`self`, 3 rounds, party up to 50 m).
- **020 and 030: the story splits the party.** Barret and Red XIII stand 528-660 m away (Cloud's part of the mine);
  `party_left_behind` fails the jump, and no gather route helps. They are not strands (the model puts their states
  in tables that stay loaded). Next: a per-step allowance in the guard for members the story places elsewhere,
  proven by a test save and a Chapter Select with them away.
- **050-090: interior placement.** `placed_by=game`, moved 7-12 m, start 446-771 m away: the step's start point is
  in a mine section that isn't loaded at the chapter's start, so the core can't teleport and the game doesn't move
  the player. Next: the location jump (it loads the step's own start point), LOCATION-JUMP.md test F.
- The objective ids here read `..._Chapter03_Step...` (Chapter 2's read `_Ch02_`); vet3 accepts both.
