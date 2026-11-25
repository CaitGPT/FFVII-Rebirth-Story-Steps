# The game's own location jump, and the cover (core 0.2.0, 2026-11-25)

Built and tested offline only. **Nothing here has run in the game yet.** The in-game test plan is at the end.

## What we found (Epic 1.005 disassembly, read-only)

Addresses are `ff7rebirth_.exe` virtual addresses (image base 0x140000000).

- **The menu lists every StoryJump row.** When `UEndChapterSelectMenu` opens (`0x143547b04`) it reads all StoryJump
  row names into an unreflected `TArray<FName>` at `+0x428` (count `+0x430`), with no filter, and sets its list
  widget's `ItemCount` to that count. The list widget is named `ChapterList` (a `UEndVirtualScrollBox`, which has
  `SetItemCount` and a reflected `ItemCount`).
- **A press opens the vanilla prompts, then the jump.** `OnChapterListPressedItem(i)` (`0x14354b66c`) opens the
  keep progress / reset prompt (`0x143545664`); its answer (`+0x438`) leads to the difficulty prompt
  (`0x143545114`), then `0x143547698` stores the index (`+0x420`) and difficulty (`+0x424`) and plays the menu's
  fade-out. The "go" step (`0x1435477dc`) reads row `+0x428[i]`, sets the field flags `MainMenuChapterSelect` and
  `MainMenuChapterSelect_FinishOnSelectChapter` (field manager `+0x1a1755c`, bits 0 and 14) and calls the location
  jump request `0x1414b7b48` with the row's `LocationId` and `ChapterID`, `selectChapter` on and **no target
  point**. The same request is what Action type 17 (`FEndActionLocationJump`, executor `0x1414b6a80`) calls.
- **`ChangeChapter` alone never jumps.** Its native (`0x14193600c` → chapter manager `0x140b00a68`) only stores
  the request (a busy manager queues it); with `selectChapter` it clears per-member data and starts the reset. The
  location jump is a separate request. That is why Boss Rematch's Lua `ChangeChapter(..., selectChapter=true)`
  "did nothing".
- **Lua can't call the request directly**: it is not a UFunction, there is no "run action by name" UFunction
  (`UEndDebugAPI::AddAction` is a stub), and every type 17 Action row has a fixed target. So the way in from Lua is
  the menu's own `OnChapterListPressedItem`, on rows we add.

The CSP probe LJ1 (`D:\FF7RebirthModding\Mods\ChapterSelectPlus\Stage0b\LJ1`) found the menu path with a
`ChapterReset` clone lands on the step's start point (P1/P1b's "stairway" was `Start_Chapt_0002_030`). The core
generalises LJ1's three rows to every step.

## What is built

### Pak rows (`tools/location_jump.py`, in the one shared pak)

For each of the 374 steps:

| Table | Row | What |
| --- | --- | --- |
| Chapter | `<step>_L` | clone of the step row, cleaned like it (same sort, start point, world-state sets) |
| ChapterReset | `<step>_L` | clone of the chapter's chain head (a full vanilla chapter reset) |
| StoryJump | `SSC_LJ_<step>` | clone of the chapter's StoryJump row, `ChapterID = <step>_L`, `LocationId` = the step's level |

A clone, not the step row itself, because ChapterReset already uses step-like names as positions in each
chapter's reset chain (`Chapt_0002_120` is position 120 of Chapter 2's).

The new StoryJump rows follow the 14 vanilla ones in sort order; the catalogue's `lj_index` is the menu index
(checked: the built `StoryJump.uasset` matches all 374). `lj_flag` is a story flag the step's debug set raises
and its chapter start doesn't, used as a sign that the step state was applied.

Tables: Chapter (as before), plus StoryJump and ChapterReset with new rows only. No other mod of ours ships
either (checked the Mods folder and AgentWork specs); no Action or Reward rows. `build_pak_spec.py
--no-location-jump` builds the 0.1.6 pak.

### `core:jump_via_location(row, opts, on_done)` (`Scripts/storysteps/locjump.lua`)

Needs the vanilla Chapter Select menu open (CSP's flow).

1. **Refuses, changing nothing:** `return_pending`, `pak_missing`, `unknown_step`, `not_a_step`, `dev_step`,
   `known_gap`, `no_location_jump_row`, `chapter_select_closed`, `pak_without_location_rows` (the menu has no
   row at the step's index: an older pak), `progress_unknown`. No gather route and no loaded start point are
   needed.
2. Snapshots the player's records and presses the step's row (`OnChapterListPressedItem(lj_index)`). The
   **player answers the vanilla prompts**.
3. Waits (up to 5 min) for the jump to begin: the pawn replaced or gone, the loading screen up, or progress at
   the step. Only light reads meanwhile (no field-manager calls while the world is rebuilt). The menu closed with
   nothing happening for 30 s is `location_jump_cancelled`; `core:cancel_location_jump()` ends the wait when the
   player backs out to the menu.
4. Waits for arrival (a new pawn, the same object for 3 s, no loading screen), then the usual ready-wait. Progress
   must be the step's sort, otherwise `wrong_row_jumped` (pak and catalogue disagree on the index).
5. Applies the step's own state under the cover: `ChangeChapter(<step>, Debug=true)` on the cleaned row (the menu
   path doesn't run the step's debug actions, P1b), then the ready-wait again. Reports `step_flag` (and
   `step_flag_not_set` under `open`). `apply_step=false` skips this, for comparison.
6. The shared tail (`jump.settle`): settle, distance from the live start point (`placed_far_from_start` over
   30 m), wait for the area to stream in, cover down, set-up comparison (records; key-item changes are listed
   under `open` as `key_items_changed`, since Chapter Select's own reset may change them), the party guard
   (`party_left_behind`), the main menu check.

`core:hide_location_rows()` shows only the 14 chapters (`SetItemCount(14)`) and remembers the real row count for
the check. Call it each time the menu opens.

### The cover (`Scripts/storysteps/cover.lua`), on every jump

- **Teleport jump (`core:jump`):** up before the first `ChangeChapter` (gather step included), down once the
  player is placed and `IsStable` has held for 1.5 s (8 s at most, then `streaming_unconfirmed`).
- **Location jump:** the game shows its own loading screen for the jump; the cover covers the step-state apply.
- `cover = "auto"` (default): the game's loading screen (`UEndMenuAPI.ShowLoadingScreen` / `HideLoadingScreen`).
  0.5 s after asking, it must be visible and must not have paused the game or taken field control (the
  ready-wait needs both); otherwise it comes down at once and a black camera fade
  (`PlayerCameraManager.StartCameraFade`, held) is used: `cover_fallback` says why. Also `"loading_screen"`,
  `"camera"`, `"none"`.
- **Never left up:** every finish takes it down, and its own watchdog (UE4SS's async loop, which runs when game
  callbacks die) takes it down after 90 s (`cover_timeout` under `open`).
- The harness classifies a black or loading frame as `loading` and waits; the core reports only after the cover
  is down.

## In-game test plan (for the CSP session's game turn)

Rig: Epic 1.005, the StoryStepsCoreTest driver (`Stage0b\StoryStepsCoreTest`, verbs `core`, `checks`, `party`,
`run`). Record screenshots (`shot.ps1`) at the marked points.

**Install (game closed):**
1. In `D:\AgentWork\story-steps-locjump`:
   `python tools\build_pak_spec.py --export D:\FF7RebirthModding\DataTableIndex\Input\Resident`, then
   `tools\Build-Pak.ps1 -Mode Build`, then `tools\Build-Pak.ps1 -Mode Install` (replaces `StoryStepsCore_P`;
   LJ1's pak must **not** be installed, it replaces Chapter too).
2. Copy `StoryStepsCore\` (Scripts and `catalogue.tsv`) over `ue4ss\Mods\StoryStepsCore\`. Version 0.2.0.
3. Copy `tests\game\eval-locjump.lua` (or `eval-cover.lua`) to the driver folder as `eval.lua`; arguments go in
   `eval-args.txt` beside it.

**A. The rows (Chapter 2 test save, main menu > System > Chapter Selection):**
- `eval-args.txt` = `rows`, request `run`. Expect `open=true rows=388`. Screenshot (extra cells drawn?).
- `hide` → `rows now=14`; screenshot shows the 14 chapters only. Close and reopen: 388 again until `hide`.

**B. The cover alone (field, Kalm):** `eval-cover.lua`, `eval-args.txt` = `loading_screen`, `run`; screenshot
within 4 s. Log: `COVER ... up+0.5s visible= paused= control=`. Then `camera`. Expected: visible, unpaused,
control kept, and the screen back after. If the loading screen pauses or takes control, `auto` falls back to the
camera fade by itself; note which.

**C. Teleport jump with the cover:** `core Chapt_0002_030`, screenshots every ~2 s. Expect `ok`,
`cover=loading_screen` (or `camera` with a `cover_fallback`), `cover_hidden_by=placed`, no world drawing in
visible. Then `core Chapt_0002_120` (through gather step 100; the cover spans both). After each: the harness's
`observe_game` reads normal gameplay (`loading=false`), and `capture_game_window` is not classed `loading`.

**D. Location jump, Chapter 2 (same level):** in Chapter Select: `hide`, then `jump Chapt_0002_120`, answer the
prompts (keep progress, then the difficulty). Expect: the vanilla fade and loading screen; result `ok`,
`placed_by=location_jump`, `jump_seen_by`, `step_state=applied`, `step_flag=true`, `start_m` ≈ 0, party within
200 m, `main_menu`. Screenshot on arrival. Then `checks` and `party`.
- **Crash check (the 0.1.6 one):** after a location jump to 120, a vanilla Chapter Select into Chapter 2, three
  times, and one test save to slot 10. Expect no crash.

**E. Without the apply:** `jump Chapt_0002_120 apply_step=false`. Compare objective, party and `step_flag` with D:
does the apply matter, and does `ChangeChapter(<step>)` after `_L` apply (LJ1 question 5)?

**F. Steps with no gather route:** `jump Chapt_0003_080` (Chapter 3, no set-up), one Chapter 13 step, one Chapter 4
step from the list in `data/party_setup.tsv`. Each: placement, party distances, then one vanilla Chapter Select.

**G. Another level and an interior:** from a save with Chapter Select open for Chapter 8 (post-game; search the save
library), `jump Chapt_0008_540` (Gold Saucer, `2350-GOLDS`). One Midgar (`4000-MIDGR`) step (`Chapt_Zack_020`) and one indoor step.

**H. Edge cases:** press, then back out of the first prompt; `cancel` (eval verb, `core:cancel_location_jump()`)
→ `location_jump_cancelled`. Press with the cells **not** hidden too, once (if the hidden-cell press misbehaves,
CSP keeps them visible and scrolls instead).

**Record for each:** the result line, screenshots, `UE4SS.log` errors, and whether the vanilla autosave was written
(the chapter-select autosave goes to slot 000, as in vanilla).

## Untested, and the risks we know

- All of it in the game. The row order in the game's row map is assumed to be the asset's order (true for LJ1's
  one row); `wrong_row_jumped` catches a mismatch before anything is applied.
- Pressing a cell index the list doesn't show (after `hide`): the prompts and go step use the stored index only,
  but this is read from code, not seen.
- Whether the vanilla prompts behave the same for our rows (lock state, Hard), and what "keep progress" means on
  a `_L` row.
- `ChangeChapter(<step>)` after arriving on `<step>_L`: same sort, different row; `step_flag` will tell.
- `ShowLoadingScreen` from Lua: shown? pauses? hidden by the game on its own? `HideLoadingScreen` works? The cover
  checks the first three and falls back. A camera fade surviving a pawn replacement, and `IsStable` as the
  streamed-in signal, are assumptions.
- The cancel heuristic (30 s with the menu closed and nothing loading) and the 5-minute prompt wait.
