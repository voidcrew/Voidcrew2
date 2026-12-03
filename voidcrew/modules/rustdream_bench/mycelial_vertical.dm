#ifdef RUSTDREAM_BENCH
/datum/controller/subsystem/lighting/OnConfigLoad()
	if(!rd_configured && fexists("data/rustdream_bench_job.json"))
		var/list/job = json_decode(file2text("data/rustdream_bench_job.json"))
		if(job?["mode"] == "mycelial_vertical")
			CONFIG_SET(number/rustdream_native_lighting, 1)
			CONFIG_SET(flag/rustdream_checked_unload, TRUE)
	return ..()

/// Observe the owner-generated footprint after both docks are ready, before any edits.
/datum/controller/subsystem/rustdream_bench/proc/run_mycelial_vertical()
	var/list/report = list("native_lighting" = SSlighting.rd_native, "checked_release" = CONFIG_GET(flag/rustdream_checked_unload), "seed" = base_seed, "level_vertical" = rd_has("level_vertical"), "subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()))
	try
		measure_mycelial_vertical(report)
	catch(var/exception/problem)
		report["error"] = "[problem.desc] ([problem.file]:[problem.line])"
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	sleep(2)
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/measure_mycelial_vertical(list/report)
	var/obj/structure/overmap/planet/contact = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/mycelial_abyss, 1, ZONE_RED, strict_band = TRUE)
	if(!contact || contact.loaded || length(GLOB.clients))
		throw EXCEPTION("Expected fresh red-band contact")
	contact.worldgen_seed = base_seed
	rustg_time_reset("vertical_build")
	var/problem = contact.load_level()
	report["dock_ms"] = rustg_time_milliseconds("vertical_build")
	if(problem || !contact.loaded || !contact.reserve_dock || !contact.reserve_dock_secondary)
		throw EXCEPTION("Both docks required: [problem]")
	var/datum/map_footprint/root = contact.footprint
	var/datum/map_zone/zone = contact.mapzone
	var/slot = root.slot_index
	var/list/layers = list()
	var/list/samples = list()
	var/list/bounds = list()
	report["layers"] = layers
	report["air_samples"] = samples
	var/list/image_classes = rd_local_image_classes()
	var/turf/probe
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		var/list/block_tiles = layer.get_block()
		var/list/row = list("z" = layer.z_value, "tiles" = length(block_tiles))
		row["certified_type_tiles"] = 0
		row["initialized"] = 0
		var/list/signals = list()
		var/list/vis_lengths = list()
		var/list/pillar_counts = list()
		row["shaft_signal_counts"] = signals
		row["shaft_vis_lengths"] = vis_lengths
		row["pillar_sources_per_shaft"] = pillar_counts
		layers += list(row)
		bounds += list(list(layer.low_x, layer.low_y, layer.high_x, layer.high_y, layer.z_value))
		var/sample_count = 0
		for(var/turf/tile as anything in block_tiles)
			if(image_classes[tile.type])
				row["certified_type_tiles"]++
			if(tile.flags_1 & INITIALIZED_1)
				row["initialized"]++
			for(var/obj/effect/abstract/z_holder/holder in tile)
				row["holders"]++
			if(!isopenspaceturf(tile))
				continue
			row["shafts"]++
			var/turf/below = GET_TURF_BELOW(tile)
			if(!below)
				continue
			if(!isopenspaceturf(below) && below._listen_lookup?[COMSIG_TURF_AREA_CHANGED])
				row["solid_below_area_listener"]++
			for(var/key in tile._listen_lookup)
				signals[key]++
			vis_lengths["[length(tile.vis_contents)]"]++
			var/source_count = 0
			for(var/turf/partner in range(1, below))
				var/datum/z_pillar/pillar = GLOB.pillars_by_z[tile.z][CEILING(partner.x, 20) / 20][CEILING(partner.y, 20) / 20]
				if(tile in pillar?.turf_sources?[partner])
					source_count++
			pillar_counts["[source_count]"]++
			if(below in tile.vis_contents)
				row["lower_visible"]++
			var/area/overmap_encounter/planetoid/region = below.loc
			if(istype(region) && region.projected_wash && (region.projected_wash in tile.vis_contents))
				row["lower_light"]++
			if(isopenturf(below) && sample_count < 5)
				var/datum/gas_mixture/a = tile.return_air()
				var/datum/gas_mixture/b = below.return_air()
				samples += list(list(tile.x, tile.y, tile.z, a.return_pressure(), b.return_pressure(), a.temperature, b.temperature))
				sample_count++
				if(!probe && !isopenspaceturf(below))
					probe = tile
		if(rd_has("level_vertical"))
			row["vertical"] = RD_CALL("rd_vertical_stats")(layer.z_value, layer.low_x, layer.low_y, layer.high_x - layer.low_x + 1, layer.high_y - layer.low_y + 1)
	if(probe && rd_has("level_vertical"))
		var/list/changes = list()
		report["replacement"] = changes
		var/shaft = probe.type
		changes += list(RD_CALL("rd_vertical_stats")(probe.z, probe.x, probe.y, 1, 1))
		for(var/path in list(/turf/open/misc/mycelial/canopy_loam, shaft))
			probe = probe.ChangeTurf(path)
			changes += list(RD_CALL("rd_vertical_stats")(probe.z, probe.x, probe.y, 1, 1))
	contact.cancel_despawn_timer()
	report["release"] = contact.unload_level()
	sleep(world.tick_lag)
	report["slot_returned"] = !zone.taken || !zone.slots[slot]
	var/list/remains = list()
	report["released_rectangles"] = remains
	for(var/list/rect as anything in bounds)
		var/list/row = list("z" = rect[5], "holders" = 0, "dirty" = 0)
		remains += list(row)
		for(var/turf/tile as anything in block(rect[1], rect[2], rect[5], rect[3], rect[4], rect[5]))
			if(tile.type != /turf/open/space/basic || tile.loc != GLOB.areas_by_type[world.area])
				row["dirty"]++
			for(var/obj/effect/abstract/z_holder/holder in tile)
				row["holders"]++
		if(rd_has("level_vertical"))
			row["vertical"] = RD_CALL("rd_vertical_stats")(rect[5], rect[1], rect[2], rect[3] - rect[1] + 1, rect[4] - rect[2] + 1)
#endif
