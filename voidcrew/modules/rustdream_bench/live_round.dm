#ifdef RUSTDREAM_BENCH
/// Matched landings in a playing round, including reuse of the second slot.
/datum/controller/subsystem/rustdream_bench/proc/run_live_landings()
	var/list/errors = list()
	var/list/report = list("mode" = mode, "planet" = planets[1], "zone_band" = zone_band, "worker_seed" = base_seed, "log_directory" = GLOB.log_directory, "errors" = errors)
	// Keep ordinary round runtime handling for nested ship and planet initializers.
	measure_live_landings(report, errors)
	if(!report["reload"] || !report["after_legacy"] || !report["after_whole"])
		errors += "The scenario ended before the reload and release censuses completed"
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	sleep(2)
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/landing_idle_baseline()
	begin_measurement("idle_baseline")
	GLOB.rustdream_bench_counting = FALSE
	sleep(5 SECONDS)
	end_measurement()
	// The first interval starts part way through a tick.
	if(length(tick_samples))
		tick_samples.Cut(1, 2)
	return summarize_ticks(tick_samples)

/datum/controller/subsystem/rustdream_bench/proc/measure_live_landings(list/report, list/errors)
	sleep(5 SECONDS)
	if(client_wait_sec > 0)
		seat_bench_client()
	wait_for_post_init_quiet()
	report["subsystem_init_total_ms"] = subsystem_init_total_ms(collect_subsystem_init_times())
	report["round_started"] = SSticker.HasRoundStarted()
	report["clients"] = length(GLOB.clients)
	report["idle_before_fresh"] = landing_idle_baseline()
	var/obj/structure/overmap/planet/resident = find_or_spawn_planet(planets[1])
	landing_records = list()
	rustg_time_reset("rd_landings")
	report["fresh"] = measure_resident_or_neighbor(resident, errors)
	rustg_file_write(json_encode(report), "[out_dir]/landings.json")
	if(!resident?.loaded)
		return
	if(resident.footprint.slot_index != 1)
		errors += "Fresh landing missed slot 1"
	var/datum/map_footprint/home = resident.footprint
	var/list/rect = map_slot_rect(home.tenant_class, 2)
	report["before_ship"] = substrate_census(rect, home.z_value)
	var/obj/structure/overmap/ship/ship = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/goon)
	if(ship?.shuttle)
		adjust_reserve_dock_to_shuttle(resident.reserve_dock, ship.shuttle)
		ship.dock(resident, resident.reserve_dock, instant = TRUE)
		var/deadline = world.time + 30 SECONDS
		while(resident.reserve_dock.get_docked() != ship.shuttle && world.time < deadline)
			sleep(world.tick_lag)
	report["ship_docked"] = !!(ship?.shuttle && resident.reserve_dock.get_docked() == ship.shuttle)
	if(!report["ship_docked"])
		errors += "Goon hull did not dock on the resident surface"
	var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[resident.planet_key]
	if(tracker && !tracker.populated)
		SSplanet_mobs.spawn_planet_mobs(tracker)
	report["managed_mobs"] = tracker?.spawned_count
	live_resident_mobs(resident, wake = TRUE)
	report["before_neighbor"] = substrate_census(rect, home.z_value)
	var/list/boundary = list()
	report["boundary"] = boundary
	boundary["before_neighbor"] = landing_boundary(home, rect)
	report["idle_before_neighbor"] = landing_idle_baseline()
	// Put both subscribers outside the slot and keep them stationary until tested.
	var/turf/watched = locate(rect[1], rect[2] + 15, home.z_value)
	var/obj/effect/abstract/rd_range_witness/witness = new(locate(watched.x - 1, watched.y, watched.z))
	witness.arm(watched)
	report["awake_before"] = live_resident_mobs(resident)
	report["weather_site"] = !!resident.weather_site
	if(resident.weather_site && !resident.weather_site.has_active_weather())
		resident.weather_site.active_weather = SSweather.run_weather(/datum/weather/sand_storm/harmless, home.z_value, null, resident.weather_site)
	report["active_weather"] = resident.weather_site?.active_weather?.type
	if(!resident.weather_site?.has_active_weather())
		errors += "Resident had no active weather at the neighbor landing"
	var/obj/structure/overmap/planet/neighbor = find_or_spawn_planet(planets[1])
	report["neighbor"] = measure_resident_or_neighbor(neighbor, errors)
	report["listener_check"] = witness.check_delivery(errors)
	qdel(witness)
	rustg_file_write(json_encode(report), "[out_dir]/landings.json")
	report["awake_after"] = live_resident_mobs(resident)
	if(!report["awake_before"] || !report["awake_after"])
		errors += "No awake resident AI at one or both landing boundaries"
	if(!resident.loaded || neighbor?.footprint?.slot_index != 2 || neighbor.footprint.z_value != resident.footprint.z_value)
		errors += "The two landings did not occupy slots 1 and 2 of the same level"
		return
	boundary["after_neighbor"] = landing_boundary(home, rect)
	var/first_native = neighbor.rd_native_ground
	report["slot_release_marker"] = "RD_LEVEL_RELEASE z=[home.z_value] x=[rect[1]] y=[rect[2]] tiles=[(rect[3]-rect[1]+1)*(rect[4]-rect[2]+1)] "
	neighbor.preserve_level = FALSE
	if(!neighbor.unload_level())
		errors += "Slot 2 unload failed: [neighbor.get_interior_release_blocker()]"
		return
	report["after_unload"] = substrate_census(rect, home.z_value, check_vacancy = TRUE)
	if(!first_native)
		report["after_legacy"] = report["after_unload"]
	boundary["after_unload"] = landing_boundary(home, rect)
	report["idle_before_reload"] = landing_idle_baseline()
	report["reload"] = measure_resident_or_neighbor(neighbor, errors)
	rustg_file_write(json_encode(report), "[out_dir]/landings.json")
	if(neighbor.footprint?.slot_index != 2 || neighbor.footprint?.z_value != home.z_value)
		errors += "Reload did not regain the same slot"
		return
	boundary["after_reload"] = landing_boundary(home, rect)
	// If the first build used rows, its teardown already exercised the sweep.
	// Allow a native reload to take normal slot release in that case.
	neighbor.preserve_level = FALSE
	if(first_native)
		neighbor.rd_native_ground = FALSE
	if(!neighbor.unload_level())
		errors += "Second slot unload failed"
		return
	report["after_second_unload"] = substrate_census(rect, home.z_value, check_vacancy = TRUE)
	if(first_native)
		report["after_legacy"] = report["after_second_unload"]
	boundary["after_second_unload"] = landing_boundary(home, rect)
	var/list/baseline = boundary["before_neighbor"]
	for(var/checkpoint in boundary)
		var/list/observed = boundary[checkpoint]
		if(observed["cordons"] != baseline["cordons"] || observed["structure"] != baseline["structure"] || observed["air"] != baseline["air"] || observed["lighting"] != baseline["lighting"])
			errors += "Resident boundary changed at [checkpoint]"
	var/z = home.z_value
	var/list/home_rect = list(home.low_x, home.low_y, home.high_x, home.high_y)
	if(!ship.despawn_derelict())
		errors += "Could not release the resident's test hull"
		return
	resident.preserve_level = FALSE
	if(!resident.unload_level())
		errors += "Whole-level unload failed: [resident.get_interior_release_blocker()]"
		return
	report["after_whole"] = substrate_census(home_rect, z, check_vacancy = TRUE)
	for(var/checkpoint in list("after_unload", "after_second_unload", "after_whole"))
		if(!report[checkpoint]["admissible"])
			errors += "Returned space failed native substrate inspection at [checkpoint]"

/datum/controller/subsystem/rustdream_bench/proc/record_admission_census(datum/map_footprint/site, checkpoint = "at_admission")
	var/list/record = landing_records?[site.owner]
	if(record)
		var/start = rustg_time_milliseconds("bench_build")
		var/list/census = substrate_census(list(site.low_x, site.low_y, site.high_x, site.high_y), site.z_value)
		census["census_ms"] = rustg_time_milliseconds("bench_build") - start
		record[checkpoint] = census

/// The old predicate read unbound fields in engine order, then direct contents.
/// Take its snapshot before inspecting appearances (special list reads can allocate).
/datum/controller/subsystem/rustdream_bench/proc/substrate_census(list/rect, z, check_vacancy = FALSE)
	var/x = rect[1]
	var/y = rect[2]
	var/w = rect[3] - x + 1
	var/h = rect[4] - y + 1
	var/list/touched = RD_CALL("rd_region_touched")(z, x, y, w, h, TRUE)
	var/list/members = RD_CALL("rd_region_contents")(z, x, y, w, h)
	var/list/result = list("tiles" = w*h, "unbound" = length(touched), "movables" = length(members), "types" = list(), "areas" = list(), "initialized" = 0, "listeners" = 0, "components" = 0, "sources" = 0, "lighting_objects" = 0, "corners" = 0, "overlays" = 0)
	for(var/turf/tile as anything in touched)
		var/reason
		if(tile.flags_1 & INITIALIZED_1)
			reason = "initialized"
			result["initialized"]++
		if(tile._listen_lookup)
			reason ||= "listener"
			result["listeners"]++
			if(!result["first_listeners"])
				var/list/details = list()
				for(var/signal in tile._listen_lookup)
					var/entry = tile._listen_lookup[signal]
					var/list/receivers = islist(entry) ? entry : list(entry)
					for(var/datum/receiver as anything in receivers)
						var/datum/component/connect_range/watch = receiver?.GetComponent(/datum/component/connect_range)
						var/turf/origin = get_turf(watch?.tracked)
						details += list(list("signal" = signal, "receiver" = "[receiver?.type]", "tracked" = "[watch?.tracked?.type]", "origin" = origin ? list(origin.x, origin.y, origin.z) : null))
				result["first_listeners"] = details
				result["first_watched_tile"] = list(tile.x, tile.y, z)
		if(tile._datum_components)
			reason ||= "component"
			result["components"]++
		if(tile.light || tile.rd_light_registered)
			reason ||= "light source"
			result["sources"]++
		if(tile.lighting_object)
			reason ||= "lighting object"
			result["lighting_objects"]++
		if(tile.lighting_corner_NE || tile.lighting_corner_SE || tile.lighting_corner_SW || tile.lighting_corner_NW)
			result["corners"]++
		if(length(tile.overlays))
			result["overlays"]++
		if(reason && !result["old_first"])
			result["old_first"] = "([tile.x],[tile.y],[z]) [reason]"
	if(length(members) && !result["old_first"])
		var/atom/movable/first = members[1]
		result["old_first"] = "([first.x],[first.y],[z]) movable [first.type]"
	for(var/turf/tile as anything in block(x,y,z,rect[3],rect[4],z))
		result["types"]["[tile.type]"]++
		result["areas"]["[tile.loc?.type]"]++
	if(check_vacancy)
		// Inspect the released coordinates without claiming, preparing or rebuilding them.
		var/datum/map_footprint/vacated = new
		vacated.low_x = x
		vacated.low_y = y
		vacated.high_x = rect[3]
		vacated.high_y = rect[4]
		vacated.z_value = z
		var/datum/rd_planet_plan/inspector = new
		result["admissible"] = inspector.inspect_substrate(vacated, y, h, prepare = FALSE)
		qdel(inspector)
		qdel(vacated)
	WRITE_LOG(GLOB.worldgen_log, "RD_SUBSTRATE_CENSUS ([x],[y],[z]) [json_encode(result)]")
	return result

/// Check the structure of all five gutter columns. Air and lighting belong
/// to the resident's facing edge. Sources on the new planet can light the gutter.
/datum/controller/subsystem/rustdream_bench/proc/landing_boundary(datum/map_footprint/home, list/rect)
	var/list/structure = list()
	var/list/air = list()
	var/list/lighting = list()
	var/cordons = 0
	var/links = 0
	var/objects = 0
	for(var/turf/tile as anything in block(home.high_x, home.low_y, home.z_value, rect[1]-1, home.high_y, home.z_value))
		cordons += istype(tile, /turf/cordon)
		structure += "[tile.type] \ref[tile.loc] [tile.turf_flags]"
		if(tile.x != home.high_x)
			continue
		var/list/adjacent = list()
		for(var/turf/other as anything in tile.atmos_adjacent_turfs)
			adjacent += "[other.x],[other.y],[other.z]=[tile.atmos_adjacent_turfs[other]]"
		links += length(adjacent)
		var/turf/open/open = tile
		var/datum/gas_mixture/mix = isopenturf(tile) ? open.air : null
		air += "\ref[mix] [mix?.temperature] [mix?.return_pressure()] [jointext(sort_list(adjacent), "|")]"
		objects += !!tile.lighting_object
		if(SSlighting.rd_native)
			lighting += "[tile.rd_light_registered] [tile.light_range] [tile.light_power] [tile.light_color] [tile.rd_light_receiver()] [json_encode(tile.rd_light_colors())]"
		lighting += "\ref[tile.lighting_object] \ref[tile.light] \ref[tile.lighting_corner_NE] \ref[tile.lighting_corner_NW] \ref[tile.lighting_corner_SE] \ref[tile.lighting_corner_SW] [tile.get_lumcount()] [tile.dynamic_lumcount]"
	return list("tiles" = length(structure), "resident_tiles" = length(air), "cordons" = cordons, "links" = links, "lighting_objects" = objects, "structure" = md5(jointext(structure, "\n")), "air" = md5(jointext(air, "\n")), "lighting" = md5(jointext(lighting, "\n")))

/datum/controller/subsystem/rustdream_bench/proc/measure_resident_or_neighbor(obj/structure/overmap/planet/contact, list/errors)
	if(!contact)
		errors += "Missing [planets[1]] contact"
		return
	var/list/record = list("stamps" = list(), "reader_yields_ms" = list())
	landing_records[contact] = record
	contact.zone_band = zone_band
	contact.preserve_level = TRUE
	var/pre_maxz = world.maxz
	var/runtimes = GLOB.total_runtimes
	rand_seed(base_seed)
	begin_measurement("load_start")
	on_worldgen_slice_start()
	var/datum/rd_planet_plan/plan = contact.rd_prepare_plan(base_seed)
	var/worker_seed = plan?.seed
	on_worldgen_slice_yield()
	var/load_error = contact.load_level()
	record["total_ms"] = end_measurement()
	record["runtimes"] = GLOB.total_runtimes - runtimes
	record["stages"] = stage_records
	record["ticks"] = summarize_ticks(tick_samples)
	record["tick_samples"] = tick_samples
	record["build_turns"] = build_turns
	record["minted"] = world.maxz > pre_maxz
	record["level_commit"] = contact.rd_native_ground
	record["footprint"] = contact.footprint?.describe()
	record["worker_seed"] = worker_seed
	record["dockable"] = !!(contact.rd_built && contact.loaded && contact.footprint?.contains_turf(contact.reserve_dock?.loc) && contact.footprint.contains_turf(contact.reserve_dock_secondary?.loc))
	if(load_error || !record["dockable"] || worker_seed != base_seed || record["runtimes"] || length(record["stamps"]) != record["planned"])
		errors += "Incomplete [contact.name] landing at [record["footprint"]], load=[load_error], runtimes=[record["runtimes"]], stamps=[length(record["stamps"])]/[record["planned"]]"
	if(!record["level_commit"])
		errors += "Native terrain declined for [record["footprint"]]"
	contact.cancel_despawn_timer()
	return record

/// Two independent subscribers watch the same coordinate. One exercises the
/// normal proximity monitor through HasProximity. The other uses connect_range
/// directly and distinguishes all three supported location signals.
/obj/effect/abstract/rd_range_witness
	var/turf/watched
	var/datum/proximity_monitor/monitor
	var/original_type
	var/proximities = 0
	var/entries = 0
	var/exits = 0
	var/creations = 0

/obj/effect/abstract/rd_range_witness/proc/arm(turf/target)
	watched = target
	original_type = target.type
	monitor = new(src, 1)
	AddComponent(/datum/component/connect_range, src, list(
		COMSIG_ATOM_ENTERED = PROC_REF(on_entry),
		COMSIG_ATOM_EXITED = PROC_REF(on_exit),
		COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON = PROC_REF(on_creation),
	), 1)

/obj/effect/abstract/rd_range_witness/Destroy()
	QDEL_NULL(monitor)
	watched = null
	return ..()

/obj/effect/abstract/rd_range_witness/HasProximity(atom/movable/other)
	if(istype(other, /obj/effect/abstract/rd_range_marker) && other.loc == watched)
		proximities++

/obj/effect/abstract/rd_range_witness/proc/on_entry(turf/source, atom/movable/other)
	SIGNAL_HANDLER
	if(source == watched && istype(other, /obj/effect/abstract/rd_range_marker))
		entries++

/obj/effect/abstract/rd_range_witness/proc/on_exit(turf/source, atom/movable/other)
	SIGNAL_HANDLER
	if(source == watched && istype(other, /obj/effect/abstract/rd_range_marker))
		exits++

/obj/effect/abstract/rd_range_witness/proc/on_creation(turf/source, atom/other)
	SIGNAL_HANDLER
	if(source == watched && istype(other, /obj/effect/abstract/rd_range_marker))
		creations++

/obj/effect/abstract/rd_range_witness/proc/check_delivery(list/errors)
	var/runtimes = GLOB.total_runtimes
	var/obj/effect/abstract/rd_range_marker/marker = new(watched)
	var/proximity_on_creation = proximities
	var/previous_entries = entries
	marker.forceMove(locate(watched.x - 3, watched.y, watched.z))
	marker.forceMove(watched)
	var/list/result = list("tile" = list(watched.x, watched.y, watched.z), "before" = original_type, "after" = watched.type,
		"init" = creations, "exit" = exits, "reentry" = entries - previous_entries,
		"proximity_on_creation" = proximity_on_creation, "proximity_on_reentry" = proximities - proximity_on_creation)
	qdel(marker)
	result["runtimes"] = GLOB.total_runtimes - runtimes
	if(watched.type == original_type || result["init"] != 1 || result["exit"] != 1 || result["reentry"] != 1 || proximity_on_creation < 1 || result["proximity_on_reentry"] != 1 || result["runtimes"])
		errors += "Listener delivery failed on replaced tile: [json_encode(result)]"
	return result

/obj/effect/abstract/rd_range_marker

/// Use normal AI processing lists when the resident has no connected player.
/datum/controller/subsystem/rustdream_bench/proc/live_resident_mobs(obj/structure/overmap/planet/resident, wake = FALSE)
	var/awake = 0
	for(var/mob/living/mob as anything in GLOB.mob_living_list)
		if(QDELETED(mob) || mob.stat == DEAD || !resident.footprint.contains_turf(get_turf(mob)))
			continue
		if(mob.ai_controller)
			if(wake)
				mob.ai_controller.set_ai_status(AI_STATUS_ON)
			awake += (mob.ai_controller.ai_status == AI_STATUS_ON)
		else if(istype(mob, /mob/living/simple_animal))
			var/mob/living/simple_animal/animal = mob
			if(wake)
				animal.toggle_ai(AI_ON)
			awake += (animal.AIStatus == AI_ON)
	return awake
#endif
