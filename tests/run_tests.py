"""Run every offline test of the Story Steps core.

    python -m pip install lupa
    python tests/run_tests.py

1. Compiles every Lua file in StoryStepsCore and tests/game (the game-turn probes) with Lua 5.4 (UE4SS's version).
2. Runs tests/lua/core_test.lua against the shipped catalogue, with a fake game, and tests/lua/adapter_test.lua (the
   UE4SS adapter's object searches, with stand-ins for UE4SS's globals).
3. Runs the Python tool tests (tests/test_tools.py, tests/test_groundwork.py).
"""
import pathlib
import sys
import unittest

from lupa import lua54

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "StoryStepsCore" / "Scripts"
TESTS = ROOT / "tests"


def lua_tests() -> int:
    lua = lua54.LuaRuntime(unpack_returned_tuples=True)
    check = lua.eval("function(src, name) local f, e = load(src, name); return f ~= nil, e end")
    failures = 0
    for script in sorted(SCRIPTS.rglob("*.lua")) + sorted((TESTS / "game").glob("*.lua")):
        ok, error = check(script.read_text(encoding="utf-8"), "@" + script.name)
        if not ok:
            print(f"syntax error: {error}")
            failures += 1
    lua.execute(f'package.path = "{SCRIPTS.as_posix()}/?.lua;{(TESTS / "lua").as_posix()}/?.lua;" .. package.path')
    lua.globals().CATALOGUE_TEXT = (ROOT / "StoryStepsCore" / "catalogue.tsv").read_text(encoding="utf-8")
    for name in ("core_test.lua", "adapter_test.lua", "scheduler_test.lua"):
        try:
            report = lua.execute((TESTS / "lua" / name).read_text(encoding="utf-8"))
        except Exception as exc:  # a Lua error outside a test
            print(f"{name}: FAILED {exc}")
            failures += 1
            continue
        for line in str(report).splitlines():
            print("lua  " + line)
            failures += line.startswith("FAIL")
    return failures


def python_tests() -> int:
    sys.path.insert(0, str(ROOT))
    suite = unittest.defaultTestLoader.loadTestsFromNames(["tests.test_tools", "tests.test_groundwork"])
    result = unittest.TextTestRunner(verbosity=1).run(suite)
    return len(result.failures) + len(result.errors)


def main() -> int:
    failures = lua_tests() + python_tests()
    print("all passed" if failures == 0 else f"{failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
