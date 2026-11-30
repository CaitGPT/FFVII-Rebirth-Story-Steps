"""The rows the game's own location jump needs for each step (Chapter Select's path), shared by the pak spec and the
catalogue so both agree on the menu index.

Vanilla Chapter Select (Epic 1.005, read in the disassembly 2026-11-25, see docs/LOCATION-JUMP.md):
- the menu reads every StoryJump row name into a list (no filter) and shows one cell per row;
- a pressed cell opens the vanilla prompts (keep progress / reset, difficulty), then, behind the game's fade and
  loading screen, requests a location jump to the row's `LocationId` with the row's `ChapterID`, `selectChapter`
  set, and no target point: the player lands at the Chapter row's `debugTargetPointName`;
- `ChangeChapter(..., selectChapter=true)` resets through the ChapterReset row named like the chapter.

So each step gets three rows (as in the CSP probe LJ1):
- `Chapter` `<step>_L`: a clone of the cleaned step row (same sort and start point). A clone because ChapterReset
  already uses step-like names (`Chapt_0002_120`) as positions in Chapter 2's reset chain;
- `ChapterReset` `<step>_L`: a clone of the chapter's chain head (a full vanilla chapter reset);
- `StoryJump` `SSC_LJ_<step>`: a clone of the chapter's StoryJump row with `ChapterID = <step>_L` and the step's level.

New StoryJump rows are appended after the 14 vanilla ones in this order (seen with DataBuilder: LJ1's clone is
row 14), so `menu_index` is 14 + position. The core checks at run time that progress lands on the step's sort.
No other mod of ours edits StoryJump or ChapterReset; none edits Chapter.
"""
from __future__ import annotations

import re
import zlib
from pathlib import Path

try:
    from tools.export import by_name, read_table
    from tools import extra_steps, story_names
except ImportError:  # run as a script
    from export import by_name, read_table
    import extra_steps
    import story_names

SUFFIX = "_L"
JUMP_PREFIX = "SSC_LJ_"
CHAPTER_ASSET = "DataObject/Resident/Chapter.uasset"
JUMP_ASSET = "DataObject/Resident/StoryJump.uasset"
RESET_ASSET = "DataObject/Resident/ChapterReset.uasset"
MAX_JUMP_ROWS = 388  # 14 vanilla + 374: the most seen working. The "389th row" crash was the missing Chapter row (see
# spec_tables); kept as a cap until a 389th row is tried in the game.


def plan(export: Path) -> list[dict]:
    """One record per step that can take a location jump, in pak (and menu) order:
    {step, row, jump_row, chapter, jump_from, location, menu_index, flag}."""
    if not (export / "ChapterReset.csv").exists():
        return []  # an export without ChapterReset (older fixtures): no location-jump rows
    chapter = read_table(export / "Chapter.csv")
    rows = by_name(chapter)
    jumps = read_table(export / "StoryJump.csv")
    reset_rows = {r["Name"]: r for r in read_table(export / "ChapterReset.csv")}
    resets = set(reset_rows)
    gives = reset_gives()
    by_chapter = {}
    for j in jumps:
        if re.search(r"Ch(\d+)$", j["Name"]):
            by_chapter[j["ChapterID"]] = j
    out = []
    # Our own steps (data/extra_steps.tsv) take the slot of a developer row (`slot_of`): that row gets no location-jump
    # rows and the step takes its menu index, so no other step's index moves and the table sizes stay the same. (The
    # crash first blamed on a 389th StoryJump row was a missing Chapter row, fixed in spec_tables.)
    extras = {r["_extra"]["slot_of"]: r for r in extra_steps.rows(chapter)}
    vanilla = sorted((r for r in chapter if r["Type"] == "1"), key=lambda r: (int(r["SortValue"] or 0), r["Name"]))
    for r in vanilla:
        r = extras.pop(r["Name"], r)
        parent = r["RefMainChapterID"]
        j = by_chapter.get(parent)
        point = r["debugTargetPointName"]
        if not j or point in ("", "None") or parent not in resets:
            continue
        name = r["Name"] + SUFFIX
        if name in rows or name in resets:
            raise ValueError(f"{name} already exists in the vanilla tables")
        rec = {
            "step": r["Name"], "row": name, "jump_row": JUMP_PREFIX + r["Name"], "chapter": parent,
            "jump_from": j["Name"], "location": r["ShowFilterLocationId"] or j["LocationId"],
            "menu_index": len(jumps) + len(out), "flag": check_flag(r, rows.get(parent)),
        }
        if "_extra" in r:
            rec.update({"clone_from": r["_extra"]["clone_from"], "extra_set": r["_set"],
                        "story_override": r["_extra"]["story_row"]})
        # Key items the chapter's reset removes but the step must hold (the chocobo whistle): the clone of the reset
        # gives them back, as later chapters' resets do (Chapt_0003's ResetItemID_Array).
        give = [item for flag, items in gives.get(parent, {}).items() if flag in r["DebugStoryFlag_Array"]
                for item in items]
        head = reset_rows[parent]
        if give and "Item_Array" in head:  # (the test fixtures' ChapterReset has no item lists)
            rec["reset_set"] = {
                "Item_Array": [i for i in head["Item_Array"] if i not in give],
                "ResetItemID_Array": list(head["ResetItemID_Array"]) + give,
                "ResetItemCount_Array": list(head["ResetItemCount_Array"]) + ["1"] * len(give),
            }
            rec["gives"] = give
        out.append(rec)
    if extras:
        raise ValueError(f"extra steps whose slot_of row has no location-jump slot: {sorted(extras)}")
    if len(jumps) + len(out) > MAX_JUMP_ROWS:
        raise ValueError(f"{len(jumps) + len(out)} StoryJump rows; the game crashes past {MAX_JUMP_ROWS}")
    # The cell and the right-hand panel show the step's own name, summary and picture (tools/story_names.py),
    # where the Story tables name it; otherwise the chapter's, as the cloned row has.
    names = {}
    if (export.parent / "Resident" / "StoryResident.csv").exists() and export.name == "Resident":
        names = story_names.plan(export.parent, [p["step"] for p in out],
                                 overrides={p["step"]: p["story_override"] for p in out if p.get("story_override")})
    pictures = picture_overrides()
    for p in out:
        n = names.get(p["step"], {})
        p.update({"story_row": n.get("story_row", ""), "title_id": n.get("title_id", ""),
                  "desc_id": n.get("desc_id", ""), "image": pictures.get(p["step"]) or n.get("image", "")})
    return out


def picture_overrides(path: Path | None = None) -> dict[str, str]:
    """data/step_pictures.tsv: step -> the billboard its row shows instead of the Story picture. Chapter Select Plus
    ships these (ChapterSelectPlus_P: each step's Story picture in Chapter Select's faded circle, owner 2026-11-30); the
    rows are only ever seen on its steps page."""
    path = path or Path(__file__).resolve().parents[1] / "data" / "step_pictures.tsv"
    if not path.exists():
        return {}
    out = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            step, picture = line.split("	")[:2]
            out[step] = picture
    return out


def reset_gives(path: Path | None = None) -> dict[str, dict[str, list[str]]]:
    """chapter -> {story flag -> key items}: from data/cleaning_rules.json's known gaps with `location_reset_gives`
    (a step whose debug flags carry the flag gets the items from its own ChapterReset clone)."""
    import json
    rules = json.loads((path or Path(__file__).resolve().parents[1] / "data" / "cleaning_rules.json")
                       .read_text(encoding="utf-8"))
    out: dict[str, dict[str, list[str]]] = {}
    for gap in rules.get("known_gaps", []):
        if gap.get("location_reset_gives"):
            for c in gap.get("chapters", []):
                out.setdefault(c, {})[gap["steps_with_flag"]] = list(gap["location_reset_gives"])
    return out


def check_flag(step: dict, parent: dict | None) -> str:
    """A story flag the step's debug set raises and its chapter start doesn't: the last one in the step's list.
    After the step state is applied, the flag being set is the core's sign that it took (reported, not enforced)."""
    base = set(parent["DebugStoryFlag_Array"]) if parent else set()
    for flag in reversed(step["DebugStoryFlag_Array"]):
        if flag not in base:
            return flag
    return ""


def spec_tables(export: Path, cleaned: dict[str, dict]) -> tuple[list[dict], list[dict], list[dict]]:
    """The Chapter clone rows, the StoryJump rows and the ChapterReset rows. `cleaned` maps a step to the `set`
    block the cleaning gave it (the clone gets the same, so it is cleaned too)."""
    chapter_rows, jump_rows, reset_rows = [], [], []
    # Each Chapter clone gets its own UniqueIndex: vanilla's are all distinct, and a clone kept its source's (offline
    # review 2026-11-26, D:\AgentWork\story-steps-core-notes\core-pak-hang-2026-11-26.md: a candidate cause of a
    # save-load hang; Abandoned Dock, a second clone of Chapt_0002_100, made a third copy and crashed its jump).
    used = {int(r["UniqueIndex"]) for r in read_table(export / "Chapter.csv") if r.get("UniqueIndex")}

    def fresh_index(name: str) -> int:
        v = zlib.crc32(name.encode("ascii")) & 0x7FFFFFFF
        while v in used or v == 0:
            v = (v + 1) & 0x7FFFFFFF
        used.add(v)
        return v

    for p in plan(export):
        src = p.get("clone_from", p["step"])
        chapter_rows.append({"name": p["row"], "cloneFrom": src,
                             "set": {**cleaned.get(src, {}), **p.get("extra_set", {}),
                                     "UniqueIndex": fresh_index(p["row"])}})
        if "clone_from" in p:
            # Our own step also needs a Chapter row under its own name: after the location jump the core applies the
            # step's state with ChangeChapter(<step>, Debug=true). Without it the game looked up a missing row and
            # crashed (ff7rebirth_+257b31f, five times, 2026-11-26; traced in the disassembly by the pak-hang review).
            chapter_rows.append({"name": p["step"], "cloneFrom": src,
                                 "set": {**cleaned.get(src, {}), **p.get("extra_set", {}),
                                         "UniqueIndex": fresh_index(p["step"])}})
        shown = {"ChapterID": p["row"], "LocationId": p["location"]}
        if p.get("title_id"):
            shown.update({"TitleTextID": p["title_id"], "ChapterInfo": p["desc_id"], "BillboardImage": p["image"]})
        jump_rows.append({"name": p["jump_row"], "cloneFrom": p["jump_from"], "set": shown})
        reset_rows.append({"name": p["row"], "cloneFrom": p["chapter"], "set": dict(p.get("reset_set", {}))})
    return chapter_rows, jump_rows, reset_rows
