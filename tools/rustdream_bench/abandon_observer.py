"""Follow DM's session markers with independent, same-identity loopback clients."""

import json
import subprocess
import time


class AbandonObserver:
    def __init__(self, engine, port, script, output, markers, timeout):
        self.command = [str(engine), "load-client", "--connect", f"127.0.0.1:{port}",
                        "--clients", "1", "--duration", str(timeout), "--script", str(script)]
        self.output = output
        self.markers = markers
        self.session = 1
        self.process = None
        self.draining = None
        self.sessions = []

    def poll(self, files, cwd, creationflags):
        i = self.session
        stop = self.markers / f"observer-{i}.stop"
        picture = self.output / f"picture-{i}.ndjson"
        if self.process is None:
            if not (self.markers / f"connect-{i}.txt").is_file():
                return None
            self.process = subprocess.Popen(
                [*self.command, "--stop-file", str(stop), "--picture", str(picture)],
                cwd=cwd, creationflags=creationflags, stdin=subprocess.DEVNULL,
                stdout=files.enter_context((self.output / f"client-{i}.ndjson").open("wb")),
                stderr=files.enter_context((self.output / f"client-{i}.log").open("wb")),
            )

        rc = self.process.poll()
        if rc is not None:
            self.sessions.append({"session": i, "returncode": rc, "drained": stop.is_file()})
            self.process = None
            if rc or not stop.is_file():
                return f"Observer {i} exited early (rc={rc})"
            self.session += 1
            self.draining = None
            return None

        expected_path = self.markers / f"disconnect-{i}.json"
        if expected_path.is_file() and not stop.exists():
            if self.draining is None:
                self.draining = time.monotonic()
            try:
                expected = json.loads(expected_path.read_bytes())
                with picture.open("rb") as stream:
                    received = [json.loads(line) for line in stream]
                actual = [{"marker": row["marker"], "eye": row["eye"]} for row in received]
                if expected and actual == expected:
                    stop.touch()
                    return None
            except (OSError, ValueError, KeyError):
                pass  # A publisher can be midway through its last write.
            if time.monotonic() - self.draining > 60:
                return f"Observer {i} did not receive the expected camera markers"
        return None
