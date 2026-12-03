#ifdef RUSTDREAM_BENCH
/// Lighting chooses its backend during OnConfigLoad, well before benchmark Initialize.
/// The host runner writes this world's job file before launching the process.
/datum/controller/master/OnConfigLoad()
	SSrustdream_bench.load_job_config()
	if(SSrustdream_bench.mycelial_benchmark_mode())
		CONFIG_SET(number/rustdream_native_lighting, 1)
		CONFIG_SET(flag/rustdream_checked_unload, TRUE)
		CONFIG_SET(flag/rustdream_recipe_planets, SSrustdream_bench.mode in list("mycelial_appearance_native", "mycelial_timing_native"))
	return ..()

/// A footprint is saved as palette indices in x-fast, bottom-to-top order.
/// Palette entries contain ordinary DM values so VM handles never enter comparisons.
/datum/controller/subsystem/rustdream_bench
	var/list/mycelial_palette
	var/list/mycelial_palette_ids
	var/list/mycelial_init_by_z

/// json_encode uses six significant digits. Keep every f32 distinguishable,
/// including fractional layers. Integral fields inside this range encode exactly.
/proc/rd_bench_exact(list/items)
	var/list/result = items.Copy()
	for(var/i in 1 to length(items))
		var/value = items[i]
		if(islist(value))
			result[i] = rd_bench_exact(value)
		else if(isnum(value) && (value != round(value) || abs(value) > 999999))
			result[i] = list("number" = num2text(value, 20))
	return result

/proc/rd_bench_matrix(matrix/value)
	if(isnull(value))
		return null
	return list(value.a, value.b, value.c, value.d, value.e, value.f)

/proc/rd_bench_icon(value)
	if(isnull(value))
		return null
	if(isfile(value) && length("[value]"))
		return "[value]"
	if(isicon(value))
		return "icon-md5:[md5(fcopy_rsc(value))]"
	throw EXCEPTION("Unexpected appearance icon [value]")

/proc/rd_bench_overlay_rows(list/appearances)
	var/list/rows = list()
	for(var/mutable_appearance/look as anything in appearances)
		if(length(look.filters))
			throw EXCEPTION("Unserialized overlay filter on [look.icon_state]")
		rows += list(list(rd_bench_icon(look.icon), look.icon_state, look.dir, look.layer, look.plane,
			look.pixel_x, look.pixel_y, look.pixel_w, look.pixel_z, rd_bench_matrix(look.transform),
			look.color, look.alpha, look.appearance_flags, look.blend_mode, look.invisibility,
			look.luminosity, look.maptext, look.maptext_x, look.maptext_y, look.maptext_width,
			look.maptext_height, look.render_source, look.render_target, look.mouse_opacity,
			rd_bench_overlay_rows(look.overlays), rd_bench_overlay_rows(look.underlays)))
	return rows

/datum/controller/subsystem/rustdream_bench/proc/mycelial_row_id(turf/tile)
	var/list/row = list("[tile.type]", rd_bench_icon(tile.icon), tile.icon_state, tile.smoothing_junction,
		rd_bench_matrix(tile.transform), rd_bench_overlay_rows(tile.overlays), tile.layer, tile.plane,
		tile.pixel_x, tile.pixel_y, tile.smoothing_flags)
	row = rd_bench_exact(row)
	var/key = json_encode(row)
	var/id = mycelial_palette_ids[key]
	if(!id)
		mycelial_palette += list(row)
		id = length(mycelial_palette)
		mycelial_palette_ids[key] = id
	return id

/// Called immediately after the ordinary generator's ChangeTurf and baseturf assembly.
/datum/controller/subsystem/rustdream_bench/proc/mycelial_after_init(turf/tile)
	if(!mycelial_init_by_z)
		return
	var/key = "[tile.z]"
	var/list/layer = mycelial_init_by_z[key]
	if(!layer)
		layer = list("origin" = list(tile.x, tile.y, tile.z), "cells" = list())
		mycelial_init_by_z[key] = layer
	var/list/cells = layer["cells"]
	var/list/origin = layer["origin"]
	if(tile.x != origin[1] + length(cells) % 123 || tile.y != origin[2] + round(length(cells) / 123))
		throw EXCEPTION("Unexpected Mycelial placement order at [tile.x],[tile.y],[tile.z]")
	cells += mycelial_row_id(tile)

/datum/controller/subsystem/rustdream_bench/proc/mycelial_snapshot(datum/map_footprint/root, stage)
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		var/list/cells = list()
		var/list/origin = list(layer.low_x, layer.low_y, layer.z_value)
		if(stage == "initialized")
			var/list/first = mycelial_init_by_z["[layer.z_value]"]
			if(!first || json_encode(first["origin"]) != json_encode(origin))
				throw EXCEPTION("Missing initialized coordinate grid at [json_encode(origin)]")
			cells = first["cells"]
		else
			for(var/y in layer.low_y to layer.high_y)
				for(var/x in layer.low_x to layer.high_x)
					var/turf/tile = locate(x, y, layer.z_value)
					if(tile.smoothing_flags & SMOOTH_QUEUED)
						throw EXCEPTION("Queued tile in [stage] at [x],[y],[tile.z]")
					cells += mycelial_row_id(tile)
				CHECK_TICK
		if(length(cells) != 15129 || layer.get_width() != 123 || layer.get_height() != 123)
			throw EXCEPTION("Incomplete footprint [layer.stack_index] during [stage]")
		var/list/document = list("stage" = stage, "depth" = layer.stack_index, "origin" = origin,
			"width" = 123, "height" = 123, "cells" = cells)
		rustg_file_write(json_encode(document), "[out_dir]/[stage]-[layer.stack_index].json")
	rustg_file_write(json_encode(mycelial_palette), "[out_dir]/appearance-palette.json")

/datum/controller/subsystem/rustdream_bench/proc/mycelial_settle(datum/map_footprint/root)
	// Mining can schedule AfterChange one decisecond later. Observe the normal queue.
	sleep(2)
	var/deadline = world.time + 90 SECONDS
	while(world.time < deadline)
		var/pending = FALSE
		for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
			for(var/turf/tile as anything in layer.get_block())
				if(tile.smoothing_flags & SMOOTH_QUEUED)
					pending = TRUE
					break
			if(pending)
				break
		if(!pending)
			return
		sleep(3)
	throw EXCEPTION("Footprint smoothing queue did not drain")

/datum/controller/subsystem/rustdream_bench/proc/mycelial_edits(datum/map_footprint/root)
	var/list/edits = list()
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		var/walls = layer.stack_index == 1 ? 0 : 10
		var/floors = layer.stack_index == 1 ? 4 : 3
		for(var/i in 0 to 15128)
			if(!walls && !floors)
				break
			// 379 is coprime with 123 squared. Visit every cell once, scattered.
			var/idx = (1042 + 379 * i) % 15129
			var/lx = idx % 123
			var/ly = round(idx / 123)
			var/turf/tile = locate(layer.low_x + lx, layer.low_y + ly, layer.z_value)
			var/old_path = tile.type
			var/action
			if(walls && (old_path == /turf/closed/mineral/mycelial/terrace || old_path == /turf/closed/mineral/mycelial/abyss))
				action = "mine"
			else if(floors && istype(tile, /turf/open/misc/mycelial) && !istype(tile, /turf/open/misc/mycelial/root_bridge))
				action = "replace"
			else
				continue
			// Require a matching neighbour so the edit exercises adjacent smoothing.
			var/neighbor_present = FALSE
			for(var/dir in GLOB.cardinals)
				var/turf/neighbor = get_step(tile, dir)
				if(neighbor?.type == old_path)
					neighbor_present = TRUE
					break
			if(!neighbor_present)
				continue
			if(mycelial_edit_orders)
				var/list/old_order = list()
				for(var/turf/neighbor as anything in tile.atmos_adjacent_turfs)
					old_order += rd_mycelial_air_direction(tile, neighbor)
				mycelial_edit_orders += list(list(layer.stack_index, lx, ly, old_order))
			if(action == "mine")
				var/turf/closed/mineral/wall = tile
				wall.gets_drilled()
				walls--
			else
				tile.ChangeTurf(/turf/open/floor/plating)
				floors--
			var/turf/after = locate(layer.low_x + lx, layer.low_y + ly, layer.z_value)
			if(after.type == old_path)
				throw EXCEPTION("Edit [action] did not replace [old_path] at [lx],[ly]")
			edits += list(list(layer.stack_index, lx, ly, action, "[old_path]", "[after.type]"))
		if(walls || floors)
			throw EXCEPTION("Missing edits on depth [layer.stack_index]")
	return edits

/datum/controller/subsystem/rustdream_bench/proc/run_mycelial_appearance()
	var/list/report = list("mode" = mode, "seed" = 1042, "native_lighting" = SSlighting.rd_native,
		"log_directory" = GLOB.log_directory, "subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()),
		"boot_runtimes" = GLOB.total_runtimes)
	var/list/classes = list()
	var/list/declarations = rd_class_declarations()
	for(var/turf/path as anything in declarations)
		if(!ispath(path, /turf/open/misc/mycelial) && !ispath(path, /turf/closed/mineral/mycelial))
			continue
		var/datum/rd_certified_class/declaration = declarations[path]
		var/list/look = declaration.smoothed_appearance(path)
		classes["[path]"] = list("certified" = !!SSrd_planet_tiles.certified_classes[path],
			"evidence" = declaration.evidence, "icon" = rd_bench_icon(look?["icon"]),
			"transform" = rd_bench_matrix(look?["transform"]), "no_rock_mask" = look?["no_rock_mask"])
	report["classes"] = classes
	try
		mycelial_appearance_lifecycle(report)
	catch(var/exception/problem)
		report["error"] = "[problem.desc] ([problem.file]:[problem.line])"
	report["total_runtimes"] = GLOB.total_runtimes
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	sleep(2)
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/mycelial_appearance_lifecycle(list/report)
	if(length(GLOB.clients) || !SSlighting.rd_native || !CONFIG_GET(flag/rustdream_checked_unload) || !rd_has("level_cleanup") || !rd_can_commit_planet())
		throw EXCEPTION("Headless Mycelial benchmark needs native lighting, tile registration and checked unload")
	var/proof = mode == "mycelial_appearance_dm" || mode == "mycelial_appearance_native"
	if(proof)
		mycelial_palette = list()
		mycelial_palette_ids = list()
		if(mode == "mycelial_appearance_dm")
			mycelial_init_by_z = list()
	var/obj/structure/overmap/planet/contact = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/mycelial_abyss, 1, ZONE_RED, strict_band = TRUE)
	if(!contact || contact.loaded)
		throw EXCEPTION("Expected a fresh Mycelial Abyss contact")
	contact.worldgen_seed = 1042
	rand_seed(1042)
	sleep(world.tick_lag)
	begin_measurement("build")
	var/error = contact.load_level()
	report["dock_ms"] = rustg_time_milliseconds("bench_build")
	sleep(world.tick_lag)
	end_measurement()
	report["build_ticks"] = summarize_ticks(tick_samples)
	report["ready_runtimes"] = GLOB.total_runtimes
	var/datum/map_footprint/root = contact.footprint
	if(error || !contact.loaded || !root?.contains_turf(contact.reserve_dock?.loc) || !root.contains_turf(contact.reserve_dock_secondary?.loc))
		throw EXCEPTION("Mycelial build failed to reach both docks ([error])")
	contact.cancel_despawn_timer()
	report["docks"] = list(list(contact.reserve_dock.x, contact.reserve_dock.y, contact.reserve_dock.z),
		list(contact.reserve_dock_secondary.x, contact.reserve_dock_secondary.y, contact.reserve_dock_secondary.z))
	var/list/bounds = list()
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		bounds += list(list(layer.low_x, layer.low_y, layer.high_x, layer.high_y, layer.z_value))
	report["bounds"] = bounds
	if(length(bounds) != 3)
		throw EXCEPTION("Expected three footprints")
	if(proof)
		if(mycelial_init_by_z)
			mycelial_snapshot(root, "initialized")
			mycelial_init_by_z = null
		mycelial_settle(root)
		mycelial_snapshot(root, "settled")
		report["edits"] = mycelial_edits(root)
		mycelial_settle(root)
		mycelial_snapshot(root, "edited")
		mycelial_palette = null
		mycelial_palette_ids = null
	var/datum/map_zone/zone = contact.mapzone
	var/slot = root.slot_index
	var/key = contact.planet_key
	sleep(world.tick_lag)
	begin_measurement("release")
	report["unload_return"] = contact.unload_level()
	report["unload_ms"] = rustg_time_milliseconds("bench_build")
	sleep(world.tick_lag)
	end_measurement()
	report["release_ticks"] = summarize_ticks(tick_samples)
	report["slot_returned"] = !zone.taken || !zone.slots[slot]
	report["tracker_removed"] = !SSplanet_mobs.tracked_planets[key]
	var/dirty = 0
	var/holders = 0
	var/scanned = 0
	for(var/list/rect as anything in bounds)
		for(var/turf/tile as anything in block(rect[1], rect[2], rect[5], rect[3], rect[4], rect[5]))
			scanned++
			if(tile.type != /turf/open/space/basic || tile.loc != GLOB.areas_by_type[world.area])
				dirty++
			for(var/obj/effect/abstract/z_holder/holder in tile)
				holders++
		CHECK_TICK
	report["post_release"] = list("scanned" = scanned, "dirty" = dirty, "holders" = holders)
	if(!report["unload_return"] || !report["slot_returned"] || !report["tracker_removed"] || contact.loaded || contact.footprint || contact.mapzone || dirty || holders || scanned != 45387)
		throw EXCEPTION("Checked unload failed footprint inspection")
#endif
