"""Read the vanilla table exports (CSV, one per table) the way the exporter writes them.

An array column is a header named `<Field>_Array`, followed by one column per element whose headers are plain numbers
(`1`, `2`, ...). Those numbers repeat between arrays, so arrays are read by position, never by header name. An empty
array may also show as a single cell such as `0    | `.
"""
from __future__ import annotations

import csv
from pathlib import Path


def read_table(path: Path) -> list[dict]:
    """Rows as dicts: scalar fields by name, every `<Field>_Array` as a list of its non-empty elements."""
    with open(path, encoding="utf-8-sig", newline="") as handle:
        rows = list(csv.reader(handle))
    header, body = rows[0], rows[1:]
    layout: list[tuple[str, list[int] | int]] = []
    i = 0
    while i < len(header):
        name = header[i]
        if name.endswith("_Array"):
            j = i + 1
            while j < len(header) and header[j].isdigit():
                j += 1
            layout.append((name, list(range(i + 1, j))))
            i = j
        else:
            layout.append((name, i))
            i += 1
    out = []
    for row in body:
        record: dict = {}
        for name, where in layout:
            if isinstance(where, list):
                record[name] = [row[k] for k in where if k < len(row) and row[k] != ""]
            else:
                record[name] = row[where] if where < len(row) else ""
        out.append(record)
    return out


def by_name(rows: list[dict]) -> dict[str, dict]:
    return {row["Name"]: row for row in rows}
