// Appended to a scratch DME by a diagnostic build only (the include argument of compile_bench_dmb).
// Writes one line per game tick to the worldgen log saying what the master controller did in that tick,
// how much planet work ran, and which subsystems went a long time without firing. Timing builds do not
// include this file.
GLOBAL_DATUM(rd_mc_trace, /datum/rd_mc_trace)

/datum/rd_mc_trace
	var/cur_tick = -1
	var/cur_ms = 0
	/// Tick usage when the first hook of the tick ran, and which hook it was.
	var/first_usage = 0
	var/first_hook = "-"
	var/sampler_usage = -1
	/// Times Loop() reached the top of its loop this tick, and tick usage at the first of them.
	var/mc_wakes = 0
	var/mc_wake_usage = -1
	var/mc_checks = 0
	var/rq_calls = 0
	var/rq_in = -1
	var/rq_out = -1
	var/rq_reserve = -1
	var/rq_before = 0
	var/rq_after = 0
	var/rq_skip = ""
	/// Planet build and unload service closed this tick, in ms, and slices.
	var/service_ms = 0
	var/service_slices = 0
	var/service_who = ""
	/// Planet service already spent this tick when the controller first woke in it. Above zero means planet
	/// work ran ahead of the controller.
	var/service_before_wake = 0
	/// Planet service ran in this tick after a continuation found the controller sleeping through it.
	var/absent_service = 0
	/// Times the controller woke in a tick a continuation had already called controller-free. Should stay 0.
	var/absent_wrong = 0
	/// Subsystem fire bookkeeping.
	var/list/fired_count = list()
	var/list/fired_tick = list()
	var/list/fired_ms = list()
	var/last_iteration = -1
	var/iteration_tick = 0
	var/iteration_ms = 0
	var/datum/controller/master/watched

/datum/rd_mc_trace/New()
	rustg_time_reset("rd_mc_trace")
	WRITE_LOG(GLOB.worldgen_log, "MCT start wt=[world.time] tick_lag=[world.tick_lag]")

/datum/rd_mc_trace/proc/queue_length()
	. = 0
	var/datum/controller/subsystem/node = Master.queue_head
	while(node && . < 500)
		.++
		node = node.queue_next

/datum/rd_mc_trace/proc/describe_plan(datum/rd_planet_plan/plan)
	if(QDELETED(plan))
		return "deleted"
	var/short = replacetext("[plan.type]", "/datum/rd_planet_plan", "plan")
	return "[short],ws=[isnull(plan.waiting_since) ? "-" : (world.time - plan.waiting_since) / world.tick_lag],rs=[isnull(plan.waiting_reserve_ms) ? "-" : plan.waiting_reserve_ms],ps=[plan.playing_share],rh=[plan.recipe_headroom],late=[plan.late_running],ruin=[!!plan.active_ruin],pw=[(world.time - plan.playing_wait_tick) / world.tick_lag]"

/datum/rd_mc_trace/proc/describe_waiters()
	var/list/parts = list()
	for(var/datum/rd_planet_plan/plan as anything in Master.rd_budget_waiters)
		parts += "B([describe_plan(plan)])"
	for(var/datum/rd_planet_plan/plan as anything in Master.rd_playing_queue)
		parts += "P([describe_plan(plan)])"
	return parts.Join(" ")

/// Close the previous tick's record and open a new one. Every hook calls this first.
/datum/rd_mc_trace/proc/open_tick(hook)
	if(cur_tick == world.time)
		return
	var/now_ms = rustg_time_milliseconds("rd_mc_trace")
	if(cur_tick >= 0)
		var/waiters = (length(Master.rd_budget_waiters) || length(Master.rd_playing_queue)) ? describe_waiters() : ""
		var/test = ""
#ifdef UNIT_TESTS
		test = GLOB.current_test ? " ut=[GLOB.current_test.type]" : ""
#endif
		WRITE_LOG(GLOB.worldgen_log, "MCT t=[cur_tick] len_ms=[now_ms - cur_ms] first=[first_hook]@[round(first_usage, 0.1)] samp=[round(sampler_usage, 0.1)] it=[Master.iteration] sd=[round(Master.sleep_delta, 0.01)] lr=[isnull(Master.last_run) ? "-" : (cur_tick - Master.last_run) / world.tick_lag] wk=[mc_wakes]@[round(mc_wake_usage, 0.1)] ck=[mc_checks] rq=[rq_calls] ri=[round(rq_in, 0.1)] ro=[round(rq_out, 0.1)] rv=[round(rq_reserve, 0.1)] qb=[rq_before] qa=[rq_after] ql=[queue_length()] cl=[round(Master.current_ticklimit, 0.1)] df=[Failsafe ? Failsafe.defcon : "-"] svc=[round(service_ms, 0.1)]x[service_slices] sb=[round(service_before_wake, 0.1)] ab=[absent_service] aw=[absent_wrong][service_who ? " who=[service_who]" : ""][rq_skip ? " skip=[rq_skip]" : ""][waiters ? " w=[waiters]" : ""][test]")
	cur_tick = world.time
	cur_ms = now_ms
	first_usage = TICK_USAGE_REAL
	first_hook = hook
	sampler_usage = -1
	mc_wakes = 0
	mc_wake_usage = -1
	mc_checks = 0
	rq_calls = 0
	rq_in = -1
	rq_out = -1
	rq_reserve = -1
	rq_before = 0
	rq_after = 0
	rq_skip = ""
	service_ms = 0
	service_slices = 0
	service_who = ""
	service_before_wake = 0
	absent_service = 0

/datum/rd_mc_trace/proc/sample()
	open_tick("S")
	sampler_usage = TICK_USAGE_REAL
	var/now_ms = rustg_time_milliseconds("rd_mc_trace")
	if(watched != Master)
		// A recreated controller starts its count again.
		if(watched)
			WRITE_LOG(GLOB.worldgen_log, "MCT controller replaced at t=[world.time] new_iteration=[Master.iteration]")
		watched = Master
		last_iteration = Master.iteration
		iteration_tick = world.time
		iteration_ms = now_ms
	if(Master.iteration != last_iteration)
		var/gap_ds = world.time - iteration_tick
		if(gap_ds >= 10)
			WRITE_LOG(GLOB.worldgen_log, "MCG controller gap_ds=[gap_ds] gap_ms=[now_ms - iteration_ms] t=[world.time] it=[Master.iteration]")
		last_iteration = Master.iteration
		iteration_tick = world.time
		iteration_ms = now_ms
	for(var/datum/controller/subsystem/subsystem as anything in Master.subsystems)
		if(subsystem.flags & SS_NO_FIRE)
			continue
		var/count = subsystem.times_fired
		var/old = fired_count[subsystem]
		if(isnull(old))
			fired_count[subsystem] = count
			fired_tick[subsystem] = world.time
			fired_ms[subsystem] = now_ms
			continue
		if(count == old)
			continue
		var/gap_ds = world.time - fired_tick[subsystem]
		var/wait_ds = (subsystem.flags & SS_TICKER) ? subsystem.wait * world.tick_lag : subsystem.wait
		if(gap_ds >= max(20, wait_ds * 3) || (count - old > 1 && wait_ds >= 20))
			WRITE_LOG(GLOB.worldgen_log, "MCG ss=[subsystem.name] gap_ds=[gap_ds] gap_ms=[now_ms - fired_ms[subsystem]] fires=[count - old] wait_ds=[wait_ds] t=[world.time] queued=[subsystem.queued_time] next=[subsystem.next_fire] state=[subsystem.state]")
		fired_count[subsystem] = count
		fired_tick[subsystem] = world.time
		fired_ms[subsystem] = now_ms

/datum/rd_mc_trace/proc/run_sampler()
	set waitfor = FALSE
	while(TRUE)
		sample()
		sleep(world.tick_lag)

/datum/controller/master/StartProcessing(delay)
	if(!GLOB.rd_mc_trace)
		GLOB.rd_mc_trace = new
		GLOB.rd_mc_trace.run_sampler()
	return ..()

// Loop() reads this entry once at the top of every pass, before it decides whether to back off.
/datum/controller/configuration/Get(entry_type)
	if(entry_type == /datum/config_entry/number/drift_dump_threshold)
		var/datum/rd_mc_trace/trace = GLOB.rd_mc_trace
		if(trace)
			trace.open_tick("M")
			if(!trace.mc_wakes)
				trace.mc_wake_usage = TICK_USAGE_REAL
				trace.service_before_wake = Master.rd_active_service_ms()
			if(Master.rd_master_absent_tick == world.time)
				trace.absent_wrong++
			trace.mc_wakes++
	return ..()

/datum/controller/master/CheckQueue(list/subsystemstocheck)
	var/datum/rd_mc_trace/trace = GLOB.rd_mc_trace
	if(trace)
		trace.open_tick("C")
		trace.mc_checks++
	return ..()

/datum/controller/master/RunQueue()
	var/datum/rd_mc_trace/trace = GLOB.rd_mc_trace
	if(!trace)
		return ..()
	trace.open_tick("R")
	trace.rq_calls++
	trace.rq_in = TICK_USAGE_REAL
	trace.rq_before = trace.queue_length()
	. = ..()
	trace.rq_out = TICK_USAGE_REAL
	trace.rq_after = trace.queue_length()

/datum/controller/master/rd_queue_reserve()
	. = ..()
	var/datum/rd_mc_trace/trace = GLOB.rd_mc_trace
	if(!trace)
		return
	trace.rq_reserve = .
	if(. < TICK_LIMIT_RUNNING)
		return
	for(var/datum/rd_planet_plan/plan as anything in rd_budget_waiters)
		if(world.time >= plan.waiting_since + RD_PLANET_SKIP_LIMIT * world.tick_lag)
			trace.rq_skip = "B([trace.describe_plan(plan)])"
			return
	for(var/datum/rd_planet_plan/plan as anything in rd_playing_queue)
		if(!QDELETED(plan) && !isnull(plan.waiting_since) && world.time >= plan.waiting_since + RD_PLANET_SKIP_LIMIT * world.tick_lag)
			trace.rq_skip = "P([trace.describe_plan(plan)])"
			return

/datum/controller/master/rd_end_service()
	var/datum/rd_mc_trace/trace = GLOB.rd_mc_trace
	if(trace && rd_service_owner && rd_service_tick == world.time)
		trace.open_tick("E")
		trace.service_ms += max(0, TICK_USAGE_REAL * world.tick_lag - rd_service_start_ms)
		trace.service_slices++
		if(rd_master_absent_tick == world.time)
			trace.absent_service = 1
		if(length(trace.service_who) < 80)
			trace.service_who += "[replacetext("[rd_service_owner.type]", "/datum/rd_planet_plan", "plan")];"
	return ..()
