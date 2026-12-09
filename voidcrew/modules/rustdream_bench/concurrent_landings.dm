#ifdef RUSTDREAM_BENCH
/// One live round. Timings use a single monotonic clock shared by all four contacts.
/datum/controller/subsystem/rustdream_bench
	var/list/landing_records
	var/list/landing_errors
	var/landings_pending = 0
	var/list/landing_plan_records
	var/datum/rd_planet_plan/landing_meter_owner
	var/landing_meter_tick
	var/landing_meter_ms
	var/landing_tick_first_ms
	var/landing_last_build_ms
	var/list/landing_subsystem_ms
	var/list/landing_long_dispatches
	var/landing_last_subsystem
	var/landing_last_subsystem_end_ms

/// Sum intervals between checkpoints on the same continuation and tick. A hand-off,
/// lock wait, completion or tick boundary closes the interval.
/datum/controller/subsystem/rustdream_bench/proc/landing_budget_sample(datum/rd_planet_plan/plan, now_ms)
	if(!landings_pending && !(meter_all_plans && landing_subsystem_ms))
		return
	if(landing_meter_owner == plan && landing_meter_tick == world.time)
		var/dt = now_ms - landing_meter_ms
		cur_tick_build_ms += dt
		landing_last_build_ms = now_ms
		if((response_phase || tg_active) && dt > 0)
			record_plan_slice(plan, dt)
	else
		var/list/record = landing_plan_records?[REF(plan)]
		if(!record && !meter_all_plans)
			landing_meter_owner = null
			return
		if(record && isnull(record["first_budget_wt"]))
			record["first_budget_wt"] = world.time
		landing_meter_owner = plan
		landing_meter_tick = world.time
	if(isnull(landing_tick_first_ms))
		landing_tick_first_ms = now_ms
	landing_meter_ms = now_ms

/datum/controller/subsystem/rustdream_bench/proc/landing_budget_stop(datum/rd_planet_plan/plan, reason)
	if((!landings_pending && !(meter_all_plans && landing_subsystem_ms)) || !plan)
		return
	if(landing_meter_owner == plan)
		if(landing_meter_tick == world.time)
			landing_last_build_ms = TICK_USAGE_REAL * world.tick_lag
			var/dt = landing_last_build_ms - landing_meter_ms
			cur_tick_build_ms += dt
			if((response_phase || tg_active) && dt > 0)
				record_plan_slice(plan, dt)
		landing_meter_owner = null
	landing_wait(plan, reason)

/// ignite returns at the first suspension. Remove any metered synchronous build
/// inside that dispatch so the build and subsystem columns are exclusive.
/datum/controller/subsystem/rustdream_bench/proc/landing_subsystem_slice(datum/controller/subsystem/subsystem, elapsed_ms, build_before)
	var/exclusive_ms = max(0, elapsed_ms - (cur_tick_build_ms - build_before))
	landing_subsystem_ms[subsystem.name] += exclusive_ms
	landing_last_subsystem = subsystem.name
	landing_last_subsystem_end_ms = TICK_USAGE_REAL * world.tick_lag
	if(exclusive_ms > 60)
		LAZYADD(landing_long_dispatches, list(list("name" = subsystem.name, "ms" = exclusive_ms, "end_ms" = landing_last_subsystem_end_ms)))

/datum/controller/subsystem/rustdream_bench/proc/landing_wait(datum/rd_planet_plan/plan, reason)
	if(!landings_pending || !plan)
		return
	var/list/record = landing_plan_records[REF(plan)]
	if(!record || record["waiting_for"] == reason)
		return
	var/now_ms = rustg_time_milliseconds("rd_landings")
	var/previous = record["waiting_for"]
	if(previous)
		var/list/durations = record["budget_wait_ms"]
		durations[previous] += now_ms - record["wait_start_ms"]
	record["waiting_for"] = reason
	if(reason)
		record["wait_start_ms"] = now_ms
		var/list/waits = record["budget_waits"]
		waits[reason]++
		cur_tick_yields++

/datum/controller/subsystem/rustdream_bench/proc/landing_ruins_begin(obj/structure/overmap/planet/owner)
	var/list/record = landing_records?[owner]
	if(record)
		record["start_ms"] = rustg_time_milliseconds("rd_landings")
		record["planned"] = owner.rd_build?.info?["ruins"]
		record["eager"] = owner.rd_build?.info?["eager"]

/datum/controller/subsystem/rustdream_bench/proc/landing_ruins_end(obj/structure/overmap/planet/owner)
	var/list/record = landing_records?[owner]
	if(record)
		record["end_ms"] = rustg_time_milliseconds("rd_landings")

/datum/controller/subsystem/rustdream_bench/proc/landing_reader_yield(datum/rd_planet_plan/plan)
	if(!landing_records)
		return
	var/list/record = landing_records[plan.site.owner]
	if(record)
		var/list/slices = record["reader_yields_ms"]
		slices += rustg_time_milliseconds("rd_landings")

/datum/controller/subsystem/rustdream_bench/proc/landing_stamp(obj/structure/overmap/planet/owner, datum/map_template/ruin/ruin, turf/corner, list/bounds)
	var/list/record = landing_records?[owner]
	if(record)
		var/list/stamps = record["stamps"]
		var/turf/low = locate(bounds[MAP_MINX], bounds[MAP_MINY], bounds[MAP_MINZ])
		var/turf/high = locate(bounds[MAP_MAXX], bounds[MAP_MAXY], bounds[MAP_MAXZ])
		stamps += list(list("template" = "[ruin.type]", "corner" = list(corner.x, corner.y, corner.z), "bounds" = bounds.Copy(),
			"reserved_at_stamp" = landing_yard_reserved(low, high)))

/datum/controller/subsystem/rustdream_bench/proc/landing_yard_reserved(turf/low, turf/high)
	for(var/turf/tile as anything in block(low, high))
		if(!(tile.turf_flags & NO_RUINS))
			return FALSE
	return TRUE

/datum/controller/subsystem/rustdream_bench/proc/landing_finished(obj/structure/overmap/planet/owner, success)
	SIGNAL_HANDLER
	var/list/record = landing_records[owner]
	record["finished_ms"] = rustg_time_milliseconds("rd_landings")
	record["finished_tick"] = GLOB.rustdream_bench_ticks
	record["total_runtimes_at_finish"] = GLOB.total_runtimes
	if(success && owner.rd_built && owner.loaded && owner.footprint?.contains_turf(owner.reserve_dock?.loc) && owner.footprint.contains_turf(owner.reserve_dock_secondary?.loc))
		record["dockable_ms"] = record["finished_ms"]
	else
		landing_errors += "[owner.type] build finished without two usable docks"
	UnregisterSignal(owner, COMSIG_VOIDCREW_SITE_LOAD_FINISHED)
	owner.cancel_despawn_timer()
	landings_pending--

/datum/controller/subsystem/rustdream_bench/proc/check_landing(obj/structure/overmap/planet/owner, shared_start, shared_end)
	var/list/record = landing_records[owner]
	var/datum/map_footprint/site = owner.footprint
	record["dockable"] = !!(owner.loaded && site?.contains_turf(owner.reserve_dock?.loc) && site.contains_turf(owner.reserve_dock_secondary?.loc))
	if(!record["dockable"])
		landing_errors += "[owner.type] has no usable local docks"
	if(!site)
		return
	record["footprint"] = list(site.low_x, site.low_y, site.z_value, site.high_x, site.high_y, site.z_value)
	var/shared_slices = 0
	for(var/time in record["reader_yields_ms"])
		if(time >= shared_start && time < shared_end)
			shared_slices++
	record["shared_reader_yields"] = shared_slices
	if(!shared_slices)
		landing_errors += "[owner.type] never yielded a reader slice during four-way overlap"
	var/list/stamps = record["stamps"]
	if(!length(stamps) || length(stamps) != record["planned"])
		landing_errors += "[owner.type] placed [length(stamps)] of [record["planned"]] planned ruins"
	for(var/list/stamp as anything in stamps)
		var/list/bounds = stamp["bounds"]
		var/list/corner = stamp["corner"]
		var/turf/low = locate(bounds[MAP_MINX], bounds[MAP_MINY], bounds[MAP_MINZ])
		var/turf/high = locate(bounds[MAP_MAXX], bounds[MAP_MAXY], bounds[MAP_MAXZ])
		if(!site.contains_turf(low) || !site.contains_turf(high) || low.x != corner[1] || low.y != corner[2] || low.z != corner[3])
			landing_errors += "[owner.type] misplaced [stamp["template"]] at [json_encode(bounds)]"
			continue
		var/turf/center = locate(low.x + round((high.x - low.x + 1) / 2), low.y + round((high.y - low.y + 1) / 2), low.z)
		var/found = FALSE
		for(var/obj/effect/landmark/ruin/mark in center)
			if("[mark.ruin_template?.type]" == stamp["template"])
				found = TRUE
				break
		if(!found)
			landing_errors += "[owner.type] missing [stamp["template"]] landmark at [COORD(center)]"
		if(!stamp["reserved_at_stamp"])
			landing_errors += "[owner.type] placed [stamp["template"]] without yard flags at [json_encode(bounds)]"
		stamp["reserved_at_dock"] = landing_yard_reserved(low, high)
		if(!stamp["reserved_at_dock"])
			landing_errors += "[owner.type] lost [stamp["template"]] yard flags at [json_encode(bounds)]"
	for(var/obj/structure/overmap/planet/other as anything in landing_records)
		var/datum/map_footprint/neighbor = other.footprint
		if(other != owner && neighbor?.z_value == site.z_value && neighbor.low_x <= site.high_x && site.low_x <= neighbor.high_x && neighbor.low_y <= site.high_y && site.low_y <= neighbor.high_y)
			landing_errors += "[owner.type] overlaps [other.type]"

/datum/controller/subsystem/rustdream_bench/proc/run_concurrent_landings()
	landing_errors = list()
	landing_records = list()
	landing_plan_records = list()
	var/list/summary = list("planets" = list(), "errors" = landing_errors, "log_directory" = GLOB.log_directory)
	summary["subsystem_init_total_ms"] = subsystem_init_total_ms(collect_subsystem_init_times())
	rand_seed(base_seed)
	for(var/key in list("lava", "ice", "jungle", "wasteland"))
		var/obj/structure/overmap/planet/owner = find_or_spawn_planet(key)
		if(!owner)
			landing_errors += "Missing [key] contact"
			continue
		owner.zone_band = zone_band
		var/datum/rd_planet_plan/plan = owner.rd_prepare_plan()
		if(!plan?.job)
			landing_errors += "Missing [key] worker plan"
		var/launch = (key == "lava" || key == "jungle") ? "approach" : "arrival"
		var/list/record = list("planet" = key, "launch" = launch, "seed" = plan?.seed, "reader_yields_ms" = list(), "stamps" = list(), "budget_waits" = list(), "budget_wait_ms" = list())
		if(plan)
			landing_plan_records[REF(plan)] = record
		landing_records[owner] = record
		summary["planets"] += list(record)
		RegisterSignal(owner, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(landing_finished))

	// Reserve a destination before the clock starts. This is an ordinary space-ruin
	// template and exercises Master.StartLoadingMap while planet readers are asleep.
	var/datum/map_template/ruin/space/visitor
	for(var/key in SSmapping.space_ruins_templates)
		var/datum/map_template/ruin/space/candidate = SSmapping.space_ruins_templates[key]
		if(candidate.width && candidate.height && (!visitor || candidate.width * candidate.height < visitor.width * visitor.height))
			visitor = candidate
	var/datum/turf_reservation/pad
	if(visitor)
		pad = SSmapping.request_turf_block_reservation(visitor.width, visitor.height, requester = "Concurrent landing fixture")
	// Capture complete Tick-to-Tick intervals, including the boundaries that enclose the launches and final signal.
	begin_measurement("landings")
	landing_subsystem_ms = list()
	while(!length(tick_samples))
		sleep(world.tick_lag)
	tick_samples.Cut()
	var/launch_tick = GLOB.rustdream_bench_ticks
	var/runtimes_before = GLOB.total_runtimes
	rustg_time_reset("rd_landings")
	landings_pending = length(landing_records)
	for(var/obj/structure/overmap/planet/owner as anything in landing_records)
		var/list/record = landing_records[owner]
		if(record["launch"] == "approach")
			owner.rd_add_course(src)
		else
			owner.start_level_load()
	var/timeout = world.time + 5 MINUTES
	while(landings_pending && world.time < timeout)
		if(pad && isnull(summary["visitor_start_ms"]))
			for(var/obj/structure/overmap/planet/owner as anything in landing_records)
				var/list/record = landing_records[owner]
				if(!length(record["reader_yields_ms"]) || !isnull(record["end_ms"]))
					continue
				summary["visitor_start_ms"] = rustg_time_milliseconds("rd_landings")
				summary["visitor_loaded"] = !!visitor.load(pad.bottom_left_turfs[1])
				summary["visitor_end_ms"] = rustg_time_milliseconds("rd_landings")
				if(!summary["visitor_loaded"] || !isnull(record["end_ms"]))
					landing_errors += "The space ruin did not finish during the planet ruin stage"
				break
		sleep(world.tick_lag)
	if(isnull(summary["visitor_end_ms"]))
		landing_errors += "The independent space ruin never ran"
	if(landings_pending)
		landing_errors += "[landings_pending] landings timed out"
	var/final_tick = launch_tick
	var/runtimes_end = runtimes_before
	var/ready_count = 0
	var/last_ready_ms = 0
	for(var/obj/structure/overmap/planet/owner as anything in landing_records)
		var/list/record = landing_records[owner]
		if(!isnull(record["dockable_ms"]))
			ready_count++
			last_ready_ms = max(last_ready_ms, record["dockable_ms"])
		final_tick = max(final_tick, record["finished_tick"])
		runtimes_end = max(runtimes_end, record["total_runtimes_at_finish"])
	if(ready_count == 4)
		summary["all_dockable_ms"] = last_ready_ms
	if(landings_pending)
		final_tick = GLOB.rustdream_bench_ticks
		runtimes_end = GLOB.total_runtimes
	while(GLOB.rustdream_bench_ticks <= final_tick)
		sleep(world.tick_lag)
	summary["build_meter_enabled"] = measuring_active
	end_measurement()
	landing_subsystem_ms = null
	var/list/build_ticks = tick_samples.Copy(1, final_tick - launch_tick + 2)
	summary["tick_summary"] = summarize_ticks(build_ticks)
	if(!summary["tick_summary"]["max_build_ms"])
		landing_errors += "The landing build meter did not record service"
	summary["build_ticks"] = build_ticks
	summary["build_runtimes"] = runtimes_end - runtimes_before
	if(summary["build_runtimes"])
		landing_errors += "[summary["build_runtimes"]] runtimes during concurrent landings"
	var/shared_start = 0
	var/shared_end = INFINITY
	for(var/obj/structure/overmap/planet/owner as anything in landing_records)
		var/list/record = landing_records[owner]
		if(isnull(record["start_ms"]) || isnull(record["end_ms"]))
			landing_errors += "[owner.type] missing ruin stage timestamps"
		shared_start = max(shared_start, record["start_ms"])
		shared_end = min(shared_end, record["end_ms"])
	summary["common_ruin_ms"] = max(0, shared_end - shared_start)
	if(shared_start >= shared_end)
		landing_errors += "The four ruin stages did not overlap"
	for(var/obj/structure/overmap/planet/owner as anything in landing_records)
		check_landing(owner, shared_start, shared_end)
	if(measure_landing_unloads && ready_count == 4)
		// The fixture is the requester on the two approach paths. Finish its
		// courses and expire their synthetic grace before timing normal unloads.
		for(var/obj/structure/overmap/planet/owner as anything in landing_records)
			if(LAZYACCESS(owner.rd_courses, REF(src)))
				owner.rd_remove_course(src, arrived = TRUE)
				owner.rd_approach_release_at = world.time
				owner.cancel_despawn_timer()
		meter_all_plans = TRUE
		mc_windows = list()
		begin_measurement("teardown")
		var/before_unload = GLOB.total_runtimes
		for(var/obj/structure/overmap/planet/owner as anything in landing_records)
			var/list/record = landing_records[owner]
			var/start = rustg_time_milliseconds("bench_build")
			if(!owner.unload_level())
				landing_errors += "Could not unload [owner.type]"
			record["unload_ms"] = rustg_time_milliseconds("bench_build") - start
		summary["teardown_ms"] = end_measurement()
		summary["teardown_runtimes"] = GLOB.total_runtimes - before_unload
		summary["teardown_ticks"] = tick_samples
	summary["passed"] = !length(landing_errors)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()
#endif
