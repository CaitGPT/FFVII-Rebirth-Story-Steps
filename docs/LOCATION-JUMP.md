# The game's own location jump, and the cover (core 0.2.0, 2026-11-25)

First game turn 2026-11-25 (Epic 1.005, harness e667c869, CSP `Evidence-20261125c`): results in the next section. The plan it followed is further down.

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
  One continuous load (0.3.3): once the player is back under the game's load (pawn, unpaused), a black fade filter
  of the game's own (`UEndMenuAPI.AddFadeFilter`, ZOrder `black_zorder` = 1000: over the field and its HUD, under
  the loading screen's spinner) goes up; at the load's end the cover goes up and the black comes down once it
  shows. The pawn gone again under the load (a scene starting, 11_560) or a load that ends into a scene takes the
  black down at once, with no cover. Why not simpler (2026-12-01, CSP Evidence-20261201a): every game read starts
  with an object search (100-140 ms), so the cover went up ~1 s after the game's loading screen had gone (the area
  showed for 1.0 s); a second loading screen raised under the game's own is taken down by the game's
  `HideLoadingScreen` at the load's end (11 s of the area).
- `cover = "auto"` (default): the game's loading screen (`UEndMenuAPI.ShowLoadingScreen` / `HideLoadingScreen`).
  0.5 s after asking, it must be visible and must not have paused the game or taken field control (the
  ready-wait needs both); otherwise it comes down at once and a black camera fade
  (`PlayerCameraManager.StartCameraFade`, held) is used: `cover_fallback` says why. Also `"loading_screen"`,
  `"camera"`, `"none"`.
- **Never left up:** every finish takes it down, and its own watchdog (UE4SS's async loop, which runs when game
  callbacks die) takes it down after 90 s (`cover_timeout` under `open`).
- The harness classifies a black or loading frame as `loading` and waits; the core reports only after the cover
  is down.

## Game turn 1 (2026-11-25): results

Rig: the 0.2.0 pak (388 StoryJump rows) and scripts, the StoryStepsCoreTest driver, the Proof of Concept save (Chapter
12, progress 12980) through the save library into slot 000. Screenshots in `Evidence-20261125c`.

| Test | Result |
| --- | --- |
| A. rows | 388 rows when the menu opens; `hide` leaves the 14 chapters (A2-hidden). Without `hide` the vanilla list draws the extra rows scrolled oddly (A1). |
| B. cover alone | The loading screen shows from Lua with the game unpaused and field control kept. The camera fade showed nothing (not used). |
| C. teleport jumps | 030 and 120 (via 100), 1 km hops: covered end to end after the fixes below; `ok`, start 0 m. |
| D. location jump to 120 | `ok`, `placed_by=location_jump`, start 1-2 m, `step_state=applied`, `step_flag=true`, objective "Tracing the Tracks" (2120), party 2-3 m, main menu enabled. From Chapter 12: ~2 min including the prompts; from Chapter 2's start: ~65 s. |
| Crash check | 4 test saves (slot 10) and 4 vanilla Chapter Selects after location jumps: no crash. |
| E. without the apply | Lands (progress 2120, party together) but no active objective (`objective_main_chapter_inactive`): the apply is needed. |
| F-H | Not run yet (other levels, interiors, cancel). |

**Fixed in this turn (commit 7b0fb96):**
- The Chapter Select menu (`MainMenu_ChapterSelect_Top_C`) lives in `/Temp/...MenuRenderingWorld`: `IsInViewport()` is
  false while it is shown, so the core found no menu. Now `IsVisible()`. `GetWidgetFromName("ChapterList")` raised
  UE4SS's "member function on a nullptr instance" error, which pcall can't catch and which ended the caller's loop;
  the list is now found by its full name.
- The loading screen (`Loca_Loading_C`, owned by the game instance) had the same `IsInViewport()` problem, so `auto`
  fell back to the camera fade, which shows nothing.
- The game takes its loading screen down when a `ChangeChapter`'s world change ends, before a long teleport has
  streamed in. The cover now re-shows it while it should be up (`cover_reshown`).
- `IsStable()` and `IsMovingOnGround()` are true while the pawn floats over an unloaded area (8-12 s after a 1 km
  hop: no ground, or low-detail stand-in rocks). The cover also waits for the world's ~300 streaming levels to settle
  (counts unchanged 5 s, visible within 2 of should-be-loaded), up to 30 s.
- From Chapter 12 the old world's Yuffie actor stood visible 1.4 km away for 20-38 s after arrival, failing the party
  guard; the location jump now gives the guard 60 s.

**Open:**
- The 120 hop reaches the 30 s cap (`streaming_unconfirmed`) instead of the settle rule: the world was loaded when the
  cover came down, but the rule needs tuning there (a jump now takes ~52 s instead of ~36 s).
- With 388 rows, the harness's `read_screen_texts` (400-entry cap, filtered after the cap) no longer sees the reset
  prompt or the list, so its `chapter_select` job reports `chapter_list_not_shown`. Players are unaffected when CSP
  hides the rows; harness-driven Chapter Selects need the rows hidden first, or the cap raised.
- If the player leaves the prompts open past `start_timeout_ms` (5 min) the result is `location_jump_not_seen`, but
  the prompt stays open and answering it later jumps without the core watching. CSP should close the menu on that
  result.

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

## Game turn 2 (2026-11-26, evidence `Evidence-20261126`)

| Step | Result | Notes |
|---|---|---|
| Chapt_0002_030 (from Chapter Select Plus) | ok | 1 m from the start, party together, main menu enabled |
| Chapt_0003_020 | ok with the party-split allowance | Barret, Red XIII 529 m (where the story puts them); test save + Chapter Select after: no crash |
| Chapt_0003_030 | ok with the party-split allowance | Barret, Red XIII 247 m; test save + Chapter Select after: no crash |
| Chapt_0003_050 | placed_far_from_start 102 m | party together; main menu locked at the arrival (no menu, pause or window opened) |
| Chapt_0003_060 | placed_far_from_start 294 m | party together, progress 3060, main menu opens; the step apply moved Cloud 8 m |
| Chapt_0003_070-090 | not run | deferred (the redesign came first) |

- **Party-split allowance (jump.lua):** members named in the step's `elsewhere` (catalogue column, from verified rows
  in `data/elsewhere.tsv`) pass the guard at their expected distance from the start (75 m or 15 %). The result names
  them (`party_elsewhere`, open item `party_placed_elsewhere_by_story`). 020 and 030 are verified.
- **Stale story state:** after 020, 030, 050 and 060 the HUD objective read "Shadowy Figures", a step 010 sub-step
  (`$str1230_MYTHM_Ch03_Step010_s010`). The Story tables expect "Where They Lead" (020-040) and "Escape the Depths"
  (050-060). The apply doesn't raise all of the step's `stfStory1230_*` flags, or leaves earlier ones set. Read
  those flags after a jump next turn.
- **Interiors (050, 060):** the location jump lands away from the start point the core resolves. Compare the
  StoryJump row's target point with the step's `debugTargetPointName` and the live point before more rounds.
- **The pak must be built with the location rows** (`build_pak_spec.py` without `--no-location-jump`): the first
  start of this turn had 14 rows, and Chapter Select Plus refused with "pak_without_location_rows" as designed.
