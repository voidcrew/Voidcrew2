#ifdef RUSTDREAM_BENCH
// The markers delimit awake-round work in the engine trace. Setup and census run outside.
/proc/rdprof_begin_sample()
	return TRUE

/proc/rdprof_end_sample()
	return TRUE

#define LOADED_PULSES 12

GLOBAL_VAR(rd_loaded_round)

/// The host and local runners consume the same headless workload configuration.
/datum/controller/master/OnConfigLoad()
	if(GLOB.rd_loaded_round)
		// A headless round has no listeners. An HTTP connection attempt at
		// SS initialization would put every later subsystem on a wall-clock deadline.
		CONFIG_SET(string/tts_http_url, "")
		CONFIG_SET(flag/enable_stacked_planets, TRUE)
		CONFIG_SET(number/rustdream_native_lighting, 1)
		CONFIG_SET(number/rustdream_level_path, 0)
		CONFIG_SET(number/rustdream_level_sense, 0)
	return ..()

/datum/controller/subsystem/rustdream_bench
	var/list/loaded_awake
	var/list/loaded_sites
	var/list/loaded_levels
	var/list/loaded_completions
	var/loaded_path = FALSE
	var/loaded_sense = FALSE
	var/loaded_profile_pulse = 1

// Mirror the game's human NPC spike harness. Only actors enrolled in this run see a player.
/mob/living/carbon/human/npc/npc_players_on_level()
	if(SSrustdream_bench?.loaded_awake?[src])
		return TRUE
	return ..()

/datum/ai_controller/get_expected_ai_status()
	var/mob/living/actor = pawn
	if(SSrustdream_bench?.loaded_awake?[actor] && istype(actor) && actor.stat != DEAD && !actor.client && isturf(actor.loc) && able_to_run && !on_failed_planning_timeout)
		return AI_STATUS_ON
	return ..()

/datum/controller/subsystem/rustdream_bench/proc/loaded_adopt(mob/living/actor)
	if(!actor)
		return
	loaded_awake[actor] = TRUE
	if(actor.ai_controller)
		actor.ai_controller.can_idle = FALSE
		actor.ai_controller.reset_ai_status()

/// A breathable camp with a separate leaking pressure cell. Its occupants stay on this physical z.
/// The surrounding planet, working hull or outpost runs all its usual processing as well.
/obj/effect/abstract/rd_loaded_site
	anchored = TRUE
	var/site_name
	var/list/actors = list()
	var/list/veins = list()
	var/obj/machinery/portable_atmospherics/canister/air/supply
	var/turf/open/leak
	var/mob/living/carbon/human/sparring_target
	var/mob/living/basic/trooper/assailant
	var/pulse = 0
	var/mined = 0
	var/paths = 0
	var/path_steps = 0
	var/attacks = 0
	var/initial_moles
	var/datum/pirate_crew/crew
	var/mob/living/carbon/human/boarder
	var/crew_attack_actions = 0
	var/hunting_samples = 0
	var/awake_crew_samples = 0

/obj/effect/abstract/rd_loaded_site/proc/at(dx, dy)
	return locate(x + dx, y + dy, z)

/obj/effect/abstract/rd_loaded_site/proc/adopt(mob/living/actor)
	actors += actor
	SSrustdream_bench.loaded_adopt(actor)

/obj/effect/abstract/rd_loaded_site/proc/equip_site(is_planet)
	var/area/misc/testroom/camp = new
	var/datum/gas_mixture/room_air = SSair.parse_gas_string(OPENTURF_DEFAULT_ATMOS, /datum/gas_mixture/turf)
	for(var/dy in 0 to 13)
		for(var/dx in 0 to 16)
			var/turf/tile = at(dx, dy)
			var/edge = dx == 0 || dx == 16 || dy == 0 || dy == 13 || dy == 10
			tile = tile.ChangeTurf(edge ? /turf/closed/indestructible : /turf/open/floor/iron)
			tile.change_area(tile.loc, camp)
			if(!edge)
				var/turf/open/floor = tile
				floor.copy_air(room_air)
		CHECK_TICK
	// The canister feeds an open hole opposite it across a separate 30-tile deck.
	var/turf/end_wall = at(16, 12)
	leak = end_wall.ChangeTurf(/turf/open/space)
	leak.immediate_calculate_adjacent_turfs()
	for(var/turf/open/neighbor in leak.atmos_adjacent_turfs)
		SSair.add_to_active(neighbor)
	supply = new(at(1, 11))
	supply.release_pressure = 3 * ONE_ATMOSPHERE
	if(is_planet)
		for(var/i in 1 to LOADED_PULSES)
			var/turf/floor = at(i, 8)
			veins += floor.ChangeTurf(/turf/closed/mineral, /turf/open/floor/iron)
	// Each of the eight workplaces has local AI and a production damage chain.
	// As in the spike harness, targets can be hit repeatedly throughout the window.
	sparring_target = training_target(at(12, 3))
	adopt(sparring_target)
	assailant = new /mob/living/basic/trooper/pirate/melee(at(11, 3))
	adopt(assailant)
	RegisterSignal(assailant, COMSIG_HOSTILE_PRE_ATTACKINGTARGET, PROC_REF(count_attack))
	for(var/i in 1 to 14)
		var/mob/living/basic/mouse/worker = new(at(i, 2 + (i % 4)))
		ADD_TRAIT(worker, TRAIT_GODMODE, "loaded_round")
		adopt(worker)
	for(var/i in 1 to 3)
		var/mob/living/carbon/human/npc/ambient_npc/outpost/worker/janitor/worker = new(at(2 + i, 6))
		ADD_TRAIT(worker, TRAIT_GODMODE, "loaded_round")
		adopt(worker)
		new /obj/effect/decal/cleanable/dirt(at(2 + i, 7))

/obj/effect/abstract/rd_loaded_site/proc/training_target(turf/spot)
	var/mob/living/carbon/human/body = new(spot)
	body.faction = list("bench_target")
	body.physiology.brute_mod = 0
	body.physiology.burn_mod = 0
	body.physiology.bleed_mod = 0
	body.physiology.stamina_mod = 0
	return body

/// Check every LINDA edge along the deck, from the gas outlet to the vacuum turf.
/obj/effect/abstract/rd_loaded_site/proc/connected_to_vacuum()
	if(!isspaceturf(leak) || leak.return_air_readonly()?.return_pressure() > 0)
		return FALSE
	var/turf/open/current = get_turf(supply)
	for(var/dx in 2 to 15)
		var/turf/open/next = at(dx, 11)
		if(!(next in current.atmos_adjacent_turfs))
			return FALSE
		current = next
	var/turf/open/elbow = at(15, 12)
	return (elbow in current.atmos_adjacent_turfs) && (leak in elbow.atmos_adjacent_turfs)

/obj/effect/abstract/rd_loaded_site/proc/start_load()
	initial_moles = supply.air_contents.total_moles()
	supply.toggle_valve(sparring_target)
	if(crew && boarder)
		// GET_CLIENT(), the gate for crew intel, supports this in-game test stand-in.
		// It never connects or enters a global player/client list.
		boarder.mock_client = new
		boarder.mock_client.mob = boarder
		crew.refresh_battlefield()
		crew.report_sighting(boarder, get_turf(boarder))
		crew.raise_alert()

/obj/effect/abstract/rd_loaded_site/proc/count_crew_attack()
	SIGNAL_HANDLER
	crew_attack_actions++

/obj/effect/abstract/rd_loaded_site/proc/count_attack()
	SIGNAL_HANDLER
	attacks++

/obj/effect/abstract/rd_loaded_site/proc/path_returned(request_pulse, list/path)
	var/list/steps = list()
	for(var/turf/tile in path)
		steps += list(list(tile.x - x, tile.y - y, tile.z - z))
	SSrustdream_bench.loaded_completions += list(list(site_name, z, request_pulse, steps))
	if(length(path))
		paths++
		path_steps += length(path)

/// Called in a deterministic order by the fixture. The path search runs under SSpathfinder.
/obj/effect/abstract/rd_loaded_site/process(seconds_per_tick)
	pulse++
	if(crew)
		for(var/mob/living/member in crew.members)
			var/datum/ai_controller/controller = member.ai_controller
			if(controller?.ai_status == AI_STATUS_ON)
				awake_crew_samples++
			if(controller?.blackboard?[BB_PIRATE_HUNT_TARGET] == boarder || controller?.blackboard?[BB_BASIC_MOB_CURRENT_TARGET] == boarder)
				hunting_samples++
	if(length(veins))
		var/turf/closed/mineral/vein = veins[pulse]
		if(istype(vein))
			var/miner_x = vein.x
			var/miner_y = vein.y
			vein.gets_drilled(null)
			var/turf/open/opened = locate(miner_x, miner_y, z)
			mined += istype(opened)
	SSpathfinder.pathfind(sparring_target, at(1, 1 + (pulse % 6)), max_distance = 30, mintargetdist = 1, on_finish = list(CALLBACK(src, PROC_REF(path_returned), pulse)))
	if(assailant.Adjacent(sparring_target) && assailant.stat == CONSCIOUS)
		assailant.melee_attack(sparring_target)

/obj/effect/abstract/rd_loaded_site/proc/census()
	var/alive = 0
	var/local = 0
	var/awake = 0
	var/ambient_active = 0
	var/guards_on_duty = 0
	var/guards_on_activity = 0
	var/list/population = list()
	var/list/health_counts = list()
	for(var/mob/living/actor in actors)
		var/turf/location = get_turf(actor)
		population["[actor.type]|z[location?.z]|stat[actor.stat]"]++
		health_counts["[actor.type]|[round(actor.health, 0.01)]"]++
		alive += actor.stat != DEAD
		local += location?.z == z
		awake += actor.ai_controller?.ai_status == AI_STATUS_ON
		var/mob/living/carbon/human/npc/ambient_npc/ambient = actor
		if(istype(ambient) && ambient.activity)
			ambient_active++
		var/mob/living/carbon/human/npc/outpost_prison_guard/guard = actor
		if(istype(guard))
			guards_on_duty += guard.on_duty()
			guards_on_activity += !!(guard.activity || guard.response)
	return list("name" = site_name, "z" = z, "enrolled" = length(actors), "alive" = alive, "local" = local, "mined" = mined,
		"population_by_type_level_state" = population, "health_by_type_hp" = health_counts,
		"canisters" = !!supply, "awake" = awake, "ambient_active" = ambient_active, "guards_on_duty" = guards_on_duty, "guards_on_activity" = guards_on_activity,
		"paths" = paths, "path_steps" = path_steps, "attacks_attempted" = attacks,
		"crew_size" = length(crew?.members), "crew_awake_samples" = awake_crew_samples, "crew_hunting_samples" = hunting_samples, "crew_attack_actions" = crew_attack_actions,
		"initial_moles" = initial_moles, "final_moles" = supply.air_contents.total_moles(), "moles_released" = initial_moles - supply.air_contents.total_moles(),
		"outlet_connected_to_vacuum" = connected_to_vacuum())

/datum/controller/subsystem/rustdream_bench/proc/loaded_camp(label, turf/origin, planet = FALSE)
	if(!origin || loaded_levels["[origin.z]"])
		return null
	var/obj/effect/abstract/rd_loaded_site/site = new(origin)
	site.site_name = label
	loaded_levels["[site.z]"] = TRUE
	loaded_sites += site
	site.equip_site(planet)
	rustg_file_append("[json_encode(list("label" = label, "z" = site.z, "wt" = world.time))]\n", "[out_dir]/sites.ndjson")
	return site

/datum/controller/subsystem/rustdream_bench/proc/loaded_planet(key, seed)
	var/obj/structure/overmap/planet/planet = busy_contact(key, seed)
	planet.preserve_level = TRUE
	rand_seed(seed)
	if(planet.load_level() || !planet.loaded)
		return FALSE
	var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[planet.planet_key]
	if(tracker && !tracker.populated)
		SSplanet_mobs.spawn_planet_mobs(tracker)
	for(var/mob/living/actor in GLOB.mob_living_list)
		if(planet.footprint.contains_turf(get_turf(actor)))
			loaded_adopt(actor)
	live_resident_mobs(planet, TRUE)
	for(var/datum/map_footprint/deck as anything in planet.footprint.get_stack_footprints())
		var/turf/start = locate(deck.low_x + 5, deck.low_y + 5, deck.z_value)
		if(!loaded_camp(key, start, TRUE))
			return FALSE
	return TRUE

/datum/controller/subsystem/rustdream_bench/proc/loaded_outpost()
	var/turf/marker = SSovermap.get_unused_overmap_square()
	var/obj/structure/overmap/dynamic/player_outpost/home = new(marker)
	home.shell_template = new /datum/map_template/player_outpost/clean
	home.founder_ckey = "benchmark"
	if(!home.load_level())
		return FALSE
	var/datum/outpost_upgrade/prison/wing = new(home)
	home.outpost_upgrades["prison"] = wing
	var/turf/southwest = locate(home.template_bottom_left.x, home.template_bottom_left.y + home.shell_template.height + 3, home.upgrade_level_z())
	if(home.place_outpost_upgrade(wing, southwest, 0, null) || !wing.prison)
		return FALSE
	var/turf/camp = locate(home.build_bounds[1] + 2, home.build_bounds[2] + 2, home.upgrade_level_z())
	var/obj/effect/abstract/rd_loaded_site/site = loaded_camp("outpost prison", camp)
	if(!site)
		return FALSE
	for(var/i in 1 to 3)
		var/datum/outpost_guard_record/payroll = wing.prison.add_guard_record(TRUE)
		if(!payroll.guard)
			return FALSE
		site.adopt(payroll.guard)
	return TRUE

/datum/controller/subsystem/rustdream_bench/proc/loaded_ship(index)
	rand_seed(base_seed + 750 + index)
	var/obj/structure/overmap/ship/ship = index == 1 ? SSovermap.initial_ship : SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/goon)
	var/obj/docking_port/mobile/port = ship?.shuttle
	if(!port)
		return FALSE
	var/turf/camp
	if(index == 1)
		var/datum/turf_reservation/bunk = SSmapping.request_turf_block_reservation(20, 16, z_reservation = port.z, requester = "loaded-round camp")
		camp = bunk?.bottom_left_turfs?[1]
	else
		if(SSmapping.at_z_level_ceiling())
			return FALSE
		var/datum/space_level/level = SSmapping.add_new_zlevel("Benchmark berth [index]", list(ZTRAIT_LINKAGE = UNAFFECTED), mint_reason = "occupied loaded-round hull")
		var/obj/docking_port/stationary/berth = new(locate(120, 120, level.z_value))
		berth.dir = port.dir
		berth.width = port.width
		berth.height = port.height
		berth.dwidth = port.dwidth
		berth.dheight = port.dheight
		var/list/bounds = berth.return_coords()
		initialize_uninitialized_block_turfs(locate(bounds[1], bounds[2], level.z_value), locate(bounds[3], bounds[4], level.z_value))
		if(port.initiate_docking(berth) != DOCKING_SUCCESS || port.z != level.z_value)
			return FALSE
		camp = locate(68, 68, level.z_value)
	var/obj/effect/abstract/rd_loaded_site/site = loaded_camp("crew hull [index]", camp)
	if(!site)
		return FALSE
	var/crew = 0
	for(var/turf/tile as anything in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(!tile || !port.shuttle_areas[tile.loc] || !isfloorturf(tile) || tile.is_blocked_turf() || tile.return_air()?.return_pressure() < 60)
			continue
		if(!site.boarder)
			site.boarder = site.training_target(tile)
			site.adopt(site.boarder)
			continue
		var/mob/living/carbon/human/npc/faction_pirate/grey/melee/mate = new(tile)
		if(!pirate_crew_enlist_defender(mate, ship))
			return FALSE
		site.adopt(mate)
		site.RegisterSignal(mate, COMSIG_MOB_ITEM_ATTACK, TYPE_PROC_REF(/obj/effect/abstract/rd_loaded_site, count_crew_attack))
		if(++crew == 6)
			break
	site.crew = pirate_crew_of(ship, FALSE)
	return crew == 6 && site.crew

/datum/controller/subsystem/rustdream_bench/proc/loaded_ship_identity(obj/structure/overmap/ship/hull)
	var/list/modules = list()
	for(var/slot in hull.upgrade_selections)
		var/datum/ship_upgrade_module/selected = hull.upgrade_selections[slot]
		modules[slot] = selected.id
	return list("template" = "[hull.source_template.type]", "theme" = hull.theme, "modules" = modules)

/datum/controller/subsystem/rustdream_bench/proc/loaded_population()
	var/list/population = list()
	for(var/mob/living/actor in GLOB.mob_living_list)
		var/turf/location = get_turf(actor)
		population["[actor.type]|z[location?.z]|stat[actor.stat]"]++
	return population

/datum/controller/subsystem/rustdream_bench/proc/run_loaded_round()
	var/list/report = list("mode" = mode, "seed" = base_seed, "clients" = length(GLOB.clients), "tick_lag" = world.tick_lag,
		"log_directory" = GLOB.log_directory, "boot_runtimes" = GLOB.total_runtimes, "subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()))
	loaded_sites = list()
	loaded_awake = list()
	loaded_levels = list()
	loaded_completions = list()
	report["roundstart_ship"] = loaded_ship_identity(SSovermap.initial_ship)
	report["native_lighting"] = SSlighting.rd_native
	busy_seeds = list()
	var/problem
	for(var/key in list("beach", "ice_deep"))
		if(!loaded_planet(key, base_seed + 1 + length(loaded_sites)))
			problem = "Building [key]"
			break
	if(!problem && !loaded_outpost())
		problem = "Building player outpost or prison guard duty"
	var/hulls = 0
	while(!problem && (length(loaded_levels) < 8 || hulls < 2))
		if(!loaded_ship(++hulls))
			problem = "Building occupied hull [hulls]"
	if(!problem)
		// Let map initialization drain before observing the active workload.
		sleep(5 SECONDS)
		loaded_sample(report)
	if(problem)
		report["error"] = problem
	report["runtimes_total"] = GLOB.total_runtimes
	report["occupied_levels"] = length(loaded_levels)
	add_round_helper_counters(report)
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/loaded_sample(list/report)
	loaded_profile_pulse = clamp(loaded_profile_pulse, 1, LOADED_PULSES)
	var/runtime_start = GLOB.total_runtimes
	report["setup_runtimes"] = runtime_start - report["boot_runtimes"]
	report["world_living_before"] = length(GLOB.mob_living_list)
	report["population_before"] = loaded_population()
	var/list/site_inputs = list()
	for(var/obj/effect/abstract/rd_loaded_site/site in loaded_sites)
		site_inputs += list(site.census())
	report["sites_before"] = site_inputs
#ifdef RUSTDREAM_LOADED_REPLAY
	report["budget_reads_per_tick"] = 8192
#endif
	// Restore ordinary gameplay RNG after the fixture's per-position setup rolls.
	GLOB.rd_census_seed = null
	rand_seed(base_seed)
	var/list/fire_counts = list(SSair.times_fired, SSmobs.times_fired, SSmachines.times_fired, SSpathfinder.times_fired)
	for(var/obj/effect/abstract/rd_loaded_site/site in loaded_sites)
		site.start_load()
	// Identical startup for the paired runs. Admit kernels only for the measured load.
	SSpathfinder.rd_level_path = loaded_path && rd_has("level_path")
	SSai_behaviors.rd_level_sense = loaded_sense && rd_has("level_sense")
	report["path_enabled"] = SSpathfinder.rd_level_path
	report["sense_enabled"] = SSai_behaviors.rd_level_sense
	if(SSpathfinder.rd_level_path)
		report["path_before"] = RD_CALL("rd_path_stats")()
	if(SSai_behaviors.rd_level_sense)
		report["sense_before"] = RD_CALL("rd_ai_sense_stats")()
	current_stage = "loaded"
	tick_samples.Cut()
	rustg_time_reset("bench_tick_wall")
	tick_monitor_active = TRUE
	var/trace_runtime_start
	for(var/n in 1 to LOADED_PULSES)
		if(n == loaded_profile_pulse)
			report["profile_after_ticks"] = length(tick_samples)
			report["loaded_profile_pulse"] = n
			trace_runtime_start = GLOB.total_runtimes
			if(!isnull(GLOB.rd_bench_loaded_query_mode))
				report["setup_position_checks"] = GLOB.position_lookup_checks
				GLOB.position_lookup_mode = GLOB.rd_bench_loaded_query_mode
			rdprof_begin_sample()
		for(var/obj/effect/abstract/rd_loaded_site/site in loaded_sites)
			site.process(2)
		sleep(2 SECONDS)
	rdprof_end_sample()
	tick_monitor_active = FALSE
	if(SSpathfinder.rd_level_path)
		report["path_after"] = RD_CALL("rd_path_stats")()
	if(SSai_behaviors.rd_level_sense)
		report["sense_after"] = RD_CALL("rd_ai_sense_stats")()
	report["runtimes"] = GLOB.total_runtimes - runtime_start
	report["profile_runtimes"] = GLOB.total_runtimes - trace_runtime_start
	report["world_living_after"] = length(GLOB.mob_living_list)
	report["world_population_by_type_level_state"] = loaded_population()
	report["ordered_path_completions"] = loaded_completions
	report["fires_air_mobs_machines_pathfinder"] = list(SSair.times_fired - fire_counts[1], SSmobs.times_fired - fire_counts[2], SSmachines.times_fired - fire_counts[3], SSpathfinder.times_fired - fire_counts[4])
	report["ticks"] = tick_samples
	report["tick_summary"] = summarize_ticks(tick_samples)
	var/list/census = list()
	for(var/obj/effect/abstract/rd_loaded_site/site in loaded_sites)
		census += list(site.census())
	report["sites"] = census

#undef LOADED_PULSES
#endif
