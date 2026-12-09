"""Reduce a mode='target_goal' benchmark run into scalar summary.json + details.json."""
from __future__ import annotations

import argparse
from bisect import bisect_right
from collections import defaultdict
import json
from math import ceil
from pathlib import Path
from typing import Any


MOVE_METRIC_DEF = (
    "Client-observed monotonic ms from TCP write of C2S_INPUT (timed-walk) to receipt "
    "and parse of S2C_WORLDSTATE (0x0007) carrying the client's updated tile coordinates "
    "on a disjoint 3x3 walking square (teleports and shutdown in-flight steps excluded; "
    "first map-update frame of any kind any_map_ms also recorded in details.json)."
)


def _read_json(path: Path) -> dict[str, Any]:
    if not path.is_file():
        return {}
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except ValueError:
        return {}


def _read_ndjson(path: Path) -> list[dict[str, Any]]:
    if not path.is_file():
        return []
    out: list[dict[str, Any]] = []
    with path.open(encoding="utf-8-sig", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                out.append(json.loads(line))
            except ValueError:
                pass
    return out


def _dist(values: list[float]) -> dict[str, Any]:
    vals = sorted(v for v in values if v is not None)
    n = len(vals)
    if not n:
        return {"n": 0, "p50": None, "p95": None, "p99": None, "max": None}

    def q(p: float) -> float:
        idx = min(n - 1, max(0, ceil(p * n) - 1))
        return round(vals[idx], 2)

    return {"n": n, "p50": q(0.50), "p95": q(0.95), "p99": q(0.99), "max": round(vals[-1], 2)}


def _tick_stats(ticks: list[dict[str, Any]]) -> dict[str, Any]:
    vals = [float(t["wall_ms"]) for t in ticks if t.get("wall_ms") is not None]
    d = _dist(vals)
    d["over_100ms"] = sum(1 for v in vals if v > 100.0)
    d["over_250ms"] = sum(1 for v in vals if v > 250.0)
    return d


def _parse_int(val: Any) -> int | None:
    if val is None:
        return None
    try:
        return int(float(val))
    except (ValueError, TypeError):
        return None


def _fmt_num(val: float | None, suffix: str = "") -> str:
    if val is None:
        return "n/a"
    return f"{val:.1f}{suffix}"


def reduce_run(folder: Path) -> dict[str, Any]:
    dm_path = folder / "dm_summary.json"
    dm = _read_json(dm_path) if dm_path.is_file() else _read_json(folder / "summary.json")
    if dm and not dm_path.is_file() and "waves" in dm:
        dm_path.write_text(json.dumps(dm, indent=2), encoding="utf-8")
    meta = _read_json(folder / "runner_meta.json")
    spec = _read_json(folder / "spec.json")
    tick_hist = _read_json(folder / "tick_hist.json")
    marks = _read_ndjson(folder / "marks.ndjson")
    ticks = _read_ndjson(folder / "ticks.ndjson")
    walks = _read_ndjson(folder / "walk_log.ndjson")
    client_rows = _read_ndjson(folder / "client.ndjson")

    # 1. Phase boundaries (from marks.ndjson `tg_phase`).
    phase_bounds: list[tuple[int, str, str]] = []
    for m in marks:
        if m.get("label") != "tg_phase":
            continue
        det = m.get("detail") or {}
        ts = _parse_int(det.get("unix_ms"))
        if ts is not None:
            phase_bounds.append((ts, str(det.get("phase") or ""), str(det.get("sub") or "")))
    phase_bounds.sort(key=lambda x: x[0])
    phase_ts = [x[0] for x in phase_bounds]

    def phase_at(unix_ms: int) -> tuple[str, str] | None:
        idx = bisect_right(phase_ts, unix_ms) - 1
        if idx < 0:
            return None
        ph, sub = phase_bounds[idx][1], phase_bounds[idx][2]
        if ph in ("", "done", "setup"):
            return None
        return ph, sub

    # 2. Per-slot cohort timeline (from marks.ndjson `slot_group`).
    slot_events: dict[int, list[tuple[int, str]]] = defaultdict(list)
    for m in marks:
        if m.get("label") != "slot_group":
            continue
        det = m.get("detail") or {}
        slot = _parse_int(det.get("slot"))
        ts = _parse_int(det.get("unix_ms"))
        grp = str(det.get("group") or "")
        if slot is not None and ts is not None and grp:
            slot_events[slot].append((ts, grp))
    slot_ts: dict[int, list[int]] = {}
    for slot, evs in slot_events.items():
        evs.sort(key=lambda x: x[0])
        slot_ts[slot] = [x[0] for x in evs]

    def cohort_at(slot: int, unix_ms: int) -> str | None:
        evs = slot_events.get(slot)
        if not evs:
            return None
        ts_list = slot_ts[slot]
        idx = bisect_right(ts_list, unix_ms) - 1
        if idx < 0:
            return None
        # Exclude 500 ms buffer around any forceMove group transition so teleports don't smear cohorts.
        if idx > 0 and abs(unix_ms - ts_list[idx]) < 500:
            return None
        if idx + 1 < len(ts_list) and abs(ts_list[idx + 1] - unix_ms) < 500:
            return None
        return evs[idx][1]

    # 3. Server ticks split by phase.
    ticks_by_phase: dict[str, list[dict[str, Any]]] = defaultdict(list)
    ticks_by_sub: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for t in ticks:
        ph = str(t.get("phase") or "")
        sub = str(t.get("sub") or "")
        if ph in ("quiet", "loading", "unloading", "overlap", "visiting"):
            ticks_by_phase[ph].append(t)
        if sub:
            ticks_by_sub[sub].append(t)

    tick_phase_stats = {
        ph: _tick_stats(ticks_by_phase.get(ph, []))
        for ph in ("quiet", "loading", "unloading", "overlap", "visiting")
    }
    worst_ticks = sorted(
        (t for t in ticks if t.get("wall_ms") is not None),
        key=lambda t: float(t["wall_ms"]),
        reverse=True,
    )[:25]

    # 4. Scripted client walk latency split by (phase, cohort).
    pos_vals: dict[tuple[str, str], list[float]] = defaultdict(list)
    any_vals: dict[tuple[str, str], list[float]] = defaultdict(list)
    walks_in_window = 0
    missed_map = 0
    missed_pos = 0
    for w in walks:
        if w.get("shutdown") or w.get("teleport"):
            continue
        sent_ms = _parse_int(w.get("sent_ms"))
        slot = _parse_int(w.get("slot"))
        if sent_ms is None or slot is None:
            continue
        ph_info = phase_at(sent_ms)
        if ph_info is None:
            continue
        ph, _sub = ph_info
        walks_in_window += 1
        if w.get("missed_map"):
            missed_map += 1
        cohort = cohort_at(slot, sent_ms)
        pms = w.get("pos_ms")
        ams = w.get("any_map_ms")
        if pms is not None:
            pms_f = float(pms)
            pos_vals[(ph, "all")].append(pms_f)
            if cohort:
                pos_vals[(ph, cohort)].append(pms_f)
        elif not w.get("shutdown"):
            missed_pos += 1
        if ams is not None:
            ams_f = float(ams)
            any_vals[(ph, "all")].append(ams_f)
            if cohort:
                any_vals[(ph, cohort)].append(ams_f)

    # Client summary / disconnects / drops.
    client_summary = next((r for r in reversed(client_rows) if r.get("event") == "summary"), {})
    client_disconnects = int(client_summary.get("disconnects") or 0)
    if not client_summary:
        client_disconnects = sum(1 for r in client_rows if r.get("event") == "disconnect")
    dm_dropped = int(dm.get("players_dropped_max") or 0)
    players_dropped = max(client_disconnects, dm_dropped)

    # 5. Ready times & unload times from dm_summary.json.
    waves = dm.get("waves") or []
    unloads = dm.get("unloads") or []
    overlap = dm.get("overlap") or {}

    def find_wave(requested_size: int) -> dict[str, Any] | None:
        for w in waves:
            if int(w.get("requested") or 0) == requested_size:
                return w
        return None

    w1 = find_wave(1)
    w2 = find_wave(2)
    w3 = find_wave(3)

    def planet_ready(w: dict[str, Any] | None, idx: int) -> tuple[float | None, str, str]:
        if not w:
            return None, "not_run", ""
        pl = w.get("planets") or []
        if idx >= len(pl):
            return None, "missing", ""
        p = pl[idx]
        st = str(p.get("status") or "unknown")
        rs = p.get("ready_s")
        why = str(p.get("route_reason") or p.get("refusal_detail") or "")
        return (round(float(rs), 2) if rs is not None else None), st, why

    r1_s, r1_st, r1_why = planet_ready(w1, 0)
    r1_full_s = None
    if w1 and (w1.get("planets") or []):
        f = w1["planets"][0].get("full_ready_s")
        if f is not None:
            r1_full_s = round(float(f), 2)

    r2_1, r2_1_st, r2_1_why = planet_ready(w2, 0)
    r2_2, r2_2_st, r2_2_why = planet_ready(w2, 1)
    r2_both = round(float(w2["all_ready_s"]), 2) if (w2 and w2.get("all_ready_s") is not None) else None
    r2_ok = int(w2.get("ready_count") or 0) if w2 else 0

    r3_1, r3_1_st, r3_1_why = planet_ready(w3, 0)
    r3_2, r3_2_st, r3_2_why = planet_ready(w3, 1)
    r3_3, r3_3_st, r3_3_why = planet_ready(w3, 2)
    r3_all = round(float(w3["all_ready_s"]), 2) if (w3 and w3.get("all_ready_s") is not None) else None
    r3_ok = int(w3.get("ready_count") or 0) if w3 else 0

    # Unload stats.
    unload_ok_times = [float(u["unload_s"]) for u in unloads if u.get("ok") and u.get("unload_s") is not None]
    unload_solo_s = next(
        (round(float(u["unload_s"]), 2) for u in unloads if u.get("ok") and u.get("label") == "unload_w1_1"),
        (round(unload_ok_times[0], 2) if unload_ok_times else None),
    )
    unload_mean_s = round(sum(unload_ok_times) / len(unload_ok_times), 2) if unload_ok_times else None
    unload_max_s = round(max(unload_ok_times), 2) if unload_ok_times else None
    unload_failed = sum(1 for u in unloads if not u.get("ok"))

    ov_load = overlap.get("load") or {}
    ov_unload = overlap.get("unload") or {}
    ready_overlap_s = round(float(ov_load["ready_s"]), 2) if ov_load.get("ready_s") is not None else None
    overlap_unload_s = round(float(ov_unload["unload_s"]), 2) if ov_unload.get("unload_s") is not None else None
    overlap_status = str(ov_load.get("status") or ("not_run" if not overlap else "unknown"))

    # Memory & driver stats.
    peak_rss_bytes = int(meta.get("peak_rss_bytes") or 0)
    peak_priv_bytes = int(meta.get("peak_private_bytes") or 0)
    peak_rss_mib = round(peak_rss_bytes / (1024 * 1024), 1) if peak_rss_bytes else None
    peak_priv_mib = round(peak_priv_bytes / (1024 * 1024), 1) if peak_priv_bytes else None
    lc_stats = meta.get("load_client_stats") or {}

    # 6. Three goal verdict lines.
    # Clause 1: Ready in 30 s.
    if r1_s is None:
        v1_pass = False
        v1_text = f"NO (did not finish alone: {r1_st}" + (f" - {r1_why}" if r1_why else "") + ")"
    elif r1_s <= 30.0:
        v1_pass = True
        v1_text = f"YES ({30.0 - r1_s:.1f}s under 30s: {r1_s:.1f}s alone" + (f", {r1_full_s:.1f}s full)" if r1_full_s else ")")
    else:
        v1_pass = False
        v1_text = f"NO (+{r1_s - 30.0:.1f}s over 30s: {r1_s:.1f}s alone" + (f", {r1_full_s:.1f}s full)" if r1_full_s else ")")

    # Clause 2: Several at once.
    parts_sev: list[str] = []
    if w2:
        if r2_ok == 2 and r2_both is not None:
            parts_sev.append(f"2-at-once 2/2 ready in {r2_both:.1f}s ({_fmt_num(r2_1, 's')}, {_fmt_num(r2_2, 's')})")
        else:
            why2 = r2_2_why or r2_1_why or f"{r2_1_st}/{r2_2_st}"
            parts_sev.append(f"2-at-once {r2_ok}/2 ready ({why2})")
    if w3:
        if r3_ok == 3 and r3_all is not None:
            parts_sev.append(f"3-at-once 3/3 ready in {r3_all:.1f}s ({_fmt_num(r3_1, 's')}, {_fmt_num(r3_2, 's')}, {_fmt_num(r3_3, 's')})")
        else:
            why3 = r3_3_why or r3_2_why or r3_1_why or f"{r3_1_st}/{r3_2_st}/{r3_3_st}"
            parts_sev.append(f"3-at-once {r3_ok}/3 ready ({why3})")
    if not parts_sev:
        v2_pass = False
        v2_text = "N/A (short single-wave run)"
    else:
        two_ok = (w2 is None) or (r2_ok == 2 and r2_both is not None and r2_both <= 35.0)
        three_ok = (w3 is None) or (r3_ok == 3 and r3_all is not None and r3_all <= 35.0)
        v2_pass = bool(two_ok and three_ok and (w2 is not None or w3 is not None))
        v2_text = ("YES (" if v2_pass else "NO (") + "; ".join(parts_sev) + ")"

    # Clause 3: 60 players not noticing.
    tq = tick_phase_stats["quiet"]
    tl = tick_phase_stats["loading"]
    tu = tick_phase_stats["unloading"]
    mq_all = _dist(pos_vals[("quiet", "all")])
    ml_all = _dist(pos_vals[("loading", "all")])
    mu_all = _dist(pos_vals[("unloading", "all")])
    runtimes_run = int(dm.get("runtimes") or 0)

    def _p99_ok(val: float | None, ref: float | None, abs_cap: float, delta_cap: float) -> bool:
        if val is None:
            return True
        base = ref if ref is not None else 50.0
        return val <= max(abs_cap, base + delta_cap)

    tick_ok = (
        _p99_ok(tl["p99"], tq["p99"], 75.0, 20.0)
        and _p99_ok(tu["p99"], tq["p99"], 75.0, 20.0)
        and tl["over_250ms"] == 0
        and tu["over_250ms"] == 0
        and tl["over_100ms"] <= tq["over_100ms"]
        and tu["over_100ms"] <= tq["over_100ms"]
    )
    move_ok = (
        _p99_ok(ml_all["p99"], mq_all["p99"], 120.0, 50.0)
        and _p99_ok(mu_all["p99"], mq_all["p99"], 120.0, 50.0)
        and (ml_all["max"] is None or ml_all["max"] <= 250.0)
        and (mu_all["max"] is None or mu_all["max"] <= 250.0)
    )
    clean_ok = (players_dropped == 0 and missed_map == 0 and runtimes_run == 0)
    v3_pass = bool(tick_ok and move_ok and clean_ok and bool(dm.get("complete")))
    v3_text = (
        f"{'YES' if v3_pass else 'NO'} ("
        f"tick p99 {_fmt_num(tq['p99'], 'ms')}->{_fmt_num(tl['p99'], 'ms')}/{_fmt_num(tu['p99'], 'ms')} "
        f"[>100ms: {tq['over_100ms']}->{tl['over_100ms']}/{tu['over_100ms']}, "
        f">250ms: {tq['over_250ms']}->{tl['over_250ms']}/{tu['over_250ms']}]; "
        f"move->map p99 {_fmt_num(mq_all['p99'], 'ms')}->{_fmt_num(ml_all['p99'], 'ms')}/{_fmt_num(mu_all['p99'], 'ms')} "
        f"max {_fmt_num(mq_all['max'], 'ms')}->{_fmt_num(ml_all['max'], 'ms')}/{_fmt_num(mu_all['max'], 'ms')}; "
        f"drop={players_dropped}, missed={missed_map}, rt={runtimes_run})"
    )

    # 7. Flat scalar summary.json.
    summary: dict[str, Any] = {
        "mode": "target_goal",
        "run_id": str(dm.get("run_id") or meta.get("run_id") or folder.name),
        "complete": bool(dm.get("complete")),
        "error": str(dm.get("error") or meta.get("abort_reason") or ""),
        "target_planet": str(dm.get("target_planet") or (spec.get("job_config") or {}).get("target_planet") or ""),
        "target_planet_size": _parse_int(dm.get("target_planet_size")),
        "target_planet_levels": _parse_int(dm.get("target_planet_levels")),
        "seed": _parse_int(dm.get("seed")),
        "players_requested": _parse_int(dm.get("expected_players")),
        "players_seated": _parse_int(dm.get("players_seated")),
        "ship_players": _parse_int(dm.get("ship_players")),
        "resident_players": _parse_int(dm.get("resident_players")),
        "real_client": bool(dm.get("real_client")),
        "players_dropped": players_dropped,
        "missed_pictures": missed_map,
        "missed_pos_updates": missed_pos,
        "walks_measured": walks_in_window,
        "runtimes_boot": int(dm.get("boot_runtimes") or 0),
        "runtimes_setup": int(dm.get("setup_runtimes") or 0),
        "runtimes_run": runtimes_run,
        "subsystem_init_total_ms": dm.get("subsystem_init_total_ms"),
        "peak_rss_mib": peak_rss_mib,
        "peak_private_mib": peak_priv_mib,
        "wall_total_s": meta.get("wall_total_s"),
        "load_client_cpu_pct": lc_stats.get("cpu_pct_1core"),
        "load_client_peak_rss_mib": lc_stats.get("peak_rss_mib"),
        "ready_alone_s": r1_s,
        "ready_alone_full_s": r1_full_s,
        "ready_alone_status": r1_st,
        "ready_alone_reason": r1_why,
        "ready_two_1_s": r2_1,
        "ready_two_2_s": r2_2,
        "ready_two_both_s": r2_both,
        "ready_two_succeeded": r2_ok,
        "ready_three_1_s": r3_1,
        "ready_three_2_s": r3_2,
        "ready_three_3_s": r3_3,
        "ready_three_all_s": r3_all,
        "ready_three_succeeded": r3_ok,
        "ready_overlap_s": ready_overlap_s,
        "overlap_unload_s": overlap_unload_s,
        "overlap_status": overlap_status,
        "unload_solo_s": unload_solo_s,
        "unload_mean_s": unload_mean_s,
        "unload_max_s": unload_max_s,
        "unload_count": len(unloads),
        "unload_failed": unload_failed,
    }

    for ph in ("quiet", "loading", "unloading", "overlap"):
        st = tick_phase_stats[ph]
        summary[f"tick_{ph}_n"] = st["n"]
        summary[f"tick_{ph}_p50_ms"] = st["p50"]
        summary[f"tick_{ph}_p99_ms"] = st["p99"]
        summary[f"tick_{ph}_max_ms"] = st["max"]
        summary[f"tick_{ph}_over_100ms"] = st["over_100ms"]
        summary[f"tick_{ph}_over_250ms"] = st["over_250ms"]

    for ph in ("quiet", "loading", "unloading", "overlap", "visiting"):
        for cohort in ("all", "ship", "resident", "new_planet"):
            d = _dist(pos_vals[(ph, cohort)])
            if ph in ("overlap", "visiting") and cohort != "new_planet" and d["n"] == 0:
                continue
            summary[f"move_{ph}_{cohort}_n"] = d["n"]
            summary[f"move_{ph}_{cohort}_p50_ms"] = d["p50"]
            summary[f"move_{ph}_{cohort}_p99_ms"] = d["p99"]
            summary[f"move_{ph}_{cohort}_max_ms"] = d["max"]

    summary["verdict_ready_30s_pass"] = v1_pass
    summary["verdict_ready_30s"] = v1_text
    summary["verdict_several_at_once_pass"] = v2_pass
    summary["verdict_several_at_once"] = v2_text
    summary["verdict_not_noticing_pass"] = v3_pass
    summary["verdict_not_noticing"] = v3_text
    summary["move_metric_definition"] = MOVE_METRIC_DEF

    details = {
        "summary": summary,
        "waves": waves,
        "unloads": unloads,
        "overlap": overlap,
        "tick_by_phase": tick_phase_stats,
        "tick_by_subphase": {k: _tick_stats(v) for k, v in ticks_by_sub.items()},
        "move_pos_ms": {f"{ph}.{c}": _dist(pos_vals[(ph, c)]) for ph in ("quiet", "loading", "unloading", "overlap", "visiting") for c in ("all", "ship", "resident", "new_planet")},
        "move_any_map_ms": {f"{ph}.{c}": _dist(any_vals[(ph, c)]) for ph in ("quiet", "loading", "unloading", "overlap", "visiting") for c in ("all", "ship", "resident", "new_planet")},
        "worst_ticks": worst_ticks,
        "solo_dock_phases": dm.get("solo_dock_phases"),
        "solo_full_phases": dm.get("solo_full_phases"),
        "solo_unload_phases": dm.get("solo_unload_phases"),
        "tick_hist": tick_hist.get("stages") if isinstance(tick_hist, dict) else None,
        "load_client_stats": lc_stats,
        "client_summary": client_summary,
    }

    (folder / "summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
    (folder / "details.json").write_text(json.dumps(details, indent=2), encoding="utf-8")
    return summary


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("folder", type=Path)
    a = ap.parse_args()
    summary = reduce_run(a.folder)
    print(json.dumps(summary, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
