"""Reduce a connected survey run. Client and game share the same host UTC clock."""
import argparse
from bisect import bisect_right
from collections import defaultdict
import json
from math import ceil
from pathlib import Path


def distribution(values):
    values = sorted(v for v in values if v is not None)
    if not values:
        return {"n": 0}
    return {"n": len(values), **{key: round(values[ceil(p * len(values)) - 1], 3)
            for key, p in (("p50", .5), ("p95", .95), ("p99", .99), ("max", 1))}}


def summarize(folder):
    def rows(name):
        return json.loads((folder / name).read_bytes())

    def lines(name):
        with (folder / name).open(encoding="utf-8-sig") as stream:
            return [json.loads(line) for line in stream if line.strip()]

    summary = rows("summary.json")
    if not summary.get("complete") or summary.get("error"):
        raise ValueError(f"Incomplete course: {summary.get('error')}")
    marks = [dict(m["detail"], wt=m["wt"]) for m in lines("marks.ndjson") if m["label"] == "response"]
    boundaries = [int(m["unix_ms"]) for m in marks]
    if boundaries != sorted(boundaries) or not marks or marks[-1]["phase"] != "done":
        raise ValueError("Survey phase boundaries missing or out of order")

    # SStime_track fires every ten game seconds. A short build can begin and
    # end between its readings. Also compute the same drift ratio on its own
    # boundaries, where simulation duration is quantized to a game tick.
    window_dilation = {}
    for left, right in zip(marks, marks[1:]):
        sim_ms = (right["wt"] - left["wt"]) * 100
        if sim_ms > 0:
            wall_ms = int(right["unix_ms"]) - int(left["unix_ms"])
            window_dilation[left["target"], left["phase"]] = max(0, 100 * (wall_ms / sim_ms - 1))

    def phase(stamp):
        index = bisect_right(boundaries, stamp) - 1
        if index >= 0 and marks[index]["phase"] != "done":
            return marks[index]["target"], marks[index]["phase"]

    sent = defaultdict(list)
    by_phase = defaultdict(lambda: {"ticks": [], "inputs": [], "matched": [], "ambiguous": 0, "unmatched_dispatch": 0})
    for row in lines("client.ndjson"):
        if row["event"] != "walk_input":
            continue
        stamp = row["sent_ms"]
        sent[row["slot"]].append(row)
        key = phase(stamp)
        if key:
            by_phase[key]["inputs"].append(row)
    if not sent:
        raise ValueError("No instrumented walk inputs")

    # Every attempted /client/Move is observed, including blocked steps. Consume
    # input in wire order per slot. If two repetitions of the same direction
    # are eligible, do not invent a latency. The next unmatched direction
    # re-establishes alignment. Exclude sends before the observation window.
    cursors = defaultdict(int)
    for row in sorted(rows("response_moves.json"), key=lambda m: int(m["dispatch_ms"])):
        slot = row["slot"]
        arrivals = sent[slot]
        dispatch = int(row["dispatch_ms"])
        begin = cursors[slot]
        while begin < len(arrivals) and arrivals[begin]["sent_ms"] < boundaries[0]:
            begin += 1
        choices = []
        for i in range(begin, len(arrivals)):
            if arrivals[i]["sent_ms"] > dispatch:
                break
            if arrivals[i]["dir"] == row["dir"]:
                choices.append(i)
        group = by_phase[(row["target"], row["phase"])]
        if len(choices) != 1:
            group["ambiguous" if choices else "unmatched_dispatch"] += 1
            if choices:
                cursors[slot] = choices[-1] + 1
            continue
        idx = choices[0]
        cursors[slot] = idx + 1
        stamp = arrivals[idx]["sent_ms"]
        key = phase(stamp)
        if key:
            finish = int(row["complete_ms"])
            by_phase[key]["matched"].append(dict(slot=slot, dir=row["dir"], sent_ms=stamp, dispatch_ms=dispatch,
                                                  complete_ms=finish, latency_ms=finish-stamp, moved=bool(row["moved"])))
    for tick in rows("response_ticks.json"):
        if tick["phase"]:
            by_phase[(tick["target"], tick["phase"])]["ticks"].append(tick)
    phases = []
    steps = []
    for (target, name), group in by_phase.items():
        matches = group["matched"]
        steps.extend(dict(target=target, phase=name, **m) for m in matches)
        ticks = group["ticks"]
        per_stage = defaultdict(list)
        for tick in ticks:
            per_stage[tick["stage"] or name].append(tick["planet_ms"])
        late = [v["max_late_ticks"] for v in ticks if v["dispatches"]]
        phases.append(dict(target=target, phase=name, ticks=len(ticks), sent=len(group["inputs"]),
                           matched=len(matches), moved=sum(m["moved"] for m in matches),
                           unmatched_dispatch=group["unmatched_dispatch"], ambiguous=group["ambiguous"],
                           move_ms=distribution(m["latency_ms"] for m in matches if m["moved"]),
                           dispatch_ms=distribution(m["dispatch_ms"]-m["sent_ms"] for m in matches),
                           mc_absent=sum(v["mc_start"] is None for v in ticks),
                           backlog_ticks=sum(bool(v["queue_remaining"]) for v in ticks),
                           max_late_ticks=distribution(late),
                           tdil_updates=len({v["tdil_sample_wt"] for v in ticks}),
                           window_tdil_pct=window_dilation.get((target,name)),
                           band_ms=distribution(v.get("band_ms") for v in ticks),
                           bands=sum(v.get("bands", 0) for v in ticks),
                           planet_ms_by_stage={s: distribution(v) for s,v in per_stage.items()},
                           **{k: distribution(v[k] for v in ticks) for k in (
                               "wall_ms", "cpu", "map_cpu", "tick_usage", "mc_start", "mc_end", "sleep_delta",
                               "tick_drift", "tdil", "planet_ms")}))
    (folder / "response_steps.json").write_text(json.dumps(steps), encoding="utf-8")
    return {"players": summary["expected_players"], "init_ms": summary["subsystem_init_total_ms"],
            "surveys": summary["surveys"], "phases": phases}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    args = parser.parse_args()
    print(json.dumps(summarize(args.folder), indent=2))

