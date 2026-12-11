#ifdef RUSTDREAM_BENCH
/**
 * Unloads a planet while one of its late ruin stamps is part way through, with every tick kept
 * busy by the synthetic background load, and counts what icon smoothing does afterwards.
 *
 * Job keys: planets (first key), reps (cancelled builds, each on its own seed), base_seed, zone_band,
 * background_load_ms, smooth_trigger ("init": the stamp is initializing its atoms; "created": its
 * atoms exist and none is initialized yet), smooth_min_raw, smooth_min_ready, smooth_final (build
 * the first seed again to the end and write every ruin tile), smooth_trace (rows for the rectangle
 * of each cancelled stamp; needs tools/rustdream_bench/smooth_trace.dm compiled in).
 */
/datum/controller/subsystem/rustdream_bench
	/// Rectangles (low x, low y, high x, high y, z) being traced. Null while tracing is off.
	var/list/smooth_watch

/datum/controller/subsystem/rustdream_bench/proc/smooth_mark(event, list/detail)
	var/list/row = list("event" = event, "ms" = rustg_time_milliseconds("ruin_unload_smooth"), "wt" = world.time, "detail" = detail)
	rustg_file_append("[json_encode(row)]\n", "[out_dir]/smooth_trace.ndjson")

/// How many smoothing atoms on a rectangle have been initialized, and how many never were.
/datum/controller/subsystem/rustdream_bench/proc/smooth_census(low_x, low_y, high_x, high_y, z)
	var/ready = 0
	var/raw = 0
	for(var/turf/tile as anything in block(locate(low_x, low_y, z), locate(high_x, high_y, z)))
		if(tile.smoothing_flags & USES_SMOOTHING)
			if(tile.flags_1 & INITIALIZED_1)
				ready++
			else
				raw++
		for(var/atom/movable/thing as anything in tile)
			if(!(thing.smoothing_flags & USES_SMOOTHING))
				continue
			if(thing.flags_1 & INITIALIZED_1)
				ready++
			else
				raw++
	return list(ready, raw)

/datum/controller/subsystem/rustdream_bench/proc/smooth_wait_unloaded(obj/structure/overmap/planet/site, limit = 10 MINUTES)
	var/deadline = world.time + limit
	while((site.loaded || site.mapzone || site.unloading) && world.time < deadline)
		sleep(world.tick_lag)
	return !site.loaded && !site.mapzone && !site.unloading

/// One build of `seed`, unloaded as soon as a late stamp reaches the wanted state.
/// A runtime in the build or the unload must end only its own proc, so nothing here is in a try block.
/datum/controller/subsystem/rustdream_bench/proc/smooth_cancel_cycle(obj/structure/overmap/planet/site, seed, list/job)
	var/trigger = job["smooth_trigger"] || "init"
	var/min_raw = isnum(job["smooth_min_raw"]) ? job["smooth_min_raw"] : 8
	var/min_ready = isnum(job["smooth_min_ready"]) ? job["smooth_min_ready"] : 8
	var/list/row = list("seed" = seed)
	var/runtimes_before = GLOB.total_runtimes
	site.worldgen_seed = seed
	var/started = rustg_time_milliseconds("ruin_unload_smooth")
	var/problem = site.load_level()
	row["ready_ms"] = rustg_time_milliseconds("ruin_unload_smooth") - started
	if(problem || !site.loaded || !site.footprint)
		row["error"] = "Could not load [site.name]: [problem]"
		return row
	site.cancel_despawn_timer()
	row["planned_ruins"] = site.rd_planned_ruins
	row["deferred_ruins"] = site.rd_deferred_at_ready
	var/datum/rd_ruin_site/watched
	var/peak_raw = 0
	var/stamps_seen = 0
	var/list/watch_rect
	var/deadline = world.time + 15 MINUTES
	while(site.rd_build && world.time < deadline)
		var/datum/rd_planet_plan/plan = site.rd_build
		var/datum/rd_ruin_site/placement = plan.late_running ? plan.active_ruin : null
		if(placement)
			var/turf/corner = placement.corner
			var/high_x = corner.x + placement.ruin.width - 1
			var/high_y = corner.y + placement.ruin.height - 1
			if(placement != watched)
				watched = placement
				peak_raw = 0
				stamps_seen++
			var/list/census = smooth_census(corner.x, corner.y, high_x, high_y, corner.z)
			peak_raw = max(peak_raw, census[2])
			var/initializing = !!length(plan.template_loads)
			var/hit = FALSE
			if(initializing)
				hit = trigger == "init" && census[2] >= min_raw && peak_raw - census[2] >= min_ready
			else
				hit = trigger == "created" && census[2] >= min_raw
			if(hit)
				watch_rect = list(corner.x, corner.y, high_x, high_y, corner.z)
				row["stamp"] = list("name" = placement.ruin.name, "map" = placement.ruin.mappath, "rect" = watch_rect,
					"initializing" = initializing, "ready_smoothers" = census[1], "raw_smoothers" = census[2], "peak_raw" = peak_raw)
				break
		sleep(world.tick_lag)
	row["stamps_seen"] = stamps_seen
	row["fired"] = !!watch_rect
	row["pending_at_unload"] = length(site.rd_build?.pending_ruins)
	if(watch_rect && job["smooth_trace"])
		LAZYADD(smooth_watch, list(watch_rect))
	smooth_mark("unload", row)
	started = rustg_time_milliseconds("ruin_unload_smooth")
	site.unload_level()
	row["unloaded"] = smooth_wait_unloaded(site)
	row["unload_ms"] = rustg_time_milliseconds("ruin_unload_smooth") - started
	// Whatever the unload queued is smoothed or dropped within a few ticks of its end.
	sleep(3 SECONDS)
	smooth_watch = null
	row["runtimes"] = GLOB.total_runtimes - runtimes_before
	row["queued_after"] = length(SSicon_smooth.smooth_queue) + length(SSicon_smooth.deferred)
	smooth_mark("cycle", row)
	return row

/// Builds `seed` to the end, late ruins included, and writes every tile of every ruin with a one-tile border.
/datum/controller/subsystem/rustdream_bench/proc/smooth_full_build(obj/structure/overmap/planet/site, seed)
	var/list/row = list("seed" = seed)
	var/runtimes_before = GLOB.total_runtimes
	site.worldgen_seed = seed
	var/started = rustg_time_milliseconds("ruin_unload_smooth")
	var/problem = site.load_level()
	row["ready_ms"] = rustg_time_milliseconds("ruin_unload_smooth") - started
	if(problem || !site.loaded || !site.footprint)
		row["error"] = "Could not load [site.name]: [problem]"
		return row
	site.cancel_despawn_timer()
	row["planned_ruins"] = site.rd_planned_ruins
	row["deferred_ruins"] = site.rd_deferred_at_ready
	var/left = length(site.rd_build?.pending_ruins)
	var/deadline = world.time + 5 MINUTES
	while(site.rd_build && world.time < deadline)
		sleep(world.tick_lag)
		var/pending = length(site.rd_build?.pending_ruins)
		if(pending < left)
			left = pending
			deadline = world.time + 5 MINUTES
	row["ruins_ms"] = rustg_time_milliseconds("ruin_unload_smooth") - started
	row["stamped_ruins"] = site.rd_stamped_ruins
	if(site.rd_build)
		row["error"] = "Late ruins stalled with [left] left"
		return row
	deadline = world.time + 2 MINUTES
	while((length(SSicon_smooth.smooth_queue) || length(SSicon_smooth.deferred) || length(SSicon_smooth.deferred_by_source)) && world.time < deadline)
		sleep(world.tick_lag)
	sleep(2 SECONDS)
	row["queued_at_dump"] = length(SSicon_smooth.smooth_queue) + length(SSicon_smooth.deferred)
	row["held_at_dump"] = length(SSicon_smooth.deferred_by_source)

	var/path = "[out_dir]/ruin_tiles.txt"
	fdel(path)
	var/list/layers = site.footprint.get_stack_footprints()
	var/list/lines = list()
	var/ruins = 0
	var/tiles = 0
	var/smoothers = 0
	for(var/obj/effect/landmark/ruin/marker as anything in GLOB.ruin_landmarks)
		var/turf/center = get_turf(marker)
		var/datum/map_template/ruin/ruin = marker.ruin_template
		var/depth = 0
		var/datum/map_footprint/layer
		for(var/i in 1 to length(layers))
			var/datum/map_footprint/candidate = layers[i]
			if(center && candidate.contains_turf(center))
				depth = i
				layer = candidate
				break
		if(!layer || !ruin)
			continue
		ruins++
		var/low_x = center.x - round(ruin.width / 2)
		var/low_y = center.y - round(ruin.height / 2)
		lines += "R|[depth]|[low_x - layer.low_x]|[low_y - layer.low_y]|[ruin.width]|[ruin.height]|[ruin.mappath]"
		for(var/turf/tile as anything in block(locate(max(layer.low_x, low_x - 1), max(layer.low_y, low_y - 1), center.z), \
			locate(min(layer.high_x, low_x + ruin.width), min(layer.high_y, low_y + ruin.height), center.z)))
			var/where = "[depth]|[tile.x - layer.low_x]|[tile.y - layer.low_y]"
			var/smooths = !!(tile.smoothing_flags & USES_SMOOTHING)
			tiles++
			smoothers += smooths
			lines += "T|[where]|[smooths]|[tile.type]|[tile.icon_state]|[tile.smoothing_junction]|[!!(tile.flags_1 & INITIALIZED_1)]"
			for(var/atom/movable/thing as anything in tile)
				if(!(thing.smoothing_flags & USES_SMOOTHING))
					continue
				smoothers++
				lines += "M|[where]|1|[thing.type]|[thing.icon_state]|[thing.smoothing_junction]|[!!(thing.flags_1 & INITIALIZED_1)]"
			if(length(lines) >= 2000)
				rustg_file_append("[jointext(lines, "\n")]\n", path)
				lines.Cut()
				sleep(world.tick_lag)
	if(length(lines))
		rustg_file_append("[jointext(lines, "\n")]\n", path)
	row["dumped_ruins"] = ruins
	row["dumped_tiles"] = tiles
	row["dumped_smoothers"] = smoothers
	row["runtimes_before_unload"] = GLOB.total_runtimes - runtimes_before
	started = rustg_time_milliseconds("ruin_unload_smooth")
	site.unload_level()
	row["unloaded"] = smooth_wait_unloaded(site)
	row["unload_ms"] = rustg_time_milliseconds("ruin_unload_smooth") - started
	sleep(3 SECONDS)
	row["runtimes"] = GLOB.total_runtimes - runtimes_before
	smooth_mark("full_build", row)
	return row

/datum/controller/subsystem/rustdream_bench/proc/run_ruin_unload_smooth()
	rustg_time_reset("ruin_unload_smooth")
	var/init_runtimes = GLOB.total_runtimes
	var/list/job = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
	var/list/cycles = list()
	var/list/report = list("mode" = mode, "run_id" = run_id, "planet" = planets[1], "base_seed" = base_seed,
		"background_load_ms" = background_load_ms, "trigger" = job["smooth_trigger"] || "init",
		"subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()),
		"log_directory" = GLOB.log_directory, "tick_lag" = world.tick_lag, "cycles" = cycles)
	tg_register_extra_planets()
	var/obj/structure/overmap/planet/planet_type = tg_resolve_planet_type(planets[1])
	var/datum/overmap/planet/contact_type = planet_type ? initial(planet_type.planet) : null
	var/datum/planet/template_type = contact_type ? initial(contact_type.planet_template) : null
	if(!template_type)
		report["error"] = "Unknown planet [planets[1]]"
	else if(initial(template_type.planet_size) == PLANET_LARGE_SIZE && !SSmapping.rd_original_maxx && !SSmapping.rd_enable_large_planet())
		report["error"] = "Could not enable large planets"
	if(!report["error"])
		sleep(5 SECONDS)
		if(background_load_ms)
			SSrd_background_load.demand_ms = background_load_ms
			SSrd_background_load.wait = world.tick_lag
			SSrd_background_load.can_fire = TRUE
		var/obj/structure/overmap/planet/site = new planet_type(SSovermap.get_unused_overmap_square())
		site.zone_band = zone_band
		site.apply_planet_identity()
		site.rd_defer_ruins = TRUE
		report["planet_type"] = "[planet_type]"
		report["planet_size"] = initial(template_type.planet_size)
		for(var/rep in 1 to reps)
			var/list/row = smooth_cancel_cycle(site, base_seed + rep, job)
			cycles += list(row)
			if(row["error"] || !row["unloaded"])
				report["error"] = row["error"] || "Seed [base_seed + rep] did not unload"
				break
		if(job["smooth_final"] && !report["error"])
			var/list/full = smooth_full_build(site, base_seed + 1)
			report["final"] = full
			if(full["error"] || !full["unloaded"])
				report["error"] = full["error"] || "The full build did not unload"
	var/fired = 0
	for(var/list/row as anything in cycles)
		fired += row["fired"]
	report["fired"] = fired
	report["new_runtimes"] = GLOB.total_runtimes - init_runtimes
	report["passed"] = !report["error"]
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("rustdream_bench: ruin_unload_smooth fired=[fired]/[length(cycles)] new_rt=[report["new_runtimes"]] error=[report["error"]]")
	sleep(5)
	shutdown()
#endif
