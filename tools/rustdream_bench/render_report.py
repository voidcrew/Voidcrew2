#!/usr/bin/env python3
"""Render detailed Markdown comparison tables and profile breakdowns from raw benchmark output."""

from __future__ import annotations

import argparse
import collections
import json
import math
import statistics
import sys
from pathlib import Path
from typing import Any

from run_bench import (
    DEFAULT_ENGINES,
    DEFAULT_MODES,
    DEFAULT_OUT_DIR,
    DEFAULT_PLANETS,
    analyze_capture_html,
    extract_stage_map,
    load_engine_mode_data,
    parse_profile_procs_stderr,
    pct,
)


def fmt_ms(v: float | None) -> str:
    if v is None:
        return "n/a"
    return f"{v:,.1f}"


def fmt_s(v_ms: float | None) -> str:
    if v_ms is None:
        return "n/a"
    return f"{v_ms / 1000.0:.2f}s"


def fmt_ratio(num: float | None, den: float | None) -> str:
    if num is None or den is None or den <= 0:
        return "n/a"
    return f"{num / den:.2f}x"


def fmt_mib(b: float | None) -> str:
    if b is None:
        return "n/a"
    return f"{b / (1024.0 ** 2):,.1f}"


def render_tables(out_dir: Path, engines: list[str], modes: list[str], planets: list[str], profile_planet: str = "lava") -> str:
    raw_root = out_dir / "raw"
    runs: dict[tuple[str, str], dict[str, Any]] = {}
    for eng in engines:
        for mode in modes:
            d = load_engine_mode_data(raw_root, eng, mode, planets)
            if d:
                runs[(eng, mode)] = d

    lines: list[str] = []
    w = lines.append

    # 1. World init & DM-heavy timings
    w("## World init and DM-heavy baseline timings\n")
    w("| Engine | Mode | Procs | Wall boot->init mean (s) | Wall init range (s) | Subsystem init sum (s) | Init runtimes | End runtimes | Post-init RSS mean (MiB) | Peak RSS max (MiB) |")
    w("|---|---|---:|---:|---|---:|---:|---:|---:|---:|")
    for mode in modes:
        for eng in engines:
            r = runs.get((eng, mode))
            if not r:
                continue
            m = r["meta"]
            s = r["summary"]
            post_init_mems = [e["rss_bytes"] for e in r["mem_events"] if e.get("tag") == "post_init" and e.get("rss_bytes")]
            wl = m.get("post_init_wall_s_list") or ([m.get("post_init_wall_s")] if m.get("post_init_wall_s") else [])
            wrange = f"{min(wl):.2f}–{max(wl):.2f}" if wl else "n/a"
            w(
                f"| {eng} | {mode} | {m.get('process_count', 1)} | {m.get('post_init_wall_s', 'n/a')} | {wrange} | "
                f"{s.get('subsystem_init_total_ms', 0) / 1000.0:.2f} | "
                f"{s.get('init_runtimes', 'n/a')} | {s.get('total_runtimes_end', 'n/a')} | "
                f"{fmt_mib(statistics.mean(post_init_mems)) if post_init_mems else 'n/a'} | "
                f"{fmt_mib(m.get('peak_rss_bytes'))} |"
            )

    # Top subsystems side-by-side (averaged across modes per engine)
    ss_by_eng: dict[str, dict[str, list[float]]] = {e: collections.defaultdict(list) for e in engines}
    for (eng, _mode), r in runs.items():
        for k, v in (r["summary"].get("subsystem_init_ms") or {}).items():
            if isinstance(v, (int, float)):
                ss_by_eng[eng][k].append(float(v))
    all_ss = sorted(
        set().union(*(d.keys() for d in ss_by_eng.values())),
        key=lambda k: max((statistics.mean(ss_by_eng[e][k]) if ss_by_eng[e][k] else 0.0) for e in engines),
        reverse=True,
    )
    if all_ss:
        w("\n### Top 15 heaviest subsystems at boot (mean init time across runs, ms)\n")
        w("| Subsystem | DD (ms) | RustDream (ms) | RustDream / DD |")
        w("|---|---:|---:|---:|")
        for k in all_ss[:15]:
            dd_v = statistics.mean(ss_by_eng["dd"][k]) if ss_by_eng.get("dd", {}).get(k) else None
            rs_v = statistics.mean(ss_by_eng["rustdream"][k]) if ss_by_eng.get("rustdream", {}).get(k) else None
            w(f"| {k} | {fmt_ms(dd_v)} | {fmt_ms(rs_v)} | {fmt_ratio(rs_v, dd_v)} |")

    # Pure-DM microbenchmarks
    micro_keys = [
        ("dm_noise_bilinear_75k_ms", "dm_noise_bilinear_checksum", "Bilinear noise sample (75,645 calls, pure DM)"),
        ("dm_pickweight_50k_ms", "dm_pickweight_hits_a", "pickweight() (50,000 calls, seeded)"),
        ("dm_range7_500turfs_ms", "dm_range7_seen_objs", "range(7, turf) scan (500 static CentCom turfs)"),
        ("dm_assoc_churn_10k_ms", "dm_assoc_churn_sum", "Assoc list insert+lookup+delete (10,000 keys)"),
    ]
    w("\n### Cheap DM-heavy micro-benchmarks (from the same runs)\n")
    w("| Benchmark | DD mean (ms) | RustDream mean (ms) | RustDream / DD | Checksum match |")
    w("|---|---:|---:|---:|---|")
    for mkey, ckey, label in micro_keys:
        dd_vals, rs_vals, dd_chk, rs_chk = [], [], set(), set()
        for (eng, _mode), r in runs.items():
            for proc_data in r.get("processes", [r]):
                mb = proc_data.get("summary", {}).get("microbenchmarks") or {}
                if mkey in mb:
                    (dd_vals if eng == "dd" else rs_vals).append(float(mb[mkey]))
                    if ckey in mb:
                        (dd_chk if eng == "dd" else rs_chk).add(mb[ckey])
        dd_m = statistics.mean(dd_vals) if dd_vals else None
        rs_m = statistics.mean(rs_vals) if rs_vals else None
        chk_str = f"dd={sorted(dd_chk)} rs={sorted(rs_chk)}"
        w(f"| {label} | {fmt_ms(dd_m)} | {fmt_ms(rs_m)} | {fmt_ratio(rs_m, dd_m)} | {chk_str} |")

    # 2. Per-mode stage wall-time tables
    for mode in modes:
        w(f"\n## Planet build & teardown wall times — {mode} mode\n")
        w("Mean wall time in ms across all `n` measured builds per planet type (rep 1 cold z-mint + reps 2+ recycled z-level, Slot 1; cold vs recycled split below). `rpost` = `generate_ruin_terrain` + `light_ruin_terrain`; `pre` = slot/fill_in/cordon before terrain; `build` = full `build_planet()`; `settle` = `wait_for_lighting_settle()`; `load` = full `load_level()`; `unload` = full `unload_level()`.\n")
        w("| Planet | Engine | n | pre (ms) | terrain (ms) | ruins (ms) | rpost (ms) | rivers (ms) | populate (ms) | build (ms) | settle (ms) | total load (ms) | teardown (ms) |")
        w("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
        for p in planets:
            means: dict[str, dict[str, float]] = {}
            for eng in engines:
                r = runs.get((eng, mode))
                if not r:
                    continue
                recs = [b for b in r["builds"] if not b.get("warmup") and b.get("planet") == p]
                if not recs:
                    continue
                def avg_st(sname: str) -> float:
                    return statistics.mean(
                        extract_stage_map(b.get("build_stages", [])).get(sname, {}).get("dur_ms", 0.0)
                        for b in recs
                    )
                row = {
                    "n": len(recs),
                    "pre": avg_st("pre_terrain"),
                    "terrain": avg_st("terrain"),
                    "ruins": avg_st("ruins"),
                    "rpost": avg_st("ruin_post"),
                    "rivers": avg_st("rivers"),
                    "populate": avg_st("populate"),
                    "build": avg_st("planet-build"),
                    "settle": statistics.mean(b.get("lighting_settle_ms", 0.0) for b in recs),
                    "load": statistics.mean(b.get("total_load_ms", 0.0) for b in recs),
                    "unload": statistics.mean(b.get("total_teardown_ms", 0.0) for b in recs),
                }
                means[eng] = row
                w(
                    f"| {p} | {eng} | {row['n']} | {fmt_ms(row['pre'])} | {fmt_ms(row['terrain'])} | "
                    f"{fmt_ms(row['ruins'])} | {fmt_ms(row['rpost'])} | {fmt_ms(row['rivers'])} | "
                    f"{fmt_ms(row['populate'])} | {fmt_ms(row['build'])} | {fmt_ms(row['settle'])} | "
                    f"{fmt_ms(row['load'])} | {fmt_ms(row['unload'])} |"
                )
            if "dd" in means and "rustdream" in means:
                md, mr = means["dd"], means["rustdream"]
                w(
                    f"| {p} | **ratio (RD/DD)** | - | {fmt_ratio(mr['pre'], md['pre'])} | "
                    f"{fmt_ratio(mr['terrain'], md['terrain'])} | {fmt_ratio(mr['ruins'], md['ruins'])} | "
                    f"{fmt_ratio(mr['rpost'], md['rpost'])} | {fmt_ratio(mr['rivers'], md['rivers'])} | "
                    f"{fmt_ratio(mr['populate'], md['populate'])} | {fmt_ratio(mr['build'], md['build'])} | "
                    f"{fmt_ratio(mr['settle'], md['settle'])} | {fmt_ratio(mr['load'], md['load'])} | "
                    f"{fmt_ratio(mr['unload'], md['unload'])} |"
                )

        # Cold z-mint vs recycled z-level comparison
        w(f"\n### Cold z-level mint (`z_minted=True`, rep 1) vs recycled z-level (`z_minted=False`, reps 2+) — {mode} mode\n")
        w("| Engine | z_minted | n | pre mean (ms) | terrain mean (ms) | build mean (ms) | load mean (ms) | teardown mean (ms) |")
        w("|---|---|---:|---:|---:|---:|---:|---:|")
        for eng in engines:
            r = runs.get((eng, mode))
            if not r:
                continue
            for zm in (True, False):
                recs = [b for b in r["builds"] if bool(b.get("z_minted")) == zm]
                if not recs:
                    continue
                def avg_zm(sname: str) -> float:
                    return statistics.mean(extract_stage_map(b.get("build_stages", [])).get(sname, {}).get("dur_ms", 0.0) for b in recs)
                w(
                    f"| {eng} | {zm} | {len(recs)} | {fmt_ms(avg_zm('pre_terrain'))} | {fmt_ms(avg_zm('terrain'))} | "
                    f"{fmt_ms(avg_zm('planet-build'))} | {fmt_ms(statistics.mean(b.get('total_load_ms', 0.0) for b in recs))} | "
                    f"{fmt_ms(statistics.mean(b.get('total_teardown_ms', 0.0) for b in recs))} |"
                )

    # 3. Throttled tick impact & worst tick
    if "throttled" in modes:
        w("\n## Throttled mode tick usage and worst tick (player-felt lag)\n")
        w("Idle baseline (5s with no build running):\n")
        w("| Engine | Idle ticks | Idle mean tick_usage (%) | Idle max tick_usage (%) | Idle mean wall (ms) | Idle max wall (ms) |")
        w("|---|---:|---:|---:|---:|---:|")
        for eng in engines:
            r = runs.get((eng, "throttled"))
            if not r:
                continue
            it = r["summary"].get("idle_tick_summary") or {}
            w(
                f"| {eng} | {it.get('count', 0)} | {it.get('mean_tu', 0):.2f}% | {it.get('max_tu', 0):.2f}% | "
                f"{it.get('mean_wall_ms', 0):.2f} | {it.get('max_wall_ms', 0):.2f} |"
            )

        w("\nPer-planet build tick load (aggregated across all measured reps; tick_lag = 50 ms at 20 FPS):\n")
        w("| Planet | Engine | Build ticks | Server tick mean (%) | Server tick p95 (%) | Worst tick (%) | Worst tick wall (ms) | Worst stage | Overrun ticks (>100%) | Active build slice mean (% tick) | Build slice max (% tick) |")
        w("|---|---|---:|---:|---:|---:|---:|---|---:|---:|---:|")
        for p in planets:
            for eng in engines:
                r = runs.get((eng, "throttled"))
                if not r:
                    continue
                recs = [b for b in r["builds"] if not b.get("warmup") and b.get("planet") == p]
                if not recs:
                    continue
                ticks = [t for b in recs for t in b.get("build_ticks", [])]
                tus = [float(t["tu"]) for t in ticks]
                walls = [float(t["wall_ms"]) for t in ticks]
                tick_lag_ms = float(recs[0].get("build_tick_summary", {}).get("tick_lag_ms") or 50.0)
                bshares = [
                    float(t["build_ms"]) / tick_lag_ms * 100.0
                    for t in ticks
                    if t.get("yields", 0) > 0 or float(t.get("build_ms", 0)) > 0
                ]
                worst_t = max(ticks, key=lambda t: float(t["tu"])) if ticks else None
                worst_w = max(ticks, key=lambda t: float(t["wall_ms"])) if ticks else None
                overruns = sum(1 for v in tus if v > 100.0)
                w(
                    f"| {p} | {eng} | {len(ticks)} | {statistics.mean(tus) if tus else 0:.1f}% | "
                    f"{pct(tus, 95):.1f}% | {worst_t['tu'] if worst_t else 0:.1f}% | "
                    f"{worst_w['wall_ms'] if worst_w else 0:.1f} | "
                    f"{worst_w['stage'] if worst_w else '-'} | {overruns} | "
                    f"{statistics.mean(bshares) if bshares else 0:.1f}% | "
                    f"{max(bshares) if bshares else 0:.1f}% |"
                )

        # Teardown worst tick in throttled mode
        w("\nTeardown tick load (throttled mode; note `wipe_turfs` contents sweep deliberately does not yield):\n")
        w("| Planet | Engine | Teardown ticks | Mean tick (%) | Worst tick (%) | Worst tick wall (ms) | Overruns (>100%) |")
        w("|---|---|---:|---:|---:|---:|---:|")
        for p in planets:
            for eng in engines:
                r = runs.get((eng, "throttled"))
                if not r:
                    continue
                recs = [b for b in r["builds"] if not b.get("warmup") and b.get("planet") == p]
                if not recs:
                    continue
                tds = [b.get("teardown_tick_summary") or {} for b in recs]
                w(
                    f"| {p} | {eng} | {sum(x.get('count', 0) for x in tds)} | "
                    f"{statistics.mean(x.get('mean_tu', 0) for x in tds):.1f}% | "
                    f"{max(x.get('max_tu', 0) for x in tds):.1f}% | "
                    f"{max(x.get('max_wall_ms', 0) for x in tds):.1f} | "
                    f"{sum(x.get('overrun_ticks', 0) for x in tds)} |"
                )

    # 4. Tile & object counts and per-tile cost
    w("\n## Tile and object counts per build (unthrottled means across measured reps)\n")
    w("| Planet | Engine | Footprint tiles | ChangeTurf calls | Raw turf swaps | Total turf news | Atoms created | Movables on map | Lighting objs | Terrain ms/tile | Build ms/tile |")
    w("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    ref_mode = "unthrottled" if "unthrottled" in modes else modes[0]
    for p in planets:
        for eng in engines:
            r = runs.get((eng, ref_mode))
            if not r:
                continue
            recs = [b for b in r["builds"] if not b.get("warmup") and b.get("planet") == p]
            if not recs:
                continue
            tiles = statistics.mean(b.get("footprint", {}).get("tile_count", 0) for b in recs)
            ct = statistics.mean(b.get("build_changeturfs", 0) for b in recs)
            raw = statistics.mean(b.get("build_raw_swaps", 0) for b in recs)
            tnew = statistics.mean(b.get("build_turfs_new", 0) for b in recs)
            atoms = statistics.mean(b.get("build_atoms_created", 0) for b in recs)
            movs = statistics.mean(b.get("footprint", {}).get("movables", 0) for b in recs)
            lobjs = statistics.mean(b.get("footprint", {}).get("lighting_objects", 0) for b in recs)
            terr_ms = statistics.mean(
                extract_stage_map(b.get("build_stages", [])).get("terrain", {}).get("dur_ms", 0.0)
                for b in recs
            )
            bld_ms = statistics.mean(
                extract_stage_map(b.get("build_stages", [])).get("planet-build", {}).get("dur_ms", 0.0)
                for b in recs
            )
            w(
                f"| {p} | {eng} | {tiles:,.0f} | {ct:,.0f} | {raw:,.0f} | {tnew:,.0f} | {atoms:,.0f} | "
                f"{movs:,.0f} | {lobjs:,.0f} | {terr_ms / max(tiles, 1):.4f} | {bld_ms / max(tiles, 1):.4f} |"
            )

    # 5. Process memory before/after build and after teardown
    w("\n## Process memory (WorkingSet RSS and Private commit, MiB)\n")
    for mode in modes:
        w(f"\n### Memory lifecycle — {mode} mode\n")
        w("| Engine | Phase / Planet | Pre-build RSS (MiB) | Post-build RSS (MiB) | Build delta RSS | Post-teardown RSS | Post-GC RSS | Retained delta | Pre-build Priv | Post-build Priv | Post-GC Priv |")
        w("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
        for eng in engines:
            r = runs.get((eng, mode))
            if not r:
                continue
            evs = r["mem_events"]
            # Group events by (warmup/build, planet, rep)
            by_key: dict[tuple[str, str, int], dict[str, dict[str, Any]]] = collections.defaultdict(dict)
            for e in evs:
                tag = e.get("tag", "")
                for prefix in ("warmup", "build"):
                    if tag.startswith(prefix + "_"):
                        stage = tag[len(prefix) + 1 :]
                        by_key[(prefix, e.get("planet", ""), int(e.get("rep", 0)))][stage] = e
            # Warmup row
            for (prefix, p, rep), grp in by_key.items():
                if prefix != "warmup":
                    continue
                pre, post, td, gc = grp.get("pre_build"), grp.get("post_build"), grp.get("post_teardown"), grp.get("post_teardown_gc")
                if not pre or not post:
                    continue
                d_bld = (post["rss_bytes"] - pre["rss_bytes"]) / (1024.0 ** 2)
                d_ret = ((gc or td or post)["rss_bytes"] - pre["rss_bytes"]) / (1024.0 ** 2)
                w(
                    f"| {eng} | warmup ({p}, z-mint) | {fmt_mib(pre['rss_bytes'])} | {fmt_mib(post['rss_bytes'])} | "
                    f"{d_bld:+.1f} | {fmt_mib(td['rss_bytes']) if td else 'n/a'} | {fmt_mib(gc['rss_bytes']) if gc else 'n/a'} | "
                    f"{d_ret:+.1f} | {fmt_mib(pre['private_bytes'])} | {fmt_mib(post['private_bytes'])} | "
                    f"{fmt_mib(gc['private_bytes']) if gc else 'n/a'} |"
                )
            # Per-planet per-rep breakdown (rep 1 cold z-mint vs reps 2+ recycled z)
            for p in planets:
                p_reps = sorted((rep, grp) for (prefix, pk, rep), grp in by_key.items() if prefix == "build" and pk == p and "pre_build" in grp and "post_build" in grp)
                if not p_reps:
                    continue
                for subset_label, subset in [
                    (f"{p} rep 1 (cold z-mint)", [g for rep, g in p_reps if rep == 1]),
                    (f"{p} reps 2..{max(rep for rep, _ in p_reps)} (recycled z, mean)", [g for rep, g in p_reps if rep > 1]),
                ]:
                    if not subset:
                        continue
                    pre_rss = statistics.mean(g["pre_build"]["rss_bytes"] for g in subset)
                    post_rss = statistics.mean(g["post_build"]["rss_bytes"] for g in subset)
                    td_rss = statistics.mean(g["post_teardown"]["rss_bytes"] for g in subset if "post_teardown" in g) if any("post_teardown" in g for g in subset) else None
                    gc_rss = statistics.mean(g["post_teardown_gc"]["rss_bytes"] for g in subset if "post_teardown_gc" in g) if any("post_teardown_gc" in g for g in subset) else None
                    pre_p = statistics.mean(g["pre_build"]["private_bytes"] for g in subset)
                    post_p = statistics.mean(g["post_build"]["private_bytes"] for g in subset)
                    gc_p = statistics.mean(g["post_teardown_gc"]["private_bytes"] for g in subset if "post_teardown_gc" in g) if any("post_teardown_gc" in g for g in subset) else None
                    d_bld = (post_rss - pre_rss) / (1024.0 ** 2)
                    d_ret = ((gc_rss if gc_rss is not None else post_rss) - pre_rss) / (1024.0 ** 2)
                    w(
                        f"| {eng} | {subset_label} | {fmt_mib(pre_rss)} | {fmt_mib(post_rss)} | "
                        f"{d_bld:+.1f} | {fmt_mib(td_rss)} | {fmt_mib(gc_rss)} | {d_ret:+.1f} | "
                        f"{fmt_mib(pre_p)} | {fmt_mib(post_p)} | {fmt_mib(gc_p)} |"
                    )

    # 6. Parity & turf-type count comparison
    if "dd" in engines and "rustdream" in engines:
        w("\n## Engine parity: build success, runtimes, seeds, and turf-type counts\n")
        w("| Mode | Planet | Rep | Seed | DD OK / RT | RD OK / RT | Noise seeds match | DD cave/surf tiles | RD cave/surf tiles | Turf overlap (%) | Top differing turf types |")
        w("|---|---|---:|---:|---|---|---|---|---|---:|---|")
        for mode in modes:
            rd_dd = runs.get(("dd", mode))
            rd_rs = runs.get(("rustdream", mode))
            if not rd_dd or not rd_rs:
                continue
            by_dd = {(b["planet"], b["rep"]): b for b in rd_dd["builds"] if not b.get("warmup")}
            by_rs = {(b["planet"], b["rep"]): b for b in rd_rs["builds"] if not b.get("warmup")}
            for p in planets:
                for rep in sorted({k[1] for k in set(by_dd) | set(by_rs) if k[0] == p}):
                    bd, br = by_dd.get((p, rep)), by_rs.get((p, rep))
                    if not bd or not br:
                        continue
                    td = bd.get("footprint", {}).get("turf_types", {})
                    tr = br.get("footprint", {}).get("turf_types", {})
                    all_t = set(td) | set(tr)
                    diffs = sorted(((abs(td.get(k, 0) - tr.get(k, 0)), k, td.get(k, 0), tr.get(k, 0)) for k in all_t), reverse=True)
                    l1 = sum(x[0] for x in diffs)
                    tot = max(bd.get("footprint", {}).get("tile_count", 1), 1)
                    overlap = 100.0 * (1.0 - (l1 / 2.0) / tot)
                    seeds_match = (
                        bd.get("height_seed") == br.get("height_seed")
                        and bd.get("humidity_seed") == br.get("humidity_seed")
                        and bd.get("heat_seed") == br.get("heat_seed")
                    )
                    def cave_surf(b: dict[str, Any]) -> str:
                        at = b.get("footprint", {}).get("area_types", {})
                        cave = sum(v for k, v in at.items() if "/cave" in k)
                        surf = sum(v for k, v in at.items() if "/planetoid/" in k and "/cave" not in k)
                        return f"{cave}/{surf}"
                    top_diff_str = "; ".join(f"`{k.removeprefix('/turf/')}`:{dv} vs {rv}" for _, k, dv, rv in diffs[:3] if dv != rv)
                    w(
                        f"| {mode} | {p} | {rep} | {bd.get('seed')} | "
                        f"{bd.get('loaded_ok')}/{bd.get('build_runtimes')} | "
                        f"{br.get('loaded_ok')}/{br.get('build_runtimes')} | "
                        f"{seeds_match} | {cave_surf(bd)} | {cave_surf(br)} | "
                        f"{overlap:.2f}% | {top_diff_str or 'identical'} |"
                    )

    # 7. RustDream terrain stage proc-level profile
    cap_dir = raw_root / f"rustdream_profile_capture_{profile_planet}"
    cap_json_path = cap_dir / "capture_analysis.json"
    if not cap_json_path.is_file() and cap_dir.is_dir():
        htmls = sorted(cap_dir.glob("terrain.*.html"))
        if htmls:
            cap_data = analyze_capture_html(htmls[-1], top_n=30)
            cap_json_path.write_text(json.dumps(cap_data, indent=2), encoding="utf-8")
    if cap_json_path.is_file():
        cap = json.loads(cap_json_path.read_text(encoding="utf-8"))
        w(f"\n## RustDream terrain stage proc-level profile (`{profile_planet}`, sampled capture)\n")
        w(f"- Capture file: `{Path(cap['html_file']).name}`, elapsed `{cap['elapsed_s']}s`, total samples `{cap['total_samples']}`, sampling stats `{cap['sampling']}`")
        ct_sub = cap["changeturf_subtree"]
        pbt_sub = cap["place_biome_turf_subtree"]
        w(f"- **`/turf/ChangeTurf` inclusive share:** **{ct_sub['pct_of_total']:.2f}%** of terrain stage ({ct_sub['samples']}/{cap['total_samples']} samples; self: {ct_sub['self_pct_of_total']:.2f}%)")
        w(f"- **`place_biome_turf` inclusive share (fast raw swap + ChangeTurf):** **{pbt_sub['pct_of_total']:.2f}%** of terrain stage ({pbt_sub['samples']}/{cap['total_samples']} samples)\n")

        w("### Top 30 procs by self time (leaf samples)\n")
        w("| # | Proc | Self samples | % of terrain |")
        w("|---:|---|---:|---:|")
        for idx, row in enumerate(cap["top_self"][:30], 1):
            w(f"| {idx} | `{row['proc']}` | {row['samples']} | {row['pct']:.2f}% |")

        w("\n### Top 30 procs by total (inclusive) time\n")
        w("| # | Proc | Inclusive samples | % of terrain |")
        w("|---:|---|---:|---:|")
        for idx, row in enumerate(cap["top_inclusive"][:30], 1):
            w(f"| {idx} | `{row['proc']}` | {row['samples']} | {row['pct']:.2f}% |")

        w("\n### Inside `/turf/ChangeTurf`: direct children & hottest descendants\n")
        w("| Proc (descendant of `/turf/ChangeTurf`) | Inclusive samples | % of terrain | % of ChangeTurf |")
        w("|---|---:|---:|---:|")
        for row in ct_sub["top_inclusive_descendants"][:20]:
            w(f"| `{row['proc']}` | {row['samples']} | {row['pct_of_total']:.2f}% | {row['pct_of_sub']:.2f}% |")

        w("\n### Inside `place_biome_turf`: direct children (fast raw swap vs ChangeTurf)\n")
        w("| Direct child of `place_biome_turf` | Samples | % of terrain | % of `place_biome_turf` |")
        w("|---|---:|---:|---:|")
        for row in pbt_sub["direct_children"][:15]:
            w(f"| `{row['proc']}` | {row['samples']} | {row['pct_of_total']:.2f}% | {row['pct_of_sub']:.2f}% |")

    pp_dir = raw_root / f"rustdream_profile_procs_{profile_planet}"
    pp_json_path = pp_dir / "profile_procs_analysis.json"
    if not pp_json_path.is_file() and (pp_dir / "stderr.log").is_file():
        pp_data = parse_profile_procs_stderr(pp_dir / "stderr.log", pp_dir / "profile_procs_meta.json")
        pp_json_path.write_text(json.dumps(pp_data, indent=2), encoding="utf-8")
    if pp_json_path.is_file():
        pp = json.loads(pp_json_path.read_text(encoding="utf-8"))
        w(f"\n## RustDream exact per-proc timings (`RUSTYOND_PROFILE_PROCS`, `{profile_planet}` terrain)\n")
        w(f"- Terrain duration under profiler: `{pp['meta'].get('terrain_dur_ms')} ms`, ChangeTurfs=`{pp['meta'].get('terrain_changeturfs')}`, raw swaps=`{pp['meta'].get('terrain_raw_swaps')}`, atoms=`{pp['meta'].get('terrain_atoms_created')}`; blocks summed: `{pp['selected_ticks']}`, self total: `{pp['total_self_ms']} ms`.\n")
        w("### Exact self time (top 20 reported by `RUSTYOND_PROFILE_PROCS`)\n")
        w("| # | Proc | Self (ms) | % self | Calls |")
        w("|---:|---|---:|---:|---:|")
        for idx, row in enumerate(pp["top_self"][:20], 1):
            w(f"| {idx} | `{row['proc']}` | {row['ms']:,.2f} | {row['pct']:.2f}% | {row['calls']:,} |")
        w("\n### Exact inclusive time (top 20 reported by `RUSTYOND_PROFILE_PROCS`)\n")
        w("| # | Proc | Inclusive (ms) | Calls |")
        w("|---:|---|---:|---:|")
        for idx, row in enumerate(pp["top_inclusive"][:20], 1):
            w(f"| {idx} | `{row['proc']}` | {row['ms']:,.2f} | {row['calls']:,} |")

    return "\n".join(lines) + "\n"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT_DIR)
    ap.add_argument("--engines", default=",".join(DEFAULT_ENGINES))
    ap.add_argument("--modes", default=",".join(DEFAULT_MODES))
    ap.add_argument("--planets", default=",".join(DEFAULT_PLANETS))
    ap.add_argument("--profile-planet", default="lava")
    ap.add_argument("--write", type=Path, default=None)
    args = ap.parse_args()

    md = render_tables(
        args.out.resolve(),
        [x.strip() for x in args.engines.split(",") if x.strip()],
        [x.strip() for x in args.modes.split(",") if x.strip()],
        [x.strip() for x in args.planets.split(",") if x.strip()],
        args.profile_planet,
    )
    if args.write:
        args.write.write_text(md, encoding="utf-8")
        print(f"Wrote {args.write}")
    else:
        print(md)
    return 0


if __name__ == "__main__":
    sys.exit(main())
