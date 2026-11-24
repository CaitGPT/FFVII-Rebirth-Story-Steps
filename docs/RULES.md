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

## Difficulty and Hard

**The value** 🧪: `EDifficultyType` takes Easy 0, Normal 1, Hard 2 and Dynamic 3 (`ADVANCE` in the code). The game
reads it with `UEndDataBaseDataBaseAPI::IsDifficulty(type)`, and every enemy AI asks `IsDifficultyHard()`. No battle
table has a Hard column: a boss's Hard version follows the live value.

**Where it is stored** 🧪: it is a system setting, not a save field. It is one byte, **`ff7rebirthcommon.sav` offset
0x30**, which leaving Options writes. The value is read at game start.
- Choosing Dynamic in Options changed `IsDifficulty` at once and wrote 0x30 = 3.
- Writing 2 into 0x30 with the game closed made `IsDifficulty` read Hard on the next start. With a graft loaded,
  Midgardsormr then had 109,114 HP against 9,365 on Easy.

**The live switch** (without a restart): not found yet. The live value isn't stored as the raw bytes of
`common.sav` 0x2C–0x50. The next step is a differential memory scan while changing Options from Easy to Normal.
Until it is found, Hard needs the file write and a game restart.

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
files identical after each return). In memory, the rematch's value stays live until the game restarts or the live
switch sets it back. See `HANDSHAKE.md`, "The return".

**For CSP:** take the difficulty from the vanilla menu's own prompt, and never write it.
