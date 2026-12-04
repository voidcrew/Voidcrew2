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

    def verify(self, variant, summary, hold_seconds):
        if not summary.get("passed"):
            return summary.get("error") or "Game did not report a completed abandonment course"
        expected = {
            "plain": (0, 0, 0, 0), "unseen": (0, 0, 1, 1),
            "unseen_edited": (0, 1, 1, 1), "seen": (2, 0, 1, 1),
            "edited": (2, 1, 1, 1), "owner": (3, 1, 2, 4),
            "observer_rebuild": (1, 0, 2, 2),
        }
        pairs = {"unseen_pair": ["unseen", "unseen_edited"], "connected_pair": ["owner", "seen"]}
        names = pairs.get(variant, [variant])
        courses = summary.get("courses", []) if variant in pairs else [summary]
        if summary.get("variant") != variant or [c.get("variant") for c in courses] != names:
            return "Executed abandonment course differs from the requested variant"
        offset = 0
        for name, course in zip(names, courses):
            counts = (course.get("observer_sessions"), course.get("edits"),
                      course.get("full_stacks"), len(course.get("unloaded", [])))
            if counts != expected.get(name):
                return f"Unexpected session/edit/stack/unload counts for {name}: {counts}"
            if course.get("session_offset", 0) != offset:
                return f"Unexpected session offset for {name}"
            sessions = self.sessions[offset:offset + counts[0]]
            if (len(sessions) != counts[0] or
                    any(s["session"] != i or not s["drained"] or s["returncode"] != 0
                        for i, s in enumerate(sessions, offset + 1))):
                return f"Headless session count or exit disagrees with {name}"
            offset += counts[0]
            minimum = hold_seconds if hold_seconds is not None else {"plain": 2700, "owner": 3600}.get(name, 90)
            if course.get("post_leave_observed_ms", 0) < minimum * 1000:
                return f"{name} ended before the requested empty-round duration"
        if len(self.sessions) != offset:
            return "Unexpected observer session after the last course"
        return None
