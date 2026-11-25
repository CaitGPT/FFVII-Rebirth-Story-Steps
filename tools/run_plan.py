"""Groundwork for the in-game check of every step: start points from the level layout, the hard groups and what each
needs for placement, and a per-chapter run plan.

    python tools/party_setup.py --export <vanilla CSV root>          # first: data/gather_proposals.tsv
    python tools/run_plan.py --export <vanilla CSV root> [--layout <level-layout-points.json>]

Writes:
- data/start_points_layout.tsv: every step start point the game hasn't given coordinates for (catalogue x empty),
  from the layout export: its field, persistent level, area, level package and position in that level's own frame,
  with a confidence note. The core resolves start points live, so these say where the point is, not where to teleport.
- data/hard_groups.tsv: the hard steps (Temple of the Ancients, another persistent level than the chapter start,
  interiors under the open world, unread start points): the placement each needs (teleport in the loaded level, the
  game's own location jump (a vanilla Type 17 action landing near the start), or a level load with no vanilla jump
  near it), and anything unusual in the cleaned row (cinemas, streaming, action limits, vehicles, key items, party
  switches, location jumps, party warps).
- docs/RUN-PLAN.md: per chapter, the order to check the steps, the expected self / gather steps, and what to hold back.

Method and limits: docs/GROUNDWORK.md. Nothing here was seen in the game.
"""
from __future__ import annotations

import argparse
import math
import re
from collections import Counter, defaultdict
from pathlib import Path

try:
    from tools import placement as P
    from tools.build_pak_spec import clean_row, load_rules
    from tools.export import read_table
    from tools.party_setup import read_tsv, set_up_locations
except ImportError:
    import placement as P
    from build_pak_spec import clean_row, load_rules
    from export import read_table
    from party_setup import read_tsv, set_up_locations

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data"
LOCATION_JUMP = "17"
UNUSUAL = {"0": "cinema", "216": "streaming_load", "217": "streaming_unload", "218": "streaming_pause",
           "222": "vehicle_start", "31": "trigger_move", "207": "action_limit", "28": "reward", "279": "party_refresh",
           "17": "location_jump", "101": "party_warp", "277": "player_warp", "15": "party_set"}
VEHICLE = re.compile(r"bronco|buggy|boat|ship|chocobo|ropeway|gondola|carriage|segway|airport|sea area", re.I)
INTERIOR = re.compile(r"mine|reactor|manor|facility|cave|temple|tunnel|basement|\bB\d\b|level \d|escape|tower|"
                      r"inside|interior|lab\b|prison|hold|cargo|lifestream", re.I)
START_COLUMNS = ["point", "steps", "field", "level", "area", "package", "x", "y", "z", "confidence", "note"]
HARD_COLUMNS = ["row", "chapter_no", "sort", "group", "start_level", "chapter_level", "start_area", "placement",
                "via", "unusual", "key_items", "proposal", "label"]


def label_map() -> dict[str, tuple[str, str]]:
    out = {}
    for line in (DATA / "step_labels.tsv").read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            f = line.split("\t")
            out[f[0]] = (f[1] if len(f) > 1 else "", f[2] if len(f) > 2 else "")
    return out


def start_points(t: P.Tables, cat: list[dict], rows: dict[str, dict]) -> list[dict]:
    """The start points of steps with no in-game coordinates, placed from the layout export."""
    by_point: dict[str, list[str]] = defaultdict(list)
    for s in cat:
        if s["type"] == "1" and not s["x"] and s["dev"] != "1":
            by_point[s["target_point"]].append(s["row"])
    out = []
    for point, steps in sorted(by_point.items()):
        n = t.point_count.get(point.lower(), 0)
        p = t.place(point)
        if not p:
            out.append({"point": point, "steps": " ".join(steps), "confidence": "none",
                        "note": "not in the layout export (no level package places it): read it in the game"})
            continue
        x, y, z = p["xyz"]
        frame = ("open-world frame (the game shifts its origin per region; known points differ from the layout by "
                 "a fixed offset per region)" if p["level"] == "0001-WORLD" else f"{p['level']}'s own frame")
        out.append({"point": point, "steps": " ".join(steps), "field": p["field"], "level": p["level"],
                    "area": p["area"], "package": p["package"], "x": f"{x:.1f}", "y": f"{y:.1f}", "z": f"{z:.1f}",
                    "confidence": "high" if n == 1 else "medium",
                    "note": f"placed in {p['package']}; position in the {frame}"
                            + (f"; {n} placed copies, the first taken" if n > 1 else "")})
    return out


def frame_check(t: P.Tables, cat: list[dict]) -> Counter:
    """How the in-game start points differ from the layout: one fixed offset per region proves the layout's points."""
    c = Counter()
    for s in cat:
        if s["x"] and s["target_point"]:
            p = t.place(s["target_point"])
            if p:
                c[(round(float(s["x"]) - p["xyz"][0], -4), round(float(s["y"]) - p["xyz"][1], -4))] += 1
    return c


def jumps_into(t: P.Tables) -> dict[str, list[tuple[str, str, dict | None]]]:
    """Vanilla location jumps (Type 17) by target level: (action, target point, placed point)."""
    out = defaultdict(list)
    for name, (loc, r) in t.actions.items():
        if r.get("Type") != LOCATION_JUMP:
            continue
        args = P._clean(r.get("StringArgumentList_Array", []))
        if not args:
            continue
        level = t.level(args[0]) if args[0] in t.main or args[0] in t.parent else args[0]
        point = args[1] if len(args) > 1 else ""
        out[level].append((name, point, t.place(point) if point else None))
    return out


def unusual_of(t: P.Tables, kept: list[str], row: dict) -> tuple[list[str], list[str]]:
    found, keys = [], []
    for a in t.expand_actions(kept):
        ty = t.action_type(a)
        if ty in UNUSUAL and ty != "15":
            found.append(f"{UNUSUAL[ty]}:{a}")
            if ty == "28":
                args = P._clean(t.actions[a][1].get("StringArgumentList_Array", []))
                if any("key" in x.lower() for x in args):
                    keys.append("+" + (args[0] if args else a))
        elif VEHICLE.search(a) and ty in ("4", "202", "12", "?"):
            found.append(f"vehicle?:{a}")
    for k in P._clean(row.get("AddKeyItem_Array", [])):
        keys.append("+" + k)
    for k in P._clean(row.get("DeleteKeyItem_Array", [])):
        keys.append("-" + k)
    return sorted(set(found)), keys


def hard_groups(t: P.Tables, cat: list[dict], rows: dict[str, dict], proposals: dict[str, dict]) -> list[dict]:
    rules = load_rules()
    labels = label_map()
    into = jumps_into(t)
    chapter_level = {}
    for s in cat:
        if s["type"] == "0":
            c0 = t.place(rows[s["row"]].get("debugTargetPointName", "")) if s["row"] in rows else None
            chapter_level[s["row"]] = c0["level"] if c0 else s["start_location"]
    out = []
    for s in cat:
        if s["type"] != "1" or s["dev"] == "1" or s["row"] not in rows:
            continue
        row = rows[s["row"]]
        change, _ = clean_row(row, rules)
        kept = change.get("DebugActionIdList_Array", row["DebugActionIdList_Array"])
        p = t.place(s["target_point"], set_up_locations(t, row))
        label = labels.get(s["row"], ("", ""))[0] or s["label"]
        clevel = chapter_level.get(s["chapter"], "")
        slevel = p["level"] if p else ""
        unusual, keys = unusual_of(t, kept, row)
        # Chapter 13 only: the Temple interior's points overlap other places in the open-world frame (8_600 at
        # Dyne's hut lands nearest a Temple point).
        temple = s["chapter_no"] == "13" and ((p and p["area"] in ("3110-TEMPL", "3111-TEMPN")) or re.match(
            r"(Ch13 )?level \d", label, re.I) or "escape" in label.lower() or any(":act3110_" in u for u in unusual))
        if temple:
            group = "temple"
        elif (slevel and clevel and slevel != clevel) or s["same_level"] == "0":
            group = "other_level"
        elif INTERIOR.search(label) or any(u.startswith("streaming") for u in unusual):
            group = "interior"
        elif not s["x"]:
            group = "unread_point"
        else:
            continue
        via, placement = "", ""
        if not p:
            placement = "unknown: start point not in the layout (read it in the game)"
        elif slevel == clevel:
            placement = "teleport in the loaded level" + (" (interior section: streaming)" if group in ("interior", "temple") else "")
        else:
            cands = []
            for name, point, pp in into.get(slevel, []):
                if pp and pp["level"] == slevel:
                    cands.append((math.dist(pp["xyz"][:2], p["xyz"][:2]) / 100, name, point))
                elif not point:
                    cands.append((math.inf, name, "(level default)"))
            cands.sort()
            if cands and cands[0][0] <= 300:
                placement = "location jump, then teleport"
                via = f"{cands[0][1]} -> {cands[0][2]} ({round(cands[0][0])} m from the start)"
            elif cands:
                placement = "location jump to the level, then a long teleport"
                d = "?" if math.isinf(cands[0][0]) else f"{round(cands[0][0])} m"
                via = f"{cands[0][1]} -> {cands[0][2]} ({d} from the start)"
            else:
                placement = "level load (no vanilla location jump into this level)"
        out.append({"row": s["row"], "chapter_no": s["chapter_no"], "sort": s["sort"], "group": group,
                    "start_level": slevel, "chapter_level": clevel, "start_area": p["area"] if p else "",
                    "placement": placement, "via": via, "unusual": "; ".join(unusual), "key_items": " ".join(keys),
                    "proposal": proposals.get(s["row"], {}).get("proposal", ""), "label": label})
    return out


def run_plan(cat: list[dict], proposals: dict[str, dict], hard: dict[str, dict], setup: dict[str, dict],
             notes: dict[str, str]) -> str:
    labels = label_map()
    lines = ["# Run plan per chapter (offline, 2026-11-25)", "",
             "Generated by `tools/run_plan.py` from `data/gather_proposals.tsv`, `data/hard_groups.tsv` and "
             "`data/party_setup.tsv`. Method and limits: [GROUNDWORK.md](GROUNDWORK.md). Every route here is a "
             "candidate: a step's route counts only once the game run confirms it into `data/gather.tsv`.", "",
             "**Order in each chapter:** the gather steps' own routes first (a gather step is checked as `self` "
             "before anything goes through it), then the `self` steps in story order, then the steps that go "
             "through a gather step. **Held back:** steps on another level than the chapter start (they need a "
             "location jump the core doesn't do yet), steps with no route (`none`), steps whose start point isn't "
             "placed offline, and the whistle gap.", "",
             "Columns: route (`self`, a gather step, `none`, `unknown`), confidence, hard group and the placement it "
             "needs, then notes (guard = members the story stands over 200 m away: no strand, but the core's "
             "`party_left_behind` would fail).", ""]
    counts = ["| Chapter | self | gather | none | unknown | self with a guard note |", "| --- | --- | --- | --- | --- | --- |"]
    body = []
    by_ch = defaultdict(list)
    for s in cat:
        if s["type"] == "1" and s["dev"] != "1" and s["row"] in proposals:
            by_ch[int(s["chapter_no"])].append(s)
    for ch in sorted(by_ch):
        steps = sorted(by_ch[ch], key=lambda s: int(s["sort"] or 0))
        kinds = Counter()
        rows_run, rows_hold = [], []
        gathers = {proposals[s["row"]]["proposal"] for s in steps if proposals[s["row"]]["proposal"].startswith("Chapt_")}
        for s in steps:
            pr = proposals[s["row"]]
            route = pr["proposal"]
            kind = "gather" if route.startswith("Chapt_") else route
            kinds[kind] += 1
            if kind == "self" and pr.get("guard"):
                kinds["guard"] += 1
            h = hard.get(s["row"])
            gap = s.get("gap", "")
            hold = kind in ("none", "unknown") or gap or (h and not h["placement"].startswith("teleport"))
            note = []
            if pr.get("guard"):
                note.append("guard: " + pr["guard"].split(": ", 1)[1])
            if gap:
                note.append(f"gap: {gap}")
            if notes.get(s["row"]):
                note.append(notes[s["row"]])
            if h and h["unusual"]:
                kinds_u = sorted({u.split(":")[0] for u in h["unusual"].split("; ")})
                note.append("unusual: " + ", ".join(kinds_u))
            if h and h["key_items"]:
                note.append("key items: " + h["key_items"])
            if setup.get(s["row"], {}).get("watch"):
                note.append("watch: " + setup[s["row"]]["watch"])
            if pr.get("with_party_init") == "safe" and kind in ("none",):
                note.append("asc0001_Party_Init would fix it")
            if s["row"] in gathers:
                note.append("gather step for later steps")
            line = (f"| `{s['row']}` | {labels.get(s['row'], ('', ''))[0] or s['label']} | {route} | "
                    f"{pr.get('confidence', '')} | {(h['group'] + ': ' + h['placement']) if h else 'open world / town'} | "
                    f"{'; '.join(note)} |")
            if hold:
                why = pr["reason"] if kind in ("none", "unknown") else (f"gap {gap}" if gap else h["placement"])
                rows_hold.append(line[:-2] + f" **hold:** {why} |")
            else:
                rows_run.append((0 if s["row"] in gathers else (2 if kind == "gather" else 1), int(s["sort"] or 0), line))
        counts.append(f"| {ch} | {kinds['self']} | {kinds['gather']} | {kinds['none']} | {kinds['unknown']} | "
                      f"{kinds['guard']} |")
        body += [f"## Chapter {ch}", "",
                 f"{len(steps)} steps: {kinds['self']} self, {kinds['gather']} through a gather step, "
                 f"{kinds['none']} none, {kinds['unknown']} unknown." + (" Chapter 2 was checked in the game "
                 "(010–135); listed for completeness." if ch == 2 else ""), "",
                 "| Step | Label | Route | Confidence | Group and placement | Notes |", "| --- | --- | --- | --- | --- | --- |"]
        body += [l for _, _, l in sorted(rows_run)]
        if rows_hold:
            body += ["", "Held back:", "", "| Step | Label | Route | Confidence | Group and placement | Notes |",
                     "| --- | --- | --- | --- | --- | --- |"] + rows_hold
        body.append("")
    return "\n".join(lines + ["## Counts (real steps, developer rows left out)", ""] + counts + [""] + body)


def write_tsv(path: Path, head: str, cols: list[str], rows: list[dict]) -> None:
    path.write_text(head + "\t".join(cols) + "\n" + "".join("\t".join(str(r.get(c, "")) for c in cols) + "\n"
                                                            for r in rows), encoding="utf-8")


def main() -> None:
    a = argparse.ArgumentParser()
    a.add_argument("--export", type=Path, required=True)
    a.add_argument("--layout", type=Path, default=P.DEFAULT_LAYOUT)
    a.add_argument("--data", type=Path, default=DATA)
    a.add_argument("--doc", type=Path, default=ROOT / "docs" / "RUN-PLAN.md")
    args = a.parse_args()
    t = P.Tables(args.export, args.layout)
    cat = read_tsv(ROOT / "StoryStepsCore" / "catalogue.tsv")
    rows = {r["Name"]: r for r in read_table(args.export / "Resident" / "Chapter.csv")}
    proposals = {r["row"]: r for r in read_tsv(args.data / "gather_proposals.tsv")}
    setup = {r["row"]: r for r in read_tsv(args.data / "party_setup.tsv")}
    notes = {}
    for line in (args.data / "step_notes.tsv").read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            f = line.split("\t")
            notes[f[0]] = f[1].split(":")[0] if len(f) > 1 else ""
    sp = start_points(t, cat, rows)
    write_tsv(args.data / "start_points_layout.tsv",
              "# Start points the game hasn't given coordinates for, placed from the level layout export "
              "(tools/run_plan.py). x/y/z are in the layout's frame for that level, not the live frame; the core "
              "resolves points live. confidence: high (one placed point), medium (several copies), none (not in the layout).\n",
              START_COLUMNS, sp)
    hard = hard_groups(t, cat, rows, proposals)
    write_tsv(args.data / "hard_groups.tsv",
              "# The hard steps and the placement each needs (tools/run_plan.py; docs/GROUNDWORK.md). group: temple, "
              "other_level (another persistent level than the chapter start), interior (label or streaming "
              "actions), unread_point. Offline reading, not seen in the game.\n", HARD_COLUMNS, hard)
    args.doc.write_text(run_plan(cat, proposals, {h["row"]: h for h in hard}, setup, notes), encoding="utf-8")
    print("start points:", Counter(r["confidence"] for r in sp))
    print("hard groups:", Counter(h["group"] for h in hard))
    print("placement:", Counter(h["placement"].split(" (")[0] for h in hard))
    print("frame offsets (in game - layout), per region:", frame_check(t, cat).most_common(5))


if __name__ == "__main__":
    main()
