"""Tests for the offline tools. Synthetic fixtures always run; checks against the real vanilla export run when
STORYSTEPS_EXPORT (or the default path) points at its Resident CSV folder, and are skipped otherwise."""
import re
import csv
import os
import tempfile
import unittest
from pathlib import Path

from tools import build_catalogue, build_pak_spec
from tools.export import read_table

EXPORT = Path(os.environ.get("STORYSTEPS_EXPORT", r"D:\FF7RebirthModding\DataTableIndex\Input\Resident"))
HAVE_EXPORT = (EXPORT / "Chapter.csv").exists()

# Synthetic Chapter rows in the exporter's layout: arrays are a *_Array cell followed by numbered element columns.
HEADER = ["Index", "Name", "DebugActionIdList_Array", "1", "2", "3", "DebugStoryFlag_Array", "1", "2",
          "AddKeyItem_Array", "BootMenuString", "RefMainChapterID", "debugTargetPointName", "DebugPartyListID",
          "ShowFilterLocationId", "Type", "SortValue"]
ROWS = [
    ["0", "Chapt_0002", "", "", "", "", "", "", "", "0    | ", "c2", "", "Start_Chapt_0002", "", "0001-WORLD", "0", "2000"],
    ["1", "Chapt_0002_030", "", "actKeep_A", "actCmn_CardDeckInit_0", "act1000_STF_X", "", "flagA", "",
     "0    | ", "s", "Chapt_0002", "Start_Chapt_0002_030", "Chapt_0002_1", "0001-WORLD", "1", "2030"],
    ["2", "Chapt_0002_140", "", "acgCmn_SetQuestFlag_Debug_Ch02_01", "act2400_Reward_CaitSithSkillBook_Debug", "",
     "", "stfComn_Release_ChocoboMount", "", "0    | ", "s", "Chapt_0002", "Start_Chapt_0002_140", "Chapt_0002_1",
     "0001-WORLD", "1", "2140"],
    ["3", "Chapt_0002_900", "", "actKeep_B", "", "", "", "", "", "0    | ", "s", "Chapt_0002", "Start_Chapt_0002_900",
     "None", "0001-WORLD", "1", "2900"],
]


def write_fixture(folder: Path) -> None:
    with open(folder / "Chapter.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(HEADER)
        w.writerows(ROWS)
    with open(folder / "StoryJump.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(["Index", "Name", "ChapterID", "LocationId"])
        w.writerow(["0", "STORY_JUMP_Ch02", "Chapt_0002", "0001-WORLD"])
    with open(folder / "ChapterReset.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(["Index", "Name", "NextID"])
        # The chain head, and a chain position named like a step (why the location jump uses `_L` clones).
        w.writerows([["0", "Chapt_0002", "Chapt_0002_2"], ["1", "Chapt_0002_030", "Chapt_0002_031"]])
    data = folder / "data"
    data.mkdir()
    (data / "step_labels.tsv").write_text("# c\nChapt_0002_030\tlabel 030\t\nChapt_0002_900\tlate\tdebug\n", encoding="utf-8")
    (data / "targetpoints.tsv").write_text(
        "# c\nStart_Chapt_0002\t0\t0\t0\nStart_Chapt_0002_030\t10000\t0\t5\nStart_Chapt_0002_140\t90000\t0\t5\n"
        "Start_Chapt_0002_900\t-400000.0\t-200000.0\t0.0\n", encoding="utf-8")
    (data / "vetting.tsv").write_text("Chapt_0002_030\tcsp\tprobe\tx\n", encoding="utf-8")
    (data / "cleaning_rules.json").write_text(
        (build_catalogue.DATA / "cleaning_rules.json").read_text(encoding="utf-8"), encoding="utf-8")


class Fixture(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        write_fixture(self.dir)

    def tearDown(self):
        self.tmp.cleanup()

    def test_arrays_are_read_by_position(self):
        rows = {r["Name"]: r for r in read_table(self.dir / "Chapter.csv")}
        self.assertEqual(rows["Chapt_0002_030"]["DebugActionIdList_Array"],
                         ["actKeep_A", "actCmn_CardDeckInit_0", "act1000_STF_X"])
        self.assertEqual(rows["Chapt_0002_030"]["DebugStoryFlag_Array"], ["flagA"])
        self.assertEqual(rows["Chapt_0002_030"]["DebugPartyListID"], "Chapt_0002_1")

    def test_cleaning_drops_only_listed_actions(self):
        spec, report = build_pak_spec.build(self.dir, build_pak_spec.load_rules())
        rows = {r["name"]: r["set"] for r in spec["tables"][0]["rows"]}
        self.assertEqual(rows["Chapt_0002_030"], {"DebugPartyListID": "None",
                                                  "DebugActionIdList_Array": ["actKeep_A", "act1000_STF_X"]})
        self.assertEqual(rows["Chapt_0002_140"]["DebugActionIdList_Array"], [])
        self.assertNotIn("Chapt_0002_900", rows)  # nothing to change: preset already None, nothing dropped
        self.assertNotIn("Chapt_0002", rows)  # chapter rows are never touched
        self.assertIn(["Chapt_0002_030", "actCmn_CardDeckInit_0", "resets the Queen's Blood deck"], report)

    def test_cleaning_reaches_inside_action_groups(self):
        # STATE-DIFF-AUDIT.md F1 (2026-12-03): the deck reset nested in acgCmn_SetFlag_Debug_ChNN.
        rules = dict(build_pak_spec.load_rules(), _groups={
            "acgCmn_SetFlag_Debug_Ch05": ["actCmn_SetFlag_Debug_Ch01_01", "acgInner", "actCmn_Chadley_PV2000_RSW_1"],
            "acgInner": ["actCmn_CardDeckInit_0", "actInner_Keep"],
            "acgClean": ["actA", "actB"]})
        row = {"Name": "Chapt_0005_020", "DebugPartyListID": "None", "DebugStoryFlag_Array": [],
               "DebugActionIdList_Array": ["acgCmn_SetFlag_Debug_Ch05", "acgClean", "actCmn_CardDeckInit_0"]}
        change, dropped = build_pak_spec.clean_row(row, rules)
        self.assertEqual(change["DebugActionIdList_Array"],
                         ["actCmn_SetFlag_Debug_Ch01_01", "actInner_Keep", "actCmn_Chadley_PV2000_RSW_1", "acgClean"],
                         "the group holding a dropped action is inlined without it; a clean group stays a group")
        self.assertEqual([a for a, _ in dropped],
                         ["acgCmn_SetFlag_Debug_Ch05/acgInner/actCmn_CardDeckInit_0", "actCmn_CardDeckInit_0"])

    def test_location_jump_rows(self):
        spec, _ = build_pak_spec.build(self.dir, build_pak_spec.load_rules())
        tables = {t["asset"].rsplit("/", 1)[-1]: t["rows"] for t in spec["tables"]}
        chapter = {r["name"]: r for r in tables["Chapter.uasset"]}
        self.assertEqual(chapter["Chapt_0002_030_L"]["cloneFrom"], "Chapt_0002_030")
        clone = {k: v for k, v in chapter["Chapt_0002_030_L"]["set"].items() if k != "UniqueIndex"}
        self.assertEqual(clone, chapter["Chapt_0002_030"]["set"], "cleaned like its step (with its own UniqueIndex)")
        self.assertEqual(set(chapter["Chapt_0002_900_L"]["set"]), {"UniqueIndex"})
        jumps = tables["StoryJump.uasset"]
        self.assertEqual([j["name"] for j in jumps],
                         ["SSC_LJ_Chapt_0002_030", "SSC_LJ_Chapt_0002_140", "SSC_LJ_Chapt_0002_900"])
        self.assertEqual(jumps[0], {"name": "SSC_LJ_Chapt_0002_030", "cloneFrom": "STORY_JUMP_Ch02",
                                    "set": {"ChapterID": "Chapt_0002_030_L", "LocationId": "0001-WORLD"}})
        self.assertEqual(tables["ChapterReset.uasset"][0],
                         {"name": "Chapt_0002_030_L", "cloneFrom": "Chapt_0002", "set": {}})
        cat = {r["row"]: r for r in build_catalogue.build(self.dir, self.dir / "data")}
        s = cat["Chapt_0002_030"]
        self.assertEqual((s["lj_row"], s["lj_index"], s["lj_flag"]), ("Chapt_0002_030_L", 1, "flagA"))
        self.assertEqual(cat["Chapt_0002_140"]["lj_index"], 2)  # appended after the 1 vanilla row, in sort order
        self.assertEqual(cat["Chapt_0002"]["lj_index"], "")  # chapter rows go through the vanilla row

    def test_without_location_jump_only_chapter_is_touched(self):
        spec, _ = build_pak_spec.build(self.dir, build_pak_spec.load_rules(), with_location_jump=False)
        self.assertEqual([t["asset"] for t in spec["tables"]], [build_pak_spec.ASSET])
        self.assertFalse(any(r["name"].endswith("_L") for r in spec["tables"][0]["rows"]))

    def test_catalogue_fields(self):
        rows = {r["row"]: r for r in build_catalogue.build(self.dir, self.dir / "data")}
        s = rows["Chapt_0002_030"]
        self.assertEqual((s["chapter_no"], s["sort"], s["start_dist_m"], s["in_start_area"], s["csp"]),
                         (2, 2030, "100", 1, "probe"))
        self.assertEqual(rows["Chapt_0002_140"]["gap"], "whistle")
        self.assertEqual(rows["Chapt_0002_140"]["in_start_area"], 0)  # 900 m away
        self.assertEqual(rows["Chapt_0002_900"]["x"], "")  # unloaded sentinel -> unknown
        self.assertEqual(rows["Chapt_0002_900"]["dev"], 1)
        self.assertEqual(rows["Chapt_0002"]["type"], "0")


@unittest.skipUnless(HAVE_EXPORT, "vanilla export not found")
class RealExport(unittest.TestCase):
    def test_030_cleaning_matches_the_row_proven_in_game(self):
        spec, _ = build_pak_spec.build(EXPORT, build_pak_spec.load_rules())
        rows = {r["name"]: r["set"] for r in spec["tables"][0]["rows"]}
        self.assertEqual(rows["Chapt_0002_030"]["DebugActionIdList_Array"], [
            "acgCmn_SetFlag_Debug_Ch02", "acgCmn_Debug_SetTutorialFlag", "actCmn_SetSceneLayerType_Default",
            "actBarretGRSN_Off", "act1110_SetParty_Chapt_0002_010", "actCmn_Disable_PartySet",
            "actCmn_ShowLikability_On", "actCmn_ShowLikability_Event_On", "actCmn_ShowLikability_Aerith_Event_Off",
            "act1000_STF_Chapt_0002_010", "act1000_STF_Chapt_0002_030", "act1000_BGM_Chapt_0002_030"])

    def test_no_step_keeps_a_preset_or_a_listed_action(self):
        rules = build_pak_spec.load_rules()
        spec, _ = build_pak_spec.build(EXPORT, rules)
        changed = {r["name"]: r["set"] for r in spec["tables"][0]["rows"]}
        for row in read_table(EXPORT / "Chapter.csv"):
            if row["Type"] != "1":
                continue
            after = changed.get(row["Name"], {})
            self.assertIn(after.get("DebugPartyListID", row["DebugPartyListID"]), ("None", ""), row["Name"])
            for action in after.get("DebugActionIdList_Array", row["DebugActionIdList_Array"]):
                self.assertFalse(any(rx.match(action) for rx, _ in rules["_drop"]), (row["Name"], action))

    def test_no_step_keeps_a_group_of_only_rewards(self):
        from tools.step_groups import load_actions, expand
        actions, groups = load_actions(EXPORT.parent)
        spec, _ = build_pak_spec.build(EXPORT, build_pak_spec.load_rules())
        changed = {r["name"]: r["set"] for r in spec["tables"][0]["rows"]}
        for row in read_table(EXPORT / "Chapter.csv"):
            if row["Type"] != "1":
                continue
            for a in changed.get(row["Name"], {}).get("DebugActionIdList_Array", row["DebugActionIdList_Array"]):
                leaves = expand(a, groups) if a in groups else []
                if leaves:
                    self.assertFalse(all(actions.get(x) == "28" for x in leaves), (row["Name"], a))

    def test_world_state_actions_are_kept(self):
        spec, report = build_pak_spec.build(EXPORT, build_pak_spec.load_rules())
        removed = {r[1] for r in report}
        self.assertFalse(any("_asc" in a or "_STF_" in a or "SetParty" in a for a in removed))

    def test_location_jump_indices_follow_the_vanilla_rows(self):
        from tools import location_jump
        plan = location_jump.plan(EXPORT)
        vanilla = len(read_table(EXPORT / "StoryJump.csv"))
        self.assertEqual([p["menu_index"] for p in plan], list(range(vanilla, vanilla + len(plan))))
        self.assertTrue(all(p["location"] for p in plan))
        from tools import extra_steps
        steps = {r["Name"] for r in read_table(EXPORT / "Chapter.csv") if r["Type"] == "1"}
        extras = {e["row"]: e["slot_of"] for e in extra_steps.load()}
        self.assertLessEqual({p["step"] for p in plan} - set(extras), steps)
        # Our own steps take a developer row's slot: that row is left out, and the menu stays within the rows the game
        # handles (a 389th crashed it).
        planned = {p["step"] for p in plan}
        self.assertTrue(set(extras) <= planned and not set(extras.values()) & planned)
        self.assertLessEqual(vanilla + len(plan), location_jump.MAX_JUMP_ROWS)

    def test_row_fix_bottomswell_before_the_fight(self):
        # Chapt_0004_080's developer row runs Step055's completion (the boss already beaten); its fix doesn't.
        from tools import build_pak_spec
        rules = build_pak_spec.load_rules()
        row = next(r for r in read_table(EXPORT / "Chapter.csv") if r["Name"] == "Chapt_0004_080")
        change, _ = build_pak_spec.clean_row(row, rules)
        self.assertNotIn("acg1310_DEBUG_ch04_asc080", change["DebugActionIdList_Array"])
        self.assertNotIn("act1310_STF_Chapt_0004_030", change["DebugActionIdList_Array"])
        self.assertIn("stfStory1310_JNONV_Ch04_Step050_010", change["DebugStoryFlag_Array"])

    def test_row_fix_keeps_the_players_chapter_12_date_partner(self):
        # Owner, 2026-11-27: "Keep the player's date partner." The date rows (120-125, 130-135) lose their partner
        # group (set, and for 13x the lock) and run its other members; no partner action is left. The colosseum fight
        # rows (138debug1-3) run the game's own party-by-partner group instead of Barret's (Boss Rematch agreed).
        from tools import build_pak_spec
        rules = build_pak_spec.load_rules()
        rows = {r["Name"]: r for r in read_table(EXPORT / "Chapter.csv")}
        for name in [f"Chapt_0012_12{i}" for i in range(6)] + [f"Chapt_0012_13{i}" for i in range(6)]:
            acts = build_pak_spec.clean_row(rows[name], rules)[0]["DebugActionIdList_Array"]
            self.assertFalse([a for a in acts if "datePartner" in a or a.startswith("acg2350_DEBUG_ch12_asc1")], name)
            self.assertTrue(acts, name)
        for name in [f"Chapt_0012_138debug{i}" for i in (1, 2, 3)]:
            acts = build_pak_spec.clean_row(rows[name], rules)[0]["DebugActionIdList_Array"]
            self.assertIn("acg2350_partySet_datePartner_ch12_beforeColosseum", acts, name)
            self.assertFalse([a for a in acts if "datePartner_ch12_is" in a or a.startswith("acg2350_DEBUG_ch12_asc13")], name)

    def test_row_fix_keeps_the_players_chapter_8_date_partner(self):
        # Owner, 2026-11-27: Chapter 8 too. No partner flag set; party, date music and affinity display follow the
        # save's partner through the game's all-partner (flag-gated) actions.
        from tools import build_pak_spec
        rules = build_pak_spec.load_rules()
        rows = {r["Name"]: r for r in read_table(EXPORT / "Chapter.csv")}
        for name in [f"Chapt_0008_{s}{i}" for s in ("04", "10", "11") for i in range(5)]:
            acts = build_pak_spec.clean_row(rows[name], rules)[0]["DebugActionIdList_Array"]
            self.assertFalse([a for a in acts if "setFlag_datePartner" in a or a.startswith("acg2350_DEBUG_ch08_asc")
                              or re.fullmatch(r"act2350_setParty_ch08_04[0-3]", a)], name)
            if name[-3] != "0":  # 100-114: the party follows the partner
                self.assertIn("acg2350_partySet_datePartner_ch08", acts, name)

    def test_catalogue_progress_is_the_games_not_the_sort(self):
        # The game reports the rswChapterProgress value a step's row sets; the six Chapter 12 date-partner versions sort
        # 12130-12135 but all report 12130 (seen 2026-11-26). Most rows have both equal.
        from tools import build_catalogue
        rows = {r["row"]: r for r in build_catalogue.build(EXPORT)}
        for i in range(6):
            self.assertEqual(rows[f"Chapt_0012_13{i}"]["progress"], 12130)
        self.assertEqual(rows["Chapt_0012_133"]["sort"], 12133)
        self.assertEqual(rows["Chapt_0004_540"]["progress"], 4540)
        # data/lj_progress.tsv: the location row's set-up writes another value on arrival (Chapter 5 020, 2026-11-27);
        # the applied step then sets the row's own.
        self.assertEqual(rows["Chapt_0005_020"]["lj_progress"], 5019)
        self.assertEqual(rows["Chapt_0005_020"]["progress"], 5020)
        self.assertEqual(rows["Chapt_0004_540"]["lj_progress"], "")

    def test_catalogue_setup_point_follows_a_solo_set_up(self):
        # Junon 610 (act1350_SetParty_YuffieSolo) starts Yuffie at her point 39 m away (seen 2026-11-27); the CloudSolo
        # steps place only the others, so they excuse no landing. Other set-ups keep their first named point.
        from tools import build_catalogue
        rows = {r["row"]: r for r in build_catalogue.build(EXPORT)}
        self.assertEqual(rows["Chapt_0004_610"]["setup_point"], "obl1350_Point_Yuffie_ElJunon0010@39")
        for s in ("630", "640", "650", "660", "670", "680"):
            self.assertEqual(rows[f"Chapt_0004_{s}"]["setup_point"], "")
        self.assertTrue(rows["Chapt_0004_570"]["setup_point"].startswith("obl1350_Point_Barret_AlJunonTaihi@"))

    def test_row_fix_starts_chapter_4_steps_080_and_090(self):
        # Chapt_0004_040 completes Step075 without starting Step080; Chapt_0004_090 sets no story at all.
        from tools import build_pak_spec
        rules = build_pak_spec.load_rules()
        rows = {r["Name"]: r for r in read_table(EXPORT / "Chapter.csv")}
        flags40 = build_pak_spec.clean_row(rows["Chapt_0004_040"], rules)[0]["DebugStoryFlag_Array"]
        self.assertIn("stfStory1310_JNONV_Ch04_Step080_010", flags40)
        flags90 = build_pak_spec.clean_row(rows["Chapt_0004_090"], rules)[0]["DebugStoryFlag_Array"]
        for f in ("stfStory1310_JNONV_Ch04_Step075_990", "stfStory1310_JNONV_Ch04_Step080_990",
                  "stfStory1310_JNONV_Ch04_Step090_010"):
            self.assertIn(f, flags90)
        self.assertNotIn("stfStory1310_JNONV_Ch04_Step090_990", flags90)

    def test_every_row_the_core_applies_exists(self):
        # The location jump applies ChangeChapter(<step>) after arrival and the teleport path jumps to <step>: each
        # offered step's own row must be a vanilla Chapter row or one the pak adds (the Abandoned Dock crash).
        from tools import location_jump
        clones, _, _ = location_jump.spec_tables(EXPORT, {})
        names = {r["Name"] for r in read_table(EXPORT / "Chapter.csv")} | {c["name"] for c in clones}
        rows = build_catalogue.build(EXPORT)
        missing = [r["row"] for r in rows if r["type"] == "1" and r["row"] not in names]
        self.assertEqual(missing, [])
        self.assertTrue(all(r["lj_row"] in names for r in rows if r["lj_row"]))

    def test_chapter_clones_have_their_own_unique_index(self):
        from tools import location_jump
        clones, _, _ = location_jump.spec_tables(EXPORT, {})
        vanilla = [int(r["UniqueIndex"]) for r in read_table(EXPORT / "Chapter.csv") if r.get("UniqueIndex")]
        mine = [c["set"]["UniqueIndex"] for c in clones]
        self.assertEqual(len(set(vanilla + mine)), len(vanilla) + len(mine))

    def test_catalogue_matches_the_shipped_file(self):
        rows = build_catalogue.build(EXPORT)
        shipped = build_catalogue.ROOT / "StoryStepsCore" / "catalogue.tsv"
        with tempfile.TemporaryDirectory() as t:
            out = Path(t) / "c.tsv"
            build_catalogue.write(rows, out)
            self.assertEqual(out.read_text(encoding="utf-8"), shipped.read_text(encoding="utf-8"),
                             "StoryStepsCore/catalogue.tsv is stale: run tools/build_catalogue.py")
        labelled = {r[0] for r in build_catalogue.read_tsv(build_catalogue.DATA / "step_labels.tsv")}
        self.assertTrue(all(r["row"] in labelled for r in rows if r["type"] == "1" and not r["dev"]))


if __name__ == "__main__":
    unittest.main()
