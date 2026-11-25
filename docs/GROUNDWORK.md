# Groundwork for the in-game checks (offline, 2026-11-25)

Everything here was read from the vanilla tables and the level layout export, with no game input. It turns each
chapter's game run into checking, not discovery: per step, where its set-up leaves the party, whether the party
would be stranded in a table that unloads (the Chapter 2 crash, [CORE.md](CORE.md)), a proposed gather route, where
its start point is, and what placement it needs. The per-chapter plan is [RUN-PLAN.md](RUN-PLAN.md).

**Nothing here is a fact about the game until a game run confirms it.** The core still uses only `data/gather.tsv`.

## Files

| File | Tool | What it holds |
| --- | --- | --- |
| `data/party_setup.tsv` | `tools/party_setup.py` | Per step: party action, where the start point is, where a jump leaves each member, where the previous step left them, `strand`, `watch`, `left_behind`, `party_elsewhere`, the route |
| `data/party_placement.tsv` | `tools/party_setup.py` | Per step and member: AI state, its table, who set it, the point, the distance from the start, whether the table stays loaded |
| `data/gather_proposals.tsv` | `tools/party_setup.py` | Per step: proposed route (`self`, a gather step, `none`, `unknown`), confidence, guard note, whether `asc0001_Party_Init` would do instead, the reason |
| `data/start_points_layout.tsv` | `tools/run_plan.py` | The 30 start points the game hasn't given coordinates for, placed from the layout |
| `data/hard_groups.tsv` | `tools/run_plan.py` | Temple, other-level, interior and unread-point steps: the placement each needs and anything unusual |
| `docs/RUN-PLAN.md` | `tools/run_plan.py` | Per chapter: check order, expected routes, what to hold back |

```
python tools/party_setup.py --export D:\FF7RebirthModding\DataTableIndex\Input
python tools/run_plan.py --export D:\FF7RebirthModding\DataTableIndex\Input
```

Both take `--layout` (default `D:\FF7RebirthModding\DataTableIndex\Output\Layout\level-layout-points.json`). The
tests are in `tests/test_groundwork.py` (a synthetic Kalm fixture, plus Chapter 2 against the real export).

## How the party is read (`tools/placement.py`)

- A party member is a registry object (`opy0001_Tifa`, `ResidentObject.csv`, main location `0001-WORLD`). Its slots
  (`AI`, `TargetIcon`, `OnOff`, `MotionState`, ...) each hold a state from one location's `StateChange` table.
  Separate levels have their own party objects (`opy2350_tifa` at the Gold Saucer, `opy1360_*` on the cargo ship,
  `opy3120_*`, `opy4000_*`); the model judges the objects of the start's own level.
- A Chapter row's `ObjectIDList_Array` names `AssignStateChange` sets, one per location; a set is either (attribute,
  state, object) triples or a list of branch sets (`asc1110_KALMT_Ch02_010_branch0#1110-KALMT`).
- An `AI` state whose enter actions include a Type 4 action (SetPosition: point, object) stands the member at that
  point (`scg1110_Tifa_AI_Ch02_Init` → `obl1110_Point_Tifa_Init`). An `AI` state without one
  (`scg0001_Tifa_AI_Init`) is the open-world follow state.
- **The chapter start** is the `ChapterReset` chain for the chapter row (`NextID`), then the chapter row's sets.
  **A jump** applies the step's own sets on top, plus any SetPosition action on a party object in its cleaned
  action list. **A gather route** applies the gather step's sets, then the step's.
- **Where things are:** the layout export holds every placed point with its field and level package
  (63,909 points). A start point's *area* is the deepest location with a point within 150 m. `LocationResident`
  gives the location tree (`0001-WORLD` → `1000-EASTC` → `1100-MIDGA` → `1110-KALMT`); `ResidentObject.MainLocation`
  gives the persistent level of each location (`0001-WORLD` for everything streamed in the open world; `1360-FERRY`,
  `2350-GOLDS`, `2430-GONGS`, `3120-CAPTL`, `4000-MIDGR` are levels of their own).
- **Whether a state's table stays loaded at the start:** `common` (0000, 0001, Resident), `here` (the start's own
  area), `parent` (an area or region above it; assumed loaded across the area, unchecked), `near` (another location
  with a point within 300 m), `far`, `other_level`.
- **Verdicts per step:**
  - `strand`: a member other than the leader whose `AI` state's table is `far` or on another level. This is the
    Chapter 2 crash cause; it blocks `self`.
  - `watch`: another slot (`TargetIcon`, `OnOff`) in such a table. Seen harmless at 2130 and 2135 (Red XIII's Kalm
    `TargetIcon`); not blocking.
  - `left_behind`: a member stood more than 200 m from the start. If the member is visible, the core's
    `party_left_behind` guard fails the jump.
- **Proposals:** `self` when there is no strand; otherwise the latest earlier step of the chapter whose set-up,
  applied at the chapter start with no teleport, leaves every member following (or within 30 m), and after which the
  step has no strand; otherwise `none`. `unknown` when the start is on another level than the chapter start, or not
  in the layout. Confidence: `high`; `medium` when it relies on a `parent`/`near` table more than 300 m away or a
  `watch` slot; `low` when the story stands members over 200 m away (the guard note).

**Checked against the game (Chapter 2, `tests/test_groundwork.py`):** with `data/gather.tsv` ignored, the model
gives `self` for 010–100, 130 and 135, and gives 110 and 120 a strand (Tifa, Aerith, Barret, Red XIII in
`1110-KALMT` states, 909–1,095 m back at the Kalm points) with 100 as the route. That is what the game showed. The
positions it gives for the stranded members (Aerith at (67404, −100979)) are the ones the crash review read live.

**One miss (2026-11-25, the Chapter 2 vetting run, Evidence-20261125b):** the model gives `self` for 135, but its
own jump from Kalm left the party ~1 km back at the Kalm points (`party_left_behind`); it needs the route via 100,
like 110 and 120. The model places the party at the Chocobo Farm house points from the step's own set-up
(`act1210_SetParty_Init`, in `1210-CHOFA`). The likely cause: a set-up action in a location table that isn't loaded
at the jump doesn't run (110's and 120's are in `1210-CHOFA` and `1200-GRASA` too). Until the model knows that,
its `self` for a step whose placement comes from such an action is unproven; the vetting tool tries `self` first and
holds or reroutes on the guard. Listed in `MODEL_MISSES` (`tests/test_groundwork.py`).

**The layout's frame:** 306 of the 307 start points read in the game equal the layout's points plus one fixed offset
per region (three regions), so the layout's positions are sound; the core resolves start points live anyway.

## What changes the plan

1. **The Chapter 2 strand is rare.** Only 5 of the 262 real steps have one: Chapter 2's 110, 120 (verified via 100),
   180 and 190 (proposed via 140), and `Chapt_0010_410` (Yuffie in a `2560-GIZOV` state; no route). Every other
   step's own set-up, or the chapter start, leaves the party in tables that stay loaded. So most chapters need no
   gather steps at all: expect `self` almost everywhere.
2. **The core's 200 m guard would fail 49 `self` steps where the story itself splits the party** (Chapter 8's Gold
   Saucer date with the party spread over the squares, Chapter 4's Junon parade with Yuffie 500–700 m off,
   Chapter 10's Cave of the Gi, Chapter 11's party waiting in town, Chapter 3's mine split). Their tables stay
   loaded, so these are not strands. Either those members are hidden (the guard only counts visible members) or
   the guard needs a per-step allowance, which the game run decides. Each is listed with its `guard` note.
3. **`asc0001_Party_Init` (in `0001-WORLD`) is the game's own party reset:** 50 slots, every member's `AI`,
   `TargetIcon`, `OnOff`, `MotionState` and attachments set to the open-world defaults. It is the only set in
   `SafetyStateChange` (`ssc_0001_Party_Init`). The model says it fixes all four Chapter 2 strands on its own
   (`with_party_init = safe`), so adding it to a strand step's `ObjectIDList_Array` in the shared pak (before the
   step's own sets) could replace gather routes. Untested; it doesn't fix `Chapt_0010_410`, whose own set-up
   assigns the Gi village state. The game's "LeaveTown" sets (`asc1310_JNONV_Ch04_00_LeaveTown`,
   `asc2250_CORLM_Ch07_030_LeaveTown`, `asc2410_GONGV_Ch09_220_LeaveTown`, `asc2610_Ch11_Leave`) do the same for
   their town.
4. **Other levels have vanilla location jumps that land on or next to their start points.** Action Type 17 is the
   game's location jump (target level, target point, a dummy-save action). 39 of the 52 other-level steps have one
   that lands within 300 m of the start, several exactly on it (`act2350_US_locationJump_ToUnderSaucer` targets
   `Start_Chapt_0008_560`; `act2420_LocJump_2430GONGS` lands on `Start_Chapt_0009_710`). Running one of these
   (redirected into a cleaned row, as the whistle reward was) is the obvious lead for the other-level steps;
   `data/hard_groups.tsv` names the best candidate for each.
5. **The Temple of the Ancients is 51 real steps**, not 48 (the 48 counted only the first-release candidates). 50
   are in the open-world level (teleport, interior streaming; 44 start in `3110-TEMPL`, 6 in `3111-TEMPN`); one
   (`Chapt_0013_301`) has no placed start point. The party model finds no strand in any of them. The other 4 real
   Chapter 13 steps are open world.
6. **Type 101 is `actCmn_PartyWarp`** (and `_StableStreaming`, `_250cm`): the game's own "bring the party to the
   player". Moving members didn't help in Chapter 2 (their states stayed Kalm's), so it is no fix for a strand, but
   it may answer the guard in item 2.

## Limits

- Which set-ups run where can't be read: a set or action from a location's table may only run when that location is
  loaded. The model applies every set. (Chapter 2's Type 15 party actions from `1210-CHOFA` and `1200-GRASA` are
  an example: the game didn't seem to run them at a Kalm start.)
- The non-party objects that also went stale in Chapter 2 (`obj1110_AutoWalkType`) are not modelled: they were in
  the same Kalm state at 2100, which never crashed, so the party's placement is the usable marker.
- `parent` assumes an area's table (`2400-GONGA`, `2600-NIBLA`) stays loaded anywhere in the area. Steps relying on
  it more than 300 m out are `medium`.
- Areas come from distances to placed points. The Temple interior is built in the open-world frame on top of
  Nibelheim and the Under Saucer desert; an area the step's own sets come from wins over a closer one, which fixes
  the four steps that landed nearest a Temple point (`Chapt_0008_600`, `Chapt_0011_020`, `_070`, `_805`).
- Hard groups: `interior` is read from labels and streaming actions, as before, so it is approximate (Chapter 10's
  Cave of the Gi steps carry no such label and count as open world).
- Members with no state from the reset, the chapter or the step (`unassigned`) keep whatever they had before the
  Chapter Select; the model treats them as harmless.
