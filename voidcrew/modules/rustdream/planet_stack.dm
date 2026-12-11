/datum/planet
	/// Number of consecutive z-levels this planet definition generates (1 = single-level
	/// planet; 3 = surface, caves and deep caves built through WP-44/WP-45).
	var/planet_levels = 1
	/// Claim one entire z-level per depth instead of a cell of the shared lattice.
	var/whole_level = FALSE

/// Optional per-depth v2 level_specs list (surface-to-deep). Null lets the engine pick
/// its defaults (cave_only 0/1/1, CA +0/+5/+10, rivers 1/0/0, 2 links per pair spaced 12).
/datum/planet/proc/rd_level_specs()
	return null

/// Native rectangle replacement installs class defaults without calling New or Initialize.
/// This invisible, impassable band is only installed over empty space in the default area.
/turf/cordon/planet_stack
	turf_flags = NOJAUNT | NO_RUINS
	flags_1 = INITIALIZED_1
	directional_opacity = ALL_CARDINALS

/turf/cordon/planet_stack/middle
	plane = GAME_PLANE - PLANE_RANGE

/turf/cordon/planet_stack/deep
	plane = GAME_PLANE - 2 * PLANE_RANGE

/// Admin placement and ChangeTurf still run the normal turf initialization chain.
/// Native fills skip New entirely and retain the baked defaults above.
/turf/cordon/planet_stack/New()
	flags_1 &= ~INITIALIZED_1
	plane = /turf/cordon::plane
	return ..()

/datum/space_level/proc/rd_cordon_plane_type()
	var/static/list/planes = list(/turf/cordon/planet_stack, /turf/cordon/planet_stack/middle, /turf/cordon/planet_stack/deep)
	return LAZYACCESS(planes, 1 + GET_Z_PLANE_OFFSET(z_value))

/// The default area retains its membership. A reused level with a hull, live air,
/// lights or other DM state takes the ordinary guarded paint and edge-repair path.
/datum/space_level/proc/rd_place_stack_cordon(list/strips, datum/rd_planet_plan/plan)
	var/area/space_area = GLOB.areas_by_type[world.area]
	var/cordon = rd_cordon_plane_type()
	if(!cordon || SSatoms.initialized != INITIALIZATION_INNEW_REGULAR || GLOB.use_preloader)
		return FALSE
	try
		if(!space_area?.area_has_base_lighting || space_area._listen_lookup?[COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON] || SSdcs._listen_lookup?[COMSIG_GLOB_ATOM_AFTER_POST_INIT])
			return FALSE
		if(RD_CALL("rd_area_turf_count")(space_area, z_value) != world.maxx * world.maxy)
			return FALSE
		if(length(RD_CALL("rd_region_touched")(z_value, 1, 1, world.maxx, world.maxy)) || length(RD_CALL("rd_region_contents")(z_value, 1, 1, world.maxx, world.maxy)))
			return FALSE
		if(plan?.recipe_headroom && rd_has("level_pristine"))
			for(var/list/strip as anything in strips)
				plan.check_budget(2)
				var/w = strip[3] - strip[1] + 1
				var/h = strip[4] - strip[2] + 1
				if(!space_area.area_has_base_lighting || space_area._listen_lookup?[COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON] || SSdcs._listen_lookup?[COMSIG_GLOB_ATOM_AFTER_POST_INIT])
					return FALSE
				if(!RD_CALL("rd_region_pristine")(z_value, strip[1], strip[2], w, h, /turf/open/space/basic, space_area))
					return FALSE
				if(!RD_CALL("rd_level_release")(z_value, strip[1], strip[2], w, h, cordon, space_area))
					return FALSE
			return TRUE
		// Sparse state excludes class and reservation flags stored in native columns.
		for(var/list/strip as anything in strips)
			for(var/turf/tile as anything in block(strip[1], strip[2], z_value, strip[3], strip[4], z_value))
				if(tile.type != /turf/open/space/basic || tile.turf_flags & (NO_RUINS | RESERVATION_TURF | UNUSED_RESERVATION_TURF) || length(tile.atmos_adjacent_turfs))
					return FALSE
		// No yields between checking the substrate and replacing all nine empty strips.
		for(var/list/strip as anything in strips)
			if(!RD_CALL("rd_level_release")(z_value, strip[1], strip[2], strip[3] - strip[1] + 1, strip[4] - strip[2] + 1, cordon, space_area))
				return FALSE
	catch(var/exception/error)
		if(plan?.recipe_ticket && (!plan.build_owner_valid() || SSovermap.worldgen_active_ticket != plan.recipe_ticket))
			throw error
		log_mapping("Native stack cordon on z[z_value] fell back to guarded paint: [error]")
		return FALSE
	return TRUE

/// Returns the number of consecutive z-levels this overmap planet requires.
/obj/structure/overmap/planet/proc/get_planet_levels()
	if(!is_terrain_planet())
		return 1
	var/datum/planet/recipe = initial(planet.planet_template)
	return max(1, initial(recipe.planet_levels) || 1)

/// Middle-layer cave area for stacked planets. Statically lit and dark like surface caves
/// (matches the ice_traverse mid-cave area).
/area/overmap_encounter/planetoid/cave/stack_mid
	name = "\improper Subterranean Caverns"
	sound_environment = SOUND_ENVIRONMENT_CAVE
	ambientsounds = SPOOKY
	outdoors = FALSE
	static_lighting = TRUE
	base_lighting_alpha = 0

/// Deepest-layer cave area for stacked planets. Statically lit with a dim cold ambient
/// wash so cavern walls and ledges stay legible without a headlamp (matches ice_traverse deep).
/area/overmap_encounter/planetoid/cave/stack_deep
	name = "\improper Deep Caverns"
	sound_environment = SOUND_ENVIRONMENT_CAVE
	ambientsounds = SPOOKY
	outdoors = FALSE
	static_lighting = TRUE
	base_lighting_alpha = 48
	base_lighting_color = "#84B9CF"
	project_shaft_wash = TRUE

/area/overmap_encounter/planetoid
	/// Share this area's base light with shafts overlooking it.
	var/project_shaft_wash = FALSE
	/// A shaft displays the turf through vis_contents, which does not include its area.
	/// Project the same appearance on the upper z only at coordinates visible through a shaft.
	var/obj/effect/abstract/projected_wash

/area/overmap_encounter/planetoid/cave/stack_deep/New(loc, plane_offset, defer_wash = FALSE, datum/planet/definition)
	if(defer_wash)
		base_lighting_alpha = 0
	base_lighting_plane_offset = plane_offset || 0
	return ..()

/area/overmap_encounter/planetoid/proc/shaft_wash()
	if(!projected_wash)
		projected_wash = new(null)
		refresh_projected_wash()
	return projected_wash

/area/overmap_encounter/planetoid/proc/refresh_projected_wash()
	if(!projected_wash)
		return
	if(length(lighting_effects))
		projected_wash.appearance = lighting_effects[1]
		projected_wash.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	else
		projected_wash.alpha = 0

/area/overmap_encounter/planetoid/add_base_lighting()
	. = ..()
	refresh_projected_wash()

/area/overmap_encounter/planetoid/remove_base_lighting()
	. = ..()
	refresh_projected_wash()

/area/overmap_encounter/planetoid/starlight_changed(datum/source, old_star, new_star)
	. = ..()
	refresh_projected_wash()

/datum/z_pillar/proc/update_stack_wash(turf/below, area/old_area)
	SIGNAL_HANDLER
	var/turf/above = GET_TURF_ABOVE(below)
	var/area/overmap_encounter/planetoid/previous = old_area
	if(istype(previous) && previous.projected_wash)
		above?.vis_contents -= previous.projected_wash
	var/area/overmap_encounter/planetoid/current = below.loc
	if(above && turf_sources[below] && istype(current) && current.project_shaft_wash)
		above.vis_contents |= current.shaft_wash()

/// Planetary-atmosphere open space placed above stone-ledge stairs in stacked planets.
/// Unlike /turf/open/openspace/icemoon, never self-replaces on NO_RUINS landing cells.
/turf/open/openspace/planet_stack
	name = "cavern drop"
	desc = "A drop into the caverns below."
	baseturfs = /turf/open/openspace/planet_stack
	planetary_atmos = TRUE
	initial_gas_mix = ICEMOON_DEFAULT_ATMOS

/datum/rd_planet_plan
	var/stack_levels = 1
	/// All three depths for population. committed_areas remains the surface weather/ruin whitelist.
	var/list/stack_population_areas
	var/list/stack_commit_ms
	var/list/stack_convert_ms
	var/list/stack_eager_counts
	var/list/stack_eager_wall_ms
	var/list/stack_placed_links

/obj/structure/overmap/planet/var/list/rd_stack_last_metrics

/// A cold plane has only its default area. With no per-coordinate fields (including
/// bound columns) or occupants, admission only needs to check the underlying classes.
/// Reused planes and live registrations still go through the shared substrate handler.
/datum/rd_planet_plan/proc/can_replace_stack_layer(datum/map_footprint/layer)
	if(rd_has("level_image", 3))
		if(!check_substrate_bounds(layer))
			return FALSE
		var/z = layer.z_value
		var/area/space_area = GLOB.areas_by_type[world.area]
		var/w = layer.get_width()
		var/h = layer.get_height()
		if((recipe_headroom || use_playing_budget() || layer.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET) && rd_has("level_pristine"))
			if(RD_CALL("rd_region_pristine")(z, layer.low_x, layer.low_y, w, h, /turf/open/space/basic, space_area))
				return TRUE
			return can_replace_substrate(layer)
		if(RD_CALL("rd_area_turf_count")(space_area, z) == world.maxx * world.maxy && !length(RD_CALL("rd_region_touched")(z, layer.low_x, layer.low_y, w, h)) && !length(RD_CALL("rd_region_contents")(z, layer.low_x, layer.low_y, w, h)))
			for(var/turf/tile as anything in layer.get_block())
				if(tile.type != /turf/open/space/basic)
					return can_replace_substrate(layer)
			return TRUE
	return can_replace_substrate(layer)

/datum/rd_planet_plan/proc/stack_metrics()
	return list(
		"seed" = seed,
		"levels" = stack_levels,
		"surface_z" = site.z_value,
		"gen_ms" = info["gen_ms"],
		"worker_attempts" = worker_attempts,
		"worker_wait_ms" = worker_wait_ms,
		"commit_ms" = stack_commit_ms,
		"convert_ms" = stack_convert_ms,
		"eager_counts" = stack_eager_counts,
		"eager_wall_ms" = stack_eager_wall_ms,
		"ruins" = info["ruins"],
		"links" = stack_placed_links,
	)

/// Claim a distinct tick for one-shot commits, or wait only for overlapping bands
/// when concurrent non-overlapping band commits are enabled. Waiting on a lock or
/// band never enters the playing budget queue so active builders keep their share.
/datum/rd_planet_plan/proc/claim_stack_commit_tick(reserve_ms, datum/map_footprint/layer = null, banded = FALSE)
	var/concurrent = banded && layer && rd_has("level_commit_concurrent")
	while(build_owner_valid())
		var/blocked = concurrent ? Master.rd_band_blocked(layer.z_value, layer.low_x, layer.low_y, layer.high_x, layer.high_y) : (Master.rd_stack_commit_tick == world.time || Master.rd_band_handle)
		if(blocked)
			if(Master.rd_service_owner == src)
				Master.rd_end_service()
			sleep(world.tick_lag)
			continue
		if(!check_budget(reserve_ms))
			return FALSE
		blocked = concurrent ? Master.rd_band_blocked(layer.z_value, layer.low_x, layer.low_y, layer.high_x, layer.high_y) : (Master.rd_stack_commit_tick == world.time || Master.rd_band_handle)
		if(!blocked)
			if(!concurrent)
				Master.rd_stack_commit_tick = world.time
			return TRUE
	return FALSE

/// Hold smoothers from the first replacement until the last depth has initialized.
/datum/rd_planet_plan/proc/install_stack_terrain()
	var/list/layers = site.get_stack_footprints()

	var/datum/planet/definition = surface.planet_type
	var/list/level_rows = definition.rd_level_specs()
	var/list/areas_by_depth = list()
	for(var/depth in 1 to stack_levels)
		var/datum/map_footprint/layer = layers[depth]
		var/list/pair = definition.classic_level_areas(depth, LAZYACCESS(level_rows, depth), surface.planet_environment.area_type)
		var/ground_type = pair[1]
		var/cave_type = pair[2]
		var/offset = GET_Z_PLANE_OFFSET(layer.z_value)
		var/area/overmap_encounter/planetoid/ground = depth == 1 ? surface : new ground_type(null, offset, FALSE, definition)
		var/area/overmap_encounter/planetoid/cave/cavern = new cave_type(null, offset, TRUE, definition)
		var/list/areas = list(ground, cavern)
		for(var/area/overmap_encounter/planetoid/region as anything in areas)
			region.map_generator = surface.map_generator
			region.zone_band = band + ZONE_GREEN
		areas_by_depth += list(areas)
	cave = areas_by_depth[1][2]

	var/list/receipts = list()
	var/list/parked = list()
	var/turf/holding = rd_pick_nonphysical_holding_turf(site.z_value, site.low_x, site.low_y, site.high_x, site.high_y, site.get_stack_z_values())
	uninstalled_stack_layers = layers.Copy()
	GLOB.rd_initializing_planets |= src
	var/installed = install_stack_depths(layers, areas_by_depth, receipts, parked, holding)
	rd_restore_nonphysical_occupants(parked, holding)
	if(!installed)
		// load_level rolls back committed depths. It must never clear the substrate
		// on a later depth where admission detected someone else's live state.
		for(var/depth in 1 to stack_levels)
			var/list/receipt = depth <= length(receipts) ? receipts[depth] : null
			var/list/used = receipt?["area_tiles"]
			var/datum/map_footprint/layer = layers[depth]
			for(var/area/region as anything in areas_by_depth[depth])
				if(site.rd_unclosed_band_z == layer.z_value && RD_CALL("rd_area_turf_count")(region, layer.z_value))
					region.rd_refresh_turfs(layer.z_value)
					region.reg_in_areas_in_z()
				else if(!used?[region])
					qdel(region)
		return FALSE

	uninstalled_stack_layers = null
	ruin_turfs = list()
	stack_population_areas = list()
	stack_commit_ms = list()
	stack_convert_ms = list()
	stack_eager_counts = list()
	stack_eager_wall_ms = list()
	info = RD_CALL("rd_planet_info")(job)
	if(!islist(info))
		return FALSE
	for(var/depth in 1 to stack_levels)
		var/list/receipt = receipts[depth]
		var/list/area_tiles = receipt["area_tiles"]
		for(var/area/region as anything in areas_by_depth[depth])
			if(area_tiles[region])
				stack_population_areas[region] = TRUE
			else
				if(region == cave)
					cave = null
				qdel(region)
	// All layers now have their final area indices, including when a later initializer fails.
	for(var/depth in 1 to stack_levels)
		var/datum/map_footprint/layer = layers[depth]
		var/list/receipt = receipts[depth]
		stack_commit_ms += receipt["ms"]
		stack_convert_ms += receipt["convert_ms"]
		stack_eager_counts += length(receipt["eager_tiles"])
		var/timer = "rd_eager_[layer.z_value]_[layer.slot_index]"
		rustg_time_reset(timer)
		if(!initialize_committed_turfs(receipt, layer, areas_by_depth[depth][1], areas_by_depth[depth][2], depth))
			return FALSE
		stack_eager_wall_ms += rustg_time_milliseconds(timer)
	finish_terrain_smoothing()
	return TRUE

/datum/rd_planet_plan/proc/install_stack_depths(list/layers, list/areas_by_depth, list/receipts, list/parked, turf/holding)
	for(var/depth in 1 to stack_levels)
		var/datum/map_footprint/layer = layers[depth]
		if(!prepare_dense_substrate(layer))
			site.rd_failed_at = refused_at
			return decline_build("Occupied stack substrate on z[layer.z_value]")
		var/can_band = layer.is_whole_level() && can_use_level_bands(layer) && !length(substrate_watches?[layer]) && !length(substrate_corners?[layer])
		var/reserve_ms = layer.is_whole_level() ? RD_PLANET_FULL_INSTALL_RESERVE_MS : RD_PLANET_NATIVE_RESERVE_MS
		if((recipe_headroom || use_playing_budget()) && can_band)
			reserve_ms = 2
		if(!claim_stack_commit_tick(reserve_ms, layer, can_band))
			return FALSE
		if(!can_replace_stack_layer(layer))
			site.rd_failed_at = refused_at
			return decline_build("Occupied stack substrate on z[layer.z_value]")
		// Prepare the empty deep area's wash before the first band can publish a turf in it.
		// A live replacement during a band then sees the correct policy on its first update.
		var/area/overmap_encounter/planetoid/cave/stack_deep/deep = areas_by_depth[depth][2]
		var/prepared_wash = SSlighting.rd_renderer_owned && deep?.type == /area/overmap_encounter/planetoid/cave/stack_deep
		if(prepared_wash)
			prepared_wash = deep.static_lighting && !deep.ambient_lighting && !deep.base_lighting_alpha && !deep.area_has_base_lighting && \
				deep.base_lighting_color == initial(deep.base_lighting_color) && !deep.get_highest_zlevel() && \
				!RD_CALL("rd_area_turf_count")(deep, layer.z_value)
		if(prepared_wash)
			deep.base_lighting_alpha = initial(deep.base_lighting_alpha)
			deep.update_base_lighting()
#ifdef RUSTDREAM_BENCH
		if(SSrustdream_bench?.wp244_active)
			SSrustdream_bench.wp250_depth_prep["[depth]"] = list("z" = layer.z_value, "prepared_wash" = !!prepared_wash)
#endif
		var/list/receipt = commit_terrain_level(depth, layer, areas_by_depth[depth], parked, holding)
		if(!islist(receipt))
			return decline_build("Missing terrain receipt for depth [depth]")
		receipts += list(receipt)
		if(!receipt["preserved_partial"])
			uninstalled_stack_layers -= layer
		if(!can_band || !rd_has("level_commit_concurrent"))
			Master.rd_stack_commit_tick = world.time
		committed_areas = receipts[1]["area_tiles"]
		// Enable the wash before publishing membership so it stays on the area.
		check_budget()
		if(!build_owner_valid())
			return FALSE
		if(istype(deep) && receipt["area_tiles"][deep])
			var/layer_tiles = layer.get_width() * layer.get_height()
			// The deep cave's eager and image-lighting cursors cover its whole area.
			// A partial install, different area, or policy edit still needs a live-area refresh.
			if(!prepared_wash || receipt["preserved_partial"] || receipt["area_tiles"][deep] != layer_tiles || \
				length(receipt["lighting_tiles"]) + length(receipt["eager_tiles"]) != layer_tiles || \
				RD_CALL("rd_area_turf_count")(deep, layer.z_value) != layer_tiles || !deep.area_has_base_lighting || \
				deep.base_lighting_alpha != initial(deep.base_lighting_alpha) || deep.base_lighting_color != initial(deep.base_lighting_color) || \
				!deep.static_lighting || deep.ambient_lighting)
				deep.set_base_lighting(new_alpha = initial(deep.base_lighting_alpha))
		if(!publish_committed_areas(receipt, layer.z_value))
			return FALSE
		if(receipt["preserved_partial"])
			return decline_build("Occupied partial terrain on z[layer.z_value] retained for recovery")
	return TRUE

/datum/rd_planet_plan/proc/decline_build(reason)
	if(!refused_reason)
		refused_reason = reason
	log_mapping("Planet terrain install declined: [reason]")
	return FALSE

/// Checks whether `candidate` is an unobstructed walkable floor inside `layer_fp` suitable
/// for stepping off or onto a stone-ledge stair.
/datum/rd_planet_plan/proc/is_clear_stair_neighbor(turf/candidate, datum/map_footprint/layer_fp)
	if(!candidate || !layer_fp?.contains_turf(candidate))
		return FALSE
	if(!isopenturf(candidate) || candidate.density || isopenspaceturf(candidate))
		return FALSE
	if(candidate.planet_river || istype(candidate, /turf/open/lava))
		return FALSE
	if(istype(candidate, /turf/open/misc/ice) || candidate.GetComponent(/datum/component/slippery))
		return FALSE
	if(candidate.is_blocked_turf(TRUE))
		return FALSE
	if((locate(/obj/structure/stairs) in candidate) || (locate(/obj/structure/ladder) in candidate))
		return FALSE
	return TRUE

/**
 * Picks a cardinal stair climb direction `dir` (the direction a player walks off `lower`
 * to ascend through `upper` onto `get_step(upper, dir)`), matching /obj/structure/stairs
 * movement rules:
 *  - `get_step(upper, dir)` must be a clear non-openspace floor inside `upper_fp`
 *  - `lower` must have at least one clear approach neighbor in a direction != `dir`
 *    (Cross() blocks entering a terminator stair from `dir`), preferring REVERSE_DIR(dir)
 *    for straight-through flow.
 * Returns 0 when no cardinal direction fits (caller falls back to paired ladders).
 */
/datum/rd_planet_plan/proc/pick_stair_direction(turf/upper, turf/lower, datum/map_footprint/upper_fp, datum/map_footprint/lower_fp)
	if(!upper || !lower)
		return 0
	if((locate(/obj/structure/stairs) in upper) || (locate(/obj/structure/ladder) in upper))
		return 0
	// A descending walker lands directly on the turf under the ledge.
	if(!is_clear_stair_neighbor(lower, lower_fp))
		return 0

	var/best_dir = 0
	var/best_score = 0
	for(var/cardinal in GLOB.cardinals)
		var/turf/upper_exit = get_step(upper, cardinal)
		if(!is_clear_stair_neighbor(upper_exit, upper_fp))
			continue
		var/score = 0
		if(is_clear_stair_neighbor(get_step(lower, REVERSE_DIR(cardinal)), lower_fp))
			score = 2
		else if(is_clear_stair_neighbor(get_step(lower, turn(cardinal, 90)), lower_fp) || is_clear_stair_neighbor(get_step(lower, turn(cardinal, -90)), lower_fp))
			score = 1
		if(score > best_score)
			best_score = score
			best_dir = cardinal
	return best_dir

/**
 * Places vertical traversal at every row of `rd_planet_take(job, "links", max)`.
 *
 * Follows the owner's ice_traverse prototype wherever geometry fits:
 *  - /obj/structure/stairs/stone ("stone ledge") on the lower turf (default automatic
 *    terminator resolves to TRUE for a single non-chained stair)
 *  - /turf/open/openspace/planet_stack directly above on the upper turf (planetary atmos)
 * Falls back to paired /obj/structure/ladder (upper.link_down(lower)) when the recipe
 * requests a ladder path or when cardinal stair exit/approach geometry is pinched.
 */
/datum/rd_planet_plan/proc/place_stack_links(obj/structure/overmap/planet/owner)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("stack_links")
	var/wp244_prev_tag = SSrustdream_bench?.wp244_init_tag
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "stack_links"
#endif
	stack_placed_links = list()
	var/remaining = info["links"]
	if(!remaining)
#ifdef RUSTDREAM_BENCH
		if(SSrustdream_bench?.wp244_active)
			SSrustdream_bench.wp244_init_tag = wp244_prev_tag
		SSrustdream_bench?.wp244_phase_end("stack_links")
#endif
		return TRUE

	while(remaining > 0)
		var/list/rows = RD_CALL("rd_planet_take")(job, "links", min(remaining, 32))
		if(!length(rows))
#ifdef RUSTDREAM_BENCH
			if(SSrustdream_bench?.wp244_active)
				SSrustdream_bench.wp244_init_tag = wp244_prev_tag
			SSrustdream_bench?.wp244_phase_end("stack_links")
#endif
			log_mapping("Incomplete stacked worker links plan for [owner].")
			return FALSE
		remaining -= length(rows)
		for(var/list/row as anything in rows)
			if(!check_budget() || !build_owner_valid())
#ifdef RUSTDREAM_BENCH
				if(SSrustdream_bench?.wp244_active)
					SSrustdream_bench.wp244_init_tag = wp244_prev_tag
				SSrustdream_bench?.wp244_phase_end("stack_links")
#endif
				return FALSE
			if(row[3] >= 1 && row[3] < stack_levels)
				place_stack_link(row[1], row[2], row[3], row[4])
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = wp244_prev_tag
	SSrustdream_bench?.wp244_phase_end("stack_links")
#endif
	return TRUE

/datum/rd_planet_plan/proc/place_stack_link(dx, dy, k, obj_path)
	var/surface_z = site.z_value
	var/upper_z = surface_z - k + 1
	var/lower_z = surface_z - k
	var/turf/upper = locate(site.low_x + dx, site.low_y + dy, upper_z)
	var/turf/lower = locate(site.low_x + dx, site.low_y + dy, lower_z)
	var/datum/map_footprint/upper_fp = site.footprint_for_depth(k)
	var/datum/map_footprint/lower_fp = site.footprint_for_depth(k + 1)
	if(!upper || !lower || !upper_fp?.contains_turf(upper) || !lower_fp?.contains_turf(lower))
		return

	var/use_ladder = ispath(obj_path, /obj/structure/ladder)
	var/stair_dir = use_ladder ? 0 : pick_stair_direction(upper, lower, upper_fp, lower_fp)
	if(stair_dir)
		var/stair_type = ispath(obj_path, /obj/structure/stairs) ? obj_path : /obj/structure/stairs/stone
		var/obj/structure/stairs/ledge = new stair_type(lower)
		if(stair_type == /obj/structure/stairs/stone)
			ledge.name = "stone ledge"
		ledge.setDir(stair_dir)
		ledge.update_appearance()

		var/old_flags = upper.turf_flags & (RESERVATION_TURF | UNUSED_RESERVATION_TURF | NO_RUINS)
		var/datum/biome/old_biome = upper.generating_biome
		var/old_gas = isopenturf(upper) ? upper.initial_gas_mix : null
		upper = upper.ChangeTurf(/turf/open/openspace/planet_stack, /turf/open/openspace/planet_stack, CHANGETURF_INHERIT_AIR)
		if(old_gas)
			upper.initial_gas_mix = old_gas
		upper.turf_flags |= old_flags | NO_RUINS
		upper.generating_biome = old_biome
		lower.turf_flags |= NO_RUINS

		stack_placed_links += list(list(
			"depth" = k,
			"dx" = dx,
			"dy" = dy,
			"x" = upper.x,
			"y" = upper.y,
			"upper_z" = upper_z,
			"lower_z" = lower_z,
			"kind" = "stairs",
			"dir" = stair_dir,
			"type" = "[stair_type]",
		))
	else
		var/ladder_type = ispath(obj_path, /obj/structure/ladder) ? obj_path : /obj/structure/ladder
		var/obj/structure/ladder/lower_ladder = new ladder_type(lower)
		var/obj/structure/ladder/upper_ladder = new ladder_type(upper, null, lower_ladder)
		upper.turf_flags |= NO_RUINS
		lower.turf_flags |= NO_RUINS
		stack_placed_links += list(list(
			"depth" = k,
			"dx" = dx,
			"dy" = dy,
			"x" = upper.x,
			"y" = upper.y,
			"upper_z" = upper_z,
			"lower_z" = lower_z,
			"kind" = "ladder",
			"dir" = 0,
			"type" = "[upper_ladder.type]",
			"fallback" = !use_ladder,
		))
	return TRUE

/// Choose the same material the classic worker would excavate. A declared
/// landing overrides even dry ground. Otherwise keep dry ground or use the
/// first non-dense open biome class distinct from the configured river.
/obj/structure/overmap/planet/proc/classic_link_floor(turf/tile, turf/custom, turf/river_type)
	if(!tile?.generating_biome || !istype(tile.loc, /area/overmap_encounter/planetoid))
		return null
	// A mapped ruin or the dock owns a newly reserved cell. Some natural turf
	// types are intrinsically reserved and can still carry a link.
	if((tile.turf_flags & NO_RUINS) && !(initial(tile.turf_flags) & NO_RUINS))
		return null
	for(var/atom/movable/member in tile)
		if(member != tile.lighting_object && !rd_is_nonphysical_occupant(member))
			return null
	if(custom)
		return custom
	if(!tile.density && !tile.planet_river)
		return tile.type
	for(var/turf/floor_type as anything in tile.generating_biome.open_turf_types)
		if(ispath(floor_type, /turf/open) && !initial(floor_type.density) && floor_type != river_type)
			return floor_type
	return null

/// Live terrain uses ChangeTurf so lighting and atmos keep their normal hooks.
/obj/structure/overmap/planet/proc/excavate_classic_link(turf/tile, turf/floor_type)
	if(tile.type != floor_type)
		var/datum/biome/biome = tile.generating_biome
		var/flags = tile.turf_flags & (RESERVATION_TURF | UNUSED_RESERVATION_TURF | NO_RUINS)
		tile = tile.ChangeTurf(floor_type, flags = CHANGETURF_IGNORE_AIR)
		if(!tile)
			return null
		tile.assemble_baseturfs(initial(tile.baseturfs) || tile.type)
		tile.turf_flags |= flags
		tile.generating_biome = biome
	tile.planet_river = FALSE
	return tile

/// Plan before population. Natural pairs are cheapest, then one excavation,
/// then two. The actual dock and any previously placed links are never touched.
/obj/structure/overmap/planet/proc/place_classic_dm_links(list/rows, list/landings, datum/planet_river_build/build, datum/planet/definition)
	var/datum/rd_planet_plan/links = new
	links.site = footprint
	links.stack_placed_links = list()
	var/list/layers = footprint.get_stack_footprints()
	var/datum/wg2_rng/rng = new(isnull(worldgen_seed) ? rand(1, 16777215) : worldgen_seed)
	var/datum/planet_rivers/rivers = definition.river_settings
	var/river_type = rivers && initial(rivers.enabled) ? initial(rivers.turf_type) : null
	var/success = TRUE
	for(var/depth in 1 to length(layers) - 1)
		var/list/row = LAZYACCESS(rows, depth)
		var/list/next_row = LAZYACCESS(rows, depth + 1)
		var/count = isnull(row?["links_down"]) ? 2 : row["links_down"]
		if(!count)
			continue
		var/spacing = isnull(row?["link_spacing"]) ? 12 : row["link_spacing"]
		var/datum/map_footprint/layer = layers[depth]
		var/datum/map_footprint/next_layer = layers[depth + 1]
		var/list/pools = list(list(), list(), list(), list(), list(), list())
		var/dock_top = depth == 1 ? get_dock_strip_top_y(layer.level) : 0
		for(var/turf/upper as anything in layer.get_block())
			SSovermap.worldgen_yield()
			if(build.cancelled())
				success = FALSE
				break
			if(upper.y <= dock_top || landings[upper])
				continue
			var/turf/lower = locate(upper.x, upper.y, next_layer.z_value)
			if(!next_layer.contains_turf(lower) || landings[lower])
				continue
			if(!classic_link_floor(upper, row?["landing_turf"], river_type) || !classic_link_floor(lower, next_row?["landing_turf"], river_type))
				continue
			var/cost = !!(upper.density || upper.planet_river) + !!(lower.density || lower.planet_river)
			var/reserved = (upper.turf_flags | lower.turf_flags) & NO_RUINS
			var/list/pool = pools[1 + (reserved ? 3 : 0) + cost]
			pool += upper
		var/list/chosen = list()
		for(var/list/pool as anything in pools)
			while(success && length(pool) && length(chosen) < count)
				SSovermap.worldgen_yield()
				if(build.cancelled())
					success = FALSE
					break
				var/index = rng.rand_range(1, length(pool))
				var/turf/upper = pool[index]
				pool[index] = pool[length(pool)]
				pool.len--
				var/fits = TRUE
				for(var/turf/previous as anything in chosen)
					if(get_dist(upper, previous) < spacing)
						fits = FALSE
						break
				if(!fits)
					continue
				var/turf/lower = locate(upper.x, upper.y, next_layer.z_value)
				var/upper_type = classic_link_floor(upper, row?["landing_turf"], river_type)
				var/lower_type = classic_link_floor(lower, next_row?["landing_turf"], river_type)
				if(!upper_type || !lower_type)
					continue
				upper = excavate_classic_link(upper, upper_type)
				lower = excavate_classic_link(lower, lower_type)
				if(!upper || !lower || !links.place_stack_link(upper.x - layer.low_x, upper.y - layer.low_y, depth, row?["link_type"]))
					success = FALSE
					break
				landings[upper] = TRUE
				landings[lower] = TRUE
				chosen += upper
		if(!success || !length(chosen))
			if(!build.cancelled())
				rd_last_refusal_detail = "Cannot install traversable links at depth [depth]."
				log_mapping("Planet [name]: [rd_last_refusal_detail]")
			success = FALSE
			break
		if(length(chosen) < count)
			log_mapping("Planet [name] could place only [length(chosen)] of [count] links at depth [depth].")
	links.site = null
	qdel(links)
	return success

/// Opt-in three-level frozen planet definition: surface (depth 1) with plasma rivers and
/// three stone-ledge shafts down into dark subterranean caverns (depth 2), and two shafts
/// further down into dimly lit deep caverns (depth 3). Leaves /datum/planet/snow untouched.
/datum/planet/snow/deep
	planet_levels = PLANET_STACK_DEPTH

/datum/planet/snow/deep/full
	whole_level = TRUE
	planet_size = PLANET_FULL_SIZE
	ruin_settings = /datum/planet_ruins/snow/full

/datum/planet_ruins/snow/full
	budget_multiplier = (PLANET_FULL_SIZE * PLANET_FULL_SIZE) / (MAP_SLOT_SIDE * MAP_SLOT_SIDE)
	mineral_budget = 15 * (PLANET_FULL_SIZE * PLANET_FULL_SIZE) / (MAP_SLOT_SIDE * MAP_SLOT_SIDE)

/datum/planet/snow/deep/rd_level_specs()
	return list(
		list(
			"cave_only" = FALSE,
			"rivers" = TRUE,
			"links_down" = 3,
			"link_spacing" = 16,
			"link_type" = /obj/structure/stairs/stone,
		),
		list(
			"cave_only" = TRUE,
			"rivers" = FALSE,
			"links_down" = 2,
			"link_spacing" = 16,
			"link_type" = /obj/structure/stairs/stone,
		),
		list(
			"cave_only" = TRUE,
			"rivers" = FALSE,
		),
	)

/datum/overmap/planet/ice/deep
	name = "Deep Frozen Planet"
	desc = "A frozen planet cut with deep cavern shafts."
	color = "#6FD8FF"
	spawn_rate = -1
	planet_template = /datum/planet/snow/deep
	parallax_theme = PARALLAX_THEME_ICEMOON
	chart_variant = "ice"

/obj/structure/overmap/planet/ice/deep
	planet = /datum/overmap/planet/ice/deep

/datum/overmap/planet/ice/deep/full
	name = "Full-size Deep Frozen Planet"
	planet_template = /datum/planet/snow/deep/full

/obj/structure/overmap/planet/ice/deep/full
	planet = /datum/overmap/planet/ice/deep/full

/// Admin-only refusal text for spawn_stacked_planet. Crew ship notices stay on the
/// generic capacity path in site_load_refused_for_capacity().
/obj/structure/overmap/planet/proc/rd_admin_load_failure_message(error)
	if(rd_last_refusal_detail)
		return "Stacked planet build refused: [rd_last_refusal_detail]."
	return "Stacked planet build did not complete: [error]"

ADMIN_VERB(spawn_stacked_planet, R_ADMIN|R_DEBUG, "Overmap: Spawn Stacked Planet", "Place a three-level planet contact on the overmap.", ADMIN_CATEGORY_DEBUG)
	var/list/band_choices = list(
		"Green" = ZONE_GREEN,
		"Yellow" = ZONE_YELLOW,
		"Red" = ZONE_RED,
	)
	var/band_label = tgui_input_list(user, "Which zone band should the three-level planet spawn in?", "Spawn Stacked Planet", band_choices)
	if(!band_label)
		return
	var/list/planet_types = list(
		"Deep Frozen Planet (shared slot)" = /obj/structure/overmap/planet/ice/deep,
		"Deep Frozen Planet (whole levels)" = /obj/structure/overmap/planet/ice/deep/full,
		"Mycelial Abyss (shared slot)" = /obj/structure/overmap/planet/mycelial_abyss,
	)
	var/planet_label = tgui_input_list(user, "Which planet should spawn?", "Spawn Stacked Planet", planet_types)
	if(!planet_label)
		return
	var/wanted_band = band_choices[band_label]
	var/obj/structure/overmap/planet/spawned = SSovermap.spawn_dynamic_planet(planet_types[planet_label], 1, wanted_band)
	if(!spawned)
		to_chat(user, span_warning("Could not place the planet on the overmap (no free square)."))
		return
	var/list/coords = spawned.get_relative_overmap_coords()
	to_chat(user, span_notice("Spawned '[spawned.name]' in [band_label] band at overmap ([coords[1]], [coords[2]])."))
	message_admins("[key_name_admin(user)] spawned stacked planet '[spawned.name]' ([band_label]) at overmap ([coords[1]], [coords[2]]).")
	log_admin("[key_name(user)] spawned stacked planet '[spawned.name]' ([band_label]) at ([coords[1]], [coords[2]]).")
	BLACKBOX_LOG_ADMIN_VERB("Spawn Stacked Planet")

	if(tgui_alert(user, "Build its three-level interior now, or leave it unloaded until a ship visits?", "Spawn Stacked Planet", list("Leave Unloaded", "Build Now")) == "Build Now")
		var/error = spawned.load_level(user)
		if(error)
			to_chat(user, span_warning(spawned.rd_admin_load_failure_message(error)))
		else
			var/list/z_vals = spawned.footprint?.get_stack_z_values()
			to_chat(user, span_notice("Built '[spawned.name]' across z-levels [jointext(z_vals, ", ")]."))
