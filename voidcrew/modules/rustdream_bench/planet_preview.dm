#ifdef RUSTDREAM_BENCH
/datum/controller/subsystem/rustdream_bench
	var/obj/structure/overmap/planet/preview_contact
	var/list/preview_grids

/// X advances east, then Y north. Index zero is the first path in the JSON palette.
/proc/rd_preview_grid(datum/map_footprint/site, read_area = FALSE)
	var/list/palette = list()
	var/list/by_path = list()
	var/list/runs = list()
	var/previous
	var/count = 0
	for(var/y in site.low_y to site.high_y)
		for(var/x in site.low_x to site.high_x)
			var/turf/tile = locate(x, y, site.z_value)
			var/area/region = tile.loc
			var/path = read_area ? region.type : tile.type
			if(path == previous)
				count++
				continue
			if(count)
				runs += list(list(count, by_path[previous] - 1))
			if(!by_path[path])
				palette += "[path]"
				by_path[path] = length(palette)
			previous = path
			count = 1
	if(count)
		runs += list(list(count, by_path[previous] - 1))
	return list("palette" = palette, "runs" = runs)

/datum/controller/subsystem/rustdream_bench/proc/preview_capture(key)
	var/obj/structure/overmap/planet/contact = find_or_spawn_planet(key)
	if(!contact)
		return "Missing contact [key]"
	contact.zone_band = zone_band
	contact.preserve_level = TRUE
	contact.cancel_despawn_timer()
	rand_seed(base_seed)
	var/datum/rd_planet_plan/plan = contact.rd_prepare_plan(base_seed)
	if(!plan || plan.seed != base_seed || plan.stack_levels != 1)
		return "Expected a single-level native worker with seed [base_seed] for [key]"
	var/list/receipt = list("stamps" = list(), "reader_yields_ms" = list())
	landing_records[contact] = receipt
	preview_grids = list()
	preview_contact = contact
	var/error = contact.load_level()
	preview_contact = null
	var/datum/map_footprint/site = contact.footprint
	if(error || !site || !contact.loaded || !contact.rd_built || !contact.reserve_dock || !contact.reserve_dock_secondary)
		return "Native [key] landing failed ([error])"
	var/deadline = world.time + 2 MINUTES
	while(contact.rd_build?.pending_ruins && contact.rd_stamped_ruins < contact.rd_planned_ruins && world.time < deadline)
		sleep(world.tick_lag)
	var/list/stamps = receipt["stamps"]
	if(length(stamps) != contact.rd_planned_ruins || !preview_grids["before_ruins"] || !preview_grids["before_population"])
		return "Incomplete [key] capture ([length(stamps)]/[contact.rd_planned_ruins] ruins)"
	preview_grids["final"] = rd_preview_grid(site)
	preview_grids["areas"] = rd_preview_grid(site, read_area = TRUE)
	var/list/ruins = list()
	for(var/list/stamp as anything in stamps)
		var/list/b = stamp["bounds"]
		ruins += list(list("type" = stamp["template"], "x" = b[MAP_MINX] - site.low_x, "y" = b[MAP_MINY] - site.low_y,
			"width" = b[MAP_MAXX] - b[MAP_MINX] + 1, "height" = b[MAP_MAXY] - b[MAP_MINY] + 1))
	var/list/docks = list()
	for(var/obj/docking_port/stationary/port in list(contact.reserve_dock, contact.reserve_dock_secondary))
		docks += list(list("name" = port == contact.reserve_dock ? "primary" : "secondary", "x" = port.x - site.low_x,
			"y" = port.y - site.low_y, "width" = port.width, "height" = port.height))
	var/list/truth = list("planet" = key, "seed" = base_seed, "band" = zone_band - ZONE_GREEN, "width" = site.get_width(),
		"height" = site.get_height(), "origin" = list(site.low_x, site.low_y, site.z_value), "depth" = 1,
		"grids" = preview_grids, "ruins" = ruins, "docks" = docks, "native_ground" = contact.rd_native_ground)
	rustg_file_write(json_encode(truth), "[out_dir]/truth-[key].json")
	landing_records -= contact
	preview_grids = null
	return null

/datum/controller/subsystem/rustdream_bench/proc/run_planet_preview()
	var/list/errors = list()
	var/list/report = list("mode" = mode, "errors" = errors, "log_directory" = GLOB.log_directory,
		"subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()))
	try
		report["exported"] = rd_write_planet_preview("[out_dir]/planet-settings.json")
	catch(var/exception/export_error)
		errors += "Export failed: [export_error]"
	if(!length(errors))
		landing_records = list()
		for(var/key in planets)
			// Preserve normal runtime handling during nested ruin initializers.
			var/problem = preview_capture(key)
			if(problem || !rustg_file_exists("[out_dir]/truth-[key].json"))
				errors += problem || "Capture did not complete for [key]"
				break
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	sleep(2)
	shutdown()
#endif
