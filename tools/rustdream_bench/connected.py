"""Drive the connected-round and target-goal fixtures using the engine's loopback load client."""
import ctypes
import json
import subprocess
import time
from contextlib import ExitStack


class _FILETIME(ctypes.Structure):
    _fields_ = [("dwLowDateTime", ctypes.c_uint32), ("dwHighDateTime", ctypes.c_uint32)]


class _MEM_COUNTERS(ctypes.Structure):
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


def _query_client_proc(pid):
    k32 = ctypes.windll.kernel32
    handle = k32.OpenProcess(0x1010, False, int(pid))
    if not handle:
        handle = k32.OpenProcess(0x1000, False, int(pid))
    if not handle:
        return None
    try:
        ct, et, kt, ut = _FILETIME(), _FILETIME(), _FILETIME(), _FILETIME()
        cpu_s = None
        if k32.GetProcessTimes(handle, ctypes.byref(ct), ctypes.byref(et), ctypes.byref(kt), ctypes.byref(ut)):
            k100 = (kt.dwHighDateTime << 32) | kt.dwLowDateTime
            u100 = (ut.dwHighDateTime << 32) | ut.dwLowDateTime
            cpu_s = (k100 + u100) / 1e7
        mc = _MEM_COUNTERS()
        mc.cb = ctypes.sizeof(mc)
        rss = None
        if k32.K32GetProcessMemoryInfo(handle, ctypes.byref(mc), mc.cb):
            rss = int(mc.PeakWorkingSetSize or mc.WorkingSetSize)
        return {"cpu_s": cpu_s, "peak_rss_bytes": rss}
    finally:
        k32.CloseHandle(handle)


class ConnectedRound:
    def __init__(self, config, run, dest, engine, port):
        self.run = run
        self.dest = dest
        self.engine = engine
        self.port = port
        is_target = config.get("mode") == "target_goal"
        self.players = config.get("load_players", 60 if is_target else 0)
        self.seconds = config.get("load_seconds", 2400 if is_target else 180)
        self.walk_log = bool(config.get("walk_log", is_target))
        self.walk_idle_s = float(config.get("walk_idle_s", 0.8 if is_target else 0.6))
        self.walk_stagger_explicit = "walk_stagger" in config
        self.walk_stagger = bool(config.get("walk_stagger", is_target))
        self.walk_stagger_ms_used = 0
        self.trace_walks = bool(config.get("response_planets") or config.get("response_concurrent") or self.walk_log)
        if type(self.players) is not int or not 0 <= self.players <= 200:
            raise ValueError("load_players must be an integer from 0 to 200")
        if type(self.seconds) is not int or not 1 <= self.seconds <= 10800:
            raise ValueError("load_seconds must be an integer from 1 to 10800")
        self.ramp = config.get("load_ramp", max(1, self.players // 2))
        if type(self.ramp) is not int or not max(1, (self.players + 1) // 3) <= self.ramp <= 240:
            raise ValueError("load_ramp must allow at most three joins per second and be at most 240 seconds")
        self.censuses = set(config.get("census_flights", []))
        # Optional: the load client's own script instead of the walking square, and its
        # per-visit frame record and wire pictures for the first player (reconnect checks).
        self.script = config.get("load_script")
        if isinstance(self.script, str):  # one text block (the landing course) or a list of lines
            self.script = self.script.splitlines()
        if self.script is not None and not (isinstance(self.script, list) and 0 < len(self.script) <= 6000
                                            and all(isinstance(line, str) and line.isprintable() for line in self.script)):
            raise ValueError("load_script must be a list of 1 to 6000 one-line strings")
        self.sequence = bool(config.get("load_sequence"))
        self.wire = bool(config.get("load_wire"))
        self.picture = bool(config.get("load_picture"))
        if self.picture and self.players != 1:
            raise ValueError("load_picture needs load_players 1")
        # Optional, for load client builds that have the flags: every received body in the frame
        # record, and the answers a page's own script would send (tgui "ready", asset arrival).
        self.bodies = bool(config.get("load_bodies"))
        self.page_scripts = bool(config.get("load_page_scripts"))
        if self.bodies and not self.sequence:
            raise ValueError("load_bodies needs load_sequence")
        # Optional: another engine build in the engine's folder drives the players,
        # per-second message timelines, and one rejoin of every player.
        client = config.get("load_client")
        if client is not None and (type(client) is not str or "/" in client or "\\" in client
                                   or not client.endswith(".exe")):
            raise ValueError("load_client must be an exe name in the engine folder")
        self.client_exe = engine.with_name(client) if client else engine
        self.timeline = bool(config.get("load_timeline", False))
        self.rejoin_after = config.get("load_rejoin_after")
        if self.rejoin_after is not None and (type(self.rejoin_after) is not int
                                              or not 10 <= self.rejoin_after <= self.seconds):
            raise ValueError("load_rejoin_after must be an integer from 10 to load_seconds")
        self.external_client = bool(config.get("external_client"))
        self.rejoined = False
        self.first_started = None
        self.request = dest / "store-request.json"
        self.stop = dest / "client.stop"
        self.count = 0
        self.reader = None
        self.client = None
        self.finished = False
        self.client_cpu_s = 0.0
        self.client_peak_rss_bytes = 0
        self.client_wall_s = 0.0
        self.client_exit_code = None
        self.files = ExitStack()

    def __enter__(self):
        self.events = self.files.enter_context((self.dest / "flight-marks.ndjson").open("w", encoding="utf-8"))
        return self

    def sample_client(self):
        if self.client is None:
            return
        info = _query_client_proc(self.client.pid)
        if info:
            if info["cpu_s"] is not None:
                self.client_cpu_s = max(self.client_cpu_s, info["cpu_s"])
            if info["peak_rss_bytes"] is not None:
                self.client_peak_rss_bytes = max(self.client_peak_rss_bytes, info["peak_rss_bytes"])
        if self.first_started is not None:
            self.client_wall_s = max(self.client_wall_s, time.monotonic() - self.first_started)
        if self.client.poll() is not None:
            self.client_exit_code = self.client.returncode

    def client_stats(self):
        pct = round(100.0 * self.client_cpu_s / self.client_wall_s, 2) if self.client_wall_s > 0 else 0.0
        return {
            "cpu_s": round(self.client_cpu_s, 3),
            "wall_s": round(self.client_wall_s, 3),
            "cpu_pct_1core": pct,
            "peak_rss_mib": round(self.client_peak_rss_bytes / (1024 * 1024), 2),
            "exit_code": self.client_exit_code,
            "walk_stagger_ms": self.walk_stagger_ms_used,
        }

    def __exit__(self, *exc):
        try:
            if self.client is not None:
                self.sample_client()
                self.stop.touch()
                try:
                    self.client.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    self.client.kill()
                    self.client.wait()
                self.sample_client()
        finally:
            self.files.close()

    def start_client(self, suffix, stop):
        walk = self.dest / "walk.txt"
        if self.script is None:
            command = "timed-walk" if self.trace_walks else "walk"
            prefix = f"wait-file {self.run / 'load_started.txt'}\n" if self.walk_log else ""
            walk.write_text(prefix + "".join(f"{command} {d}\nidle {self.walk_idle_s:g}\n" for d in ("east", "north", "west", "south")), encoding="utf-8")
        else:
            walk.write_text("".join(line + "\n" for line in self.script), encoding="utf-8")
        records = []
        if self.walk_log:
            records += ["--walk-log", str(self.dest / f"walk_log{suffix}.ndjson")]
        if self.wire:
            records += ["--wire", str(self.dest / f"wire{suffix}.ndjson")]
        if self.sequence:
            records += ["--sequence", str(self.dest / f"client{suffix}-sequence.jsonl")]
        if self.picture:
            records += ["--picture", str(self.dest / f"client{suffix}-pictures.ndjson")]
        if self.script is None and self.walk_stagger and self.players > 1:
            stagger_ms = int(round((self.walk_idle_s + 0.2) * 1000))
            if stagger_ms > 0:
                probe = subprocess.run(
                    [str(self.client_exe), "load-client", "--help"],
                    stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=5,
                    creationflags=subprocess.CREATE_NO_WINDOW,
                )
                if "--walk-stagger-ms" in (probe.stdout or ""):
                    records += ["--walk-stagger-ms", str(stagger_ms)]
                    self.walk_stagger_ms_used = stagger_ms
                elif self.walk_stagger_explicit:
                    raise RuntimeError("walk_stagger requested but load-client does not support --walk-stagger-ms")
        return subprocess.Popen(
            [str(self.client_exe), "load-client", "--connect", f"127.0.0.1:{self.port}",
             "--clients", str(self.players), "--ramp", str(self.ramp),
             "--duration", str(self.seconds + 300), "--script", str(walk), "--stop-file", str(stop)]
            + (["--timeline"] if self.timeline else []) + records
            + (["--bodies"] if self.bodies else []) + (["--page-scripts"] if self.page_scripts else []),
            stdin=subprocess.DEVNULL, creationflags=subprocess.CREATE_NO_WINDOW,
            stdout=self.files.enter_context((self.dest / f"client{suffix}.ndjson").open("wb")),
            stderr=self.files.enter_context((self.dest / f"client{suffix}-stderr.log").open("wb")))

    def poll(self, wall_s, mem):
        self.sample_client()
        if not self.external_client and self.players and self.client is None and (self.run / "load_ready.txt").is_file():
            first_stop = self.dest / "client-first.stop" if self.rejoin_after else self.stop
            self.client = self.start_client("", first_stop)
            self.first_started = time.monotonic()
        if (self.rejoin_after and not self.rejoined and self.client is not None
                and time.monotonic() - self.first_started >= self.rejoin_after):
            # Every player leaves, then the same guests connect again and return
            # to their bodies, as a reconnect does.
            (self.dest / "client-first.stop").touch()
            try:
                self.client.wait(timeout=20)
            except subprocess.TimeoutExpired:
                self.client.kill()
                self.client.wait()
            time.sleep(2)
            self.client = self.start_client("-rejoin", self.stop)
            self.rejoined = True
        if (self.run / "load_finished.txt").is_file():
            self.finished = True
            self.stop.touch()
            if self.client is None or self.client.poll() is not None:
                (self.run / "load_drained.txt").touch()
        elif self.client is not None and self.client.poll() is not None:
            return f"load client exited with code {self.client.returncode} before the cohort finished"
        marks = self.run / "marks.ndjson"
        if self.reader is None and marks.is_file():
            self.reader = self.files.enter_context(marks.open("rb"))
        if self.reader is None:
            return
        while True:
            offset = self.reader.tell()
            line = self.reader.readline()
            if not line.endswith(b"\n"):
                self.reader.seek(offset)
                break
            mark = json.loads(line)
            label = mark["label"]
            if label == "complete":
                self.count += 1
                if self.count in self.censuses:
                    self.request.write_text(json.dumps({"flight": self.count, "phase": "post_unload"}))
            if label in ("complete", "full_request", "load_started", "full_unload", "packed_unload"):
                print(json.dumps(dict(label=label, flight=self.count, wall_s=wall_s,
                                      unix_ms=round(time.time() * 1000), **(mem or {}))),
                      file=self.events, flush=True)
