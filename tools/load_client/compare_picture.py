"""Compare one viewport_tour's DM truth and received frames at each named marker.

python tools/load_client/compare_picture.py RUN --out differences.ndjson
Prints one summary per marker. The output file lists every differing coordinate
or screen member. Returns 2 for incomplete captures, 1 for differences, 0 for a
matched observation. DM refs and wire IDs belong to separate namespaces.
"""
import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path


def markers(path):
    with path.open(encoding="utf-8-sig") as source:
        for line in source:
            if line.strip():
                yield json.loads(line)


def label(atom):
    # Raw appearance names retain BYOND's \proper / \improper prefixes.
    # The receiver exposes the invalid UTF-8 FF byte as U+FFFD.
    name = atom.get("name") or ""
    if name.startswith(("\ufffd\x15", "\ufffd\x16")):
        name = name[2:]
    return name, atom.get("icon_state") or ""


def compare(truth, wire, emit):
    counts = Counter()
    eye_proxies = 0
    marker = truth["marker"]
    definitions = wire["appearances"]
    visual_records = {(item["kind"], item["ref"]): item for item in wire.get("vis_records", [])}

    def issue(kind, where=None, **detail):
        counts[kind] += 1
        emit(dict(marker=marker, kind=kind, where=where, **detail))

    def look(item):
        return definitions.get(str(item.get("appearance")))

    def lower_turf(cell, coord):
        pending = list(cell["vis_contents"])
        for atom in cell["movables"]:
            pending.extend(atom.get("vis_contents", []))
        visited = set()
        while pending:
            child = pending.pop()
            key = child["kind"], child["ref"]
            if key in visited:
                continue
            visited.add(key)
            if child.get("coord") == coord:
                return child
            if key in visual_records:
                pending.extend(visual_records[key]["vis_contents"])
        return None

    def differences(expected, received):
        # A filtered tail might not decode; omit that field rather than
        # allowing a null plane to impersonate a valid plane.
        result = {}
        for dm, raw in (("plane", "plane"), ("layer", "layer"), ("dir", "dir"),
                        ("overlays", "overlay_count"), ("underlays", "underlay_count")):
            if received.get(raw) is None:
                continue
            a, b = expected.get(dm), received[raw]
            if dm == "layer" and a is not None:
                # The writer collapses negative layers to -1. Game json_encode
                # rounds the remaining single-precision values to six digits.
                a, b = format(-1 if a < 0 else a, ".6g"), format(b, ".6g")
            if a != b:
                result[dm] = [expected.get(dm), received[raw]]
        if label(expected) != label(received):
            result["name_and_state"] = [label(expected), label(received)]
        return result

    def children(expected, received, where):
        keyed = defaultdict(list)
        for entry in received:
            pos = entry.get("coord")
            body = look(entry)
            key = ("turf", *pos) if pos else ("atom", *label(body or {}))
            keyed[key].append(entry)
        unmatched = []
        for child in expected:
            pos = child.get("coord")
            key = ("turf", *pos) if pos else ("atom", *label(child))
            exact = next((i for i, entry in enumerate(keyed[key])
                          if look(entry) is not None and not differences(child, look(entry))), None)
            if exact is not None:
                keyed[key].pop(exact)
            else:
                unmatched.append((key, child))
        for key, child in unmatched:
            if not keyed[key]:
                issue("vis_child_unmatched_dm", where, dm=child)
                continue
            entry = keyed[key].pop()
            body = look(entry)
            if body is None:
                issue("vis_child_undefined_body", where, dm=child, wire=entry)
            elif fields := differences(child, body):
                issue("vis_child_fields", where, dm_ref=child["ref"], wire_ref=entry["ref"], differences=fields)
        for bucket in keyed.values():
            for entry in bucket:
                issue("vis_child_unmatched_wire", where, wire=entry)

    def check_children(atom, entry, where):
        if "vis_contents" in atom:
            children(atom["vis_contents"], entry["vis_contents"], [where, atom["ref"]])

    def members(expected, received, where, kind, turf_id=None):
        nonlocal eye_proxies
        by_label = defaultdict(list)
        for entry in received:
            body = look(entry)
            if body is None:
                issue(kind + "_undefined_body", where, wire=entry)
            else:
                by_label[label(body)].append((entry, body))
        # Some HUD objects have the same name and state. Prefer an exact
        # profile within each multiset before assigning discrepancies.
        remaining = []
        for atom in expected:
            options = by_label[label(atom)]
            match = next((i for i, (_, body) in enumerate(options)
                          if not differences(atom, body)), None)
            if match is None:
                remaining.append(atom)
            else:
                entry, _ = options.pop(match)
                check_children(atom, entry, where)
        for atom in remaining:
            options = by_label[label(atom)]
            if options:
                entry, body = options.pop()
                issue(kind + "_fields", where, dm_ref=atom["ref"], dm_type=atom["type"],
                      wire_ref=entry["ref"], differences=differences(atom, body))
                check_children(atom, entry, where)
            else:
                hidden = (kind == "movable" and
                          (not atom["in_view"] or atom["invisibility"] > truth["see_invisible"]))
                issue(kind + ("_outside_dm_sight" if hidden else "_unmatched_dm"),
                      where, dm=atom)
        for options in by_label.values():
            for entry, body in options:
                # The protocol places its private player binding at a remote
                # eye. A turf eye can carry exactly that turf's look there.
                if (kind == "movable" and wire.get("explicit_eye") is True
                        and wire.get("self_ref") is not None and entry["kind"] == 3
                        and entry["ref"] == wire["self_ref"] and turf_id is not None
                        and entry["appearance"] == turf_id
                        and list(where) == truth["eye"] == wire["eye"]):
                    eye_proxies += 1
                    continue
                issue(kind + "_unmatched_wire", where, wire=entry, label=label(body))

    if wire.get("decode_errors"):
        issue("decode_errors", errors=wire["decode_errors"])
    if truth["eye"] != wire["eye"] or truth["size"] != wire["view"]:
        issue("viewport", dm_eye=truth["eye"], wire_eye=wire["eye"],
              dm_size=truth["size"], wire_size=wire["view"])
    cells = {(cell["x"], cell["y"], cell["z"]): cell for cell in wire["cells"] if cell["in_bounds"]}
    expected_cells = 0
    for cell in truth["cells"]:
        if not cell["in_bounds"]:
            continue
        expected_cells += 1
        pos = (cell["x"], cell["y"], cell["z"])
        shown = cells.pop(pos, None)
        if shown is None:
            issue("coordinate_absent", pos, dm_type=cell["appearance"]["type"])
            continue
        body = look(shown)
        if body is None:
            issue("turf_none" if shown.get("appearance_id") is None else "turf_undefined_body",
                  pos, dm_type=cell["appearance"]["type"], in_view=cell["in_view"],
                  wire_id=shown.get("appearance_id"))
        else:
            fields = differences(cell["appearance"], body)
            if fields:
                issue("turf_fields", pos, differences=fields, wire_id=shown["appearance"],
                      dm_type=cell["appearance"]["type"])
        if cell.get("openspace") and cell.get("below"):
            if not cell.get("below_mimic"):
                issue("mimic_absent_in_dm", pos, dm_below=cell["below"]["coord"])
            else:
                # GET_TURF_BELOW can follow a reservation between arbitrary
                # coordinates. Read its actual target from the DM snapshot.
                below = lower_turf(shown, cell["below"]["coord"])
                if below is None or look(below) is None:
                    issue("mimic_missing" if below is None else "mimic_undefined_body",
                          pos, dm_below=cell["below"]["coord"])
        children(cell["vis_contents"], shown["vis_contents"], pos)
        matching_turf = shown["appearance"] if body and not differences(cell["appearance"], body) else None
        members(cell["movables"], shown["movables"], pos, "movable", turf_id=matching_turf)
    for pos in cells:
        issue("wire_only_coordinate", pos)
    members(truth["screen"], wire["screen"], "screen", "screen")
    return dict(marker=marker, cells=expected_cells, wire_missing=wire["missing_cells"],
                screens=len(truth["screen"]), wire_screens=len(wire["screen"]),
                eye_control_records=eye_proxies, differences=dict(counts))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    from itertools import zip_longest
    result = 0
    seen = set()
    with args.out.open("w", encoding="utf-8") as output:
        def emit(row):
            output.write(json.dumps(row, separators=(",", ":")) + "\n")

        for dm, wire in zip_longest(markers(args.run / "truth.ndjson"), markers(args.run / "picture.ndjson")):
            dm_tag = dm and dm["marker"]
            wire_tag = wire and wire["marker"]
            if dm_tag != wire_tag or dm_tag in seen:
                emit(dict(kind="marker_order", dm=dm_tag, wire=wire_tag))
                print(f"Missing, reordered or duplicated marker: DM={dm_tag} wire={wire_tag}")
                result = 2
                continue
            seen.add(dm_tag)
            row = compare(dm, wire, emit)
            print(json.dumps(row, separators=(",", ":")))
            if wire.get("decode_errors"):
                result = 2
            elif any(kind != "movable_outside_dm_sight" for kind in row["differences"]):
                result = max(1, result)
    return result if seen else 2


if __name__ == "__main__":
    raise SystemExit(main())
