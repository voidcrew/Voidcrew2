#!/usr/bin/env python3
"""Set up and run Voidcrew 2 on its engine.

    python tools/voidcrew2/vc2.py setup     fetch and build the engine, fetch rust-g, build the game
    python tools/voidcrew2/vc2.py start     start the server and wait until the round is ready
    python tools/voidcrew2/vc2.py status    say whether it is running
    python tools/voidcrew2/vc2.py stop      stop it

Voidcrew 2 does not run on BYOND's Dream Daemon. The game is still compiled with
BYOND's compiler and played with BYOND's client, but the server is the engine named
in engine.json next to this file. `setup` puts that engine in a folder beside this
checkout (or in VC2_ENGINE_DIR) at the commit this game version was tested with.

Needs Windows, Python 3.9+, git, a Rust toolchain (rustup) and BYOND 516 installed.
The standard library is enough; nothing to pip install.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
GAME = HERE.parents[1]
PIN = json.loads((HERE / "engine.json").read_text(encoding="utf-8"))
ENGINE = Path(os.environ.get("VC2_ENGINE_DIR") or GAME.parent / "Voidcrew2-engine").resolve()
ENGINE_EXE = ENGINE / "target" / "release" / "byond-dmb.exe"
SERVE = ENGINE / "tools" / "scripts" / "serve.py"
DMB = GAME / "tgstation.dmb"
RUST_G = GAME / "rust_g64.dll"
CONFIG = GAME / "config" / "config.txt"
GAME_CONFIG = GAME / "config" / "voidcrew" / "voidcrew_config.txt"
# The settings the benchmark rounds ran with. Without them planets are built by the slower DM code.
FAST_PATHS = ("RUSTDREAM_RECIPE_PLANETS", "RUSTDREAM_CHECKED_UNLOAD", "RUSTDREAM_NATIVE_LIGHTING 1")
SERVE_STATE = Path(tempfile.gettempdir()) / "rustyond-serve"
BYOND_BIN = Path(os.environ.get("BYOND_BIN") or r"C:\Program Files (x86)\BYOND\bin")
DEFAULT_PORT = 25567
READY_LINE = "Initializations complete within"
NO_WINDOW = 0x08000000 if os.name == "nt" else 0


def say(text: str) -> None:
    print(text, flush=True)


def fail(text: str) -> "NoReturn":  # noqa: F821
    raise SystemExit("\n" + text)


def run(cmd, cwd=None, env=None, check=True) -> int:
    say("  > " + " ".join(str(c) for c in cmd))
    code = subprocess.call([str(c) for c in cmd], cwd=str(cwd) if cwd else None, env=env)
    if check and code != 0:
        fail(f"That command failed with exit code {code}.")
    return code


def out(cmd, cwd=None) -> str:
    res = subprocess.run([str(c) for c in cmd], cwd=str(cwd) if cwd else None,
                         capture_output=True, text=True, creationflags=NO_WINDOW)
    return res.stdout.strip() if res.returncode == 0 else ""


# ---------------------------------------------------------------- setup


def check_tools() -> None:
    if os.name != "nt":
        fail("This script supports Windows only: the BYOND compiler and client are Windows programs,\n"
             "and the engine's tooling is written for Windows.")
    missing = []
    if not shutil.which("git"):
        missing.append("git (https://git-scm.com)")
    if not shutil.which("cargo"):
        missing.append("a Rust toolchain (https://rustup.rs)")
    if not (BYOND_BIN / "dm.exe").is_file():
        missing.append(f"BYOND 516 (no dm.exe in {BYOND_BIN}; install BYOND or set BYOND_BIN)")
    if missing:
        fail("Install these first:\n  - " + "\n  - ".join(missing))


def setup_engine(args) -> None:
    commit = PIN["commit"]
    if not (ENGINE / ".git").exists():
        say(f"Fetching the engine into {ENGINE}")
        run(["git", "clone", PIN["repo"], ENGINE])
    head = out(["git", "rev-parse", "HEAD"], ENGINE)
    if not head:
        fail(f"{ENGINE} exists but is not a git checkout. Move it away or set VC2_ENGINE_DIR.")
    if head != commit:
        dirty = out(["git", "status", "--porcelain", "--untracked-files=no"], ENGINE)
        if dirty and not args.force_engine:
            say(f"The engine checkout has local changes and is not at the tested commit {commit[:10]}.\n"
                "Leaving it as it is. Use --force-engine to switch it anyway.")
        else:
            if not out(["git", "cat-file", "-t", commit], ENGINE):
                run(["git", "fetch", "origin"], ENGINE)
            run(["git", "checkout", "--detach", commit], ENGINE)
    say("Building the engine (the first build takes a while)")
    run(["cargo", "build", "--release"], ENGINE)
    if not ENGINE_EXE.is_file():
        fail(f"The build finished but {ENGINE_EXE} is missing.")


def rust_g_version() -> str:
    text = (GAME / "dependencies.sh").read_text(encoding="utf-8")
    found = re.search(r"(?m)^export RUST_G_VERSION=(\S+)", text)
    if not found:
        fail("RUST_G_VERSION is not in dependencies.sh.")
    return found.group(1)


def setup_rust_g(args) -> None:
    if RUST_G.is_file() and not args.refetch:
        say(f"rust_g64.dll is already here ({RUST_G.stat().st_size // 1024} KiB)")
        return
    version = rust_g_version()
    url = f"https://github.com/tgstation/rust-g/releases/download/{version}/rust_g64.dll"
    say(f"Fetching 64-bit rust-g {version}")
    say("  > " + url)
    temp = RUST_G.with_suffix(".part")
    with urllib.request.urlopen(url) as response, temp.open("wb") as handle:
        shutil.copyfileobj(response, handle)
    if temp.stat().st_size < 1_000_000:
        temp.unlink()
        fail("The rust-g download is too small to be the library. Fetch rust_g64.dll by hand from\n"
             f"the rust-g {version} release and put it in {GAME}.")
    temp.replace(RUST_G)


def setup_config() -> None:
    text = CONFIG.read_text(encoding="utf-8", errors="replace")
    fixed, count = re.subn(r"(?m)^(\s*)GUEST_BAN\b", r"\1#GUEST_BAN", text)
    if count:
        CONFIG.write_text(fixed, encoding="utf-8")
        say("Commented out GUEST_BAN in config/config.txt: players arrive as guests on this engine.")
    text = GAME_CONFIG.read_text(encoding="utf-8", errors="replace")
    missing = [line for line in FAST_PATHS if not re.search(rf"(?m)^\s*{line.split()[0]}\b", text)]
    if missing:
        block = "\n## Engine fast paths for planets, added by tools/voidcrew2/vc2.py setup.\n" + "\n".join(missing) + "\n"
        GAME_CONFIG.write_text(text.rstrip("\n") + "\n" + block, encoding="utf-8")
        say("Turned on the engine's planet paths in config/voidcrew/voidcrew_config.txt: " + ", ".join(missing))


def setup_game(args) -> None:
    bundles = list((GAME / "tgui" / "public").glob("*.bundle.js"))
    if DMB.is_file() and bundles and not args.rebuild:
        say("The game is already built (use --rebuild to build it again)")
        return
    say("Building the game (interface bundles and tgstation.dmb)")
    if DMB.is_file():
        DMB.unlink()
    run(["cmd", "/c", str(GAME / "tools" / "build" / "build.bat")], GAME)
    if not DMB.is_file():
        fail("The build finished but tgstation.dmb is missing. Read the compiler output above.")


def cmd_setup(args) -> int:
    check_tools()
    setup_engine(args)
    setup_rust_g(args)
    setup_config()
    setup_game(args)
    say("\nSetup is done. Start the server with:\n  python tools/voidcrew2/vc2.py start")
    return 0


# ---------------------------------------------------------------- run


def serve(*words, env=None) -> int:
    return subprocess.call([sys.executable, "-B", str(SERVE), *[str(w) for w in words]], env=env)


def preflight() -> None:
    problems = []
    if not ENGINE_EXE.is_file():
        problems.append(f"the engine is not built ({ENGINE_EXE})")
    if not DMB.is_file():
        problems.append("the game is not built (tgstation.dmb)")
    if not RUST_G.is_file():
        problems.append("rust_g64.dll is missing")
    if CONFIG.is_file() and re.search(r"(?m)^\s*GUEST_BAN\b", CONFIG.read_text(encoding="utf-8", errors="replace")):
        problems.append("GUEST_BAN is on in config/config.txt")
    if problems:
        fail("Not ready to start:\n  - " + "\n  - ".join(problems) + "\nRun: python tools/voidcrew2/vc2.py setup")


def log_files(port: int, since: float):
    files = [SERVE_STATE / f"{port}.out", SERVE_STATE / f"{port}.err"]
    logs = GAME / "data" / "logs"
    if logs.is_dir():
        for name in ("world.log", "dd.log", "config.log"):
            files.extend(logs.rglob(name))
    return [f for f in files if f.is_file() and f.stat().st_mtime >= since]


def server_alive(port: int) -> bool:
    pidfile = SERVE_STATE / f"{port}.json"
    if not pidfile.is_file():
        return False
    try:
        pid = json.loads(pidfile.read_text(encoding="utf-8"))["pid"]
    except (OSError, ValueError, KeyError):
        return False
    listing = out(["tasklist", "/FI", f"PID eq {pid}", "/NH", "/FO", "CSV"])
    return str(pid) in listing


def wait_ready(port: int, since: float, timeout: float) -> bool:
    say(f"Waiting for the round to set up (up to {int(timeout // 60)} minutes; a first start is the slowest)")
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        for path in log_files(port, since):
            try:
                if READY_LINE in path.read_text(encoding="utf-8", errors="replace"):
                    return True
            except OSError:
                pass
        if not server_alive(port):
            say("The server stopped while it was setting up.")
            return False
        time.sleep(2)
    say("Still setting up after the wait. It may only be slow: check status and the logs.")
    return False


def cmd_start(args) -> int:
    preflight()
    env = os.environ.copy()
    env["RUSTYOND_BRIDGE"] = "1"  # lets the game hand planet work to the engine
    env.pop("RUSTYOND_BRIDGE_DISABLE", None)
    since = time.time() - 1
    words = ["start", "--engine", "ours", "--exe", ENGINE_EXE, "--dmb", DMB, "--port", args.port,
             "--max-sec", "0", "--wait-sec", "300"]
    if args.bind:
        words += ["--bind-address", args.bind]
    words += ["--", "-trusted", "--boot-max-rss-mib", args.max_ram_mib]
    code = serve(*words, env=env)
    if code != 0:
        return code
    address = args.bind or "127.0.0.1"
    logs = f"{SERVE_STATE / (str(args.port) + '.out')} and .err"
    if args.no_wait or wait_ready(args.port, since, args.ready_timeout):
        say(f"\nReady. In the BYOND client choose Open Location and enter:\n  byond://{address}:{args.port}")
        port_word = "" if args.port == DEFAULT_PORT else f" --port {args.port}"
        say(f"Engine logs: {logs}\nStop it with: python tools/voidcrew2/vc2.py stop{port_word}")
        return 0
    say(f"Engine logs: {logs}")
    return 1


def cmd_stop(args) -> int:
    if not SERVE.is_file():
        fail(f"No engine checkout at {ENGINE}.")
    return serve("stop", "--port", args.port)


def cmd_status(args) -> int:
    say(f"game:    {GAME}  ({'built' if DMB.is_file() else 'not built'})")
    head = out(["git", "rev-parse", "HEAD"], ENGINE) if (ENGINE / ".git").exists() else ""
    tested = PIN["commit"]
    state = "missing" if not head else ("at the tested commit" if head == tested else f"at {head[:10]}, tested with {tested[:10]}")
    say(f"engine:  {ENGINE}  ({state}; {'built' if ENGINE_EXE.is_file() else 'not built'})")
    say(f"rust-g:  {'present' if RUST_G.is_file() else 'missing'}")
    say(f"server:  {'running' if server_alive(args.port) else 'not running'} on port {args.port}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Set up and run Voidcrew 2 on its engine.")
    sub = parser.add_subparsers(dest="command", required=True)

    setup = sub.add_parser("setup", help="fetch and build everything")
    setup.add_argument("--rebuild", action="store_true", help="build the game again even if it is built")
    setup.add_argument("--refetch", action="store_true", help="download rust-g again")
    setup.add_argument("--force-engine", action="store_true",
                       help="switch the engine checkout to the tested commit even if it has local changes")
    setup.set_defaults(func=cmd_setup)

    start = sub.add_parser("start", help="start the server")
    start.add_argument("--port", type=int, default=DEFAULT_PORT)
    start.add_argument("--bind", help="local IPv4 address to listen on instead of 127.0.0.1 (for other PCs to join)")
    start.add_argument("--max-ram-mib", type=int, default=12288, help="stop the boot if it needs more memory than this")
    start.add_argument("--ready-timeout", type=float, default=900, help="seconds to wait for the round to set up")
    start.add_argument("--no-wait", action="store_true", help="return as soon as the port is open")
    start.set_defaults(func=cmd_start)

    for name, func, text in (("stop", cmd_stop, "stop the server"), ("status", cmd_status, "show what is set up and running")):
        command = sub.add_parser(name, help=text)
        command.add_argument("--port", type=int, default=DEFAULT_PORT)
        command.set_defaults(func=func)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
