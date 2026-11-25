# Story Steps core: shared by Boss Rematch and Chapter Select Plus (design, approved by the owner 2026-11-24)

Merged by the parent from Boss Rematch's `docs/DESIGN.md` ("Shared core with Chapter Select Plus", "Making a
checkpoint", "The return") and Chapter Select Plus's report §7 (branch `claude/chapter-select-plus-4b459b`). Nothing is
built yet. The owner approved the four recommendations below on 2026-11-24.

## The two mods

| | Boss Rematch | Chapter Select Plus (CSP) |
| --- | --- | --- |
| What the player gets | Fight any story boss again, from any phase, with their exact set-up, then return | Restart the story from any step inside a chapter, not only chapter starts |
| Entry | Chadley's machine, "Relive Memories" | The game's Chapter Select: pick a chapter, then one of its steps |
| Effect on the save | None: practice only, every save file restored (crash-safe return ticket) | Permanent, like vanilla Chapter Select: the save continues from that step, keeping levels, gear and items |
| How | Graft: the player's save with the boss checkpoint's story and world (proven exact on Midgardsormr and the Turks) | Vanilla chapter reset, then the game's own jump to a cleaned step row |
| Party | The story's members at that point, each with the player's own records | Same |
| Difficulty | Any; Hard only if Chapter Select (and so Hard) is unlocked; written inside the sandbox only | Taken from the vanilla menu's own prompt; never written |

## What the core is

One small UE4SS mod folder, `StoryStepsCore`, shipped inside both mods' zips. Installing both installs the same folder
once (the newer version wins; the core checks its own version so only one copy runs). It holds:

1. **The step catalogue.** Every developer start point in `Chapter` (372 rows, 267 real checkpoints), one record each:
   chapter, step number (`SortValue`, the same number as the game's progress counter), English label, location,
   start point, whether it's in the chapter's start area, whether it's a boss step, key items gained earlier in the
   chapter, and "vetted for CSP" / "vetted for Boss Rematch". Built from CSP's catalogue and Boss Rematch's
   `step_labels.tsv`.
2. **Cleaned steps.** The rules that keep the player's set-up through the game's jump: clear the step's debug party
   preset, drop the debug reward, quest-flag and card-deck actions, add key items the chapter gave earlier (the chocobo
   whistle). Applied **in memory at run time**, as the owner wants, so no `Chapter`-table pak competes with anything.
   This is untested. If Lua can't reach the loaded rows, the fallback is **one** generated pak shared by both mods,
   never two. No other mod of ours edits `Chapter`, `ChapterReset` or `StoryJump`.
3. **Jump and place.** One call, `ChangeChapter(<cleaned step>, Debug=true, …)`, with its preconditions checked
   (unpaused, free field, no vehicle, cutscene, dialogue or battle, the step in the loaded area). It waits for the
   progress counter and the party to settle, with a timeout and a named reason when it refuses. In the same area the
   game moves the party into place (seen once by Boss Rematch); across areas it stalls, so that stays unsolved.
4. **The rules.** The party rule (story's members, player's records), the Hard rule (offered once
   `stfComn_Release_ChapterSelect` is set), and the player-vs-story ownership map (11,986 flags, resident ranges), for
   both mods' "set-up unchanged" checks and the area-reward check (the double Chocobo Feathers).
5. **The handshake.** A "rematch active / return pending" marker kept by the core, a file plus a live flag. While it
   is set: Chapter Select and every save are blocked, and CSP refuses to start. It is cleared only after the player's
   own save is loaded back and checked; at game start, a marker left by a crash sends the player back first.

Development-only tools stay out of the core: the sandbox and hash checks, the live memory byte check, save-file
readers and the checkpoint maker. They go in the harness (FFVII-Modding) by PR, where both sessions use them.

**Stays Boss Rematch's own:** the graft and checkpoints per boss, phases by HP %, the return ticket, Chadley's machine
and the Relive Memories menu. **Stays CSP's own:** the step list after the vanilla chapter pick, keyboard and pad, and
making sure the jumped state is what the next save holds.

## Order of work

1. **One joint game turn (about a day), answering what both need:**
   - in-memory cleaning: from Lua, clear one row's debug party preset and jump with no pak (both need this; it decides
     between run-time edits and the shared pak);
   - in-area placement confirmed with a cleaned row, watched for at least 60 s, then the next objective played (CSP);
   - one cross-area try: vanilla reset, fast travel where allowed, then the cleaned jump (both);
   - the chocobo whistle added for `Chapt_0002_140`.
2. **Build the core** (about 1 week): catalogue file, cleaning, jump and place, rules, handshake, offline tests.
3. **Then the two mods on top, in parallel**, each in its own repo:
   - Boss Rematch: checkpoints for more bosses (0.5–2 days each), phases, the machine and menu (1–2 weeks);
   - CSP: the step menu and the first release with in-area steps only (1–2 weeks, each step checked in game).
4. **Both installed together** (handshake, one core copy), on our rig and on a bare setup, before either releases.

## Decisions for the owner

1. **Who builds the core.** Recommended: the CSP session. The catalogue, cleaning and jump are mostly its findings, and
   Boss Rematch's remaining work is per boss. Boss Rematch adds its labels, ownership map and the handshake.
2. **Where the core lives.** Recommended: its own private repo, `FFVII-Rebirth-Story-Steps`, made public when the first
   of the two mods releases. Each mod's build copies the core in.
3. **Fallback if run-time edits fail:** one shared pak for the cleaned rows. OK?
4. **First CSP release scope:** steps in each chapter's start area only, with cross-area steps later. OK?

All four were approved on 2026-11-24 ("Happy to go with your recommendations").

## After the joint game turn (2026-11-24)

Results are in CSP's report §8. They decided:
- **Cleaned rows ship as the shared pak `StoryStepsCore_P`.** Editing the loaded rows works in memory, but Lua can't
  do it: the rows are packed, not reflected objects, and their name numbers change every game start. Only a native
  writer could. The owner chose no native helper (our native helpers caused the Proton start-up trouble), so decision
  3's fallback applies. The pak touches only the `Chapter` table.
- **Placement is a teleport.** The step jump never moves the player. A teleport to the step's `Start_` point works in
  town and across the open world, and the step plays from there. It moves only the controlled character, though:
  **the other party members stay behind (open).**
- **The whistle is a known gap.** The jump ignores `AddKeyItem_Array`. A redirected reward action gave it back in
  memory, but in a pak that needs the `Action` or `Reward` table, which Junon Colosseum and No Popups replace whole.

What is built, and what is still open: `docs/CORE.md`.

## The shared pak may widen (owner, 2026-11-25: "Yes")

`StoryStepsCore_P` may now edit, besides `Chapter`: **`ChapterReset`, `StoryJump`, `DebugPartyList` and
`InitialParameter`**. These are the tables no other mod of ours replaces (Junon Colosseum and No Popups replace the
Resident `Action` and `Reward` tables, which stay out). This opens:
- the game's own location jump (branch `locjump`, core 0.2.0, `docs/LOCATION-JUMP.md`): cloned `StoryJump`,
  `ChapterReset` and `Chapter` rows started through the Chapter Select menu, for steps the party set-up strands;
  merged only after its in-game test;
- the key-item fixes (`keyitems-report-20261125.md`): the Fake Black Materia through the `ChapterReset` head rows
  (`DeleteKeyItem_Array` first), and the whistle through a whistle-only `DebugPartyList` + `InitialParameter` preset.

**Rule, checked again before each release:** no other mod of ours replaces any table this pak edits. List the tables
in every mod pak in `~mods` (and in each release archive) and compare.
