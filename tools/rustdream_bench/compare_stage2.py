"""Compare live WP-09 planet builds with v2 worker plans. Windows, Python 3.11+.

Run from the game worktree. Give a private output directory (also holds the isolated
world), the candidate executable, heavy.py, owner and assigned port. 'prepare'
compiles a dedicated benchmark DMB. 'run' adds missing trials, and 'report'
writes the distribution tables. See --help for arguments.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import socket
import statistics
import subprocess
import sys
import time

from run_bench import CREATE_NO_WINDOW, DEFAULT_BYOND_BIN, DEFAULT_PLANETS, GAME_ROOT, compile_bench_dmb, run_via_heavy


def digest(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2), encoding="utf-8")


def prepare(args):
    stage = args.out / "runtime"
    stage.mkdir(parents=True, exist_ok=True)
    if not (stage / ".staged").exists():
        for name in ("_maps", "config", "icons", "html", "interface", "lua", "rules", "strings",
                     "tgui/public", "voidcrew", "sound", "code", "SQL"):
            source = GAME_ROOT / name
            if source.is_dir():
                shutil.copytree(source, stage / name, dirs_exist_ok=True)
        for name in ("biome.json", "rust_g.dll", "rust_g64.dll", "dreamluau.dll", "dependencies.sh"):
            source = GAME_ROOT / name
            if source.is_file():
                shutil.copy2(source, stage / name)
        cfg = stage / "config/config.txt"
        cfg.write_bytes(re.sub(rb"(?mi)^(HUB|TTS_HTTP_URL|TTS_HTTP_TOKEN|TOAST_NOTIFICATION_ON_INIT)(?=\s|$)", rb"#\1", cfg.read_bytes()))
        (stage / ".staged").touch()
    if args.stage_only:
        return
    stem = "origin_check" if args.side == "origins" else "bench_check"
    dmb = GAME_ROOT / (stem + ".dmb")
    if not args.skip_compile:
        if args.side == "origins":
            dmb = compile_bench_dmb(args.byond_bin, args.gate, args.owner, args.out / "origin-build",
                                    stem, "RUSTDREAM_FLORA_ORIGINS", r"tools\rustdream_bench\flora_origins.dm")
        else:
            dmb = compile_bench_dmb(args.byond_bin, args.gate, args.owner, args.out)
    for suffix in (".dmb", ".rsc"):
        shutil.copy2(dmb.with_suffix(suffix), stage / (stem + suffix))
    write_json(args.out / (stem + "-build.json"), {"sha256": digest(dmb), "game": str(GAME_ROOT)})


def read_rows(path):
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8-sig").splitlines() if line.strip()]


def key(row):
    return row["mode"], row["planet"], row["size"], row["rep"]


def run_world(spec_path):
    spec = json.loads(spec_path.read_text(encoding="utf-8"))
    stage = Path(spec["stage"])
    raw = spec_path.parent
    game_dir = stage / "data" / "distribution" / raw.name
    game_dir.mkdir(parents=True, exist_ok=False)
    cfg = {"mode": spec["mode"], "trials": spec["trials"], "out_dir": "data/distribution/" + raw.name,
           "zone_band": 2, "warmup": False}
    write_json(stage / "data/rustdream_bench_job.json", cfg)
    dmb_name = "origin_check.dmb" if spec["mode"] == "compare_origins" else "bench_check.dmb"
    cmd = [spec["engine"], dmb_name, "--auto", "--quiet", "-trusted", "--listen",
           "127.0.0.1:" + str(spec["port"]), "--jobs", "4", "--boot-max-rss-mib", "6144",
           "--boot-wall-limit", str(spec["timeout"])]
    with socket.socket() as portcheck:
        portcheck.bind(("127.0.0.1", spec["port"]))
    start = time.monotonic()
    env = dict(os.environ, RUSTYOND_BRIDGE="1")
    env.pop("RUSTYOND_BRIDGE_DISABLE", None)
    env.pop("RUSTDREAM_API", None)
    sample_path = game_dir / "samples.ndjson"
    with (raw / "world.log").open("wb") as log:
        proc = subprocess.Popen(cmd, cwd=stage, env=env, stdin=subprocess.DEVNULL, stdout=log,
                                stderr=subprocess.STDOUT, creationflags=CREATE_NO_WINDOW)
        print(f"{raw.name}: world PID {proc.pid}, {len(spec['trials'])} requested", flush=True)
        progress = -1
        try:
            while proc.poll() is None:
                now = time.monotonic() - start
                if sample_path.exists():
                    complete = sample_path.read_bytes().count(b"\n")
                    if complete != progress:
                        print(f"{raw.name}: {complete}/{len(spec['trials'])} samples at {now:.0f}s", flush=True)
                        progress = complete
                if (game_dir / "done.txt").exists() or (game_dir / "error.txt").exists() or now > spec["timeout"] + 5:
                    break
                time.sleep(1)
        finally:
            if proc.poll() is None:
                proc.kill()
            proc.wait()
    for name in ("done.txt", "error.txt", "samples.ndjson", "mineral_defaults.json"):
        if (game_dir / name).is_file():
            shutil.copy2(game_dir / name, raw / name)
    write_json(raw / "receipt.json", {"pid": proc.pid, "exit": proc.returncode, "seconds": round(time.monotonic() - start, 2),
                                      "exe_sha256": digest(Path(spec["engine"])), "dmb_sha256": digest(stage / dmb_name)})
    if (raw / "error.txt").exists():
        print((raw / "error.txt").read_text(), flush=True)
    return 0 if (raw / "done.txt").is_file() else 1


def trials(args, mode):
    planets = ["wasteland"] if mode == "compare_origins" else args.planets
    for rep in range(1, args.reps + 1):
        for planet in planets:
            for size in ([123, 255] if mode == "compare_plan" else [123]):
                yield {"mode": mode, "size": size, "rep": rep, "planet": planet,
                       "seed": 410000 + 1000 * DEFAULT_PLANETS.index(planet) + rep}


def records(out):
    result = {}
    for path in sorted((out / "runs").glob("*/samples.ndjson")):
        for row in read_rows(path):
            if key(row) in result:
                raise ValueError(f"Duplicate build at {path}: {key(row)}")
            result[key(row)] = row
    return result


def run(args):
    if args.reps < 1 or args.batch < 1 or args.timeout < 1:
        raise ValueError("reps, batch, and timeout must be positive")
    dmb = "origin_check.dmb" if args.side == "origins" else "bench_check.dmb"
    if not (args.out / "runtime" / dmb).exists():
        raise ValueError("Run prepare first")
    for mode in (["compare_plan", "compare_dm"] if args.side == "both" else ["compare_" + args.side]):
        missing = [row for row in trials(args, mode) if key(row) not in records(args.out)]
        while missing:
            batch = missing[:args.batch]
            name = f"{mode}_{time.time_ns()}"
            raw = args.out / "runs" / name
            raw.mkdir(parents=True)
            spec = {"stage": str(args.out / "runtime"), "engine": str(args.engine.resolve(strict=True)), "mode": mode,
                    "port": args.port, "timeout": args.timeout, "trials": batch}
            path = raw / "spec.json"
            write_json(path, spec)
            rc = run_via_heavy(args.gate, "world", args.owner, [sys.executable, "-B", str(Path(__file__).resolve()),
                               "_world", "--spec", str(path)], GAME_ROOT)
            got = records(args.out)
            if rc or any(key(row) not in got for row in batch):
                raise SystemExit(f"Batch {name} incomplete. Inspect {raw} before resuming.")
            missing = missing[len(batch):]

def spacing(points):
    """Mean per-site nearest-neighbour distance (Chebyshev), in tiles."""
    if len(points) < 2:
        return None
    coords = [(x, y) for x, y, _ in points]
    counts = Counter(coords)
    if len(coords) < 40:
        distances = [min(max(abs(x - u), abs(y - v)) for j, (u, v) in enumerate(coords) if j != i)
                     for i, (x, y) in enumerate(coords)]
        return statistics.mean(distances)
    occupied = set(counts)
    def nearest(x, y):
        if counts[x, y] > 1:
            return 0
        for d in range(1, 256):
            if any((i, y-d) in occupied or (i, y+d) in occupied for i in range(x-d, x+d+1)):
                return d
            if any((x-d, j) in occupied or (x+d, j) in occupied for j in range(y-d+1, y+d)):
                return d
        raise ValueError("No neighbour inside the level")
    return statistics.mean(nearest(x, y) for x, y in coords)


def worker_counts(dump, mineral_defaults):
    counts = {kind: {} for kind in ("turf", "ore", "special_ore", "plan")}
    rivers = None
    for line in dump.splitlines():
        parts = line.split("\t")
        if parts[0] in counts:
            counts[parts[0]][parts[1]] = int(parts[2])
        elif parts[0] == "river":
            rivers = int(parts[1])
    for wall, n in counts["special_ore"].items():
        mineral = mineral_defaults.get(wall)
        if mineral:
            counts["ore"][mineral] = counts["ore"].get(mineral, 0) + n
    return counts, rivers


def extract(row, tables, mineral_defaults, origin=None, exact=False):
    raw = row["sites"]
    dm = row["mode"] == "compare_dm"
    if dm:
        if row["native_installs"] != 1:
            raise ValueError("Materialized sample used fallback terrain")
        turf, ore, rivers = row["turf"], row["ore"], row["river"]
        special = row["special"]
    else:
        counts, rivers = worker_counts(row["dump"], mineral_defaults)
        turf, ore, special, totals = (counts[k] for k in ("turf", "ore", "special_ore", "plan"))
        for kind, points in raw.items():
            if totals[kind] != len(points):
                raise ValueError(f"Dump/take disagreement for {key(row)} {kind}")
    if sum(turf.values()) != row["size"] ** 2 or rivers is None:
        raise ValueError(f"Incomplete tile audit for {key(row)}")
    values = {"count/river": rivers}
    # A ruin may contain unrelated mineral walls. Compare final turf counts only for
    # replacement classes identified by the worker's selected ore profile.
    if dm:
        special = {t: turf.get(t, 0) for t in tables["special"]}
    for group, counts in (("turf", turf), ("ore", ore), ("special", special)):
        values.update({f"{group}/{t}": count for t, count in dict(counts).items()})
    sites = {k: raw[k] for k in ("mobs", "spawners", "megafauna", "anomalies")}
    objects = (raw["flora"] + raw["features"]) if dm else raw["objects"]
    sites.update({"flora": [], "features": [], "ambiguous": [], "objects": objects})
    tagged = origin["objects"] if origin else None
    if tagged is not None and (len(tagged) != len(objects) or origin["seed"] != row["seed"]):
        raise ValueError(f"Tagged replay size or seed differs at {key(row)}")
    overlap = tables["flora"] & tables["features"]
    for i, point in enumerate(objects):
        t = point[2]
        flower, feature = t in tables["flora"], t in tables["features"]
        if not flower and not feature:
            raise ValueError(f"{t} outside live tables for {key(row)}")
        if tagged is not None:
            x, y, tagged_type = tagged[i]
            decoded = tagged_type.removesuffix("/rd_flora_origin")
            if (x, y, decoded) != tuple(point) or (decoded != tagged_type and decoded not in overlap):
                raise ValueError(f"Tagged replay changed placement {i} at {key(row)}")
        if flower and feature:
            sites["ambiguous"].append(point)
            if tagged is not None:
                sites["flora" if tagged_type != decoded else "features"].append(point)
        else:
            sites["flora" if flower else "features"].append(point)
    if dm:
        values["origin/flora"] = len(raw["flora"])
        values["origin/features"] = len(raw["features"])
        if exact:
            sites["flora"], sites["features"] = raw["flora"], raw["features"]
    for group, points in sites.items():
        values["count/" + group] = len(points)
        values["spacing/" + group] = spacing(points)
    return values


def report(args):
    all_rows = records(args.out)
    defaults = [json.loads(path.read_text(encoding="utf-8-sig"))
                for path in (args.out / "runs").glob("*/mineral_defaults.json")]
    if not defaults or not isinstance(defaults[0], dict) or any(d != defaults[0] for d in defaults):
        raise ValueError("A consistent mineral class snapshot is required. Run the current plan or origins harness.")
    mineral_defaults = defaults[0]
    report_lines = ["# Planet generator distributions", "",
                    "Yellow band. Counts are per 123×123 planet. Spacing is the per-build mean nearest-neighbour Chebyshev distance, averaged over builds with two or more sites. The n column gives DM/worker sample counts for that row.",
                    "", "The tolerance on a mean difference is the largest of 1 count (0.5 tiles for spacing), 20% of the DM mean, or three estimated standard errors of the difference. Absent types count as zero on every build. The ambiguous row counts object types appearing in both live tables. Each planet section states how their roll origins were resolved.", ""]
    full = []
    report_lines.extend(["Ore counts measure walls by effective ore item type. The worker column supplies ordinary ore. The game's class defaults supply ore carried by special replacement walls.", ""])
    times = []
    complete = True
    for planet in args.planets:
        rows = [r for r in all_rows.values() if r["planet"] == planet]
        plans = [r for r in rows if r["mode"] == "compare_plan"]
        for size in (123, 255):
            sample = [r["gen_ms"] for r in plans if r["size"] == size]
            complete &= len(sample) >= args.reps
            if sample:
                times.append((planet, size, len(sample), statistics.median(sample), min(sample), max(sample)))
        plans = [r for r in plans if r["size"] == 123]
        live = [r for r in rows if r["mode"] == "compare_dm"]
        if len({row["terrain_seed"] for row in live}) != len(live):
            raise ValueError(f"{planet} repeated a native terrain seed across materialized builds")
        if len({row["hash"] for row in plans}) != len(plans):
            raise ValueError(f"{planet} repeated a complete worker plan")
        complete &= min(len(plans), len(live)) >= args.reps
        if not plans:
            report_lines.append(f"## {planet}\n\n{len(live)} live, 0 worker builds.\n")
            continue
        tables = {k: set(v) for k, v in plans[0]["object_tables"].items()}
        tables["special"] = {line.split("\t")[1] for r in plans for line in r["dump"].splitlines()
                             if line.startswith("special_ore\t")}
        origins = {r["rep"]: r for r in rows if r["mode"] == "compare_origins"}
        ambiguous = tables["flora"] & tables["features"]
        has_replays = all(r["rep"] in origins for r in plans)
        exact = not ambiguous or has_replays
        complete &= exact
        if not ambiguous:
            method = "Flora and feature tables are disjoint."
        elif has_replays:
            method = "A second same-seed plan tagged the shared paths only on the flora roll. Every decoded object matched the original path and coordinates in placement order."
        else:
            method = "The flora and feature rows exclude shared types pending their tagged replay."
        ms = [[extract(r, tables, mineral_defaults, origins.get(r["rep"]) if group is plans and has_replays else None, exact)
               for r in group] for group in (live, plans)]
        report_lines.extend([f"## {planet}", "", f"{len(live)} materialized and {len(plans)} worker builds. {method}", "",
                             "| Metric | n | DM mean | Worker mean | Delta | Tolerance | Result |", "|---|---:|---:|---:|---:|---:|---|"])
        for metric in sorted({m for group in ms for row in group for m in row}):
            a, b = [[v for row in group if (v := row.get(metric, 0)) is not None] for group in ms]
            if metric.startswith("origin/"):
                if a:
                    report_lines.append(f"| {metric} | {len(a)}/— | {statistics.mean(a):.2f} | — | — | — | DM origin |")
                continue
            if not a or not b:
                report_lines.append(f"| {metric} | {len(a)}/{len(b)} | {format_mean(a)} | {format_mean(b)} | — | — | Insufficient sites |")
                continue
            ma, mb = statistics.mean(a), statistics.mean(b)
            se = math.sqrt(sum(statistics.variance(g) / len(g) for g in (a, b) if len(g) > 1))
            limit = max(0.5 if metric.startswith("spacing/") else 1, 0.2 * ma, 3 * se)
            verdict = "outside" if abs(mb - ma) > limit else "within"
            full.append({"planet": planet, "metric": metric, "dm_n": len(a), "plan_n": len(b),
                         "dm_mean": ma, "plan_mean": mb, "dm_min": min(a), "dm_max": max(a),
                         "plan_min": min(b), "plan_max": max(b), "delta": mb - ma, "tolerance": limit,
                         "result": verdict})
            report_lines.append(f"| {metric} | {len(a)}/{len(b)} | {ma:.2f} | {mb:.2f} | {mb-ma:+.2f} | {limit:.2f} | {verdict} |")
        report_lines.append("")
    report_lines.extend(["## Full worker generation time", "", "Times are engine-reported generation milliseconds, including hashing. The sample excludes export, waiting for a tick and VM list conversion.",
                         "", "| Planet | Side | n | Median ms | Min ms | Max ms |", "|---|---:|---:|---:|---:|---:|"])
    for planet, size, n, md, lo, hi in times:
        report_lines.append(f"| {planet} | {size} | {n} | {md:.2f} | {lo:.2f} | {hi:.2f} |")
    write_json(args.out / "metrics.json", full)
    stage_effects(args.out, full, all_rows, mineral_defaults)
    (args.out / "tables.md").write_text("\n".join(report_lines) + "\n", encoding="utf-8")
    print(f"Wrote {args.out/'tables.md'}, {sum(r['result']=='outside' for r in full)} outside tolerance.")
    return 0 if complete else 1


def format_mean(group):
    return f"{statistics.mean(group):.2f}" if group else "—"



def stage_effects(out, metrics, records_by_key, mineral_defaults):
    """Show how observed outliers change through the real landing stages."""
    lines = ["# Intermediate stage counts for outliers", "",
             "Counts are per-build means. Initial rock initialization has already run before ruins. "
             "The paired worker column uses the terrain seed actually drawn by WP-09 for each materialized build.",
             "", "| Planet | Metric | DM before ruins | DM before rivers | DM before population | DM final | Final in ruin rectangles | Worker, paired seed | Worker, independent |",
             "|---|---|---:|---:|---:|---:|---:|---:|---:|"]
    for metric in metrics:
        planet, label = metric["planet"], metric["metric"]
        group, path = label.split("/", 1)
        if metric["result"] != "outside" or group not in ("ore", "turf", "special"):
            continue
        category = "turf" if group == "special" else group
        live = [row for row in records_by_key.values() if row["planet"] == planet and row["mode"] == "compare_dm"
                and row.get("paired_dump") and set(row.get("before_stage", {})) >= {"ruins", "rivers", "populate"}]
        if not live:
            continue
        stages = [statistics.mean(dict(row["before_stage"][name][category]).get(path, 0) for row in live)
                  for name in ("ruins", "rivers", "populate")]
        final = statistics.mean(dict(row[category]).get(path, 0) for row in live)
        in_ruins = format_mean([dict(row["ruin_turfs"]).get(path, 0) for row in live]) if category == "turf" else "—"
        paired_group = "special_ore" if group == "special" else group
        paired = statistics.mean(worker_counts(row["paired_dump"], mineral_defaults)[0][paired_group].get(path, 0)
                                 for row in live)
        lines.append(f"| {planet} | {label} | {stages[0]:.2f} | {stages[1]:.2f} | {stages[2]:.2f} | {final:.2f} | {in_ruins} | {paired:.2f} | {metric['plan_mean']:.2f} |")
    (out / "stage-effects.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("prepare","run","report","_world"))
    parser.add_argument("--out", type=Path)
    parser.add_argument("--engine", type=Path, help="RustDream release binary")
    parser.add_argument("--gate", type=Path, help="Heavy job gate (heavy.py)")
    parser.add_argument("--owner")
    parser.add_argument("--port", type=int)
    parser.add_argument("--byond-bin", type=Path, default=DEFAULT_BYOND_BIN)
    parser.add_argument("--skip-compile", action="store_true", help="Stage an existing bench_check.dmb and its RSC")
    parser.add_argument("--stage-only", action="store_true", help="Copy the runtime while the build runs")
    parser.add_argument("--side", choices=("plan", "dm", "both", "origins"), default="both")
    parser.add_argument("--planets", nargs="+", choices=DEFAULT_PLANETS, default=DEFAULT_PLANETS)
    parser.add_argument("--reps", type=int, default=10)
    parser.add_argument("--batch", type=int, default=2, help="Trials per fresh world")
    parser.add_argument("--timeout", type=int, default=600)
    parser.add_argument("--spec", type=Path, help=argparse.SUPPRESS)
    args=parser.parse_args()
    if args.action == "_world":
        return run_world(args.spec)
    if args.out is None:
        parser.error("--out is required")
    args.out = args.out.resolve()
    if args.action == "prepare":
        if not (args.stage_only or args.skip_compile or (args.gate and args.owner)):
            parser.error("compile requires --gate and --owner")
        prepare(args)
    elif args.action == "run":
        if not all((args.gate, args.owner, args.engine, args.port)):
            parser.error("run requires --gate --owner --engine --port")
        run(args)
    else:
        return report(args)
    return 0


if __name__ == "__main__":
    sys.exit(main())
