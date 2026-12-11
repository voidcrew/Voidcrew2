/// Opt in to terrain installation from the authored generator's own plan.
/datum/config_entry/flag/rustdream_recipe_planets

/// The committed recipe job supplying the live terrain for authored placement.
/datum/worldgen_v2/var/rd_terrain_job
/// Whether the authored realization still owes per-turf air rebuild queueing.
/datum/worldgen_v2/var/rd_queues_terrain_air = FALSE
/// Indexed by depth on a committed recipe. Live eager initializers still request smoothing.
/datum/worldgen_v2/var/list/rd_baked_depths
/// The authored realization queues ordinary AfterChange air rebuilds at each placement.
/datum/planet_recipe/var/queues_terrain_air = FALSE

/// The generator retains the rest of its plan for ordinary DM realization.
/datum/planet_recipe/proc/export_inputs(datum/worldgen_v2/generator, list/document, datum/rd_planet_plan/plan)
	return null

/datum/rd_planet_plan/authored
	recipe_headroom = TRUE
	var/datum/planet_recipe/definition
	var/datum/worldgen_v2/generator
	var/list/document
#ifdef RUSTDREAM_BENCH
	var/plan_ms
	var/export_ms
	var/list/eager_types
#endif

/datum/rd_planet_plan/authored/Destroy()
	QDEL_NULL(generator)
	QDEL_NULL(definition)
	document = null
	return ..()

/obj/structure/overmap/planet/proc/rd_prepare_recipe(datum/planet/multiz/template, handle, seed_override)
	var/size = initial(template.whole_level) ? initial(template.planet_size) : min(initial(template.planet_size), MAP_SLOT_SIDE)
	var/band = clamp(get_effective_zone_band() - ZONE_GREEN, 0, 2)
	if(rd_prewarm?.recipe_handle == handle && rd_prewarm.size == size && rd_prewarm.band == band && (isnull(seed_override) || rd_prewarm.seed == seed_override))
		return rd_prewarm
	rd_drop_prewarm()
	var/datum/rd_planet_plan/authored/plan = new
	plan.owner_planet = src
	plan.recipe_handle = handle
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
	INVOKE_ASYNC(src, PROC_REF(rd_submit_recipe), plan, initial(template.worldgen_type), initial(template.recipe_type))
	return plan

/// Publish the pending plan before planning can sleep. An arriving ship can
/// take ownership while the course callback is still exporting the same plan.
/obj/structure/overmap/planet/proc/rd_submit_recipe(datum/rd_planet_plan/authored/plan, generator_type, definition_type)
	if(QDELETED(plan))
		return
	var/claimed = SSovermap.worldgen_claim(src, "planet terrain plan ([name])")
	var/ticket = SSovermap.worldgen_active_ticket
	if(claimed && !QDELETED(plan))
		SSovermap.worldgen_recipe_budget = plan
		plan.recipe_ticket = ticket
		var/datum/worldgen_v2/generator = new generator_type
		var/datum/planet_recipe/definition = new definition_type
		if(!rd_export_recipe(plan, generator, definition, ticket))
			qdel(generator)
			qdel(definition)
			log_mapping("Authored terrain plan for [name] declined")
	if(claimed && SSovermap.worldgen_active_ticket == ticket)
		SSovermap.worldgen_release(src)
	if(!QDELETED(plan))
		plan.preparing_recipe = FALSE

/obj/structure/overmap/planet/proc/rd_export_recipe(datum/rd_planet_plan/authored/plan, datum/worldgen_v2/generator, datum/planet_recipe/definition, ticket)
	// Prepare cold gas appearances in bounded batches before minting publishes
	// the new maximum offset and synchronously notifies connected HUDs.
	if(SSmapping.max_plane_offset < plan.stack_levels - 1)
#ifdef RUSTDREAM_BENCH
		var/prepare_ms = rustg_time_milliseconds("bench_build")
		SSrustdream_bench?.wp244_phase_begin("mycelial_gas_visuals")
#endif
		SSmapping.ensure_gas_plane_overlays(plan.stack_levels - 1, plan)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("mycelial_gas_visuals")
		if(SSrustdream_bench?.mycelial_phases)
			SSrustdream_bench.mycelial_phases["gas_visuals_ms"] = rustg_time_milliseconds("bench_build") - prepare_ms
#endif
#ifdef RUSTDREAM_BENCH
	var/start = rustg_time_milliseconds("bench_build")
	SSrustdream_bench?.wp244_phase_begin("mycelial_plan")
#endif
	// The same planner, seed and throttled worldgen claim used by generate_stack().
	if(!generator.plan(plan.seed, plan.size, TRUE))
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("mycelial_plan")
#endif
		log_mapping("Authored terrain plan for [name]: [generator.type] plan() returned false")
		return FALSE
	if(QDELETED(plan) || SSovermap.worldgen_active_ticket != ticket)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("mycelial_plan")
#endif
		return FALSE
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("mycelial_plan")
	plan.plan_ms = rustg_time_milliseconds("bench_build") - start
	start = rustg_time_milliseconds("bench_build")
	SSrustdream_bench?.wp244_phase_begin("mycelial_export_inputs")
#endif
	var/list/document = json_decode(file2text(definition.file))
	var/list/inputs = definition.export_inputs(generator, document, plan)
	if(!islist(inputs))
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("mycelial_export_inputs")
#endif
		// The base proc returns null, so a recipe datum without its own export_inputs() never reaches the engine.
		log_mapping("Authored terrain plan for [name]: [definition.type] export_inputs() returned [isnull(inputs) ? "null" : inputs]; it must return a list (empty when the recipe has no input stages)")
		return FALSE
	if(QDELETED(plan) || SSovermap.worldgen_active_ticket != ticket)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("mycelial_export_inputs")
#endif
		return FALSE
	// The recipe worker only emits deterministic palette rows. The DM planner owns its seed domain.
	var/job = RD_CALL("rd_recipe_submit")(plan.recipe_handle, list("width" = plan.size, "height" = plan.size,
		"band" = plan.band, "seed" = clamp(round(abs(plan.seed)), 1, 16777215), "deadline" = null, "inputs" = inputs))
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("mycelial_export_inputs")
#endif
	if(!isnum(job) || job <= 0)
		return FALSE
	plan.worker_attempts++
	plan.job = job
	plan.generator = generator
	plan.definition = definition
	plan.document = document
#ifdef RUSTDREAM_BENCH
	plan.export_ms = rustg_time_milliseconds("bench_build") - start
#endif
	return TRUE

/datum/rd_planet_plan/authored/await_worker()
	while(preparing_recipe && !QDELETED(src))
		sleep(world.tick_lag)
	return !QDELETED(src) && job && ..()

/// Prewarming has no coordinates. Capture only the real one-tile perimeter after
/// claiming the footprint, in the same tick that starts its commit.
/datum/rd_planet_plan/authored/proc/recipe_perimeter(datum/map_footprint/layer, list/areas)
	for(var/area/region as anything in areas)
		if(region.area_limited_icon_smoothing)
			return null
	var/w = layer.get_width()
	var/h = layer.get_height()
	var/list/ring = new /list(2 * w + 2 * h + 4)
	var/list/classes = list()
	var/index = 0
	for(var/y in 0 to h + 1)
		var/step_x = (y == 0 || y == h + 1) ? 1 : w + 1
		for(var/x = 0; x <= w + 1; x += step_x)
			index++
			var/turf/neighbor = locate(layer.low_x + x - 1, layer.low_y + y - 1, layer.z_value)
			if(!neighbor)
				continue // Physical map edge.
			var/turf/path = neighbor.type
			var/signature = initial(path.smoothing_groups)
			if(neighbor.smoothing_groups != (signature ? GLOB.bitflag_lists[signature] : null) || ((neighbor.smoothing_flags ^ initial(path.smoothing_flags)) & SMOOTH_PROC_FILTER))
				return null
			ring[index] = path
			if(!classes[path])
				classes[path] = rd_tile_class_spec(path, null)
	return list("ring" = ring, "classes" = classes, "image_multiz" = TRUE)

/// Replay ordinary above/DOWN, below/UP initialization in the same bottom-up
/// order as the eager tiles. A handler can replace a tile with one of its own type.
/datum/rd_planet_plan/authored/proc/publish_image_multiz(list/receipt, depth)
	if(!SSmapping.max_plane_offset)
		return TRUE
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("mycelial_image_multiz")
#endif
	for(var/turf/tile as anything in receipt["image_multiz"])
		check_budget()
		if(!build_owner_valid())
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("mycelial_image_multiz")
#endif
			return FALSE
		if(!RD_CALL("rd_planet_image_current")(job, depth, tile))
			continue
		var/turf/neighbor = GET_TURF_ABOVE(tile)
		if(neighbor)
			neighbor.multiz_turf_new(tile, DOWN)
			if(!RD_CALL("rd_planet_image_current")(job, depth, tile))
				continue
		neighbor = GET_TURF_BELOW(tile)
		if(neighbor)
			neighbor.multiz_turf_new(tile, UP)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("mycelial_image_multiz")
#endif
	return TRUE

/datum/rd_planet_plan/authored/proc/realize(obj/structure/overmap/planet/contact, area/overmap_encounter/planetoid/surface_area, zone_band)
	site = contact.footprint
	surface = surface_area
	if(site.get_width() != size || site.get_height() != size)
		return decline_build("Recipe dimensions differ from the claimed slot")
	var/list/layers = site.get_stack_footprints()
	uninstalled_stack_layers = layers.Copy()
	generator.rd_baked_depths = new /list(stack_levels)
	var/list/layer_areas = new /list(stack_levels)
	var/list/receipts = new /list(stack_levels)
	var/list/named_areas = list()
	var/list/created = list()
	// A job's lighting cursor visits depths surface-first. Use each commit's
	// own receipt so the abyss and terraces can finish before the shafts above.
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
	var/installed = install_recipe_depths(layers, layer_areas, receipts, named_areas, created, parked, holding, zone_band)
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
	// Place every depth before any initializer can attach light or air state
	// to its neighbour's substrate. Initialize the lower end of every shaft first.
	for(var/depth in stack_levels to 1 step -1)
		var/list/receipt = receipts[depth]
		var/datum/map_footprint/layer = layers[depth]
		var/area/overmap_encounter/planetoid/ground = layer_areas[depth]
#ifdef RUSTDREAM_BENCH
		var/list/eager = receipt["eager_tiles"]
		stack_eager_counts[depth] = length(eager)
		image_counts[depth] = receipt["tiles"] - length(eager)
		// Pure-eager and pure-image depths can use the observer's complete class census.
		if(length(eager) && image_counts[depth])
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
	generator.rd_terrain_job = job
	generator.rd_queues_terrain_air = definition.queues_terrain_air
#ifdef RUSTDREAM_BENCH
	contact.rd_stack_last_metrics = list("plan_ms" = plan_ms, "export_ms" = export_ms, "gen_ms" = info["gen_ms"], "worker_wait_ms" = worker_wait_ms,
		"commit_ms" = stack_commit_ms, "eager_counts" = stack_eager_counts, "image_counts" = image_counts, "eager_types" = eager_types, "eager_wall_ms" = stack_eager_wall_ms)
#endif
	var/success = generator.realize_stack(site, site.zone.z_levels, layer_areas, zone_band, TRUE)
	// The authored pass can reassign a native area's cells to its own instance.
	// Retire only empty areas created by this build, after all change_area signals.
	for(var/area/region as anything in named_areas)
		if(!QDELETED(region) && !length(region.contents) && !region.has_contained_turfs())
			qdel(region)
	return success

/datum/rd_planet_plan/authored/proc/install_recipe_depths(list/layers, list/layer_areas, list/receipts, list/named_areas, list/created, list/parked, turf/holding, zone_band)
	for(var/depth in stack_levels to 1 step -1)
		var/datum/map_footprint/layer = layers[depth]
		var/datum/planet_layer/layer_type = definition.levels[definition.levels[depth]]
		var/area_type = initial(layer_type.area_type)
		var/plane_offset = GET_Z_PLANE_OFFSET(layer.z_value)
		var/area/overmap_encounter/planetoid/ground = depth == 1 ? surface : new area_type(null, plane_offset)
		layer_areas[depth] = ground
		created[ground] = layer.z_value
		ground.zone_band = zone_band
		var/list/areas = list(ground)
		var/list/keys = info["areas"][depth]
		if(!length(keys) || keys[1] != 0)
			return decline_build("Missing default recipe area at depth [depth]")
		for(var/i in 2 to length(keys))
			var/path = definition.palette[document["areas"][keys[i]]]
			if(!ispath(path, /area/overmap_encounter/planetoid))
				return decline_build("Unknown authored area [keys[i]] at depth [depth]")
			var/area/overmap_encounter/planetoid/extra = new path(null, plane_offset)
			extra.zone_band = zone_band
			created[extra] = layer.z_value
			areas += extra
			named_areas += extra
#ifdef RUSTDREAM_BENCH
		var/start = rustg_time_milliseconds("bench_build")
#endif
		if(!prepare_dense_substrate(layer))
			site.rd_failed_at = refused_at
			return decline_build("Occupied substrate at recipe depth [depth]")
		var/can_band = can_use_level_bands(layer) && !length(substrate_watches?[layer]) && !length(substrate_corners?[layer])
		if(!claim_stack_commit_tick(can_band ? 2 : RD_PLANET_NATIVE_RESERVE_MS, layer, can_band))
			return FALSE
		if(!can_replace_stack_layer(layer) || length(substrate_watches?[layer]) || length(substrate_corners?[layer]) || !can_use_level_bands(layer))
			site.rd_failed_at = refused_at || locate(layer.low_x, layer.low_y, layer.z_value)
			return decline_build("Recipe band requires empty substrate at depth [depth]")
		var/list/perimeter = recipe_perimeter(layer, areas)
		var/list/options = perimeter
		if(definition.queues_terrain_air)
			LAZYSET(options, "ordinary_air", TRUE)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_begin("terrain_commit_native")
#endif
		var/list/receipt = commit_terrain_bands(depth, layer, areas, options, parked, holding)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("terrain_commit_native")
#endif
		if(!receipt)
			// Cancellation restored our bands. Keep any foreign state that caused it under the old lease.
			if(!can_replace_stack_layer(layer))
				site.rd_failed_at = refused_at
			return decline_build("Recipe band cancelled at depth [depth]")
		if(receipt["preserved_partial"])
			return decline_build("Recipe band interrupted at depth [depth]")
		uninstalled_stack_layers -= layer
		committed_areas = receipt["area_tiles"]
		// Band commits can yield. If the ring changed while it was being
		// written, let the ordinary final smoothing pass observe it.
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
