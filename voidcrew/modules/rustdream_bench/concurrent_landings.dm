#ifdef RUSTDREAM_BENCH
/// One live round. Timings use a single monotonic clock shared by all four contacts.
/datum/controller/subsystem/rustdream_bench
	var/list/landing_records
	var/list/landing_errors
	var/landings_pending = 0

/datum/controller/subsystem/rustdream_bench/proc/landing_ruins_begin(obj/structure/overmap/planet/owner)
	var/list/record = landing_records?[owner]
	if(record)
		record["start_ms"] = rustg_time_milliseconds("rd_landings")
		record["planned"] = owner.rd_build?.info?["ruins"]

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
			"reserved_at_stamp" = !!((low.turf_flags & NO_RUINS) && (high.turf_flags & NO_RUINS))))

/datum/controller/subsystem/rustdream_bench/proc/build_concurrent_landing(obj/structure/overmap/planet/owner)
	var/error = owner.load_level()
	if(error || !owner.rd_built)
		landing_errors += "[owner.type] build failed ([error])"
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
		stamp["reserved_at_dock"] = !!((low.turf_flags & NO_RUINS) && (high.turf_flags & NO_RUINS))
	for(var/obj/structure/overmap/planet/other as anything in landing_records)
		var/datum/map_footprint/neighbor = other.footprint
		if(other != owner && neighbor?.z_value == site.z_value && neighbor.low_x <= site.high_x && site.low_x <= neighbor.high_x && neighbor.low_y <= site.high_y && site.low_y <= neighbor.high_y)
			landing_errors += "[owner.type] overlaps [other.type]"

/datum/controller/subsystem/rustdream_bench/proc/run_concurrent_landings()
	landing_errors = list()
	landing_records = list()
	var/list/summary = list("planets" = list(), "errors" = landing_errors, "log_directory" = GLOB.log_directory)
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
		var/list/record = list("planet" = key, "seed" = plan?.seed, "reader_yields_ms" = list(), "stamps" = list())
		landing_records[owner] = record
		summary["planets"] += list(record)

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
	var/runtimes_before = GLOB.total_runtimes
	rustg_time_reset("rd_landings")
	landings_pending = length(landing_records)
	for(var/obj/structure/overmap/planet/owner as anything in landing_records)
		INVOKE_ASYNC(src, PROC_REF(build_concurrent_landing), owner)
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
	summary["build_runtimes"] = GLOB.total_runtimes - runtimes_before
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
	summary["passed"] = !length(landing_errors)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()
#endif
