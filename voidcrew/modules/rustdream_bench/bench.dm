/**
 * # RustDream planet-loading baseline benchmark harness
 *
 * Compiled ONLY when RUSTDREAM_BENCH is defined (never in normal builds).
 * Boots headlessly, holds or starts the round according to job config, builds
 * each planet type through the real landing-ship load_level() / unload_level()
 * path, records stage wall timings, per-tick server load and worldgen slice
 * share, tile/atom/ChangeTurf counts, turf-type distributions, memory-sampler
 * handshakes, world/subsystem init timings, and pure-DM micro-timings, then
 * shuts the world down cleanly.
 */
#ifdef RUSTDREAM_BENCH

/// Enabled only during active build or teardown measurements to count atom/turf ops.
GLOBAL_VAR_INIT(rustdream_bench_counting, FALSE)
GLOBAL_VAR_INIT(rustdream_bench_atoms_created, 0)
GLOBAL_VAR_INIT(rustdream_bench_turfs_new, 0)
GLOBAL_VAR_INIT(rustdream_bench_changeturfs, 0)
GLOBAL_VAR_INIT(rustdream_bench_raw_swaps, 0)
GLOBAL_VAR_INIT(rustdream_bench_ticks, 0)

/world/Tick()
	GLOB.rustdream_bench_ticks++
	SSrustdream_bench?.on_world_tick()

SUBSYSTEM_DEF(rustdream_bench)
	name = "RustDream Benchmark"
	flags = SS_NO_FIRE
	init_stage = INITSTAGE_MAX

	/// Job configuration loaded from data/rustdream_bench_job.json
	var/run_id = "default"
	var/mode = "unthrottled"
	var/list/planets = list("lava", "ice", "beach", "jungle", "wasteland")
	var/reps = 3
	var/do_warmup = TRUE
	var/zone_band = ZONE_YELLOW
	var/base_seed = 42000
	var/out_dir = "data/rustdream_bench_out/default"
	var/mem_req_path = "data/rustdream_bench_out/default/mem_req.txt"
	var/mem_ack_path = "data/rustdream_bench_out/default/mem_ack.txt"
	var/profile_capture_flag = ""
	var/profile_terrain_target = ""
	var/profile_stage = "terrain"
	var/profile_procs_mode = FALSE
	var/profile_procs_pre_sleep_ds = 120
	var/run_microbench = TRUE
	/// Active only while the comparison samples the production generator.
	var/list/distribution_sites
	var/distribution_installs = 0
	var/distribution_terrain_seed
	var/obj/structure/overmap/planet/distribution_contact
	var/list/distribution_stages
	var/obj/structure/overmap/planet/shared_resident
	var/list/shared_record
	var/list/shared_errors
	var/shared_start_runtimes
	var/shared_native_tiles = 0
	var/stack_retry_active = FALSE

	/// Memory handshake monotonic counter
	var/mem_req_seq = 0

	/// Active measurement state
	var/measuring_active = FALSE
	var/prewarm_plan = FALSE
	/// Seconds to wait for a real client before the first build. 0 runs headless.
	var/client_wait_sec = 0
	var/tick_monitor_active = FALSE
	var/current_stage = "idle"
	var/list/open_probes = list()
	var/list/stage_records = list()
	var/lighting_settle_start_ms = 0
	var/lighting_settle_end_ms = 0
	var/lighting_settle_ms = 0
	var/lighting_settle_ok = null
	var/last_height_seed = null
	var/last_humidity_seed = null
	var/last_heat_seed = null

	/// Per-tick and per-slice accounting for active build/teardown
	var/list/tick_samples = list()
	/// Restores the contains() call for every client in rd_ruin_blocks_move (before/after measurement).
	var/ruin_move_contains_every_client = FALSE
	var/measure_connected_subsystems = FALSE
	var/list/slice_samples = list()
	/// Key by simulation time independently of where world.Tick falls in the turn.
	var/list/build_turns
	var/slice_start_wt
	var/slice_active = FALSE
	var/slice_start_tu = 0
	var/cur_tick_build_tu = 0
	var/cur_tick_build_ms = 0
	var/cur_tick_yields = 0

	/// Profiling state for dedicated single-terrain-stage profile runs
	var/profiling_this_build = FALSE
	var/profile_terrain_started_wt = 0
	var/profile_terrain_ended_wt = 0
	var/profile_terrain_started_tick = 0
	var/profile_terrain_ended_tick = 0
	var/profile_terrain_dur_ms = 0
	var/profile_terrain_changeturfs = 0
	var/profile_terrain_raw_swaps = 0
	var/profile_terrain_atoms = 0
	var/profile_procs_done = FALSE

	/// Cached map of planet key -> overmap contact typepath
	var/static/list/planet_key_to_type = list(
		"lava" = /obj/structure/overmap/planet/lava,
		"lava_big" = /obj/structure/overmap/planet/lava/big,
		"ice" = /obj/structure/overmap/planet/ice,
		"ice_deep" = /obj/structure/overmap/planet/ice/deep,
		"ice_deep_full" = /obj/structure/overmap/planet/ice/deep/full,
		"mycelial" = /obj/structure/overmap/planet/mycelial_abyss,
		"beach" = /obj/structure/overmap/planet/beach,
		"beach_classic_510" = /obj/structure/overmap/planet/beach/rd_wp267_beach_510,
		"jungle" = /obj/structure/overmap/planet/jungle,
		"wasteland" = /obj/structure/overmap/planet/wasteland,
	)

/datum/controller/subsystem/rustdream_bench/Initialize()
	if(rd_ho_builder_fast_boot())
		return SS_INIT_NO_NEED
	// Prevent headless world suspension, toast popups, and premature roundend/reboot.
	Master.sleep_offline_after_initializations = FALSE
	CONFIG_SET(flag/toast_notification_on_init, FALSE)
	SSticker.delay_end = TRUE
	SSticker.roundend_check_paused = TRUE

	load_job_config()

	if(mode in list("connected_round", "viewport_tour", "planet_abandon", "target_goal", "failure_reclaim"))
		// These isolated loopback worlds admit regular guest players without local admin powers.
		CONFIG_SET(flag/guest_ban, FALSE)
		CONFIG_SET(flag/enable_localhost_rank, FALSE)
	if(mycelial_benchmark_mode() || (mode in list("throttled", "concurrent_landings", "failure_reclaim", "live_round", "busy_round", "connected_round", "target_goal", "viewport_tour", "planet_abandon", "loaded_round", "lighting", "lighting_levels", "shared_unload", "stack_retry", "ice_reuse", "wide_idle", "wide_planet", "mycelial_dm", "mycelial_recipe", "mycelial_vertical", "wp244_breakdown", "wp244_probe", "wp255_verify", "ruin_unload_smooth")) || findtext(mode, "wp245_") == 1 || findtext(mode, "wp256_") == 1 || findtext(mode, "wp264_") == 1)
		SSticker.start_immediately = TRUE
	else
		// Hold the lobby indefinitely so SSticker.HasRoundStarted() stays FALSE
		// (real pre-roundstart unthrottled worldgen path).
		SSticker.timeLeft = -1

	INVOKE_ASYNC(src, PROC_REF(run_benchmark))
	return SS_INIT_SUCCESS

/datum/controller/subsystem/rustdream_bench/proc/load_job_config()
	var/job_path = "data/rustdream_bench_job.json"
	if(!rustg_file_exists(job_path))
		log_world("rustdream_bench: no [job_path], using defaults")
		return
	var/raw = rustg_file_read(job_path)
	if(!raw)
		return
	var/list/cfg = json_decode(raw)
	prewarm_plan = cfg["prewarm"]
	if(!islist(cfg))
		return
	if(!isnull(cfg["loaded_profile_pulse"]))
		loaded_profile_pulse = round(text2num("[cfg["loaded_profile_pulse"]]"))
	air_scenario = !!cfg["air_scenario"]
	stock_connected = !!cfg["stock_connected"] && cfg["mode"] == "connected_round"
	measure_connected_subsystems = !!cfg["measure_connected_subsystems"]
	response_planets = cfg["response_planets"]
	response_concurrent = cfg["response_concurrent"]
	response_legacy_budget = !!cfg["response_legacy_budget"]
	if("planet_pacing" in cfg)
		GLOB.rd_planet_pacing = !!cfg["planet_pacing"]
	viewport_ghost_levels = !!cfg["ghost_levels"]
	viewport_ghost_lifecycle = cfg["ghost_levels"] == "lifecycle"
	if(!isnull(cfg["load_planet"]))
		load_planet = cfg["load_planet"]
	if(!isnull(cfg["load_players"]))
		load_players = clamp(round(text2num("[cfg["load_players"]]")), 0, 200)
	if(!isnull(cfg["load_seconds"]))
		load_seconds = clamp(text2num("[cfg["load_seconds"]]"), 1, 21600)
	if(!isnull(cfg["load_join_timeout"]))
		load_join_timeout = clamp(text2num("[cfg["load_join_timeout"]]"), 1, 900)
	pirate_at_contact = !!cfg["pirate_at_contact"]
	landing_course = !!cfg["landing_course"] && cfg["mode"] == "connected_round"
	if(!isnull(cfg["landing_stay"]))
		landing_stay = clamp(text2num("[cfg["landing_stay"]]"), 1, 120) SECONDS
	session_course = !!cfg["session_course"] && cfg["mode"] == "connected_round"
	overlay_levels = !!cfg["overlay_levels"] && cfg["mode"] == "connected_round"
	failure_reclaim_proof = !!cfg["failure_reclaim"] && cfg["mode"] == "connected_round"
	if(!isnull(cfg["overlay_levels_moves"]))
		overlay_levels_moves = clamp(round(text2num("[cfg["overlay_levels_moves"]]")), 1, 100)
	if(!isnull(cfg["liquids_scenario"]) && cfg["mode"] == "connected_round")
		liquids_scenario = "[cfg["liquids_scenario"]]"
	if(!isnull(cfg["liquids_enabled"]))
		liquids_enabled = !!cfg["liquids_enabled"]
	if(!isnull(cfg["session_planet"]))
		session_planet = "[cfg["session_planet"]]"
	if(islist(cfg["session_residents"]) && length(cfg["session_residents"]))
		session_residents = cfg["session_residents"]
	external_client = !!cfg["external_client"] && cfg["mode"] == "connected_round"
	if(!isnull(cfg["external_end_after_return_sec"]))
		external_end_after_return_sec = clamp(text2num("[cfg["external_end_after_return_sec"]]"), 0, 600)
	wide_residents = !!cfg["wide_residents"]
	mycelial_after_wide = !!cfg["mycelial_after_wide"]
	wide_after_idle = cfg["wide_after_idle"]
	if(!isnull(cfg["loaded_profile_pulse"]))
		loaded_profile_pulse = round(text2num("[cfg["loaded_profile_pulse"]]"))
	ruin_move_contains_every_client = !!cfg["ruin_move_contains_every_client"]
	background_load_ms = max(0, text2num("[cfg["background_load_ms"]]"))
	measure_landing_unloads = !!cfg["measure_landing_unloads"]
	if(cfg["run_id"])
		run_id = "[cfg["run_id"]]"
	if(cfg["mode"])
		mode = "[cfg["mode"]]"
	if(islist(cfg["planets"]) && length(cfg["planets"]))
		planets = cfg["planets"]
	if(!isnull(cfg["reps"]))
		reps = text2num("[cfg["reps"]]")
	if(!isnull(cfg["warmup"]))
		do_warmup = !!cfg["warmup"]
	if(!isnull(cfg["zone_band"]))
		zone_band = text2num("[cfg["zone_band"]]")
	if(!isnull(cfg["base_seed"]))
		base_seed = text2num("[cfg["base_seed"]]")
	if(cfg["out_dir"])
		out_dir = "[cfg["out_dir"]]"
	if(cfg["mem_req_path"])
		mem_req_path = "[cfg["mem_req_path"]]"
	else
		mem_req_path = "[out_dir]/mem_req.txt"
	if(cfg["mem_ack_path"])
		mem_ack_path = "[cfg["mem_ack_path"]]"
	else
		mem_ack_path = "[out_dir]/mem_ack.txt"
	if(cfg["profile_capture_flag"])
		profile_capture_flag = "[cfg["profile_capture_flag"]]"
	if(cfg["profile_terrain_target"])
		profile_terrain_target = "[cfg["profile_terrain_target"]]"
	if(cfg["profile_stage"])
		profile_stage = cfg["profile_stage"]
	if(!isnull(cfg["profile_procs_mode"]))
		profile_procs_mode = !!cfg["profile_procs_mode"]
	if(!isnull(cfg["profile_procs_pre_sleep_ds"]))
		profile_procs_pre_sleep_ds = text2num("[cfg["profile_procs_pre_sleep_ds"]]")
	if(!isnull(cfg["run_microbench"]))
		run_microbench = !!cfg["run_microbench"]
	if(!isnull(cfg["client_wait_sec"]))
		client_wait_sec = text2num("[cfg["client_wait_sec"]]")
	if(!isnull(cfg["rustdream_classic_recipes"]))
		CONFIG_SET(flag/rustdream_classic_recipes, !!cfg["rustdream_classic_recipes"])
	if(!isnull(cfg["rustdream_ruin_builder"]))
		CONFIG_SET(flag/rustdream_ruin_builder, !!cfg["rustdream_ruin_builder"])
	if(!isnull(cfg["wp264_cold_builder"]))
		wp264_cold_builder = !!cfg["wp264_cold_builder"]
	if(!isnull(cfg["wp264_warm_wait_sec"]))
		wp264_warm_wait_sec = text2num("[cfg["wp264_warm_wait_sec"]]")
	if(!isnull(cfg["wp264_warm_min_entries"]))
		wp264_warm_min_entries = text2num("[cfg["wp264_warm_min_entries"]]")
	if(!isnull(cfg["dump_verify_images"]))
		dump_verify_images = !!cfg["dump_verify_images"]
	if(!isnull(cfg["dump_unload"]))
		dump_unload = !!cfg["dump_unload"]
	if(!isnull(cfg["dump_tile_parity"]))
		dump_tile_parity = !!cfg["dump_tile_parity"]
	wp244_detail_timers = !!cfg["wp244_detail_timers"]
	wp244_round_profile = !!cfg["wp244_round_profile"]
	wp244_world_profile = !!cfg["wp244_world_profile"]
	wp244_do_census = !!cfg["wp244_do_census"]
	wp244_same_seed = !!cfg["same_seed"]
	if(islist(cfg["wp244_probe_classes"]))
		wp244_probe_classes = cfg["wp244_probe_classes"]
	target_goal_load_config(cfg)

/// Waits for a real client and puts it in the round as an observer over a ship or
/// outpost floor, so the measured build runs with map updates going to a player.
/datum/controller/subsystem/rustdream_bench/proc/seat_bench_client()
	request_memory_sample("client_wait", "", 0)
	var/deadline = world.time + client_wait_sec SECONDS
	while(!length(GLOB.clients) && world.time < deadline)
		sleep(1 SECONDS)
	if(!length(GLOB.clients))
		log_world("rustdream_bench: no client joined within [client_wait_sec]s, running headless")
		return
	var/client/joined = GLOB.clients[1]
	// Let the login, lobby and resource handshake finish before moving the player.
	sleep(15 SECONDS)
	if(QDELETED(joined) || !joined.mob)
		log_world("rustdream_bench: the client left before it could be seated")
		return
	var/turf/seat = get_safe_random_station_turf()
	if(!seat)
		for(var/obj/machinery/computer/console as anything in SSmachines.get_machines_by_type_and_subtypes(/obj/machinery/computer))
			if(isopenturf(get_turf(console)))
				seat = get_turf(console)
				break
	var/mob/old_mob = joined.mob
	var/mob/dead/observer/watcher = new(seat)
	watcher.PossessByPlayer(joined.key)
	if(isnewplayer(old_mob))
		qdel(old_mob)
	log_world("rustdream_bench: client [joined.ckey] seated as an observer at [seat ? "[seat.x],[seat.y],[seat.z] ([get_area(seat)])" : "nullspace"]")
	sleep(10 SECONDS)

/datum/controller/subsystem/rustdream_bench/proc/request_memory_sample(tag, planet_key = "", rep = 0)
	mem_req_seq++
	var/list/payload = list(
		"seq" = mem_req_seq,
		"tag" = tag,
		"planet" = planet_key,
		"rep" = rep,
		"wt" = world.time,
	)
	rustg_file_write(json_encode(payload), mem_req_path)
	var/expected = "[mem_req_seq]"
	for(var/i in 1 to 40)
		sleep(world.tick_lag)
		if(rustg_file_exists(mem_ack_path))
			var/ack = trim(rustg_file_read(mem_ack_path))
			if(ack == expected)
				return TRUE
	return FALSE

/datum/controller/subsystem/rustdream_bench/proc/reset_counters()
	GLOB.rustdream_bench_atoms_created = 0
	GLOB.rustdream_bench_turfs_new = 0
	GLOB.rustdream_bench_changeturfs = 0
	GLOB.rustdream_bench_raw_swaps = 0

/datum/controller/subsystem/rustdream_bench/proc/begin_measurement(initial_stage)
	open_probes = list()
	stage_records = list()
	tick_samples = list()
	slice_samples = list()
	build_turns = mode == "live_round" && initial_stage == "load_start" ? list() : null
	lighting_settle_start_ms = 0
	lighting_settle_end_ms = 0
	lighting_settle_ms = 0
	lighting_settle_ok = null
	last_height_seed = null
	last_humidity_seed = null
	last_heat_seed = null
	slice_active = FALSE
	slice_start_tu = 0
	cur_tick_build_tu = 0
	cur_tick_build_ms = 0
	cur_tick_yields = 0
	current_stage = initial_stage
	reset_counters()
	rustg_time_reset("bench_build")
	rustg_time_reset("bench_tick_wall")
	measuring_active = TRUE
	GLOB.rustdream_bench_counting = TRUE
	tick_monitor_active = TRUE
	if(meter_all_plans)
		landing_subsystem_ms = list()
		// Discard the leading partial interval. Keep the complete interval enclosing completion.
		while(!length(tick_samples))
			sleep(world.tick_lag)
		tick_samples.Cut()
		mc_windows[initial_stage] = list("before" = mc_stats())
		rustg_time_reset("bench_build")

/datum/controller/subsystem/rustdream_bench/proc/end_measurement()
	var/total_ms = rustg_time_milliseconds("bench_build")
	if(build_turns && slice_active && slice_start_wt == world.time)
		on_worldgen_slice_yield()
	if(meter_all_plans)
		var/final_tick = GLOB.rustdream_bench_ticks
		while(GLOB.rustdream_bench_ticks == final_tick)
			sleep(world.tick_lag)
		var/list/window = mc_windows[mc_windows[length(mc_windows)]]
		window["after"] = mc_stats()
		landing_subsystem_ms = null
	tick_monitor_active = FALSE
	GLOB.rustdream_bench_counting = FALSE
	measuring_active = FALSE
	slice_active = FALSE
	current_stage = "idle"
	return total_ms

/datum/controller/subsystem/rustdream_bench/proc/on_world_tick()
	if(landing_marks)
		landing_tick()
	if(!tick_monitor_active)
		return
	var/wall_ms = rustg_time_milliseconds("bench_tick_wall")
	rustg_time_reset("bench_tick_wall")
	if(liquids_tick_sampling)
		liquids_on_tick(wall_ms)
	if(tg_active)
		target_goal_tick(wall_ms)
		return
	if(connected_active)
		load_tick_wall += wall_ms
		if(response_ticks && response_phase != "done")
			response_tick(wall_ms)
		return
	var/tu = world.tick_usage
	var/cpu = world.cpu
	var/build_tu = cur_tick_build_tu
	var/build_ms = cur_tick_build_ms
	if(landing_subsystem_ms)
		build_tu = build_ms / world.tick_lag
	var/yields = cur_tick_yields
	cur_tick_build_tu = 0
	cur_tick_build_ms = 0
	cur_tick_yields = 0
	// If a tick boundary passed while slice_active was set (e.g. build slept in CHECK_TICK
	// or wait_for_lighting_settle rather than worldgen_yield), drop stale slice state.
	if(!build_turns || slice_start_wt != world.time)
		slice_active = FALSE
	tick_samples += list(list(
		"wt" = world.time,
		"tu" = round(tu, 0.01),
		"wall_ms" = round(wall_ms, 0.01),
		"cpu" = round(cpu, 0.01),
		"map_cpu_ms" = round(world.map_cpu * world.tick_lag, 0.01),
		"build_tu" = round(build_tu, 0.01),
		"build_ms" = round(build_ms, 0.01),
		"yields" = yields,
		"stage" = current_stage,
	))
	if(landing_subsystem_ms)
		var/list/sample = tick_samples[length(tick_samples)]
		sample["first_budget_ms"] = landing_tick_first_ms
		sample["last_build_ms"] = landing_last_build_ms
		sample["subsystem_ms"] = landing_subsystem_ms
		if(busy_marks)
			sample["fires"] = list(SSair.times_fired, SSmobs.times_fired, SSmachines.times_fired)
		sample["dispatches_over_60_ms"] = landing_long_dispatches
		sample["last_subsystem"] = landing_last_subsystem
		sample["last_subsystem_end_ms"] = landing_last_subsystem_end_ms
		landing_subsystem_ms = list()
		landing_long_dispatches = null
		landing_last_subsystem = null
		landing_last_subsystem_end_ms = null
		landing_last_build_ms = null
		landing_tick_first_ms = null
		landing_meter_owner = null

/datum/controller/subsystem/rustdream_bench/proc/on_worldgen_slice_start()
	if(response_phase && stock_connected)
		response_stock_tick = world.time
		response_stock_start = world.tick_usage
	if(!measuring_active || (landing_records && !build_turns) || meter_all_plans)
		return
	if(build_turns)
		if(slice_active && slice_start_wt == world.time)
			return
		var/key = "[world.time]"
		if(!build_turns[key])
			build_turns[key] = list("wt" = world.time, "stage" = current_stage, "first_tu" = world.tick_usage, "build_ms" = 0, "slices" = 0)
	slice_start_wt = world.time
	slice_active = TRUE
	slice_start_tu = world.tick_usage
	rustg_time_reset("bench_slice")

/datum/controller/subsystem/rustdream_bench/proc/on_worldgen_slice_yield()
	if(response_phase && stock_connected && response_stock_tick == world.time)
		cur_tick_build_ms += (world.tick_usage - response_stock_start) * world.tick_lag
		response_stock_tick = null
	if(!measuring_active || !slice_active)
		return
	var/dt_ms = rustg_time_milliseconds("bench_slice")
	var/dt_tu = max(0, world.tick_usage - slice_start_tu)
	if(build_turns)
		if(slice_start_wt != world.time)
			slice_active = FALSE
			return
		var/list/turn = build_turns["[world.time]"]
		turn["build_ms"] += dt_ms
		turn["slices"]++
	cur_tick_build_tu += dt_tu
	cur_tick_build_ms += dt_ms
	cur_tick_yields++
	slice_samples += list(list(
		"wt" = world.time,
		"stage" = current_stage,
		"tu" = round(dt_tu, 0.01),
		"ms" = round(dt_ms, 0.01),
		"end_tu" = round(world.tick_usage, 0.01),
	))
	slice_active = FALSE

/datum/controller/subsystem/rustdream_bench/proc/on_terrain_seeds(height_seed, humidity_seed, heat_seed)
	if(!measuring_active)
		return
	last_height_seed = height_seed
	last_humidity_seed = humidity_seed
	last_heat_seed = heat_seed

/datum/controller/subsystem/rustdream_bench/proc/on_lighting_settle_begin()
	if(!measuring_active)
		return
	current_stage = "lighting_settle"
	lighting_settle_start_ms = rustg_time_milliseconds("bench_build")

/datum/controller/subsystem/rustdream_bench/proc/on_lighting_settle_end(ok)
	if(!measuring_active)
		return
	lighting_settle_end_ms = rustg_time_milliseconds("bench_build")
	lighting_settle_ms = lighting_settle_end_ms - lighting_settle_start_ms
	lighting_settle_ok = !!ok
	current_stage = "post_settle"

/datum/controller/subsystem/rustdream_bench/proc/on_worldgen_begin(datum/worldgen_probe/probe)
	if(response_phase && probe?.event_type == "stage")
		response_stage = probe.label
	if(tg_active && probe?.event_type == "stage")
		tg_stage = probe.label
		response_stage = probe.label
	if(preview_contact && probe?.event_type == "stage" && preview_contact.footprint)
		if(probe.label == "ruins")
			preview_grids["before_ruins"] = rd_preview_grid(preview_contact.footprint)
		else if(probe.label == "populate")
			preview_grids["before_population"] = rd_preview_grid(preview_contact.footprint)
	if(distribution_contact && probe?.event_type == "stage" && (probe.label in list("ruins", "rivers", "populate")))
		distribution_stages[probe.label] = distribution_counts(distribution_contact.footprint)
	if(!measuring_active || !probe)
		return
	var/is_profile_terrain = profiling_this_build && probe.event_type == "stage" && probe.label == profile_stage
	if(is_profile_terrain)
		if(profile_capture_flag)
			rustg_file_write("1", profile_capture_flag)
			// Allow RustDream's 250ms capture poller to start cleanly before terrain begins.
			sleep(4)
		else if(profile_procs_mode)
			// Allow RUSTYOND_PROFILE_EVERY periodic dump to drain prior init/warmup stats.
			sleep(profile_procs_pre_sleep_ds)
		profile_terrain_started_wt = world.time
		profile_terrain_started_tick = GLOB.rustdream_bench_ticks

	var/now_ms = rustg_time_milliseconds("bench_build")
	if(probe.event_type == "stage")
		current_stage = probe.label
	else if(probe.event_type == "planet-build")
		current_stage = "pre_terrain"
	else if(probe.event_type == "planet-teardown" || probe.event_type == "teardown")
		current_stage = "teardown"

	open_probes["[probe.id]"] = list(
		"type" = probe.event_type,
		"label" = probe.label,
		"start_ms" = now_ms,
		"start_atoms" = GLOB.rustdream_bench_atoms_created,
		"start_turfs_new" = GLOB.rustdream_bench_turfs_new,
		"start_changeturfs" = GLOB.rustdream_bench_changeturfs,
		"start_raw_swaps" = GLOB.rustdream_bench_raw_swaps,
	)

/datum/controller/subsystem/rustdream_bench/proc/on_worldgen_end(datum/worldgen_probe/probe, note = "")
	if(!measuring_active || !probe)
		return
	var/key = "[probe.id]"
	var/list/entry = open_probes[key]
	if(!entry)
		return
	var/now_ms = rustg_time_milliseconds("bench_build")
	var/dur_ms = now_ms - entry["start_ms"]
	var/d_atoms = GLOB.rustdream_bench_atoms_created - entry["start_atoms"]
	var/d_turfs = GLOB.rustdream_bench_turfs_new - entry["start_turfs_new"]
	var/d_ct = GLOB.rustdream_bench_changeturfs - entry["start_changeturfs"]
	var/d_raw = GLOB.rustdream_bench_raw_swaps - entry["start_raw_swaps"]

	stage_records += list(list(
		"id" = probe.id,
		"type" = entry["type"],
		"label" = entry["label"],
		"start_ms" = round(entry["start_ms"], 0.01),
		"end_ms" = round(now_ms, 0.01),
		"dur_ms" = round(dur_ms, 0.01),
		"note" = note,
		"atoms_created" = d_atoms,
		"turfs_new" = d_turfs,
		"changeturfs" = d_ct,
		"raw_swaps" = d_raw,
	))
	open_probes -= key

	if(probe.event_type == "stage")
		if(probe.label == "terrain")
			current_stage = "post_terrain"
		else if(probe.label == "ruins")
			current_stage = "ruin_post"
		else if(probe.label == "rivers")
			current_stage = "post_rivers"
		else if(probe.label == "populate")
			current_stage = "post_populate"

	var/is_profile_terrain = profiling_this_build && probe.event_type == "stage" && probe.label == profile_stage
	if(is_profile_terrain)
		profile_terrain_ended_wt = world.time
		profile_terrain_ended_tick = GLOB.rustdream_bench_ticks
		profile_terrain_dur_ms = dur_ms
		profile_terrain_changeturfs = d_ct
		profile_terrain_raw_swaps = d_raw
		profile_terrain_atoms = d_atoms
		if(profile_capture_flag)
			fdel(profile_capture_flag)
			// Allow RustDream's 250ms capture poller to detect removal and write the report.
			sleep(6)
		else if(profile_procs_mode)
			profile_procs_done = TRUE
			write_profile_procs_meta()
			// End immediately so the final vm.dump_proc_profile() contains only terrain.
			shutdown()

/datum/controller/subsystem/rustdream_bench/proc/write_profile_procs_meta()
	var/list/meta = list(
		"run_id" = run_id,
		"mode" = mode,
		"planet" = profile_terrain_target,
		"stage" = profile_stage,
		"events" = stage_records,
		"terrain_start_wt" = profile_terrain_started_wt,
		"terrain_end_wt" = profile_terrain_ended_wt,
		"terrain_start_tick" = profile_terrain_started_tick,
		"terrain_end_tick" = profile_terrain_ended_tick,
		"tick_lag" = world.tick_lag,
		"terrain_dur_ms" = round(profile_terrain_dur_ms, 0.01),
		"terrain_changeturfs" = profile_terrain_changeturfs,
		"terrain_raw_swaps" = profile_terrain_raw_swaps,
		"terrain_atoms_created" = profile_terrain_atoms,
		"height_seed" = last_height_seed,
		"humidity_seed" = last_humidity_seed,
		"heat_seed" = last_heat_seed,
		"log_directory" = GLOB.log_directory,
	)
	rustg_file_write(json_encode(meta), "[out_dir]/profile_procs_meta.json")
	rustg_file_write("done", "[out_dir]/done.txt")

/datum/controller/subsystem/rustdream_bench/proc/find_or_spawn_planet(planet_key)
	var/wanted_type = planet_key_to_type[planet_key]
	if(!wanted_type)
		return null
	for(var/obj/structure/overmap/planet/candidate as anything in GLOB.overmap_planets)
		if(QDELETED(candidate))
			continue
		if(candidate.type == wanted_type && !candidate.loaded && !candidate.loading && !candidate.unloading && !candidate.mapzone)
			return candidate
	var/turf/spot = SSovermap.get_unused_overmap_square()
	if(!spot)
		return null
	var/obj/structure/overmap/planet/created = new wanted_type(spot)
	created.zone_band = zone_band
	created.apply_planet_identity()
	return created

/datum/controller/subsystem/rustdream_bench/proc/audit_footprint(datum/map_footprint/fp)
	var/list/result = list()
	if(!fp)
		return result
	var/list/turf/block_turfs = fp.get_block()
	result["footprint_rect"] = list(fp.low_x, fp.low_y, fp.high_x, fp.high_y, fp.z_value)
	result["slot_index"] = fp.slot_index
	result["tile_count"] = length(block_turfs)

	var/list/turf_types = list()
	var/list/area_types = list()
	var/list/ore_walls_by_type = list()
	var/list/ore_amount_by_type = list()
	var/list/special_mineral_turfs = list()
	var/lighting_objects = 0
	var/turf_lights = 0
	var/movables = 0
	var/mobs = 0
	var/objs = 0
	var/with_biome = 0
	var/river_turfs = 0
	var/genturf_remaining = 0
	var/mineral_walls = 0
	var/mineral_walls_with_ore = 0

	for(var/turf/tile as anything in block_turfs)
		var/tkey = "[tile.type]"
		turf_types[tkey] = (turf_types[tkey] || 0) + 1
		var/area/tile_area = tile.loc
		var/akey = tile_area ? "[tile_area.type]" : "null"
		area_types[akey] = (area_types[akey] || 0) + 1
		if(tile.lighting_object)
			lighting_objects++
		if(tile.light || tile.rd_light_registered)
			turf_lights++
		if(tile.generating_biome)
			with_biome++
		if(tile.planet_river)
			river_turfs++
		if(istype(tile, /turf/open/genturf))
			genturf_remaining++
		if(ismineralturf(tile))
			var/turf/closed/mineral/mineral_tile = tile
			mineral_walls++
			if(mineral_tile.mineralType)
				mineral_walls_with_ore++
				var/okey = "[mineral_tile.mineralType]"
				ore_walls_by_type[okey] = (ore_walls_by_type[okey] || 0) + 1
				ore_amount_by_type[okey] = (ore_amount_by_type[okey] || 0) + mineral_tile.mineralAmt
			else if(!istype(mineral_tile, /turf/closed/mineral/random))
				var/skey = "[mineral_tile.type]"
				special_mineral_turfs[skey] = (special_mineral_turfs[skey] || 0) + 1
		for(var/atom/movable/thing as anything in tile.contents)
			if(thing == tile.lighting_object)
				continue
			// Weather and lightning visuals come and go on their own.
			if(istype(thing, /obj/effect/temp_visual) || istype(thing, /obj/effect/dummy/lighting_obj))
				continue
			movables++
			if(ismob(thing))
				mobs++
			else if(isobj(thing))
				objs++

	result["turf_types"] = turf_types
	result["area_types"] = area_types
	result["mineral_walls"] = mineral_walls
	result["mineral_walls_with_ore"] = mineral_walls_with_ore
	result["ore_walls_by_type"] = ore_walls_by_type
	result["ore_amount_by_type"] = ore_amount_by_type
	result["special_mineral_turfs"] = special_mineral_turfs
	result["lighting_objects"] = lighting_objects
	result["turf_lights"] = turf_lights
	result["movables"] = movables
	result["mobs"] = mobs
	result["objs"] = objs
	result["turfs_with_biome"] = with_biome
	result["river_turfs"] = river_turfs
	result["genturf_remaining"] = genturf_remaining
	return result

/datum/controller/subsystem/rustdream_bench/proc/summarize_ticks(list/samples)
	var/count = length(samples)
	var/tick_lag_ms = world.tick_lag * 100
	if(!count)
		return list("count" = 0, "tick_lag_ms" = tick_lag_ms)
	var/sum_tu = 0
	var/max_tu = 0
	var/sum_wall = 0
	var/max_wall = 0
	var/sum_build_tu = 0
	var/max_build_tu = 0
	var/sum_build_ms = 0
	var/max_build_ms = 0
	var/active_build_ticks = 0
	var/overrun_ticks = 0
	var/over_100_ms = 0
	var/worst_stage = ""
	var/worst_wall_stage = ""

	for(var/list/sample as anything in samples)
		var/tu = sample["tu"]
		var/w = sample["wall_ms"]
		var/btu = sample["build_tu"]
		var/bms = sample["build_ms"]
		sum_tu += tu
		if(tu > max_tu)
			max_tu = tu
			worst_stage = sample["stage"]
		sum_wall += w
		if(w > 100)
			over_100_ms++
		if(w > max_wall)
			max_wall = w
			worst_wall_stage = sample["stage"]
		if(sample["yields"] > 0 || btu > 0 || bms > 0)
			active_build_ticks++
			sum_build_tu += btu
			sum_build_ms += bms
			if(btu > max_build_tu)
				max_build_tu = btu
			if(bms > max_build_ms)
				max_build_ms = bms
		if(tu > 100)
			overrun_ticks++

	return list(
		"count" = count,
		"tick_lag_ms" = tick_lag_ms,
		"mean_tu" = round(sum_tu / count, 0.01),
		"max_tu" = round(max_tu, 0.01),
		"worst_tu_stage" = worst_stage,
		"mean_wall_ms" = round(sum_wall / count, 0.01),
		"max_wall_ms" = round(max_wall, 0.01),
		"worst_wall_stage" = worst_wall_stage,
		"overrun_ticks" = overrun_ticks,
		"wall_over_100_ms" = over_100_ms,
		"active_build_ticks" = active_build_ticks,
		"mean_build_tu" = active_build_ticks ? round(sum_build_tu / active_build_ticks, 0.01) : 0,
		"max_build_tu" = round(max_build_tu, 0.01),
		"mean_build_ms" = active_build_ticks ? round(sum_build_ms / active_build_ticks, 0.01) : 0,
		"max_build_ms" = round(max_build_ms, 0.01),
		"mean_build_share_pct" = active_build_ticks ? round((sum_build_ms / active_build_ticks) / tick_lag_ms * 100, 0.01) : 0,
		"max_build_share_pct" = round(max_build_ms / tick_lag_ms * 100, 0.01),
	)

/datum/controller/subsystem/rustdream_bench/proc/run_one_planet(planet_key, rep, is_warmup = FALSE, seed = 42000, profile_this = FALSE)
	var/obj/structure/overmap/planet/target = find_or_spawn_planet(planet_key)
	if(!target)
		log_world("rustdream_bench: FAILED to find/spawn planet '[planet_key]'")
		return list("planet" = planet_key, "rep" = rep, "warmup" = is_warmup, "error" = "no planet contact")

	target.zone_band = zone_band
	target.preserve_level = FALSE
	target.cancel_despawn_timer()

	var/tag_prefix = is_warmup ? "warmup" : "build"
	request_memory_sample("[tag_prefix]_pre_build", planet_key, rep)

	var/pre_maxz = world.maxz
	var/pre_runtimes = GLOB.total_runtimes
	profiling_this_build = profile_this

	rand_seed(seed)
	LAZYSET(busy_seeds, target, seed)
	var/warm_ready = FALSE
	if(prewarm_plan)
		var/datum/rd_planet_plan/plan = target.rd_prepare_plan()
		if(plan)
			warm_ready = rd_job_wait(plan.job) == RD_JOB_DONE
	begin_measurement("load_start")
	var/load_result = target.load_level()
	var/total_load_ms = end_measurement()

	profiling_this_build = FALSE
	if(profile_procs_done)
		LAZYREMOVE(busy_seeds, target)
		return list("planet" = planet_key, "rep" = rep, "profile_procs_done" = TRUE)

	var/settle_deadline = world.time + 2 MINUTES
	while(target.rd_build && world.time < settle_deadline)
		sleep(world.tick_lag)
	var/settled_build_ms = round(rustg_time_milliseconds("bench_build"), 0.01)

	var/used_plan = target.rd_built
	var/planned_ruins = target.rd_planned_ruins
	var/stamped_ruins = target.rd_stamped_ruins
	var/post_maxz = world.maxz
	var/build_runtimes = GLOB.total_runtimes - pre_runtimes
	var/list/build_stages = stage_records.Copy()
	var/planet_build_ms = null
	for(var/list/st as anything in build_stages)
		if(st["type"] == "planet-build")
			planet_build_ms = st["dur_ms"]
			break
	var/list/build_ticks = tick_samples.Copy()
	var/list/build_slices = slice_samples.Copy()
	var/build_atoms = GLOB.rustdream_bench_atoms_created
	var/build_turfs_new = GLOB.rustdream_bench_turfs_new
	var/build_changeturfs = GLOB.rustdream_bench_changeturfs
	var/build_raw_swaps = GLOB.rustdream_bench_raw_swaps
	var/settle_ms = lighting_settle_ms
	var/settle_ok = lighting_settle_ok
	var/h_seed = last_height_seed
	var/hum_seed = last_humidity_seed
	var/heat_s = last_heat_seed

	target.cancel_despawn_timer()
	request_memory_sample("[tag_prefix]_post_build", planet_key, rep)

	var/list/audit = audit_footprint(target.footprint)

	// Teardown (unload_level)
	var/pre_td_runtimes = GLOB.total_runtimes
	begin_measurement("teardown")
	var/unload_ok = target.unload_level()
	var/total_teardown_ms = end_measurement()
	var/td_runtimes = GLOB.total_runtimes - pre_td_runtimes
	var/list/td_stages = stage_records.Copy()
	var/list/td_ticks = tick_samples.Copy()
	var/td_changeturfs = GLOB.rustdream_bench_changeturfs
	var/td_atoms = GLOB.rustdream_bench_atoms_created
	LAZYREMOVE(busy_seeds, target)

	request_memory_sample("[tag_prefix]_post_teardown", planet_key, rep)
	// Allow SSgarbage a sweep to process queued deletions before the post-GC sample.
	sleep(3 SECONDS)
	request_memory_sample("[tag_prefix]_post_teardown_gc", planet_key, rep)

	var/list/record = list(
		"run_id" = run_id,
		"mode" = mode,
		"planet" = planet_key,
		"rep" = rep,
		"warmup" = is_warmup,
		"seed" = seed,
		"worker_seed" = seed,
		"zone_band" = zone_band,
		"height_seed" = h_seed,
		"humidity_seed" = hum_seed,
		"heat_seed" = heat_s,
		"z_minted" = (post_maxz > pre_maxz),
		"maxz_after" = post_maxz,
		"load_result" = load_result,
		"loaded_ok" = !load_result && !isnull(audit["tile_count"]),
		"plan_built" = used_plan,
		"planned_ruins" = planned_ruins,
		"stamped_ruins" = stamped_ruins,
		"classic_recipes" = !!CONFIG_GET(flag/rustdream_classic_recipes),
		"used_classic_recipe" = !!target.rd_last_classic_recipe,
		"prewarmed" = warm_ready,
		"total_load_ms" = round(total_load_ms, 0.01),
		"planet_build_ms" = planet_build_ms,
		"settled_build_ms" = settled_build_ms,
		"lighting_settle_ms" = round(settle_ms, 0.01),
		"lighting_settle_ok" = settle_ok,
		"build_atoms_created" = build_atoms,
		"build_turfs_new" = build_turfs_new,
		"build_changeturfs" = build_changeturfs,
		"build_raw_swaps" = build_raw_swaps,
		"build_runtimes" = build_runtimes,
		"build_stages" = build_stages,
		"build_tick_summary" = summarize_ticks(build_ticks),
		"build_ticks" = build_ticks,
		"build_slice_count" = length(build_slices),
		"footprint" = audit,
		"unload_ok" = !!unload_ok,
		"total_teardown_ms" = round(total_teardown_ms, 0.01),
		"teardown_changeturfs" = td_changeturfs,
		"teardown_atoms_created" = td_atoms,
		"teardown_runtimes" = td_runtimes,
		"teardown_stages" = td_stages,
		"teardown_tick_summary" = summarize_ticks(td_ticks),
		"worldgen_throttled_mode" = SSticker.HasRoundStarted(),
	)

	if(meter_all_plans)
		record["teardown_ticks"] = td_ticks
	rustg_file_append("[json_encode(record)]\n", "[out_dir]/builds.ndjson")
	log_world("rustdream_bench: [planet_key] rep=[rep] warmup=[is_warmup] load=[round(total_load_ms, 0.1)]ms settle=[round(settle_ms, 0.1)]ms unload=[round(total_teardown_ms, 0.1)]ms ct=[build_changeturfs] raw=[build_raw_swaps] atoms=[build_atoms] runtimes=[build_runtimes]/[td_runtimes]")
	return record

/datum/controller/subsystem/rustdream_bench/proc/run_dm_microbenchmarks()
	var/list/results = list()

	// 1. Bilinear noise field sampling (5 x 123x123 = 75,645 calls, pure DM math + proc calls)
	var/datum/noise_field/field = new
	field.min_x = 1
	field.min_y = 1
	field.grid_w = 34
	field.grid_h = 34
	var/list/vals = new /list(34 * 34)
	for(var/i in 1 to 34 * 34)
		vals[i] = ((i * 73) % 1000) / 1000
	field.values = vals
	rustg_time_reset("bench_micro")
	var/acc = 0
	for(var/pass in 1 to 5)
		for(var/y in 1 to 123)
			for(var/x in 1 to 123)
				acc += field.sample(x, y)
	results["dm_noise_bilinear_75k_ms"] = round(rustg_time_milliseconds("bench_micro"), 0.01)
	results["dm_noise_bilinear_checksum"] = round(acc, 0.01)
	qdel(field)

	// 2. pickweight() 50,000 iterations (pure DM assoc list walk + RNG)
	var/list/weights = list("a" = 30, "b" = 25, "c" = 20, "d" = 15, "e" = 7, "f" = 3)
	rand_seed(12345)
	rustg_time_reset("bench_micro")
	var/hits_a = 0
	for(var/i in 1 to 50000)
		if(pickweight(weights) == "a")
			hits_a++
	results["dm_pickweight_50k_ms"] = round(rustg_time_milliseconds("bench_micro"), 0.01)
	results["dm_pickweight_hits_a"] = hits_a

	// 3. range(7, turf) spatial query over 500 dense static CentCom turfs on z=1
	var/list/turf/sample_turfs = block(locate(161, 41, 1), locate(185, 60, 1))
	rustg_time_reset("bench_micro")
	var/seen_objs = 0
	for(var/turf/T as anything in sample_turfs)
		for(var/obj/O in range(7, T))
			seen_objs++
	results["dm_range7_500turfs_ms"] = round(rustg_time_milliseconds("bench_micro"), 0.01)
	results["dm_range7_seen_objs"] = seen_objs

	// 4. Associative list insert + lookup + delete churn (10,000 keys)
	rustg_time_reset("bench_micro")
	var/list/map = list()
	for(var/i in 1 to 10000)
		map["k_[i]"] = i
	var/sum_v = 0
	for(var/i in 1 to 10000)
		sum_v += map["k_[i]"]
	for(var/i in 1 to 10000)
		map -= "k_[i]"
	results["dm_assoc_churn_10k_ms"] = round(rustg_time_milliseconds("bench_micro"), 0.01)
	results["dm_assoc_churn_sum"] = sum_v

	return results

/datum/controller/subsystem/rustdream_bench/proc/collect_subsystem_init_times()
	var/list/out = list()
	var/datum/feedback_variable/fv = SSblackbox?.feedback_list?["subsystem_initialize"]
	if(fv && islist(fv.json) && islist(fv.json["data"]))
		var/list/data = fv.json["data"]
		for(var/k in data)
			out[k] = data[k]
	return out

/datum/controller/subsystem/rustdream_bench/proc/subsystem_init_total_ms(list/init_times)
	var/total_ms = 0
	for(var/name in init_times)
		total_ms += init_times[name]
	return round(total_ms, 0.01)

/datum/controller/subsystem/rustdream_bench/proc/wait_for_post_init_quiet(max_wait_sec = 25)
	var/quiet_windows = 0
	for(var/sec in 1 to max_wait_sec)
		begin_measurement("post_init_settle")
		GLOB.rustdream_bench_counting = FALSE
		sleep(1 SECONDS)
		end_measurement()
		var/list/s = summarize_ticks(tick_samples)
		if(s["mean_tu"] < 25 && s["max_tu"] < 50)
			quiet_windows++
			if(quiet_windows >= 2)
				return sec
		else
			quiet_windows = 0
	return max_wait_sec

/datum/controller/subsystem/rustdream_bench/proc/mycelial_benchmark_mode()
	return mode in list("mycelial_appearance_dm", "mycelial_appearance_native", "mycelial_timing_dm", "mycelial_timing_native")

/datum/controller/subsystem/rustdream_bench/proc/run_benchmark()
	log_world("rustdream_bench: run_id=[run_id] mode=[mode] waiting for MC init")
	UNTIL(Master.init_stage_completed >= INITSTAGE_MAX && SSticker.current_state >= GAME_STATE_PREGAME)
	SSticker.delay_end = TRUE
	SSticker.roundend_check_paused = TRUE
	if(mode == "wp245_ties")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_wp245_ties()
		return
	if(mode == "wp245_spike")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_wp245_spike()
		return
	if(mode == "wp256_catalog")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_wp256_catalog()
		return
	if(mode == "wp256_soak")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_wp256_soak()
		return
	if(mode == "wp264_planet_parity")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_wp264_planet_parity()
		return
	if(mode == "wp264_three_planets")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_wp264_three_planets()
		return
	if(mode == "wp264_beach_wave_stress")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_wp264_beach_wave_stress()
		return
	if(mode == "wp244_breakdown")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		wp244_run_breakdown()
		return
	if(mode == "wp244_probe")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		wp244_run_probe()
		return
	if(mode == "wp255_verify")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		wp255_run_verify()
		return
	if(mode == "planet_abandon")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_planet_abandon()
		return
	if(mode == "viewport_tour")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_viewport_tour()
		return
	if(mode == "mycelial_dm" || mode == "mycelial_recipe")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_mycelial_recipe()
		return
	if(mode == "mycelial_vertical")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_mycelial_vertical()
		return
	if(mycelial_benchmark_mode())
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_mycelial_appearance()
		return
	if(mode == "planet_preview")
		run_planet_preview()
		return
	if(mode == "planet_dump")
		run_planet_dump()
		return
	if(mode == "wide_idle" || mode == "wide_planet")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_wide_planet()
		return
	if(mode == "certification_ice" || mode == "certification_probe")
		run_image_certification()
		return
	if(mode == "lighting" || mode == "lighting_levels")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		rd_lighting_run()
		return
	if(mode == "live_round")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_live_landings()
		return
	if(mode == "target_goal")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_target_goal()
		return
	if(mode == "busy_round" || mode == "connected_round")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		if(liquids_scenario)
			run_liquids_bench()
			return
		if(overlay_levels)
			run_wp248_overlay_levels()
			return
		if(failure_reclaim_proof)
			run_failure_reclaim_proof()
			return
		run_busy_round()
		return
	if(mode == "loaded_round")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_loaded_round()
		return
	if(mode == "shared_unload")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		sleep(5 SECONDS)
		run_shared_unload()
		return
	if(mode == "stack_retry")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		sleep(5 SECONDS)
		run_stack_retry()
		return
	if(mode == "ice_reuse")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		sleep(5 SECONDS)
		run_ice_reuse()
		return
	if(mode == "concurrent_landings")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		sleep(5 SECONDS)
		run_concurrent_landings()
		return
	if(mode == "failure_reclaim")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_failure_reclaim_proof()
		return
	if(mode == "ruin_unload_smooth")
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		run_ruin_unload_smooth()
		return
	if(mode != "throttled")
		SSticker.timeLeft = -1

	if(mode == "ruin_parse_parity")
		run_ruin_parse_parity_proof()
		return

	if(mode == "classic_parity")
		run_classic_parity()
		return
	if(mode == "compare_dm" || mode == "compare_plan")
		run_planet_distributions()
		return
	if(mode in list("ruin_native", "ruin_trial", "ruin_dm"))
		rd_compare_ruins(mode != "ruin_dm")
		return

	var/init_world_time = world.time
	var/init_runtimes = GLOB.total_runtimes
	var/list/ss_init_ms = collect_subsystem_init_times()

	request_memory_sample("post_init", "", 0)

	if(mode == "throttled")
		SSticker.start_immediately = TRUE
		UNTIL(SSticker.current_state == GAME_STATE_PLAYING)
		SSticker.delay_end = TRUE
		SSticker.roundend_check_paused = TRUE
		log_world("rustdream_bench: round started (GAME_STATE_PLAYING), waiting for post-init quiet")
		sleep(5 SECONDS)
	else
		SSticker.timeLeft = -1
		log_world("rustdream_bench: pregame held (unthrottled), waiting for post-init quiet")
		sleep(5 SECONDS)

	var/settled_sec = wait_for_post_init_quiet(25)
	log_world("rustdream_bench: post-init quiet reached after [settled_sec + 5]s")
	request_memory_sample("post_settle_ready", "", 0)

	if(client_wait_sec > 0)
		seat_bench_client()

	if(background_load_ms)
		SSrd_background_load.demand_ms = background_load_ms
		SSrd_background_load.wait = world.tick_lag
		SSrd_background_load.can_fire = TRUE
		meter_all_plans = TRUE
		mc_windows = list()

	// Measure 5 seconds of idle server ticks for baseline tick load.
	var/list/idle_tick_summary = list()
	var/list/idle_ticks
	if(!profile_capture_flag && !profile_procs_mode)
		begin_measurement("idle_baseline")
		GLOB.rustdream_bench_counting = FALSE
		sleep(5 SECONDS)
		end_measurement()
		idle_tick_summary = summarize_ticks(tick_samples)
		idle_ticks = tick_samples.Copy()

	// Fresh builds.ndjson for this run.
	fdel("[out_dir]/builds.ndjson")

	// Optional warm-up build+teardown to mint the recycled planet z-level so every
	// measured planet type runs in identical steady-state slot-1 conditions (and we
	// still record the cold z-level mint cost separately in builds.ndjson).
	if(do_warmup)
		var/warmup_planet = length(planets) ? planets[1] : "lava"
		run_one_planet(warmup_planet, 0, is_warmup = TRUE, seed = base_seed, profile_this = FALSE)

	// Dedicated single-terrain-stage profile run?
	if(profile_capture_flag || profile_procs_mode)
		var/target_planet = profile_terrain_target || (length(planets) ? planets[1] : "lava")
		run_one_planet(target_planet, 1, is_warmup = FALSE, seed = base_seed + 101, profile_this = TRUE)
		if(profile_procs_done)
			return
	else
		var/p_idx = 0
		for(var/planet_key in planets)
			p_idx++
			for(var/rep in 1 to reps)
				var/seed = base_seed + p_idx * 100 + rep
				run_one_planet(planet_key, rep, is_warmup = FALSE, seed = seed, profile_this = FALSE)

	var/list/micro = list()
	if(run_microbench && !profile_capture_flag && !profile_procs_mode)
		micro = run_dm_microbenchmarks()

	var/list/summary = list(
		"run_id" = run_id,
		"mode" = mode,
		"byond_version" = world.byond_version,
		"byond_build" = world.byond_build,
		"world_fps" = world.fps,
		"world_tick_lag" = world.tick_lag,
		"log_directory" = GLOB.log_directory,
		"init_world_time" = init_world_time,
		"init_runtimes" = init_runtimes,
		"total_runtimes_end" = GLOB.total_runtimes,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init_ms),
		"subsystem_init_ms" = ss_init_ms,
		"idle_tick_summary" = idle_tick_summary,
		"idle_ticks" = idle_ticks,
		"microbenchmarks" = micro,
		"background_load_ms" = background_load_ms,
		"mc_windows" = mc_windows,
		"profile_terrain_started_wt" = profile_terrain_started_wt,
		"profile_terrain_ended_wt" = profile_terrain_ended_wt,
		"profile_terrain_dur_ms" = round(profile_terrain_dur_ms, 0.01),
		"profile_terrain_changeturfs" = profile_terrain_changeturfs,
		"profile_terrain_raw_swaps" = profile_terrain_raw_swaps,
		"profile_terrain_atoms" = profile_terrain_atoms,
	)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")

	request_memory_sample("pre_shutdown", "", 0)
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("rustdream_bench: COMPLETE, requesting shutdown")
	sleep(2)
	shutdown()

/// A is a standing control for teardown. An unrelated random jungle template
/// must not prevent the ice contact and the failed contact from being exercised.
/obj/structure/overmap/planet/jungle/bench_shared_resident/seed_planet_ruins(datum/space_level/surface_level, planet_type, area/surface_area_type, list/owned_areas)
	if(SSrustdream_bench.mode == "shared_unload")
		return TRUE
	return ..()

/// The failed contact takes the production build failure branch immediately
/// after its terrain and weather ownership have been published.
/obj/structure/overmap/planet/wasteland/bench_failed_slot/seed_planet_ruins(datum/space_level/surface_level, planet_type, area/surface_area_type, list/owned_areas)
	if(SSrustdream_bench.mode != "shared_unload")
		return ..()
	SSrustdream_bench.shared_record["injected_after_commit"] = !!rd_build?.committed_areas
	// A failed map stamp can leave a placed jukebox whose Initialize never
	// assigned its music player. Reproduce the real rollback occupant.
	var/source = REF(src)
	var/obj/machinery/jukebox/partial
	SSatoms.map_loader_begin(source)
	partial = new(locate(footprint.low_x, footprint.low_y, footprint.z_value))
	SSatoms.map_loader_stop(source)
	SSrustdream_bench.shared_record["partial_jukebox"] = !!partial && !partial.music_player
	if(!SSrustdream_bench.shared_record["partial_jukebox"])
		SSrustdream_bench.shared_errors += "The failed stamp missed its uninitialized jukebox"
	SSrustdream_bench.shared_begin_release(src)
	return FALSE

/datum/controller/subsystem/rustdream_bench/proc/shared_census(datum/map_footprint/site)
	var/list/census = audit_footprint(site)
	var/list/rows = list()
	var/open_air = 0
	// Per-type counts, so a census that changes says what appeared or went.
	var/list/movable_types = list()
	for(var/turf/tile as anything in site.get_block())
		var/turf/open/floor = tile
		for(var/atom/movable/thing as anything in tile.contents)
			if(thing == tile.lighting_object)
				continue
			// Weather and lightning visuals come and go on their own.
			if(istype(thing, /obj/effect/temp_visual) || istype(thing, /obj/effect/dummy/lighting_obj))
				continue
			var/mkey = "[thing.type]"
			movable_types[mkey] = (movable_types[mkey] || 0) + 1
		var/datum/gas_mixture/air = isopenturf(tile) ? floor.air : null
		if(air)
			open_air++
		rows += "[tile.type]|[text_ref(tile.loc)]|[text_ref(air)]|[text_ref(tile.lighting_object)]|[text_ref(tile.light)]"
	census["air_tiles"] = open_air
	census["movable_types"] = movable_types
	census["coordinate_digest"] = md5(jointext(rows, "\n"))
	rows.Cut()
	for(var/list/strip as anything in site.level.cordon_strips)
		for(var/turf/wall as anything in block(strip[1], strip[2], site.z_value, strip[3], strip[4], site.z_value))
			rows += "[wall.type]|[text_ref(wall.loc)]|[wall.density]|[wall.opacity]"
	census["cordon_tiles"] = length(rows)
	census["cordon_digest"] = md5(jointext(rows, "\n"))
	return census

/datum/controller/subsystem/rustdream_bench/proc/shared_begin_release(obj/structure/overmap/planet/target)
	var/datum/map_footprint/site = target.footprint
	shared_record["rect"] = list(site.low_x, site.low_y, site.high_x, site.high_y, site.z_value)
	shared_record["slot"] = site.slot_index
	if(target != shared_resident)
		if(target.mapzone != shared_resident.mapzone || site.slot_index != shared_resident.footprint.slot_index + 1)
			shared_errors += "Departing contact did not occupy the next slot beside A"
		shared_record["before"] = shared_census(shared_resident.footprint)
	else if(!target.mapzone.is_last_occupant(site))
		shared_errors += "A was not the last occupant"
	// Exclude the census tick. Prime the monitor so the first and last
	// samples cover complete Tick-to-Tick intervals enclosing the release.
	begin_measurement("teardown")
	while(length(tick_samples) < 2)
		sleep(world.tick_lag)
	tick_samples.Cut()
	shared_start_runtimes = GLOB.total_runtimes
	shared_native_tiles = 0
	rustg_time_reset("shared_release")

/datum/controller/subsystem/rustdream_bench/proc/shared_end_release(obj/structure/overmap/planet/target)
	shared_record["ms"] = rustg_time_milliseconds("shared_release")
	shared_record["runtimes"] = GLOB.total_runtimes - shared_start_runtimes
	shared_record["native_tiles"] = shared_native_tiles
	var/end_tick = GLOB.rustdream_bench_ticks
	while(end_tick == GLOB.rustdream_bench_ticks)
		sleep(world.tick_lag)
	end_measurement()
	shared_record["ticks"] = tick_samples
	var/list/timing = summarize_ticks(tick_samples)
	shared_record["tick_summary"] = timing
	var/list/rect = shared_record["rect"]
	var/size = (rect[3] - rect[1] + 1) * (rect[4] - rect[2] + 1)
	if(shared_native_tiles < size || (target != shared_resident && shared_native_tiles != size))
		shared_errors += "[target.type] released [shared_native_tiles] tiles natively for a [size]-tile slot"
	if(target.loaded || target.mapzone || target.footprint || shared_record["runtimes"])
		shared_errors += "[target.type] failed to release cleanly"
	if(target != shared_resident)
		shared_record["after"] = shared_census(shared_resident.footprint)
		if(json_encode(shared_record["before"]) != json_encode(shared_record["after"]))
			shared_errors += "A census changed during [target.type] teardown"
	var/dirty = 0
	var/area/reset_area = GLOB.areas_by_type[world.area]
	for(var/turf/tile as anything in block(rect[1], rect[2], rect[5], rect[3], rect[4], rect[5]))
		if(tile.type != /turf/open/space/basic || tile.loc != reset_area || (tile.flags_1 & INITIALIZED_1))
			dirty++
	shared_record["dirty_ground"] = dirty
	if(dirty)
		shared_errors += "[dirty] departing tiles were not returned to uninitialized space"
	if(shared_record["ms"] >= 2000 || timing["wall_over_100_ms"])
		shared_errors += "[target.type] exceeded the unload timing target"

/datum/controller/subsystem/rustdream_bench/proc/run_shared_unload()
	shared_errors = list()
	var/list/runs = list()
	var/list/summary = list("log_directory" = GLOB.log_directory, "runs" = runs, "errors" = shared_errors)
	summary["initial_runtimes"] = GLOB.total_runtimes
	shared_resident = new /obj/structure/overmap/planet/jungle/bench_shared_resident(SSovermap.get_unused_overmap_square())
	var/obj/structure/overmap/planet/ice = find_or_spawn_planet("ice")
	var/obj/structure/overmap/planet/failed = new /obj/structure/overmap/planet/wasteland/bench_failed_slot(SSovermap.get_unused_overmap_square())
	for(var/obj/structure/overmap/planet/target in list(shared_resident, ice, failed))
		target.zone_band = zone_band
		target.preserve_level = FALSE
	rand_seed(base_seed)
	shared_resident?.load_level()
	shared_resident?.cancel_despawn_timer()
	if(!shared_resident?.rd_native_ground)
		shared_errors += "A did not load committed jungle terrain"
	else
		rand_seed(base_seed + 1)
		ice?.load_level()
		ice?.cancel_despawn_timer()
		if(ice?.rd_native_ground)
			shared_record = list()
			runs["slot"] = shared_record
			var/turf/ghost_tile = locate(ice.footprint.low_x, ice.footprint.low_y, ice.footprint.z_value)
			var/mob/dead/observer/ghost = new(ghost_tile)
			ghost.forceMove(ghost_tile)
			shared_begin_release(ice)
			ice.unload_level()
			shared_end_release(ice)
			shared_record["observer_restored"] = !QDELETED(ghost) && ghost.loc == ghost_tile
			if(!shared_record["observer_restored"])
				shared_errors += "The slot observer did not retain its coordinate"
			qdel(ghost)
		else
			shared_errors += "B did not load committed ice terrain"
		shared_record = list()
		runs["failure"] = shared_record
		rand_seed(base_seed + 2)
		var/failure = failed.load_level()
		if(failure && shared_record["injected_after_commit"])
			shared_end_release(failed)
		else
			shared_errors += "B missed the intended post-terrain failure"
		shared_record = list()
		runs["last"] = shared_record
		shared_begin_release(shared_resident)
		shared_resident.unload_level()
		shared_end_release(shared_resident)
	var/list/lifecycle_probe = list()
	rd_release_lifecycle_probe(lifecycle_probe)
	summary["lifecycle_probe"] = lifecycle_probe
	if(!lifecycle_probe["ok"])
		shared_errors += "rd_release_lifecycle_probe failed"
	var/list/rim_probe = list()
	rd_release_rim_adjacency_probe(rim_probe)
	summary["rim_adjacency_probe"] = rim_probe
	if(!rim_probe["ok"])
		shared_errors += "rd_release_rim_adjacency_probe failed"
	summary["final_runtimes"] = GLOB.total_runtimes
	summary["passed"] = !length(shared_errors)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/run_classic_parity()
	var/list/cfg = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
	var/list/type_names = islist(cfg["parity_types"]) ? cfg["parity_types"] : list("/datum/planet/lava", "/datum/planet/lava/big")
	var/list/seeds = islist(cfg["parity_seeds"]) ? cfg["parity_seeds"] : list(1042, 2718, 7919, 10007, 13337, 20011, 31415, 42000, 43000, 50021, 61803, 73331, 84521, 91237, 104729, 250007, 500009, 777777, 1234567, 16777215)
	var/list/errors = list()
	var/list/results = list()
	var/total_checks = 0
	var/passed_checks = 0
	for(var/type_text in type_names)
		var/planet_type = text2path(type_text)
		if(!ispath(planet_type, /datum/planet))
			errors += "unknown planet type [type_text]"
			continue
		var/datum/planet/definition = new planet_type
		var/levels = max(1, definition.planet_levels || 1)
		var/p_size = definition.planet_size
		var/list/sizes = islist(cfg["parity_sizes"]) ? cfg["parity_sizes"] : list(p_size)
		if(p_size == MAP_SLOT_SIDE && !islist(cfg["parity_sizes"]))
			sizes = list(MAP_SLOT_SIDE, PLANET_FULL_SIZE)
		var/list/v2_spec = definition.rd_spec(2, TRUE)
		var/list/spec_args = definition.rd_classic_recipe_spec(TRUE, FALSE)
		if(spec_args)
			var/safe = replacetext(replacetext(type_text, "/datum/planet/", ""), "/", "_")
			rustg_file_write(rd_preview_json(spec_args[1]), "[out_dir]/recipe_[safe].json")
			var/list/sidecar = definition.rd_classic_recipe_sidecar(spec_args)
			if(sidecar)
				rustg_file_write(rd_preview_json(sidecar), "[out_dir]/sidecar_[safe].json")
			if(v2_spec)
				rustg_file_write(rd_preview_json(v2_spec), "[out_dir]/spec_[safe].json")
		var/h_classic = definition.rd_type_handle(2)
		var/h_recipe = definition.rd_classic_recipe_handle()
		qdel(definition)
		if(!h_classic || !h_recipe)
			errors += "[type_text]: handles classic=[h_classic] recipe=[h_recipe]"
			continue
		var/type_pass = 0
		var/type_fail = 0
		var/list/sample_hashes = list()
		for(var/sz in sizes)
			for(var/band in 0 to 2)
				for(var/seed in seeds)
					total_checks++
					var/list/req_c = list("width" = sz, "height" = sz, "band" = band, "seed" = seed, "deadline" = null)
					if(levels > 1)
						req_c["levels"] = levels
					var/list/req_r = list("width" = sz, "height" = sz, "band" = band, "seed" = seed, "deadline" = null)
					var/jc = RD_CALL("rd_planet_submit")(h_classic, req_c)
					var/jr = RD_CALL("rd_recipe_submit")(h_recipe, req_r)
					var/sc = jc ? rd_job_wait(jc) : -1
					var/sr = isnum(jr) && jr > 0 ? rd_job_wait(jr) : -1
					if(sc != sr)
						type_fail++
						errors += "[type_text] sz=[sz] band=[band] seed=[seed]: status classic=[sc] recipe=[sr]"
					else if(sc == RD_JOB_DONE)
						var/list/ic = RD_CALL("rd_planet_info")(jc)
						var/list/ir = RD_CALL("rd_planet_info")(jr)
						var/dc = RD_CALL("rd_planet_dump")(jc)
						var/dr = RD_CALL("rd_planet_dump")(jr)
						if(ic["hash"] != ir["hash"] || dc != dr)
							type_fail++
							errors += "[type_text] sz=[sz] band=[band] seed=[seed]: mismatch classic=[ic["hash"]] recipe=[ir["hash"]] dump_eq=[dc == dr]"
						else
							type_pass++
							passed_checks++
							if(length(sample_hashes) < 6)
								sample_hashes += list(list("size" = sz, "band" = band, "seed" = seed, "hash" = ic["hash"], "classic_ms" = ic["gen_ms"], "recipe_ms" = ir["gen_ms"]))
					else
						var/ec = jc ? RD_CALL("rd_job_error")(jc) : "no job"
						var/er = isnum(jr) && jr > 0 ? RD_CALL("rd_job_error")(jr) : "[jr]"
						if(ec != er)
							type_fail++
							errors += "[type_text] sz=[sz] band=[band] seed=[seed]: error mismatch classic=[ec] recipe=[er]"
						else
							type_pass++
							passed_checks++
					if(jc)
						RD_CALL("rd_job_free")(jc)
					if(isnum(jr) && jr > 0)
						RD_CALL("rd_job_free")(jr)
					CHECK_TICK
		results += list(list("type" = type_text, "levels" = levels, "sizes" = sizes, "passed" = type_pass, "failed" = type_fail, "samples" = sample_hashes))
	var/list/summary = list(
		"mode" = "classic_parity",
		"subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()),
		"total_checks" = total_checks,
		"passed_checks" = passed_checks,
		"results" = results,
		"errors" = errors,
		"passed" = !length(errors) && total_checks > 0 && passed_checks == total_checks,
	)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()

#include "planet_abandon.dm"
#endif
