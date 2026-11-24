"""Each step's party set-up, and its gather route (see docs/CORE.md, "the party left behind").

    python tools/party_setup.py --export <vanilla CSV root holding Resident/ and Field/> [--out data/party_setup.tsv]

A step row's debug action list carries its party set-up: a Type 15 action (party definition in argument 1) defined in
one location's Action table, plus actCmn_Enable_PartySet or actCmn_Disable_PartySet. Seen 2026-11-24: the set-up of
Chapt_0002_100 (table 1220-SWAMP) gathers the party around the player when jumped to from Chapter 2's start in Kalm;
those of 110 (1210-CHOFA) and 120 (1200-GRASA) do nothing there and leave the party at the chapter's opening spots,
which crashes the next save-data export once Kalm unloads. Which tables run where can't be read offline, so this
lists candidates; data/gather.tsv holds what the game confirmed.

Output columns: row, chapter_no, sort, party_action, action_table, party_def, party_set, gather, gather_status.
  gather_status: verified (data/gather.tsv says the route gathers), self_candidate (the step's own set-up, untested),
  candidate (an earlier step of the chapter with a set-up, untested), none (no set-up in the chapter at or before it).
"""
import argparse
import csv
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data"
TYPE_PARTY = "15"


def read(path: Path) -> list[list[str]]:
    return list(csv.reader(path.read_text(encoding="utf-8").splitlines()))


def action_index(export: Path) -> dict[str, tuple[str, dict]]:
    """Action name -> (table, row as dict) for Type 15 actions in every Field/*/Action.csv and Resident/Action.csv."""
    out = {}
    tables = sorted((export / "Field").glob("*/Action.csv")) + [export / "Resident" / "Action.csv"]
    for t in tables:
        if not t.exists():
            continue
        rows = read(t)
        h = rows[0]
        ti = h.index("Type") if "Type" in h else None
        for r in rows[1:]:
            if len(r) < 2 or ti is None or r[ti] != TYPE_PARTY:
                continue
            out.setdefault(r[1], (t.parent.name if t.parent.name != "Resident" else "Resident", dict(zip(h, r))))
    return out


def debug_actions(h: list[str], r: list[str]) -> list[str]:
    i = h.index("DebugActionIdList_Array")
    out = []
    for v in r[i + 1:i + 1 + 64]:
        if v and not v[0].isdigit():
            out.append(v)
    return out


def verified() -> dict[str, str]:
    p = DATA / "gather.tsv"
    out = {}
    if p.exists():
        for line in p.read_text(encoding="utf-8").splitlines():
            if line and not line.startswith("#") and not line.startswith("row\t"):
                f = line.split("\t")
                if len(f) > 2 and f[2] == "verified":
                    out[f[0]] = f[1]
    return out


def build(export: Path) -> list[dict]:
    actions = action_index(export)
    cat = [l.split("\t") for l in (ROOT / "StoryStepsCore" / "catalogue.tsv").read_text(encoding="utf-8").splitlines()
           if l and not l.startswith("#")]
    ch = cat[0]
    steps = [dict(zip(ch, r)) for r in cat[1:] if len(r) == len(ch) and r[ch.index("type")] == "1"]
    rows = read(export / "Resident" / "Chapter.csv")
    h = rows[0]
    by_name = {r[1]: r for r in rows[1:] if len(r) > 1}
    ok = verified()
    out, by_chapter = [], {}
    for s in steps:
        r = by_name.get(s["row"])
        if not r:
            continue
        acts = debug_actions(h, r)
        party = [a for a in acts if a in actions]
        partyset = "enable" if "actCmn_Enable_PartySet" in acts else ("disable" if "actCmn_Disable_PartySet" in acts else "")
        table, pdef = ("", "")
        if party:
            table, row = actions[party[0]]
            pdef = row.get("1", "")
        rec = {"row": s["row"], "chapter_no": s.get("chapter_no", ""), "sort": s.get("sort", ""),
               "party_action": party[0] if party else "", "action_table": table, "party_def": pdef,
               "party_set": partyset}
        by_chapter.setdefault(rec["chapter_no"], []).append(rec)
        out.append(rec)
    for recs in by_chapter.values():
        recs.sort(key=lambda x: int(x["sort"] or 0))
        for i, rec in enumerate(recs):
            if rec["row"] in ok:
                rec["gather"], rec["gather_status"] = ok[rec["row"]], "verified"
            elif rec["party_action"]:
                rec["gather"], rec["gather_status"] = "self", "self_candidate"
            else:
                earlier = [x for x in recs[:i] if x["party_action"]]
                rec["gather"], rec["gather_status"] = (earlier[-1]["row"], "candidate") if earlier else ("", "none")
    return out


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--export", type=Path, required=True)
    p.add_argument("--out", type=Path, default=DATA / "party_setup.tsv")
    a = p.parse_args()
    recs = build(a.export)
    cols = ["row", "chapter_no", "sort", "party_action", "action_table", "party_def", "party_set", "gather",
            "gather_status"]
    head = ("# Each step's party set-up and gather route (tools/party_setup.py). gather_status: verified (in the game, "
            "data/gather.tsv), self_candidate, candidate, none.\n")
    a.out.write_text(head + "\t".join(cols) + "\n" + "".join("\t".join(r.get(c, "") for c in cols) + "\n" for r in recs),
                     encoding="utf-8")
    from collections import Counter
    print(Counter(r["gather_status"] for r in recs))
    print("tables:", Counter(r["action_table"] for r in recs).most_common(12))


if __name__ == "__main__":
    main()
