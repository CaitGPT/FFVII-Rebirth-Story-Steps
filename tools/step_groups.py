"""Sort Chapter Select Plus's steps by what makes them differ, so each kind of step can be checked once.

    python tools/step_groups.py --export <vanilla CSV root (the folder holding Resident/ and Field/)> \
        --steps <CSP checkout>/ChapterSelectPlus/steps.tsv

For every offered step it records the kinds of action its cleaned row runs (action groups expanded through
ActionGroup.csv, each action's Type from the Action tables), what the cleaning removed, signs of a story sequence or
action limit at its start, the kind of start point, and anything unusual. Steps with the same profile form a group.
Writes data/step_groups.tsv. Reading of action types (from names in the tables; "?" where unclear):
  202 story flags, 12 resident/location work (music, counters), 221 scene layer, 4 NPC/object position,
  57 party-set lock, 15 set the party, 206 affection display, 248 random crowd reset, 107 map reveal,
  0 play an event/cinema, 216/217 streaming volume load/unload, 218 streaming pause, 222 vehicle start (Tiny Bronco),
  31 trigger move (Cid's Bronco), 277 position of a past scene's character, 279 party refresh, 5 wait until stable,
  28 reward (an item given), 207 action limit (forced walk / camera hold; none seen in the offered rows).
"""
from __future__ import annotations

import argparse
import csv
import glob
import os
import re
from collections import Counter, defaultdict
from pathlib import Path

try:
    from tools.export import read_table
    from tools.build_pak_spec import clean_row, load_rules
except ImportError:
    from export import read_table
    from build_pak_spec import clean_row, load_rules

ROOT = Path(__file__).resolve().parents[1]
COMMON = {"202", "12", "221", "4", "57", "15", "206", "248", "107"}
TYPE_NAMES = {"0": "cinema", "216": "streaming_load", "217": "streaming_unload", "218": "streaming_pause",
              "222": "vehicle_start", "31": "trigger_move", "277": "past_scene_position", "279": "party_refresh",
              "5": "wait_stable", "28": "reward", "207": "action_limit"}
TOWN = re.compile(r"^(Kalm|Junon|Under Junon|Side Junon|Corel|Gongaga village|Nibelheim|Costa|Cosmo|Arrival at the Gi|"
                  r"Night, before|To the seminar|Before the observatory|Just before reporting)", re.I)
VEHICLE = re.compile(r"bronco|boat|ship|buggy|airport|landing|carriage|ropeway|minecart|train|sea area", re.I)
BOSS_WORD = re.compile(r"\b(boss|fight|battle|before .*(Gi Nattak|Gigatrice))", re.I)
COLUMNS = ["row", "chapter_no", "sort", "group", "outlier", "check", "start_kind", "party", "action_kinds",
           "unusual", "removed", "limit_signs", "flags", "world_sets", "label"]


def load_actions(export: Path):
    actions, groups = {}, {}
    for f in glob.glob(str(export / "**" / "Action.csv"), recursive=True):
        for r in read_table(Path(f)):
            actions.setdefault(r["Name"], r.get("Type", "?"))
    for f in glob.glob(str(export / "**" / "ActionGroup.csv"), recursive=True):
        for r in read_table(Path(f)):
            members = [x for k, v in r.items() if k.endswith("_Array") and isinstance(v, list) for x in v]
            groups.setdefault(r["Name"], members)
    return actions, groups


def expand(name, groups, seen=None, depth=0):
    seen = set() if seen is None else seen
    if name in seen or depth > 8:
        return []
    seen.add(name)
    if name in groups:
        out = []
        for m in groups[name]:
            out += expand(m, groups, seen, depth + 1)
        return out
    return [name]


def profile(step: dict, row: dict, actions, groups, rules, notes: dict) -> dict:
    change, dropped = clean_row(row, rules)
    kept = change.get("DebugActionIdList_Array", row["DebugActionIdList_Array"])
    kinds, unusual, party = Counter(), [], "none"
    for a in kept:
        for leaf in expand(a, groups):
            t = actions.get(leaf, "?")
            kinds[t] += 1
            if t == "15":
                party = leaf
            if t not in COMMON:
                unusual.append(f"{TYPE_NAMES.get(t, 'type' + t)}:{leaf}")
    label = step["label"]
    streaming = any(u.startswith("streaming") for u in unusual)
    # Chapter 13's "Level N" steps and "The escape" are the Temple of the Ancients (actions act3110_*, location
    # 3110-TEMPL), filed under the open world; some of them carry no streaming action of their own.
    temple = step["chapter_no"] == "13" and (re.match(r"Level \d", label) or label.startswith("The escape")
                                             or any(":act3110_" in u for u in unusual))
    if streaming or temple:
        start_kind = "interior_streamed"
    elif VEHICLE.search(label) or any(u.startswith(("vehicle", "trigger_move")) for u in unusual):
        start_kind = "vehicle_adjacent"
    elif TOWN.search(label):
        start_kind = "town"
    else:
        start_kind = "field"
    limit_signs = []
    if any(u.startswith("cinema") for u in unusual):
        limit_signs.append("plays_a_cinema")
    if notes.get(step["row"]):
        limit_signs.append("seen:" + notes[step["row"]].split(":")[0])
    if BOSS_WORD.search(label):
        limit_signs.append("before_a_fight")
    return {
        "row": step["row"], "chapter_no": step["chapter_no"], "sort": step["sort"], "start_kind": start_kind,
        "party": "story_party" if party != "none" else "none",
        "action_kinds": " ".join(f"{t}x{c}" for t, c in sorted(kinds.items(), key=lambda x: (-x[1], x[0]))),
        "unusual": "; ".join(sorted(set(unusual))),
        "removed": "; ".join(sorted({a for a, _ in dropped} | ({"debug_party_preset"} if "DebugPartyListID" in change else set()))),
        "limit_signs": "; ".join(limit_signs),
        "flags": str(len(row["DebugStoryFlag_Array"])), "world_sets": str(len(row["ObjectIDList_Array"])),
        "label": label,
        "_key": (start_kind, "party" if party != "none" else "noparty",
                 tuple(sorted({u.split(":")[0] for u in unusual})), bool(limit_signs)),
    }


def build(export: Path, steps_path: Path) -> list[dict]:
    rules = load_rules()
    actions, groups = load_actions(export)
    rows = {r["Name"]: r for r in read_table(export / "Resident" / "Chapter.csv")}
    lines = [l for l in steps_path.read_text(encoding="utf-8").splitlines() if l and not l.startswith("#")]
    steps = list(csv.DictReader(lines, delimiter="\t"))
    notes_file = ROOT / "data" / "step_notes.tsv"
    notes = {}
    if notes_file.exists():
        for l in notes_file.read_text(encoding="utf-8").splitlines():
            if l and not l.startswith("#"):
                p = l.split("\t")
                notes[p[0]] = p[1] if len(p) > 1 else ""
    out = [profile(s, rows[s["row"]], actions, groups, rules, notes) for s in steps]
    by_key = defaultdict(list)
    for p in out:
        by_key[p["_key"]].append(p)
    ordered = sorted(by_key.items(), key=lambda kv: (-len(kv[1]), kv[0]))
    for n, (key, members) in enumerate(ordered, 1):
        start_kind, party, unusual, limit = key
        name = f"G{n:02d}:{start_kind}/{party}" + (("/" + "+".join(unusual)) if unusual else "") + ("/limit_signs" if limit else "")
        outlier = len(members) == 1 or bool(unusual)
        members.sort(key=lambda p: (int(p["chapter_no"]), int(p["sort"])))
        for i, p in enumerate(members):
            p["group"] = name
            p["outlier"] = "1" if outlier else "0"
            # Thorough: every outlier, every step with limit signs, and the first step of each group (its
            # representative). The rest: the automatic jump check (the core's result: placed, set-up unchanged,
            # main menu, a Chapter Select load afterwards).
            p["check"] = "thorough" if (outlier or p["limit_signs"] or i == 0) else "jump_check"
    out.sort(key=lambda p: (int(p["chapter_no"]), int(p["sort"])))
    return out


def main() -> None:
    a = argparse.ArgumentParser()
    a.add_argument("--export", type=Path, default=Path(r"D:\FF7RebirthModding\DataTableIndex\Input"))
    a.add_argument("--steps", type=Path, default=Path(r"D:\AgentWork\chapter-select-plus\ChapterSelectPlus\steps.tsv"))
    a.add_argument("--out", type=Path, default=ROOT / "data" / "step_groups.tsv")
    args = a.parse_args()
    out = build(args.export, args.steps)
    lines = ["# Chapter Select Plus steps sorted by what makes them differ (tools/step_groups.py). See docs/STEP-GROUPS.md.",
             "\t".join(COLUMNS)] + ["\t".join(str(p[c]) for c in COLUMNS) for p in out]
    args.out.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    groups = Counter(p["group"] for p in out)
    print(f"{len(out)} steps, {len(groups)} groups, {sum(p['outlier'] == '1' for p in out)} outlier steps, "
          f"{sum(p['check'] == 'thorough' for p in out)} thorough / {sum(p['check'] == 'jump_check' for p in out)} jump check")
    for g, c in sorted(groups.items()):
        print(f"{c:4d}  {g}")


if __name__ == "__main__":
    main()
