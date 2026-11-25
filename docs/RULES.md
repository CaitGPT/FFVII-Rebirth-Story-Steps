# Party and Hard rules (from Boss Rematch)

These are the rules as Boss Rematch has proven them, as of 2026-11-24. 🧪 marks what was seen in the game, 📖 what
was read from tables or saves only. Evidence is in `D:\FF7RebirthModding\TestEvidence\StoryRematch\` (folders
`2026-11-23-graft`, `-difficulty`, `-night`).

## Party

**Rule (owner, 2026-11-22 and 23):**
- Where the story fixes the party, the story's members fight, each with the player's own records: level, EXP, HP and
  MP, gear, Materia, skills and everything else for that character.
- Only members the story has brought by that point appear. Everything else the player has gained since stays theirs,
  including summons, Folio skills, later gear and limit levels ("option A, keep them all").

**Which fields follow the story** (`data/ownership.json`, `data/save_map.json`):
- the three party tables: resident 0xE0170, 0xE0730 and 0xE0CF0, 64 bytes each (member roles, front line, back line);
- party placement, 0x3C28–0x3DA0;
- the members' join flags;
- the equipment-menu release flags of members the story may not have yet, a `story_first` rule:
  `^stfComn_Release_Equipment(_\w+Change)?_(Yuffie|Caitsith|CaitSith|Cid|Vincent)$`.

**Which follow the player:** member records (resident 0x20 + n×256), weapons, gear, Materia, inventory, and every
other unclaimed byte.

**Proven** 🧪:
- **Midgardsormr** (step 2180, a post-game level 50 save grafted into a Chapter 2 checkpoint):
  - The party was the story's five: Cloud, Barret, Red XIII, Tifa and Aerith. `stfComn_Release_Equipment_Yuffie` was
    false.
  - Each member had the player's post-game max HP: 4831, 5229, 4077, 3633 and 4785.
  - The menus matched the player's own save screen by screen, except the party order, which is the story's.
  - A byte check in live memory after the load found 0 player-owned bytes differing.
- **Rude, Mythril Mine Turks** (step 3040):
  - The story's Cloud, Tifa and Aerith fought with the player's HP, MP and gear. Then the story moved on to Barret and
    Red XIII (3050), still with the player's records.
  - Again 0 player-owned bytes differed after the load.
- **Synergy rows follow the party's pairings.** A party of Cloud, Aerith and Tifa shows the same "Unlearned" rows as
  the player's own party with those three. This is the game's behaviour, not a loss.

**Not proven:**
- A guest or a lone character: Zack, or a party of one.
- A boss where the story removes a member the player usually has.
- Placement across areas with the game's own jump, which is CSP's case. Boss Rematch's grafts are placed by the
  game's load.

*Correction (CSP, 2026-11-24): the cleaned jump **does** apply the story's party through the row's own SetParty
actions (Yuffie left the party at `Chapt_0002_140`, CSP report §6); what it doesn't do is move anyone. Placement is
now a teleport to the step's start point, which moves only the controlled character (CSP report §8,
`docs/CORE.md`). The whistle is a known gap.*

**For CSP** 🧪 (its own probe, its report §6): with the step's `DebugPartyListID` cleared, `ChangeChapter(row,
Debug=true)` keeps levels, EXP, stats and gil. It does not set the story's party. It is not seen to place the party
across areas. The chocobo whistle key item is lost.

**Grafts and the stranded-party crash** (the Chapter 2 crash, `CORE.md`) 📖🧪:
- A graft can't leave a member stranded the way a jump can. It takes the checkpoint's whole placement block (resident
  0x3C28–0x3DA0), unchanged; the checkpoint is a save the game wrote itself; and the graft is loaded from the title,
  which rebuilds every location.
- Boss Rematch's `tools/strand_check.py` reads the stored positions:
  - Midgardsormr's graft: party 42–55 m from Cloud.
  - The Turks' graft: Tifa and Aerith 5–6 m away; Barret and Red XIII 137 m away (below, the mine's split party).
- Characters not in the party sit on one shared parking spot in the game's own saves, so they don't count as
  stranded.
- 🧪 Both grafted fights ended in the game's own autosave with no crash.
- The risk is in **making** a checkpoint with a jump and a teleport, then saving. That path uses the core's gather
  routes.

## Difficulty and Hard

**The value** 🧪: `EDifficultyType` takes Easy 0, Normal 1, Hard 2 and Dynamic 3 (`ADVANCE` in the code). The game
reads it with `UEndDataBaseDataBaseAPI::IsDifficulty(type)`, and every enemy AI asks `IsDifficultyHard()`. No battle
table has a Hard column: a boss's Hard version follows the live value.

**Where it is stored** 🧪: it is a system setting, not a save field. It is one byte, **`ff7rebirthcommon.sav` offset
0x30**, which leaving Options writes. The value is read at game start.
- Choosing Dynamic in Options changed `IsDifficulty` at once and wrote 0x30 = 3.
- Writing 2 into 0x30 with the game closed made `IsDifficulty` read Hard on the next start. With a graft loaded,
  Midgardsormr then had 109,114 HP against 9,365 on Easy.

**The live switch** 📖 (found offline in the Epic 1.005 exe, 2026-11-25; Boss Rematch's
`tools/live/difficulty_live.py` reads and sets it from outside the game, not tried yet):
- Every check (`IsDifficulty`, `IsDifficultyHard`) calls one native getter, `GetDifficulty(bool ignoreOverride)`
  (Epic 1.005 0x140C215E8, found by a unique byte signature):
  - `G = *global` (0x1491D8560). If `G` is null, it returns Normal.
  - If `ignoreOverride` is false and `G+0xBCA` is non-zero, it returns the byte at `G+0xBC9`. This is an
    **override** the game itself uses.
  - If the byte at 0x147039785 is set, it returns Hard (a forced-Hard flag).
  - Otherwise it returns the Options value at `[[G+0x100]+0x28]+0x30`, the in-memory copy of `common.sav` 0x30.
- The override is the switch for a rematch. It lives in memory only:
  - the player's Options value and `common.sav` are never touched;
  - a crash or restart drops it;
  - clearing it brings the player's own value back.
- Neither field is reflected, so UE4SS Lua can't set it. A mod needs a native helper.
- The game writes the override in a few places (0x14308D17B, 0x143D69606, 0x143D6A0A2, 0x143C90604). Which feature
  uses it, and so may change it during a fight, is still to see.
- Until it is tried, Hard needs the file write and a game restart.

**When Hard is unlocked** (owner, 2026-11-23: "only offer hard when unlocked"):
- **Rule:** offer Hard only when `stfComn_Release_ChapterSelect` is set in the **player's** save. Easy, Normal and
  Dynamic are always offered.
- 🧪 On a post-game save with that flag set, System > Chapter Selection > Chapter 2 > "Retain Current Quest Completion
  Data" asked "Select difficulty": Easy, Normal, Dynamic, **Hard**. The Options menu never offers Hard.
- 📖 Across the save library, that flag is set only in the post-game saves. `stfHardModeClear_01`–`14` (per-chapter
  Hard clears) are set only in a downloaded save that cleared Hard. Both are the player's in a graft.
- **Not seen:** the Chapter Select prompt on a save with the flag clear. Chapter Select is locked there, so it can't
  be opened.

**Restoring the player's difficulty:** the return ticket restores `ff7rebirthcommon.sav` byte for byte (🧪, all 28
files identical after each return). But the game reads that file before any Lua mod starts (🧪 2026-11-24), so a
rematch must never write it. Use the in-memory override above, which needs nothing restored.

**For CSP:** take the difficulty from the vanilla menu's own prompt, and never write it.
