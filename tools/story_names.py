"""The game's own name, description and picture for each Chapter row's story step (owner, 2026-11-26: Chapter Select
Plus shows steps by their official names, with the Story menu's description and picture).

Source (read-only exports, never shipped): the Story tables (`Resident/StoryResident.csv` and the per-area
`Field/<area>/Story.csv`). A Story row has `ItemName` (title text id), `Description` (text id), `ImageName` (a
billboard texture, the same kind as StoryJump's `BillboardImage`), `ParentID`, `StoryType` (1 chapter, 2 step,
4 sub-step, 5 side item), `StoryIndex`, `CompleteStatus` (1: the "completed" twin) and `StoryProgressFlagID`.

A Chapter row doesn't name its Story row. The link is the story flags its actions raise: its `DebugActionIdList`
(actions and action groups, expanded) and its `ObjectIDList` AssignStateChange branches' StateChange
`EnterActionList`, plus `DebugStoryFlag`. A Story step or sub-step is current when its progress flag is among them
and no completed twin of the same title is. (Method found 2026-11-26 by a read-only review; 268 of 366 rows resolve.)

The mod ships text ids and texture names only; the game draws its own text and pictures.
"""
from __future__ import annotations

import csv
import re
from pathlib import Path

try:
    from tools import row_fixes
except ImportError:  # run as a script
    import row_fixes

csv.field_size_limit(1 << 30)
STORY_COLUMNS = ("ItemName", "Description", "ImageName", "ParentID", "StoryIndex", "StoryType", "StoryProgressFlagID",
                 "CompleteStatus")


def _rows(path: Path):
    with open(path, encoding="utf-8", errors="replace", newline="") as f:
        r = csv.reader(f)
        h = next(r)
        for row in r:
            yield h, row


def _between(h: list[str], row: list[str], start: str, end: str) -> list[str]:
    return [x for x in row[h.index(start) + 1:h.index(end)] if x]


def load(root: Path) -> tuple[dict, dict, dict, dict, dict, dict]:
    """root: the export folder holding Resident/ and Field/<area>/."""
    story: dict[str, dict] = {}
    for p in [root / "Resident" / "StoryResident.csv"] + sorted(root.glob("Field/*/Story.csv")):
        if not p.exists():
            continue
        for h, row in _rows(p):
            d = dict(zip(h, row))
            story.setdefault(d["Name"], {}).update({k: d.get(k, "") for k in STORY_COLUMNS})
    act, acg = {}, {}
    for p in list(root.glob("*/Action.csv")) + list(root.glob("Field/*/Action.csv")):
        for _, row in _rows(p):
            act[row[1]] = [x for x in row[2:] if x.startswith("stf")]
    for p in list(root.glob("*/ActionGroup.csv")) + list(root.glob("Field/*/ActionGroup.csv")):
        for _, row in _rows(p):
            acg[row[1]] = [x for x in row[2:] if x]
    asc, asc_br, enter = {}, {}, {}
    for p in list(root.glob("Field/*/AssignStateChange.csv")) + list(root.glob("Resident/AssignStateChange.csv")):
        for _, row in _rows(p):
            toks = [x for x in row[2:] if x and x != "0    | "]
            if "#" in row[1]:
                asc[row[1]] = toks
            else:
                asc_br.setdefault(row[1], []).extend(x for x in toks if "#" in x)
    for p in list(root.glob("Field/*/StateChange.csv")) + list(root.glob("Resident/StateChange.csv")):
        for h, row in _rows(p):
            enter.setdefault(row[1], []).extend(_between(h, row, "EnterActionList_Array", "Animation_Array"))
    return story, act, acg, asc, asc_br, enter


def current_story_rows(root: Path, objects: bool = True) -> dict[str, list[str]]:
    """Chapter row -> its current Story steps and sub-steps (Story row names), by StoryIndex.

    objects=False reads only the row's own debug actions and flags (the state a jump arrives in); objects=True adds
    the flags its scene objects raise when they enter a state, which can happen later in the step."""
    story, act, acg, asc, asc_br, enter = load(root)
    flag2story: dict[str, list[str]] = {}
    for n, r in story.items():
        if r["StoryProgressFlagID"]:
            flag2story.setdefault(r["StoryProgressFlagID"], []).append(n)

    def expand(name, seen):
        if name in seen:
            return []
        seen.add(name)
        if name in acg:
            return [f for x in acg[name] for f in expand(x, seen)]
        return list(act.get(name, []))

    fixes = row_fixes.load()
    out = {}
    for h, row in _rows(root / "Resident" / "Chapter.csv"):
        name = row[1]
        if not re.match(r"^Chapt_\d{4}_", name):
            continue
        acts, dflags = row_fixes.apply(fixes, name, _between(h, row, "DebugActionIdList_Array", "DebugStoryFlag_Array"),
                                       _between(h, row, "DebugStoryFlag_Array", "RaiseStoryFlag_Array"))
        flags = set(dflags)
        for a in acts:
            flags |= set(expand(a, set()))
        for tok in (_between(h, row, "ObjectIDList_Array", "AttributeNameList_Array") if objects else []):
            for br in asc_br.get(tok, []):
                for sc in asc.get(br, []):
                    for a in enter.get(sc, []):
                        flags |= set(expand(a, set()))
        setrows = {sn for f in flags for sn in flag2story.get(f, [])}
        active = []
        for sn in setrows:
            s = story[sn]
            if s["StoryType"] not in ("2", "4") or s["CompleteStatus"] == "1":
                continue
            sib = [o for o in setrows if story[o]["ParentID"] == s["ParentID"] and story[o]["ItemName"] == s["ItemName"]]
            if any(story[o]["CompleteStatus"] == "1" for o in sib):
                continue
            if any(story[o]["CompleteStatus"] != "1" and int(story[o]["StoryIndex"] or 0) > int(s["StoryIndex"] or 0)
                   for o in sib):
                continue
            active.append(sn)
        out[name] = sorted(active, key=lambda n: (story[n]["StoryType"], int(story[n]["StoryIndex"] or 0), n))
    out["__story__"] = story  # type: ignore[assignment]
    return out


def plan(root: Path, rows_in_order: list[str], overrides: dict[str, str] | None = None) -> dict[str, dict]:
    """For each Chapter row (in the order the menu shows them): {story_row, title_id, desc_id, image}. The step's own
    Story row, or, where an earlier row of the same chapter already shows that step and this row has exactly one
    current sub-step, the sub-step's. Rows with no current step are left out."""
    # The step the jump arrives in, by the row's own debug flags; the scene objects' flags only where those name
    # none. Seen 2026-11-26 (Evidence-20261126d): at Chapt_0004_050 and 060 the game showed the objective of the
    # row's own flags (Step080, Step093); with the objects' flags the page named the next step (Step090, Step095).
    cur = current_story_rows(root)
    arrival = current_story_rows(root, objects=False)
    story = cur.pop("__story__")  # type: ignore[arg-type]
    arrival.pop("__story__", None)
    out, shown = {}, set()
    for row in rows_in_order:
        active = arrival.get(row) or cur.get(row) or []
        steps = [n for n in active if story[n]["StoryType"] == "2"]
        subs = [n for n in active if story[n]["StoryType"] == "4"]
        pick = steps[0] if steps else (subs[0] if subs else None)
        if overrides and row in overrides:
            pick = overrides[row]  # our own steps (data/extra_steps.tsv) name their Story row
        if pick is None:
            continue
        chapter = row[:10]
        title = story[pick]["ItemName"]
        if (chapter, title) in shown and len(subs) == 1:
            pick = subs[0]
        shown.add((chapter, title))
        s = story[pick]
        # The Story menu shows a step's summary and picture from its completed twin (CompleteStatus 1, same parent
        # and title: "..._990_d", "Now that he is prepared for the long road ahead..."); its own Description is the
        # short objective. Seen in the owner's Story menu screenshots, 2026-11-26.
        twin = next((story[o] for o in sorted(story) if story[o]["CompleteStatus"] == "1"
                     and story[o]["ParentID"] == s["ParentID"] and story[o]["ItemName"] == s["ItemName"]), None)
        out[row] = {"story_row": pick, "title_id": s["ItemName"],
                    "desc_id": (twin or s)["Description"] or s["Description"],
                    "image": (twin or s)["ImageName"] or s["ImageName"]}
    return out
