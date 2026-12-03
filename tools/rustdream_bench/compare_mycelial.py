"""Compare the two Mycelial benchmark directories at every relative map coordinate."""

import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import re
import sys


REQUIRED_FIELDS = (
    "turf", "area", "icon", "icon_state", "dir", "junction",
    "pixel_x", "pixel_y", "pixel_w", "pixel_z", "transform", "opacity", "density", "air",
)
MINING_FIELDS = ("mineralType", "mineralAmt", "turf_type")
APPEARANCE_FIELDS = ("layer", "plane", "overlays", "smoothing_flags")
CENSUS_FIELDS = (
    "cells", "types", "areas", "connectors", "shafts", "water", "walls", "spawns",
    "eligible_shafts", "visible_lower_turfs", "shafts_with_wash", "shared_air",
)


def read(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def grid(folder, depth, prefix=""):
    data = read(folder / f"{prefix}depth-{depth}.json")
    w, h = data["width"], data["height"]
    if (data["depth"], w, h) != (depth, 123, 123):
        raise ValueError(f"{folder} depth {depth} has the wrong dimensions")
    if len(data["cells"]) != w * h:
        raise ValueError(f"{folder} depth {depth} has an incomplete cell grid")
    expected = REQUIRED_FIELDS + MINING_FIELDS + (APPEARANCE_FIELDS if prefix else ())
    if prefix and "air_links" in data["fields"]:
        expected += ("air_links",)
    if tuple(data["fields"]) != expected:
        raise ValueError(f"{folder} depth {depth} has unexpected state columns")
    if any(len(row) != len(data["fields"]) for row in data["palette"]):
        raise ValueError(f"{folder} depth {depth} has a malformed state palette")
    if any(type(i) is not int or not 1 <= i <= len(data["palette"]) for i in data["cells"]):
        raise ValueError(f"{folder} depth {depth} has an invalid cell palette index")
    return data


def compare_grid(dm, native):
    counts = Counter()
    examples = defaultdict(list)
    mismatched = {"required": 0, "mining": 0, "any": 0}
    for offset, (left_id, right_id) in enumerate(zip(dm["cells"], native["cells"], strict=True)):
        left = dm["palette"][left_id - 1]
        right = native["palette"][right_id - 1]
        if left == right:
            continue
        mismatched["any"] += 1
        groups = set()
        for field, a, b in zip(dm["fields"], left, right, strict=True):
            if a == b:
                continue
            counts[field] += 1
            groups.add("mining" if field in MINING_FIELDS else "required")
            if len(examples[field]) < 5:
                y, x = divmod(offset, dm["width"])
                examples[field].append({"x": x + 1, "y": y + 1, "dm": a, "recipe": b})
        for group in groups:
            mismatched[group] += 1
    return {
        "depth": dm["depth"], "cells": len(dm["cells"]), "mismatched_cells": mismatched,
        "mismatches_by_field": dict(counts), "examples": dict(examples),
    }


def measure(folder, mode, errors):
    summary = read(folder / "summary.json")
    if summary.get("mode") != mode or summary.get("seed") != 1042:
        errors.append(f"{mode} reported the wrong mode or seed")
    for error in summary.get("errors", []):
        errors.append(f"{mode}: {error}")
    if summary.get("error"):
        errors.append(f"{mode}: {summary['error']}")
    if not all(summary.get(key) for key in ("native_lighting", "checked_unload", "slot_returned", "tracker_removed")):
        errors.append(f"{mode} missed a lighting, cleanup, lease or tracker requirement")
    if bool(summary.get("recipe_metrics")) != (mode == "mycelial_recipe"):
        errors.append(f"{mode} has the wrong worker receipt")
    if bool(summary.get("recipe_enabled")) != (mode == "mycelial_recipe"):
        errors.append(f"{mode} has the wrong feature flag")
    authored = summary.get("authored") or {}
    if (authored.get("plan_seed"), authored.get("plan_size")) != (1042, 123):
        errors.append(f"{mode} did not observe the 1042 x 123 authored plan")
    if len(summary.get("layers", [])) != 3 or len(summary.get("docks", [])) != 2:
        errors.append(f"{mode} missed a depth or dock")
    if len(summary.get("post_release", [])) != 3 or any(
        row[key] for row in summary.get("post_release", []) for key in ("dirty_turfs", "holders", "members")
    ):
        errors.append(f"{mode} has incomplete release or residual objects")
    if any(not summary.get(f"{phase}_ticks", {}).get("count") for phase in ("build", "release")):
        errors.append(f"{mode} has no tick samples")
    for row in summary.get("layers", []):
        if row["queued"] or not row["cells"] or row["cells"] != sum(row["types"].values()):
            errors.append(f"{mode} depth {row['depth']} has pending smoothing or incomplete turf census")
        if min(row["visible_lower_turfs"], row["shafts_with_wash"]) != row["shafts"]:
            errors.append(f"{mode} depth {row['depth']} has a missing shaft projection")
    bosses = [boss for row in summary.get("layers", []) for boss in row["bosses"]]
    if len(bosses) != 1 or not all(b["in_sanctum"] and b["home_z"] for b in bosses):
        errors.append(f"{mode} did not find exactly one boss in its room")
    log = (folder / "game_worldgen.log").read_text(encoding="utf-8-sig", errors="replace")
    certificates = re.findall(r"\bRD_STACK_CERTIFICATE regions=(\d+) clean=1", log)
    starts = [int(z) for z in re.findall(r"\bRD_CLEANUP_BEGIN z=(\d+)", log)]
    depths = [row["z"] for row in summary.get("layers", [])]
    order = list(dict.fromkeys(starts))
    if not certificates or not depths or order[:3] != depths:
        errors.append(f"{mode} lacked a complete top-first checked release in worldgen.log")
    commits = []
    for match in re.finditer(r"\bRD_LEVEL_COMMIT (.*)", log):
        row = {}
        for key, value in re.findall(r"(\w+)=(-?\d+(?:\.\d+)?)", match[1]):
            row[key] = float(value) if "." in value else int(value)
        commits.append(row)
    if mode == "mycelial_recipe" and [row.get("depth") for row in commits] != [3, 2, 1]:
        errors.append(f"{mode} lacked three deepest-first commit receipts")
    return summary, {"certified_regions": list(map(int, certificates)), "release_z_order": order, "commit_receipts": commits}


def compare(dm_folder, recipe_folder):
    errors = []
    dm, dm_receipts = measure(dm_folder, "mycelial_dm", errors)
    recipe, recipe_receipts = measure(recipe_folder, "mycelial_recipe", errors)
    depths = []
    for depth in range(1, 4):
        left = grid(dm_folder, depth)
        right = grid(recipe_folder, depth)
        item = compare_grid(left, right)
        changes = {}
        left_counts = dm["layers"][depth - 1]
        right_counts = recipe["layers"][depth - 1]
        for key in CENSUS_FIELDS:
            if left_counts[key] != right_counts[key]:
                changes[key] = {"dm": left_counts[key], "recipe": right_counts[key]}
        item["census_differences"] = changes
        item["origin_dm"] = left["origin"]
        item["origin_recipe"] = right["origin"]
        depths.append(item)
    for key in ("docks", "weather_areas"):
        if dm[key] != recipe[key]:
            errors.append(f"Different {key}")
    if dm["authored"].get("landmarks") != recipe["authored"].get("landmarks"):
        errors.append("Different authored landmark stamps")
    total = sum(d["cells"] for d in depths)
    required = sum(d["mismatched_cells"]["required"] for d in depths)
    mining = sum(d["mismatched_cells"]["mining"] for d in depths)
    if any(d["census_differences"] for d in depths):
        errors.append("At least one depth census differs")
    return {
        "passed": not (errors or required or mining), "errors": errors,
        "cells_compared": total, "required_field_mismatch_cells": required, "mining_field_mismatch_cells": mining,
        "required_fields": REQUIRED_FIELDS, "mining_fields": MINING_FIELDS, "depths": depths,
        "dm_receipts": dm_receipts, "recipe_receipts": recipe_receipts,
    }


def checked_cases(folder, mode, seeds):
    summary = read(folder / "summary.json")
    if (summary.get("course") not in ("equivalence","timing_and_equivalence") or summary.get("mode") != mode or summary.get("errors")
            or len(summary["residents"]) != 3 or len(summary["ships"]) != 2):
        raise ValueError(f"{folder}: incomplete equivalence course: {summary.get('errors')}")
    cases = summary["runs"]
    if [case["seed"] for case in cases] != seeds:
        raise ValueError(f"{folder}: missing or out-of-order test seeds")
    log = (folder / "game_worldgen.log").read_text(encoding="utf-8-sig", errors="replace")
    for case in cases:
        seed = case["seed"]
        native = mode == "mycelial_recipe"
        if (not all(case.get(k) for k in ("native_lighting", "checked_unload", "slot_returned",
                                         "tracker_removed", "unload_return")) or
                bool(case.get("recipe_enabled")) != native or bool(case.get("recipe_metrics")) != native or
                (case["authored"]["plan_seed"], case["authored"]["plan_size"]) != (seed, 123) or
                len(case["bounds"]) != 3 or len(case["docks"]) != 2):
            raise ValueError(f"{folder}: wrong build or incomplete lifecycle for {seed}")
        if native:
            m = case["recipe_metrics"]
            if not all(i > 0 and i + e == 15129 for i, e in zip(m["image_counts"], m["eager_counts"], strict=True)):
                raise ValueError(f"{folder}: invalid image/eager counts for {seed}")
        if len(case["post_release"]) != 3 or any(r["scanned"] != 15129 or
                any(r[k] for k in ("dirty_turfs", "holders", "members")) for r in case["post_release"]):
            raise ValueError(f"{folder}: dirty or incomplete post-release scan for {seed}")
        section = log.split(f"MYCELIAL_CASE_BEGIN seed={seed} mode={mode}", 1)[1].split(
            f"MYCELIAL_CASE_END seed={seed} mode={mode}", 1)
        if len(section) != 2 or not re.search(r"RD_STACK_CERTIFICATE regions=\d+ clean=1", section[0]):
            raise ValueError(f"{folder}: missing final stack certificate for {seed}")
        certified = defaultdict(set)
        for z, x1, y1, x2, y2, count in re.findall(
            r"RD_CERTIFICATE z=(\d+) rect=\[(\d+),\s*(\d+),\s*(\d+),\s*(\d+)\] checked=(\d+) clean=1", section[0]
        ):
            z, x1, y1, x2, y2, count = map(int, (z, x1, y1, x2, y2, count))
            if (x2-x1+1)*(y2-y1+1) == count:
                certified[z].update((x,y) for x in range(x1,x2+1) for y in range(y1,y2+1))
        for x1,y1,x2,y2,z in case["bounds"]:
            if not all((x,y) in certified[z] for x in range(x1,x2+1) for y in range(y1,y2+1)):
                raise ValueError(f"{folder}: incomplete checked release at seed {seed} z={z}")
    return cases


def compare_seeds(dm_folder, recipe_folder, seeds):
    expected = checked_cases(dm_folder, "mycelial_dm", seeds)
    actual = checked_cases(recipe_folder, "mycelial_recipe", seeds)
    issues, results = [], []
    for left, right in zip(expected, actual, strict=True):
        seed = left["seed"]
        synchronized = "edited_air_cycle" in left
        if synchronized:
            for case in (left,right):
                if case["edited_air_cycle"] != case["settled_air_cycle"] + 1:
                    issues.append(f"Edited snapshot did not follow exactly one ordinary SSair cycle at {seed}")
        for key in ("edits", "docks", "bounds", "weather_areas"):
            if left[key] != right[key]:
                issues.append(f"Different {key} at {seed}")
        for phase in ("layers", "edited_layers"):
            if len(left[phase]) != 3 or len(right[phase]) != 3:
                raise ValueError(f"Incomplete vertical census at {seed}/{phase}")
            for a, b in zip(left[phase], right[phase], strict=True):
                for row in (a, b):
                    if min(row["shafts_with_wash"], row["visible_lower_turfs"]) != row["shafts"]:
                        issues.append(f"Missing shaft projection at {seed}/{phase}/depth {row['depth']}")
                for key in ("light_down", "air_down", "air_refs", "light_rows", "light_incoming"):
                    if a["vertical"][key] != b["vertical"][key]:
                        issues.append(f"Different {key} at {seed}/{phase}/depth {a['depth']}")
        for case in (left, right):
            if any(r["vertical"][key] for r in case["post_release"] for key in
                   ("air_refs", "light_rows", "light_incoming")):
                issues.append(f"Vertical links survived release at {seed}")
        edits = left["edits"]
        centers = {tuple(row[:3]) for row in edits}
        if len(centers) != 30 or Counter(row[3] for row in edits) != {"mine": 20, "replace": 10}:
            issues.append(f"Incomplete edit coverage at {seed}")
        neighbors = {(d,x+dx,y+dy) for d,x,y in centers for dx in (-1,0,1) for dy in (-1,0,1)} - centers
        phases = {}
        changed_centers = changed_neighbors = 0
        air_changes = [0, 0]
        order_differences = []
        if synchronized:
            orders = [case["old_air_order"] for case in (left, right)]
            if any({tuple(row[:3]) for row in seq} != centers for seq in orders):
                issues.append(f"Incomplete original air neighbor order at {seed}")
            order_differences = [[old, new] for old, new in zip(*orders, strict=True) if old != new]
        for depth in (1,2,3):
            settled = None
            before_cycle = None
            for phase in (("settled","after_change","edited") if synchronized else ("settled","edited")):
                a,b = [grid(folder, depth, f"{seed}-{phase}-") for folder in (dm_folder, recipe_folder)]
                if a["fields"] != b["fields"] or (synchronized and "air_links" not in a["fields"]):
                    raise ValueError(f"Different or incomplete air evidence in {seed}/{phase}")
                if a["origin"] != b["origin"]:
                    issues.append(f"Different origin at {seed} depth {depth}")
                comparison = compare_grid(a,b)
                phases.setdefault(phase, []).append(comparison)
                if comparison["mismatched_cells"]["any"]:
                    issues.append(f"{seed} {phase} depth {depth} differs")
                if phase == "settled":
                    settled = a
                    continue
                if phase == "after_change":
                    before_cycle = (a, b)
                    continue
                if before_cycle is not None:
                    for mode, (before, after) in enumerate(zip(before_cycle, (a, b), strict=True)):
                        column = after["fields"].index("air")
                        for old, new in zip(before["cells"], after["cells"], strict=True):
                            air_changes[mode] += before["palette"][old-1][column] != after["palette"][new-1][column]
                for index, (old, new) in enumerate(zip(settled["cells"], a["cells"], strict=True)):
                    before, after = settled["palette"][old-1], a["palette"][new-1]
                    at = depth, index % 123, index // 123
                    changed_centers += at in centers and before[0] != after[0]
                    changed_neighbors += at in neighbors and before[5] != after[5]
        if changed_centers != 30 or not changed_neighbors:
            issues.append(f"Edit effects missing at {seed}")
        if synchronized and not all(air_changes):
            issues.append(f"No atmosphere response observed at {seed}")
        results.append({"seed": seed, "phases": phases, "changed_centers": changed_centers,
                        "air_state_changes_during_cycle_dm_recipe": air_changes if synchronized else None,
                        "edit_centers_with_different_original_air_order": order_differences,
                        "neighbor_junction_changes": changed_neighbors, "released_cells_each": 45387,
                        "image_counts": right["recipe_metrics"]["image_counts"],
                        "eager_counts": right["recipe_metrics"]["eager_counts"]})
    return {"passed": not issues, "errors": issues, "seeds": results,
            "fields": a["fields"]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dm", type=Path)
    parser.add_argument("recipe", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--seeds", nargs="+", type=int, help="Compare settled and edited multi-seed courses")
    args = parser.parse_args()
    try:
        result = compare_seeds(args.dm, args.recipe, args.seeds) if args.seeds else compare(args.dm, args.recipe)
    except (OSError, KeyError, IndexError, TypeError, ValueError) as exc:
        result = {"passed": False, "incomplete_evidence": str(exc)}
    payload = json.dumps(result, indent=2) + "\n"
    if args.out:
        args.out.write_text(payload, encoding="utf-8")
    print(payload, end="")
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
