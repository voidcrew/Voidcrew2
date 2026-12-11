// Appended to the bench DME by a diagnostic build only (the include argument of compile_bench_dmb).
// For the rectangles in SSrustdream_bench.smooth_watch it records which structure's deletion queued
// a smoother, and what each neighbour of a smoother looked like at the moment it was smoothed.
#ifdef RUSTDREAM_BENCH
GLOBAL_DATUM(rd_smooth_destroying, /obj/structure)

/datum/controller/subsystem/rustdream_bench/proc/smooth_watched(atom/subject)
	var/turf/tile = get_turf(subject)
	if(!tile)
		return FALSE
	for(var/list/rect as anything in smooth_watch)
		if(tile.z == rect[5] && tile.x >= rect[1] - 1 && tile.x <= rect[3] + 1 && tile.y >= rect[2] - 1 && tile.y <= rect[4] + 1)
			return TRUE
	return FALSE

/datum/controller/subsystem/rustdream_bench/proc/smooth_describe(atom/subject)
	if(!subject)
		return null
	var/turf/tile = get_turf(subject)
	var/groups = subject.smoothing_groups
	return list("type" = "[subject.type]", "at" = tile ? list(tile.x, tile.y, tile.z) : null,
		"initialized" = !!(subject.flags_1 & INITIALIZED_1), "deleted" = !!QDELETED(subject),
		"groups" = istext(groups) ? "text [groups]" : (islist(groups) ? "list" : "none"))

/// The neighbours bitmask_smooth() reads, in its own order, that still carry unparsed groups.
/datum/controller/subsystem/rustdream_bench/proc/smooth_raw_neighbours(atom/subject)
	var/list/found = list()
	var/reads_objects = !!(subject.smoothing_flags & SMOOTH_OBJ)
	for(var/direction in list(NORTH, SOUTH, EAST, WEST, NORTHWEST, NORTHEAST, SOUTHWEST, SOUTHEAST))
		var/turf/neighbor = get_step(subject, direction)
		if(!neighbor)
			continue
		if(istext(neighbor.smoothing_groups))
			found += list(list("dir" = dir2text(direction), "atom" = smooth_describe(neighbor)))
		if(!reads_objects)
			continue
		for(var/atom/movable/thing as anything in neighbor)
			if(thing.anchored && istext(thing.smoothing_groups))
				found += list(list("dir" = dir2text(direction), "atom" = smooth_describe(thing)))
	return found

/obj/structure/Destroy(force)
	var/datum/controller/subsystem/rustdream_bench/bench = SSrustdream_bench
	if(!bench?.smooth_watch || !(smoothing_flags & USES_SMOOTHING) || !bench.smooth_watched(src))
		return ..()
	var/obj/structure/outer = GLOB.rd_smooth_destroying
	GLOB.rd_smooth_destroying = src
	. = ..()
	GLOB.rd_smooth_destroying = outer

/datum/controller/subsystem/icon_smooth/add_to_queue(atom/thing)
	var/datum/controller/subsystem/rustdream_bench/bench = SSrustdream_bench
	if(bench?.smooth_watch && !(thing.smoothing_flags & SMOOTH_QUEUED) && bench.smooth_watched(thing))
		bench.smooth_mark("queued", list("atom" = bench.smooth_describe(thing), "by_deletion_of" = bench.smooth_describe(GLOB.rd_smooth_destroying),
			"raw_neighbours" = length(bench.smooth_raw_neighbours(thing))))
	return ..()

/atom/smooth_icon()
	var/datum/controller/subsystem/rustdream_bench/bench = SSrustdream_bench
	if(bench?.smooth_watch && !QDELETED(src) && z && bench.smooth_watched(src))
		var/list/raw = bench.smooth_raw_neighbours(src)
		if(length(raw))
			bench.smooth_mark("smoothed_against_raw", list("atom" = bench.smooth_describe(src), "icon_state" = icon_state,
				"runtimes_before" = GLOB.total_runtimes, "raw" = raw))
	return ..()
#endif
