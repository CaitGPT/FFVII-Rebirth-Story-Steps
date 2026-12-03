"""Write the DataBuilder spec for the shared pak: every Chapter Type 1 (step) row cleaned by data/cleaning_rules.json,
and the rows the game's own location jump needs per step (tools/location_jump.py).

    python tools/build_pak_spec.py --export <vanilla Resident CSV folder> [--out build/pak] [--no-location-jump]

Writes <out>/spec.json (for tools/Build-Pak.ps1) and <out>/cleaning-report.tsv (every dropped action, per row).
Tables touched: Chapter (cleaned rows and `<step>_L` clones), StoryJump and ChapterReset (new rows only, for the
location jump). No other mod of ours edits these three; none touches Action or Reward here.
"""
from __future__ import annotations

import argparse
import json
import re
from pathlib import Path

try:
    from tools.export import read_table
    from tools import location_jump, row_fixes
except ImportError:
    from export import read_table
    import location_jump
    import row_fixes

ROOT = Path(__file__).resolve().parents[1]
ASSET = "DataObject/Resident/Chapter.uasset"

# The chocobo whistle (known gap "whistle"): Chapter 2's reset removes it and a step jump doesn't give it back. Lua
# can't grant key items, but the core's ChangeChapter(step, Debug=true) applies the row's debug party preset. So the
# whistle steps get a preset of their own that only gives the whistle: a DebugPartyList row naming one new
# InitialParameter group, whose one row is a copy of the "give everything" group's whistle row. No mod of ours
# replaces DebugPartyList or InitialParameter (owner, 2026-11-25).
# DEAD END (2026-11-26, Evidence-20261126b W140): applying the preset reset the whole profile: gil 6,746 -> 0 and every
# member's stats to base values (the setup object resets before it gives). Off by default; kept for the record.
WHISTLE_PRESET = "SSC_Whistle"
WHISTLE_GROUP = 9100
WHISTLE_FLAG = "stfComn_Release_ChocoboMount"
PRESET_ASSET = "DataObject/Resident/DebugPartyList.uasset"
INIT_ASSET = "DataObject/Resident/InitialParameter.uasset"


def load_rules(path: Path | None = None) -> dict:
    rules = json.loads((path or ROOT / "data" / "cleaning_rules.json").read_text(encoding="utf-8"))
    rules["_drop"] = [(re.compile(r"(?:%s)\Z" % d["pattern"]), d["why"]) for d in rules["drop_actions"]]
    return rules


def _drop_why(rules: dict, action: str) -> str | None:
    return next((w for rx, w in rules["_drop"] if rx.match(action)), None)


def _expand(action: str, rules: dict, seen: frozenset = frozenset()) -> tuple[list[str], list[tuple[str, str]]]:
    """One DebugActionIdList entry with the drop rules applied inside action groups too. A group that holds a dropped
    action (at any depth) is replaced by its members minus that action; any other entry is kept as it is. 2026-12-03
    (STATE-DIFF-AUDIT.md F1): actCmn_CardDeckInit_0 sits inside acgCmn_SetFlag_Debug_Ch03..Ch14, so the top-level rule
    missed it in 115 of 137 steps (it runs on saves without stfCmn_FF7RemakeCleared: the starter deck). Groups carry no
    condition of their own (ActionGroup has only its member list), so naming the members is the same as naming the
    group."""
    why = _drop_why(rules, action)
    if why:
        return [], [(action, why)]
    members = rules.get("_groups", {}).get(action)
    if not members or action in seen:
        return [action], []
    kept, dropped = [], []
    for m in members:
        k, d = _expand(m, rules, seen | {action})
        kept += k
        dropped += [(f"{action}/{a}", w) for a, w in d]
    return ([action], []) if not dropped else (kept, dropped)


def clean_row(row: dict, rules: dict) -> tuple[dict, list[tuple[str, str]]]:
    """The `set` block for one step row, and the dropped (action, why) pairs. Empty set = nothing to change."""
    kept, dropped = [], []
    for action in row["DebugActionIdList_Array"]:
        k, d = _expand(action, rules)
        kept += k
        dropped += d
    change: dict = {}
    for field, value in rules["set"].items():
        if row.get(field, "") not in (value, ""):
            change[field] = value
    if dropped:
        change["DebugActionIdList_Array"] = kept
    # Per-row corrections where the developers' row doesn't match its place in the story (data/cleaning_rules.json
    # row_fixes; tools/row_fixes.py).
    flags = list(row.get("DebugStoryFlag_Array") or [])
    fixed_actions, fixed_flags = row_fixes.apply(rules, row.get("Name", ""), kept, flags)
    if fixed_actions != kept:
        change["DebugActionIdList_Array"] = fixed_actions
    if fixed_flags != flags:
        change["DebugStoryFlag_Array"] = fixed_flags
    return change, dropped


def build(export: Path, rules: dict, with_location_jump: bool = True,
          with_whistle: bool = False) -> tuple[dict, list[list[str]]]:
    rows, report = [], []
    if (export / "ActionGroup.csv").exists():  # drop rules reach inside groups (_expand)
        rules = dict(rules, _groups={g["Name"]: g["ActionGroupLIst_Array"] for g in read_table(export / "ActionGroup.csv")})
    for row in read_table(export / "Chapter.csv"):
        if row["Type"] != "1":
            continue
        change, dropped = clean_row(row, rules)
        if with_whistle and row["RefMainChapterID"] == "Chapt_0002" and WHISTLE_FLAG in row["DebugStoryFlag_Array"]:
            change["DebugPartyListID"] = WHISTLE_PRESET
            report.append([row["Name"], "DebugPartyListID=" + WHISTLE_PRESET, "whistle preset (the whistle gap)"])
        if change:
            rows.append({"name": row["Name"], "set": change})
        for action, why in dropped:
            report.append([row["Name"], action, why])
        if change.get("DebugPartyListID") == "None":
            report.append([row["Name"], "DebugPartyListID=" + row["DebugPartyListID"], "debug party preset cleared"])
    tables = [{"asset": ASSET, "rows": rows}]
    if with_whistle:
        tables += [{"asset": PRESET_ASSET, "rows": [{"name": WHISTLE_PRESET, "cloneFrom": "DEBUG_GROUP_Shiva",
                                                     "set": {"InitParamGroupID_Array": [WHISTLE_GROUP]}}]},
                   {"asset": INIT_ASSET, "rows": [{"name": f"InitParam_{WHISTLE_GROUP}_0",
                                                   "cloneFrom": "InitParam_999_1057", "set": {}}]}]
    if with_location_jump:
        clones, jumps, resets = location_jump.spec_tables(export, {r["name"]: r["set"] for r in rows})
        rows.extend(clones)
        tables += [{"asset": location_jump.JUMP_ASSET, "rows": jumps},
                   {"asset": location_jump.RESET_ASSET, "rows": resets}]
    return {"tables": tables}, report


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--export", type=Path, required=True)
    p.add_argument("--out", type=Path, default=ROOT / "build" / "pak")
    p.add_argument("--no-location-jump", action="store_true", help="only the cleaned Chapter rows (core 0.1.6 pak)")
    p.add_argument("--whistle", action="store_true", help="with the whistle preset (dead end: it resets the profile)")
    a = p.parse_args()
    spec, report = build(a.export, load_rules(), with_location_jump=not a.no_location_jump,
                         with_whistle=a.whistle)
    a.out.mkdir(parents=True, exist_ok=True)
    (a.out / "spec.json").write_text(json.dumps(spec, indent=1), encoding="utf-8")
    (a.out / "cleaning-report.tsv").write_text(
        "row\tremoved\twhy\n" + "".join("\t".join(r) + "\n" for r in report), encoding="utf-8")
    counts = ", ".join(f"{t['asset'].rsplit('/', 1)[-1]} {len(t['rows'])}" for t in spec["tables"])
    print(f"rows: {counts}; {len(report)} removals -> {a.out}")


if __name__ == "__main__":
    main()
