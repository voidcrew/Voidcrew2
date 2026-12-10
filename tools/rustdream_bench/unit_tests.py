"""Run one focused CIBUILDING world inside the caller's local or host world slot."""
import json
import os
import re
import shutil
import subprocess
import tempfile
import time
from pathlib import Path
from urllib.parse import urlencode


def run(spec, game, memory, terminate):
    config = spec["job_config"]
    focus = config["test_only"]
    if not isinstance(focus, list) or not focus or not all(
        re.fullmatch(r"/datum/unit_test/(?:\w+/)*\w+", path) for path in focus
    ):
        raise ValueError("test_only requires a nonempty list of unit test paths")
    skip = config.get("test_skip", [])
    if not isinstance(skip, list) or not all(re.fullmatch(r"/datum/unit_test/(?:\w+/)*\w+", p) for p in skip):
        raise ValueError("test_skip must be a list of unit test paths")
    out = Path(spec["dest_raw_dir"])
    out.mkdir(parents=True, exist_ok=True)
    result = game / "data/unit_tests.json"
    before = result.stat().st_mtime_ns if result.exists() else None
    log_root = game / "data/logs"
    log_names = ("runtime.log", "worldgen.log", "mapping.log")
    previous = {p: p.stat().st_size for name in log_names for p in log_root.rglob(name)}
    timeout = int(spec["timeout_sec"])
    limit = min(int(spec["max_rss_mib"]), int(config.get("max_rss_mib", 8192)), 8192)
    stock = config.get("stock_unit_tests", False)
    if stock:
        limit = min(limit, 3500)
    started = time.monotonic()
    boot = completed = None
    peak = 0
    reason = None
    results = None
    next_heartbeat = 0
    with tempfile.TemporaryDirectory(prefix="unit_config_", dir=game) as cfg:
        # Keep the checkout's map and gameplay configuration. Disable external services.
        config_dir = Path(cfg)
        shutil.copytree(game / "config", config_dir, dirs_exist_ok=True)
        settings = config_dir / "config.txt"
        settings.write_bytes(re.sub(rb"(?mi)^(HUB|TTS_HTTP_URL|TTS_HTTP_TOKEN|TOAST_NOTIFICATION_ON_INIT)(?=\s|$)",
                                    rb"#\1", settings.read_bytes()))
        if config.get("native_lighting"):
            settings.write_bytes(settings.read_bytes() + b"\nRUSTDREAM_NATIVE_LIGHTING 1\nRUSTDREAM_CHECKED_UNLOAD\n")
        log_dir = config_dir.name
        params = urlencode({"test_only": ",".join(focus), "test_skip": ",".join(skip),
                            "log-directory": log_dir, "config-directory": log_dir})
        if stock:
            cmd = [str(Path(spec["byond_bin"]) / "dd.exe"), str(spec["dmb_path"]),
                   "-ip", "127.0.0.1", "-port", str(spec["port"]), "-ports", str(spec["port"]),
                   "-close", "-invisible", "-nowebclient", "-trusted", "-params", params]
            env = {**os.environ, **spec.get("extra_env", {})}
            env.pop("RUSTYOND_BRIDGE", None)
        else:
            cmd = [str(spec["rustdream_bin"]), str(spec["dmb_path"]), "--auto", "--quiet", "--listen",
                   f"127.0.0.1:{spec['port']}", "-trusted", "-params", params,
                   "--boot-max-rss-mib", str(limit), "--boot-wall-limit", str(timeout)]
            from strict import apply_strict_default
            env = apply_strict_default({**os.environ, **spec.get("extra_env", {}), "RUSTYOND_BRIDGE": "1"}, config)
            print(f"unit tests: RUSTYOND_STRICT_GAME={env['RUSTYOND_STRICT_GAME']}", flush=True)
        print(f"unit test server: {cmd[0]}, loopback port {spec['port']}", flush=True)
        with ((out / "stdout.log").open("wb") as stdout, (out / "stderr.log").open("wb") as stderr,
              (out / "stdout.log").open("rb") as reader):
            proc = subprocess.Popen(cmd, cwd=game, stdin=subprocess.DEVNULL, stdout=stdout, stderr=stderr,
                                    creationflags=subprocess.CREATE_NO_WINDOW, env=env)
            tail = b""
            try:
                while True:
                    elapsed = time.monotonic() - started
                    counters = memory(proc.pid)
                    if counters:
                        peak = max(peak, counters["peak_rss_bytes"])
                    chunk = tail + reader.read()
                    if boot is None and b"Initializations complete within" in chunk:
                        boot = round(elapsed, 2)
                    tail = chunk[-64:]
                    if results is None and result.exists() and result.stat().st_mtime_ns != before:
                        try:
                            results = json.loads(result.read_bytes())
                            completed = round(elapsed, 2)
                        except (OSError, ValueError):
                            pass  # DM can still be writing the file.
                    if elapsed >= next_heartbeat:
                        print(f"unit tests +{elapsed:.0f}s, peak {peak / 1024**2:.0f} MiB", flush=True)
                        next_heartbeat += 30
                    if proc.poll() is not None or (completed is not None and elapsed >= completed + 10):
                        break
                    if elapsed >= timeout or peak > limit * 1024**2:
                        reason = "wall limit" if elapsed >= timeout else "RSS limit"
                        break
                    time.sleep(0.25)
            finally:
                terminate(proc)
    # A crash before the end can still leave individual verdicts in runtime.log.
    # Also collect logs from engines that ignored the log-directory option.
    for name in log_names:
        logs = []
        for path in sorted(log_root.rglob(name)):
            offset = previous.get(path, 0)
            if path.stat().st_size == offset:
                continue
            if path.stat().st_size < offset:
                offset = 0
            with path.open("rb") as stream:
                stream.seek(offset)
                logs.append(stream.read())
        (out / f"unit_{name}").write_bytes(b"\n".join(logs))
    if results is not None:
        shutil.copy2(result, out / "unit_tests.json")
    if not isinstance(results, dict) or not results:
        reason = reason or "missing or empty result object"
    elif any(not any(name == p or name.startswith(p + "/") for p in focus) for name in results):
        reason = "result outside requested focus"
    elif any(name == p or name.startswith(p + "/") for name in results for p in skip):
        reason = "excluded test appeared in results"
    elif any(not any(name == p or name.startswith(p + "/") for name in results) for p in focus):
        reason = "requested focus missing from results"
    elif failures := [name for name, row in results.items() if row.get("status") == 1]:
        reason = "failed tests: " + ", ".join(failures)
    summary = dict(focus=focus, skip=skip, server="dd" if stock else "rustdream", strict=env.get("RUSTYOND_STRICT_GAME"), boot_s=boot, result_s=completed, wall_s=round(time.monotonic()-started, 2),
                   peak_rss_mib=round(peak / 1024**2, 1), pid=proc.pid, exit_code=proc.returncode,
                   reason=reason, rows=len(results) if isinstance(results, dict) else 0)
    (out / "unit_summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
    print(json.dumps(summary), flush=True)
    return int(reason is not None)
