"""Tests for the groundwork tools (tools/placement.py, tools/party_setup.py, tools/run_plan.py).

A synthetic Kalm-like fixture always runs: a chapter start that stands Tifa at a Kalm point, a step (100) that moves
her to the open-world follow state, a step (120) 1 km away that assigns nothing (the Chapter 2 strand), and a step
(130) whose own set-up stands her 500 m away in a table that stays loaded (no strand, but the core's 200 m guard).
Checks against the real export and layout run when both are present, and are skipped otherwise."""
import csv
import json
import os
import tempfile
import unittest
from pathlib import Path

from tools import party_setup, placement, run_plan

EXPORT = Path(os.environ.get("STORYSTEPS_EXPORT", r"D:\FF7RebirthModding\DataTableIndex\Input\Resident")).parent
HAVE_REAL = (EXPORT / "Resident" / "Chapter.csv").exists() and placement.DEFAULT_LAYOUT.exists()


def table(path: Path, fields: list, rows: list[dict]) -> None:
    """Write a CSV in the exporter's layout. fields: (name, n): n = 0 for a scalar, else an array of n elements."""
    path.parent.mkdir(parents=True, exist_ok=True)
    header = ["Index"]
    for name, n in fields:
        header += [name] + [str(i) for i in range(1, n + 1)] if n else [name]
    with open(path, "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(header)
        for i, r in enumerate(rows):
            line = [str(i)]
            for name, n in fields:
                v = r.get(name, [] if n else "")
                line += [""] + list(v) + [""] * (n - len(v)) if n else [v]
            w.writerow(line)


def write_fixture(root: Path) -> None:
    res, fld = root / "Resident", root / "Field"
    table(res / "LocationResident.csv", [("Name", 0), ("ChildLocationID_Array", 3)], [
        {"Name": "0001-WORLD", "ChildLocationID_Array": ["1000-EASTC"]},
        {"Name": "1000-EASTC", "ChildLocationID_Array": ["1100-MIDGA", "1200-GRASA"]},
        {"Name": "1100-MIDGA", "ChildLocationID_Array": ["1110-KALMT"]},
        {"Name": "1110-KALMT"}, {"Name": "1200-GRASA"}])
    table(res / "ResidentObject.csv", [("Name", 0), ("EntryLocation", 0), ("MainLocation", 0)], [
        {"Name": "opy0001_Tifa", "EntryLocation": "0001-WORLD", "MainLocation": "0001-WORLD"},
        {"Name": "opy0001_Cloud", "EntryLocation": "0001-WORLD", "MainLocation": "0001-WORLD"},
        {"Name": "obj1110_Thing", "EntryLocation": "1110-KALMT", "MainLocation": "0001-WORLD"},
        {"Name": "obj1200_Thing", "EntryLocation": "1200-GRASA", "MainLocation": "0001-WORLD"}])
    table(res / "PartyEntry.csv", [("Name", 0)], [])
    table(res / "ChapterReset.csv", [("Name", 0), ("AttributeName_Array", 2), ("StateChangeID_Array", 2),
                                     ("ObjectID_Array", 2), ("NextID", 0)], [
        {"Name": "Chapt_0002", "AttributeName_Array": ["TargetIcon"], "StateChangeID_Array": ["scg0001_Tifa_Icon_Init"],
         "ObjectID_Array": ["opy0001_Tifa"]}])
    sc = [("Name", 0), ("EnterActionList_Array", 2)]
    table(fld / "1110-KALMT" / "StateChange.csv", sc, [
        {"Name": "scg1110_Tifa_AI_Init", "EnterActionList_Array": ["act1110_SetPosition_Tifa_Init"]}])
    table(fld / "0001-WORLD" / "StateChange.csv", sc, [{"Name": "scg0001_Tifa_AI_Init"},
                                                         {"Name": "scg0001_Tifa_Icon_Init"}])
    table(fld / "1200-GRASA" / "StateChange.csv", sc, [
        {"Name": "scg1200_Tifa_AI_Wait", "EnterActionList_Array": ["act1200_SetPosition_Tifa_Wait"]}])
    act = [("Name", 0), ("StringArgumentList_Array", 3), ("Type", 0)]
    table(fld / "1110-KALMT" / "Action.csv", act, [
        {"Name": "act1110_SetPosition_Tifa_Init", "StringArgumentList_Array": ["obl1110_Point_Tifa_Init", "opy0001_Tifa"],
         "Type": "4"},
        {"Name": "act1110_LocationJump_Far", "StringArgumentList_Array": ["2350-GOLDS", "obl2350_Point_In"], "Type": "17"}])
    table(fld / "1200-GRASA" / "Action.csv", act, [
        {"Name": "act1200_SetPosition_Tifa_Wait", "StringArgumentList_Array": ["obl1200_Point_Wait", "opy0001_Tifa"],
         "Type": "4"},
        {"Name": "act1200_Cinema_Play", "Type": "0"}])
    asc = [("Name", 0), ("AttributeNameList_Array", 2), ("StateChangeIDList_Array", 2), ("ObjectIDList_Array", 2)]
    table(fld / "1110-KALMT" / "AssignStateChange.csv", asc, [
        {"Name": "asc1110_Ch02", "ObjectIDList_Array": ["asc1110_Ch02_branch0#1110-KALMT"]},
        {"Name": "asc1110_Ch02_branch0#1110-KALMT", "AttributeNameList_Array": ["AI"],
         "StateChangeIDList_Array": ["scg1110_Tifa_AI_Init"], "ObjectIDList_Array": ["opy0001_Tifa"]},
        {"Name": "asc1110_Ch02_100", "AttributeNameList_Array": ["AI"],
         "StateChangeIDList_Array": ["scg0001_Tifa_AI_Init"], "ObjectIDList_Array": ["opy0001_Tifa"]}])
    table(fld / "1200-GRASA" / "AssignStateChange.csv", asc, [
        {"Name": "asc1200_Ch02_130", "AttributeNameList_Array": ["AI"],
         "StateChangeIDList_Array": ["scg1200_Tifa_AI_Wait"], "ObjectIDList_Array": ["opy0001_Tifa"]}])
    table(fld / "0001-WORLD" / "AssignStateChange.csv", asc, [
        {"Name": "asc0001_Party_Init", "AttributeNameList_Array": ["AI", "TargetIcon"],
         "StateChangeIDList_Array": ["scg0001_Tifa_AI_Init", "scg0001_Tifa_Icon_Init"],
         "ObjectIDList_Array": ["opy0001_Tifa", "opy0001_Tifa"]}])
    ch = [("Name", 0), ("ObjectIDList_Array", 2), ("DebugActionIdList_Array", 3), ("debugTargetPointName", 0),
          ("DebugPartyListID", 0), ("Type", 0), ("SortValue", 0)]
    table(res / "Chapter.csv", ch, [
        {"Name": "Chapt_0002", "ObjectIDList_Array": ["asc1110_Ch02"], "debugTargetPointName": "Start_Chapt_0002",
         "Type": "0", "SortValue": "2000"},
        {"Name": "Chapt_0002_100", "ObjectIDList_Array": ["asc1110_Ch02_100"],
         "debugTargetPointName": "Start_Chapt_0002_100", "DebugPartyListID": "None", "Type": "1", "SortValue": "2100"},
        {"Name": "Chapt_0002_120", "debugTargetPointName": "Start_Chapt_0002_120", "DebugPartyListID": "None",
         "Type": "1", "SortValue": "2120"},
        {"Name": "Chapt_0002_130", "ObjectIDList_Array": ["asc1200_Ch02_130"],
         "DebugActionIdList_Array": ["act1200_Cinema_Play"],
         "debugTargetPointName": "Start_Chapt_0002_130", "DebugPartyListID": "None", "Type": "1", "SortValue": "2130"}])
    pts = {}

    def put(name, x, field, y=0.0):
        pts.setdefault(name, []).append({"translation": [x, y, 0.0], "field": field,
                                         "package": f"{field}_LevelPlan.umap"})
    put("Start_Chapt_0002", 0.0, "0001-WORLD")
    put("Start_Chapt_0002_100", 3000.0, "0001-WORLD")
    put("Start_Chapt_0002_120", 100000.0, "0001-WORLD")
    put("Start_Chapt_0002_130", 100000.0, "0001-WORLD", 2000.0)
    put("obl1110_Point_Tifa_Init", 1000.0, "1110-KALMT")
    for i in range(6):
        put(f"obl1110_Kalm_{i}", 1000.0 * i, "1110-KALMT")
        put(f"obl1200_Grass_{i}", 100000.0 + 10000.0 * i, "1200-GRASA")
    put("obl1200_Point_Wait", 150000.0, "1200-GRASA")
    (root / "layout.json").write_text(json.dumps({"points": pts}), encoding="utf-8")
    cols = ["row", "type", "chapter", "chapter_no", "sort", "target_point", "x", "same_level", "dev", "gap", "label"]
    cat = [["Chapt_0002", "0", "Chapt_0002", "2", "2000", "Start_Chapt_0002", "0", "1", "0", "", "start"],
           ["Chapt_0002_100", "1", "Chapt_0002", "2", "2100", "Start_Chapt_0002_100", "30", "1", "0", "", "after Kalm"],
           ["Chapt_0002_120", "1", "Chapt_0002", "2", "2120", "Start_Chapt_0002_120", "", "1", "0", "", "tracks"],
           ["Chapt_0002_130", "1", "Chapt_0002", "2", "2130", "Start_Chapt_0002_130", "1", "1", "0", "", "ranch"]]
    (root / "catalogue.tsv").write_text("# c\n" + "\t".join(cols) + "\n" + "".join("\t".join(r) + "\n" for r in cat),
                                        encoding="utf-8")


class Fixture(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.dir = Path(cls.tmp.name)
        write_fixture(cls.dir)
        cls.t = placement.Tables(cls.dir, cls.dir / "layout.json")
        cls.recs, cls.places, cls.props = party_setup.build(cls.dir, cls.dir / "layout.json",
                                                            cls.dir / "catalogue.tsv", cls.dir / "no-gather.tsv")
        cls.prop = {p["row"]: p for p in cls.props}
        cls.rec = {r["row"]: r for r in cls.recs}

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_branches_expand_and_states_keep_their_own_table(self):
        self.assertEqual(self.t.expand_assign("asc1110_Ch02"),
                         [("1110-KALMT", "AI", "scg1110_Tifa_AI_Init", "opy0001_Tifa")])
        # A Kalm set assigning an open-world state: the table is where the state lives (0001-WORLD), not Kalm.
        self.assertEqual(self.t.expand_assign("asc1110_Ch02_100")[0][0], "0001-WORLD")

    def test_places_and_loaded_tables(self):
        p = self.t.place("Start_Chapt_0002_120")
        self.assertEqual((p["level"], p["area"]), ("0001-WORLD", "1200-GRASA"))
        self.assertEqual(self.t.loaded("1110-KALMT", p), "far")
        self.assertEqual(self.t.loaded("1000-EASTC", p), "parent")
        self.assertEqual(self.t.loaded("0001-WORLD", p), "common")
        self.assertEqual(self.t.loaded("1110-KALMT", self.t.place("Start_Chapt_0002_100")), "here")
        self.assertEqual(self.t.state_point("scg1110_Tifa_AI_Init"), "obl1110_Point_Tifa_Init")
        self.assertEqual(self.t.state_point("scg0001_Tifa_AI_Init"), "")

    def test_the_chapter_2_strand_and_its_gather_route(self):
        self.assertEqual(self.rec["Chapt_0002_120"]["strand"], "Tifa:1110-KALMT")
        self.assertEqual(self.rec["Chapt_0002_120"]["left_behind"], "Tifa=990m")
        self.assertEqual(self.rec["Chapt_0002_120"]["party_elsewhere"], "1")
        self.assertEqual((self.prop["Chapt_0002_100"]["proposal"], self.prop["Chapt_0002_100"]["confidence"]),
                         ("self", "high"))
        self.assertEqual(self.prop["Chapt_0002_120"]["proposal"], "Chapt_0002_100")
        self.assertEqual(self.prop["Chapt_0002_120"]["with_party_init"], "safe")
        self.assertEqual(self.rec["Chapt_0002_120"]["gather_status"], "candidate")

    def test_a_story_split_is_no_strand_but_a_guard_note(self):
        p = self.prop["Chapt_0002_130"]
        self.assertEqual((p["proposal"], p["confidence"]), ("self", "low"))
        self.assertIn("Tifa=500m", p["guard"])
        self.assertEqual(self.rec["Chapt_0002_130"]["strand"], "")
        # The previous step (120) leaves her in Kalm, measured from 130's start.
        self.assertIn("1110-KALMT:obl1110_Point_Tifa_Init", self.rec["Chapt_0002_130"]["prev_placement"])

    def test_no_route_without_a_gather_step(self):
        cat = (self.dir / "catalogue.tsv").read_text(encoding="utf-8")
        alt = self.dir / "catalogue-no100.tsv"
        alt.write_text("\n".join(l for l in cat.splitlines() if not l.startswith("Chapt_0002_100")) + "\n",
                       encoding="utf-8")
        _, _, props = party_setup.build(self.dir, self.dir / "layout.json", alt, self.dir / "no-gather.tsv")
        p = {x["row"]: x for x in props}["Chapt_0002_120"]
        self.assertEqual(p["proposal"], "none")
        self.assertIn("Tifa:1110-KALMT", p["reason"])

    def test_verified_routes_win(self):
        g = self.dir / "gather.tsv"
        g.write_text("row\tgather\tstatus\tevidence\nChapt_0002_120\tChapt_0002_100\tverified\tx\n", encoding="utf-8")
        _, _, props = party_setup.build(self.dir, self.dir / "layout.json", self.dir / "catalogue.tsv", g)
        p = {x["row"]: x for x in props}["Chapt_0002_120"]
        self.assertEqual((p["proposal"], p["confidence"]), ("Chapt_0002_100", "verified"))

    def test_location_jumps_and_unusual_actions(self):
        self.assertEqual([j[0] for j in run_plan.jumps_into(self.t)["2350-GOLDS"]], ["act1110_LocationJump_Far"])
        found, keys = run_plan.unusual_of(self.t, ["act1200_Cinema_Play"], {})
        self.assertEqual(found, ["cinema:act1200_Cinema_Play"])

    def test_run_plan_orders_gather_steps_first_and_holds_none(self):
        cat = [{"row": r, "type": "1", "dev": "0", "chapter_no": "2", "sort": s, "label": r, "gap": ""}
               for r, s in (("A", "1"), ("B", "2"), ("C", "3"), ("D", "4"))]
        props = {"A": {"proposal": "self", "confidence": "high", "reason": ""},
                 "B": {"proposal": "self", "confidence": "high", "reason": ""},
                 "C": {"proposal": "A", "confidence": "medium", "reason": ""},
                 "D": {"proposal": "none", "confidence": "", "reason": "strand"}}
        props["C"]["proposal"] = "Chapt_A"
        cat[0]["row"] = "Chapt_A"
        props["Chapt_A"] = props.pop("A")
        doc = run_plan.run_plan(cat, props, {}, {}, {})
        body = doc.split("## Chapter 2", 1)[1]
        self.assertLess(body.index("`Chapt_A`"), body.index("`B`"))
        self.assertLess(body.index("`B`"), body.index("`C`"))
        self.assertIn("**hold:** strand", body.split("Held back:", 1)[1])
        self.assertIn("| 2 | 2 | 1 | 1 | 0 | 0 |", doc)


# Verified routes the offline model got wrong: row -> the model's proposal (docs/GROUNDWORK.md, "Checked against the
# game"). Chapt_0002_135: the model places the party at the Chocobo Farm house points from the step's own set-up
# (act1210, in 1210-CHOFA); in the game the jump from Kalm left them ~1 km back at the Kalm points, as with 110/120,
# whose set-up actions are also in tables not loaded at Kalm.
MODEL_MISSES = {"Chapt_0002_135": "self"}


@unittest.skipUnless(HAVE_REAL, "vanilla export or level layout not found")
class RealExport(unittest.TestCase):
    """The model must reproduce what the game showed in Chapter 2 (docs/CORE.md), without data/gather.tsv."""

    @classmethod
    def setUpClass(cls):
        with tempfile.TemporaryDirectory() as d:
            recs, _, props = party_setup.build(EXPORT, None, None, Path(d) / "none.tsv")
        cls.prop = {p["row"]: p for p in props}
        cls.rec = {r["row"]: r for r in recs}

    def test_chapter_2_as_seen_in_the_game(self):
        for row in ("Chapt_0002_010", "Chapt_0002_030", "Chapt_0002_100", "Chapt_0002_130"):
            self.assertEqual(self.prop[row]["proposal"], "self", row)
        for row in ("Chapt_0002_110", "Chapt_0002_120"):
            self.assertEqual(self.prop[row]["proposal"], "Chapt_0002_100", row)
            self.assertIn("Tifa:1110-KALMT", self.rec[row]["strand"], row)

    def test_model_misses_are_still_misses(self):
        # When the model learns a miss, drop it from MODEL_MISSES (and the note in docs/GROUNDWORK.md).
        ok = party_setup.verified()
        for row, said in MODEL_MISSES.items():
            self.assertEqual(self.prop[row]["proposal"], said, row)
            self.assertNotEqual(said, ok[row], row)

    def test_shipped_files_match(self):
        shipped = {r["row"]: r for r in party_setup.read_tsv(party_setup.DATA / "gather_proposals.tsv")}
        ok = party_setup.verified()
        for row, p in self.prop.items():
            if row in ok:  # shipped with the verified route; the model's own proposal must agree with the game
                self.assertEqual(p["proposal"], MODEL_MISSES.get(row, ok[row]), row)
            else:
                self.assertEqual(shipped[row]["proposal"], p["proposal"],
                                 f"{row}: data/gather_proposals.tsv is stale: run tools/party_setup.py")
