#ifdef RUSTDREAM_BENCH
/// Measure a cold survey while the same crew keeps walking. Nothing docks or launches.
/datum/controller/subsystem/rustdream_bench
	var/list/response_planets
	var/response_legacy_budget = FALSE
	var/response_phase
	var/response_target
	var/response_mc_entry
	var/response_mc_sleep
	var/response_mc_dispatches = 0
	var/response_max_late = 0
	var/response_mc_end
	var/response_waiting
	var/list/response_ticks
	var/list/response_moves
	var/response_stage
	var/response_band_ms = 0
	var/response_bands = 0
	var/response_stock_tick
	var/response_stock_start

/datum/controller/subsystem/rustdream_bench/proc/response_mark(phase)
	response_phase = phase
	response_stage = null
	busy_mark("response", list("phase" = phase, "target" = response_target, "unix_ms" = rustg_formatted_timestamp("%s%3f")))

/datum/controller/subsystem/rustdream_bench/proc/response_course(list/report)
	response_ticks = list()
	response_moves = list()
	meter_all_plans = TRUE
	landing_subsystem_ms = list()
	report["surveys"] = list()
	for(var/key in response_planets)
		var/obj/structure/overmap/planet/site = busy_contact(key, base_seed)
		if(key == "mycelial")
			site.zone_band = ZONE_RED
		site.preserve_level = TRUE
		site.worldgen_seed = base_seed
		response_target = key
		response_mark("quiet")
		sleep(30 SECONDS)
		rand_seed(base_seed)
		response_mark("build")
		var/start = rustg_time_milliseconds("load_window")
		var/load_error = site.load_level()
		var/duration = rustg_time_milliseconds("load_window") - start
		var/expected = key == "ice" ? 1 : 3
		var/datum/map_footprint/site_map = site.footprint
		if(load_error || !site.loaded || !site_map || length(site_map.get_stack_z_values()) != expected || (!stock_connected && !site.rd_native_ground))
			load_cycle_error = "Incomplete [key] survey (error=[load_error], native=[site.rd_native_ground], levels=[length(site_map?.get_stack_z_values())])"
			return
		report["surveys"] += list(list("target" = key, "build_ms" = duration, "width" = site_map.get_width(), "levels" = expected, "native" = site.rd_native_ground))
		response_mark("loaded")
		sleep(10 SECONDS)
		site.cancel_despawn_timer()
		site.preserve_level = FALSE
		site.rd_approach_release_at = world.time
		response_mark("unload")
		if(!site.unload_level() || site.loaded || site.footprint)
			load_cycle_error = "Failed to unload [key]"
			return
		response_mark("after_unload")
		sleep(10 SECONDS)
	response_mark("done")

/// Preserve completed windows even if a later survey or the final unload times out.
/datum/controller/subsystem/rustdream_bench/proc/save_response_trace()
	if(!response_ticks)
		return
	rustg_file_write(json_encode(response_ticks), "[out_dir]/response_ticks.json")
	rustg_file_write(json_encode(response_moves), "[out_dir]/response_moves.json")

/datum/controller/subsystem/rustdream_bench/proc/response_tick(wall_ms)
	response_ticks += list(list("wt" = world.time, "unix_ms" = rustg_formatted_timestamp("%s%3f"), "target" = response_target,
		"phase" = response_phase, "stage" = response_stage, "wall_ms" = wall_ms, "tick_usage" = world.tick_usage, "cpu" = world.cpu,
		"map_cpu" = world.map_cpu, "mc_start" = response_mc_entry, "mc_end" = response_mc_end, "sleep_delta" = response_mc_sleep,
		"tick_drift" = Master.tickdrift, "dispatches" = response_mc_dispatches, "max_late_ticks" = response_max_late,
		"queue_remaining" = response_waiting, "band_ms" = response_band_ms, "bands" = response_bands, "tdil" = SStime_track.time_dilation_current,
		"tdil_sample_wt" = SStime_track.last_tick_byond_time, "planet_ms" = cur_tick_build_ms, "subsystem_ms" = landing_subsystem_ms))
	response_mc_entry = null
	response_mc_end = null
	response_mc_sleep = null
	response_mc_dispatches = 0
	response_band_ms = 0
	response_bands = 0
	response_max_late = 0
	response_waiting = null
	cur_tick_build_ms = 0
	landing_meter_owner = null
	landing_subsystem_ms = list()

/// Include rejected moves in the trace so an input into a wall cannot become a later step.
/client/Move(new_loc, direct)
	var/datum/controller/subsystem/rustdream_bench/bench = SSrustdream_bench
	if(!rd_load_seated || !bench?.connected_active || !bench.response_phase || bench.response_phase == "done")
		return ..()
	var/slot = rd_load_slot
	var/phase = bench.response_phase
	var/target = bench.response_target
	var/dispatch = rustg_formatted_timestamp("%s%3f")
	var/turf/before = get_turf(mob)
	. = ..()
	var/completed = rustg_formatted_timestamp("%s%3f")
	var/turf/after = get_turf(mob)
	bench.response_moves += list(list("slot" = slot, "dir" = direct, "dispatch_ms" = dispatch, "complete_ms" = completed,
		"phase" = phase, "target" = target, "moved" = !!(. && after && after != before)))
#endif

