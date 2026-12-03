"""Build a small DME from this checkout's actual JPS, heap and passability procs.

Pass a scratch directory. Compile the resulting path_probe.dme with DM and run
it on RustDream with RUSTYOND_BRIDGE=1 and --jobs 0, 1 and 8.
"""
from pathlib import Path
import sys


HERE = Path(__file__).resolve().parent
GAME = HERE.parents[2]


def definition(source, name):
    lines = (GAME / source).read_text(encoding="utf-8-sig").splitlines()
    first = next(i for i, line in enumerate(lines) if line.startswith(name + "("))
    last = first + 1
    while last < len(lines) and (
        not lines[last].strip() or lines[last].startswith(("\t", " ", "#if", "#else", "#endif"))
    ):
        last += 1
    return "\n".join(lines[first:last])


def main(output):
    parts = [(HERE / "fixture.dm").read_text(encoding="utf-8")]
    for source in ("code/__DEFINES/path.dm", "code/__HELPERS/heap.dm", "code/__HELPERS/paths/jps.dm"):
        parts.append((GAME / source).read_text(encoding="utf-8-sig"))
    for source, names in (
        ("code/__HELPERS/paths/path.dm", ["/turf/proc/LinkBlockedWithAccess", "/proc/remove_diagonals", "/proc/remove_clunky_diagonals",
                                        "/datum/pathfind/Destroy", "/datum/pathfind/proc/hand_back",
                                        "/datum/pathfind/proc/early_exit", "/datum/pathfind/proc/finished"]),
        ("code/controllers/subsystem/pathfinder.dm", ["/datum/controller/subsystem/pathfinder/fire"]),
        ("code/__HELPERS/spatial_info.dm", ["/proc/get_dist_euclidean", "/proc/diagonally_blocked"]),
        ("code/game/turfs/turf.dm", ["/turf/proc/is_blocked_turf"]),
        ("code/game/atom/_atom.dm", ["/atom/proc/CanAStarPass"]),
        ("voidcrew/modules/rustdream/level_path.dm", ["/datum/controller/subsystem/pathfinder/fire", "/datum/pathfind/jps/proc/rd_take_path"]),
    ):
        parts.extend(definition(source, name) for name in names)
    parts.append((HERE / "cases.dm").read_text(encoding="utf-8"))
    output.mkdir(parents=True, exist_ok=True)
    (output / "path_probe.dme").write_text("\n\n".join(parts), encoding="utf-8")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
