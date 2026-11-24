"""Write the DataBuilder spec for the shared pak: every Chapter Type 1 (step) row cleaned by data/cleaning_rules.json.

    python tools/build_pak_spec.py --export <vanilla Resident CSV folder> [--out build/pak]

Writes <out>/spec.json (for tools/Build-Pak.ps1) and <out>/cleaning-report.tsv (every dropped action, per row).
Only the Chapter table is touched: no other mod of ours edits it.
"""
from __future__ import annotations

import argparse
import json
import re
from pathlib import Path

try:
    from tools.export import read_table
except ImportError:
    from export import read_table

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


def build(export: Path, rules: dict) -> tuple[dict, list[list[str]]]:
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
    return {"tables": [{"asset": ASSET, "rows": rows}]}, report


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--export", type=Path, required=True)
    p.add_argument("--out", type=Path, default=ROOT / "build" / "pak")
    a = p.parse_args()
    spec, report = build(a.export, load_rules())
    a.out.mkdir(parents=True, exist_ok=True)
    (a.out / "spec.json").write_text(json.dumps(spec, indent=1), encoding="utf-8")
    (a.out / "cleaning-report.tsv").write_text(
        "row\tremoved\twhy\n" + "".join("\t".join(r) + "\n" for r in report), encoding="utf-8")
    print(f"{len(spec['tables'][0]['rows'])} step rows changed, {len(report)} removals -> {a.out}")


if __name__ == "__main__":
    main()
