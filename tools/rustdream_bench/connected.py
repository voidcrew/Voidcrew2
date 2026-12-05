"""Drive the connected-round fixture using the engine's loopback load client."""
import json
import subprocess
import time
from contextlib import ExitStack


class ConnectedRound:
    def __init__(self, config, run, dest, engine, port):
        self.run = run
        self.dest = dest
        self.engine = engine
        self.port = port
        self.players = config["load_players"]
        self.seconds = config["load_seconds"]
        if type(self.players) is not int or not 0 <= self.players <= 80:
            raise ValueError("load_players must be an integer from 0 to 80")
        if type(self.seconds) is not int or not 1 <= self.seconds <= 10800:
            raise ValueError("load_seconds must be an integer from 1 to 10800")
        self.ramp = config.get("load_ramp", max(1, self.players // 2))
        if type(self.ramp) is not int or not max(1, (self.players + 1) // 3) <= self.ramp <= 120:
            raise ValueError("load_ramp must allow at most three joins per second and be at most 120 seconds")
        self.censuses = set(config.get("census_flights", []))
        # Optional load-client records of the first player's link (engine builds that have the flags).
        self.timeline = bool(config.get("load_timeline"))
        self.wire = bool(config.get("load_wire"))
        self.script = config.get("load_script")
        self.request = dest / "store-request.json"
        self.stop = dest / "client.stop"
        self.count = 0
        self.reader = None
        self.client = None
        self.finished = False
        self.files = ExitStack()

    def __enter__(self):
        self.events = self.files.enter_context((self.dest / "flight-marks.ndjson").open("w", encoding="utf-8"))
        return self

    def __exit__(self, *exc):
        try:
            if self.client is not None:
                self.stop.touch()
                try:
                    self.client.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    self.client.kill()
                    self.client.wait()
        finally:
            self.files.close()

    def poll(self, wall_s, mem):
        if self.players and self.client is None and (self.run / "load_ready.txt").is_file():
            walk = self.dest / "walk.txt"
            walk.write_text(self.script or "".join(f"walk {d}\nidle 0.6\n" for d in ("east", "north", "west", "south")))
            extra = (["--timeline"] if self.timeline else []) + (["--wire", str(self.dest / "wire.ndjson")] if self.wire else [])
            self.client = subprocess.Popen(
                [str(self.engine), "load-client", "--connect", f"127.0.0.1:{self.port}",
                 "--clients", str(self.players), "--ramp", str(self.ramp),
                 "--duration", str(self.seconds + 225), "--script", str(walk), "--stop-file", str(self.stop), *extra],
                stdin=subprocess.DEVNULL, creationflags=subprocess.CREATE_NO_WINDOW,
                stdout=self.files.enter_context((self.dest / "client.ndjson").open("wb")),
                stderr=self.files.enter_context((self.dest / "client-stderr.log").open("wb")))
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
