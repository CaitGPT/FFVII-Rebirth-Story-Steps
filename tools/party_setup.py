"""Each step's party set-up: where it leaves each party member, the strand risk, and a proposed gather route.

    python tools/party_setup.py --export <vanilla CSV root holding Resident/ and Field/> [--layout <level-layout-points.json>]

Model: tools/placement.py; method and limits: docs/GROUNDWORK.md. Seen 2026-11-24: the set-up of Chapt_0002_100
gathers the party around the player when jumped to from Chapter 2's start in Kalm; 110 and 120 leave it at the
chapter's opening spots, which crashes the next save-data export once Kalm unloads (docs/CORE.md). The model reads
that from the tables: 100's Kalm set moves every member to the open-world follow state, 110 and 120 assign none.

Writes:
- data/party_setup.tsv, one line per step (Type 1 rows). Columns: row, chapter_no, sort, party_action, action_table,
  party_def, party_set (as before), then
  start_level, start_area: where the step's start point is (layout; area = the nearest location within 150 m);
  placement: where a jump from the chapter start leaves each playable member other than the leader
    (`follow(<table>)`, or `<area>:<point>(<distance from the start>)`);
  prev_placement: the same after the previous step of the chapter (sort order), measured from this step's start;
  strand: members whose AI state's table won't be loaded at the start (the Chapter 2 crash cause; blocking);
  watch: other slots (TargetIcon...) in such tables (seen harmless at 2130 and 2135);
  left_behind: members stood more than 200 m from the start (the core's party_left_behind would fail);
  party_elsewhere: 1 when any of strand / left_behind is set (the party starts away from the step's start);
  gather, gather_status: verified routes from data/gather.tsv, else the proposal below.
- data/party_placement.tsv, one line per step and member: the state, its table, who set it, the point, the distance
  from the start and whether the table stays loaded there (common, here, near, far, other_level, unknown).
- data/gather_proposals.tsv: the proposed route per step (self, an earlier step, none, unknown), the reason, a
  confidence, and whether adding asc0001_Party_Init (the game's own party reset, 0001-WORLD) would make the step
  safe on its own. These are candidates for the game run to confirm, never facts; data/gather.tsv holds what the
  game confirmed.
"""
from __future__ import annotations

import argparse
from collections import Counter
from pathlib import Path

try:
    from tools import placement as P
    from tools.build_pak_spec import clean_row, load_rules
    from tools.export import read_table
except ImportError:
    import placement as P
    from build_pak_spec import clean_row, load_rules
    from export import read_table

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data"
TYPE_PARTY = "15"
PARTY_INIT = "asc0001_Party_Init"
COLUMNS = ["row", "chapter_no", "sort", "party_action", "action_table", "party_def", "party_set", "start_level",
           "start_area", "placement", "prev_placement", "strand", "watch", "left_behind", "party_elsewhere", "gather",
           "gather_status", "leader", "leader_point"]
PLACEMENT_COLUMNS = ["row", "member", "object", "ai_state", "ai_table", "set_by", "point", "point_area", "follows",
                     "dist_m", "ai_loaded", "other_far"]
PROPOSAL_COLUMNS = ["row", "chapter_no", "sort", "dev", "proposal", "confidence", "with_party_init", "guard",
                    "reason"]


def read_tsv(path: Path) -> list[dict]:
    lines = [l for l in path.read_text(encoding="utf-8").splitlines() if l and not l.startswith("#")]
    head = lines[0].split("\t")
    return [dict(zip(head, l.split("\t"))) for l in lines[1:]]


def verified(path: Path | None = None) -> dict[str, str]:
    p = path or DATA / "gather.tsv"
    out = {}
    if p.exists():
        for line in p.read_text(encoding="utf-8").splitlines():
            if line and not line.startswith("#") and not line.startswith("row\t"):
                f = line.split("\t")
                if len(f) > 2 and f[2] == "verified":
                    out[f[0]] = f[1]
    return out


def set_up_locations(t: P.Tables, row: dict) -> frozenset:
    """The locations whose AssignStateChange tables a row's own sets come from (asc1110_KALMT_... -> 1110-KALMT)."""
    return frozenset(t.assign[a][0] for a in P._clean(row.get("ObjectIDList_Array", [])) if a in t.assign)


class Model:
    """The steps of the catalogue, with the chapter starts and each step's own assignments."""

    def __init__(self, t: P.Tables, catalogue: list[dict], chapter_rows: dict[str, dict], rules: dict):
        self.t, self.rows = t, chapter_rows
        self.steps = [s for s in catalogue if s["type"] == "1" and s["row"] in chapter_rows]
        self.steps.sort(key=lambda s: (int(s["chapter_no"] or 0), int(s["sort"] or 0), s["row"]))
        self.base, self.c0, self.own, self.kept = {}, {}, {}, {}
        for s in self.steps:
            ch = s["chapter"]
            if ch not in self.base and ch in chapter_rows:
                self.base[ch] = P.chapter_start(t, chapter_rows[ch])
                self.c0[ch] = t.place(chapter_rows[ch].get("debugTargetPointName", ""))
            row = chapter_rows[s["row"]]
            change, _ = clean_row(row, rules)
            self.kept[s["row"]] = change.get("DebugActionIdList_Array", row["DebugActionIdList_Array"])
            self.own[s["row"]] = P.step_assignments(t, row, self.kept[s["row"]])
        self.start = {s["row"]: t.place(chapter_rows[s["row"]].get("debugTargetPointName", ""),
                                        set_up_locations(t, chapter_rows[s["row"]])) for s in self.steps}
        self.party_init = t.expand_assign(PARTY_INIT)

    def slots(self, step: dict, via: list[str] = (), party_init: bool = False) -> P.Slots:
        s = self.base.get(step["chapter"], P.Slots()).copy()
        for g in via:
            s.apply(self.own[g], "gather:" + g)
        if party_init:
            s.apply(self.party_init, "party_init")
        s.apply(self.own[step["row"]], "step")
        return s

    def judge(self, step: dict, via: list[str] = (), party_init: bool = False, at: dict | None = None,
              leader_row: str | None = None) -> dict:
        start = at if at is not None else self.start[step["row"]]
        return P.judge(self.t, self.slots(step, via, party_init), start, self.leader(leader_row or step["row"]))

    def leader(self, row: str) -> str:
        """The step's controlled member, from its own party set-up's PartyEntry (P.leader_of)."""
        _, _, pdef, _ = party_action(self.t, self.kept.get(row, []))
        return P.leader_of(row, self.t.party_entries.get(pdef))


def leader_point(v: dict, leader: str) -> str:
    """'point@metres' where the step's own set-up stands the controlled member, or '' (a step start point with no
    distance gives point@0: the core then accepts the landing only by the live point)."""
    i = v["members"].get(leader)
    if not i or not i["point"]:
        return ""
    if i["dist_m"] != "":
        return f"{i['point']}@{i['dist_m']}"
    return f"{i['point']}@0" if i["point"].startswith("Start_Chapt_") else ""


def party_action(t: P.Tables, kept: list[str]) -> tuple[str, str, str, str]:
    acts = t.expand_actions(kept)
    party = [a for a in acts if t.action_type(a) == TYPE_PARTY]
    pset = "enable" if "actCmn_Enable_PartySet" in acts else ("disable" if "actCmn_Disable_PartySet" in acts else "")
    if not party:
        return "", "", "", pset
    loc, row = t.actions[party[0]]
    args = P._clean(row.get("StringArgumentList_Array", []))
    return party[0], loc, args[0] if args else "", pset


def guard_note(v: dict) -> str:
    return ("party_left_behind would fire: " + " ".join(v["left_behind"])) if v["left_behind"] else ""


def propose(m: Model, step: dict, ok: dict[str, str], by_chapter: dict[str, list[dict]]) -> dict:
    """The proposed gather route for one step, with the reason, a confidence (high, medium, low) and a guard note.

    A strand (a member's AI state in a table that won't be loaded at the start) needs a route. A member the story
    stands elsewhere, in a table that stays loaded, is no strand, but the core's 200 m guard would fail the jump:
    the proposal stays `self` (low) with the note in `guard`.
    """
    row = step["row"]
    out = {"row": row, "chapter_no": step["chapter_no"], "sort": step["sort"], "dev": step.get("dev", ""), "guard": ""}
    start, c0 = m.start[row], m.c0.get(step["chapter"])
    v = m.judge(step) if start else None
    if start:
        pi = m.judge(step, party_init=True)
        out["with_party_init"] = "safe" if not pi["far_ai"] and not pi["unknown"] else "not_enough"
        out["guard"] = guard_note(v)
    else:
        out["with_party_init"] = ""
    if row in ok:
        return {**out, "proposal": ok[row], "confidence": "verified", "reason": "data/gather.tsv"}
    if not start:
        return {**out, "proposal": "unknown", "confidence": "",
                "reason": "start point not in the level layout export: can't place it offline"}
    if c0 and start["level"] != c0["level"]:
        if_placed = ("no strand" if not v["far_ai"] and not v["unknown"] else
                     "strand " + " ".join(v["far_ai"] + v["unknown"]))
        return {**out, "proposal": "unknown", "confidence": "",
                "reason": f"start is in level {start['level']}, the chapter starts in {c0['level']}: needs a level "
                          f"change first (data/hard_groups.tsv); if placed with the chapter start's set-up: {if_placed}"}
    if not v["far_ai"] and not v["unknown"]:
        near = any(i["ai_loaded"] == "near" or (i["ai_loaded"] == "parent" and i["dist_m"] != "" and i["dist_m"] > P.NEAR_M)
                   for i in v["members"].values() if not i["leader"])
        why = "the step's own set-up leaves no member in a table that unloads here"
        conf = "high"
        if v["left_behind"]:
            why += "; the story stands members away from the start (see guard)"
            conf = "low"
        elif near or v["far_other"]:
            conf = "medium"
        if near:
            why += "; relies on an area table staying loaded (parent/near)"
        if v["far_other"]:
            why += f"; watch {' '.join(v['far_other'])}"
        return {**out, "proposal": "self", "confidence": conf, "reason": why}
    if v["unknown"] and not v["far_ai"]:
        return {**out, "proposal": "unknown", "confidence": "",
                "reason": "state tables not placed offline for " + " ".join(v["unknown"])}
    problem = " ".join(v["far_ai"])
    earlier = [g for g in by_chapter[step["chapter"]] if int(g["sort"] or 0) < int(step["sort"] or 0)
               and g["row"] != row and g.get("dev") != "1" and m.start.get(g["row"])
               and c0 and m.start[g["row"]]["level"] == c0["level"]]
    for g in reversed(earlier):
        if not P.gathers_at(m.judge(g, at=c0)):
            continue
        after = m.judge(step, via=[g["row"]])
        if not after["far_ai"] and not after["unknown"]:
            conf = "high" if g["row"] in ok else "medium"
            return {**out, "proposal": g["row"], "confidence": conf, "guard": guard_note(after),
                    "reason": f"own set-up leaves {problem} (tables unload here); {g['row']} sets the party to "
                              f"follow at the chapter start"}
    return {**out, "proposal": "none", "confidence": "",
            "reason": f"own set-up leaves {problem} (tables unload here); no earlier step of the chapter gathers the "
                      f"party at the chapter start and fixes it"}


def build(export: Path, layout: Path | None = None, catalogue: Path | None = None, gather: Path | None = None):
    t = P.Tables(export, layout if layout is not None else P.DEFAULT_LAYOUT)
    cat = read_tsv(catalogue or ROOT / "StoryStepsCore" / "catalogue.tsv")
    chapter_rows = {r["Name"]: r for r in read_table(export / "Resident" / "Chapter.csv")}
    m = Model(t, cat, chapter_rows, load_rules())
    ok = verified(gather)
    by_chapter: dict[str, list[dict]] = {}
    for s in m.steps:
        by_chapter.setdefault(s["chapter"], []).append(s)
    recs, places, proposals = [], [], []
    for steps in by_chapter.values():
        prev = None
        for s in steps:
            row = s["row"]
            pa, table, pdef, pset = party_action(t, m.kept[row])
            start = m.start[row]
            v = m.judge(s)
            prop = propose(m, s, ok, by_chapter)
            proposals.append(prop)
            prev_v = m.judge(prev, at=start, leader_row=row) if prev and start else None
            recs.append({
                "row": row, "chapter_no": s["chapter_no"], "sort": s["sort"], "party_action": pa,
                "action_table": table, "party_def": pdef, "party_set": pset,
                "start_level": start["level"] if start else "", "start_area": start["area"] if start else "",
                "placement": P.compact(v), "prev_placement": P.compact(prev_v) if prev_v else "",
                "leader": m.leader(row), "leader_point": leader_point(v, m.leader(row)),
                "strand": " ".join(v["far_ai"]), "watch": " ".join(v["far_other"]),
                "left_behind": " ".join(v["left_behind"]),
                "party_elsewhere": "1" if v["far_ai"] or v["left_behind"] else "0",
                "gather": prop["proposal"] if prop["proposal"] not in ("none", "unknown") else "",
                "gather_status": ("verified" if prop["confidence"] == "verified" else
                                  "self_candidate" if prop["proposal"] == "self" else
                                  "candidate" if prop["proposal"].startswith("Chapt_") else prop["proposal"]),
            })
            for member, i in sorted(v["members"].items()):
                if i["leader"]:
                    continue
                places.append({"row": row, "member": member, "object": i["object"], "ai_state": i["ai"],
                               "ai_table": i["ai_table"], "set_by": i["set_by"], "point": i["point"],
                               "point_area": i["point_area"], "follows": "1" if i["follows"] else "0",
                               "dist_m": str(i["dist_m"]), "ai_loaded": i["ai_loaded"],
                               "other_far": "+".join(i["other_far"])})
            if s.get("dev") != "1":
                prev = s
    return recs, places, proposals


def write(path: Path, head: str, cols: list[str], rows: list[dict]) -> None:
    path.write_text(head + "\t".join(cols) + "\n" + "".join("\t".join(str(r.get(c, "")) for c in cols) + "\n"
                                                            for r in rows), encoding="utf-8")


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--export", type=Path, required=True)
    p.add_argument("--layout", type=Path, default=P.DEFAULT_LAYOUT)
    p.add_argument("--data", type=Path, default=DATA)
    a = p.parse_args()
    recs, places, proposals = build(a.export, a.layout)
    write(a.data / "party_setup.tsv",
          "# Each step's party set-up, where it leaves the party and the strand risk (tools/party_setup.py; method in "
          "docs/GROUNDWORK.md). gather_status: verified (in the game, data/gather.tsv), self_candidate, candidate, "
          "none, unknown (proposals, data/gather_proposals.tsv).\n", COLUMNS, recs)
    write(a.data / "party_placement.tsv",
          "# Where a jump from the chapter start leaves each playable member, per step (tools/party_setup.py). "
          "ai_loaded: whether the AI state's table stays loaded at the step's start (common, here, near, far, "
          "other_level, unknown, unassigned). Offline reading, not seen in the game.\n", PLACEMENT_COLUMNS, places)
    write(a.data / "gather_proposals.tsv",
          "# Proposed gather routes (tools/party_setup.py). Candidates for the game run to confirm, not facts; the "
          "core uses only data/gather.tsv. with_party_init: whether adding asc0001_Party_Init before the step's own "
          "sets would leave no strand (an untested alternative to a gather route).\n", PROPOSAL_COLUMNS, proposals)
    print(Counter(r["gather_status"] for r in recs))
    print(sorted(Counter((int(r["chapter_no"]), r["proposal"] if not r["proposal"].startswith("Chapt_") else "gather")
                         for r in proposals if r["dev"] != "1").items()))


if __name__ == "__main__":
    main()
