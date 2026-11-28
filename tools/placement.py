"""Offline model of where a story step's set-up leaves the party, and whether the tables its states live in stay loaded.

Library for tools/party_setup.py and tools/run_plan.py. See docs/GROUNDWORK.md.

What the tables say (read 2026-11-25 from the vanilla export, Epic 1.005):
- A party member is a registry object (`opy0001_Tifa`, ResidentObject.csv, main location 0001-WORLD). Its slots
  (attributes `AI`, `TargetIcon`, `OnOff`, `MotionState`, ...) each hold a state from one location's StateChange table.
- A Chapter row's `ObjectIDList_Array` names AssignStateChange sets (`asc1110_KALMT_Ch02_010`), one per location.
  A set is either (attribute, state, object) triples, or a list of branch sets (`..._branch0#1110-KALMT`).
- An `AI` state whose enter actions include a Type 4 action (SetPosition: point, object) stands the member at that
  point (`scg1110_Tifa_AI_Ch02_Init` -> `obl1110_Point_Tifa_Init`, Kalm). An AI state with no SetPosition
  (`scg0001_Tifa_AI_Init`) is the open-world follow state.
- The chapter start is the ChapterReset chain for the chapter row, then the chapter row's own sets. A step jump
  applies only the step's own sets on top (no reset).

Chapter 2's crash, read this way: the chapter start leaves every member in Kalm `AI` states at Kalm points. Step 100's
Kalm set moves them all to `scg0001_*_AI_Init` (follow), so the party comes to Cloud. Steps 110 and 120 assign no
party slot, so after a jump the members keep Kalm states; a teleport 1 km away unloads Kalm's table under them, and
the next save-data export reads freed rows (docs/CORE.md). The model predicts this from the tables alone.

Positions come from the level layout export (`level-layout-points.json`: every placed point with its field and
level package, in the level's own frame). Locations come from LocationResident.ChildLocationID_Array (the tree) and
ResidentObject.MainLocation (which persistent level a location belongs to).
"""
from __future__ import annotations

import glob
import json
import math
from collections import Counter, defaultdict
from pathlib import Path

try:
    from tools.export import read_table
except ImportError:
    from export import read_table

COMMON = {"0000-COMON", "0001-WORLD", "Resident"}
PLAYABLE = {"Cloud", "Barret", "Tifa", "Aerith", "RedXIII", "Yuffie", "CaitSith", "Zack"}
EMPTY = "0    | "
NEAR_M = 300      # a location table counts as loaded when the start point is this close to the location's points
AREA_M = 150      # a start point belongs to the nearest area within this distance
GATHER_M = 30     # the core's gather check (jump.lua gather_cm)
FAR_M = 200       # the core's party_left_behind guard (jump.lua party_far_cm)
CELL = 100000     # spatial grid cell (cm): nearest() looks one cell around, so it is exact up to 1 km
DEFAULT_LAYOUT = Path(r"D:\FF7RebirthModding\DataTableIndex\Output\Layout\level-layout-points.json")


def _clean(values: list[str]) -> list[str]:
    return [v for v in values if v and v != EMPTY and not v.startswith("0    |")]


class Tables:
    """The vanilla tables the model reads. `export` is the folder holding Resident/ and Field/."""

    def __init__(self, export: Path, layout: Path | None = None):
        self.export = export
        self.states, self.assign, self.actions, self.groups = {}, {}, {}, {}
        for f in sorted(glob.glob(str(export / "Field" / "*" / "StateChange.csv"))) + [str(export / "Resident" / "StateChange.csv")]:
            loc = _loc(f)
            for r in _rows(f):
                self.states.setdefault(r["Name"], (loc, r))
        for f in sorted(glob.glob(str(export / "Field" / "*" / "AssignStateChange.csv"))) + [str(export / "Resident" / "AssignStateChange.csv")]:
            loc = _loc(f)
            for r in _rows(f):
                self.assign.setdefault(r["Name"], (loc, r))
        for f in sorted(glob.glob(str(export / "Field" / "*" / "Action.csv"))) + [str(export / "Resident" / "Action.csv")]:
            loc = _loc(f)
            for r in _rows(f):
                self.actions.setdefault(r["Name"], (loc, r))
        for f in sorted(glob.glob(str(export / "**" / "ActionGroup.csv"), recursive=True)):
            for r in _rows(f):
                self.groups.setdefault(r["Name"], [x for k, v in r.items() if k.endswith("_Array") for x in _clean(v)])
        self.parent, self.main = {}, {}
        for r in _rows(export / "Resident" / "LocationResident.csv"):
            for child in _clean(r.get("ChildLocationID_Array", [])):
                self.parent[child] = r["Name"]
        mains: dict[str, Counter] = defaultdict(Counter)
        self.object_level = {}
        for r in _rows(export / "Resident" / "ResidentObject.csv"):
            if r.get("EntryLocation") and r.get("MainLocation"):
                mains[r["EntryLocation"]][r["MainLocation"]] += 1
                self.object_level[r["Name"]] = r["MainLocation"]
        self.main = {loc: c.most_common(1)[0][0] for loc, c in mains.items()}
        self.party_entries = {r["Name"]: r for r in _rows(export / "Resident" / "PartyEntry.csv")}
        self.resets = {r["Name"]: r for r in _rows(export / "Resident" / "ChapterReset.csv")}
        self.points: dict[str, dict] = {}
        self.point_count: dict[str, int] = {}
        self.field_points: dict[str, list[tuple[float, float, float]]] = defaultdict(list)
        self.grid: dict[str, dict[tuple[int, int], list]] = {}
        self._area: dict = {}
        if layout and Path(layout).exists():
            self.load_layout(json.loads(Path(layout).read_text(encoding="utf-8")))

    # -- locations -------------------------------------------------------------------------------------------------
    def load_layout(self, data: dict) -> None:
        for name, entries in data["points"].items():
            good = [e for e in entries if e.get("translation")]
            if not good:
                continue
            self.points[name.lower()] = good[0]
            self.point_count[name.lower()] = len(good)
            for e in good:
                self.field_points[e["field"]].append(tuple(e["translation"]))
        for loc, pts in self.field_points.items():
            g = self.grid[loc] = defaultdict(list)
            for p in pts:
                g[(int(p[0] // CELL), int(p[1] // CELL))].append(p)

    def ancestors(self, loc: str) -> list[str]:
        out, seen = [], set()
        while loc in self.parent and loc not in seen:
            seen.add(loc)
            loc = self.parent[loc]
            out.append(loc)
        return out

    def level(self, loc: str) -> str:
        """The persistent level a location belongs to (0001-WORLD for the open world and everything streamed in it)."""
        if loc in COMMON:
            return "0001-WORLD" if loc != "Resident" else "Resident"
        return self.main.get(loc) or next((self.main[a] for a in self.ancestors(loc) if a in self.main), loc)

    def nearest(self, xyz, loc: str) -> float | None:
        """Metres from xyz to the nearest point of a location (inf beyond ~1 km; None when it has no points)."""
        g = self.grid.get(loc)
        if not g or xyz is None:
            return None
        cx, cy = int(xyz[0] // CELL), int(xyz[1] // CELL)
        best = math.inf
        for i in range(cx - 1, cx + 2):
            for j in range(cy - 1, cy + 2):
                for p in g.get((i, j), ()):
                    best = min(best, math.dist(xyz[:2], p[:2]))
        return best / 100.0

    def place(self, point: str, prefer: frozenset = frozenset()) -> dict | None:
        """{point, field, level, area, xyz, package} for a placed point, or None when the layout doesn't have it.

        prefer: locations whose tables the step's own sets use. Some interiors are built in the open-world frame on
        top of other places (the Temple of the Ancients overlaps Nibelheim and the Under Saucer desert), so a
        nearby area the step itself sets up wins over a closer one it doesn't."""
        e = self.points.get(point.lower()) if point else None
        if not e:
            return None
        field, xyz = e["field"], tuple(e["translation"])
        level = self.level(field)
        area = field
        if field == "0001-WORLD" or field in COMMON or self.parent.get(field) == "0001-WORLD":
            area = self.area_of(xyz, level, prefer) or field
        return {"point": point, "field": field, "level": level, "area": area, "xyz": xyz,
                "package": e.get("package", "").rsplit("/", 1)[-1]}

    def area_of(self, xyz, level: str, prefer: frozenset = frozenset()) -> str | None:
        """The deepest location of `level` (below the regions) with a point within AREA_M of xyz."""
        key0 = (tuple(xyz), level, prefer)
        if key0 not in self._area:
            self._area[key0] = self._area_of(xyz, level, prefer)
        return self._area[key0]

    def _area_of(self, xyz, level: str, prefer: frozenset) -> str | None:
        best = None
        for loc in self.field_points:
            if loc in COMMON or self.level(loc) != level or self.parent.get(loc) in (None, "0001-WORLD"):
                continue
            d = self.nearest(xyz, loc)
            if d is not None and d <= AREA_M:
                set_up = loc in prefer or any(a in prefer for a in self.ancestors(loc))
                key = (not set_up, round(d / 25), -len(self.ancestors(loc)), d)
                if best is None or key < best[0]:
                    best = (key, loc)
        return best[1] if best else None

    def loaded(self, table: str, start: dict | None) -> str:
        """Whether a state table stays loaded at a start place.

        common (0000/0001/Resident), here (the start's own area), parent (an area or region above it: assumed loaded
        across the whole area, unchecked), near (another location with a point within NEAR_M), far, other_level
        (another persistent level), unknown (no layout data)."""
        if table in COMMON:
            return "common"
        if not start:
            return "unknown"
        if self.level(table) != start["level"]:
            return "other_level"
        if table == start["area"] or table == start["field"]:
            return "here"
        if table in self.ancestors(start["area"]):
            return "parent"
        d = self.nearest(start["xyz"], table)
        if d is None:
            return "unknown"
        return "near" if d <= NEAR_M else "far"

    # -- assignments -----------------------------------------------------------------------------------------------
    def expand_assign(self, name: str, seen: set | None = None) -> list[tuple[str, str, str, str]]:
        """(state's table, attribute, state, object) for an AssignStateChange set, branches expanded.

        The table is where the state is defined (the set may live elsewhere: Kalm's set assigns 0001-WORLD states)."""
        seen = set() if seen is None else seen
        if name in seen or name not in self.assign:
            return []
        seen.add(name)
        loc, r = self.assign[name]
        attrs = _clean(r.get("AttributeNameList_Array", []))
        states = _clean(r.get("StateChangeIDList_Array", []))
        objs = _clean(r.get("ObjectIDList_Array", []))
        if not attrs and not states:
            out = []
            for o in objs:
                out += self.expand_assign(o, seen)
            return out
        return [(self.states[s][0] if s in self.states else loc, a, s, o) for a, s, o in zip(attrs, states, objs)]

    def expand_actions(self, names: list[str], depth: int = 0) -> list[str]:
        out = []
        for n in names:
            if n in self.groups and depth < 8:
                out += self.expand_actions(self.groups[n], depth + 1)
            else:
                out.append(n)
        return out

    def action_type(self, name: str) -> str:
        return self.actions[name][1].get("Type", "?") if name in self.actions else "?"

    def state_table(self, state: str) -> str:
        return self.states[state][0] if state in self.states else "?"

    def state_point(self, state: str) -> str:
        """The point an AI state stands its member at (its SetPosition enter action), or '' (follows the leader)."""
        if state not in self.states:
            return ""
        r = self.states[state][1]
        for a in _clean(r.get("EnterActionList_Array", [])):
            if self.action_type(a) == "4":
                args = _clean(self.actions[a][1].get("StringArgumentList_Array", []))
                if args:
                    return args[0]
        return ""

    def reset_chain(self, chapter: str) -> list[dict]:
        out, name, seen = [], chapter, set()
        while name in self.resets and name not in seen:
            seen.add(name)
            out.append(self.resets[name])
            name = self.resets[name].get("NextID", "")
        return out


def _loc(path) -> str:
    p = Path(path).parent.name
    return "Resident" if p == "Resident" else p


def _rows(path) -> list[dict]:
    path = Path(path)
    return read_table(path) if path.exists() else []


def is_party(obj: str) -> bool:
    return obj.startswith("opy")


def member_of(obj: str) -> str:
    """opy0001_Tifa -> Tifa; opy2350_redXIII -> RedXIII (level-specific party objects use their own case)."""
    name = obj.split("_", 1)[1] if "_" in obj else obj
    return {"aerith": "Aerith", "barret": "Barret", "caitsith": "CaitSith", "cloud": "Cloud", "redxiii": "RedXIII",
            "red": "RedXIII", "tifa": "Tifa", "yuffie": "Yuffie", "zack": "Zack"}.get(name.lower(), name)


class Slots:
    """Party slots: (object, attribute) -> (state, table, set_by)."""

    def __init__(self, items: dict | None = None):
        self.items = dict(items or {})

    def copy(self) -> "Slots":
        return Slots(self.items)

    def apply(self, assignments, set_by: str) -> None:
        for table, attr, state, obj in assignments:
            if is_party(obj):
                self.items[(obj, attr)] = (state, table, set_by)

    def members(self) -> list[str]:
        return sorted({o for o, _ in self.items})


def chapter_start(t: Tables, chapter_row: dict) -> Slots:
    s = Slots()
    for r in t.reset_chain(chapter_row["Name"]):
        objs, attrs, states = r.get("ObjectID_Array", []), r.get("AttributeName_Array", []), r.get("StateChangeID_Array", [])
        s.apply([(t.state_table(st), a, st, o) for o, a, st in zip(objs, attrs, states)], "reset")
    for a in _clean(chapter_row.get("ObjectIDList_Array", [])):
        s.apply(t.expand_assign(a), "chapter")
    return s


def step_assignments(t: Tables, row: dict, kept_actions: list[str] | None = None) -> list[tuple[str, str, str, str]]:
    """A step row's party-relevant assignments: its sets, then any SetPosition action on a party object."""
    out = []
    for a in _clean(row.get("ObjectIDList_Array", [])):
        out += t.expand_assign(a)
    for a in t.expand_actions(kept_actions if kept_actions is not None else _clean(row.get("DebugActionIdList_Array", []))):
        if t.action_type(a) == "4":
            args = _clean(t.actions[a][1].get("StringArgumentList_Array", []))
            if len(args) > 1 and is_party(args[1]):
                out.append((t.actions[a][0], "Position", "@" + args[0], args[1]))
    return out


def leader_of(row_name: str, party_entry: dict | None = None) -> str:
    """The controlled member: the first of the step's party set (PartyEntry PlayerTable), else Cloud (Zack in his
    segment). 2026-11-28: Red XIII leads Chapter 10 200-290, Cait Sith the Shinra Manor (Chapter 11 500-545), Tifa
    Chapter 9 510-730, Yuffie Chapter 7 250-430, Aerith much of Chapter 13; taking Cloud for the player there left his
    own set-up spot out of the model (10_220/230 failed party_left_behind Cloud=587 m)."""
    if "Zack" in row_name:
        return "Zack"
    first = _clean((party_entry or {}).get("PlayerTable_Array", []) or [])[:1]
    name = member_of(first[0][3:]) if first and first[0].startswith("pt_") else ""
    return name if name in PLAYABLE else "Cloud"


def judge(t: Tables, slots: Slots, start: dict | None, leader: str) -> dict:
    """Per member: where the set-up leaves it, and the risks at `start`.

    Returns {"members": {member: {...}}, "far_ai": [...], "far_other": [...], "left_behind": [...], "unknown": [...]}.
    far_ai: a member whose AI state's table won't be loaded at the start (the Chapter 2 strand; blocking).
    far_other: another slot (TargetIcon, OnOff...) in such a table (seen harmless at 2130/2135; watch).
    left_behind: a member stood at a point further than FAR_M from the start (the core's guard would fail loudly).
    """
    out = {"members": {}, "far_ai": [], "far_other": [], "left_behind": [], "unknown": []}
    by_member: dict[str, dict] = defaultdict(dict)
    level = start["level"] if start else "0001-WORLD"
    for (obj, attr), (state, table, set_by) in slots.items.items():
        if t.object_level.get(obj, "0001-WORLD") == level:  # the party objects of the start's level only
            by_member[obj][attr] = (state, table, set_by)
    for obj, attrs in sorted(by_member.items()):
        m = member_of(obj)
        info = {"object": obj, "leader": m == leader or m not in PLAYABLE}  # story props (AerithAge7) not judged
        ai = attrs.get("AI")
        pos = attrs.get("Position")
        point = pos[0][1:] if pos else (t.state_point(ai[0]) if ai else "")
        info["ai"] = ai[0] if ai else ""
        info["ai_table"] = ai[1] if ai else ""
        info["set_by"] = (pos or ai or ("", "", ""))[2]
        info["point"] = point
        p = t.place(point) if point else None
        info["point_area"] = p["area"] if p else ""
        info["follows"] = bool(ai) and not point
        info["dist_m"] = ""
        if p and start and p["level"] == start["level"]:
            info["dist_m"] = round(math.dist(p["xyz"][:2], start["xyz"][:2]) / 100)
        info["ai_loaded"] = t.loaded(ai[1], start) if ai else "unassigned"
        others = {a: t.loaded(v[1], start) for a, v in attrs.items() if a not in ("AI", "Position")}
        info["other_far"] = sorted(a for a, v in others.items() if v in ("far", "other_level"))
        out["members"][m] = info
        if info["leader"]:
            continue
        if info["ai_loaded"] in ("far", "other_level"):
            out["far_ai"].append(f"{m}:{info['ai_table']}")
        elif info["ai_loaded"] == "unknown":
            out["unknown"].append(m)
        if info["other_far"]:
            out["far_other"].append(f"{m}:{'+'.join(info['other_far'])}")
        if info["dist_m"] != "" and info["dist_m"] > FAR_M:
            out["left_behind"].append(f"{m}={info['dist_m']}m")
    return out


def passes(v: dict) -> bool:
    return not v["far_ai"] and not v["left_behind"]


def gathers_at(v: dict) -> bool:
    """A gather step's set-up brings the party to the player standing at the chapter start (no teleport)."""
    if v["far_ai"] or v["unknown"]:
        return False
    for m, info in v["members"].items():
        if info["leader"] or info["ai_loaded"] == "unassigned":
            continue
        if not info["follows"] and not (info["dist_m"] != "" and info["dist_m"] <= GATHER_M):
            return False
    return True


def compact(v: dict) -> str:
    """'Tifa=1110-KALMT:obl1110_Point_Tifa_Init(12m) Aerith=follow(0001-WORLD)' for the TSV."""
    parts = []
    for m, i in sorted(v["members"].items()):
        if i["leader"]:
            continue
        if not i["ai"] and not i["point"]:
            parts.append(f"{m}=unassigned")
        elif i["follows"]:
            parts.append(f"{m}=follow({i['ai_table']})")
        else:
            d = f"({i['dist_m']}m)" if i["dist_m"] != "" else ""
            parts.append(f"{m}={i['point_area'] or i['ai_table']}:{i['point']}{d}")
    return " ".join(parts)
