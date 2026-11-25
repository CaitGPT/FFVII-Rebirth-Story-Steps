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
    from tools import location_jump
except ImportError:
    from export import read_table
    import location_jump

ROOT = Path(__file__).resolve().parents[1]
ASSET = "DataObject/Resident/Chapter.uasset"


def load_rules(path: Path | None = None) -> dict:
    rules = json.loads((path or ROOT / "data" / "cleaning_rules.json").read_text(encoding="utf-8"))
    rules["_drop"] = [(re.compile(r"(?:%s)\Z" % d["pattern"]), d["why"]) for d in rules["drop_actions"]]
    return rules


def clean_row(row: dict, rules: dict) -> tuple[dict, list[tuple[str, str]]]:
    """The `set` block for one step row, and the dropped (action, why) pairs. Empty set = nothing to change."""
    kept, dropped = [], []
    for action in row["DebugActionIdList_Array"]:
        why = next((w for rx, w in rules["_drop"] if rx.match(action)), None)
        (dropped.append((action, why)) if why else kept.append(action))
    change: dict = {}
    for field, value in rules["set"].items():
        if row.get(field, "") not in (value, ""):
            change[field] = value
    if dropped:
        change["DebugActionIdList_Array"] = kept
    return change, dropped


def build(export: Path, rules: dict, with_location_jump: bool = True) -> tuple[dict, list[list[str]]]:
    rows, report = [], []
    for row in read_table(export / "Chapter.csv"):
        if row["Type"] != "1":
            continue
        change, dropped = clean_row(row, rules)
        if change:
            rows.append({"name": row["Name"], "set": change})
        for action, why in dropped:
            report.append([row["Name"], action, why])
        if "DebugPartyListID" in change:
            report.append([row["Name"], "DebugPartyListID=" + row["DebugPartyListID"], "debug party preset cleared"])
    tables = [{"asset": ASSET, "rows": rows}]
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
    a = p.parse_args()
    spec, report = build(a.export, load_rules(), with_location_jump=not a.no_location_jump)
    a.out.mkdir(parents=True, exist_ok=True)
    (a.out / "spec.json").write_text(json.dumps(spec, indent=1), encoding="utf-8")
    (a.out / "cleaning-report.tsv").write_text(
        "row\tremoved\twhy\n" + "".join("\t".join(r) + "\n" for r in report), encoding="utf-8")
    counts = ", ".join(f"{t['asset'].rsplit('/', 1)[-1]} {len(t['rows'])}" for t in spec["tables"])
    print(f"rows: {counts}; {len(report)} removals -> {a.out}")


if __name__ == "__main__":
    main()
