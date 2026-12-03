#ifdef RUSTDREAM_BENCH
/// Observe complete air cycles after the busy round's ships and resident planets exist.
/datum/controller/subsystem/rustdream_bench
	var/air_scenario = FALSE
	var/air_armed = FALSE
	var/air_cycles = 0
	var/turf/open/air_breach
	var/turf/open/air_ignition
	var/list/air_deck = list()
	var/list/air_rows
	var/list/air_samples = list()
	var/list/air_elapsed
	var/list/air_count
	var/list/air_slices = list()
	var/air_inside_cells = FALSE
	var/air_inside_groups = FALSE
	var/air_initial_runtimes = 0

/datum/controller/subsystem/rustdream_bench/proc/busy_air_course(obj/docking_port/mobile/port, list/report)
	var/list/coords = list()
	for(var/turf/open/floor/tile in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(!port.shuttle_areas[tile.loc])
			continue
		air_deck += tile
		coords += list(list(tile.x - port.x, tile.y - port.y, tile.z - port.z))
		if(length(tile.atmos_adjacent_turfs) < 3 || tile.return_air_readonly()?.return_pressure() < 80 || tile.is_blocked_turf())
			continue
		if(!air_breach)
			air_breach = tile
		else if(!air_ignition && get_dist(tile, air_breach) >= 5)
			air_ignition = tile
	if(!air_breach || !air_ignition)
		throw EXCEPTION("Missing two separated breathable open deck tiles")
	report["coordinates"] = coords
	report["breach_index"] = air_deck.Find(air_breach)
	report["ignition_index"] = air_deck.Find(air_ignition)
	report["setup_runtimes"] = GLOB.total_runtimes
	report["native_air"] = SSair.rd_native_air
	air_rows = list()
	air_armed = TRUE
	var/deadline = world.time + 2 MINUTES
	while(air_armed && world.time < deadline)
		sleep(world.tick_lag)
	report["cycles"] = air_rows
	report["slices"] = air_slices
	report["scenario_runtimes"] = GLOB.total_runtimes - air_initial_runtimes
	report["samples"] = air_samples
	if(air_armed || air_cycles != 24)
		throw EXCEPTION("Completed [air_cycles] air cycles")

/datum/controller/subsystem/rustdream_bench/proc/air_sample(cycle)
	var/list/values = list()
	for(var/turf/open/tile as anything in air_deck)
		var/datum/gas_mixture/mix = tile.return_air_readonly()
		values += list(list(mix.return_pressure(), mix.temperature))
	air_samples += list(list("cycle" = cycle, "values" = values))

/datum/controller/subsystem/rustdream_bench/proc/air_boundary()
	if(!air_elapsed)
		air_initial_runtimes = GLOB.total_runtimes
		// Opening a hole directly through the deck exposes each cardinal neighbour to space.
		var/index = air_deck.Find(air_breach)
		air_breach = air_breach.ChangeTurf(/turf/open/space)
		air_deck[index] = air_breach
		air_breach.immediate_calculate_adjacent_turfs()
		for(var/turf/open/adjacent in air_breach.atmos_adjacent_turfs)
			SSair.add_to_active(adjacent)
		var/datum/gas_mixture/fuel = air_ignition.return_air()
		ASSERT_GAS(/datum/gas/plasma, fuel)
		fuel.gases[/datum/gas/plasma][MOLES] += 12
		fuel.temperature = 1000
		air_ignition.hotspot_expose(1000, CELL_VOLUME)
		air_sample(0)
		busy_mark("breach_and_fire", list("vacuum_neighbors" = length(air_breach.atmos_adjacent_turfs), "ignited" = !!air_ignition.active_hotspot))
		tick_monitor_active = TRUE
		rustg_time_reset("bench_tick_wall")
	else
		air_cycles++
		if(SSair.rd_native_air)
			var/list/counts = RD_CALL("rd_air_counts")()
			air_count["accepted_edges"] = counts[1]
			air_count["nonzero_edges"] = counts[2]
			air_count["proposed_edges"] = counts[3]
			air_elapsed["frozen_window"] = counts[4]
		air_rows += list(list("cycle" = air_cycles, "wt" = world.time, "ms" = air_elapsed, "count" = air_count))
		if(air_cycles in list(1, 2, 4, 8, 16, 24))
			air_sample(air_cycles)
		if(air_cycles == 24)
			air_armed = FALSE
			air_elapsed = null
			tick_monitor_active = FALSE
			return
	air_elapsed = list()
	air_count = list()
	var/list/machine_turfs = list()
	for(var/obj/machinery/machine in SSair.atmos_machinery)
		var/turf/location = get_turf(machine)
		if(location)
			machine_turfs[location] = TRUE
	air_count["registered_machine_turfs"] = length(machine_turfs)

/datum/controller/subsystem/air/fire(resumed = FALSE)
	var/datum/controller/subsystem/rustdream_bench/bench = SSrustdream_bench
	if(!bench?.air_armed || !can_fire)
		return ..()
	var/start = TICK_USAGE_REAL
	. = ..()
	if(bench.air_elapsed)
		var/ms = TICK_USAGE_TO_MS(start)
		bench.air_elapsed["air"] += ms
		bench.air_slices += list(list(world.time, bench.air_cycles + 1, ms))
	if(state == SS_RUNNING && currentpart == SSAIR_PIPENETS)
		bench.air_boundary()

// Time the actual queue slices, including resumed calls. The work count is the
// number of dequeued items. A pipeline's work unit is a network, not a turf.
#define AIR_STAGE(label, queue) \
	var/datum/controller/subsystem/rustdream_bench/bench = SSrustdream_bench; \
	if(!bench?.air_elapsed) { return ..(); } \
	var/items = resumed ? length(currentrun) : length(queue); \
	var/start = TICK_USAGE_REAL; \
	. = ..(); \
	bench.air_elapsed[label] += TICK_USAGE_TO_MS(start); \
	bench.air_count[label] += items - length(currentrun);

/datum/controller/subsystem/air/process_pipenets(resumed = FALSE)
	AIR_STAGE("pipenets", networks)

/datum/controller/subsystem/air/process_atmos_machinery(resumed = FALSE)
	AIR_STAGE("machinery", atmos_machinery)

/datum/controller/subsystem/air/process_hotspots(resumed = FALSE)
	AIR_STAGE("hotspots", hotspots)

/datum/controller/subsystem/air/process_active_turfs(resumed = FALSE)
	if(!SSrustdream_bench?.air_elapsed)
		return ..()
	SSrustdream_bench.air_inside_cells = TRUE
	AIR_STAGE("active", active_turfs)
	bench.air_inside_cells = FALSE

/datum/controller/subsystem/air/process_excited_groups(resumed = FALSE)
	if(!SSrustdream_bench?.air_elapsed)
		return ..()
	SSrustdream_bench.air_inside_groups = TRUE
	AIR_STAGE("groups", excited_groups)
	bench.air_inside_groups = FALSE

#undef AIR_STAGE

/datum/excited_group/self_breakdown(roundstart = FALSE, poke_turfs = FALSE)
	var/datum/controller/subsystem/rustdream_bench/bench = SSrustdream_bench
	if(!bench?.air_elapsed || !bench.air_inside_groups)
		return ..()
	var/start = TICK_USAGE_REAL
	var/members = length(turf_list)
	. = ..()
	bench.air_elapsed["group_equalize"] += TICK_USAGE_TO_MS(start)
	bench.air_count["group_equalize"] += members

/datum/gas_mixture/turf/share(datum/gas_mixture/sharer, our_coeff, sharer_coeff)
	var/datum/controller/subsystem/rustdream_bench/bench = SSrustdream_bench
	if(!bench?.air_elapsed || !bench.air_inside_cells)
		return ..()
	var/label = sharer.type == /datum/gas_mixture/turf ? "turf_share" : "reservoir_share"
	var/start = TICK_USAGE_REAL
	. = ..()
	bench.air_elapsed[label] += TICK_USAGE_TO_MS(start)
	bench.air_count[label]++

/datum/gas_mixture/turf/react(datum/holder)
	var/datum/controller/subsystem/rustdream_bench/bench = SSrustdream_bench
	if(!bench?.air_elapsed || !bench.air_inside_cells || !isturf(holder))
		return ..()
	var/start = TICK_USAGE_REAL
	. = ..()
	bench.air_elapsed["cell_react"] += TICK_USAGE_TO_MS(start)
	bench.air_count["cell_react"]++
	if(. & (REACTING | STOP_REACTIONS))
		bench.air_count["reacting"]++
#endif
