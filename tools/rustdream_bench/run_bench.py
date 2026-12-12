#!/usr/bin/env python3
"""Headless planet-loading baseline benchmark runner for DreamDaemon and RustDream.

One command to compile a scratch -DRUSTDREAM_BENCH build, run the full benchmark matrix
on DreamDaemon (dd.exe) and RustDream (byond-dmb.exe) through heavy.py, collect exact
stage timings, tick lag, tile/atom counts, turf distributions, and synchronized process
memory samples, capture a RustDream proc-level terrain profile, save raw data, and print
comparison tables.
"""

from __future__ import annotations

import argparse
import collections
import ctypes
from contextlib import ExitStack
import json
import math
import os
import re
import shutil
import statistics
import subprocess
import sys
import time
from contextlib import nullcontext
from pathlib import Path
from typing import Any

CREATE_NO_WINDOW = 0x08000000

DEFAULT_PLANETS = ["lava", "ice", "beach", "jungle", "wasteland"]
DEFAULT_ENGINES = ["dd", "rustdream"]
DEFAULT_MODES = ["unthrottled", "throttled"]

DEFAULT_BYOND_BIN = Path("C:/Program Files (x86)/BYOND/bin")
DEFAULT_RUSTDREAM_BIN = Path.home() / "code/RustDream/target/release/byond-dmb.exe"
DEFAULT_HEAVY_SCRIPT = Path.home() / "code/tg-tools/rdheavy/heavy.py"
DEFAULT_OUT_DIR = Path.home() / "code/tg-voidcrew/data/rustdream/bench"

GAME_ROOT = Path(__file__).resolve().parents[2]
SCRATCH_STEM = "bench_check"


class _PROCESS_MEMORY_COUNTERS_EX(ctypes.Structure):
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


_KERNEL32 = ctypes.windll.kernel32
_PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
_PROCESS_VM_READ = 0x0010


def query_process_memory(pid: int) -> dict[str, int] | None:
    handle = _KERNEL32.OpenProcess(_PROCESS_QUERY_LIMITED_INFORMATION | _PROCESS_VM_READ, False, int(pid))
    if not handle:
        handle = _KERNEL32.OpenProcess(_PROCESS_QUERY_LIMITED_INFORMATION, False, int(pid))
    if not handle:
        return None
    try:
        counters = _PROCESS_MEMORY_COUNTERS_EX()
        counters.cb = ctypes.sizeof(counters)
        ok = _KERNEL32.K32GetProcessMemoryInfo(handle, ctypes.byref(counters), counters.cb)
        if not ok:
            return None
        return {
            "rss_bytes": int(counters.WorkingSetSize),
            "peak_rss_bytes": int(counters.PeakWorkingSetSize),
            "private_bytes": int(counters.PrivateUsage),
            "pagefile_bytes": int(counters.PagefileUsage),
            "page_faults": int(counters.PageFaultCount),
        }
    finally:
        _KERNEL32.CloseHandle(handle)


def terminate_pid(proc: subprocess.Popen[Any]) -> None:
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


def run_via_heavy(heavy_script: Path, kind: str, owner: str, cmd: list[str], cwd: Path) -> int:
    full_cmd = [sys.executable, str(heavy_script), "run", kind, "--owner", owner, "--", *cmd]
    return subprocess.call(
        full_cmd,
        cwd=str(cwd),
        creationflags=CREATE_NO_WINDOW,
        stdin=subprocess.DEVNULL,
    )


def compile_bench_dmb(byond_bin: Path, heavy_script: Path, owner: str, raw_dir: Path,
                      stem: str = SCRATCH_STEM, define: str = "RUSTDREAM_BENCH", include: str = "") -> Path:
    dm_exe = byond_bin / "dm.exe"
    if not dm_exe.is_file():
        raise FileNotFoundError(f"dm.exe not found at {dm_exe}")
    src_dme = GAME_ROOT / "tgstation.dme"
    scratch_dme = GAME_ROOT / f"{stem}.dme"
    scratch_dmb = GAME_ROOT / f"{stem}.dmb"
    if scratch_dmb.exists():
        scratch_dmb.unlink()
    shutil.copyfile(src_dme, scratch_dme)
    if include:
        with scratch_dme.open("ab") as source:
            source.write(f'\n#include "{include}"\n'.encode("ascii"))
    compile_log = raw_dir / "compile.log"
    raw_dir.mkdir(parents=True, exist_ok=True)
    t0 = time.monotonic()
    print(f"[bench] compiling {scratch_dme.name} with -DCBT -D{define} via heavy.py ...", flush=True)
    try:
        full_cmd = [
            sys.executable,
            str(heavy_script),
            "run",
            "cargo",
            "--owner",
            owner,
            "--",
            str(dm_exe),
            "-DCBT",
            "-D" + define,
            str(scratch_dme),
        ]
        with compile_log.open("w", encoding="utf-8", errors="replace") as logf:
            proc = subprocess.Popen(
                full_cmd,
                cwd=str(GAME_ROOT),
                stdout=logf,
                stderr=subprocess.STDOUT,
                stdin=subprocess.DEVNULL,
                creationflags=CREATE_NO_WINDOW,
            )
            rc = proc.wait()
        elapsed = time.monotonic() - t0
        print(f"[bench] compile finished rc={rc} in {elapsed:.1f}s (log: {compile_log})", flush=True)
        if rc != 0 or not scratch_dmb.is_file():
            tail = compile_log.read_text(encoding="utf-8", errors="replace").splitlines()[-40:]
            raise RuntimeError("dm.exe compile failed:\n" + "\n".join(tail))
        return scratch_dmb
    finally:
        if scratch_dme.exists():
            try:
                scratch_dme.unlink()
            except OSError:
                pass


def exec_single_run(spec_path: Path) -> int:
    """Invoked inside `heavy.py run world` to run one engine process cleanly."""
    spec = json.loads(spec_path.read_text(encoding="utf-8"))
    # A course may request a tighter cap than the host's slot permits.
    if "max_rss_mib" in spec["job_config"]:
        cap = int(spec["job_config"]["max_rss_mib"])
        if cap <= 0:
            raise ValueError("max_rss_mib must be positive")
        spec["max_rss_mib"] = min(cap, int(spec["max_rss_mib"]))
    if spec["job_config"]["mode"] == "unit_tests":
        from unit_tests import run
        return run(spec, GAME_ROOT, query_process_memory, terminate_pid)
    engine = spec["engine"]
    run_id = spec["run_id"]
    port = int(spec["port"])
    dmb_path = Path(spec["dmb_path"])
    byond_bin = Path(spec["byond_bin"])
    rustdream_bin = Path(spec["rustdream_bin"])
    run_out_rel = spec["run_out_rel"]
    run_out_dir = GAME_ROOT / run_out_rel
    dest_raw_dir = Path(spec["dest_raw_dir"])
    job_config = spec["job_config"]
    max_rss_mib = min(int(spec["max_rss_mib"]), int(job_config.get("max_rss_mib", spec["max_rss_mib"])))
    if job_config.get("external_client"):
        max_rss_mib = min(max_rss_mib, 6144)
    timeout_sec = int(spec["timeout_sec"])
    extra_env = spec.get("extra_env", {})
    # Keep the server comparison inside the same leased loopback course. The
    # RustDream executable is also the protocol load client for stock DD.
    if job_config.get("stock_connected"):
        if job_config["mode"] != "connected_round" or not rustdream_bin.is_file():
            raise ValueError("stock_connected requires a connected course and a load client")
        engine = "dd"
        max_rss_mib = min(max_rss_mib, 3500)

    if run_out_dir.exists():
        shutil.rmtree(run_out_dir)
    run_out_dir.mkdir(parents=True, exist_ok=True)
    dest_raw_dir.mkdir(parents=True, exist_ok=True)

    job_file = GAME_ROOT / "data" / "rustdream_bench_job.json"
    job_file.parent.mkdir(parents=True, exist_ok=True)
    job_file.write_text(json.dumps(job_config, indent=2), encoding="utf-8")

    mem_req_file = GAME_ROOT / job_config["mem_req_path"]
    mem_ack_file = GAME_ROOT / job_config["mem_ack_path"]
    done_file = run_out_dir / "done.txt"

    # Remove any leftover capture flag before starting.
    cap_flag_str = job_config.get("profile_capture_flag", "")
    if cap_flag_str:
        cap_flag_path = Path(cap_flag_str)
        if not cap_flag_path.is_absolute():
            cap_flag_path = GAME_ROOT / cap_flag_path
        if cap_flag_path.exists():
            cap_flag_path.unlink()

    if engine == "dd":
        cmd = [
            str(byond_bin / "dd.exe"),
            dmb_path.name,
            "-port",
            str(port),
            "-trusted",
            "-close",
            "-invisible",
        ]
        if job_config["mode"] == "connected_round":
            cmd += ["-ip", "127.0.0.1", "-ports", str(port), "-nowebclient"]
    elif engine == "rustdream":
        cmd = [
            str(rustdream_bin),
            dmb_path.name,
            "--listen",
            f"127.0.0.1:{port}",
            "--auto",
            "--quiet",
            "-trusted",
            "--boot-max-rss-mib",
            str(max_rss_mib),
        ]
    else:
        raise ValueError(f"Unknown engine: {engine}")

    env = os.environ.copy()
    for k, v in extra_env.items():
        env[str(k)] = str(v)
    if engine == "rustdream":
        from strict import apply_strict_default
        apply_strict_default(env, job_config)
        print(f"[bench] {run_id}: RUSTYOND_STRICT_GAME={env['RUSTYOND_STRICT_GAME']}", flush=True)

    connected = None
    if job_config["mode"] in ("connected_round", "target_goal"):
        from connected import ConnectedRound
        connected = ConnectedRound(job_config, run_out_dir, dest_raw_dir, rustdream_bin, port)
        if connected.censuses:
            env.update(RUSTYOND_MEM_REQUEST=str(connected.request), RUSTYOND_MEM_ALLOCATOR="1")
    if job_config["mode"] == "target_goal" and engine == "rustdream":
        env.setdefault("RUSTYOND_TICK_HIST", str(run_out_dir / "tick_hist.json"))
        cmd.extend(["--boot-wall-limit", str(timeout_sec)])
    stdout_path = dest_raw_dir / "stdout.log"
    stderr_path = dest_raw_dir / "stderr.log"
    mem_events_path = dest_raw_dir / "memory_events.ndjson"
    mem_timeline_path = dest_raw_dir / "memory_timeline.ndjson"
    runner_meta_path = dest_raw_dir / "runner_meta.json"

    print(f"[bench] starting {run_id}: engine={engine} mode={job_config['mode']} port={port}", flush=True)
    t_start = time.monotonic()
    last_seq = 0
    last_timeline = 0.0
    last_heartbeat = 0.0
    peak_rss_bytes = 0
    peak_private_bytes = 0
    done_seen_at: float | None = None
    abort_reason: str | None = None
    mem_events: list[dict[str, Any]] = []
    tour = job_config["mode"] == "viewport_tour"
    replay = job_config["mode"] == "planet_abandon"
    if replay:
        from abandon_observer import AbandonObserver
        observer_sessions = AbandonObserver(rustdream_bin, port, GAME_ROOT / "tools/load_client/idle.txt",
                                            dest_raw_dir, run_out_dir, timeout_sec)
        env.setdefault("RUSTYOND_JOB_LOG", str(run_out_dir / "jobs.log"))
        env.setdefault("RUSTYOND_TICK_HIST", str(run_out_dir / "tick_hist.json"))
        cmd.extend(["--boot-wall-limit", str(timeout_sec)])
    picture = dest_raw_dir / "picture.ndjson"
    load = None
    stop = run_out_dir / "observer.stop"
    load_command = []
    if tour:
        # Historical servers need a separately built observer. Current builds
        # provide load-client --picture themselves.
        dedicated = rustdream_bin.with_name("byond-dmb-wp168-observer.exe")
        observer = dedicated if dedicated.is_file() else rustdream_bin
        script = GAME_ROOT / "tools/load_client/idle.txt"
        if job_config.get("ghost_levels"):
            name = "ghost_lifecycle.txt" if job_config["ghost_levels"] == "lifecycle" else "ghost_levels.txt"
            script = GAME_ROOT / "tools/rustdream_bench" / name
        load_command = [str(observer), "load-client", "--connect", f"127.0.0.1:{port}",
                        "--clients", "1", "--duration", str(timeout_sec), "--picture", str(picture),
                        "--script", str(script), "--stop-file", str(stop)]
        cmd.extend(["--boot-wall-limit", str(timeout_sec)])

    with (
        ExitStack() as client_files,
        stdout_path.open("w", encoding="utf-8", errors="replace") as outf,
        stderr_path.open("w", encoding="utf-8", errors="replace") as errf,
        mem_events_path.open("w", encoding="utf-8") as mef,
        mem_timeline_path.open("w", encoding="utf-8") as mtf,
        connected if connected is not None else nullcontext(),
    ):
        proc = subprocess.Popen(
            cmd,
            cwd=str(GAME_ROOT),
            env=env,
            stdout=outf,
            stderr=errf,
            stdin=subprocess.DEVNULL,
            creationflags=CREATE_NO_WINDOW,
        )
        try:
            while True:
                now = time.monotonic()
                elapsed = now - t_start
                rc = proc.poll()
                if replay and rc is None:
                    abort_reason = observer_sessions.poll(client_files, GAME_ROOT, CREATE_NO_WINDOW)
                    if abort_reason:
                        break
                if tour and rc is None:
                    if load is None and (run_out_dir / "load_ready.txt").is_file():
                        load = subprocess.Popen(
                            load_command, cwd=str(GAME_ROOT), stdin=subprocess.DEVNULL,
                            stdout=client_files.enter_context((dest_raw_dir / "client.ndjson").open("wb")),
                            stderr=client_files.enter_context((dest_raw_dir / "client_stderr.log").open("wb")),
                            creationflags=CREATE_NO_WINDOW,
                        )
                    if load is not None and not stop.exists():
                        if load.poll() is not None:
                            abort_reason = f"viewport observer exited before final marker (rc={load.returncode})"
                            break
                        if (run_out_dir / "load_finished.txt").is_file():
                            # Wait for the last expected marker to reach the receiving
                            # socket before ending its script. DM has a bounded drain.
                            truth_file = run_out_dir / "truth.ndjson"
                            if truth_file.is_file() and picture.is_file():
                                try:
                                    with truth_file.open("rb") as src:
                                        expected = [json.loads(line)["marker"] for line in src]
                                    with picture.open("rb") as src:
                                        received = [json.loads(line)["marker"] for line in src]
                                except (ValueError, KeyError):
                                    received, expected = [], ["incomplete"]
                                if expected and received == expected:
                                    stop.touch()
                    if load is not None and stop.exists() and load.poll() is not None:
                        (run_out_dir / "load_drained.txt").touch(exist_ok=True)

                # Check memory handshake request from DM harness.
                if mem_req_file.is_file():
                    try:
                        raw_req = mem_req_file.read_text(encoding="utf-8").strip()
                        if raw_req:
                            req = json.loads(raw_req)
                            seq = int(req.get("seq", 0))
                            if seq > last_seq:
                                mem = query_process_memory(proc.pid) or {}
                                rss = mem.get("rss_bytes", 0)
                                priv = mem.get("private_bytes", 0)
                                peak_rss_bytes = max(peak_rss_bytes, rss)
                                peak_private_bytes = max(peak_private_bytes, priv)
                                ev = {
                                    "seq": seq,
                                    "tag": req.get("tag", ""),
                                    "planet": req.get("planet", ""),
                                    "rep": req.get("rep", 0),
                                    "wt": req.get("wt", 0),
                                    "wall_s": round(elapsed, 3),
                                    **mem,
                                }
                                mem_events.append(ev)
                                mef.write(json.dumps(ev) + "\n")
                                mef.flush()
                                mem_ack_file.write_text(str(seq), encoding="utf-8")
                                last_seq = seq
                                print(
                                    f"[bench] {run_id} +{elapsed:6.1f}s tag={ev['tag']} "
                                    f"planet={ev['planet']} rep={ev['rep']} "
                                    f"rss={rss / (1024**2):.1f}MiB priv={priv / (1024**2):.1f}MiB",
                                    flush=True,
                                )
                    except (OSError, ValueError):
                        pass

                # Periodic timeline + RSS/timeout guard.
                if now - last_timeline >= 0.25:
                    last_timeline = now
                    mem = query_process_memory(proc.pid)
                    if connected is not None:
                        abort_reason = connected.poll(elapsed, mem)
                        if abort_reason:
                            print(f"[bench] {run_id} ABORT: {abort_reason}", flush=True)
                            break
                    if mem:
                        rss = mem["rss_bytes"]
                        priv = mem["private_bytes"]
                        peak_rss_bytes = max(peak_rss_bytes, rss)
                        peak_private_bytes = max(peak_private_bytes, priv)
                        mtf.write(json.dumps({"wall_s": round(elapsed, 3), **mem}) + "\n")
                        if rss > max_rss_mib * 1024 * 1024:
                            abort_reason = f"rss_limit_exceeded ({rss / (1024**2):.1f} MiB > {max_rss_mib} MiB)"
                            print(f"[bench] {run_id} ABORT: {abort_reason}", flush=True)
                            terminate_pid(proc)
                            break

                if now - last_heartbeat >= 30.0:
                    last_heartbeat = now
                    print(
                        f"[bench] {run_id} alive +{elapsed:.0f}s rss_peak={peak_rss_bytes / (1024**2):.1f}MiB "
                        f"events={len(mem_events)}",
                        flush=True,
                    )

                if rc is not None:
                    break

                if done_file.is_file():
                    if done_seen_at is None:
                        done_seen_at = now
                    elif now - done_seen_at >= (30.0 if engine == "rustdream" else 15.0):
                        print(f"[bench] {run_id} done.txt seen; process still alive after grace, terminating pid {proc.pid}", flush=True)
                        terminate_pid(proc)
                        break

                if elapsed >= timeout_sec:
                    abort_reason = f"wall_timeout ({elapsed:.1f}s >= {timeout_sec}s)"
                    print(f"[bench] {run_id} ABORT: {abort_reason}", flush=True)
                    terminate_pid(proc)
                    break

                time.sleep(0.05)
        finally:
            terminate_pid(proc)
            if load is not None:
                terminate_pid(load)
            if replay and observer_sessions.process is not None:
                terminate_pid(observer_sessions.process)

    wall_total = time.monotonic() - t_start
    exit_code = proc.returncode

    # Copy all harness output files to dest_raw_dir.
    for item in run_out_dir.iterdir():
        if item.is_file():
            shutil.copy2(item, dest_raw_dir / item.name)

    # Copy any capture HTML files generated beside capture flag.
    if cap_flag_str:
        cap_flag_path = Path(cap_flag_str)
        if not cap_flag_path.is_absolute():
            cap_flag_path = GAME_ROOT / cap_flag_path
        if cap_flag_path.exists():
            try:
                cap_flag_path.unlink()
            except OSError:
                pass
        for html in cap_flag_path.parent.glob(f"{cap_flag_path.stem}.*.html"):
            target = dest_raw_dir / html.name
            if html.resolve() != target.resolve():
                shutil.copy2(html, target)

    # Copy game runtime.log & worldgen.log if summary tells us log_directory.
    summary_file = dest_raw_dir / "summary.json"
    game_log_dir = None
    summary_data = {}
    if summary_file.is_file():
        try:
            summary_data = json.loads(summary_file.read_text(encoding="utf-8"))
            game_log_dir = summary_data.get("log_directory")
        except ValueError:
            pass
    elif (dest_raw_dir / "profile_procs_meta.json").is_file():
        try:
            meta_data = json.loads((dest_raw_dir / "profile_procs_meta.json").read_text(encoding="utf-8"))
            game_log_dir = meta_data.get("log_directory")
        except ValueError:
            pass

    if game_log_dir:
        gld = GAME_ROOT / game_log_dir
        for log_name in ("runtime.log", "worldgen.log", "dd.log", "mapping.log", "debug.log"):
            src_log = gld / log_name
            if src_log.is_file():
                shutil.copy2(src_log, dest_raw_dir / f"game_{log_name}")

    if connected is not None and (summary_data.get("error") or not summary_data.get("complete")
                                  or not connected.finished and not (run_out_dir / "load_finished.txt").is_file()):
        abort_reason = abort_reason or str(summary_data.get("error") or "connected round did not finish")

    if job_config["mode"] in ("wide_idle", "wide_planet") and not summary_data.get("passed"):
        abort_reason = abort_reason or summary_data.get("error") or "Wide planet scenario did not finish"

    if replay:
        abort_reason = abort_reason or observer_sessions.verify(job_config.get("replay_variant", "owner"),
                                                               summary_data, job_config.get("replay_hold_seconds"))
        if exit_code != 0:
            abort_reason = abort_reason or f"Abandonment scenario exited with {exit_code}"

    if tour:
        if not summary_data.get("complete"):
            abort_reason = abort_reason or f"Viewport tour incomplete: {summary_data.get('errors', [])}"
        if not (run_out_dir / "load_drained.txt").is_file() or load is None or load.returncode != 0:
            abort_reason = abort_reason or "Viewport observer did not drain all markers successfully"

    if job_config["mode"] == "live_round":
        for fixture, baseline in (("fresh", "idle_before_fresh"), ("neighbor", "idle_before_neighbor"), ("reload", "idle_before_reload")):
            landing = summary_data.get(fixture) or {}
            idle = summary_data.get(baseline) or {}
            stages = extract_stage_map(landing.get("stages", []))
            print(
                f"[bench] {fixture} idle mean={idle.get('mean_wall_ms')}ms "
                f"load={landing.get('total_ms')}ms terrain={stages.get('terrain', {}).get('dur_ms')}ms "
                f"ruins={stages.get('ruins', {}).get('dur_ms')}ms", flush=True,
            )
        errors = list(summary_data.get("errors", []))
        release_marker = summary_data.get("slot_release_marker")
        if release_marker:
            worldgen = dest_raw_dir / "game_worldgen.log"
            receipts = worldgen.read_text(encoding="utf-8", errors="replace").count(release_marker) if worldgen.is_file() else 0
            if receipts != 1:
                errors.append(f"Expected one native slot-only release receipt, found {receipts}")
        if not summary_data.get("reload") and not errors:
            errors.append("Missing occupied-slot reload")
        if errors:
            abort_reason = abort_reason or ", ".join(errors)

    post_init_wall = next((e["wall_s"] for e in mem_events if e["tag"] == "post_init"), None)
    runner_meta = {
        "run_id": run_id,
        "engine": engine,
        "mode": job_config["mode"],
        "port": port,
        "cmd": cmd,
        "exit_code": exit_code,
        "wall_total_s": round(wall_total, 3),
        "post_init_wall_s": post_init_wall,
        "peak_rss_bytes": peak_rss_bytes,
        "peak_private_bytes": peak_private_bytes,
        "done_seen": done_file.is_file(),
        "abort_reason": abort_reason,
        "game_log_dir": game_log_dir,
    }
    if connected is not None:
        runner_meta["load_client_stats"] = connected.client_stats()
    if tour:
        runner_meta.update(observer_cmd=load_command, observer_rc=load.returncode if load else None)
    if replay:
        runner_meta["observer_sessions"] = observer_sessions.sessions
    runner_meta_path.write_text(json.dumps(runner_meta, indent=2), encoding="utf-8")
    if job_config["mode"] == "target_goal":
        try:
            import target_goal as tg_reducer
            tg_reducer.reduce_run(dest_raw_dir)
            for fname in ("summary.json", "details.json"):
                src_f = dest_raw_dir / fname
                if src_f.is_file():
                    shutil.copy2(src_f, run_out_dir / fname)
        except Exception as exc:
            print(f"[bench] target_goal reduce warning: {exc}", flush=True)
    print(
        f"[bench] finished {run_id}: rc={exit_code} done={runner_meta['done_seen']} "
        f"wall={wall_total:.1f}s init={post_init_wall}s peak_rss={peak_rss_bytes / (1024**2):.1f}MiB",
        flush=True,
    )
    return 0 if (runner_meta["done_seen"] and abort_reason is None) else 1


def extract_stage_map(stages: list[dict[str, Any]]) -> dict[str, dict[str, Any]]:
    """Collapse stage list into named entries (pre_terrain, terrain, ruins, ruin_post, rivers, populate, post_populate, planet-build, planet-load)."""
    by_key: dict[str, dict[str, Any]] = {}
    for st in stages:
        stype = st.get("type", "")
        label = st.get("label", "")
        if stype == "stage":
            by_key[label] = st
        elif stype in ("planet-build", "planet-load", "planet-teardown", "teardown"):
            by_key[stype] = st

    # Derive unprobed interstitial durations from timestamps.
    pb = by_key.get("planet-build")
    terr = by_key.get("terrain")
    ruins = by_key.get("ruins")
    rivers = by_key.get("rivers")
    pop = by_key.get("populate")
    if pb and terr:
        by_key["pre_terrain"] = {"dur_ms": round(max(0.0, terr["start_ms"] - pb["start_ms"]), 2)}
    if ruins and rivers:
        by_key["ruin_post"] = {"dur_ms": round(max(0.0, rivers["start_ms"] - ruins["end_ms"]), 2)}
    if pop and pb:
        by_key["post_populate"] = {"dur_ms": round(max(0.0, pb["end_ms"] - pop["end_ms"]), 2)}
    return by_key


def pct(values: list[float], p: float) -> float:
    if not values:
        return 0.0
    sv = sorted(values)
    k = (len(sv) - 1) * (p / 100.0)
    lo = math.floor(k)
    hi = math.ceil(k)
    if lo == hi:
        return sv[lo]
    return sv[lo] + (sv[hi] - sv[lo]) * (k - lo)


def load_run_data(raw_dir: Path) -> dict[str, Any] | None:
    meta_path = raw_dir / "runner_meta.json"
    if not meta_path.is_file():
        return None
    meta = json.loads(meta_path.read_text(encoding="utf-8"))
    summary = {}
    if (raw_dir / "summary.json").is_file():
        summary = json.loads((raw_dir / "summary.json").read_text(encoding="utf-8"))
    builds = []
    if (raw_dir / "builds.ndjson").is_file():
        for line in (raw_dir / "builds.ndjson").read_text(encoding="utf-8").splitlines():
            if line.strip():
                builds.append(json.loads(line))
    mem_events = []
    if (raw_dir / "memory_events.ndjson").is_file():
        for line in (raw_dir / "memory_events.ndjson").read_text(encoding="utf-8").splitlines():
            if line.strip():
                mem_events.append(json.loads(line))
    return {"meta": meta, "summary": summary, "builds": builds, "mem_events": mem_events, "raw_dir": raw_dir}


def analyze_capture_html(html_path: Path, top_n: int = 30) -> dict[str, Any]:
    text = html_path.read_text(encoding="utf-8", errors="replace")
    m = re.search(r'<script type="application/json" id="capture">(.*?)</script>', text, re.S)
    if not m:
        raise ValueError(f"No embedded capture JSON in {html_path}")
    data = json.loads(m.group(1))
    stacks = data.get("stacks", [])
    total_samples = sum(count for _, count in stacks)
    elapsed_s = data["elapsed_us"] / 1e6

    leaves: collections.Counter[str] = collections.Counter()
    inclusive: collections.Counter[str] = collections.Counter()
    for stack, count in stacks:
        if not stack:
            continue
        leaves[stack[-1]] += count
        for proc in set(stack):
            inclusive[proc] += count

    # Subtree analysis for /turf/ChangeTurf and place_biome_turf.
    def subtree_stats(target_proc: str) -> dict[str, Any]:
        sub_total = 0
        sub_self = 0
        sub_leaves: collections.Counter[str] = collections.Counter()
        sub_incl: collections.Counter[str] = collections.Counter()
        direct_children: collections.Counter[str] = collections.Counter()
        for stack, count in stacks:
            idxs = [i for i, p in enumerate(stack) if p == target_proc]
            if not idxs:
                continue
            first = idxs[0]
            sub_total += count
            if stack[-1] == target_proc:
                sub_self += count
            sub_leaves[stack[-1]] += count
            for proc in set(stack[first + 1 :]):
                sub_incl[proc] += count
            if first + 1 < len(stack):
                direct_children[stack[first + 1]] += count
        return {
            "proc": target_proc,
            "samples": sub_total,
            "pct_of_total": round(100.0 * sub_total / total_samples, 2) if total_samples else 0.0,
            "self_samples": sub_self,
            "self_pct_of_total": round(100.0 * sub_self / total_samples, 2) if total_samples else 0.0,
            "top_leaves": [
                {"proc": p, "samples": c, "pct_of_total": round(100.0 * c / total_samples, 2), "pct_of_sub": round(100.0 * c / sub_total, 2) if sub_total else 0.0}
                for p, c in sub_leaves.most_common(25)
            ],
            "top_inclusive_descendants": [
                {"proc": p, "samples": c, "pct_of_total": round(100.0 * c / total_samples, 2), "pct_of_sub": round(100.0 * c / sub_total, 2) if sub_total else 0.0}
                for p, c in sub_incl.most_common(25)
            ],
            "direct_children": [
                {"proc": p, "samples": c, "pct_of_total": round(100.0 * c / total_samples, 2), "pct_of_sub": round(100.0 * c / sub_total, 2) if sub_total else 0.0}
                for p, c in direct_children.most_common(20)
            ],
        }

    return {
        "html_file": str(html_path),
        "elapsed_s": round(elapsed_s, 3),
        "total_samples": total_samples,
        "sampling": {
            k: data.get(k)
            for k in ("missed", "dropped", "truncated", "frame_errors", "dropped_commands", "evicted_events")
        },
        "timings": data.get("timings", []),
        "top_self": [
            {"proc": p, "samples": c, "pct": round(100.0 * c / total_samples, 2) if total_samples else 0.0}
            for p, c in leaves.most_common(top_n)
        ],
        "top_inclusive": [
            {"proc": p, "samples": c, "pct": round(100.0 * c / total_samples, 2) if total_samples else 0.0}
            for p, c in inclusive.most_common(top_n)
        ],
        "changeturf_subtree": subtree_stats("/turf/ChangeTurf"),
        "place_biome_turf_subtree": subtree_stats("/datum/map_generator/planet_generator/proc/place_biome_turf"),
        "generate_terrain_subtree": subtree_stats("/datum/map_generator/planet_generator/generate_terrain"),
    }


def parse_profile_procs_stderr(stderr_path: Path, meta_path: Path) -> dict[str, Any]:
    """Parse RUSTYOND_PROFILE_PROCS blocks covering the terrain stage window."""
    meta = json.loads(meta_path.read_text(encoding="utf-8")) if meta_path.is_file() else {}
    lines = stderr_path.read_text(encoding="utf-8", errors="replace").splitlines()
    # Split stderr into dump blocks; each periodic dump starts with `[prof] --- last ... tick N ---`
    # and the final shutdown dump starts directly with `[proftotal] ...` after the last periodic block.
    blocks: list[dict[str, Any]] = []
    cur: dict[str, Any] | None = None
    hdr_re = re.compile(r"^\[prof\] --- last \d+ s, tick (\d+) ---$")
    tot_re = re.compile(r"^\[proftotal\] inclusive=(-?\d+)us self=(-?\d+)us opcode=(-?\d+)us root=(-?\d+)us$")
    row_re = re.compile(r"^\[(prof|proself|proaction)\]\s+(\d+)us\s+([0-9.]+)%\s+calls=(\d+)\s+(.+)$")

    for line in lines:
        m = hdr_re.match(line)
        if m:
            cur = {"tick": int(m.group(1)), "shutdown": False, "prof": [], "proself": [], "proaction": []}
            blocks.append(cur)
            continue
        m = tot_re.match(line)
        if m:
            if cur is None or "total_self_us" in cur:
                cur = {"tick": None, "shutdown": True, "prof": [], "proself": [], "proaction": []}
                blocks.append(cur)
            cur["total_incl_us"] = int(m.group(1))
            cur["total_self_us"] = int(m.group(2))
            cur["total_root_us"] = int(m.group(4))
            continue
        m = row_re.match(line)
        if m and cur is not None:
            cur[m.group(1)].append(
                {
                    "proc": m.group(5).strip(),
                    "us": int(m.group(2)),
                    "pct": float(m.group(3)),
                    "calls": int(m.group(4)),
                }
            )

    # Identify blocks whose ticks overlap the terrain stage:
    # Prefer exact world/Tick counter if recorded; fall back to wt / tick_lag.
    tick_lag = float(meta.get("tick_lag") or 0.5)
    if meta.get("terrain_start_tick"):
        start_tick = int(meta["terrain_start_tick"])
    else:
        start_tick = int(round(float(meta.get("terrain_start_wt", 0)) / tick_lag)) if meta else 0
    selected = [b for b in blocks if b["shutdown"] or (b["tick"] is not None and b["tick"] >= start_tick)]
    # Sum across selected blocks (shutdown block + any mid-terrain periodic dumps).
    incl_us: collections.Counter[str] = collections.Counter()
    incl_calls: collections.Counter[str] = collections.Counter()
    self_us: collections.Counter[str] = collections.Counter()
    self_calls: collections.Counter[str] = collections.Counter()
    total_self = sum(b.get("total_self_us", 0) for b in selected)
    total_incl = sum(b.get("total_incl_us", 0) for b in selected)
    for b in selected:
        for r in b["prof"]:
            incl_us[r["proc"]] += r["us"]
            incl_calls[r["proc"]] += r["calls"]
        for r in b["proself"]:
            self_us[r["proc"]] += r["us"]
            self_calls[r["proc"]] += r["calls"]

    return {
        "meta": meta,
        "blocks_total": len(blocks),
        "blocks_selected": len(selected),
        "selected_ticks": [b["tick"] if not b["shutdown"] else "shutdown" for b in selected],
        "total_self_ms": round(total_self / 1000.0, 2),
        "total_incl_ms": round(total_incl / 1000.0, 2),
        "top_self": [
            {
                "proc": p,
                "ms": round(us / 1000.0, 2),
                "pct": round(100.0 * us / total_self, 2) if total_self else 0.0,
                "calls": self_calls[p],
            }
            for p, us in self_us.most_common(25)
        ],
        "top_inclusive": [
            {
                "proc": p,
                "ms": round(us / 1000.0, 2),
                "pct": round(100.0 * us / total_incl, 2) if total_incl else 0.0,
                "calls": incl_calls[p],
            }
            for p, us in incl_us.most_common(25)
        ],
    }


def load_engine_mode_data(raw_root: Path, eng: str, mode: str, planets: list[str]) -> dict[str, Any] | None:
    """Load either monolithic `<eng>_<mode>` or merged per-planet `<eng>_<mode>_<planet>` runs."""
    mono = load_run_data(raw_root / f"{eng}_{mode}")
    if mono is not None:
        return {
            "processes": [mono],
            "meta": mono["meta"],
            "summary": mono["summary"],
            "builds": mono["builds"],
            "mem_events": mono["mem_events"],
            "mem_by_planet": {},
        }
    procs: list[dict[str, Any]] = []
    mem_by_planet: dict[str, list[dict[str, Any]]] = {}
    for p in planets:
        d = load_run_data(raw_root / f"{eng}_{mode}_{p}")
        if d is not None:
            procs.append(d)
            mem_by_planet[p] = d["mem_events"]
    if not procs:
        return None
    # Aggregate process-level init & microbench stats across all planet processes for this (eng, mode).
    all_builds = [b for d in procs for b in d["builds"]]
    all_mem = [e for d in procs for e in d["mem_events"]]
    wall_inits = [d["meta"]["post_init_wall_s"] for d in procs if d["meta"].get("post_init_wall_s") is not None]
    ss_totals = [d["summary"]["subsystem_init_total_ms"] for d in procs if d["summary"].get("subsystem_init_total_ms") is not None]
    ss_map: dict[str, list[float]] = collections.defaultdict(list)
    micro_map: dict[str, list[float]] = collections.defaultdict(list)
    for d in procs:
        for k, v in (d["summary"].get("subsystem_init_ms") or {}).items():
            if isinstance(v, (int, float)):
                ss_map[k].append(float(v))
        for k, v in (d["summary"].get("microbenchmarks") or {}).items():
            if isinstance(v, (int, float)):
                micro_map[k].append(float(v))
    merged_meta = {
        "run_id": f"{eng}_{mode}",
        "engine": eng,
        "mode": mode,
        "process_count": len(procs),
        "post_init_wall_s": round(statistics.mean(wall_inits), 3) if wall_inits else None,
        "post_init_wall_s_list": wall_inits,
        "peak_rss_bytes": max((d["meta"].get("peak_rss_bytes", 0) for d in procs), default=0),
        "peak_private_bytes": max((d["meta"].get("peak_private_bytes", 0) for d in procs), default=0),
        "all_done": all(d["meta"].get("done_seen") for d in procs),
    }
    idle_summaries = [d["summary"].get("idle_tick_summary") for d in procs if d["summary"].get("idle_tick_summary")]
    merged_idle = {}
    if idle_summaries:
        merged_idle = {
            "count": sum(x.get("count", 0) for x in idle_summaries),
            "mean_tu": round(statistics.mean(x.get("mean_tu", 0.0) for x in idle_summaries), 2),
            "max_tu": round(max(x.get("max_tu", 0.0) for x in idle_summaries), 2),
            "mean_wall_ms": round(statistics.mean(x.get("mean_wall_ms", 0.0) for x in idle_summaries), 2),
            "max_wall_ms": round(max(x.get("max_wall_ms", 0.0) for x in idle_summaries), 2),
        }
    merged_summary = {
        "subsystem_init_total_ms": round(statistics.mean(ss_totals), 2) if ss_totals else 0.0,
        "subsystem_init_ms": {k: round(statistics.mean(v), 2) for k, v in ss_map.items()},
        "init_runtimes": statistics.median([d["summary"].get("init_runtimes", 0) for d in procs]),
        "total_runtimes_end": max((d["summary"].get("total_runtimes_end", 0) for d in procs), default=0),
        "idle_tick_summary": merged_idle,
        "microbenchmarks": {k: round(statistics.mean(v), 2) for k, v in micro_map.items()},
    }
    return {
        "processes": procs,
        "meta": merged_meta,
        "summary": merged_summary,
        "builds": all_builds,
        "mem_events": all_mem,
        "mem_by_planet": mem_by_planet,
    }


def print_comparison_summary(out_dir: Path, engines: list[str], modes: list[str], planets: list[str]) -> dict[str, Any]:
    raw_root = out_dir / "raw"
    runs: dict[tuple[str, str], dict[str, Any]] = {}
    for eng in engines:
        for mode in modes:
            data = load_engine_mode_data(raw_root, eng, mode, planets)
            if data:
                runs[(eng, mode)] = data

    print("\n" + "=" * 92)
    print("PLANET-LOADING BASELINE BENCHMARK COMPARISON")
    print("=" * 92)

    # 1. World init & DM micro-timings
    print("\n--- World Init & DM Micro-Timings ---")
    for mode in modes:
        for eng in engines:
            r = runs.get((eng, mode))
            if not r:
                continue
            m = r["meta"]
            s = r["summary"]
            micro = s.get("microbenchmarks", {})
            nprocs = m.get("process_count", 1)
            print(
                f"  {eng:9s} {mode:11s} (procs={nprocs}) | wall_init={m.get('post_init_wall_s')}s "
                f"ss_sum={s.get('subsystem_init_total_ms', 0)/1000:.2f}s "
                f"init_rt={s.get('init_runtimes')} end_rt={s.get('total_runtimes_end')} "
                f"peak_rss={m.get('peak_rss_bytes', 0)/(1024**2):.0f}MiB"
            )
            if micro:
                n_ms = micro.get("dm_noise_bilinear_75k_ms", micro.get("dm_noise_bilinear_15k_ms"))
                p_ms = micro.get("dm_pickweight_50k_ms", micro.get("dm_pickweight_20k_ms"))
                print(
                    f"      micro: noise={n_ms}ms pick={p_ms}ms "
                    f"range7={micro.get('dm_range7_500turfs_ms')}ms(seen={micro.get('dm_range7_seen_objs')}) "
                    f"assoc10k={micro.get('dm_assoc_churn_10k_ms')}ms"
                )

    # 2. Per-planet stage means
    agg: dict[str, Any] = {"runs": {}, "turf_diffs": []}
    for mode in modes:
        print(f"\n--- Mode: {mode} (mean ms across non-warmup reps) ---")
        header = f"{'engine':9s} {'planet':9s} {'n':>2s} | {'pre':>6s} {'terr':>7s} {'ruin':>6s} {'rpost':>6s} {'riv':>6s} {'pop':>6s} {'build':>7s} {'settl':>6s} {'load':>7s} {'unld':>7s} | {'ct':>6s} {'raw':>6s} {'atoms':>6s}"
        print(header)
        print("-" * len(header))
        for p in planets:
            for eng in engines:
                r = runs.get((eng, mode))
                if not r:
                    continue
                recs = [b for b in r["builds"] if not b.get("warmup") and b.get("planet") == p]
                if not recs:
                    continue
                def mean_stage(name: str) -> float:
                    vals = [extract_stage_map(b.get("build_stages", [])).get(name, {}).get("dur_ms", 0.0) for b in recs]
                    return statistics.mean(vals) if vals else 0.0

                pre = mean_stage("pre_terrain")
                terr = mean_stage("terrain")
                ruin = mean_stage("ruins")
                rpost = mean_stage("ruin_post")
                riv = mean_stage("rivers")
                pop = mean_stage("populate")
                bld = mean_stage("planet-build")
                settl = statistics.mean([b.get("lighting_settle_ms", 0.0) for b in recs])
                load = statistics.mean([b.get("total_load_ms", 0.0) for b in recs])
                unld = statistics.mean([b.get("total_teardown_ms", 0.0) for b in recs])
                ct = statistics.mean([b.get("build_changeturfs", 0) for b in recs])
                raw = statistics.mean([b.get("build_raw_swaps", 0) for b in recs])
                atoms = statistics.mean([b.get("build_atoms_created", 0) for b in recs])
                print(
                    f"{eng:9s} {p:9s} {len(recs):2d} | {pre:6.0f} {terr:7.0f} {ruin:6.0f} {rpost:6.0f} "
                    f"{riv:6.0f} {pop:6.0f} {bld:7.0f} {settl:6.0f} {load:7.0f} {unld:7.0f} | "
                    f"{ct:6.0f} {raw:6.0f} {atoms:6.0f}"
                )

    # 3. Throttled tick impact
    if "throttled" in modes:
        print("\n--- Throttled Mode Tick Usage & Worst Tick ---")
        for p in planets:
            for eng in engines:
                r = runs.get((eng, "throttled"))
                if not r:
                    continue
                recs = [b for b in r["builds"] if not b.get("warmup") and b.get("planet") == p]
                if not recs:
                    continue
                all_tu = [t["tu"] for b in recs for t in b.get("build_ticks", [])]
                all_wall = [t["wall_ms"] for b in recs for t in b.get("build_ticks", [])]
                all_bshare = [
                    (t["build_ms"] / (b["build_tick_summary"].get("tick_lag_ms", 50.0) or 50.0)) * 100.0
                    for b in recs
                    for t in b.get("build_ticks", [])
                    if t.get("yields", 0) > 0 or t.get("build_ms", 0) > 0
                ]
                worst_tu = max(all_tu) if all_tu else 0.0
                worst_wall = max(all_wall) if all_wall else 0.0
                overruns = sum(1 for tu in all_tu if tu > 100.0)
                print(
                    f"  {eng:9s} {p:9s} | ticks={len(all_tu):4d} tu_mean={statistics.mean(all_tu) if all_tu else 0:5.1f}% "
                    f"tu_p95={pct(all_tu, 95):5.1f}% worst_tu={worst_tu:6.1f}% worst_wall={worst_wall:6.1f}ms "
                    f"overruns(>100%)={overruns:3d} | build_slice_mean={statistics.mean(all_bshare) if all_bshare else 0:5.1f}% "
                    f"build_slice_max={max(all_bshare) if all_bshare else 0:5.1f}%"
                )

    # 4. Seed parity & turf-type count comparison (dd vs rustdream)
    if "dd" in engines and "rustdream" in engines:
        print("\n--- Turf-Type Count Comparison (dd vs rustdream, same seed) ---")
        for mode in modes:
            rd_dd = runs.get(("dd", mode))
            rd_rs = runs.get(("rustdream", mode))
            if not rd_dd or not rd_rs:
                continue
            by_key_dd = {(b["planet"], b["rep"]): b for b in rd_dd["builds"] if not b.get("warmup")}
            by_key_rs = {(b["planet"], b["rep"]): b for b in rd_rs["builds"] if not b.get("warmup")}
            for key in sorted(set(by_key_dd) & set(by_key_rs)):
                bd, br = by_key_dd[key], by_key_rs[key]
                td = bd.get("footprint", {}).get("turf_types", {})
                tr = br.get("footprint", {}).get("turf_types", {})
                all_t = set(td) | set(tr)
                l1 = sum(abs(td.get(k, 0) - tr.get(k, 0)) for k in all_t)
                tot = max(bd.get("footprint", {}).get("tile_count", 1), 1)
                seeds_match = (
                    bd.get("height_seed") == br.get("height_seed")
                    and bd.get("humidity_seed") == br.get("humidity_seed")
                    and bd.get("heat_seed") == br.get("heat_seed")
                )
                diff_rec = {
                    "mode": mode,
                    "planet": key[0],
                    "rep": key[1],
                    "seed": bd.get("seed"),
                    "seeds_match": seeds_match,
                    "dd_seeds": [bd.get("height_seed"), bd.get("humidity_seed"), bd.get("heat_seed")],
                    "rs_seeds": [br.get("height_seed"), br.get("humidity_seed"), br.get("heat_seed")],
                    "l1_turf_diff": l1,
                    "overlap_pct": round(100.0 * (1.0 - (l1 / 2.0) / tot), 2),
                }
                agg["turf_diffs"].append(diff_rec)
                print(
                    f"  {mode:11s} {key[0]:9s} rep={key[1]} | noise_seeds_match={str(seeds_match):5s} "
                    f"dd={diff_rec['dd_seeds']} rs={diff_rec['rs_seeds']} | turf_overlap={diff_rec['overlap_pct']:6.2f}% (L1={l1})"
                )

    # Save machine-readable aggregate JSON.
    (out_dir / "raw" / "aggregate_summary.json").write_text(json.dumps(agg, indent=2), encoding="utf-8")
    return agg


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT_DIR)
    ap.add_argument("--engines", default=",".join(DEFAULT_ENGINES))
    ap.add_argument("--modes", default=",".join(DEFAULT_MODES))
    ap.add_argument("--planets", default=",".join(DEFAULT_PLANETS))
    ap.add_argument("--reps", type=int, default=3)
    ap.add_argument("--no-warmup", action="store_true")
    ap.add_argument("--single-process", action="store_true", help="Run all planets in one process per (engine, mode) instead of one fresh process per planet type.")
    ap.add_argument("--skip-existing", action="store_true", help="Skip runs that already finished cleanly (done_seen=True in runner_meta.json).")
    ap.add_argument("--zone-band", type=int, default=2)
    ap.add_argument("--base-seed", type=int, default=42000)
    ap.add_argument("--port-base", type=int, default=26410)
    ap.add_argument("--port-max", type=int, default=0, help="Inclusive upper bound for port rotation (default: port-base + 39).")
    ap.add_argument("--owner", default="bench")
    ap.add_argument("--max-rss-mib", type=int, default=6144)
    ap.add_argument("--run-timeout-sec", type=int, default=1800)
    ap.add_argument("--byond-bin", type=Path, default=DEFAULT_BYOND_BIN)
    ap.add_argument("--rustdream-bin", type=Path, default=DEFAULT_RUSTDREAM_BIN)
    ap.add_argument("--heavy-script", type=Path, default=DEFAULT_HEAVY_SCRIPT)
    ap.add_argument("--skip-compile", action="store_true")
    ap.add_argument("--shared-unload", action="store_true",
                    help="Run one RustDream round with normal and failed shared-slot teardown.")
    ap.add_argument("--background-load-ms", type=int, help="Load and unload one cold lava planet with this many ms of ordinary MC work offered per tick.")
    ap.add_argument("--no-profile", action="store_true")
    ap.add_argument("--only-profile", action="store_true")
    ap.add_argument("--only-summarize", action="store_true")
    ap.add_argument("--profile-planet", default="lava")
    ap.add_argument("--_exec-single", type=Path, default=None, help=argparse.SUPPRESS)
    ap.add_argument("--unit-tests", type=Path, metavar="SPEC", help="Run one focused CIBUILDING world inside a world slot.")
    ap.add_argument("--no-strict", action="store_true",
                    help="Run RustDream worlds without RUSTYOND_STRICT_GAME=1 (strict is the default; see strict.py).")
    args = ap.parse_args()

    if args.unit_tests is not None:
        spec = json.loads(args.unit_tests.read_text(encoding="utf-8"))
        from unit_tests import run
        return run(spec, GAME_ROOT, query_process_memory, terminate_pid)

    if args._exec_single is not None:
        return exec_single_run(args._exec_single)

    engines = [e.strip() for e in args.engines.split(",") if e.strip()]
    modes = [m.strip() for m in args.modes.split(",") if m.strip()]
    planets = [p.strip() for p in args.planets.split(",") if p.strip()]

    out_dir: Path = args.out.resolve()
    raw_root = out_dir / "raw"
    raw_root.mkdir(parents=True, exist_ok=True)

    if args.only_summarize:
        print_comparison_summary(out_dir, engines, modes, planets)
        return 0

    dmb_path = GAME_ROOT / f"{SCRATCH_STEM}.dmb"
    if not args.skip_compile:
        dmb_path = compile_bench_dmb(args.byond_bin, args.heavy_script, args.owner, raw_root)
    elif not dmb_path.is_file():
        raise FileNotFoundError(f"--skip-compile passed but {dmb_path} does not exist")

    port_cursor = args.port_base
    port_max = args.port_max if args.port_max > 0 else min(args.port_base + 39, 65535)
    if not (1024 <= port_cursor <= 65535) or not (port_cursor <= port_max <= 65535):
        raise ValueError(f"invalid port range {port_cursor}-{port_max}")

    overall_rc = 0

    def launch_via_heavy(
        run_id: str,
        engine: str,
        job_config: dict[str, Any],
        extra_env: dict[str, str] | None = None,
        timeout_sec: int | None = None,
    ) -> int:
        nonlocal port_cursor
        port = port_cursor
        port_cursor += 1
        if port > port_max:
            port_cursor = args.port_base
            port = port_cursor
            port_cursor += 1

        dest_raw_dir = raw_root / run_id
        dest_raw_dir.mkdir(parents=True, exist_ok=True)
        if args.skip_existing:
            meta_file = dest_raw_dir / "runner_meta.json"
            if meta_file.is_file():
                try:
                    prev = json.loads(meta_file.read_text(encoding="utf-8"))
                    if prev.get("done_seen") and prev.get("abort_reason") is None:
                        print(f"[bench] skipping completed run {run_id}", flush=True)
                        return 0
                except ValueError:
                    pass
        spec = {
            "run_id": run_id,
            "engine": engine,
            "port": port,
            "dmb_path": str(dmb_path),
            "byond_bin": str(args.byond_bin),
            "rustdream_bin": str(args.rustdream_bin),
            "run_out_rel": job_config["out_dir"],
            "dest_raw_dir": str(dest_raw_dir),
            "max_rss_mib": args.max_rss_mib,
            "timeout_sec": timeout_sec or args.run_timeout_sec,
            "job_config": job_config,
            "extra_env": {**(extra_env or {}), **({"RUSTYOND_STRICT_GAME": "0"} if args.no_strict else {})},
        }
        spec_path = dest_raw_dir / "run_spec.json"
        spec_path.write_text(json.dumps(spec, indent=2), encoding="utf-8")
        return run_via_heavy(
            args.heavy_script,
            "world",
            args.owner,
            [sys.executable, str(Path(__file__).resolve()), "--_exec-single", str(spec_path)],
            GAME_ROOT,
        )

    if modes == ["busy_round"]:
        run_id = "rustdream_busy_round"
        rel = f"data/rustdream_bench_out/{run_id}"
        cfg = dict(run_id=run_id, mode="busy_round", out_dir=rel, base_seed=args.base_seed,
                   zone_band=args.zone_band, mem_req_path=f"{rel}/req.txt", mem_ack_path=f"{rel}/ack.txt")
        rc = launch_via_heavy(run_id, "rustdream", cfg, {
            "RUSTYOND_BRIDGE": "1", "RUSTYOND_TILES": "all", "RUSTYOND_RENDERER_OWNED_HOLDERS": "1",
            "RUSTYOND_SERVE_TIMING": "1", "RUSTYOND_TRACE_DISPATCH": "1",
        })
        if rc:
            return rc
        summary = json.loads((raw_root / run_id / "summary.json").read_text(encoding="utf-8"))
        if summary.get("error"):
            print(summary["error"], flush=True)
            return 1
        return 0

    if args.background_load_ms is not None:
        if args.background_load_ms <= 0:
            ap.error("--background-load-ms must be positive")
        run_id = f"rustdream_busy_lava_{args.background_load_ms}ms"
        config = {"run_id": run_id, "out_dir": f"data/rustdream_bench_out/{run_id}", "mode": "throttled",
                  "planets": ["lava"], "reps": 1, "warmup": False, "prewarm": False, "run_microbench": False,
                  "zone_band": args.zone_band, "base_seed": args.base_seed, "background_load_ms": args.background_load_ms}
        config["mem_req_path"] = config["out_dir"] + "/req.txt"
        config["mem_ack_path"] = config["out_dir"] + "/ack.txt"
        rc = launch_via_heavy(run_id, "rustdream", config, {"RUSTYOND_BRIDGE": "1", "RUSTYOND_TILES": "all"})
        if rc:
            return rc
        build = json.loads((raw_root / run_id / "builds.ndjson").read_text(encoding="utf-8"))
        return 0 if build["loaded_ok"] and build["plan_built"] and build["unload_ok"] and not (build["build_runtimes"] or build["teardown_runtimes"]) else 1

    if args.shared_unload:
        run_id = "rustdream_shared_unload"
        out_rel = f"data/rustdream_bench_out/{run_id}"
        config = {
            "run_id": run_id, "mode": "shared_unload", "out_dir": out_rel,
            "base_seed": args.base_seed, "zone_band": args.zone_band,
            "mem_req_path": f"{out_rel}/mem_req.txt", "mem_ack_path": f"{out_rel}/mem_ack.txt",
        }
        rc = launch_via_heavy(run_id, "rustdream", config, {"RUSTYOND_BRIDGE": "1", "RUSTYOND_TILES": "all"})
        if rc:
            return rc
        summary = json.loads((raw_root / run_id / "summary.json").read_text(encoding="utf-8"))
        print(f"[bench] shared unload errors: {summary['errors']}", flush=True)
        return 0 if summary["passed"] else 1

    if not args.only_profile:
        for mode in modes:
            for engine in engines:
                if args.single_process:
                    run_id = f"{engine}_{mode}"
                    out_rel = f"data/rustdream_bench_out/{run_id}"
                    job_cfg = {
                        "run_id": run_id,
                        "mode": mode,
                        "planets": planets,
                        "reps": args.reps,
                        "warmup": not args.no_warmup,
                        "zone_band": args.zone_band,
                        "base_seed": args.base_seed,
                        "out_dir": out_rel,
                        "mem_req_path": f"{out_rel}/mem_req.txt",
                        "mem_ack_path": f"{out_rel}/mem_ack.txt",
                        "profile_capture_flag": "",
                        "profile_terrain_target": "",
                        "profile_procs_mode": False,
                        "run_microbench": True,
                    }
                    rc = launch_via_heavy(run_id, engine, job_cfg)
                    if rc != 0:
                        overall_rc = 1
                else:
                    # Per-planet-type fresh process (default): keeps RustDream RSS safely below
                    # the 6144 MiB cap (since refcount collapse is off by default and each build +
                    # teardown retains ~250-900 MiB) and gives identical cold-z (rep 1) + recycled-z
                    # (reps 2..N) conditions on both engines.
                    for p_ord, planet in enumerate(planets, start=1):
                        run_id = f"{engine}_{mode}_{planet}"
                        out_rel = f"data/rustdream_bench_out/{run_id}"
                        job_cfg = {
                            "run_id": run_id,
                            "mode": mode,
                            "planets": [planet],
                            "reps": args.reps,
                            "warmup": False,
                            "zone_band": args.zone_band,
                            "base_seed": args.base_seed + p_ord * 1000,
                            "out_dir": out_rel,
                            "mem_req_path": f"{out_rel}/mem_req.txt",
                            "mem_ack_path": f"{out_rel}/mem_ack.txt",
                            "profile_capture_flag": "",
                            "profile_terrain_target": "",
                            "profile_procs_mode": False,
                            "run_microbench": True,
                        }
                        rc = launch_via_heavy(run_id, engine, job_cfg)
                        if rc != 0:
                            overall_rc = 1

    if not args.no_profile and "rustdream" in engines:
        # 1. Sampled full-stack capture strictly bracketed around ONE terrain stage.
        cap_id = f"rustdream_profile_capture_{args.profile_planet}"
        cap_out_rel = f"data/rustdream_bench_out/{cap_id}"
        cap_flag_rel = f"{cap_out_rel}/terrain.flag"
        cap_flag_abs = str((GAME_ROOT / cap_flag_rel).resolve())
        (raw_root / cap_id).mkdir(parents=True, exist_ok=True)
        cap_cfg = {
            "run_id": cap_id,
            "mode": "unthrottled",
            "planets": [args.profile_planet],
            "reps": 1,
            "warmup": True,
            "zone_band": args.zone_band,
            "base_seed": args.base_seed,
            "out_dir": cap_out_rel,
            "mem_req_path": f"{cap_out_rel}/mem_req.txt",
            "mem_ack_path": f"{cap_out_rel}/mem_ack.txt",
            "profile_capture_flag": cap_flag_rel,
            "profile_terrain_target": args.profile_planet,
            "profile_procs_mode": False,
            "run_microbench": False,
        }
        rc_cap = launch_via_heavy(
            cap_id,
            "rustdream",
            cap_cfg,
            extra_env={"RUSTYOND_CAPTURE_FLAG": cap_flag_abs},
            timeout_sec=600,
        )
        if rc_cap != 0:
            overall_rc = 1
        else:
            htmls = sorted((raw_root / cap_id).glob("terrain.*.html"))
            if htmls:
                analysis = analyze_capture_html(htmls[-1], top_n=30)
                (raw_root / cap_id / "capture_analysis.json").write_text(
                    json.dumps(analysis, indent=2), encoding="utf-8"
                )
                print(
                    f"[bench] terrain sampled profile: samples={analysis['total_samples']} "
                    f"elapsed={analysis['elapsed_s']}s "
                    f"ChangeTurf={analysis['changeturf_subtree']['pct_of_total']}% "
                    f"place_biome_turf={analysis['place_biome_turf_subtree']['pct_of_total']}%",
                    flush=True,
                )

        # 2. Exact per-proc microsecond & call-count profile (RUSTYOND_PROFILE_PROCS).
        pp_id = f"rustdream_profile_procs_{args.profile_planet}"
        pp_out_rel = f"data/rustdream_bench_out/{pp_id}"
        pp_cfg = {
            "run_id": pp_id,
            "mode": "unthrottled",
            "planets": [args.profile_planet],
            "reps": 1,
            "warmup": True,
            "zone_band": args.zone_band,
            "base_seed": args.base_seed,
            "out_dir": pp_out_rel,
            "mem_req_path": f"{pp_out_rel}/mem_req.txt",
            "mem_ack_path": f"{pp_out_rel}/mem_ack.txt",
            "profile_capture_flag": "",
            "profile_terrain_target": args.profile_planet,
            "profile_procs_mode": True,
            "profile_procs_pre_sleep_ds": 120,
            "run_microbench": False,
        }
        rc_pp = launch_via_heavy(
            pp_id,
            "rustdream",
            pp_cfg,
            extra_env={"RUSTYOND_PROFILE_PROCS": "1", "RUSTYOND_PROFILE_EVERY": "10"},
            timeout_sec=900,
        )
        if rc_pp != 0:
            overall_rc = 1
        else:
            pp_analysis = parse_profile_procs_stderr(
                raw_root / pp_id / "stderr.log",
                raw_root / pp_id / "profile_procs_meta.json",
            )
            (raw_root / pp_id / "profile_procs_analysis.json").write_text(
                json.dumps(pp_analysis, indent=2), encoding="utf-8"
            )
            print(
                f"[bench] terrain RUSTYOND_PROFILE_PROCS: blocks={pp_analysis['blocks_selected']}/{pp_analysis['blocks_total']} "
                f"self_total={pp_analysis['total_self_ms']}ms",
                flush=True,
            )

    if not args.only_profile:
        print_comparison_summary(out_dir, engines, modes, planets)
        try:
            from render_report import render_tables
            tables_md = render_tables(out_dir, engines, modes, planets, args.profile_planet)
            (out_dir / "raw" / "tables.md").write_text(tables_md, encoding="utf-8")
            print(f"[bench] wrote detailed tables to {out_dir / 'raw' / 'tables.md'}", flush=True)
        except Exception as exc:
            print(f"[bench] warning: could not render tables.md: {exc}", flush=True)

    return overall_rc


if __name__ == "__main__":
    sys.exit(main())
