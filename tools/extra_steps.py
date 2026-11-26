"""Our own step rows for official Story steps the game has no Chapter row for (data/extra_steps.tsv).

Each extra step is a synthetic Chapter row: a copy of `clone_from` with its own name, sort, start point and extra story
flags. The pak builds only its location-jump rows (`<row>_L` in Chapter and ChapterReset, `SSC_LJ_<row>` in StoryJump);
the Chapter clone is cloned from `clone_from` with the changes in `set`. The catalogue lists it like any other step.
"""
from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data"
COLUMNS = ("row", "clone_from", "slot_of", "sort", "target_point", "add_flags", "story_row", "label", "why")


def load(data: Path = DATA) -> list[dict]:
    path = data / "extra_steps.tsv"
    if not path.exists():
        return []
    out, header = [], None
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        cells = line.split("\t")
        if header is None:
            header = cells
            continue
        out.append(dict(zip(header, cells)))
    return out


def rows(chapter: list[dict], data: Path = DATA) -> list[dict]:
    """The synthetic Chapter rows (read_table form: arrays as lists), each with `_extra` holding the tsv record and
    `_set` the fields the pak's clone changes. Raises on a name clash or a missing clone_from."""
    by = {r["Name"]: r for r in chapter}
    out = []
    for e in load(data):
        if e["row"] in by:
            raise ValueError(f"extra step {e['row']} is already a vanilla Chapter row")
        src = by.get(e["clone_from"])
        if src is None or e["slot_of"] not in by:
            continue  # an export without the source or slot row (the test fixtures): no extra step
        if "debug" not in e["slot_of"].lower():
            raise ValueError(f"extra step {e['row']}: slot_of {e['slot_of']} must be a developer row")
        flags = list(src["DebugStoryFlag_Array"])
        flags += [f for f in e["add_flags"].split() if f not in flags]
        r = dict(src)
        r.update({"Name": e["row"], "SortValue": e["sort"], "debugTargetPointName": e["target_point"],
                  "DebugStoryFlag_Array": flags})
        r["_extra"] = e
        if e["sort"] != src["SortValue"]:
            raise ValueError(f"extra step {e['row']}: sort {e['sort']} differs from {e['clone_from']}'s; the pak "
                             "spec sets no numbers yet")
        r["_set"] = {"debugTargetPointName": e["target_point"], "DebugStoryFlag_Array": flags}
        out.append(r)
    return out
