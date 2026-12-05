#!/usr/bin/env python3
"""One-command planet visual preview: compile if needed, run on game host, render real sprites.

Usage:
    py -3.11 tools/planet_preview/preview_planet.py lava --seed 42000
    py -3.11 tools/planet_preview/preview_planet.py /datum/planet/snow/deep --seed 42000 --out ./renders
    py -3.11 tools/planet_preview/preview_planet.py lava ice_deep beach jungle wasteland --seed 42000 --spawns

Stages timed and reported:
  1. compile   - compiles a -DRUSTDREAM_BENCH DMB through heavy.py (skipped if sources match last build)
  2. sync      - uploads committed HEAD, DMB/RSC, DLLs and engine to the game host via remote.py sync
  3. host_run  - boots headless world on the game host, builds + dumps all levels, fetches dump JSONs
  4. render    - renders 32px/tile PNG per level + contact sheet from repo DMI sprites via PIL
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
BENCH_TOOLS_DIR = REPO_ROOT / "tools" / "rustdream_bench"

sys.path.insert(0, str(SCRIPT_DIR))
sys.path.insert(0, str(BENCH_TOOLS_DIR))
import render_planet  # noqa: E402
from run_bench import compile_bench_dmb  # noqa: E402

CREATE_NO_WINDOW = 0x08000000

DEFAULT_BYOND_BIN = Path(os.environ.get("BYOND_BIN", "C:/Program Files (x86)/BYOND/bin"))
DEFAULT_ENGINE = Path(
    os.environ.get(
        "RUSTDREAM_EXE",
        str(Path.home() / "code/tg-voidcrew/data/rustdream/base/byond-dmb-next-0774984.exe"),
    )
)
DEFAULT_HEAVY = Path(os.environ.get("RD_HEAVY", str(Path.home() / "code/tg-tools/rdheavy/heavy.py")))
DEFAULT_REMOTE = Path(os.environ.get("RD_REMOTE", str(Path.home() / "code/tg-tools/rdheavy/remote.py")))
DEFAULT_OWNER = os.environ.get("RD_OWNER", "wp220")
DEFAULT_STEM = "planet_preview_bench"

BAND_NAMES = {"green": 1, "yellow": 2, "red": 3}


def parse_band(raw: str) -> int:
    key = raw.strip().lower()
    if key in BAND_NAMES:
        return BAND_NAMES[key]
    val = int(key)
    if val not in (1, 2, 3):
        raise argparse.ArgumentTypeError("band must be 1/green, 2/yellow, or 3/red")
    return val


def git_output(repo: Path, *args: str) -> str:
    res = subprocess.run(
        ["git", "-C", str(repo), *args],
        capture_output=True,
        text=True,
        creationflags=CREATE_NO_WINDOW,
        check=True,
    )
    return res.stdout


def source_fingerprint(repo: Path) -> dict[str, Any]:
    """Compute a fast fingerprint of HEAD + any dirty tracked/untracked DM/DME/recipe files."""
    head = git_output(repo, "rev-parse", "HEAD").strip()
    status_lines = [
        line
        for line in git_output(repo, "status", "--porcelain", "-uno").splitlines()
        if "icons/map_icons" not in line
    ]
    h = hashlib.sha256()
    h.update(head.encode("utf-8"))
    dirty_dm: list[str] = []
    for line in status_lines:
        path_str = line[3:].strip()
        if path_str.endswith((".dm", ".dme", ".dmm", ".recipe.json")):
            dirty_dm.append(path_str)
            h.update(line.encode("utf-8"))
            fp = repo / path_str
            if fp.is_file():
                h.update(fp.read_bytes())
    return {
        "head": head,
        "fingerprint": h.hexdigest(),
        "dirty_tracked": status_lines,
        "dirty_dm": dirty_dm,
    }


def file_md5(path: Path) -> str:
    h = hashlib.md5()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def make_label(planets: list[str], seed: int, explicit: str | None) -> str:
    if explicit:
        label = explicit
    else:
        if len(planets) == 1:
            base = re.sub(r"[^A-Za-z0-9_.-]+", "_", planets[0].strip("/").replace("datum/planet/", ""))
        else:
            base = f"batch{len(planets)}_{re.sub(r'[^A-Za-z0-9_.-]+', '_', planets[0].strip('/'))}"
        label = f"prev_{base}_{seed}"
    label = re.sub(r"[^A-Za-z0-9_.-]+", "_", label)[:48].strip("_")
    return label or f"prev_{seed}"


def ensure_compiled(
    repo: Path,
    byond_bin: Path,
    heavy_script: Path,
    owner: str,
    stem: str,
    log_dir: Path,
    fp_info: dict[str, Any],
    force: bool,
) -> tuple[Path, float, bool]:
    """Compile bench DMB if missing or sources changed. Returns (dmb_path, elapsed_s, did_compile)."""
    dmb = repo / f"{stem}.dmb"
    rsc = repo / f"{stem}.rsc"
    stamp_path = repo / "data" / f"{stem}.build.json"

    t0 = time.monotonic()
    if not force and dmb.is_file() and rsc.is_file() and stamp_path.is_file():
        try:
            prev = json.loads(stamp_path.read_text(encoding="utf-8"))
            if prev.get("fingerprint") == fp_info["fingerprint"] and prev.get("dmb_md5") == file_md5(dmb):
                print(f"[preview] compile: up to date ({dmb.name}, head={fp_info['head'][:11]})", flush=True)
                return dmb, round(time.monotonic() - t0, 3), False
        except (OSError, ValueError):
            pass

    dmb_path = compile_bench_dmb(
        byond_bin=byond_bin,
        heavy_script=heavy_script,
        owner=owner,
        raw_dir=log_dir,
        stem=stem,
        define="RUSTDREAM_BENCH",
    )
    compile_log = log_dir / "compile.log"
    if compile_log.is_file():
        text = compile_log.read_text(encoding="utf-8", errors="replace")
        summary_lines = [ln for ln in text.splitlines() if "error" in ln.lower() or "warning" in ln.lower()]
        if summary_lines:
            print(f"[preview] compile summary: {summary_lines[-1]}", flush=True)

    stamp_path.parent.mkdir(parents=True, exist_ok=True)
    stamp_path.write_text(
        json.dumps(
            {
                "head": fp_info["head"],
                "fingerprint": fp_info["fingerprint"],
                "dmb_md5": file_md5(dmb_path),
                "rsc_md5": file_md5(dmb_path.with_suffix(".rsc")),
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )
    return dmb_path, round(time.monotonic() - t0, 3), True


def remote_owner_synced(remote_script: Path, owner: str, head11: str, engine_name: str) -> bool:
    """Check `remote.py status` to see if the host already holds this owner's HEAD and engine."""
    res = subprocess.run(
        [sys.executable, "-B", str(remote_script), "status"],
        capture_output=True,
        text=True,
        creationflags=CREATE_NO_WINDOW,
    )
    if res.returncode != 0:
        return False
    want = f"{owner}: {head11} {engine_name}"
    return any(line.strip() == want for line in res.stdout.splitlines())


def ensure_synced(
    remote_script: Path,
    owner: str,
    repo: Path,
    dmb: Path,
    engine: Path,
    head: str,
    force_sync: bool,
) -> tuple[float, bool]:
    """Sync committed worktree, DMB/RSC, DLLs and engine to the game host if needed."""
    t0 = time.monotonic()
    sync_stamp = repo / "data" / f"planet_preview_sync_{owner}.json"
    dmb_hash = file_md5(dmb)
    head11 = head[:11]

    if not force_sync and sync_stamp.is_file():
        try:
            prev = json.loads(sync_stamp.read_text(encoding="utf-8"))
            if (
                prev.get("head") == head
                and prev.get("dmb_md5") == dmb_hash
                and prev.get("engine") == engine.name
                and remote_owner_synced(remote_script, owner, head11, engine.name)
            ):
                print(f"[preview] sync: up to date on host ({owner}: {head11} {engine.name})", flush=True)
                return round(time.monotonic() - t0, 3), False
        except (OSError, ValueError):
            pass

    cmd = [
        sys.executable,
        "-B",
        str(remote_script),
        "sync",
        "--owner",
        owner,
        "--worktree",
        str(repo),
        "--dmb",
        str(dmb),
        "--engine",
        str(engine),
    ]
    print(f"[preview] syncing {head11} + {dmb.name} to game host (owner={owner}) ...", flush=True)
    res = subprocess.run(cmd, creationflags=CREATE_NO_WINDOW)
    if res.returncode != 0:
        raise RuntimeError(f"remote.py sync failed with rc={res.returncode}")

    sync_stamp.parent.mkdir(parents=True, exist_ok=True)
    sync_stamp.write_text(
        json.dumps({"head": head, "dmb_md5": dmb_hash, "engine": engine.name}, indent=2) + "\n",
        encoding="utf-8",
    )
    return round(time.monotonic() - t0, 3), True


def run_host_dump(
    remote_script: Path,
    owner: str,
    label: str,
    dump_dir: Path,
    planets: list[str],
    seed: int,
    band: int,
    recipe_planets: str,
    big_planet: str,
    verify_images: bool,
    timeout_sec: int,
    wait_min: int,
) -> tuple[float, dict[str, Any]]:
    """Run planet_dump on the game host via remote.py run and fetch all dump files."""
    t0 = time.monotonic()
    dump_dir.mkdir(parents=True, exist_ok=True)

    job_cfg: dict[str, Any] = {
        "mode": "planet_dump",
        "planets": planets,
        "base_seed": seed,
        "zone_band": band,
        "dump_verify_images": verify_images,
        "dump_unload": True,
    }
    if recipe_planets == "on":
        job_cfg["recipe_planets"] = True
    elif recipe_planets == "off":
        job_cfg["recipe_planets"] = False
    if big_planet:
        job_cfg["rustdream_big_planet"] = big_planet

    cfg_path = dump_dir / "dump_job_config.json"
    cfg_path.write_text(json.dumps(job_cfg, indent=2) + "\n", encoding="utf-8")

    cmd = [
        sys.executable,
        "-B",
        str(remote_script),
        "run",
        "--owner",
        owner,
        "--label",
        label,
        "--out",
        str(dump_dir),
        "--seed",
        str(seed),
        "--band",
        str(band),
        "--timeout",
        str(timeout_sec),
        "--wait-min",
        str(wait_min),
        "--config",
        f"@{cfg_path}",
        "--env",
        "RUSTYOND_BRIDGE=1",
        "--env",
        "RUSTYOND_TILES=all",
    ]
    print(f"[preview] running planet_dump on host: planets={planets} seed={seed} band={band} ...", flush=True)
    res = subprocess.run(cmd, creationflags=CREATE_NO_WINDOW)
    elapsed = round(time.monotonic() - t0, 3)

    summary_path = dump_dir / "summary.json"
    summary: dict[str, Any] = {}
    if summary_path.is_file():
        summary = json.loads(summary_path.read_text(encoding="utf-8"))
    if res.returncode != 0 or not summary.get("passed"):
        errs = summary.get("errors") or [f"remote.py run exited with rc={res.returncode}"]
        raise RuntimeError(f"Host planet_dump failed: {errs} (see {dump_dir})")
    return elapsed, summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Generate real-sprite PNG renders of any generated planet via the game host.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "planets",
        nargs="+",
        help="Planet short name(s) (lava, ice, ice_deep, beach, jungle, wasteland, mycelial) or full /datum/planet/... path(s).",
    )
    parser.add_argument("--seed", type=int, default=42000, help="Worldgen seed (default: 42000)")
    parser.add_argument("--band", type=parse_band, default=2, help="Zone band: 1/green, 2/yellow, 3/red (default: 2)")
    parser.add_argument("--out", type=Path, default=None, help="Output directory for rendered PNGs")
    parser.add_argument("--dump-dir", type=Path, default=None, help="Directory for fetched host dump JSONs and logs")
    parser.add_argument("--label", default=None, help="Host run label (1-48 chars)")
    parser.add_argument("--owner", default=DEFAULT_OWNER, help=f"Gate/host owner name (default: {DEFAULT_OWNER})")
    parser.add_argument("--engine", type=Path, default=DEFAULT_ENGINE, help="RustDream engine executable")
    parser.add_argument("--byond-bin", type=Path, default=DEFAULT_BYOND_BIN, help="BYOND bin folder containing dm.exe")
    parser.add_argument("--heavy", type=Path, default=DEFAULT_HEAVY, help="Path to heavy.py")
    parser.add_argument("--remote", type=Path, default=DEFAULT_REMOTE, help="Path to remote.py")
    parser.add_argument("--stem", default=DEFAULT_STEM, help=f"Scratch bench DMB stem (default: {DEFAULT_STEM})")
    parser.add_argument(
        "--recipe-planets",
        choices=("auto", "on", "off"),
        default="auto",
        help="Control rustdream_recipe_planets for multiz/authored planets (default: auto)",
    )
    parser.add_argument("--big-planet", default="", help="Optional rustdream_big_planet config value (e.g. lava or ice)")
    parser.add_argument("--spawns", action="store_true", help="Also write optional mob spawn-spot marker PNGs")
    parser.add_argument("--no-verify-images", action="store_true", help="Skip post-dump image-tile verification")
    parser.add_argument("--force-compile", action="store_true", help="Recompile the bench DMB even if up to date")
    parser.add_argument("--force-sync", action="store_true", help="Re-sync to the host even if HEAD/DMB match")
    parser.add_argument("--timeout", type=int, default=900, help="Host world wall timeout in seconds (default: 900)")
    parser.add_argument("--wait-min", type=int, default=180, help="Max minutes to wait for host slot (default: 180)")
    parser.add_argument("--sheet-size", type=int, default=738, help="Max width/height in px per contact-sheet panel")
    args = parser.parse_args(argv)

    t_total_start = time.monotonic()
    label = make_label(args.planets, args.seed, args.label)
    out_dir = (args.out or (REPO_ROOT / "data" / "planet_previews" / label)).resolve()
    dump_dir = (args.dump_dir or (out_dir / "dumps" / label)).resolve()
    compile_log_dir = dump_dir / "compile"

    fp_info = source_fingerprint(REPO_ROOT)
    if fp_info["dirty_dm"]:
        print(
            f"[preview] WARNING: {len(fp_info['dirty_dm'])} uncommitted tracked DM/recipe change(s) exist; "
            f"remote.py sync uploads committed HEAD ({fp_info['head'][:11]}), while local compile uses the working tree.",
            flush=True,
        )

    # 1. Compile if needed
    dmb_path, compile_s, did_compile = ensure_compiled(
        repo=REPO_ROOT,
        byond_bin=args.byond_bin,
        heavy_script=args.heavy,
        owner=args.owner,
        stem=args.stem,
        log_dir=compile_log_dir,
        fp_info=fp_info,
        force=args.force_compile,
    )

    # 2. Sync to game host if needed
    sync_s, did_sync = ensure_synced(
        remote_script=args.remote,
        owner=args.owner,
        repo=REPO_ROOT,
        dmb=dmb_path,
        engine=args.engine,
        head=fp_info["head"],
        force_sync=args.force_sync or did_compile,
    )

    # 3. Run world on host + fetch dump
    host_s, summary = run_host_dump(
        remote_script=args.remote,
        owner=args.owner,
        label=label,
        dump_dir=dump_dir,
        planets=args.planets,
        seed=args.seed,
        band=args.band,
        recipe_planets=args.recipe_planets,
        big_planet=args.big_planet,
        verify_images=not args.no_verify_images,
        timeout_sec=args.timeout,
        wait_min=args.wait_min,
    )

    # 4. Render offline with PIL
    t_render0 = time.monotonic()
    render_reports: list[dict[str, Any]] = []
    png_paths: list[str] = []
    spawn_png_paths: list[str] = []
    for p_entry in summary.get("planets") or []:
        mfile = p_entry.get("manifest_file")
        if not mfile:
            continue
        mpath = dump_dir / mfile
        rep = render_planet.render_manifest(
            mpath,
            out_dir,
            repo_root=REPO_ROOT,
            with_spawns=args.spawns,
            sheet_panel_size=args.sheet_size,
        )
        render_reports.append(rep)
        png_paths.extend(rep["pngs"])
        spawn_png_paths.extend(rep["spawn_pngs"])
    render_s = round(time.monotonic() - t_render0, 3)
    total_s = round(time.monotonic() - t_total_start, 3)

    stages = {
        "compile": compile_s,
        "sync": sync_s,
        "host_run": host_s,
        "render": render_s,
    }
    dominant_name, dominant_s = max(stages.items(), key=lambda kv: kv[1])
    dominant_pct = (100.0 * dominant_s / total_s) if total_s > 0 else 0.0

    receipt = {
        "label": label,
        "commit": fp_info["head"],
        "planets": args.planets,
        "seed": args.seed,
        "band": args.band,
        "engine": str(args.engine),
        "dump_dir": str(dump_dir),
        "out_dir": str(out_dir),
        "did_compile": did_compile,
        "did_sync": did_sync,
        "timings_s": {**stages, "total": total_s},
        "dominant_stage": {"stage": dominant_name, "seconds": dominant_s, "pct": round(dominant_pct, 1)},
        "subsystem_init_total_ms": summary.get("subsystem_init_total_ms"),
        "host_planets": summary.get("planets"),
        "renders": render_reports,
    }
    receipt_path = out_dir / f"preview_run_{label}.json"
    out_dir.mkdir(parents=True, exist_ok=True)
    receipt_path.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")

    print("\n=== Planet Preview Summary ===")
    print(f"Commit:  {fp_info['head'][:11]}  Seed: {args.seed}  Band: {args.band}")
    print(
        f"Timings: compile={compile_s:.1f}s ({'compiled' if did_compile else 'cached'})  "
        f"sync={sync_s:.1f}s ({'synced' if did_sync else 'cached'})  "
        f"host_run={host_s:.1f}s  render={render_s:.1f}s  TOTAL={total_s:.1f}s"
    )
    print(f"Dominant stage: {dominant_name} ({dominant_s:.1f}s, {dominant_pct:.1f}% of total)")
    if summary.get("subsystem_init_total_ms") is not None:
        print(f"Host load indicator: subsystem_init_total_ms={summary['subsystem_init_total_ms']}")
    for p_entry in summary.get("planets") or []:
        tm = p_entry.get("timings_ms") or {}
        chk = p_entry.get("image_tile_check") or {}
        print(
            f"  Planet {p_entry.get('slug')} ({p_entry.get('planet_type')}): "
            f"route={p_entry.get('route', {}).get('route')} native={p_entry.get('rd_native_ground')} "
            f"levels={p_entry.get('level_count')} build={tm.get('build_ms', 0):.0f}ms "
            f"dump={tm.get('dump_ms', 0):.0f}ms unload={tm.get('unload_ms', 0):.0f}ms "
            f"image_check={chk.get('checked', 0)}/{chk.get('mismatches', 0)}mm"
        )
    print("Rendered PNGs:")
    for p in png_paths:
        print(f"  {p}")
    for p in spawn_png_paths:
        print(f"  {p}")
    total_missing = sum(r["missing_sprite_total"] for r in render_reports)
    if total_missing:
        print(f"Missing sprites: {total_missing} total draw(s):")
        for r in render_reports:
            for row in r["missing_sprites"]:
                print(
                    f"  [{r['slug']}] {row['reason']}: icon={row['icon']!r} state={row['icon_state']!r} "
                    f"dir={row['dir']} count={row['count']} sample={row['sample_depth_x_y']} types={row['types']}"
                )
    else:
        print("Missing sprites: 0")
    print(f"Receipt: {receipt_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
