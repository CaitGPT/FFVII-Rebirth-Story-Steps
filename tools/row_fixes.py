"""Per-row corrections to developer step rows that don't match their place in the story (data/cleaning_rules.json,
`row_fixes`). Used by the pak (build_pak_spec.clean_row) and by the step names (story_names), so both see the same
state.

    {"<row>": {"replace_actions": {"<action or group>": ["<action>", ...]}, "add_flags": ["<story flag>", ...],
               "why": "..."}}
"""
from __future__ import annotations

import json
from pathlib import Path

RULES = Path(__file__).resolve().parents[1] / "data" / "cleaning_rules.json"


def load(path: Path | None = None) -> dict:
    return json.loads((path or RULES).read_text(encoding="utf-8")).get("row_fixes", {})


def apply(rules_or_fixes: dict, row: str, actions: list[str], flags: list[str]) -> tuple[list[str], list[str]]:
    """The row's debug actions and story flags after its fix (unchanged lists when it has none)."""
    fixes = rules_or_fixes.get("row_fixes", rules_or_fixes) if "row_fixes" in rules_or_fixes else rules_or_fixes
    fix = fixes.get(row) if isinstance(fixes, dict) else None
    if not fix or not isinstance(fix, dict) or "why" not in fix:
        return list(actions), list(flags)
    out = []
    for a in actions:
        out.extend(fix.get("replace_actions", {}).get(a, [a]))
    fl = list(flags) + [f for f in fix.get("add_flags", []) if f not in flags]
    return out, fl
