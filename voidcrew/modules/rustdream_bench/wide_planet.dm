#ifdef RUSTDREAM_BENCH
// Apply the paired run's real configuration after disk settings load and before
// any subsystem (in particular lighting) caches its backend.
/datum/controller/master/OnConfigLoad()
	var/path = "data/rustdream_bench_job.json"
	if(fexists(path))
		var/list/job = json_decode(file2text(path))
		if(islist(job) && job["mode"] == "connected_round" && !isnull(job["native_lighting"]))
			CONFIG_SET(number/rustdream_native_lighting, !!job["native_lighting"])
		if(islist(job) && job["mode"] == "target_goal")
			CONFIG_SET(string/tts_http_url, "")
			CONFIG_SET(number/rustdream_native_lighting, !isnull(job["native_lighting"]) ? !!job["native_lighting"] : 1)
			CONFIG_SET(flag/enable_stacked_planets, TRUE)
			CONFIG_SET(flag/rustdream_checked_unload, TRUE)
			CONFIG_SET(flag/rustdream_recipe_planets, !isnull(job["rustdream_recipe_planets"]) ? !!job["rustdream_recipe_planets"] : TRUE)
			CONFIG_SET(flag/rustdream_classic_recipes, !isnull(job["rustdream_classic_recipes"]) ? !!job["rustdream_classic_recipes"] : TRUE)
			if(job["rustdream_big_planet"])
				CONFIG_SET(string/rustdream_big_planet, job["rustdream_big_planet"])
		if(islist(job) && (job["mode"] in list("wide_idle", "wide_planet")))
			CONFIG_SET(string/rustdream_big_planet, job["rustdream_big_planet"] || "")
			CONFIG_SET(number/rustdream_native_lighting, !!job["native_lighting"])
			CONFIG_SET(flag/rustdream_checked_unload, TRUE)
			if(job["mycelial_after_wide"])
				CONFIG_SET(flag/rustdream_recipe_planets, FALSE)
		if(islist(job) && !isnull(job["boot_world_size"]))
			var/boot_side = round(text2num("[job["boot_world_size"]]"))
			if(boot_side > world.maxx && boot_side <= PLANET_LARGE_SIZE)
				SSmapping.rd_original_maxx = world.maxx
				SSmapping.rd_original_maxy = world.maxy
				world.maxx = boot_side
				world.maxy = boot_side
	return ..()

/datum/controller/subsystem/rustdream_bench
	var/wide_residents = FALSE
	var/mycelial_after_wide = FALSE
	var/wide_after_idle
	var/list/wide_cert
	var/list/wide_checked_region
	var/wide_release_z
	var/wide_ready_ms
	var/wide_load_success

// Capture the same final atomic certificate production uses before publishing
// this z for reuse. Never re-run a mutating release operation for measurement.
/datum/space_level/rd_checked_bands(list/rect, datum/rd_planet_plan/budget, area/reset, list/vacated, atomic = FALSE)
	. = ..()
	if(z_value == SSrustdream_bench?.wide_release_z && islist(.))
		var/list/cert = .
		var/list/record = list("z" = z_value, "rect" = rect.Copy(), "checked" = cert["checked"],
			"clean" = cert["clean"], "exceptions" = cert["exception_count"], "registrations" = cert["registration_count"],
			"conflicts" = length(cert["conflicts"]), "written_behind" = length(cert["written_behind"]),
			"plane_links" = cert["plane_links"], "resized" = cert["resized"])
		if(atomic)
			record["publication"] = "checked bands"
			SSrustdream_bench.wide_cert = record
		else
			SSrustdream_bench.wide_checked_region = record

/datum/space_level/rd_seal_wide_region(list/rect, area/reset)
	. = ..()
	if(. == 1 && z_value == SSrustdream_bench?.wide_release_z && SSrustdream_bench.wide_checked_region?["clean"])
		var/list/record = SSrustdream_bench.wide_checked_region.Copy()
		record["publication"] = "read-only verification"
		SSrustdream_bench.wide_cert = record

/datum/controller/subsystem/rustdream_bench/proc/wide_begin(phase)
	begin_measurement(phase)
	if(phase != "idle")
		landing_subsystem_ms = list()
	// Drop the leading partial world-tick interval, then reset the independent
	// active-work histogram. Its stderr record includes exact maximum and count.
	var/start_tick = GLOB.rustdream_bench_ticks
	while(GLOB.rustdream_bench_ticks == start_tick)
		sleep(world.tick_lag)
	tick_samples.Cut()
	RD_CALL("rd_test_level_sample")("wp140_[phase]_start")
	rustg_time_reset("wide_operation")

/datum/controller/subsystem/rustdream_bench/proc/wide_end(phase)
	var/elapsed = rustg_time_milliseconds("wide_operation")
	// Include the full tick that enclosed the final synchronous work.
	var/end_tick = GLOB.rustdream_bench_ticks
	while(GLOB.rustdream_bench_ticks == end_tick)
		sleep(world.tick_lag)
	RD_CALL("rd_test_level_sample")("wp140_[phase]_end")
	end_measurement()
	landing_subsystem_ms = null
	var/list/metrics = summarize_ticks(tick_samples)
	var/slow = 0
	var/list/slow_mc_ticks = list()
	for(var/list/sample as anything in tick_samples)
		if(sample["wall_ms"] > 50)
			slow++
		var/list/subsystems = sample["subsystem_ms"]
		var/mc_ms = 0
		for(var/name in subsystems)
			mc_ms += subsystems[name]
		if(mc_ms >= 40)
			slow_mc_ticks += list(list("wt" = sample["wt"], "mc_ms" = mc_ms, "subsystems" = subsystems, "dispatches_over_60_ms" = sample["dispatches_over_60_ms"]))
	if(phase != "idle")
		metrics["mc_ticks_at_least_40_ms"] = slow_mc_ticks
	metrics["wall_over_50_ms"] = slow
	metrics["elapsed_ms"] = elapsed
	return metrics

/datum/controller/subsystem/rustdream_bench/proc/wide_save(list/report, milestone)
	report["milestone"] = milestone
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	log_world("Wide planet benchmark: [milestone]")

/datum/controller/subsystem/rustdream_bench/proc/run_wide_planet()
	var/list/init_times = collect_subsystem_init_times()
	var/list/report = list("mode" = mode, "requested" = CONFIG_GET(string/rustdream_big_planet), "wide_after_idle" = wide_after_idle,
		"native_lighting" = !!SSlighting.rd_native, "checked_unload" = !!SSrd_cleanup.can_fire,
		"seed" = base_seed, "world" = list(world.maxx, world.maxy, world.maxz),
		"clients" = length(GLOB.clients), "log_directory" = GLOB.log_directory,
		"subsystem_init_total_ms" = subsystem_init_total_ms(init_times), "subsystem_init_ms" = init_times,
		"boot_runtimes" = GLOB.total_runtimes, "residents" = list())
	wide_save(report, "playing")
	var/start_runtimes = GLOB.total_runtimes
	try
		var/expected_side = 255
		if(world.maxx != expected_side || world.maxy != expected_side || length(GLOB.clients))
			throw EXCEPTION("Expected a headless [expected_side] square world")
		if(!!SSlighting.rd_native != !!CONFIG_GET(number/rustdream_native_lighting))
			throw EXCEPTION("Requested lighting backend unavailable")
		report["pre_expansion_xy"] = list(SSmapping.rd_original_maxx, SSmapping.rd_original_maxy)
		if((report["requested"] && (SSmapping.rd_original_maxx != 255 || SSmapping.rd_original_maxy != 255)) || SSmapping.reservation_can_ever_fit(231, 1) || !SSspatial_grid.get_cell_of(locate(expected_side, expected_side, 1)))
			throw EXCEPTION("Transit capacity or far corner spatial grid disagrees with expected bounds")
		report["quiet_wait_seconds"] = wait_for_post_init_quiet()
		request_memory_sample("post_init")
		wide_begin("idle")
		sleep(10 SECONDS)
		report["idle"] = wide_end("idle")
		if(world.maxx != expected_side || world.maxy != expected_side)
			throw EXCEPTION("Unsurveyed world grew during idle")
		wide_save(report, "idle measured")
		if(mode == "wide_planet")
			if(wide_after_idle)
				if(wide_after_idle != "ice_pair" || report["requested"] || !SSlighting.rd_native || !wide_residents || SSmapping.rd_original_maxx || SSmapping.rd_original_maxy)
					throw EXCEPTION("Late paired course requires flag-off idle, native lighting and three resident planets")
				for(var/obj/structure/overmap/planet/contact as anything in GLOB.overmap_planets)
					if(!QDELETED(contact) && (istype(contact, /obj/structure/overmap/planet/ice/big) || istype(contact, /obj/structure/overmap/planet/lava/big)))
						throw EXCEPTION("Flag-off idle already has a wide contact")
				CONFIG_SET(string/rustdream_big_planet, wide_after_idle)
				var/marker = rd_large_planet_marker()
				if(marker != /obj/structure/overmap/planet/ice/big || !SSmapping.rd_enable_large_planet())
					throw EXCEPTION("Could not enable the paired chart after idle")
				for(var/pass in 1 to 2)
					if(!SSovermap.spawn_dynamic_planet(marker, pass, ZONE_GREEN))
						throw EXCEPTION("Could not place late chart contact [pass]")
				if(world.maxx != expected_side || world.maxy != expected_side)
					throw EXCEPTION("Adding late contacts allocated terrain before the survey")
			var/course_setting = CONFIG_GET(string/rustdream_big_planet)
			report["course_setting"] = course_setting
			if(rd_ruin_builder_enabled() && !wp264_cold_builder)
				report["builder_warm_info"] = wp264_wait_builder_warm(list(replacetext(course_setting, "_pair", "")), ZONE_GREEN)
			wide_course(report, course_setting)
	catch(var/exception/error)
		report["error"] = "[error] ([error.file]:[error.line])"
		landing_subsystem_ms = null
		tick_monitor_active = FALSE
		GLOB.rustdream_bench_counting = FALSE
		measuring_active = FALSE
	report["scenario_runtimes"] = GLOB.total_runtimes - start_runtimes
	report["ruin_builder"] = !!rd_ruin_builder_enabled()
	if(rd_ruin_builder_enabled() && rd_has("handover", 4))
		report["builder_stats"] = RD_CALL("rd_ho_pool_stats")()
	report["passed"] = !report["error"] && (mode == "wide_idle" || report["completed"])
	wide_save(report, "finished")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/wide_survey_finished(obj/structure/overmap/planet/site, success)
	SIGNAL_HANDLER
	wide_ready_ms = rustg_time_milliseconds("wide_operation")
	wide_load_success = success
	UnregisterSignal(site, COMSIG_VOIDCREW_SITE_LOAD_FINISHED)

/datum/controller/subsystem/rustdream_bench/proc/wide_course(list/report, setting)
	var/biome = replacetext(setting, "_pair", "")
	var/pair = setting != biome
	if(mycelial_after_wide)
		report["recipe_enabled_during_wide"] = CONFIG_GET(flag/rustdream_recipe_planets)
		if(report["recipe_enabled_during_wide"] || !wide_residents)
			throw EXCEPTION("Combined course requires a wide survey with the recipe disabled and three residents")
	if(!(biome in list("lava", "ice")) || !rd_can_commit_planet() || !SSrd_cleanup.can_fire)
		throw EXCEPTION("Missing configured wide planet or tile/checked-unload capability")
	var/wanted = rd_large_planet_marker()
	var/obj/structure/overmap/planet/target
	var/obj/structure/overmap/planet/second
	for(var/obj/structure/overmap/planet/site as anything in GLOB.overmap_planets)
		if(!QDELETED(site) && site.type == wanted)
			if(!target)
				target = site
			else if(pair && !second)
				second = site
			else
				throw EXCEPTION("Unexpected extra wide contact on the chart")
	report["wide_contacts"] = list("wanted" = "[wanted]", "pair" = pair, "first" = "[target?.type]", "second" = "[second?.type]",
		"first_loaded" = target?.loaded, "second_loaded" = second?.loaded)
	if(!target || target.loaded || target.mapzone || (pair && (!second || second.loaded || second.mapzone)))
		throw EXCEPTION("Missing cold [wanted] on the chart")
	target.rd_drop_prewarm()
	target.zone_band = zone_band
	target.preserve_level = TRUE
	busy_seeds = list()
	busy_seeds[target] = base_seed
	var/list/resident_sites = list()
	if(wide_residents)
		for(var/key in list("beach", "jungle", "wasteland"))
			var/obj/structure/overmap/planet/site = find_or_spawn_planet(key)
			if(!site)
				throw EXCEPTION("No [key] resident")
			site.rd_drop_prewarm()
			site.zone_band = zone_band
			site.preserve_level = TRUE
			var/seed = base_seed + length(resident_sites) + 1
			busy_seeds[site] = seed
			rand_seed(seed)
			if(site.load_level() || !site.loaded || !site.rd_native_ground || site.footprint?.get_width() != PLANET_MIN_SIZE)
				throw EXCEPTION("Could not load ordinary [key] resident")
			resident_sites += site
			report["residents"] += list(list("biome" = key, "seed" = seed, "width" = site.footprint.get_width(),
				"z" = site.footprint.z_value, "slot" = site.footprint.slot_index))
			wide_save(report, "[key] resident")

	rand_seed(base_seed)
	var/obj/structure/overmap/ship/ship = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/goon)
	if(!ship?.shuttle)
		throw EXCEPTION("Could not create survey hull")
	// Survey while away, so the normal ready signal and berth geometry can be
	// checked before moving the hull on top of a port.
	if(get_turf(ship) == get_turf(target))
		ship.forceMove(SSovermap.get_unused_overmap_square())
	ship.full_stop()
	RegisterSignal(target, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(wide_survey_finished))
	if(world.maxx != 255 || world.maxy != 255)
		throw EXCEPTION("Ordinary residents or ship creation grew the world")
	var/turf/old_tile = locate(97, 83, 2)
	var/old_ref = REF(old_tile)
	var/datum/spatial_grid_cell/old_cell = SSspatial_grid.get_cell_of(old_tile)
	var/list/holders_before = RD_CALL("rd_light_holder_stats")()
	request_memory_sample("before_load", biome)
	wide_save(report, "survey requested")
	rand_seed(base_seed)
	wide_begin("load")
	ship.request_site_load(target, null)
	var/survey_deadline = world.time + 2 MINUTES
	while(isnull(wide_ready_ms) && world.time < survey_deadline)
		sleep(world.tick_lag)
	report["load"] = wide_end("load")
	if(isnull(wide_ready_ms))
		throw EXCEPTION("Survey did not publish a completion signal within two minutes")
	report["load"]["finished_signal_ms"] = wide_ready_ms
	report["load"]["stages"] = stage_records
	var/datum/map_footprint/site = target.footprint
	if(!wide_load_success || !target.loaded || !target.rd_native_ground || !site?.is_whole_level() || site.get_width() != 510 || site.get_height() != 510 || length(site.get_stack_z_values()) != 1)
		throw EXCEPTION("Survey failed to publish a native 510-square single level")
	var/z = site.z_value
	report["survey_world"] = list(world.maxx, world.maxy, world.maxz)
	report["saved_turf_ref_stable"] = (locate(old_ref) == old_tile && REF(old_tile) == old_ref)
	report["saved_grid_cell_stable"] = (SSspatial_grid.get_cell_of(old_tile) == old_cell)
	var/turf/far_corner = locate(510, 510, old_tile.z)
	var/area/default_area = GLOB.areas_by_type[world.area]
	report["expanded_corner_indexed"] = !!(far_corner && far_corner.loc == default_area && SSspatial_grid.get_cell_of(far_corner) && (far_corner in default_area.get_turfs_by_zlevel(old_tile.z)))
	if(!report["saved_turf_ref_stable"] || !report["saved_grid_cell_stable"] || !report["expanded_corner_indexed"] || SSmapping.reservation_can_ever_fit(231, 1))
		throw EXCEPTION("Expansion changed a saved turf reference, grid cell or transit footprint, or omitted the new corner")
	report["footprint"] = list(site.low_x, site.low_y, site.high_x, site.high_y, z)
	var/list/docks = list(target.reserve_dock, target.reserve_dock_secondary)
	var/list/berths = list()
	report["berths"] = berths
	for(var/obj/docking_port/stationary/berth as anything in docks)
		if(!berth || berth.get_docked() || !site.contains_turf(berth.loc))
			throw EXCEPTION("Missing or occupied berth")
		adjust_reserve_dock_to_shuttle(berth, ship.shuttle)
		var/list/bounds = berth.return_coords()
		var/can_dock = ship.shuttle.canDock(berth)
		berths += list(list("bounds" = bounds, "can_dock" = can_dock))
		reset_reserve_dock_to_home(berth)
		if(can_dock != SHUTTLE_CAN_DOCK || !site.contains_coords(bounds[1], bounds[2], z) || !site.contains_coords(bounds[3], bounds[4], z))
			throw EXCEPTION("Hull rejected by berth [length(berths)]")
	report["both_dockable_ms"] = wide_ready_ms
	report["holders_before"] = holders_before
	report["holders_ready"] = RD_CALL("rd_light_holder_stats")()
	report["planned_ruins"] = target.rd_planned_ruins
	report["stamped_at_ready"] = target.rd_stamped_ruins
	var/inspected = 0
	var/blocked = 0
	for(var/list/pad as anything in rd_planet_berth_rectangles())
		var/x = site.low_x + pad["x"]
		var/y = site.low_y + pad["y"]
		for(var/turf/tile as anything in block(locate(x, y, z), locate(x + pad["width"] - 1, y + pad["height"] - 1, z)))
			inspected++
			if(tile.density || tile.planet_river || (locate(/obj/structure/flora) in tile))
				blocked++
			CHECK_TICK
	report["berth_tiles_checked"] = inspected
	report["berth_tiles_obstructed"] = blocked
	if(blocked || inspected != 2 * RESERVE_DOCK_MAX_SIZE_LONG * RESERVE_DOCK_MAX_SIZE_SHORT)
		throw EXCEPTION("Generated landing pads have [blocked] obstructed cells out of [inspected]")
	request_memory_sample("loaded", biome)
	wide_save(report, "both berths dockable")

	// Run the walk before docking, so the ship does not change the measured terrain.
	var/list/walk = wide_walk(site)
	report["walk"] = walk
	wide_save(report, "walk measured")
	ship.forceMove(get_turf(target))
	ship.full_stop()
	for(var/index in 1 to length(docks))
		var/obj/docking_port/stationary/berth = docks[index]
		if(index == 1)
			target.ship_act(null, ship)
		else
			adjust_reserve_dock_to_shuttle(berth, ship.shuttle)
			ship.dock(target, berth)
		var/deadline = world.time + 2 MINUTES
		while((ship.loc != target || berth.get_docked() != ship.shuttle || ship.state != OVERMAP_SHIP_IDLE) && world.time < deadline)
			sleep(world.tick_lag)
		berths[index]["landed"] = (ship.loc == target && berth.get_docked() == ship.shuttle)
		if(!berths[index]["landed"])
			break
		COOLDOWN_RESET(ship, undock_cooldown)
		var/refusal = ship.undock()
		deadline = world.time + 2 MINUTES
		while(!refusal && (ship.loc == target || ship.state != OVERMAP_SHIP_FLYING || !ship.shuttle_is_in_transit()) && world.time < deadline)
			sleep(world.tick_lag)
		berths[index]["launched"] = (!refusal && ship.loc != target && ship.shuttle_is_in_transit())
		if(!berths[index]["launched"])
			break
	wide_save(report, "hull visits measured")
	report["stamped_before_release"] = target.rd_stamped_ruins

	target.preserve_level = FALSE
	target.cancel_despawn_timer()
	target.rd_approach_release_at = world.time
	wide_cert = null
	wide_release_z = z
	wide_checked_region = null
	request_memory_sample("before_unload", biome)
	wide_begin("unload")
	var/released = target.unload_level()
	report["unload"] = wide_end("unload")
	wide_release_z = null
	report["release_certificate"] = wide_cert
	report["released"] = !!(released && !target.loaded && !target.footprint)
	report["pool_pristine"] = RD_CALL("rd_region_pristine")(z, 1, 1, 510, 510, /turf/open/space/basic, GLOB.areas_by_type[world.area])
	request_memory_sample("after_unload", biome)
	var/still_loaded = 0
	for(var/obj/structure/overmap/planet/resident as anything in resident_sites)
		still_loaded += !!(resident.loaded && resident.footprint && resident.footprint.z_value != z)
	report["remaining_residents"] = still_loaded
	if(!report["released"] || !report["pool_pristine"] || !wide_cert?["clean"] || wide_cert["checked"] != 510 * 510)
		throw EXCEPTION("Unload did not certify and return the entire plane")
	if(!walk["arrived"] || !berths[1]["launched"] || !berths[2]["launched"] || still_loaded != length(resident_sites))
		throw EXCEPTION("Walk, hull round trips or resident survival incomplete")
	if(second)
		// First time the same one-wide unload as the single-contact world. Reuse that
		// certified plane for the paired load, keeping the three ordinary sites resident.
		target.preserve_level = TRUE
		target.rd_drop_prewarm()
		rand_seed(base_seed)
		if(target.load_level() || !target.loaded || !target.rd_native_ground)
			throw EXCEPTION("Could not reload the first wide planet for the paired survey")
		var/deadline = world.time + 2 MINUTES
		while(target.rd_build && world.time < deadline)
			sleep(world.tick_lag)
		if(target.rd_build || target.rd_planned_ruins != target.rd_stamped_ruins)
			throw EXCEPTION("First paired planet did not finish its deferred ruins")
		wide_pair(report, target, second, ship, biome)
		target.preserve_level = FALSE
		target.cancel_despawn_timer()
		target.rd_approach_release_at = world.time
		wide_checked_region = null
		wide_cert = null
		wide_release_z = target.footprint.z_value
		var/final_release = target.unload_level()
		wide_release_z = null
		report["pair"]["first_certificate"] = wide_cert
		if(!final_release || target.loaded || target.footprint || !wide_cert?["clean"] || wide_cert["checked"] != 510 * 510)
			throw EXCEPTION("First paired lease failed its final release")
		for(var/obj/structure/overmap/planet/resident as anything in resident_sites)
			if(!resident.loaded || !resident.footprint)
				throw EXCEPTION("An ordinary planet lost its lease during the paired survey")
	if(mycelial_after_wide)
		wide_save(report, "wide course passed")
		CONFIG_SET(flag/rustdream_recipe_planets, TRUE)
		var/list/combined = list("seed" = base_seed, "zone_band" = ZONE_RED, "world_xy" = list(world.maxx, world.maxy),
			"big_planet" = CONFIG_GET(string/rustdream_big_planet), "recipe_enabled" = CONFIG_GET(flag/rustdream_recipe_planets),
			"native_lighting" = !!SSlighting.rd_native, "checked_unload" = !!SSrd_cleanup.can_fire)
		report["mycelial_after_wide"] = combined
		if(!combined["recipe_enabled"] || !combined["checked_unload"] || combined["big_planet"] != setting || world.maxx != 510 || world.maxy != 510)
			throw EXCEPTION("Expected both planet flags on in the expanded world")
		var/list/errors = list()
		combined["errors"] = errors
		mycelial_course = "timing"
		var/combined_result = mycelial_lifecycle(combined, errors)
		if(combined_result != TRUE)
			errors += combined_result || "Mycelial lifecycle ended before completion"
		if(length(errors))
			throw EXCEPTION("Mycelial on the expanded map failed: [jointext(errors, ", ")]")
		var/list/images = combined["recipe_metrics"]?["image_counts"]
		if(length(images) != 3 || !images[1] || !images[2] || !images[3])
			throw EXCEPTION("Missing Mycelial terrain images on a depth of the expanded map")
		var/remaining = 0
		for(var/obj/structure/overmap/planet/resident as anything in resident_sites)
			remaining += !!(resident.loaded && resident.rd_native_ground && resident.footprint?.get_width() == PLANET_MIN_SIZE)
		combined["remaining_residents"] = remaining
		if(remaining != 3)
			throw EXCEPTION("Mycelial changed an ordinary resident on the expanded map")
	report["completed"] = TRUE

/// Measure the additional resident in a separate course after the first has been visited.
/datum/controller/subsystem/rustdream_bench/proc/wide_pair(list/report, obj/structure/overmap/planet/first, obj/structure/overmap/planet/second, obj/structure/overmap/ship/ship, biome)
	var/datum/map_footprint/first_site = first.footprint
	var/obj/docking_port/stationary/first_port = first.reserve_dock
	var/obj/docking_port/stationary/first_secondary = first.reserve_dock_secondary
	var/turf/witness = get_turf(first_port)
	var/turf/secondary_anchor = get_turf(first_secondary)
	var/saved_type = witness.type
	var/area/saved_area = witness.loc
	var/list/pair = list("first_z" = first_site.z_value, "before_maxz" = world.maxz)
	report["pair"] = pair
	second.rd_drop_prewarm()
	second.zone_band = zone_band
	second.preserve_level = TRUE
	busy_seeds[second] = base_seed + 4
	rand_seed(base_seed + 4)
	request_memory_sample("one_wide", biome)
	wide_begin("second_load")
	var/refusal = second.load_level()
	pair["load"] = wide_end("second_load")
	var/datum/map_footprint/second_site = second.footprint
	if(refusal || !second.loaded || !second.rd_native_ground || !second_site?.is_whole_level() || second_site.get_width() != 510 || second_site.get_height() != 510 || second_site.z_value == first_site.z_value)
		throw EXCEPTION("Second independent 510-square lease failed ([refusal])")
	var/second_z = second_site.z_value
	pair["second_z"] = second_z
	pair["after_maxz"] = world.maxz
	var/list/fit_checks = list()
	pair["berths"] = fit_checks
	for(var/obj/structure/overmap/planet/owner as anything in list(first, second))
		for(var/obj/docking_port/stationary/port as anything in list(owner.reserve_dock, owner.reserve_dock_secondary))
			if(!port || !owner.footprint.contains_turf(get_turf(port)))
				throw EXCEPTION("Misplaced berth on z[owner.footprint.z_value]")
			var/turf/before = get_turf(port)
			var/turf/home = locate(port.reserve_home_x, port.reserve_home_y, port.reserve_home_z)
			adjust_reserve_dock_to_shuttle(port, ship.shuttle)
			var/dock_result = ship.shuttle.canDock(port)
			reset_reserve_dock_to_home(port)
			var/turf/after = get_turf(port)
			fit_checks += list(list("before" = list(before.x, before.y, before.z), "home" = list(port.reserve_home_x, port.reserve_home_y, port.reserve_home_z),
				"after" = list(after?.x, after?.y, after?.z), "can_dock" = dock_result))
			if(!home || before != home || after != home)
				throw EXCEPTION("Berth did not return to its recorded home on z[owner.footprint.z_value]")
			if(dock_result != SHUTTLE_CAN_DOCK)
				throw EXCEPTION("Occupied wide pair refused hull on z[owner.footprint.z_value]")
	request_memory_sample("two_wide_ready", biome)
	var/deadline = world.time + 2 MINUTES
	while(second.rd_build && world.time < deadline)
		sleep(world.tick_lag)
	pair["planned"] = second.rd_planned_ruins
	pair["stamped"] = second.rd_stamped_ruins
	if(second.rd_build || second.rd_stamped_ruins != second.rd_planned_ruins)
		throw EXCEPTION("Second wide site failed to finish its distant ruins")
	request_memory_sample("two_wide_settled", biome)
	second.preserve_level = FALSE
	second.cancel_despawn_timer()
	second.rd_approach_release_at = world.time
	wide_cert = null
	wide_release_z = second_z
	wide_checked_region = null
	wide_begin("second_unload")
	var/released = second.unload_level()
	pair["unload"] = wide_end("second_unload")
	pair["certificate"] = wide_cert
	wide_release_z = null
	if(!released || second.loaded || second.footprint || !wide_cert?["clean"] || wide_cert["checked"] != 510 * 510)
		throw EXCEPTION("Second footprint failed checked release")
	var/list/first_checks = list("loaded" = !!first.loaded, "same_footprint" = first.footprint == first_site,
		"same_owner" = first_site.owner == first, "same_primary_port" = first.reserve_dock == first_port,
		"same_secondary_port" = first.reserve_dock_secondary == first_secondary, "primary_at_anchor" = get_turf(first.reserve_dock) == witness,
		"secondary_at_anchor" = get_turf(first.reserve_dock_secondary) == secondary_anchor, "same_ground" = witness.type == saved_type, "same_area" = witness.loc == saved_area)
	pair["first_checks"] = first_checks
	pair["first_survived"] = TRUE
	for(var/check in first_checks)
		if(!first_checks[check])
			pair["first_survived"] = FALSE
	if(!pair["first_survived"])
		throw EXCEPTION("Returning the second plane changed the first wide lease")
	request_memory_sample("one_wide_after_release", biome)

// A scripted surveyor walks one cardinal Move at a time. Search runs outside
// the timed window. A naturally open route gets first choice; a disconnected
// cave may need ordinary mineable rock drilled. Record every such tile.
/datum/controller/subsystem/rustdream_bench/proc/wide_corner(datum/map_footprint/site, far_side)
	var/x = far_side ? site.high_x : site.low_x
	var/y = far_side ? site.high_y : site.low_y
	var/sign = far_side ? -1 : 1
	for(var/radius in 0 to 20)
		for(var/delta in 0 to radius)
			for(var/turf/tile as anything in list(locate(x + sign*radius, y + sign*delta, site.z_value), locate(x + sign*delta, y + sign*radius, site.z_value)))
				if(isopenturf(tile) && !isspaceturf(tile) && !isopenspaceturf(tile) && !tile.is_blocked_turf())
					return tile

/datum/controller/subsystem/rustdream_bench/proc/wide_route(datum/map_footprint/site, turf/start, turf/goal, allow_mining, list/blocked)
	// Best-first bins are indexed by remaining cardinal distance. Retain a
	// predecessor per visited coordinate, so unreachable pockets terminate.
	var/list/bins = new /list(site.get_width() + site.get_height() + 10)
	var/best = abs(goal.x - start.x) + abs(goal.y - start.y) + 1
	bins[best] = list(start)
	var/list/parent = list()
	parent[start] = start
	var/expanded = 0
	while(best <= length(bins))
		var/list/bin = bins[best]
		if(!length(bin))
			best++
			continue
		var/turf/here = bin[length(bin)]
		bin.len--
		if(here == goal)
			var/list/path = list()
			while(here != start)
				path += here
				here = parent[here]
			return reverseList(path)
		// Keep the purely open search bounded. The second pass includes all
		// walkable ground too, and can exhaust the whole finite footprint.
		if(++expanded > 8192 && !allow_mining)
			return null
		for(var/direction as anything in GLOB.cardinals)
			var/turf/next = get_step(here, direction)
			if(!site.contains_turf(next) || parent[next] || blocked?[next])
				continue
			var/drillable = allow_mining && istype(next, /turf/closed/mineral) && !istype(next, /turf/closed/mineral/strong) && !istype(next, /turf/closed/mineral/gibtonite)
			if(!drillable && (!isopenturf(next) || isspaceturf(next) || isopenspaceturf(next) || next.is_blocked_turf()))
				continue
			parent[next] = here
			var/priority = 1 + abs(goal.x - next.x) + abs(goal.y - next.y) + (drillable ? 8 : 0)
			if(!bins[priority])
				bins[priority] = list()
			bins[priority] += next
			best = min(best, priority)
		CHECK_TICK

/datum/controller/subsystem/rustdream_bench/proc/wide_walk(datum/map_footprint/site)
	var/list/result = list("steps" = 0, "rocks_drilled" = 0, "arrived" = FALSE)
	var/turf/start = wide_corner(site, FALSE)
	var/turf/goal = wide_corner(site, TRUE)
	if(!start || !goal)
		result["error"] = "Missing open turf within 20 tiles of a corner"
		return result
	result["from"] = list(start.x, start.y, start.z)
	result["to"] = list(goal.x, goal.y, goal.z)
	var/list/route = wide_route(site, start, goal, FALSE)
	if(!route)
		route = wide_route(site, start, goal, TRUE)
	if(!route)
		result["error"] = "No connected route through open or mineable terrain"
		return result
	result["planned_steps"] = length(route)
	result["initial_route_steps"] = length(route)
	var/list/blocked = list()
	var/route_index = 1
	var/reroutes = 0
	var/mob/living/basic/surveyor = new(start)
	ADD_TRAIT(surveyor, TRAIT_GODMODE, "wide_planet_bench")
	wide_begin("walk")
	while(surveyor.loc != goal && route_index <= length(route))
		var/turf/next = route[route_index]
		var/adjacent = site.contains_turf(next) && surveyor.z == next.z && abs(surveyor.x - next.x) + abs(surveyor.y - next.y) == 1
		if(adjacent && istype(next, /turf/closed/mineral) && !istype(next, /turf/closed/mineral/strong) && !istype(next, /turf/closed/mineral/gibtonite))
			var/turf/closed/mineral/rock = next
			rock.gets_drilled(null)
			result["rocks_drilled"]++
		if(adjacent)
			surveyor.Move(next, get_dir(surveyor, next))
		if(surveyor.loc != next)
			// A deferred ruin or a wandering mob can change a route after it was planned.
			// Continue from the real position, recording detours and retaining normal Move().
			if(adjacent)
				blocked[next] = TRUE
			var/turf/here = get_turf(surveyor)
			if(!site.contains_turf(here) || ++reroutes > 32)
				result["error"] = "Surveyor left the site or exhausted its detours"
				break
			route = wide_route(site, here, goal, TRUE, blocked)
			if(!length(route))
				result["error"] = "No route from ([here.x],[here.y]) after obstruction"
				break
			result["planned_steps"] = result["steps"] + length(route)
			route_index = 1
			sleep(world.tick_lag)
			continue
		result["steps"]++
		route_index++
		sleep(world.tick_lag)
	result["reroutes"] = reroutes
	result["timing"] = wide_end("walk")
	result["arrived"] = surveyor.loc == goal
	result["last"] = list(surveyor.x, surveyor.y, surveyor.z)
	qdel(surveyor)
	return result
#endif
