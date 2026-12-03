# Data from Boss Rematch

These files are copied unchanged from Boss Rematch (`FFVII-Rebirth-Story-Rematch`, commit `4d326ec`, 2026-11-24).
Once this branch is merged, these copies are the source. Boss Rematch's own copies stay until its build takes them
from the core. All offsets are for Epic 1.005 saves (23,381,104 bytes).

| File | What it is | Status |
| --- | --- | --- |
| `step_labels.tsv` | Every story row in `Chapter.csv` (369 rows and two comment lines) with our English label, translated from the developers' Japanese boot-menu labels. Notes: `boss` (a story boss fight follows), `debug` (the developers' test variant), `unconnected` / `do-not-run` (the developers' own warnings). Columns: row, label, note. | All story rows are labelled; Boss Rematch's `tools/steps.py check` verifies this against the export. |
| `ownership.json` | Who owns each story flag (`StoryFlag.csv`, 11,986 rows) and each resident work row in a graft: `player` keeps the player's value, `story` takes the checkpoint's. Regexes match the row `Name`. `story_first` rules are checked first and force the checkpoint's value; then `player`; then `default`. | Proven for two bosses: Midgardsormr (2180) and Rude (3040). In both, a byte check after load found 0 player-owned bytes differing from the player's save. Rule families not met at those two points are classified by name only. |
| `save_map.json` | Layout of a save for grafts. It has two resident copies: file 0x10 (current) and 0x771140 (the older snapshot). Inside a copy, `resident_story_ranges` are **resident** offsets (file offset − 0x10, or − 0x771140 for the second copy). `resident_fields` gives where the story flags (0x448AC, one bit per `UniqueIndex`, least significant bit first) and resident work (0x32AE0, u32 per row) start. `sections` are **file** ranges taken whole from the named source. | `status` per entry: `read` = from tables, notes or byte comparisons; `tried` = seen in the game; `guess` = still to be proven. |

## Facts the files rely on

- **Step counter:** `rswChapterProgress` is resident work row 38: resident 0x32AE0 + 38×4, file 0x32B88. Its value is
  the step's `SortValue` in `Chapter.csv`, for example 2180 at Midgardsormr and 3040 at the Mythril Mine Turks.
- **Party member records:** resident 0x20 + n×256. Placement block: 0x3C28–0x3DA0. Party tables: 0xE0170, 0xE0730 and
  0xE0CF0, 64 bytes each. Inventory: 0x4FA5C + n×32 (slot id 100000+n, item `UniqueId`, count, acquisition stamp).
  Weapons: 0xB3A40. Materia: 0xBFA58.
- **Taken from the checkpoint, because they are world state:**
  - the per-area list at 0xE2D50–0xE3D50: 512 × (u32 area hash, u32 state 2/3), padded with (0, −1);
  - the save-spot fields at 0x3DA8–0x3DB0;
  - `stfMg_CTH_*`.

  When these were left as the player's, the game paid area rewards again at load (two Chocobo Feathers).
- **Rewritten by the game at load** (runtime values, owned by neither side): flag bits 16238, 16240, 16245 and 16255 (no
  `StoryFlag.csv` row), the counter at 0xE1F74, 0xE3FC7–0xE3FC9, 0x48FE0 and 0x4960C. A "set-up unchanged" check must
  ignore them.

## Use in a "set-up unchanged" check (both mods)

To compare a save, or a live resident buffer, with the player's own save:

1. Take every byte of each resident copy.
2. Drop the `resident_story_ranges`.
3. Drop the story-owned flag bits and resident work rows (by `ownership.json`).
4. Drop the runtime bytes above.

Every remaining byte must be equal. Boss Rematch's `tools/live/memcheck.py` does this against live memory. It is a
development tool and goes to the harness by PR, not into the core.

## Groundwork for the in-game checks (2026-11-25)

Generated offline by `tools/party_setup.py` and `tools/run_plan.py` (method in [docs/GROUNDWORK.md](../docs/GROUNDWORK.md)).
Candidates for the game run, never facts; the core reads only `gather.tsv`.

| File | What it is |
| --- | --- |
| `party_setup.tsv` | Per step: party action, start level and area, where a jump leaves each member and where the previous step left them, `strand` / `watch` / `left_behind`, the route |
| `party_placement.tsv` | Per step and member: AI state, its table, who set it, point, distance from the start, whether the table stays loaded |
| `gather_proposals.tsv` | Per step: proposed route, confidence, guard note, whether `asc0001_Party_Init` would do instead, reason |
| `start_points_layout.tsv` | Start points with no in-game coordinates, placed from the level layout export |
| `hard_groups.tsv` | Temple, other-level, interior and unread-point steps: the placement each needs, unusual actions, key items |
