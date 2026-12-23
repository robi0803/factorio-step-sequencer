#!/usr/bin/env python3
"""Runs the mod inside real headless Factorio and reports PASS/FAIL per check.

Every group gets its own temporary config, mod folder and map, so your game, mods and saves are never touched
(the player save is copied). Tests the working tree by default, or a packaged zip with --mod-zip.

    python3 tools/engine_tests/run.py                 # everything
    python3 tools/engine_tests/run.py undo bulk       # selected groups
    python3 tools/engine_tests/run.py --mod-zip dist/step-sequencer_1.0.0.zip
"""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
STEAM_BINARY = "~/.local/share/Steam/steamapps/common/Factorio/bin/x64/factorio"
SPACE_AGE_MODS = ("elevated-rails", "quality", "recycler", "space-age")
TIMEOUT_SECONDS = 180

# ticks: how long to run. needs_player: copy --save instead of creating a map.
GROUPS = {
    "behavior": {"ticks": 720},
    "behavior-base-only": {"group": "behavior", "ticks": 720, "space_age": False},
    "lifecycle": {"ticks": 920},
    "space_age": {"ticks": 1520},
    "migration": {"ticks": 40, "remove_item_after_create": True},
    "undo": {"ticks": 600, "needs_player": True},
    # Timed, so it runs alone. Before undo items were read once each, one tick here took about 2,700 ms.
    "bulk": {"ticks": 100, "needs_player": True, "timed_from_tick": 40, "max_script_ms": 250},
}


def write_run_file(test_mod, group, add_item):
    test_mod.joinpath("run.lua").write_text(
        f'return {{ group = "{group}", add_item = {str(add_item).lower()} }}\n'
    )


def slowest_script_tick(benchmark_output, first_tick):
    """Returns the longest scriptUpdate in ms, from the per-tick table --benchmark-verbose prints."""
    column, slowest = None, 0.0
    for line in benchmark_output.splitlines():
        cells = line.split(",")
        if cells[0] == "tick":
            column = cells.index("scriptUpdate")
        elif column is not None and re.fullmatch(r"t\d+", cells[0]) and int(cells[0][1:]) >= first_tick:
            slowest = max(slowest, int(cells[column]) / 1e6)
    if column is None:
        raise RuntimeError("Factorio printed no per-tick timings")
    return slowest


def run_group(name, args):
    """Runs one group and returns (passed check count, list of problems)."""
    spec = GROUPS[name]
    group = spec.get("group", name)
    with tempfile.TemporaryDirectory(prefix="step-sequencer-tests-") as tmp:
        tmp = Path(tmp)
        mods = tmp / "mods"
        test_mod = mods / "step-sequencer-tests"
        shutil.copytree(HERE / "mod", test_mod)
        if args.mod_zip:
            shutil.copy(args.mod_zip, mods)
        else:
            (mods / "step-sequencer").symlink_to(REPO)
        enabled = {"base": True, "step-sequencer": True, "step-sequencer-tests": True}
        enabled.update({mod: spec.get("space_age", True) for mod in SPACE_AGE_MODS})
        mods.joinpath("mod-list.json").write_text(
            json.dumps({"mods": [{"name": mod, "enabled": on} for mod, on in enabled.items()]})
        )
        config = tmp / "config.ini"
        config.write_text(f"[path]\nread-data={args.factorio.parents[2] / 'data'}\nwrite-data={tmp}\n")
        save = tmp / "map.zip"

        def factorio(*options):
            command = [args.factorio, "-c", config, "--mod-directory", mods, *options]
            result = subprocess.run(
                [str(part) for part in command], capture_output=True, text=True, timeout=TIMEOUT_SECONDS
            )
            log = tmp / "factorio-current.log"
            text = log.read_text(errors="replace") if log.exists() else result.stdout + result.stderr
            if result.returncode != 0:
                raise RuntimeError(f"Factorio exited with {result.returncode}:\n" + "\n".join(text.splitlines()[-15:]))
            return result.stdout, text

        remove_item = spec.get("remove_item_after_create", False)
        write_run_file(test_mod, group, add_item=remove_item)
        if spec.get("needs_player"):
            shutil.copy(args.save, save)
        else:
            factorio("--create", save)
        if remove_item:
            write_run_file(test_mod, group, add_item=False)

        timed = "max_script_ms" in spec
        options = ["--benchmark", save, "--benchmark-ticks", spec["ticks"], "--benchmark-runs", 1]
        output, log = factorio(*options, *(["--benchmark-verbose", "scriptUpdate"] if timed else []))

    lines = re.findall(r"\[engine-test\] (.*)", log)
    passed = sum(line.startswith("PASS ") for line in lines)
    problems = [line for line in lines if line.startswith(("FAIL ", "ERROR "))]
    if "DONE" not in lines:
        problems.append("ERROR the group did not finish")
    if timed:
        slowest = slowest_script_tick(output, spec["timed_from_tick"])
        summary = f"slowest tick {slowest:.0f} ms, limit {spec['max_script_ms']} ms"
        if slowest <= spec["max_script_ms"]:
            print(f"{name}: {summary}")
            passed += 1
        else:
            problems.append(f"FAIL {summary}")
    return passed, problems


def try_group(name, args):
    try:
        return run_group(name, args)
    except (RuntimeError, OSError, subprocess.TimeoutExpired) as error:
        return 0, [f"ERROR {error}"]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("groups", nargs="*", metavar="group", help=f"any of: {', '.join(GROUPS)}")
    parser.add_argument("--factorio", type=Path, default=Path(STEAM_BINARY), help="Factorio 2.1 binary")
    parser.add_argument(
        "--save",
        type=Path,
        default=Path("~/.factorio/saves/ModTest.zip"),
        help="any save that contains a player, for the undo and bulk groups (default: %(default)s)",
    )
    parser.add_argument("--mod-zip", type=Path, help="test this packaged zip instead of the working tree")
    args = parser.parse_args()
    unknown = set(args.groups) - set(GROUPS)
    if unknown:
        parser.error(f"unknown group: {', '.join(sorted(unknown))}")
    args.factorio = args.factorio.expanduser().resolve()
    args.save = args.save.expanduser().resolve()
    if args.mod_zip:
        args.mod_zip = args.mod_zip.expanduser().resolve()

    names = args.groups or list(GROUPS)
    timed = [name for name in names if "max_script_ms" in GROUPS[name]]
    parallel = [name for name in names if name not in timed]
    with ThreadPoolExecutor(max_workers=max(1, (os.cpu_count() or 1) - 2)) as pool:
        results = dict(zip(parallel, pool.map(lambda name: try_group(name, args), parallel)))
    for name in timed:
        results[name] = try_group(name, args)

    failed = False
    for name in names:
        passed, problems = results[name]
        failed = failed or bool(problems) or passed == 0
        print(f"{name}: {passed} passed, {len(problems)} failed")
        for problem in problems:
            print(f"  {problem}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
