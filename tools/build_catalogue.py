"""Build the step catalogue the core ships (StoryStepsCore/catalogue.tsv).

    python tools/build_catalogue.py --export <vanilla Resident CSV folder> [--out StoryStepsCore/catalogue.tsv]

Inputs: Chapter.csv, StoryJump.csv and ChapterReset.csv from the vanilla export (outside this repo), and from data/: step_labels.tsv
(Boss Rematch's English labels), targetpoints.tsv (start points read in the game), cleaning_rules.json (known gaps) and
vetting.tsv. One line per Chapter row of Type 0 (a chapter start) or Type 1 (a step). No game text is copied: labels are
our own translations, the rest are identifiers and numbers.
"""
from __future__ import annotations

import argparse
import json
import math
import re
from pathlib import Path

try:
    from tools.export import by_name, read_table
    from tools import extra_steps, location_jump
except ImportError:  # run as a script
    from export import by_name, read_table
    import extra_steps
    import location_jump

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data"
UNLOADED = (-400000.0, -200000.0, 0.0)  # what the game returns for a point in a level that is not loaded
START_AREA_M = 300.0  # a step this close to its chapter's start point, on the same level, is "in the start area"
DEV_NOTES = {"debug", "unconnected", "do-not-run"}
DEV_BOOT = re.compile(r"debug|デバッグ|直接|ＡＩ|AI制御", re.I)
COLUMNS = ["row", "type", "chapter", "chapter_no", "sort", "progress", "location", "start_location", "target_point", "x", "y", "z",
           "start_dist_m", "same_level", "in_start_area", "boss", "dev", "gap", "csp", "br", "label", "note", "gather",
           "lj_row", "lj_index", "lj_flag", "elsewhere", "story_row", "title_id", "setup_point", "lj_gap", "lj_progress", "post_flags", "requires_any"]


def progress_of(r: dict) -> int:
    """The chapter progress a Chapter row sets (its rswChapterProgress resident work value), else its sort."""
    ids, values = r.get("ResidentWorkIDList_Array") or [], r.get("ResidentWorkValueList_Array") or []
    for name, value in zip(ids, values):
        if name == "rswChapterProgress" and str(value).strip().lstrip("-").isdigit():
            return int(value)
    return int(r["SortValue"] or 0)


def read_tsv(path: Path) -> list[list[str]]:
    out = []
    for line in path.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            out.append(line.split("\t"))
    return out


def build(export: Path, data: Path = DATA, trial_elsewhere: bool = False) -> list[dict]:
    chapter = read_table(export / "Chapter.csv")
    rows = by_name(chapter)
    jumps = read_table(export / "StoryJump.csv")
    chapter_no, start_location = {}, {}
    for j in jumps:
        m = re.search(r"Ch(\d+)$", j["Name"])
        if m:
            chapter_no[j["ChapterID"]] = int(m.group(1))
            start_location[j["ChapterID"]] = j["LocationId"]
    labels = {r[0]: (r[1] if len(r) > 1 else "", r[2] if len(r) > 2 else "") for r in read_tsv(data / "step_labels.tsv")}
    points = {r[0]: tuple(float(v) for v in r[1:4]) for r in read_tsv(data / "targetpoints.tsv") if r[1] != "nil"}
    points = {k: v for k, v in points.items() if v != UNLOADED}
    rules = json.loads((data / "cleaning_rules.json").read_text(encoding="utf-8"))
    vetting: dict[tuple[str, str], str] = {(r[0], r[1]): r[2] for r in read_tsv(data / "vetting.tsv")}
    notes_file = data / "step_notes.tsv"
    notes = {r[0]: r[1] for r in read_tsv(notes_file) if len(r) > 1} if notes_file.exists() else {}
    # Gather routes confirmed in the game (data/gather.tsv: row, gather, status, evidence); only "verified" ones count.
    gather_file = data / "gather.tsv"
    gather = ({r[0]: r[1] for r in read_tsv(gather_file) if len(r) > 2 and r[2] == "verified"}
              if gather_file.exists() else {})
    # Party members the step's own set-up places away from its start, confirmed in the game (data/elsewhere.tsv: row,
    # members "Barret=528 RedXIII=528" in metres from the start, status, evidence); the core's guard lets them be.
    elsewhere_file = data / "elsewhere.tsv"
    # A vetting turn (--trial-elsewhere) also takes "proposed" rows, so the jump that verifies them gets past the guard.
    kept = ("verified", "proposed") if trial_elsewhere else ("verified",)
    elsewhere = ({r[0]: r[1] for r in read_tsv(elsewhere_file) if len(r) > 2 and r[2] in kept}
                 if elsewhere_file.exists() else {})

    # Steps whose location jump lands at another chapter progress than the step's own (data/lj_progress.tsv: row,
    # progress, evidence): the core checks lj_progress right after the location jump and progress after applying the
    # step (seen 2026-11-27: Chapter 5 020 lands at 5019, its tournament ending's act1360_Progress_5019, and the applied
    # row sets 5020).
    lj_file = data / "lj_progress.tsv"
    lj_progress = ({r[0]: int(r[1]) for r in read_tsv(lj_file) if r[0] != "row" and len(r) > 1}
                   if lj_file.exists() else {})

    # Steps refused unless one of these story flags is set (data/requires_flag.tsv): Chapter 12's date-partner steps
    # keep the player's partner (owner, 2026-11-27) and can't run without one.
    rq_file = data / "requires_flag.tsv"
    requires_any = ({r[0]: r[1] for r in read_tsv(rq_file) if r[0] != "row" and len(r) > 1} if rq_file.exists() else {})

    # Story flags the core writes directly after the step is applied (data/post_flags.json), for rows whose level runs
    # its own ChangeChapter to the step on arrival and resets them: "flag=1,flag=0" (1 sets, 0 clears).
    pf_file = data / "post_flags.json"
    post_flags = ({row: ",".join(f"{f}={int(v)}" for f, v in flags.items())
                   for row, flags in json.loads(pf_file.read_text(encoding="utf-8"))["rows"].items()}
                  if pf_file.exists() else {})

    # Where the step's own party set-up puts the party (data/party_setup.tsv, tools/party_setup.py): its first named
    # point and that point's distance from the step's start point, "point@metres". The game starts such steps there
    # (seen 2026-11-26: Chapter 3 050 at the Cave points, 102 m; 060 at the Bank points, 294 m), so the core accepts a
    # landing there.
    # A solo set-up (act..._SetParty_YuffieSolo / _CloudSolo) gives the player that one member: its point, or none when
    # the set-up doesn't place them (seen 2026-11-27: Junon 610 starts Yuffie at her point 39 m away; the first named
    # point was Aerith's, 9 m, and for the CloudSolo steps 630-680 it would have excused Cloud at Aerith's point).
    setup_points = {}
    ps = data / "party_setup.tsv"
    if ps.exists():
        prow = [r for r in read_tsv(ps)]
        head = prow[0] if prow and prow[0][0] == "row" else None
        if head and "placement" in head:
            i = head.index("placement")
            a = head.index("party_action") if "party_action" in head else None
            li = head.index("leader") if "leader" in head else None
            lp = head.index("leader_point") if "leader_point" in head else None
            for r in prow[1:]:
                placement = r[i] if len(r) > i else ""
                # A step led by another member (Red XIII, Cait Sith, Tifa, Yuffie, Aerith...; tools/placement.py
                # leader_of): its own set-up point for that member (2026-11-28). Otherwise, and for Cloud's steps, the
                # rule below.
                leader = r[li] if li is not None and len(r) > li else ""
                if leader and leader not in ("Cloud", "Zack"):
                    own = r[lp] if lp is not None and len(r) > lp else ""
                    if own:
                        setup_points[r[0]] = own
                        continue
                    # The rule below as before the leader was known: Cloud's own spot (now in the placement) isn't
                    # the player's.
                    placement = re.sub(r"(?<!\w)Cloud=\S+\s*", "", placement)
                solo = re.search(r"_SetParty_([A-Za-z]+?)Solo$", r[a] if a is not None and len(r) > a else "")
                who = rf"\b{solo.group(1)}" if solo else ""
                m = re.search(who + r"=[\w-]+:(\w+)\((\d+)m\)", placement)
                if m:
                    setup_points[r[0]] = f"{m.group(1)}@{m.group(2)}"
                    continue
                # A step start point with no distance (its own start is a placeholder: Chapter 13 301 starts at
                # -4000,-2000,0 and its set-up puts the player at Start_Chapt_0013_302; landed 5,500 m away,
                # 2026-11-28). The core accepts the landing only by the live point (metres 0).
                m = re.search(who + r"=[\w-]+:(Start_Chapt_\w+)(?=\s|$)", placement)
                if m:
                    setup_points[r[0]] = f"{m.group(1)}@0"

    # Owner-confirmed set-up points (data/setup_points.tsv) override the model's.
    sp = data / "setup_points.tsv"
    if sp.exists():
        rows_sp = read_tsv(sp)
        if rows_sp and rows_sp[0][0] == "row":
            for r in rows_sp[1:]:
                if len(r) > 1 and r[1]:
                    setup_points[r[0]] = r[1]

    # The game's own location jump (tools/location_jump.py): the Chapter clone, its menu index and a check flag.
    lj = {p["step"]: p for p in location_jump.plan(export)}

    out = []
    extras = extra_steps.rows(chapter, data)
    for e in extras:
        labels.setdefault(e["Name"], (e["_extra"]["label"], ""))
    for r in chapter + extras:
        if r["Type"] not in ("0", "1"):
            continue
        is_step = r["Type"] == "1"
        parent = r["RefMainChapterID"] if is_step else r["Name"]
        if parent not in chapter_no:
            continue  # VR tests, demo rows and Zack's prologue rows that no chapter entry points at
        label, note = labels.get(r["Name"], ("", ""))
        point = r["debugTargetPointName"] if r["debugTargetPointName"] not in ("", "None") else ""
        here = points.get(point)
        start = rows.get(parent)
        start_point = points.get(start["debugTargetPointName"]) if start else None
        dist = math.dist(here[:2], start_point[:2]) / 100 if here and start_point else None
        same_level = (r["ShowFilterLocationId"] or start_location[parent]) == start_location[parent]
        dev = (bool(set(note.split()) & DEV_NOTES) or bool(DEV_BOOT.search(r["BootMenuString"]))
               or "debug" in r["Name"].lower())
        gaps = []
        for gap in rules.get("known_gaps", []):
            if is_step and parent in gap.get("chapters", []) and gap.get("steps_with_flag") in r["DebugStoryFlag_Array"]:
                gaps.append(gap["id"])
        out.append({
            "row": r["Name"], "type": r["Type"], "chapter": parent, "chapter_no": chapter_no[parent],
            "sort": int(r["SortValue"] or 0),
            # The progress the game reports at the row (GetChapterProgress): the rswChapterProgress value the row sets,
            # not always the sort. The six Chapter 12 date-partner versions sort 12130-12135 and all report 12130 (2026-11-26); Chapter
            # 13's start sorts 13009 and reports 13000.
            "progress": progress_of(r), "location": r["ShowFilterLocationId"] or start_location[parent],
            "start_location": start_location[parent], "target_point": point,
            "x": f"{here[0]:.1f}" if here else "", "y": f"{here[1]:.1f}" if here else "",
            "z": f"{here[2]:.1f}" if here else "",
            "start_dist_m": f"{dist:.0f}" if dist is not None else "",
            "same_level": int(same_level),
            "in_start_area": int(is_step and same_level and dist is not None and dist <= START_AREA_M and not dev),
            "boss": int("boss" in note.split()), "dev": int(dev), "gap": ",".join(gaps),
            "csp": vetting.get((r["Name"], "csp"), ""), "br": vetting.get((r["Name"], "br"), ""),
            "label": label, "note": notes.get(r["Name"], ""), "gather": gather.get(r["Name"], ""), "elsewhere": elsewhere.get(r["Name"], ""),
            "lj_row": lj[r["Name"]]["row"] if r["Name"] in lj else "",
            "lj_index": lj[r["Name"]]["menu_index"] if r["Name"] in lj else "",
            "lj_flag": lj[r["Name"]]["flag"] if r["Name"] in lj else "",
            "story_row": lj[r["Name"]]["story_row"] if r["Name"] in lj else "",
            "title_id": lj[r["Name"]]["title_id"] if r["Name"] in lj else "",
            "setup_point": setup_points.get(r["Name"], ""),
            "lj_progress": lj_progress.get(r["Name"], ""),
            "post_flags": post_flags.get(r["Name"], ""),
            "requires_any": requires_any.get(r["Name"], ""),
            # Gaps that still hold on the location jump: those its ChapterReset clone doesn't fix (the whistle).
            "lj_gap": ",".join(g for g in gaps if not (r["Name"] in lj and next(
                (x for x in rules.get("known_gaps", []) if x["id"] == g), {}).get("location_reset_gives"))),
        })
    out.sort(key=lambda x: (x["chapter_no"], int(x["type"]), x["sort"], x["row"]))
    return out


def write(rows: list[dict], path: Path) -> None:
    lines = ["# Story Steps catalogue, generated by tools/build_catalogue.py. Do not edit by hand.",
             "# x/y/z are in the world frame the start points were read in (Junon area, 2026-11-24). The game shifts its world origin between regions, so jumps resolve the point live; use these only for planning and distances.",
             "\t".join(COLUMNS)]
    lines += ["\t".join(str(r[c]) for c in COLUMNS) for r in rows]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--export", type=Path, required=True)
    p.add_argument("--out", type=Path, default=ROOT / "StoryStepsCore" / "catalogue.tsv")
    p.add_argument("--trial-elsewhere", action="store_true",
                   help="also take data/elsewhere.tsv's proposed rows (a vetting turn's catalogue only; never ship it)")
    a = p.parse_args()
    rows = build(a.export, trial_elsewhere=a.trial_elsewhere)
    a.out.parent.mkdir(parents=True, exist_ok=True)
    write(rows, a.out)
    steps = [r for r in rows if r["type"] == "1"]
    print(f"{len(rows)} rows ({len(rows) - len(steps)} chapters, {len(steps)} steps); "
          f"{sum(r['in_start_area'] for r in steps)} in a start area; {sum(r['dev'] for r in steps)} dev; "
          f"{sum(1 for r in steps if r['gap'])} with a known gap -> {a.out}")


if __name__ == "__main__":
    main()
