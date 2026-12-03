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
CENSUS_FIELDS = (
    "cells", "types", "areas", "connectors", "shafts", "water", "walls", "spawns",
    "eligible_shafts", "visible_lower_turfs", "shafts_with_wash", "shared_air",
)


def read(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def grid(folder, depth):
    data = read(folder / f"depth-{depth}.json")
    w, h = data["width"], data["height"]
    if (data["depth"], w, h) != (depth, 123, 123):
        raise ValueError(f"{folder} depth {depth} has the wrong dimensions")
    if len(data["cells"]) != w * h:
        raise ValueError(f"{folder} depth {depth} has an incomplete cell grid")
    if tuple(data["fields"]) != REQUIRED_FIELDS + MINING_FIELDS:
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dm", type=Path)
    parser.add_argument("recipe", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    try:
        result = compare(args.dm, args.recipe)
    except (OSError, KeyError, IndexError, TypeError, ValueError) as exc:
        result = {"passed": False, "incomplete_evidence": str(exc)}
    payload = json.dumps(result, indent=2) + "\n"
    if args.out:
        args.out.write_text(payload, encoding="utf-8")
    print(payload, end="")
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
