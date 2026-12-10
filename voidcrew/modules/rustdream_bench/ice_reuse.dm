#ifdef RUSTDREAM_BENCH
/// Build an ice planet, release it and build it again on the slot it vacated.
/// No players connect, so the busy-round screentip repair stays off and the ordinary signal path runs.
/datum/controller/subsystem/rustdream_bench/proc/run_ice_reuse()
	var/list/cycles = list()
	var/list/errors = list()
	var/list/summary = list("log_directory" = GLOB.log_directory, "cycles" = cycles, "errors" = errors,
		"subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()), "repair_active" = connected_active)
	summary["initial_runtimes"] = GLOB.total_runtimes
	if(rd_ruin_builder_enabled() && !wp264_cold_builder)
		summary["builder_warm_info"] = wp264_wait_builder_warm(list("ice"), zone_band)
	var/obj/structure/overmap/planet/ice = find_or_spawn_planet("ice")
	if(!ice)
		errors += "No ice contact"
	for(var/cycle in 1 to 3)
		if(!ice)
			break
		ice.zone_band = zone_band
		ice.preserve_level = FALSE
		rand_seed(base_seed + cycle)
		var/before = GLOB.total_runtimes
		var/failure = ice.load_level()
		ice.cancel_despawn_timer()
		var/list/row = list("cycle" = cycle, "error" = failure ? "[failure]" : null, "loaded" = !!ice.loaded,
			"native" = !!ice.rd_native_ground, "build_runtimes" = GLOB.total_runtimes - before)
		if(ice.footprint)
			row["rect"] = list(ice.footprint.z_value, ice.footprint.low_x, ice.footprint.low_y, ice.footprint.get_width(), ice.footprint.get_height())
		cycles += list(row)
		if(failure || !ice.loaded)
			errors += "Cycle [cycle] did not build"
			break
		ice.unload_level()
		var/wait_until = world.time + 120 SECONDS
		while((ice.unloading || ice.mapzone) && world.time < wait_until)
			sleep(world.tick_lag)
		row["released"] = !ice.loaded && !ice.unloading && !ice.mapzone
		if(!row["released"])
			errors += "Cycle [cycle] did not release"
			break
	summary["final_runtimes"] = GLOB.total_runtimes
	summary["ruin_builder"] = !!rd_ruin_builder_enabled()
	if(rd_ruin_builder_enabled() && rd_has("handover", 4))
		summary["builder_stats"] = RD_CALL("rd_ho_pool_stats")()
	summary["passed"] = !length(errors)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()
#endif
