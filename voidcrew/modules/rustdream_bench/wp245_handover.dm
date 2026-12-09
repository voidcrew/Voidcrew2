#ifdef RUSTDREAM_BENCH
/**
 * WP-245: what a built planet level is tied to, and the hand-over spike.
 *
 * Bench builds only. `wp245_ties` builds real planets through load_level() in a playing round
 * and asks the engine (`rd_ho_mark` / `rd_ho_census`) what the built level owns, what it
 * references that existed before the build, and what outside the level references it.
 */

/datum/controller/master/OnConfigLoad()
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job) && findtext("[job["mode"]]", "wp245_") == 1)
			CONFIG_SET(number/rustdream_native_lighting, 1)
			CONFIG_SET(flag/rustdream_checked_unload, TRUE)
			CONFIG_SET(flag/rustdream_recipe_planets, TRUE)
			CONFIG_SET(flag/enable_stacked_planets, TRUE)
			CONFIG_SET(string/tts_http_url, "")
	return ..()

/// One rectangle per plane of the planet: list(x, y, z, width, height).
/datum/controller/subsystem/rustdream_bench/proc/wp245_rects(obj/structure/overmap/planet/target)
	var/list/rects = list()
	for(var/datum/map_footprint/layer as anything in target.footprint?.get_stack_footprints())
		if(!layer.z_value || isnull(layer.low_x))
			continue
		rects += list(list(layer.low_x, layer.low_y, layer.z_value, layer.high_x - layer.low_x + 1, layer.high_y - layer.low_y + 1))
	return rects

/// Waits until smoothing, air rebuilds and native lighting have nothing queued for two ticks.
/datum/controller/subsystem/rustdream_bench/proc/wp245_settle(cap = 2 MINUTES)
	var/start = world.time
	var/idle = 0
	while(world.time < start + cap)
		var/busy = length(SSicon_smooth.smooth_queue) || length(SSicon_smooth.deferred)
		busy ||= length(SSair.adjacent_rebuild) || length(SSair.rebuild_queue) || length(SSair.expansion_queue)
		busy ||= SSlighting.rd_native && (SSlighting.rd_render_idle_tick < start || length(SSlighting.rd_dirty_overlay_cells) || length(SSlighting.rd_overlay_queue))
		if(busy)
			idle = 0
		else if(++idle >= 2)
			return world.time - start
		sleep(world.tick_lag)
	return -1

/datum/controller/subsystem/rustdream_bench/proc/wp245_ties_one(planet_key, rep, seed)
	var/obj/structure/overmap/planet/target = find_or_spawn_planet(planet_key)
	if(!target)
		return list("planet" = planet_key, "rep" = rep, "error" = "no planet contact")
	target.zone_band = planet_key == "mycelial" ? ZONE_RED : zone_band
	target.preserve_level = FALSE
	target.cancel_despawn_timer()
	target.worldgen_seed = seed
	LAZYSET(busy_seeds, target, seed)
	rand_seed(seed)
	var/runtimes = GLOB.total_runtimes
	var/list/marks = RD_CALL("rd_ho_mark")()
	rustg_time_reset("wp245")
	var/started = world.time
	var/load_result = target.load_level()
	var/dock_ms = rustg_time_milliseconds("wp245")
	var/deadline = world.time + 3 MINUTES
	while(target.rd_build && world.time < deadline)
		sleep(world.tick_lag)
	var/ruins_ms = rustg_time_milliseconds("wp245")
	var/settle_ds = wp245_settle()
	var/built_ms = rustg_time_milliseconds("wp245")
	var/list/rects = wp245_rects(target)
	var/list/record = list("planet" = planet_key, "rep" = rep, "seed" = seed, "load_result" = load_result,
		"marks" = marks, "rects" = rects, "dock_ms" = dock_ms, "ruins_done_ms" = ruins_ms, "built_ms" = built_ms,
		"settle_ds" = settle_ds, "build_ticks" = (world.time - started) / world.tick_lag,
		"build_runtimes" = GLOB.total_runtimes - runtimes, "world_time" = world.time,
		"planned_ruins" = target.rd_planned_ruins, "stamped_ruins" = target.rd_stamped_ruins)
	if(length(rects))
		var/out = "[out_dir]/ties_[planet_key]_[rep].json"
		record["census"] = RD_CALL("rd_ho_census")(list("rects" = rects, "out" = out, "label" = "[planet_key] rep [rep] seed [seed]",
			"no_follow" = wp245_no_follow, "detail" = 600))
		record["census_file"] = out
	else
		record["error"] = "no footprint after load"
	target.cancel_despawn_timer()
	rustg_time_reset("wp245")
	record["unload_ok"] = !!target.unload_level()
	record["unload_ms"] = rustg_time_milliseconds("wp245")
	LAZYREMOVE(busy_seeds, target)
	sleep(3 SECONDS)
	rustg_file_append("[json_encode(record)]\n", "[out_dir]/ties.ndjson")
	log_world("wp245: [planet_key] rep=[rep] seed=[seed] dock=[dock_ms]ms built=[built_ms]ms runtimes=[record["build_runtimes"]]")
	return record

/datum/controller/subsystem/rustdream_bench
	/// Field names the census does not follow out of a datum that is not an atom of the level.
	var/list/wp245_no_follow = list("next", "prev")

/datum/controller/subsystem/rustdream_bench/proc/run_wp245_ties()
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/list/summary = list("mode" = mode, "run_id" = run_id, "base_seed" = base_seed,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init_ms), "boot_runtimes" = GLOB.total_runtimes,
		"native_lighting" = !!SSlighting.rd_native, "checked_unload" = !!CONFIG_GET(flag/rustdream_checked_unload),
		"recipe_planets" = !!CONFIG_GET(flag/rustdream_recipe_planets), "handover" = rd_has("handover"),
		"log_directory" = GLOB.log_directory)
	busy_seeds = list()
	sleep(5 SECONDS)
	summary["quiet_sec"] = wait_for_post_init_quiet(25)
	var/list/builds = list()
	if(!rd_has("handover"))
		summary["error"] = "engine has no handover system"
	else
		for(var/planet_key in planets)
			for(var/rep in 1 to reps)
				// The same seed every time: two builds in one world and two worlds can be compared.
				builds += list(wp245_ties_one(planet_key, rep, base_seed))
	summary["builds"] = builds
	summary["total_runtimes_end"] = GLOB.total_runtimes
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp245: COMPLETE, requesting shutdown")
	sleep(2)
	shutdown()
#endif
