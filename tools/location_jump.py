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
from pathlib import Path

try:
    from tools.export import by_name, read_table
    from tools import story_names
except ImportError:  # run as a script
    from export import by_name, read_table
    import story_names

SUFFIX = "_L"
JUMP_PREFIX = "SSC_LJ_"
CHAPTER_ASSET = "DataObject/Resident/Chapter.uasset"
JUMP_ASSET = "DataObject/Resident/StoryJump.uasset"
RESET_ASSET = "DataObject/Resident/ChapterReset.uasset"


def plan(export: Path) -> list[dict]:
    """One record per step that can take a location jump, in pak (and menu) order:
    {step, row, jump_row, chapter, jump_from, location, menu_index, flag}."""
    if not (export / "ChapterReset.csv").exists():
        return []  # an export without ChapterReset (older fixtures): no location-jump rows
    chapter = read_table(export / "Chapter.csv")
    rows = by_name(chapter)
    jumps = read_table(export / "StoryJump.csv")
    resets = {r["Name"] for r in read_table(export / "ChapterReset.csv")}
    by_chapter = {}
    for j in jumps:
        if re.search(r"Ch(\d+)$", j["Name"]):
            by_chapter[j["ChapterID"]] = j
    out = []
    for r in sorted((r for r in chapter if r["Type"] == "1"), key=lambda r: (int(r["SortValue"] or 0), r["Name"])):
        parent = r["RefMainChapterID"]
        j = by_chapter.get(parent)
        point = r["debugTargetPointName"]
        if not j or point in ("", "None") or parent not in resets:
            continue
        name = r["Name"] + SUFFIX
        if name in rows or name in resets:
            raise ValueError(f"{name} already exists in the vanilla tables")
        out.append({
            "step": r["Name"], "row": name, "jump_row": JUMP_PREFIX + r["Name"], "chapter": parent,
            "jump_from": j["Name"], "location": r["ShowFilterLocationId"] or j["LocationId"],
            "menu_index": len(jumps) + len(out), "flag": check_flag(r, rows.get(parent)),
        })
    # The cell and the right-hand panel show the step's own name, summary and picture (tools/story_names.py),
    # where the Story tables name it; otherwise the chapter's, as the cloned row has.
    names = {}
    if (export.parent / "Resident" / "StoryResident.csv").exists() and export.name == "Resident":
        names = story_names.plan(export.parent, [p["step"] for p in out])
    for p in out:
        n = names.get(p["step"], {})
        p.update({"story_row": n.get("story_row", ""), "title_id": n.get("title_id", ""),
                  "desc_id": n.get("desc_id", ""), "image": n.get("image", "")})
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
    for p in plan(export):
        chapter_rows.append({"name": p["row"], "cloneFrom": p["step"], "set": dict(cleaned.get(p["step"], {}))})
        shown = {"ChapterID": p["row"], "LocationId": p["location"]}
        if p.get("title_id"):
            shown.update({"TitleTextID": p["title_id"], "ChapterInfo": p["desc_id"], "BillboardImage": p["image"]})
        jump_rows.append({"name": p["jump_row"], "cloneFrom": p["jump_from"], "set": shown})
        reset_rows.append({"name": p["row"], "cloneFrom": p["chapter"], "set": {}})
    return chapter_rows, jump_rows, reset_rows
