#ifdef RUSTDREAM_BENCH
/// Offer fresh work each world tick. Unserved demand expires at the boundary, even
/// if the MC resumes a paused fire. Repeated dispatches share one tick's demand.
SUBSYSTEM_DEF(rd_background_load)
	name = "Benchmark background load"
	flags = SS_NO_INIT
	priority = FIRE_PRIORITY_DEFAULT
	can_fire = FALSE
	var/demand_ms = 0
	var/service_tick
	var/served_ms = 0

/datum/controller/subsystem/rd_background_load/fire(resumed)
	if(service_tick != world.time)
		service_tick = world.time
		served_ms = 0
	var/start = TICK_USAGE_REAL * world.tick_lag
	var/deadline = start + demand_ms - served_ms
	while(TICK_USAGE_REAL * world.tick_lag < deadline)
		if(MC_TICK_CHECK)
			break
	served_ms += TICK_USAGE_REAL * world.tick_lag - start

/datum/controller/subsystem/rustdream_bench
	var/background_load_ms = 0
	var/measure_landing_unloads = FALSE
	var/meter_all_plans = FALSE
	var/list/mc_windows

/datum/controller/subsystem/rustdream_bench/proc/mc_stats()
	var/list/stats = list()
	for(var/datum/controller/subsystem/subsystem as anything in Master.subsystems)
		if(subsystem.flags & SS_NO_FIRE)
			continue
		stats[subsystem.name] = list("fires" = subsystem.times_fired, "priority" = subsystem.priority,
			"cost_ms" = subsystem.cost, "allocation_pct" = subsystem.tick_allocation_avg,
			"ticks_per_fire" = subsystem.ticks, "paused" = subsystem.paused_ticks)
	return stats
#endif
