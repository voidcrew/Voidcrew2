#ifdef RUSTDREAM_BENCH
/// A playing round with occupied terrain, two independent ships and ordinary MC work.
/datum/controller/subsystem/rustdream_bench
	var/list/busy_marks
	var/list/busy_seeds

/datum/controller/subsystem/rustdream_bench/proc/busy_mark(label, list/detail)
	var/list/mark = list("label" = label, "wt" = world.time, "ms" = rustg_time_milliseconds("busy_round"),
		"fires" = list(SSair.times_fired, SSmobs.times_fired, SSmachines.times_fired), "detail" = detail)
	busy_marks += list(mark)
	rustg_file_append("[json_encode(mark)]\n", "[out_dir]/marks.ndjson")

/datum/controller/subsystem/rustdream_bench/proc/busy_contact(key, worker_seed)
	var/obj/structure/overmap/planet/site = find_or_spawn_planet(key)
	if(!site || site.loaded || site.rd_prewarm)
		throw EXCEPTION("Expected cold [key] contact")
	site.zone_band = zone_band
	busy_seeds[site] = worker_seed
	return site

/obj/structure/overmap/planet/rd_prepare_plan(worker_seed)
	return ..(SSrustdream_bench?.busy_seeds?[src] || worker_seed)

/// Count real shipboard processing registrations and put living mobs on breathable decks.
/datum/controller/subsystem/rustdream_bench/proc/busy_ship(obj/structure/overmap/ship/ship)
	var/obj/docking_port/mobile/port = ship?.shuttle
	if(!port)
		throw EXCEPTION("Missing crew hull")
	var/machines = 0
	var/air_machines = 0
	var/mice = 0
	for(var/turf/tile as anything in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(!tile || !port.shuttle_areas[tile.loc])
			continue
		for(var/obj/machinery/machine in tile)
			machines += (machine in SSmachines.processing)
			air_machines += (machine in SSair.atmos_machinery)
		if(mice < 4 && isfloorturf(tile) && tile.return_air()?.return_pressure() > 60 && !tile.is_blocked_turf())
			var/mob/living/basic/mouse/mouse = new(tile)
			mouse.ai_controller?.set_ai_status(AI_STATUS_ON)
			mice++
	if(!machines || !air_machines || !mice)
		throw EXCEPTION("[ship] lacks the required workload ([machines] machines, [air_machines] atmos machines, [mice] mice)")
	return list("ship" = ship.name, "machines" = machines, "atmos_machines" = air_machines, "mice" = mice)

/datum/controller/subsystem/rustdream_bench/proc/busy_ready(obj/structure/overmap/planet/site, success)
	SIGNAL_HANDLER
	busy_mark(site.type == /obj/structure/overmap/planet/ice/deep/full ? "full_ready" : "packed_ready",
		list("success" = success, "native_ground" = site.rd_native_ground, "width" = site.footprint?.get_width(),
		"height" = site.footprint?.get_height(), "levels" = site.footprint?.get_stack_z_values(),
		"slot" = site.footprint?.slot_index, "berths" = !!(site.reserve_dock && site.reserve_dock_secondary)))

/datum/controller/subsystem/rustdream_bench/proc/busy_prepare_round(list/report)
	var/obj/structure/overmap/ship/phalanx = SSovermap.initial_ship
	if(!findtext(phalanx?.name, "Phalanx"))
		phalanx = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/phalanx)
	if(air_scenario)
		rand_seed(base_seed) // Choose the same Goon layout regardless of round-start scheduling.
	var/obj/structure/overmap/ship/other = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/goon)
	report["ships"] = list(busy_ship(phalanx), busy_ship(other))
	var/list/residents = list()
	report["residents"] = list()
	for(var/key in list("beach", "jungle", "wasteland"))
		var/seed = base_seed + 1 + length(residents)
		var/obj/structure/overmap/planet/site = busy_contact(key, seed)
		site.preserve_level = TRUE
		rand_seed(seed)
		if(site.load_level() || !site.loaded)
			throw EXCEPTION("Resident [key] could not load")
		var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[site.planet_key]
		if(tracker && !tracker.populated)
			SSplanet_mobs.spawn_planet_mobs(tracker)
		residents += site
		var/list/resident = list("key" = key, "seed" = seed, "slot" = site.footprint.slot_index, "z" = site.footprint.z_value,
			"managed" = tracker?.spawned_count, "awake" = live_resident_mobs(site, TRUE))
		report["residents"] += list(resident)
		busy_mark("resident", resident)
	return list(phalanx, other, residents)

/datum/controller/subsystem/rustdream_bench/proc/busy_course(list/report)
	var/list/setup = busy_prepare_round(report)
	var/obj/structure/overmap/ship/phalanx = setup[1]
	var/obj/structure/overmap/ship/other = setup[2]
	var/list/residents = setup[3]
	if(air_scenario)
		busy_air_course(other.shuttle, report)
		return
	var/obj/structure/overmap/planet/full = busy_contact("ice_deep_full", base_seed)
	var/obj/structure/overmap/planet/packed = busy_contact("lava", base_seed + 4)
	RegisterSignal(full, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(busy_ready))
	RegisterSignal(packed, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(busy_ready))
	phalanx.forceMove(get_turf(full))
	phalanx.full_stop()
	// The Goon charts the packed site and continues its flight. Only the Phalanx lands.
	other.full_stop()
	if(get_turf(other) == get_turf(packed))
		other.forceMove(get_turf(full))
	rand_seed(base_seed)
	meter_all_plans = TRUE
	tick_monitor_active = TRUE
	landing_subsystem_ms = list()
	rustg_time_reset("bench_tick_wall")
	busy_mark("idle", list("pipenets" = length(SSair.networks), "living" = length(GLOB.mob_living_list)))
	sleep(20 SECONDS)
	busy_mark("full_request")
	phalanx.overmap_object_act(null, full)
	var/deadline = world.time + 2 MINUTES
	while(!full.loading && !full.loaded && world.time < deadline)
		sleep(world.tick_lag)
	if(!full.loading || full.loaded)
		throw EXCEPTION("Missed concurrent survey window")
	busy_mark("packed_request")
	other.request_site_load(packed, null)
	deadline = world.time + 4 MINUTES
	while((phalanx.loc != full || phalanx.state != OVERMAP_SHIP_IDLE || !packed.loaded || packed.rd_build || full.rd_build) && world.time < deadline)
		sleep(world.tick_lag)
	if(phalanx.loc != full || phalanx.shuttle_is_in_transit() || !packed.loaded || !full.rd_native_ground || !packed.rd_native_ground || !full.footprint?.is_whole_level() || length(full.footprint.get_stack_z_values()) != 3 || !packed.footprint?.slot_index)
		throw EXCEPTION("Incomplete landing or packed survey")
	busy_mark("launch_request")
	COOLDOWN_RESET(phalanx, undock_cooldown)
	var/refusal = phalanx.undock()
	if(refusal)
		throw EXCEPTION("[refusal]")
	deadline = world.time + 2 MINUTES
	while((phalanx.loc == full || phalanx.state != OVERMAP_SHIP_FLYING || !phalanx.shuttle_is_in_transit()) && world.time < deadline)
		sleep(world.tick_lag)
	if(phalanx.loc == full || !phalanx.shuttle_is_in_transit())
		throw EXCEPTION("Phalanx failed to return to transit")
	for(var/obj/structure/overmap/planet/site as anything in list(full, packed))
		site.cancel_despawn_timer()
		site.preserve_level = FALSE
		site.rd_approach_release_at = world.time
		busy_mark(site == full ? "full_unload" : "packed_unload")
		if(!site.unload_level() || site.loaded || site.footprint)
			throw EXCEPTION("Unload failed: [site.get_interior_release_blocker()]")
	busy_mark("complete")
	sleep(world.tick_lag)
	report["remaining_residents"] = list()
	for(var/obj/structure/overmap/planet/site as anything in residents)
		report["remaining_residents"] += list(list("loaded" = site.loaded, "awake" = live_resident_mobs(site)))

/datum/controller/subsystem/rustdream_bench/proc/add_round_helper_counters(list/report)
	if(GLOB.position_lookup_mode == 2 || (GLOB.rd_bench_round_helpers && GLOB.position_lookup_mode == 1))
		report["position_lookup_lifecycle"] = check_position_lookup_lifecycle()
	report["position_lookup_mode"] = GLOB.position_lookup_mode
	report["position_lookup_checks"] = GLOB.position_lookup_checks
	report["position_lookup_mismatches"] = GLOB.position_lookup_mismatches
	report["optimize_signal_updates"] = GLOB.optimize_signal_updates

/datum/controller/subsystem/rustdream_bench/proc/run_busy_round()
	var/list/report = list("mode" = mode, "seed" = base_seed, "subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()),
		"native_lighting" = !!SSlighting.rd_native, "tick_lag" = world.tick_lag, "log_directory" = GLOB.log_directory)
	busy_marks = list()
	busy_seeds = list()
	rustg_time_reset("bench_build")
	rustg_time_reset("busy_round")
	var/runtimes = GLOB.total_runtimes
	report["boot_runtimes"] = runtimes
	rdprof_begin_sample()
	try
		busy_course(report)
	catch(var/exception/error)
		report["error"] = "[error.desc] ([error.file]:[error.line])"
	rdprof_end_sample()
	add_round_helper_counters(report)
	tick_monitor_active = FALSE
	landing_subsystem_ms = null
	report["ticks"] = tick_samples
	report["marks"] = busy_marks
	report["runtimes"] = GLOB.total_runtimes - runtimes
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()
#endif
