/// General terrain-table install route for /datum/worldgen_v2 generators.
/// A generator sets `uses_terrain_table = TRUE`, calls `place_turf()` (or
/// `set_planned_turf()`) during `realize_stack()`, and calls
/// `commit_planned_terrain()` before spawning post-install objects. On the
/// native route the engine installs all levels in bands through the same commit
/// pipeline recipe planets use; otherwise the base helpers fall back to direct
/// ChangeTurf placement with identical behavior.

/datum/worldgen_v2
	/// Optional RUSTDREAM_DISABLE / rustdream_disable switch name that forces the DM route.
	var/rd_table_switch
	/// Active table plan while realizing through the native terrain-table route.
	var/datum/rd_planet_plan/authored/table/rd_table_plan
	/// Z-value -> 1-based depth (1 = surface, N = bottom) during table recording.
	var/list/rd_depth_by_z
	/// 1-based depth -> z-value during realization.
	var/list/rd_z_by_depth
	/// Recorded flat turf lists [depth] -> list(size * size) of turf type paths.
	var/list/rd_table_turfs
	/// Recorded distinct turf types per depth [depth] -> assoc list(path = TRUE).
	var/list/rd_table_seen
	/// Recorded flat area override lists [depth] -> list(size * size) (lazy per depth).
	var/list/rd_table_areas
	/// Recorded optional no_ruin masks [depth] -> list(size * size) (lazy per depth).
	var/list/rd_table_no_ruin
	var/rd_table_ox = 1
	var/rd_table_oy = 1
	var/rd_table_levels = 0
	var/rd_table_zone_band = ZONE_GREEN
	/// Lazily created extra areas on the DM fallback path: "[z]|[area_path]" -> /area.
	var/list/rd_fallback_areas
	var/rd_table_committed = FALSE

/datum/worldgen_v2/proc/rd_begin_table_recording(datum/rd_planet_plan/authored/table/plan, datum/map_footprint/primary_fp, list/datum/space_level/levels, zone_band)
	rd_table_plan = plan
	rd_table_ox = primary_fp.low_x
	rd_table_oy = primary_fp.low_y
	rd_table_levels = length(levels)
	rd_table_zone_band = zone_band
	rd_table_committed = FALSE
	rd_depth_by_z = list()
	rd_z_by_depth = new /list(rd_table_levels)
	rd_table_turfs = new /list(rd_table_levels)
	rd_table_seen = new /list(rd_table_levels)
	rd_table_areas = new /list(rd_table_levels)
	rd_table_no_ruin = new /list(rd_table_levels)
	var/total = plan_size * plan_size
	for(var/depth in 1 to rd_table_levels)
		var/datum/space_level/level = levels[depth]
		var/z_val = level.z_value
		LISTASSERTLEN(rd_depth_by_z, z_val, 0)
		rd_depth_by_z[z_val] = depth
		rd_z_by_depth[depth] = z_val
		rd_table_turfs[depth] = new /list(total)
		rd_table_seen[depth] = list()

/datum/worldgen_v2/proc/rd_clear_table_buffers()
	rd_table_turfs = null
	rd_table_seen = null
	rd_table_areas = null
	rd_table_no_ruin = null

/datum/worldgen_v2/proc/rd_get_or_create_fallback_area(z_level, area_path)
	var/key = "[z_level]|[area_path]"
	var/area/overmap_encounter/planetoid/existing = LAZYACCESS(rd_fallback_areas, key)
	if(existing)
		return existing
	var/area/overmap_encounter/planetoid/created = new area_path(null, GET_Z_PLANE_OFFSET(z_level))
	created.zone_band = rd_table_zone_band
	LAZYSET(rd_fallback_areas, key, created)
	if(rd_table_committed)
		created.reg_in_areas_in_z()
	return created

/// Place one terrain turf (and optional area override / NO_RUINS flag).
/// Records into the pending terrain table when on the native route, or performs
/// immediate ChangeTurf + assemble_baseturfs + change_area on the DM fallback
/// path (and for any post-commit edits).
/datum/worldgen_v2/proc/place_turf(turf/target, turf_path, area_path = null, no_ruin = FALSE)
	if(rd_table_plan && !rd_table_committed)
		var/depth = target.z <= length(rd_depth_by_z) ? rd_depth_by_z[target.z] : 0
		if(depth)
			var/lx = target.x - rd_table_ox + 1
			var/ly = target.y - rd_table_oy + 1
			if(lx >= 1 && lx <= plan_size && ly >= 1 && ly <= plan_size)
				var/idx = (ly - 1) * plan_size + lx
				var/list/turf_grid = rd_table_turfs[depth]
				turf_grid[idx] = turf_path
				var/list/seen = rd_table_seen[depth]
				if(!seen[turf_path])
					seen[turf_path] = TRUE
				if(area_path)
					var/list/area_grid = rd_table_areas[depth]
					if(!area_grid)
						area_grid = new /list(plan_size * plan_size)
						rd_table_areas[depth] = area_grid
					area_grid[idx] = area_path
				if(no_ruin)
					var/list/mask = rd_table_no_ruin[depth]
					if(!mask)
						mask = new /list(plan_size * plan_size)
						rd_table_no_ruin[depth] = mask
					mask[idx] = 1
				return target
	var/turf/placed = target
	if(placed.type != turf_path)
		placed = placed.ChangeTurf(turf_path, flags = CHANGETURF_IGNORE_AIR)
		placed.assemble_baseturfs(initial(placed.baseturfs) || placed.type)
	if(area_path)
		var/area/overmap_encounter/planetoid/extra = rd_get_or_create_fallback_area(placed.z, area_path)
		if(extra && placed.loc != extra)
			placed.change_area(placed.loc, extra)
	if(no_ruin)
		placed.turf_flags |= NO_RUINS
	return placed

/// Coordinate-addressed equivalent of place_turf() (1-based depth 1=surface..N=bottom,
/// 1-based local lx, ly). Skips locate() during native table recording.
/datum/worldgen_v2/proc/set_planned_turf(depth, lx, ly, turf_path, area_path = null, no_ruin = FALSE)
	if(rd_table_plan && !rd_table_committed)
		var/idx = (ly - 1) * plan_size + lx
		var/list/turf_grid = rd_table_turfs[depth]
		turf_grid[idx] = turf_path
		var/list/seen = rd_table_seen[depth]
		if(!seen[turf_path])
			seen[turf_path] = TRUE
		if(area_path)
			var/list/area_grid = rd_table_areas[depth]
			if(!area_grid)
				area_grid = new /list(plan_size * plan_size)
				rd_table_areas[depth] = area_grid
			area_grid[idx] = area_path
		if(no_ruin)
			var/list/mask = rd_table_no_ruin[depth]
			if(!mask)
				mask = new /list(plan_size * plan_size)
				rd_table_no_ruin[depth] = mask
			mask[idx] = 1
		return null
	if(depth <= length(rd_z_by_depth) && rd_z_by_depth[depth])
		return place_turf(locate(rd_table_ox + lx - 1, rd_table_oy + ly - 1, rd_z_by_depth[depth]), turf_path, area_path, no_ruin)
	return null

/// Install all recorded terrain tables through the engine (native route) or
/// finalize lazily created extra areas (DM fallback route). Call before placing
/// post-install movables (seals, ladders, overlays).
/datum/worldgen_v2/proc/commit_planned_terrain()
	if(!rd_table_plan)
		for(var/key in rd_fallback_areas)
			var/area/extra = rd_fallback_areas[key]
			if(!QDELETED(extra))
				extra.reg_in_areas_in_z()
		rd_fallback_areas = null
		rd_table_committed = TRUE
		return TRUE
	if(rd_table_committed)
		return TRUE
	return rd_table_plan.install_recorded_tables(src)

/datum/rd_planet_plan/authored/table
	var/table_planned = FALSE
	var/list/table_layers
	var/list/table_layer_areas
	var/list/table_named_areas
	var/obj/structure/overmap/planet/table_contact
	var/table_zone_band = ZONE_GREEN

/datum/rd_planet_plan/authored/table/Destroy()
	if(generator)
		generator.rd_table_plan = null
		generator.rd_clear_table_buffers()
	table_layers = null
	table_layer_areas = null
	table_named_areas = null
	table_contact = null
	return ..()

/datum/rd_planet_plan/authored/table/await_worker()
	while(preparing_recipe && !QDELETED(src))
		sleep(world.tick_lag)
	return !QDELETED(src) && table_planned && !QDELETED(generator)

/obj/structure/overmap/planet/proc/rd_prepare_table(datum/planet/multiz/template, generator_type, seed_override)
	var/size = initial(template.whole_level) ? initial(template.planet_size) : min(initial(template.planet_size), MAP_SLOT_SIDE)
	if(size == PLANET_LARGE_SIZE)
		var/table_levels = initial(template.planet_levels)
		var/lease_refusal = SSovermap.large_planet_lease_refusal_reason(table_levels)
		if(!SSmapping.rd_original_maxx || !rd_can_commit_planet() || !rd_has("level_cleanup") || lease_refusal)
			rd_plan_route_reason = !SSmapping.rd_original_maxx ? "large planets not enabled" : lease_refusal ? lease_refusal : "native level commit or cleanup unavailable"
			rd_route_decline("large planet [type] has no terrain table plan: [rd_plan_route_reason]")
			return
	var/band = clamp(get_effective_zone_band() - ZONE_GREEN, 0, 2)
	if(istype(rd_prewarm, /datum/rd_planet_plan/authored/table) && rd_prewarm.recipe == template && rd_prewarm.size == size && rd_prewarm.band == band && (isnull(seed_override) || rd_prewarm.seed == seed_override))
		return rd_prewarm
	rd_drop_prewarm()
	var/datum/rd_planet_plan/authored/table/plan = new
	plan.owner_planet = src
	plan.recipe = template
	plan.stack_levels = initial(template.planet_levels)
	plan.size = size
	plan.band = band
	plan.seed = isnull(seed_override) ? rand(1, 999999) : seed_override
	plan.use_level_commit = TRUE
	plan.preparing_recipe = TRUE
#ifdef RUSTDREAM_BENCH
	plan.bench_label = "[type]:[plan.seed]:[REF(src)]"
#endif
	rd_prewarm = plan
	rd_set_prewarm_expiry(TRUE)
	INVOKE_ASYNC(src, PROC_REF(rd_plan_table), plan, generator_type)
	return plan

/// Run the generator's pure-DM plan() under its own worldgen budget before
/// z-levels are claimed (same approach prewarm lifecycle as JSON recipes).
/// Pure planning does not hold the serial worldgen_claim so multiple planets
/// approaching at once can plan off-thread concurrently.
/obj/structure/overmap/planet/proc/rd_plan_table(datum/rd_planet_plan/authored/table/plan, generator_type)
	if(QDELETED(plan))
		return
	if(SSmapping.max_plane_offset < plan.stack_levels - 1)
		var/claimed = SSovermap.worldgen_claim(src, "planet gas visuals ([name])")
		var/ticket = SSovermap.worldgen_active_ticket
		if(claimed && !QDELETED(plan))
			SSovermap.worldgen_recipe_budget = plan
			plan.recipe_ticket = ticket
			if(SSmapping.max_plane_offset < plan.stack_levels - 1)
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_begin("table_gas_visuals")
#endif
				SSmapping.ensure_gas_plane_overlays(plan.stack_levels - 1, plan)
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("table_gas_visuals")
#endif
		plan.recipe_ticket = null
		if(claimed && SSovermap.worldgen_active_ticket == ticket)
			SSovermap.worldgen_release(src)
	if(!QDELETED(plan))
		var/datum/worldgen_v2/generator = new generator_type
#ifdef RUSTDREAM_BENCH
		var/start = rustg_time_milliseconds("bench_build")
		SSrustdream_bench?.wp244_phase_begin("table_plan")
#endif
		var/ok = generator.plan(plan.seed, plan.size, plan)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("table_plan")
		plan.plan_ms = rustg_time_milliseconds("bench_build") - start
#endif
		if(ok && !QDELETED(plan))
			plan.generator = generator
			plan.table_planned = TRUE
		else
			qdel(generator)
			if(!ok)
				log_mapping("Terrain table plan for [name]: [generator_type] plan() returned false")
	if(!QDELETED(plan))
		plan.preparing_recipe = FALSE

/datum/rd_planet_plan/authored/table/realize(obj/structure/overmap/planet/contact, area/overmap_encounter/planetoid/surface_area, zone_band)
	site = contact.footprint
	surface = surface_area
	if(site.get_width() != size || site.get_height() != size)
		return decline_build("Terrain table dimensions differ from the claimed slot")
	var/list/layers = site.get_stack_footprints()
	uninstalled_stack_layers = layers.Copy()
	generator.rd_baked_depths = new /list(stack_levels)

	var/datum/planet/multiz/template_datum = new recipe
	var/list/layer_areas = new /list(stack_levels)
	for(var/depth in 1 to stack_levels)
		var/datum/map_footprint/layer = layers[depth]
		var/datum/planet_layer/layer_type = template_datum.layer_for_depth(depth)
		var/area_type = initial(layer_type.area_type)
		var/plane_offset = GET_Z_PLANE_OFFSET(layer.z_value)
		var/area/overmap_encounter/planetoid/ground = depth == 1 ? surface : new area_type(null, plane_offset)
		ground.zone_band = zone_band
		layer_areas[depth] = ground
	qdel(template_datum)

	table_layers = layers
	table_layer_areas = layer_areas
	table_named_areas = list()
	table_contact = contact
	table_zone_band = zone_band

	generator.rd_begin_table_recording(src, site, site.zone.z_levels, zone_band)
	var/success = generator.realize_stack(site, site.zone.z_levels, layer_areas, zone_band, TRUE)
	if(success && !generator.rd_table_committed)
		success = generator.commit_planned_terrain()
	generator.rd_table_plan = null
	generator.rd_clear_table_buffers()
	for(var/area/region as anything in table_named_areas)
		if(!QDELETED(region) && !length(region.contents) && !region.has_contained_turfs())
			qdel(region)
	if(!success && !length(committed_areas))
		for(var/depth in 2 to stack_levels)
			var/area/region = layer_areas[depth]
			var/datum/map_footprint/layer = layers[depth]
			if(!QDELETED(region) && !RD_CALL("rd_area_turf_count")(region, layer.z_value))
				qdel(region)
	return success

/datum/rd_planet_plan/authored/table/proc/install_recorded_tables(datum/worldgen_v2/gen)
#ifdef RUSTDREAM_BENCH
	var/export_start = rustg_time_milliseconds("bench_build")
	SSrustdream_bench?.wp244_phase_begin("table_export_submit")
#endif
	var/datum/planet/multiz/template_datum = new recipe
	var/list/all_types = list()
	for(var/depth in 1 to stack_levels)
		for(var/turf_path in gen.rd_table_seen[depth])
			all_types |= turf_path

	// Roll ore off-thread when every random mineral wall in the tables declares a
	// turf-independent planet_ore_recipe. Otherwise omit worker ore so random
	// mineral walls initialize eagerly in DM.
	var/list/ore_types = all_types.Copy()
	var/list/ore = rd_planet_ore(ore_types)
	var/list/special_ore_types = list()
	if(islist(ore) && length(ore["walls"]))
		for(var/extra_path in ore_types)
			if(!(extra_path in all_types))
				special_ore_types |= extra_path
	else
		ore = null

	var/list/ore_walls = ore ? ore["walls"] : null
	var/list/level_reqs = new /list(stack_levels)
	var/list/reviewed = rd_can_commit_planet() ? rd_reviewed_turfs() : null
	var/can_discover = SSrd_planet_tiles?.ready && rd_has("proc_owner") && rd_has("level_certify")
	for(var/depth in 1 to stack_levels)
		var/datum/planet_layer/layer_type = template_datum.layer_for_depth(depth)
		var/gas = initial(layer_type.atmosphere)
		var/list/depth_types = list()
		var/has_ore_wall = FALSE
		for(var/turf_path in gen.rd_table_seen[depth])
			depth_types |= turf_path
			if(ore_walls?[turf_path])
				has_ore_wall = TRUE
		if(has_ore_wall)
			for(var/special_path in special_ore_types)
				depth_types |= special_path
		var/list/classes = list()
		for(var/turf_path in depth_types)
			var/list/spec = rd_tile_class_spec(turf_path, gas)
			if(can_discover)
				SSrd_planet_tiles.discover_image_class(turf_path, spec)
			if(reviewed && (turf_path in reviewed))
				rd_register_image_context(turf_path, spec)
			classes[turf_path] = spec
		var/area/default_area = table_layer_areas[depth]
		var/list/level_req = list(
			"turfs" = gen.rd_table_turfs[depth],
			"classes" = classes,
			"default_area" = default_area.type,
		)
		if(gen.rd_table_areas[depth])
			level_req["areas"] = gen.rd_table_areas[depth]
		if(gen.rd_table_no_ruin[depth])
			level_req["no_ruin"] = gen.rd_table_no_ruin[depth]
		level_reqs[depth] = level_req
	qdel(template_datum)

	var/list/request = list(
		"width" = size,
		"height" = size,
		"band" = band,
		"seed" = clamp(round(abs(seed)), 1, 16777215),
		"deadline" = null,
		"levels" = level_reqs,
		"ore" = ore,
	)
	// The bridge copies all three grids before returning the worker handle.
	// Keep this indivisible transfer off the last prediction slice.
	if(size > PLANET_FULL_SIZE && length(GLOB.clients) && !yield_budget(next_tick = TRUE))
		return decline_build("Terrain table submission cancelled")
	var/result = RD_CALL("rd_planet_table_submit")(request)
	gen.rd_clear_table_buffers()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("table_export_submit")
	export_ms = rustg_time_milliseconds("bench_build") - export_start
#endif
	if(!isnum(result) || result <= 0)
		return decline_build("Terrain table submission refused: [result || "no job handle"]")
	job = result
	worker_attempts++

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("table_worker_wait")
#endif
	var/status = rd_job_wait(job)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("table_worker_wait")
#endif
	if(status != RD_JOB_DONE)
		var/reason = RD_CALL("rd_job_error")(job)
		return decline_build("Terrain table worker failed (status [status]): [reason]")

	info = RD_CALL("rd_planet_info")(job)
	if(!islist(info) || info["width"] != size || info["height"] != size || info["levels"] != stack_levels || info["tiles"] != size * size * stack_levels)
		return decline_build("Terrain table worker returned inconsistent dimensions")
	worker_rolled_ore = !!info["worker_ore"]

	var/list/layers = table_layers
	var/list/layer_areas = table_layer_areas
	var/list/receipts = new /list(stack_levels)
	var/list/created = list()
	for(var/depth in 1 to stack_levels)
		var/datum/map_footprint/layer = layers[depth]
		created[layer_areas[depth]] = layer.z_value
	use_terrain_light_cursor = FALSE
	GLOB.rd_initializing_planets |= src
#ifdef RUSTDREAM_BENCH
	stack_commit_ms = new /list(stack_levels)
	stack_eager_counts = new /list(stack_levels)
	stack_eager_wall_ms = new /list(stack_levels)
	eager_types = new /list(stack_levels)
	var/list/image_counts = new /list(stack_levels)
#endif
	var/list/parked = list()
	var/turf/holding = rd_pick_nonphysical_holding_turf(site.z_value, site.low_x, site.low_y, site.high_x, site.high_y, site.get_stack_z_values())
	var/installed = install_table_depths(layers, layer_areas, receipts, table_named_areas, created, parked, holding, table_zone_band)
	rd_restore_nonphysical_occupants(parked, holding)
	if(!installed)
		for(var/area/region as anything in created)
			var/z = created[region]
			if(!RD_CALL("rd_area_turf_count")(region, z))
				qdel(region)
			else
				region.rd_refresh_turfs(z)
				region.reg_in_areas_in_z()
		return FALSE
	uninstalled_stack_layers = null
	for(var/depth in stack_levels to 1 step -1)
		var/list/receipt = receipts[depth]
		var/datum/map_footprint/layer = layers[depth]
		var/area/overmap_encounter/planetoid/ground = layer_areas[depth]
#ifdef RUSTDREAM_BENCH
		var/list/eager = receipt["eager_tiles"]
		stack_eager_counts[depth] = length(eager)
		image_counts[depth] = receipt["tiles"] - length(eager)
		if(length(eager))
			var/list/counts = list()
			for(var/turf/tile as anything in eager)
				counts["[tile.type]"]++
				check_budget()
			eager_types[depth] = counts
		var/start = rustg_time_milliseconds("bench_build")
#endif
		if(!publish_image_multiz(receipt, depth) || !initialize_committed_turfs(receipt, layer, ground, ground.static_lighting ? ground : null, depth))
			return FALSE
#ifdef RUSTDREAM_BENCH
		stack_eager_wall_ms[depth] = rustg_time_milliseconds("bench_build") - start
#endif
	finish_terrain_smoothing()
	gen.rd_terrain_job = job
	gen.rd_table_committed = TRUE
#ifdef RUSTDREAM_BENCH
	table_contact?.rd_stack_last_metrics = list("plan_ms" = plan_ms, "export_ms" = export_ms, "gen_ms" = info["gen_ms"], "worker_wait_ms" = worker_wait_ms,
		"commit_ms" = stack_commit_ms, "eager_counts" = stack_eager_counts, "image_counts" = image_counts, "eager_types" = eager_types, "eager_wall_ms" = stack_eager_wall_ms)
#endif
	return TRUE

/datum/rd_planet_plan/authored/table/proc/install_table_depths(list/layers, list/layer_areas, list/receipts, list/named_areas, list/created, list/parked, turf/holding, zone_band)
	for(var/depth in stack_levels to 1 step -1)
		var/datum/map_footprint/layer = layers[depth]
		var/plane_offset = GET_Z_PLANE_OFFSET(layer.z_value)
		var/area/overmap_encounter/planetoid/ground = layer_areas[depth]
		var/list/areas = list(ground)
		var/list/keys = info["areas"][depth]
		if(!length(keys) || keys[1] != 0)
			return decline_build("Missing default terrain table area at depth [depth]")
		for(var/i in 2 to length(keys))
			var/area_path = keys[i]
			if(!ispath(area_path, /area/overmap_encounter/planetoid))
				return decline_build("Unknown terrain table area [area_path] at depth [depth]")
			var/area/overmap_encounter/planetoid/extra = new area_path(null, plane_offset)
			extra.zone_band = zone_band
			created[extra] = layer.z_value
			areas += extra
			named_areas += extra
#ifdef RUSTDREAM_BENCH
		var/start = rustg_time_milliseconds("bench_build")
#endif
		if(!prepare_dense_substrate(layer))
			site.rd_failed_at = refused_at
			return decline_build("Occupied substrate at table depth [depth]")
		var/can_band = can_use_level_bands(layer) && !length(substrate_watches?[layer]) && !length(substrate_corners?[layer])
		if(!claim_stack_commit_tick(can_band ? 2 : RD_PLANET_NATIVE_RESERVE_MS, layer, can_band))
			return FALSE
		if(!can_replace_stack_layer(layer) || length(substrate_watches?[layer]) || length(substrate_corners?[layer]) || !can_use_level_bands(layer))
			site.rd_failed_at = refused_at || locate(layer.low_x, layer.low_y, layer.z_value)
			return decline_build("Terrain table band requires empty substrate at depth [depth]")
		var/list/perimeter = recipe_perimeter(layer, areas)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_begin("terrain_commit_native")
#endif
		var/list/receipt = commit_terrain_bands(depth, layer, areas, perimeter, parked, holding)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("terrain_commit_native")
#endif
		if(!receipt)
			if(!can_replace_stack_layer(layer))
				site.rd_failed_at = refused_at
			return decline_build("Terrain table band cancelled at depth [depth]")
		if(receipt["preserved_partial"])
			return decline_build("Terrain table band interrupted at depth [depth]")
		uninstalled_stack_layers -= layer
		committed_areas = receipt["area_tiles"]
		if(perimeter && receipt["tiles"] > receipt["eager"])
			var/list/live_perimeter = recipe_perimeter(layer, areas)
			generator.rd_baked_depths[depth] = live_perimeter && compare_list(perimeter["ring"], live_perimeter["ring"])
		if(!publish_committed_areas(receipt, layer.z_value))
			return FALSE
		receipts[depth] = receipt
#ifdef RUSTDREAM_BENCH
		stack_commit_ms[depth] = rustg_time_milliseconds("bench_build") - start
#endif
	return TRUE
