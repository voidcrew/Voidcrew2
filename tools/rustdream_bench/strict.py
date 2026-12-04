"""Bench and unit-test worlds run RustDream in strict game mode by default.

With RUSTYOND_STRICT_GAME=1 a native path that the game switched off (a reviewed proc body,
base proc or var name no longer matches) fails the run instead of quietly falling back.
Turn it off for one run with the job config key "strict": false, `--no-strict` on run_bench.py,
or RUSTYOND_STRICT_GAME=0 in the run's environment (`remote.py run --env RUSTYOND_STRICT_GAME=0`).
"""

STRICT_ENV = "RUSTYOND_STRICT_GAME"


def apply_strict_default(env: dict, job_config: dict) -> dict:
    """Set the strict switch in an engine environment unless this run turned it off."""
    if job_config.get("strict") is False:
        env[STRICT_ENV] = "0"
    else:
        env.setdefault(STRICT_ENV, "1")
    return env
