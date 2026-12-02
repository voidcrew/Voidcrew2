"""Compare paired lighting snapshots, using site-relative coordinates for packed levels."""
import argparse
import json
from pathlib import Path


STAGES = ("settled", "off", "carried", "door", "wall")
STEP = 1 / 64


def read_rows(directory, stage):
    rows = {}
    with (directory / f"{stage}.ndjson").open(encoding="utf-8-sig") as stream:
        for line in stream:
            row = json.loads(line)
            key = (row["region"], *row["offset"])
            if key in rows:
                raise ValueError(f"{stage}: duplicate tile {key}")
            rows[key] = row
    if not rows or "ship" not in {k[0] for k in rows} or not any(k[0].startswith("planet-") for k in rows):
        raise ValueError(f"{stage}: missing ship or planet rows")
    return rows


def differences(left, right):
    if left is None or right is None:
        return ["missing tile"]
    reasons = [k for k in ("turf", "area", "receiver", "underlays", "state", "plane", "luminosity") if left[k] != right[k]]
    for mode, row in (("off", left), ("on", right)):
        if row["underlays"] != int(bool(row["receiver"])):
            reasons.append(f"{mode} receiver mask count")
    if abs(left["lumcount"] - right["lumcount"]) > STEP:
        reasons.append("lumcount")
    a, b = left["matrix"], right["matrix"]
    if left["state"] == right["state"] == "matrix":
        if not all(isinstance(v, list) and len(v) == 20 for v in (a, b)):
            raise ValueError(f"malformed matrix at {left['xyz']}")
        if any(abs(x - y) > STEP for x, y in zip(a, b)):
            reasons.append("corner colors")
    return reasons


def compare(off, on):
    summaries = [json.loads((d / "summary.json").read_text(encoding="utf-8-sig")) for d in (off, on)]
    if [bool(s["native"]) for s in summaries] != [False, True]:
        raise ValueError("expected a capability-off world followed by a capability-on world")
    if summaries[0]["seed"] != summaries[1]["seed"]:
        raise ValueError("different seeds")
    result = {"runs": summaries, "stages": {}}
    for stage in STAGES:
        left, right = read_rows(off, stage), read_rows(on, stage)
        keys = sorted(left.keys() | right.keys())
        counts, first, total = {}, [], 0
        for key in keys:
            a, b = left.get(key), right.get(key)
            reasons = differences(a, b)
            if not reasons:
                continue
            total += 1
            for reason in reasons:
                counts[reason] = counts.get(reason, 0) + 1
            if len(first) < 20:
                first.append({"coordinate": key, "differences": reasons, "off": a, "on": b})
        result["stages"][stage] = {"tiles": len(keys), "different": total, "classes": counts, "first_twenty": first}
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("off", type=Path)
    parser.add_argument("on", type=Path)
    args = parser.parse_args()
    result = compare(args.off, args.on)
    print(json.dumps(result, indent=2))
    return int(any(s["errors"] or not s.get("completed") for s in result["runs"])
               or any(stage["different"] for stage in result["stages"].values()))


if __name__ == "__main__":
    raise SystemExit(main())
