#ifdef RUSTDREAM_BENCH
/// Measure a cold survey while the same crew keeps walking. Nothing docks or launches.
/datum/controller/subsystem/rustdream_bench
	var/list/response_planets
	var/list/response_concurrent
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
	var/list/response_plan_ms
	var/list/response_indivisible
	var/list/response_heavy_slices

/datum/controller/subsystem/rustdream_bench/proc/record_plan_slice(datum/rd_planet_plan/plan, dt)
	var/label = plan?.bench_label || (plan ? REF(plan) : "unknown")
	LAZYINITLIST(response_plan_ms)
	response_plan_ms[label] += dt
	if(dt >= 15)
		LAZYADD(response_heavy_slices, list(list("plan" = label, "ms" = round(dt, 0.1), "stage" = response_stage)))

/datum/controller/subsystem/rustdream_bench/proc/record_indivisible(datum/rd_planet_plan/plan, reserve_ms, now_ms, spent_ms)
	var/label = plan?.bench_label || (plan ? REF(plan) : "unknown")
	LAZYADD(response_indivisible, list(list("plan" = label, "reserve_ms" = reserve_ms, "now_ms" = round(now_ms, 0.1), "spent_ms" = round(spent_ms, 0.1), "stage" = response_stage)))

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

/datum/controller/subsystem/rustdream_bench/proc/concurrent_contact(key, worker_seed, list/exclude)
	var/wanted_type = planet_key_to_type[key]
	if(!wanted_type)
		throw EXCEPTION("Unknown concurrent planet key [key]")
	var/obj/structure/overmap/planet/site
	for(var/obj/structure/overmap/planet/candidate as anything in GLOB.overmap_planets)
		if(QDELETED(candidate) || (candidate in exclude))
			continue
		if(candidate.type == wanted_type && !candidate.loaded && !candidate.loading && !candidate.unloading && !candidate.mapzone && !candidate.rd_prewarm)
			site = candidate
			break
	if(!site)
		var/turf/spot = SSovermap.get_unused_overmap_square()
		if(!spot)
			throw EXCEPTION("No unused overmap square for [key]")
		site = new wanted_type(spot)
		site.apply_planet_identity()
	site.zone_band = key == "mycelial" ? ZONE_RED : zone_band
	site.preserve_level = TRUE
	site.worldgen_seed = worker_seed
	busy_seeds[site] = worker_seed
	return site

/datum/controller/subsystem/rustdream_bench/proc/concurrent_load_one(obj/structure/overmap/planet/site, key, list/entry, list/state)
	var/start_ms = rustg_time_milliseconds("load_window")
	entry["start_ms"] = start_ms
	entry["start_wt"] = world.time
	entry["start_unix_ms"] = rustg_formatted_timestamp("%s%3f")
	busy_mark("concurrent_planet", list("scenario" = response_target, "op" = "load_begin", "key" = key, "ref" = REF(site), "unix_ms" = entry["start_unix_ms"]))
	var/load_error = site.load_level()
	var/end_ms = rustg_time_milliseconds("load_window")
	entry["end_ms"] = end_ms
	entry["end_wt"] = world.time
	entry["end_unix_ms"] = rustg_formatted_timestamp("%s%3f")
	entry["build_ms"] = end_ms - start_ms
	entry["error"] = load_error
	var/datum/map_footprint/site_map = site.footprint
	entry["width"] = site_map?.get_width()
	entry["levels"] = length(site_map?.get_stack_z_values())
	entry["z_levels"] = site_map?.get_stack_z_values()
	entry["native"] = site.rd_native_ground
	entry["deferred_ruins"] = site.rd_deferred_at_ready
	busy_mark("concurrent_planet", list("scenario" = response_target, "op" = "load_end", "key" = key, "ref" = REF(site), "build_ms" = entry["build_ms"], "error" = load_error, "unix_ms" = entry["end_unix_ms"]))
	var/expected = key == "ice" ? 1 : 3
	if(load_error || !site.loaded || !site_map || length(site_map.get_stack_z_values()) != expected || !site.rd_native_ground)
		state["error"] = "Incomplete concurrent [key] survey (error=[load_error], native=[site.rd_native_ground], levels=[length(site_map?.get_stack_z_values())])"
	state["pending"]--

/datum/controller/subsystem/rustdream_bench/proc/concurrent_unload_one(obj/structure/overmap/planet/site, key, list/entry, list/state)
	site.cancel_despawn_timer()
	site.preserve_level = FALSE
	site.rd_approach_release_at = world.time
	var/start_ms = rustg_time_milliseconds("load_window")
	entry["start_ms"] = start_ms
	entry["start_wt"] = world.time
	entry["start_unix_ms"] = rustg_formatted_timestamp("%s%3f")
	busy_mark("concurrent_planet", list("scenario" = response_target, "op" = "unload_begin", "key" = key, "ref" = REF(site), "unix_ms" = entry["start_unix_ms"]))
	var/ok = site.unload_level()
	var/end_ms = rustg_time_milliseconds("load_window")
	entry["end_ms"] = end_ms
	entry["end_wt"] = world.time
	entry["end_unix_ms"] = rustg_formatted_timestamp("%s%3f")
	entry["unload_ms"] = end_ms - start_ms
	entry["ok"] = !!(ok && !site.loaded && !site.footprint)
	busy_mark("concurrent_planet", list("scenario" = response_target, "op" = "unload_end", "key" = key, "ref" = REF(site), "unload_ms" = entry["unload_ms"], "ok" = entry["ok"], "unix_ms" = entry["end_unix_ms"]))
	if(!entry["ok"])
		state["error"] = "Failed concurrent unload of [key]"
	state["pending"]--

/datum/controller/subsystem/rustdream_bench/proc/response_concurrent_course(list/report)
	response_ticks = list()
	response_moves = list()
	meter_all_plans = TRUE
	landing_subsystem_ms = list()
	report["surveys"] = list()
	report["concurrent"] = list()
	var/obj/structure/overmap/planet/kept_site
	var/kept_key
	var/seed_cursor = base_seed
	for(var/list/scenario as anything in response_concurrent)
		var/sc_name = scenario["name"]
		var/sc_kind = scenario["kind"]
		response_target = sc_name
		var/list/sc_report = list("name" = sc_name, "kind" = sc_kind, "ops" = list())
		if(sc_kind == "overlap_builds")
			var/list/keys = scenario["planets"]
			var/list/sites = list()
			for(var/key in keys)
				var/obj/structure/overmap/planet/site = concurrent_contact(key, seed_cursor, sites)
				seed_cursor += 100
				sites += site
			response_mark("quiet")
			sleep(30 SECONDS)
			rand_seed(base_seed)
			var/list/state = list("pending" = length(sites), "error" = null)
			response_mark("build")
			for(var/i in 1 to length(sites))
				var/obj/structure/overmap/planet/site = sites[i]
				var/key = keys[i]
				var/list/entry = list("op" = "load", "key" = key, "ref" = REF(site), "seed" = site.worldgen_seed)
				sc_report["ops"] += list(entry)
				INVOKE_ASYNC(src, PROC_REF(concurrent_load_one), site, key, entry, state)
			while(state["pending"] > 0)
				sleep(world.tick_lag)
			if(state["error"])
				load_cycle_error = state["error"]
				return
			response_mark("loaded")
			var/drain_deadline = world.time + 180 SECONDS
			var/quiet_after = world.time + 10 SECONDS
			while(world.time < quiet_after)
				sleep(world.tick_lag)
			var/draining = TRUE
			while(draining && world.time < drain_deadline)
				draining = FALSE
				for(var/obj/structure/overmap/planet/site as anything in sites)
					if(site.rd_build)
						draining = TRUE
						break
				if(draining)
					sleep(world.tick_lag)
			sc_report["maxz_after"] = world.maxz
			report["concurrent"] += list(sc_report)
			response_mark("unload")
			var/keep_first = !!scenario["keep_first"]
			for(var/i in 1 to length(sites))
				var/obj/structure/overmap/planet/site = sites[i]
				if(keep_first && i == 1)
					kept_site = site
					kept_key = keys[i]
					continue
				site.cancel_despawn_timer()
				site.preserve_level = FALSE
				site.rd_approach_release_at = world.time
				if(!site.unload_level() || site.loaded || site.footprint)
					load_cycle_error = "Failed to unload [keys[i]] after [sc_name]"
					return
			response_mark("after_unload")
			sleep(10 SECONDS)
		else if(sc_kind == "build_plus_unload")
			var/build_key = scenario["build"] || "ice_deep_full"
			var/unload_key = scenario["unload"] || "ice_deep_full"
			var/obj/structure/overmap/planet/unload_site
			if(scenario["use_kept"] && kept_site && kept_site.loaded)
				unload_site = kept_site
				unload_key = kept_key
				kept_site = null
			else
				response_mark("setup")
				unload_site = concurrent_contact(unload_key, seed_cursor, list())
				seed_cursor += 100
				if(unload_site.load_level() || !unload_site.loaded)
					load_cycle_error = "Failed setup preload of [unload_key]"
					return
				var/setup_deadline = world.time + 180 SECONDS
				while(unload_site.rd_build && world.time < setup_deadline)
					sleep(world.tick_lag)
			var/obj/structure/overmap/planet/build_site = concurrent_contact(build_key, seed_cursor, list(unload_site))
			seed_cursor += 100
			response_mark("quiet")
			sleep(30 SECONDS)
			rand_seed(base_seed)
			var/list/state = list("pending" = 2, "error" = null)
			var/list/build_entry = list("op" = "load", "key" = build_key, "ref" = REF(build_site), "seed" = build_site.worldgen_seed)
			var/list/unload_entry = list("op" = "unload", "key" = unload_key, "ref" = REF(unload_site))
			sc_report["ops"] += list(build_entry, unload_entry)
			response_mark("build")
			INVOKE_ASYNC(src, PROC_REF(concurrent_load_one), build_site, build_key, build_entry, state)
			INVOKE_ASYNC(src, PROC_REF(concurrent_unload_one), unload_site, unload_key, unload_entry, state)
			while(state["pending"] > 0)
				sleep(world.tick_lag)
			if(state["error"])
				load_cycle_error = state["error"]
				return
			sc_report["maxz_after"] = world.maxz
			report["concurrent"] += list(sc_report)
			response_mark("loaded")
			sleep(10 SECONDS)
			var/drain_deadline = world.time + 180 SECONDS
			while(build_site.rd_build && world.time < drain_deadline)
				sleep(world.tick_lag)
			response_mark("unload")
			build_site.cancel_despawn_timer()
			build_site.preserve_level = FALSE
			build_site.rd_approach_release_at = world.time
			if(!build_site.unload_level() || build_site.loaded || build_site.footprint)
				load_cycle_error = "Failed to clean up [build_key] after [sc_name]"
				return
			response_mark("after_unload")
			sleep(10 SECONDS)
		else
			load_cycle_error = "Unknown concurrent scenario kind [sc_kind]"
			return
	response_mark("done")

/// Preserve completed windows even if a later survey or the final unload times out.
/datum/controller/subsystem/rustdream_bench/proc/save_response_trace()
	if(!response_ticks)
		return
	rustg_file_write(json_encode(response_ticks), "[out_dir]/response_ticks.json")
	rustg_file_write(json_encode(response_moves), "[out_dir]/response_moves.json")

/datum/controller/subsystem/rustdream_bench/proc/response_tick(wall_ms)
	var/list/row = list("wt" = world.time, "unix_ms" = rustg_formatted_timestamp("%s%3f"), "target" = response_target,
		"phase" = response_phase, "stage" = response_stage, "wall_ms" = wall_ms, "tick_usage" = world.tick_usage, "cpu" = world.cpu,
		"map_cpu" = world.map_cpu, "mc_start" = response_mc_entry, "mc_end" = response_mc_end, "sleep_delta" = response_mc_sleep,
		"tick_drift" = Master.tickdrift, "dispatches" = response_mc_dispatches, "max_late_ticks" = response_max_late,
		"queue_remaining" = response_waiting, "band_ms" = response_band_ms, "bands" = response_bands, "tdil" = SStime_track.time_dilation_current,
		"tdil_sample_wt" = SStime_track.last_tick_byond_time, "planet_ms" = cur_tick_build_ms, "subsystem_ms" = landing_subsystem_ms)
	if(length(response_plan_ms))
		row["plan_ms"] = response_plan_ms
	if(length(response_indivisible))
		row["indivisible"] = response_indivisible
	if(length(response_heavy_slices))
		row["heavy_slices"] = response_heavy_slices
	response_ticks += list(row)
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
	response_plan_ms = null
	response_indivisible = null
	response_heavy_slices = null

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

