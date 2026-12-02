#ifdef RUSTDREAM_BENCH
/// Two landings in one round with identical worker inputs. The first stays resident.
/datum/controller/subsystem/rustdream_bench/proc/run_live_landings()
	var/list/errors = list()
	var/list/report = list("mode" = mode, "planet" = planets[1], "zone_band" = zone_band, "worker_seed" = base_seed, "log_directory" = GLOB.log_directory, "errors" = errors)
	// Keep ordinary round runtime handling for nested ship and planet initializers.
	measure_live_landings(report, errors)
	if(!report["neighbor"])
		errors += "The scenario ended before the occupied-slot landing was recorded"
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
	report["round_started"] = SSticker.HasRoundStarted()
	report["clients"] = length(GLOB.clients)
	report["idle_before_fresh"] = landing_idle_baseline()
	var/obj/structure/overmap/planet/resident = find_or_spawn_planet(planets[1])
	landing_records = list()
	rustg_time_reset("rd_landings")
	report["fresh"] = measure_resident_or_neighbor(resident, errors)
	if(!resident?.loaded)
		return
	if(resident.footprint.slot_index != 1)
		errors += "Fresh landing missed slot 1"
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
	report["idle_before_neighbor"] = landing_idle_baseline()
	report["awake_before"] = live_resident_mobs(resident)
	report["weather_site"] = !!resident.weather_site
	report["active_weather"] = resident.weather_site?.active_weather?.type
	var/obj/structure/overmap/planet/neighbor = find_or_spawn_planet(planets[1])
	report["neighbor"] = measure_resident_or_neighbor(neighbor, errors)
	report["awake_after"] = live_resident_mobs(resident)
	if(!report["awake_before"] || !report["awake_after"])
		errors += "No awake resident AI at one or both landing boundaries"
	if(!resident.loaded || neighbor?.footprint?.slot_index != 2 || neighbor.footprint.z_value != resident.footprint.z_value)
		errors += "The two landings did not occupy slots 1 and 2 of the same level"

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
	var/datum/rd_planet_plan/plan = contact.rd_prepare_plan(base_seed)
	var/worker_seed = plan?.seed
	var/load_error = contact.load_level()
	record["total_ms"] = end_measurement()
	record["runtimes"] = GLOB.total_runtimes - runtimes
	record["stages"] = stage_records
	record["ticks"] = summarize_ticks(tick_samples)
	record["minted"] = world.maxz > pre_maxz
	record["level_commit"] = contact.rd_native_ground
	record["footprint"] = contact.footprint?.describe()
	record["worker_seed"] = worker_seed
	record["dockable"] = !!(contact.rd_built && contact.loaded && contact.footprint?.contains_turf(contact.reserve_dock?.loc) && contact.footprint.contains_turf(contact.reserve_dock_secondary?.loc))
	if(load_error || !record["dockable"] || worker_seed != base_seed || record["runtimes"] || length(record["stamps"]) != record["planned"])
		errors += "Incomplete [contact.name] landing at [record["footprint"]], load=[load_error], runtimes=[record["runtimes"]], stamps=[length(record["stamps"])]/[record["planned"]]"
	contact.cancel_despawn_timer()
	return record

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
