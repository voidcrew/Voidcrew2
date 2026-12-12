#ifdef RUSTDREAM_BENCH
/// A playing round with occupied terrain, two independent ships and ordinary MC work.
/datum/controller/subsystem/rustdream_bench
	var/list/busy_marks
	var/list/busy_seeds

/datum/controller/subsystem/rustdream_bench/proc/busy_mark(label, list/detail)
	var/list/mark = list("label" = label, "wt" = world.time, "ms" = rustg_time_milliseconds("busy_round"),
		"fires" = list(SSair.times_fired, SSmobs.times_fired, SSmachines.times_fired), "detail" = detail)
	busy_marks += list(mark)
	if(busy_held_marks)
		busy_held_marks += "[json_encode(mark)]\n"
		return
	rustg_file_append("[json_encode(mark)]\n", "[out_dir]/marks.ndjson")

/// Lines of marks.ndjson waiting for busy_write_held_marks(). Null writes every mark as it is made.
/datum/controller/subsystem/rustdream_bench/var/list/busy_held_marks

/datum/controller/subsystem/rustdream_bench/proc/busy_write_held_marks()
	var/list/lines = busy_held_marks
	busy_held_marks = null
	if(length(lines))
		rustg_file_append(lines.Join(), "[out_dir]/marks.ndjson")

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
	busy_mark(istype(site, /obj/structure/overmap/planet/ice) ? "full_ready" : "packed_ready",
		list("type" = "[site.type]", "success" = success, "worker_built" = site.rd_built, "native_ground" = site.rd_native_ground, "width" = site.footprint?.get_width(),
		"height" = site.footprint?.get_height(), "levels" = site.footprint?.get_stack_z_values(),
		"slot" = site.footprint?.slot_index, "berths" = !!(site.reserve_dock && site.reserve_dock_secondary)))

/datum/controller/subsystem/rustdream_bench/proc/busy_prepare_round(list/report)
	var/obj/structure/overmap/ship/phalanx = SSovermap.initial_ship
	if(!findtext(phalanx?.name, "Phalanx"))
		phalanx = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/phalanx)
	if(air_scenario || mode == "connected_round")
		rand_seed(base_seed) // Choose the same Goon layout regardless of round-start scheduling.
	var/obj/structure/overmap/ship/other = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/goon)
	if(mode == "connected_round")
		schedule_ships = list(phalanx, other)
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
	var/list/setup = landing_course ? landing_prepare_round(report) : (session_course ? session_prepare_round(report) : busy_prepare_round(report))
	var/obj/structure/overmap/ship/phalanx = setup[1]
	var/obj/structure/overmap/ship/other = setup[2]
	var/list/residents = setup[3]
	if(session_course)
		session_run(report, phalanx)
		return
	if(mode == "connected_round")
		connected_course(report, phalanx, other, residents)
		return
	if(air_scenario)
		busy_air_course(other.shuttle, report)
		return
	var/flight = busy_flight(phalanx, other)
	if(flight != TRUE)
		throw EXCEPTION("Flight failed: [flight]")
	sleep(world.tick_lag)
	report["remaining_residents"] = list()
	for(var/obj/structure/overmap/planet/site as anything in residents)
		report["remaining_residents"] += list(list("loaded" = site.loaded, "awake" = live_resident_mobs(site)))

/// The landing ship and its two survey sites, for a failed flight's message.
/datum/controller/subsystem/rustdream_bench/proc/flight_state(obj/structure/overmap/ship/phalanx, obj/structure/overmap/planet/full, obj/structure/overmap/planet/packed)
	var/list/sites = list()
	for(var/obj/structure/overmap/planet/site as anything in list(full, packed))
		sites += list(list("type" = "[site.type]", "x" = site.x, "y" = site.y, "loc" = "[site.loc]", "loaded" = site.loaded, "loading" = site.loading,
			"rd_build" = !!site.rd_build, "concerned" = site.concerned, "unloading" = site.unloading, "slot" = site.footprint?.slot_index,
			"dock1" = !!site.reserve_dock?.get_docked(), "dock2" = !!site.reserve_dock_secondary?.get_docked(),
			"taken1" = site.first_dock_taken, "taken2" = site.second_dock_taken))
	return list("ship_loc" = "[phalanx.loc]", "ship_x" = phalanx.x, "ship_y" = phalanx.y, "state" = phalanx.state, "speed" = phalanx.speed,
		"interdicted" = phalanx.is_interdicted, "awaiting" = "[phalanx.awaiting_load_site?.resolve()]", "in_transit" = phalanx.shuttle_is_in_transit(),
		"docked" = "[phalanx.shuttle?.get_docked()]", "mode" = phalanx.shuttle?.mode, "sites" = sites)

/// The two crewed hulls the connected round flies on a fixed schedule. A pirate whose
/// territory covers a survey contact would otherwise engage and interdict the Phalanx,
/// and an interdicted ship correctly may not dock, so the flight would wait out its deadline.
/datum/controller/subsystem/rustdream_bench/var/list/schedule_ships

/datum/ai_controller/npc_ship/has_tribute_immunity(obj/structure/overmap/ship/target)
	if(target in SSrustdream_bench?.schedule_ships)
		return TRUE
	return ..()

/// Test case for the scheduled hulls: a pirate from the contact's own zone parked on the
/// survey contact before the first flight, given the time a hail and interdiction take.
/datum/controller/subsystem/rustdream_bench/var/pirate_at_contact = FALSE

/datum/controller/subsystem/rustdream_bench/proc/park_pirate_at(obj/structure/overmap/planet/site, obj/structure/overmap/ship/lander)
	var/datum/overmap_zone/zone = SSovermap_zones.get_zone(get_turf(site))
	var/obj/structure/overmap/ship/npc/pirate
	for(var/obj/structure/overmap/ship/npc/candidate as anything in SSnpc_ships.active_ships)
		if(!QDELETED(candidate) && isturf(candidate.loc) && SSovermap_zones.get_zone(get_turf(candidate)) == zone)
			pirate = candidate
			break
	if(!pirate)
		throw EXCEPTION("No pirate in the survey contact's zone")
	pirate.forceMove(get_turf(site))
	var/deadline = world.time + 90 SECONDS
	while(!lander.is_interdicted && world.time < deadline)
		sleep(world.tick_lag)
	busy_mark("pirate_at_contact", list("pirate" = pirate.name, "interdicted" = lander.is_interdicted))

/// Docking notices to the landing ship, kept as marks so a refused approach leaves its reason behind.
/datum/controller/subsystem/rustdream_bench/var/obj/structure/overmap/ship/flight_ship

/obj/structure/overmap/ship/ship_notify(message, category = "ALERT", alert_level = SHIP_NOTIFY_NOTICE, sound_file = null, volume = 100, anywhere = FALSE)
	if(SSrustdream_bench?.flight_ship == src)
		SSrustdream_bench.busy_mark("ship_notice", list("category" = category, "message" = message, "state" = state, "speed" = speed, "x" = x, "y" = y))
	return ..()

/datum/controller/subsystem/rustdream_bench/proc/busy_flight(obj/structure/overmap/ship/phalanx, obj/structure/overmap/ship/other)
	flight_ship = phalanx
	var/landing_key = mode == "connected_round" ? load_planet : "ice_deep_full"
	var/full_size = landing_key == "ice_deep_full"
	var/obj/structure/overmap/planet/full = busy_contact(landing_key, base_seed)
	var/obj/structure/overmap/planet/packed = busy_contact("lava", base_seed + 4)
	if(!full || !packed)
		return "Missing cold survey contacts"
	RegisterSignal(full, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(busy_ready))
	RegisterSignal(packed, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(busy_ready))
	phalanx.forceMove(get_turf(full))
	phalanx.full_stop()
	// The Goon charts the packed site and continues its flight. Only the Phalanx lands.
	other.full_stop()
	if(get_turf(other) == get_turf(packed))
		other.forceMove(get_turf(full))
	rand_seed(base_seed)
	if(mode != "connected_round")
		meter_all_plans = TRUE
		tick_monitor_active = TRUE
		landing_subsystem_ms = list()
		rustg_time_reset("bench_tick_wall")
	busy_mark("idle", list("pipenets" = length(SSair.networks), "living" = length(GLOB.mob_living_list)))
	if(pirate_at_contact && !load_cycles)
		park_pirate_at(full, phalanx)
	sleep(20 SECONDS)
	busy_mark("full_request")
	phalanx.overmap_object_act(null, full)
	var/deadline = world.time + 2 MINUTES
	while(!full.loading && !full.loaded && world.time < deadline)
		sleep(world.tick_lag)
	if(!full.loading || full.loaded)
		return "Missed concurrent survey window"
	busy_mark("packed_request")
	other.request_site_load(packed, null)
	deadline = world.time + 15 MINUTES
	while((phalanx.loc != full || phalanx.state != OVERMAP_SHIP_IDLE || !packed.loaded || packed.rd_build || full.rd_build) && world.time < deadline)
		sleep(world.tick_lag)
	if(phalanx.loc != full || phalanx.state != OVERMAP_SHIP_IDLE || phalanx.shuttle_is_in_transit() || !full.loaded || !packed.loaded || !packed.footprint?.slot_index || full.rd_build || packed.rd_build)
		return "Incomplete landing or packed survey: [json_encode(flight_state(phalanx, full, packed))]"
	if(!stock_connected && full_size && !full.rd_native_ground)
		return "Full-size landing requires native ground"
	if(mode != "connected_round" && !packed.rd_native_ground)
		return "Native terrain required for this packed survey"
	var/datum/map_footprint/landing = full.footprint
	var/expected_side = full_size ? PLANET_FULL_SIZE : MAP_SLOT_SIDE
	var/expected_depth = landing_key == "ice" ? 1 : PLANET_STACK_DEPTH
	if(!landing || landing.owner != full || landing.get_width() != expected_side || landing.get_height() != expected_side || length(landing.get_stack_z_values()) != expected_depth)
		return "Unexpected landing footprint for [full.type]"
	if(full_size ? !landing.is_whole_level() : !landing.slot_index)
		return "Unexpected landing berth allocation for [full.type]"
	if(landing_key == "ice_deep" && landing.tenant_class != MAP_TENANT_CLASS_PLANET_STACK)
		return "Expected a packed stack for [full.type], got [landing.tenant_class]"
	if(!full_size)
		var/obj/docking_port/stationary/berth = phalanx.shuttle.get_docked()
		if(!berth || (berth != full.reserve_dock && berth != full.reserve_dock_secondary))
			return "Hull did not reach the ice berth"
		// Stock builds the small survey with the DM generator, so there is no worker build to require.
		if((!stock_connected && !full.rd_built) || !full.reserve_dock || !full.reserve_dock_secondary)
			return "Incomplete worker installation or berths on [full.type]"
	if(mode == "connected_round")
		if(packed.footprint.get_width() != MAP_SLOT_SIDE || packed.footprint.get_height() != MAP_SLOT_SIDE || length(packed.footprint.get_stack_z_values()) != 1)
			return "Unexpected lava survey footprint"
		if((!stock_connected && !packed.rd_built) || !packed.reserve_dock || !packed.reserve_dock_secondary)
			return "Incomplete worker installation or berths on packed survey"
		for(var/obj/structure/overmap/planet/site as anything in list(full, packed))
			var/key = site == full ? "ice" : "lava"
			var/list/counts = load_ground_counts[key]
			counts[site.rd_native_ground ? "native" : "fallback"]++
			if(!site.rd_native_ground)
				busy_mark("compact_ground_fallback", list("flight" = load_cycles + 1, "site" = key, "slot" = site.footprint.slot_index,
					"z" = site.footprint.z_value, "stamped_ruins" = site.rd_stamped_ruins))
	busy_mark("launch_request")
	COOLDOWN_RESET(phalanx, undock_cooldown)
	var/refusal = phalanx.undock()
	if(refusal)
		return "[refusal]"
	deadline = world.time + 2 MINUTES
	while((phalanx.loc == full || phalanx.state != OVERMAP_SHIP_FLYING || !phalanx.shuttle_is_in_transit()) && world.time < deadline)
		sleep(world.tick_lag)
	if(phalanx.loc == full || !phalanx.shuttle_is_in_transit())
		return "Phalanx failed to return to transit"
	if(mode == "connected_round")
		return_stranded_crew(full)
	for(var/obj/structure/overmap/planet/site as anything in list(full, packed))
		site.cancel_despawn_timer()
		site.preserve_level = FALSE
		site.rd_approach_release_at = world.time
		busy_mark(site == full ? "full_unload" : "packed_unload")
		if(!site.unload_level() || site.loaded || site.footprint)
			return "Unload failed: [site.get_interior_release_blocker()]"
		UnregisterSignal(site, COMSIG_VOIDCREW_SITE_LOAD_FINISHED)
	busy_mark("complete")
	return TRUE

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
		report["error"] = "[load_cycle_error ? load_cycle_error : "[error.name]\n[error.desc]"] ([error.file]:[error.line])"
	connected_active = FALSE
	rdprof_end_sample()
	save_response_trace()
	add_round_helper_counters(report)
	tick_monitor_active = FALSE
	landing_subsystem_ms = null
	report["ticks"] = tick_samples
	report["marks"] = busy_marks
	report["runtimes"] = GLOB.total_runtimes - runtimes
	if(rd_ruin_builder_enabled() && rd_has("handover", 4))
		report["builder_stats"] = RD_CALL("rd_ho_pool_stats")()
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	if(mode == "connected_round")
		rustg_file_write("finished", "[out_dir]/load_finished.txt")
		rustg_time_reset("load_drain")
		while(load_players && rustg_time_milliseconds("load_drain") < 5000 && !rustg_file_exists("[out_dir]/load_drained.txt"))
			sleep(world.tick_lag)
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()

// Populated only on the connected-round bench. Client identity and admission
// still belong to the server. The URL field selects a numbered bench berth.
/client/var/rd_load_slot = 0
/client/var/rd_load_seated = FALSE
/// The cryopod a ship-seated bench player woke in; it travels with the hull.
/client/var/obj/machinery/cryopod/rd_load_home

/// Walking bench players can step off a landed hull. Put anyone left on the survey back aboard before
/// the survey unloads, so the course measures the same flights on both servers. Marked when it happens.
/datum/controller/subsystem/rustdream_bench/proc/return_stranded_crew(obj/structure/overmap/planet/site)
	var/datum/map_footprint/ground = site.footprint
	if(!ground)
		return
	var/list/slots = list()
	for(var/client/player as anything in unique_list(GLOB.clients))
		if(!player)
			continue
		var/mob/body = player.mob
		var/turf/home = get_turf(player.rd_load_home)
		if(!player.rd_load_seated || !body || !home || !ground.contains_turf(get_turf(body)))
			continue
		body.forceMove(home)
		slots += player.rd_load_slot
	if(length(slots))
		busy_mark("crew_returned", list("flight" = load_cycles + 1, "slots" = slots))

/client/New(TopicData)
	if((SSrustdream_bench?.mode in list("connected_round", "viewport_tour", "target_goal")) && is_localhost() && is_guest_key(key) && istext(TopicData))
		var/list/options = params2list(TopicData)
		var/id = options["rdload"]
		if(istext(id))
			var/index = text2num(copytext(id, 7))
			var/max_slot = SSrustdream_bench.load_players + (SSrustdream_bench.mode == "target_goal" && SSrustdream_bench.tg_real_client ? 1 : 0)
			if(index >= 1 && index <= max_slot && id == "rdload[add_leading("[index]", 3, "0")]")
				rd_load_slot = index
	if(!rd_load_slot && SSrustdream_bench?.external_client && SSrustdream_bench.mode == "connected_round" && is_localhost() && SSrustdream_bench.load_players == 1)
		rd_load_slot = 1
	if(!rd_load_slot && SSrustdream_bench?.tg_real_client && SSrustdream_bench.mode == "target_goal" && is_localhost() && !is_guest_key(key))
		rd_load_slot = SSrustdream_bench.load_players + 1
	. = ..()
	// A seated bench player that reconnects logs back in to the body it was given. Its new
	// client keeps the seat, so the crew census and the survey recall still count it.
	if(. && rd_load_slot && ishuman(mob) && SSrustdream_bench.load_seats?["[rd_load_slot]"] == mob)
		rd_load_seated = TRUE
		rd_load_home = SSrustdream_bench.load_homes["[rd_load_slot]"]
		SSrustdream_bench.busy_mark("crew_reconnected", list("slot" = rd_load_slot))

/client/Topic(href, href_list, hsrc, hsrc_command)
	if(!rd_load_seated || !href_list["rdload_action"])
		return ..()
	if(usr != mob || !ishuman(mob) || !SSrustdream_bench?.connected_active)
		return
	var/action = href_list["rdload_action"]
	switch(action)
		if("turn")
			var/static/list/directions = list("north" = NORTH, "south" = SOUTH, "east" = EAST, "west" = WEST)
			var/direction = directions[href_list["direction"]]
			if(!direction)
				return
			mob.setDir(direction)
		if("speak")
			mob.say_verb(copytext_char(href_list["text"], 1, 161))
		if("open")
			GLOB.tutorial_checklist.ui_interact(mob)
		if("close")
			var/datum/tgui/ui = SStgui.get_open_ui(mob, GLOB.tutorial_checklist)
			ui?.close()
		else
			return
	SSrustdream_bench.load_actions[action]++

/datum/controller/subsystem/rustdream_bench
	var/load_planet = "ice_deep_full"
	/// Stock uses DM terrain installation for the same ship and survey footprints.
	var/stock_connected = FALSE
	var/load_players = 0
	var/load_seconds = 180
	var/load_join_timeout = 180
	var/connected_active = FALSE
	var/load_cycle_error
	var/load_cycles = 0
	var/list/load_actions
	var/list/load_movers
	var/list/load_tick_wall
	var/list/load_camps
	var/load_air_pulses = 0
	var/list/load_ground_counts
	/// The body and the home cryopod of each seated slot, for a bench player that reconnects.
	var/list/load_seats
	var/list/load_homes

/datum/controller/subsystem/rustdream_bench/proc/connected_moved(mob/living/carbon/human/source)
	SIGNAL_HANDLER
	if(connected_active && source.client?.rd_load_seated)
		load_actions["moves"]++
		load_movers["[source.client.rd_load_slot]"]++

/datum/controller/subsystem/rustdream_bench/proc/connected_crew_death(mob/living/carbon/human/source, gibbed)
	SIGNAL_HANDLER
	var/turf/tile = get_turf(source)
	busy_mark("crew_death", list("slot" = source.client?.rd_load_slot, "x" = tile?.x, "y" = tile?.y, "z" = tile?.z,
		"health" = source.health, "brute" = source.getBruteLoss(), "burn" = source.getFireLoss(),
		"oxygen" = source.getOxyLoss(), "toxin" = source.getToxLoss(), "gibbed" = gibbed))

/datum/controller/subsystem/rustdream_bench/proc/connected_seat(client/player, list/ships)
	var/slot = player.rd_load_slot
	var/site = ((slot - 1) % (length(ships) + length(load_camps))) + 1
	var/obj/structure/overmap/ship/ship = ships[1 + ((slot - 1) % length(ships))]
	if(site <= length(ships))
		ship = ships[site]
	var/mob/dead/new_player/lobby = player.mob
	var/datum/job/job = SSjob.get_job_type(/datum/job/assistant)
	// Reserve an extra ordinary assistant berth. All latejoin checks, outfit,
	// mind transfer, crew manifest, Login, HUD and vision go through Voidcrew.
	ship.job_slots[job]++
	if(!lobby.AttemptSpawnOnShip(job, ship))
		return "Crew slot [slot] failed latejoin on [ship]"
	var/mob/living/carbon/human/body = player.mob
	if(!istype(body) || body.client != player || !body.hud_used || body.mind?.assigned_role != job)
		return "Crew slot [slot] lacks an attached human, HUD or assigned role after latejoin"
	// Keep the same walking human and HUD for the entire measurement, including on exposed ground.
	body.add_traits(list(TRAIT_GODMODE, TRAIT_NODEATH), "connected_round")
	RegisterSignal(body, COMSIG_LIVING_DEATH, PROC_REF(connected_crew_death))
	var/obj/machinery/cryopod/pod = body.loc
	if(istype(pod))
		pod.open_machine()
		player.rd_load_home = pod
	LAZYSET(load_seats, "[slot]", body)
	LAZYSET(load_homes, "[slot]", player.rd_load_home)
	var/location = ship.name
	if(site > length(ships))
		var/obj/effect/abstract/rd_loaded_site/camp = load_camps[site - length(ships)]
		var/row = round((slot - 1) / (length(ships) + length(load_camps)))
		body.forceMove(camp.at(2 + (row % 7), 2 + (round(row / 7) % 4)))
		location = camp.site_name
	player.rd_load_seated = TRUE
	RegisterSignal(body, COMSIG_MOB_CLIENT_MOVED, PROC_REF(connected_moved))
	busy_mark("crew", list("slot" = slot, "site" = location, "z" = body.z, "type" = "[body.type]", "hud" = !!body.hud_used,
		"protected" = HAS_TRAIT_FROM(body, TRAIT_GODMODE, "connected_round") && HAS_TRAIT_FROM(body, TRAIT_NODEATH, "connected_round")))
	return TRUE

/// Run the actual game latejoin on a fresh call stack, as it would run from
/// a player's UI. The monitor's catch must not intercept stack_trace() from
/// HUD initialization. This also keeps its wall deadline live if latejoin sleeps.
/datum/controller/subsystem/rustdream_bench/proc/queue_connected_seat(client/player, list/ships, list/receipt)
	spawn(0)
		receipt["result"] = connected_seat(player, ships)
		receipt["done"] = TRUE

/datum/controller/subsystem/rustdream_bench/proc/connected_flights(obj/structure/overmap/ship/phalanx, obj/structure/overmap/ship/other)
	while(connected_active)
		var/result = landing_course ? landing_flight(phalanx) : busy_flight(phalanx, other)
		if(result != TRUE)
			load_cycle_error = "Flight [load_cycles + 1] failed: [result]"
			return
		load_cycles++

/datum/controller/subsystem/rustdream_bench/proc/connected_site_work()
	while(connected_active)
		for(var/obj/effect/abstract/rd_loaded_site/camp as anything in load_camps)
			// The fixture's separate pressure deck vents to vacuum. Replenish
			// periodically so the canister's finite charge never ends the load.
			var/turf/open/inlet = camp.at(2, 11)
			inlet.atmos_spawn_air("[GAS_O2]=2;[GAS_N2]=8;[TURF_TEMPERATURE(T20C)]")
			load_air_pulses++
			camp.process(2)
		sleep(2 SECONDS)

/datum/controller/subsystem/rustdream_bench/proc/connected_census()
	var/list/slots = list()
	var/living = 0
	var/with_hud = 0
	// Count each connected client once. On stock, GLOB.clients was seen holding every client twice
	// after the first landing (trial4_stock40); keep the listed length beside the distinct count.
	var/list/distinct = unique_list(GLOB.clients)
	for(var/client/player as anything in distinct)
		var/mob/living/carbon/human/body = player.mob
		if(!player.rd_load_seated || !istype(body) || body.client != player)
			continue
		slots["[player.rd_load_slot]"] = TRUE
		living += body.stat != DEAD
		with_hud += !!body.hud_used
	return list("humans" = length(slots), "living" = living, "hud" = with_hud, "clients" = length(distinct), "clients_listed" = length(GLOB.clients))

/datum/controller/subsystem/rustdream_bench/proc/connected_sample()
	var/list/row = connected_census()
	row["elapsed_ms"] = rustg_time_milliseconds("load_window")
	if(landing_subsystem_ms)
		row["subsystem_ms"] = landing_subsystem_ms
		landing_subsystem_ms = list()
	row["wt"] = world.time
	row["runtimes"] = GLOB.total_runtimes
	row["actions"] = load_actions
	row["players_moved"] = length(load_movers)
	row["cycles"] = load_cycles
	row["ground_installations"] = load_ground_counts
	row["air_pulses"] = load_air_pulses
	var/attacks = 0
	for(var/obj/effect/abstract/rd_loaded_site/camp as anything in load_camps)
		attacks += camp.attacks
	row["attacks"] = attacks
	var/list/queues = list()
	for(var/list/queue as anything in SSgarbage.queues)
		queues += length(queue)
	row["queues"] = list("gc" = queues, "worldgen" = SSovermap.worldgen_queue_length(), "worldgen_active" = !!SSovermap.worldgen_owner,
		"air_active" = length(SSair.active_turfs), "air_rebuild" = length(SSair.rebuild_queue), "air_expand" = length(SSair.expansion_queue))
	row["population"] = list("mobs" = length(GLOB.mob_list), "living_mobs" = length(GLOB.alive_mob_list),
		"humans" = length(GLOB.human_list), "machines_processing" = length(SSmachines.processing), "air_networks" = length(SSair.networks), "z_levels" = world.maxz)
	// Raw wall times allow correct percentiles across multiple intervals.
	row["tick_wall_ms"] = load_tick_wall
	rustg_file_append("[json_encode(row)]\n", "[out_dir]/load_samples.ndjson")
	load_tick_wall.Cut()
	return row

/datum/controller/subsystem/rustdream_bench/proc/connected_course(list/report, obj/structure/overmap/ship/phalanx, obj/structure/overmap/ship/other, list/residents)
	report["complete"] = FALSE
	report["load_planet"] = load_planet
	if(!(load_planet in list("ice_deep_full", "ice_deep", "ice")))
		throw EXCEPTION("Unsupported connected-round landing planet [load_planet]")
	report["expected_players"] = load_players
	report["requested_seconds"] = load_seconds
	load_ground_counts = list("ice" = list("native" = 0, "fallback" = 0), "lava" = list("native" = 0, "fallback" = 0))
	report["ground_installations"] = load_ground_counts
	load_actions = list()
	load_movers = list()
	load_camps = list()
	loaded_awake = list()
	for(var/obj/structure/overmap/planet/site as anything in residents)
		var/datum/map_footprint/deck = site.footprint
		var/turf/origin = locate(deck.low_x + 5, deck.low_y + 5, deck.z_value)
		var/obj/effect/abstract/rd_loaded_site/camp = new(origin)
		camp.site_name = "[site.type]"
		camp.equip_site(FALSE)
		// Separate the sparring deck from the connected walking crew. The
		// training opponents use ordinary melee AI and cannot choose a player.
		for(var/y_offset in 1 to 9)
			var/turf/divider = camp.at(9, y_offset)
			divider.ChangeTurf(/turf/closed/indestructible)
		load_camps += camp
	rustg_file_write("ready", "[out_dir]/load_ready.txt")
	busy_mark("load_ready")
	rustg_time_reset("load_join")
	var/list/ships = other ? list(phalanx, other) : list(phalanx)
	var/list/seated = list()
	var/next_join_status = 10000
	while(length(seated) < load_players)
		for(var/client/player as anything in GLOB.clients.Copy())
			if(!player.rd_load_slot || !player.fully_created || !isnewplayer(player.mob) || player.rd_load_seated)
				continue
			if(seated["[player.rd_load_slot]"])
				throw EXCEPTION("Duplicate load slot [player.rd_load_slot]")
			busy_mark("latejoin", list("slot" = player.rd_load_slot))
			var/slot = player.rd_load_slot
			var/list/receipt = list()
			queue_connected_seat(player, ships, receipt)
			while(!receipt["done"] && rustg_time_milliseconds("load_join") < load_join_timeout * 1000)
				sleep(world.tick_lag)
			if(receipt["result"] != TRUE || !player?.rd_load_seated)
				throw EXCEPTION("Slot [slot] latejoin [receipt["done"] ? "failed" : "timed out"]: [receipt["result"]]")
			seated["[slot]"] = TRUE
		var/join_ms = rustg_time_milliseconds("load_join")
		if(join_ms >= next_join_status)
			var/list/client_state = list()
			for(var/client/player as anything in GLOB.clients)
				client_state += list(list("slot" = player.rd_load_slot, "initialized" = player.fully_created,
					"mob" = "[player.mob?.type]", "seated" = player.rd_load_seated))
			busy_mark("join_status", client_state)
			next_join_status = join_ms + 10000
		if(join_ms >= load_join_timeout * 1000)
			throw EXCEPTION("Only [length(seated)]/[load_players] load players seated ([length(GLOB.clients)] clients)")
		if(length(seated) < load_players)
			sleep(world.tick_lag)
	var/list/start = connected_census()
	if(start["living"] != load_players || start["hud"] != load_players)
		throw EXCEPTION("Incomplete crew or HUD at measurement start: [json_encode(start)]")
	for(var/obj/effect/abstract/rd_loaded_site/camp as anything in load_camps)
		camp.start_load()
	current_stage = "connected"
	load_tick_wall = list()
	connected_active = TRUE
	if(measure_connected_subsystems)
		landing_subsystem_ms = list()
	tick_samples.Cut()
	rustg_time_reset("bench_tick_wall")
	tick_monitor_active = TRUE
	rustg_time_reset("load_window")
	rustg_file_write("started", "[out_dir]/load_started.txt")
	busy_mark("load_started", start)
	spawn(0)
		if(length(response_concurrent))
			response_concurrent_course(report)
		else if(length(response_planets))
			response_course(report)
		else
			connected_flights(phalanx, other)
	spawn(0)
		connected_site_work()
	var/next_sample_ms = 30000
	var/limit_ms = load_seconds * 1000
	while(TRUE)
		sleep(world.tick_lag)
		var/elapsed = rustg_time_milliseconds("load_window")
		if(load_cycle_error)
			throw EXCEPTION(load_cycle_error)
		if(response_phase == "done")
			connected_sample()
			break
		if((response_planets || response_concurrent) && elapsed >= limit_ms)
			throw EXCEPTION("Survey course timed out during [response_target] [response_phase]")
		if(elapsed < min(next_sample_ms, limit_ms))
			continue
		var/list/row = connected_sample()
		if(row["living"] != load_players || row["hud"] != load_players)
			throw EXCEPTION("Lost crew or HUD at [elapsed]ms: [row["living"]]/[row["hud"]] of [load_players]")
		if(elapsed >= limit_ms)
			break
		next_sample_ms = (round(elapsed / 30000) + 1) * 30000
	connected_active = FALSE
	tick_monitor_active = FALSE
	report["complete"] = TRUE
	report["elapsed_ms"] = rustg_time_milliseconds("load_window")
#ifdef RUSTDREAM_RUIN_SHADOW
	report["ruin_distance_comparisons"] = GLOB.rd_guard_comparisons
	report["ruin_visibility_comparisons"] = GLOB.rd_block_comparisons
	report["ruin_disagreements"] = GLOB.rd_guard_disagreements
#endif
	report["completed_flights"] = load_cycles
	report["actions"] = load_actions
	report["moves_by_slot"] = load_movers
#endif
