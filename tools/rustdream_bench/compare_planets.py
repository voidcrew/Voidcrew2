#!/usr/bin/env python3
"""Compare terrain distributions between the RustDream engine path and DM path.

Builds a scratch probe DMB, runs batches of planet terrain generations through
both paths on RustDream (engine path vs RUSTYOND_BRIDGE_DISABLE=planet DM path),
captures `rd_planet_dump` (engine) and the DM-side equivalent turf dump alongside
biome shares, cave fraction and closed fraction, and reports differences against
a fixed tolerance.
"""

from __future__ import annotations

import argparse
import collections
import ctypes
import hashlib
import json
import math
import os
import re
import shutil
import socket
import statistics
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

CREATE_NO_WINDOW = 0x08000000

GAME_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_PLANETS = ["lava", "ice", "beach", "jungle", "wasteland"]
DEFAULT_BYOND_BIN = Path("C:/Program Files (x86)/BYOND/bin")
DEFAULT_RUSTDREAM_BIN = Path("C:/Users/isaac/code/tg-voidcrew/data/rustdream/base/byond-dmb-m1.exe")
DEFAULT_HEAVY_SCRIPT = Path("C:/Users/isaac/code/tg-tools/rdheavy/heavy.py")
DEFAULT_OUT_DIR = Path("C:/Users/isaac/code/tg-voidcrew/data/rustdream/wp10/distributions")

PROBE_DM_SOURCE = r"""
#ifdef RUSTDREAM_DIST_PROBE
SUBSYSTEM_DEF(rd_dist_probe)
	name = "RustDream Distribution Probe"
	flags = SS_NO_FIRE
	init_stage = INITSTAGE_MAX

/datum/controller/subsystem/rd_dist_probe/Initialize()
	Master.sleep_offline_after_initializations = FALSE
	CONFIG_SET(flag/toast_notification_on_init, FALSE)
	SSticker.delay_end = TRUE
	SSticker.roundend_check_paused = TRUE
	SSticker.timeLeft = -1
	INVOKE_ASYNC(src, PROC_REF(run_batch))
	return SS_INIT_SUCCESS

/datum/controller/subsystem/rd_dist_probe/proc/sorted_dump_text(list/counts)
	var/list/keys = sort_list(counts)
	var/list/lines = list()
	for(var/k in keys)
		lines += "[k]\t[counts[k]]"
	return jointext(lines, "\n")

/datum/controller/subsystem/rd_dist_probe/proc/run_batch()
	UNTIL(Master.init_stage_completed >= INITSTAGE_MAX && SSticker.current_state >= GAME_STATE_PREGAME)
	SSticker.delay_end = TRUE
	SSticker.roundend_check_paused = TRUE
	SSticker.timeLeft = -1
	sleep(1 SECONDS)

	var/job_path = world.GetConfig("env", "RD_DIST_JOB")
	if(!job_path || !rustg_file_exists(job_path))
		log_world("rd_dist_probe: missing RD_DIST_JOB=[job_path]")
		shutdown()
		return
	var/list/cfg = json_decode(rustg_file_read(job_path))
	var/out_ndjson = cfg["out_ndjson"]
	var/dump_dir = cfg["dump_dir"]
	var/done_file = cfg["done_file"]
	var/expect_path = cfg["path"]
	var/list/tasks = cfg["tasks"]

	var/using_engine = rd_has("planet") && rd_has("job")
	var/actual_path = using_engine ? "engine" : "dm"
	if(expect_path && actual_path != expect_path)
		log_world("rd_dist_probe: PATH MISMATCH expected=[expect_path] actual=[actual_path]")
		rustg_file_write("path_mismatch:[actual_path]", done_file)
		shutdown()
		return

	var/static/list/planet_types = list(
		"lava" = /obj/structure/overmap/planet/lava,
		"ice" = /obj/structure/overmap/planet/ice,
		"beach" = /obj/structure/overmap/planet/beach,
		"jungle" = /obj/structure/overmap/planet/jungle,
		"wasteland" = /obj/structure/overmap/planet/wasteland,
	)

	// Claim one dedicated 123x123 planet slot and reuse it across the batch.
	var/turf/overmap_spot = SSovermap.get_unused_overmap_square()
	var/obj/structure/overmap/planet/holder = new /obj/structure/overmap/planet/lava(overmap_spot)
	holder.zone_band = 2
	var/datum/map_footprint/fp = SSovermap.claim_free_slot(MAP_TENANT_CLASS_PLANET, holder, zone_name = "DistCheck")
	var/datum/map_zone/zone = fp.zone
	var/datum/space_level/level
	if(length(zone.z_levels))
		level = zone.z_levels[1]
	else
		level = SSmapping.add_new_zlevel("DistCheck surface", list(ZTRAIT_MINING = TRUE, ZTRAIT_LINKAGE = UNAFFECTED))
		zone.add_space_level(level)
	fp.attach_level(level)
	level.set_bounds_at(fp.low_x, fp.low_y, min(123, fp.get_width()), min(123, fp.get_height()), fp)
	level.place_cordon()
	fp.owner = null
	qdel(holder)

	var/list/prev_areas = list()
	for(var/list/task as anything in tasks)
		var/planet_key = task["planet"]
		var/seed = text2num("[task["seed"]]")
		var/contact_type = planet_types[planet_key]
		var/obj/structure/overmap/planet/contact = new contact_type(overmap_spot)
		contact.zone_band = 2
		contact.apply_planet_identity()
		contact.footprint = fp
		contact.mapzone = zone
		fp.owner = contact

		var/datum/overmap/planet/pinfo = new contact.planet
		var/surface_area_type = pinfo.surface_area
		var/planet_template = pinfo.planet_template
		fp.baseturf = pinfo.baseturf
		qdel(pinfo)

		// Reset footprint to clean space in a fresh planet surface area.
		var/area/overmap_encounter/planetoid/surface_area = new surface_area_type
		surface_area.zone_band = 2
		var/list/turf/block_turfs = fp.get_block()
		for(var/turf/T as anything in block_turfs)
			if(T.loc != surface_area)
				T.change_area(T.loc, surface_area)
			if(T.type != /turf/open/space/basic)
				T.ChangeTurf(/turf/open/space/basic, flags = CHANGETURF_IGNORE_AIR)
			CHECK_TICK
		surface_area.reg_in_areas_in_z()
		for(var/area/old_a as anything in prev_areas)
			if(!QDELETED(old_a))
				qdel(old_a)
		prev_areas = list(surface_area)

		// Ensure we start at the top of a fresh tick so rand_seed(seed) determines the
		// exact 24-bit engine seed used inside rd_build_planet_terrain().
		stoplag()
		var/engine_seed = null
		if(using_engine)
			rand_seed(seed)
			engine_seed = rand(1, 16777215)

		var/t0 = REALTIMEOFDAY
		rand_seed(seed)
		var/datum/rd_planet_plan/plan
		if(using_engine && rd_has("planet", 2))
			plan = contact.rd_acquire_plan()
			if(!plan)
				rustg_file_write("missing v2 plan for [planet_key]", done_file)
				shutdown()
				return
			engine_seed = plan.seed
			plan.install(surface_area, fp)
		else
			surface_area.RunTerrainGeneration()
		var/gen_ds = REALTIMEOFDAY - t0

		var/rd_dump_text = null
		var/rd_info_cave = null
		var/rd_info_tiles = null
		var/rd_info_hash = null
		var/rd_info_gen_ms = null
		var/list/rd_dump_counts = list()
		var/rd_dump_closed = 0
		if(using_engine)
			var/job = plan?.job
			if(!job)
				var/datum/planet/pdef = new planet_template
				var/handle = pdef.rd_type_handle()
				qdel(pdef)
				job = RD_CALL("rd_planet_submit")(handle, list("seed" = engine_seed,
					"width" = fp.get_width(), "height" = fp.get_height(), "band" = 1, "deadline" = null))
			if(job && rd_job_wait(job) == RD_JOB_DONE)
				var/list/info = call_ext("rustdream", "byond:rd_planet_info")(job)
				rd_info_cave = info["cave_tiles"]
				rd_info_tiles = info["tiles"]
				rd_info_hash = info["hash"]
				rd_info_gen_ms = info["gen_ms"]
				rd_dump_text = call_ext("rustdream", "byond:rd_planet_dump")(job)
				for(var/line in splittext(rd_dump_text, "\n"))
					if(!length(line))
						continue
					var/list/parts = splittext(line, "\t")
					if(plan)
						if(parts[1] != "turf")
							continue
						parts.Cut(1,2)
					if(length(parts) == 2)
						var/cnt = text2num(parts[2])
						rd_dump_counts[parts[1]] = cnt
						if(findtext(parts[1], "/turf/closed/") == 1)
							rd_dump_closed += cnt
			if(plan)
				qdel(plan)
			else if(job)
				call_ext("rustdream", "byond:rd_job_free")(job)

		var/list/turf_counts = list()
		var/list/biome_counts = list()
		var/cave_tiles = 0
		var/surface_tiles = 0
		var/closed_tiles = 0
		var/cave_closed_tiles = 0
		var/missing_biome = 0
		var/list/seen_cave_areas = list()

		for(var/turf/T as anything in fp.get_block())
			var/tkey = "[T.type]"
			turf_counts[tkey] = (turf_counts[tkey] || 0) + 1
			var/bkey = T.generating_biome ? "[T.generating_biome.type]" : "null"
			if(T.generating_biome)
				biome_counts[bkey] = (biome_counts[bkey] || 0) + 1
			else
				missing_biome++
			var/in_cave = istype(T.loc, /area/overmap_encounter/planetoid/cave)
			if(in_cave)
				cave_tiles++
				seen_cave_areas[T.loc] = TRUE
			else
				surface_tiles++
			if(isclosedturf(T))
				closed_tiles++
				if(in_cave)
					cave_closed_tiles++
		for(var/area/ca as anything in seen_cave_areas)
			prev_areas |= ca

		var/installed_dump_text = sorted_dump_text(turf_counts)
		if(dump_dir)
			if(using_engine && !isnull(rd_dump_text))
				rustg_file_write(rd_dump_text, "[dump_dir]/[planet_key]_engine_seed[seed]_rd_dump.txt")
			rustg_file_write(installed_dump_text, "[dump_dir]/[planet_key]_[actual_path]_seed[seed]_installed_dump.txt")

		var/list/rec = list(
			"planet" = planet_key,
			"path" = actual_path,
			"seed" = seed,
			"engine_seed" = engine_seed,
			"tiles" = length(block_turfs),
			"surface_tiles" = surface_tiles,
			"cave_tiles" = cave_tiles,
			"closed_tiles" = closed_tiles,
			"cave_closed_tiles" = cave_closed_tiles,
			"missing_biome" = missing_biome,
			"biome_counts" = biome_counts,
			"turf_counts" = turf_counts,
			"rd_dump_counts" = using_engine ? rd_dump_counts : null,
			"rd_dump_closed" = using_engine ? rd_dump_closed : null,
			"rd_info_cave" = rd_info_cave,
			"rd_info_tiles" = rd_info_tiles,
			"rd_info_hash" = rd_info_hash,
			"rd_info_gen_ms" = rd_info_gen_ms,
			"gen_wall_ds" = gen_ds,
		)
		rustg_file_append("[json_encode(rec)]\n", out_ndjson)
		log_world("rd_dist_probe: [planet_key] path=[actual_path] seed=[seed] tiles=[length(block_turfs)] cave=[cave_tiles] closed=[closed_tiles] rd_cave=[rd_info_cave] rd_closed=[rd_dump_closed] ds=[gen_ds]")

		contact.footprint = null
		contact.mapzone = null
		fp.owner = null
		qdel(contact)

	rustg_file_write("ok", done_file)
	shutdown()
#endif
"""


class _MemoryCounters(ctypes.Structure):
    _fields_ = [
        ("cb", ctypes.c_ulong),
        ("PageFaultCount", ctypes.c_ulong),
        ("PeakWorkingSetSize", ctypes.c_size_t),
        ("WorkingSetSize", ctypes.c_size_t),
        ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
        ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
        ("PagefileUsage", ctypes.c_size_t),
        ("PeakPagefileUsage", ctypes.c_size_t),
        ("PrivateUsage", ctypes.c_size_t),
    ]


def query_rss_mib(pid: int) -> tuple[float, float]:
    k32 = ctypes.windll.kernel32
    handle = k32.OpenProcess(0x1000 | 0x0010, False, int(pid))
    if not handle:
        handle = k32.OpenProcess(0x1000, False, int(pid))
    if not handle:
        return (0.0, 0.0)
    try:
        c = _MemoryCounters()
        c.cb = ctypes.sizeof(c)
        if not k32.K32GetProcessMemoryInfo(handle, ctypes.byref(c), c.cb):
            return (0.0, 0.0)
        return (c.WorkingSetSize / (1024**2), c.PeakWorkingSetSize / (1024**2))
    finally:
        k32.CloseHandle(handle)


def terminate_proc(proc: subprocess.Popen[Any]) -> None:
    if proc.poll() is not None:
        return
    try:
        proc.terminate()
        proc.wait(timeout=5)
    except Exception:
        pass
    if proc.poll() is None:
        try:
            proc.kill()
            proc.wait(timeout=5)
        except Exception:
            pass


def current_git_head() -> str:
    try:
        out = subprocess.check_output(
            ["git", "-C", str(GAME_ROOT), "rev-parse", "HEAD"],
            creationflags=CREATE_NO_WINDOW, stdin=subprocess.DEVNULL, text=True,
        )
        return out.strip()
    except Exception:
        return "unknown"


def prepare_runtime(stage: Path) -> None:
    stage.mkdir(parents=True, exist_ok=True)
    head = current_git_head()
    stamp = stage / ".prepared_ok"
    if stamp.is_file() and stamp.read_text(encoding="utf-8", errors="replace").strip() == head:
        return
    for name in (
        "_maps", "config", "icons", "html", "interface", "lua", "rules", "strings",
        "tgui/public", "voidcrew", "sound", "code", "SQL",
    ):
        src = GAME_ROOT / name
        if src.exists():
            shutil.copytree(src, stage / name, dirs_exist_ok=True)
    for name in ("biome.json", "rust_g.dll", "rust_g64.dll", "dreamluau.dll", "dependencies.sh"):
        src = GAME_ROOT / name
        if src.is_file():
            shutil.copy2(src, stage / name)
    cfg_path = stage / "config/config.txt"
    if cfg_path.is_file():
        raw = cfg_path.read_bytes()
        raw = re.sub(rb"(?mi)^(HUB|TTS_HTTP_URL|TTS_HTTP_TOKEN|TOAST_NOTIFICATION_ON_INIT)(?=\s|$)", rb"#\1", raw)
        cfg_path.write_bytes(raw)
    stamp.write_text(head + "\n", encoding="utf-8")


def compile_probe(out_dir: Path, byond_bin: Path, heavy_script: Path, owner: str) -> tuple[Path, Path]:
    scratch_dir = out_dir / "scratch"
    scratch_dir.mkdir(parents=True, exist_ok=True)
    dm_exe = byond_bin / "dm.exe"
    if not dm_exe.is_file():
        raise FileNotFoundError(f"dm.exe not found at {dm_exe}")

    # Place scratch .dm/.dme temporarily in GAME_ROOT so relative #includes resolve, then clean up.
    stem = "_rd_dist_probe_tmp"
    tmp_dm = GAME_ROOT / f"{stem}.dm"
    tmp_dme = GAME_ROOT / f"{stem}.dme"
    tmp_dmb = GAME_ROOT / f"{stem}.dmb"
    tmp_rsc = GAME_ROOT / f"{stem}.rsc"
    dest_dmb = scratch_dir / "dist_probe.dmb"
    dest_rsc = scratch_dir / "dist_probe.rsc"
    compile_log = scratch_dir / "compile.log"

    tmp_dm.write_text(PROBE_DM_SOURCE.lstrip(), encoding="utf-8")
    dme_bytes = (GAME_ROOT / "tgstation.dme").read_bytes()
    tmp_dme.write_bytes(dme_bytes + f'\n#include "{stem}.dm"\n'.encode("utf-8"))

    t0 = time.monotonic()
    print("[compare_planets] compiling scratch distribution probe DMB via heavy.py ...", flush=True)
    try:
        cmd = [
            sys.executable, "-B", str(heavy_script), "run", "cargo", "--owner", owner, "--",
            str(dm_exe), "-DCBT", "-DRUSTDREAM_DIST_PROBE", tmp_dme.name,
        ]
        with compile_log.open("w", encoding="utf-8", errors="replace") as logf:
            proc = subprocess.Popen(
                cmd, cwd=str(GAME_ROOT), stdout=logf, stderr=subprocess.STDOUT,
                stdin=subprocess.DEVNULL, creationflags=CREATE_NO_WINDOW,
            )
            rc = proc.wait()
        elapsed = time.monotonic() - t0
        print(f"[compare_planets] compile rc={rc} in {elapsed:.1f}s (log: {compile_log})", flush=True)
        if rc != 0 or not tmp_dmb.is_file() or not tmp_rsc.is_file():
            tail = compile_log.read_text(encoding="utf-8", errors="replace").splitlines()[-40:]
            raise RuntimeError("Scratch distribution probe compile failed:\n" + "\n".join(tail))
        shutil.move(str(tmp_dmb), str(dest_dmb))
        shutil.move(str(tmp_rsc), str(dest_rsc))
    finally:
        for p in (tmp_dm, tmp_dme, tmp_dmb, tmp_rsc):
            if p.exists():
                try:
                    p.unlink()
                except OSError:
                    pass
    return dest_dmb, dest_rsc


def run_batch_inner(spec_path: Path) -> int:
    spec = json.loads(spec_path.read_text(encoding="utf-8"))
    stage = Path(spec["stage_dir"])
    dmb_src = Path(spec["dmb_path"])
    rsc_src = Path(spec["rsc_path"])
    engine_bin = Path(spec["rustdream_bin"])
    batch_dir = Path(spec["batch_dir"])
    batch_id = spec["batch_id"]
    path_mode = spec["path"]
    port = int(spec["port"])
    max_rss_mib = int(spec["max_rss_mib"])
    timeout_sec = int(spec["timeout_sec"])
    tasks = spec["tasks"]

    batch_dir.mkdir(parents=True, exist_ok=True)
    prepare_runtime(stage)
    shutil.copy2(dmb_src, stage / "dist_probe.dmb")
    shutil.copy2(rsc_src, stage / "dist_probe.rsc")
    (stage / "data/spritesheets/smart_cache").mkdir(parents=True, exist_ok=True)

    dumps_dir = Path(spec["dumps_dir"])
    dumps_dir.mkdir(parents=True, exist_ok=True)
    ndjson_path = batch_dir / "records.ndjson"
    done_path = batch_dir / "done.txt"
    job_log_path = batch_dir / "engine_jobs.log"
    for p in (ndjson_path, done_path, job_log_path):
        if p.exists():
            p.unlink()

    job_cfg = {
        "path": path_mode,
        "out_ndjson": str(ndjson_path).replace("\\", "/"),
        "dump_dir": str(dumps_dir).replace("\\", "/"),
        "done_file": str(done_path).replace("\\", "/"),
        "tasks": tasks,
    }
    job_cfg_path = batch_dir / "job.json"
    job_cfg_path.write_text(json.dumps(job_cfg, indent=2), encoding="utf-8")

    env = os.environ.copy()
    env["RUSTYOND_BRIDGE"] = "1"
    env["RUSTYOND_BRIDGE_DISABLE"] = "planet" if path_mode == "dm" else ""
    env["RUSTYOND_JOB_LOG"] = str(job_log_path)
    env["RD_DIST_JOB"] = str(job_cfg_path).replace("\\", "/")

    cmd = [
        str(engine_bin), "dist_probe.dmb",
        "--listen", f"127.0.0.1:{port}",
        "--auto", "--quiet", "-trusted",
        "--boot-max-rss-mib", str(max_rss_mib),
    ]

    stdout_path = batch_dir / "stdout.log"
    stderr_path = batch_dir / "stderr.log"
    t0 = time.monotonic()
    peak_rss = 0.0
    abort_reason = None
    done_seen_at = None

    print(
        f"[compare_planets] start {batch_id} path={path_mode} port={port} tasks={len(tasks)}",
        flush=True,
    )
    with stdout_path.open("w", encoding="utf-8", errors="replace") as outf, \
         stderr_path.open("w", encoding="utf-8", errors="replace") as errf:
        proc = subprocess.Popen(
            cmd, cwd=str(stage), env=env, stdout=outf, stderr=errf,
            stdin=subprocess.DEVNULL, creationflags=CREATE_NO_WINDOW,
        )
        try:
            while True:
                rc = proc.poll()
                rss, prss = query_rss_mib(proc.pid)
                peak_rss = max(peak_rss, rss, prss)
                elapsed = time.monotonic() - t0
                if rss > max_rss_mib:
                    abort_reason = f"rss_limit ({rss:.1f} > {max_rss_mib})"
                    terminate_proc(proc)
                    break
                if rc is not None:
                    break
                if done_path.is_file():
                    if done_seen_at is None:
                        done_seen_at = time.monotonic()
                    elif time.monotonic() - done_seen_at >= 20.0:
                        terminate_proc(proc)
                        break
                if elapsed >= timeout_sec:
                    abort_reason = f"timeout ({elapsed:.1f}s)"
                    terminate_proc(proc)
                    break
                time.sleep(0.1)
        finally:
            terminate_proc(proc)

    wall = time.monotonic() - t0
    done_text = done_path.read_text(encoding="utf-8", errors="replace").strip() if done_path.is_file() else ""
    meta = {
        "batch_id": batch_id,
        "path": path_mode,
        "port": port,
        "tasks": tasks,
        "exit_code": proc.returncode,
        "wall_s": round(wall, 2),
        "peak_rss_mib": round(peak_rss, 1),
        "done": done_text,
        "abort_reason": abort_reason,
    }
    (batch_dir / "meta.json").write_text(json.dumps(meta, indent=2), encoding="utf-8")
    print(
        f"[compare_planets] end {batch_id}: rc={proc.returncode} done={done_text!r} "
        f"wall={wall:.1f}s peak_rss={peak_rss:.1f}MiB",
        flush=True,
    )
    return 0 if (done_text == "ok" and abort_reason is None) else 1


def summarize_series(vals: list[float]) -> dict[str, float]:
    n = len(vals)
    if n == 0:
        return {"n": 0, "mean": 0.0, "std": 0.0, "min": 0.0, "max": 0.0}
    mean = statistics.mean(vals)
    std = statistics.stdev(vals) if n > 1 else 0.0
    return {
        "n": n,
        "mean": mean,
        "std": std,
        "min": min(vals),
        "max": max(vals),
    }


def compare_metric(name: str, eng_vals: list[float], dm_vals: list[float], tol: float) -> dict[str, Any]:
    e = summarize_series(eng_vals)
    d = summarize_series(dm_vals)
    delta = e["mean"] - d["mean"]
    var_e = (e["std"] ** 2) / e["n"] if e["n"] > 0 else 0.0
    var_d = (d["std"] ** 2) / d["n"] if d["n"] > 0 else 0.0
    se_diff = math.sqrt(var_e + var_d)
    flagged = abs(delta) > tol
    return {
        "metric": name,
        "engine": e,
        "dm": d,
        "delta": delta,
        "delta_pp": round(delta * 100.0, 2),
        "se_diff_pp": round(se_diff * 100.0, 2),
        "tolerance_pp": round(tol * 100.0, 2),
        "flagged": flagged,
    }


def analyze_records(out_dir: Path, planets: list[str], tolerance: float) -> dict[str, Any]:
    records: list[dict[str, Any]] = []
    batches_dir = out_dir / "batches"
    if batches_dir.is_dir():
        for rec_file in sorted(batches_dir.glob("*/records.ndjson")):
            for line in rec_file.read_text(encoding="utf-8", errors="replace").splitlines():
                if line.strip():
                    records.append(json.loads(line))
    combined_ndjson = out_dir / "all_records.ndjson"
    if records:
        combined_ndjson.write_text(
            "\n".join(json.dumps(r) for r in records) + "\n", encoding="utf-8"
        )
    elif combined_ndjson.is_file():
        for line in combined_ndjson.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.strip():
                records.append(json.loads(line))

    by_planet_path: dict[tuple[str, str], list[dict[str, Any]]] = collections.defaultdict(list)
    for r in records:
        by_planet_path[(r["planet"], r["path"])].append(r)

    summary: dict[str, Any] = {
        "tolerance": tolerance,
        "tolerance_pp": round(tolerance * 100.0, 2),
        "planets": {},
        "flagged_count": 0,
        "total_metrics": 0,
        "rd_dump_cross_checks": [],
    }

    md_lines: list[str] = [
        "# Planet Terrain Distribution Comparison (Engine vs DM)",
        "",
        f"Fixed tolerance: **+/-{tolerance * 100:.1f} percentage points (pp)** on mean shares/fractions.",
        "",
    ]

    for planet in planets:
        eng_recs = by_planet_path.get((planet, "engine"), [])
        dm_recs = by_planet_path.get((planet, "dm"), [])
        if not eng_recs and not dm_recs:
            continue

        # Cross-check rd_planet_dump / rd_planet_info against installed footprint counts on engine path.
        dump_mismatches = 0
        for r in eng_recs:
            if r.get("rd_info_cave") is not None and r["rd_info_cave"] != r["cave_tiles"]:
                dump_mismatches += 1
            if r.get("rd_dump_closed") is not None and r["rd_dump_closed"] != r["closed_tiles"]:
                dump_mismatches += 1
        summary["rd_dump_cross_checks"].append({
            "planet": planet,
            "engine_seeds": len(eng_recs),
            "dump_vs_installed_mismatches": dump_mismatches,
        })

        def frac(recs: list[dict[str, Any]], key: str) -> list[float]:
            return [r[key] / r["tiles"] for r in recs if r.get("tiles")]

        def cave_closed_frac(recs: list[dict[str, Any]]) -> list[float]:
            return [r["cave_closed_tiles"] / r["cave_tiles"] for r in recs if r.get("cave_tiles")]

        core_metrics = [
            compare_metric("cave_fraction", frac(eng_recs, "cave_tiles"), frac(dm_recs, "cave_tiles"), tolerance),
            compare_metric("closed_fraction_total", frac(eng_recs, "closed_tiles"), frac(dm_recs, "closed_tiles"), tolerance),
            compare_metric("closed_fraction_in_caves", cave_closed_frac(eng_recs), cave_closed_frac(dm_recs), tolerance),
        ]

        # Biome shares across union of biomes observed on either path.
        all_biomes = sorted({
            b for recs in (eng_recs, dm_recs) for r in recs for b in (r.get("biome_counts") or {}).keys()
        })
        biome_metrics = []
        for b in all_biomes:
            ev = [(r.get("biome_counts") or {}).get(b, 0) / r["tiles"] for r in eng_recs if r.get("tiles")]
            dv = [(r.get("biome_counts") or {}).get(b, 0) / r["tiles"] for r in dm_recs if r.get("tiles")]
            biome_metrics.append(compare_metric(b, ev, dv, tolerance))

        # Turf-type shares from rd_planet_dump (engine pre-init) vs DM installed dump,
        # and engine installed vs DM installed (apples-to-apples post-ore-roll).
        all_turfs = sorted({
            t for recs in (eng_recs, dm_recs) for r in recs for t in (r.get("turf_counts") or {}).keys()
        })
        turf_metrics = []
        for t in all_turfs:
            ev = [(r.get("turf_counts") or {}).get(t, 0) / r["tiles"] for r in eng_recs if r.get("tiles")]
            dv = [(r.get("turf_counts") or {}).get(t, 0) / r["tiles"] for r in dm_recs if r.get("tiles")]
            m = compare_metric(t, ev, dv, tolerance)
            if m["engine"]["mean"] >= 0.01 or m["dm"]["mean"] >= 0.01 or m["flagged"]:
                turf_metrics.append(m)

        # Also compare rd_planet_dump pre-init counts for engine against DM installed counts.
        dump_turfs = sorted({
            t for r in eng_recs for t in (r.get("rd_dump_counts") or {}).keys()
        } | {
            t for r in dm_recs for t in (r.get("turf_counts") or {}).keys()
        })
        dump_metrics = []
        for t in dump_turfs:
            ev = [(r.get("rd_dump_counts") or {}).get(t, 0) / r["tiles"] for r in eng_recs if r.get("tiles")]
            dv = [(r.get("turf_counts") or {}).get(t, 0) / r["tiles"] for r in dm_recs if r.get("tiles")]
            m = compare_metric(t, ev, dv, tolerance)
            if m["engine"]["mean"] >= 0.01 or m["dm"]["mean"] >= 0.01 or m["flagged"]:
                dump_metrics.append(m)

        planet_flagged = sum(1 for m in (core_metrics + biome_metrics) if m["flagged"])
        summary["flagged_count"] += planet_flagged
        summary["total_metrics"] += len(core_metrics) + len(biome_metrics)
        summary["planets"][planet] = {
            "engine_seeds": len(eng_recs),
            "dm_seeds": len(dm_recs),
            "dump_vs_installed_mismatches": dump_mismatches,
            "core": core_metrics,
            "biomes": biome_metrics,
            "turfs_installed": turf_metrics,
            "turfs_rd_dump_vs_dm": dump_metrics,
        }

        md_lines.append(f"## {planet} (engine n={len(eng_recs)}, DM n={len(dm_recs)}; rd_dump mismatches={dump_mismatches})")
        md_lines.append("")
        md_lines.append("| Metric | Engine mean +/- std (%) | DM mean +/- std (%) | Delta (pp) | SE diff (pp) | Status |")
        md_lines.append("|---|---:|---:|---:|---:|---|")
        for m in core_metrics + biome_metrics:
            e = m["engine"]
            d = m["dm"]
            status = "OUTSIDE" if m["flagged"] else "OK"
            short = m["metric"].replace("/datum/biome/", "biome/")
            md_lines.append(
                f"| `{short}` | {e['mean']*100:.2f} +/- {e['std']*100:.2f} | "
                f"{d['mean']*100:.2f} +/- {d['std']*100:.2f} | "
                f"{m['delta_pp']:+.2f} | {m['se_diff_pp']:.2f} | **{status}** |"
            )
        md_lines.append("")

    (out_dir / "distribution_summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
    (out_dir / "distribution_report.md").write_text("\n".join(md_lines) + "\n", encoding="utf-8")
    print("\n".join(md_lines))
    return summary


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--planets", default=",".join(DEFAULT_PLANETS))
    ap.add_argument("--seeds", type=int, default=10, help="Seeds per planet type per path")
    ap.add_argument("--base-seed", type=int, default=51000)
    ap.add_argument("--batch-size", type=int, default=3, help="Max terrain builds per engine process")
    ap.add_argument("--tolerance", type=float, default=0.05, help="Fixed tolerance as fraction (0.05 = 5 pp)")
    ap.add_argument("--out-dir", type=Path, default=DEFAULT_OUT_DIR)
    ap.add_argument("--byond-bin", type=Path, default=DEFAULT_BYOND_BIN)
    ap.add_argument("--rustdream-bin", type=Path, default=DEFAULT_RUSTDREAM_BIN)
    ap.add_argument("--heavy-script", type=Path, default=DEFAULT_HEAVY_SCRIPT)
    ap.add_argument("--owner", default="wp10")
    ap.add_argument("--port-base", type=int, default=26950)
    ap.add_argument("--max-rss-mib", type=int, default=6144)
    ap.add_argument("--timeout-sec", type=int, default=600)
    ap.add_argument("--paths", default="engine,dm")
    ap.add_argument("--compile-only", action="store_true")
    ap.add_argument("--skip-compile", action="store_true")
    ap.add_argument("--analyze-only", action="store_true")
    ap.add_argument("--fail-on-flag", action="store_true")
    ap.add_argument("--_run-batch", type=Path, default=None, help=argparse.SUPPRESS)
    args = ap.parse_args()

    if args._run_batch is not None:
        return run_batch_inner(args._run_batch)

    planets = [p.strip() for p in args.planets.split(",") if p.strip()]
    paths = [p.strip() for p in args.paths.split(",") if p.strip()]
    args.out_dir.mkdir(parents=True, exist_ok=True)

    if args.analyze_only:
        summary = analyze_records(args.out_dir, planets, args.tolerance)
        return 1 if (args.fail_on_flag and summary["flagged_count"] > 0) else 0

    if args.skip_compile:
        dmb_path = args.out_dir / "scratch/dist_probe.dmb"
        rsc_path = args.out_dir / "scratch/dist_probe.rsc"
        if not dmb_path.is_file() or not rsc_path.is_file():
            raise FileNotFoundError(f"Missing compiled scratch DMB/RSC at {dmb_path}")
    else:
        dmb_path, rsc_path = compile_probe(args.out_dir, args.byond_bin, args.heavy_script, args.owner)
        if args.compile_only:
            print(f"[compare_planets] compiled {dmb_path}", flush=True)
            return 0

    stage_dir = args.out_dir / "runtime"
    dumps_dir = args.out_dir / "dumps"
    batches_dir = args.out_dir / "batches"
    batches_dir.mkdir(parents=True, exist_ok=True)

    # Pack (planet, seed) tasks into batches of at most --batch-size per process per path.
    batch_idx = 0
    for path_mode in paths:
        all_tasks: list[dict[str, Any]] = []
        for p_idx, planet in enumerate(planets):
            for s_idx in range(args.seeds):
                all_tasks.append({
                    "planet": planet,
                    "seed": args.base_seed + (p_idx + 1) * 1000 + s_idx + 1,
                })
        for start in range(0, len(all_tasks), args.batch_size):
            chunk = all_tasks[start : start + args.batch_size]
            batch_id = f"{path_mode}_b{batch_idx:02d}"
            batch_dir = batches_dir / batch_id
            done_file = batch_dir / "done.txt"
            if done_file.is_file() and done_file.read_text(encoding="utf-8", errors="replace").strip() == "ok":
                print(f"[compare_planets] skipping already-complete {batch_id}", flush=True)
                batch_idx += 1
                continue
            batch_dir.mkdir(parents=True, exist_ok=True)
            spec = {
                "batch_id": batch_id,
                "path": path_mode,
                "port": args.port_base + (batch_idx % 20),
                "stage_dir": str(stage_dir),
                "dmb_path": str(dmb_path),
                "rsc_path": str(rsc_path),
                "rustdream_bin": str(args.rustdream_bin),
                "batch_dir": str(batch_dir),
                "dumps_dir": str(dumps_dir),
                "max_rss_mib": args.max_rss_mib,
                "timeout_sec": args.timeout_sec,
                "tasks": chunk,
            }
            spec_path = batch_dir / "spec.json"
            spec_path.write_text(json.dumps(spec, indent=2), encoding="utf-8")
            cmd = [
                sys.executable, "-B", str(args.heavy_script), "run", "world", "--owner", args.owner, "--",
                sys.executable, "-B", str(Path(__file__).resolve()), "--_run-batch", str(spec_path),
            ]
            rc = subprocess.call(cmd, creationflags=CREATE_NO_WINDOW, stdin=subprocess.DEVNULL)
            if rc != 0:
                raise RuntimeError(f"Batch {batch_id} failed with rc={rc}; see {batch_dir}")
            batch_idx += 1

    summary = analyze_records(args.out_dir, planets, args.tolerance)
    return 1 if (args.fail_on_flag and summary["flagged_count"] > 0) else 0


if __name__ == "__main__":
    sys.exit(main())
