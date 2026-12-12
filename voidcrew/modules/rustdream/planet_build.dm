#define RD_TERRAIN_BATCH 32
// One strip of ordinary image receivers fits in a single synchronous bridge call.
#define RD_NATIVE_RECEIVER_BATCH 255

/// Replace the per-z view and discard queued removals which describe the old view.
/area/proc/rd_refresh_turfs(z_level)
	var/list/members = RD_CALL("rd_area_turfs")(src, z_level)
	if(!islist(members))
		return FALSE
	rd_set_z_turfs(z_level, members)
	return TRUE

/area/proc/rd_set_z_turfs(z_level, list/members)
	LISTASSERTLEN(turfs_by_zlevel, z_level, list())
	turfs_by_zlevel[z_level] = members
	if(length(turfs_to_uncontain_by_zlevel) >= z_level)
		turfs_to_uncontain_by_zlevel[z_level] = list()
		trim_trailing_empty_uncontain_lists()

/datum/rd_planet_plan/proc/record_ruin_bounds(list/bounds)
	if(site.z_value < bounds[MAP_MINZ] || site.z_value > bounds[MAP_MAXZ])
		return
	var/x1 = max(site.low_x, bounds[MAP_MINX])
	var/y1 = max(site.low_y, bounds[MAP_MINY])
	var/x2 = min(site.high_x, bounds[MAP_MAXX])
	var/y2 = min(site.high_y, bounds[MAP_MAXY])
	if(x1 <= x2 && y1 <= y2)
		ruin_turfs |= block(x1, y1, site.z_value, x2, y2, site.z_value)

/// Active band cursors by stringified handle -> list(z, x1, y1, x2, y2).
/// `rd_band_handle` remains nonzero whenever any band is open (used by world growth).
/datum/controller/master/var/rd_band_handle = 0
/datum/controller/master/var/list/rd_band_handles = list()
/// A broken engine cursor can refuse both closure paths. Other footprints can
/// still use the synchronous API, which does not acquire the shared cursor.
/datum/controller/master/var/rd_unclosed_band = 0

/datum/controller/master/proc/rd_register_band(handle, z, x1, y1, x2, y2)
	rd_band_handles["[handle]"] = list(z, x1, y1, x2, y2)
	rd_band_handle = handle

/datum/controller/master/proc/rd_unregister_band(handle)
	rd_band_handles -= "[handle]"
	rd_band_handle = length(rd_band_handles) ? text2num(rd_band_handles[1]) : 0

/datum/controller/master/proc/rd_band_blocked(z, x1, y1, x2, y2)
	if(!length(rd_band_handles))
		return FALSE
	if(!rd_has("level_commit_concurrent"))
		return TRUE
	for(var/key as anything in rd_band_handles)
		var/list/box = rd_band_handles[key]
		if(box[1] == z && box[2] <= x2 && x1 <= box[4] && box[3] <= y2 && y1 <= box[5])
			return TRUE
	return FALSE

#ifdef RUSTDREAM_BENCH
/// Keep the second full lifecycle on the synchronous APIs for the local comparison.
/obj/structure/overmap/planet/var/rd_bench_one_shot = FALSE
#endif

/datum/rd_planet_plan/proc/can_use_level_bands(datum/map_footprint/layer)
#ifdef RUSTDREAM_BENCH
	var/obj/structure/overmap/planet/owner = layer.owner
	if(istype(owner) && owner.rd_bench_one_shot)
		return FALSE
#endif
	return !Master.rd_unclosed_band && rd_has("level_commit_bands")

/datum/rd_planet_plan/proc/commit_terrain_bands(depth, datum/map_footprint/layer, list/areas, list/options, list/parked = null, turf/holding = null)
	var/own_parked = !islist(parked)
	if(own_parked)
		parked = list()
		holding = rd_pick_nonphysical_holding_turf(layer.z_value, layer.low_x, layer.low_y, layer.high_x, layer.high_y, site?.get_stack_z_values())
	if(!rd_park_nonphysical_occupants(layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height(), parked, holding))
		if(own_parked)
			rd_restore_nonphysical_occupants(parked, holding)
		substrate_refused(layer, locate(layer.low_x, layer.low_y, layer.z_value), "non-physical occupant could not be parked")
		return FALSE
	var/area/basic_area = GLOB.areas_by_type[world.area]
	var/handle
	var/edge_smooth = rd_has("level_edge_smooth")
	try
		if(options)
			handle = edge_smooth \
				? RD_CALL("rd_level_commit_begin")(job, depth, layer.z_value, layer.low_x, layer.low_y, areas, /turf/open/space/basic, basic_area, options, TRUE) \
				: RD_CALL("rd_level_commit_begin")(job, depth, layer.z_value, layer.low_x, layer.low_y, areas, /turf/open/space/basic, basic_area, options)
		else if(layer.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET && rd_has("level_commit_bands", 2))
			handle = edge_smooth \
				? RD_CALL("rd_level_commit_begin")(job, depth, layer.z_value, layer.low_x, layer.low_y, areas, /turf/open/space/basic, basic_area, /turf/open, TRUE) \
				: RD_CALL("rd_level_commit_begin")(job, depth, layer.z_value, layer.low_x, layer.low_y, areas, /turf/open/space/basic, basic_area, /turf/open)
		else if(edge_smooth)
			handle = RD_CALL("rd_level_commit_begin")(job, depth, layer.z_value, layer.low_x, layer.low_y, areas, /turf/open/space/basic, basic_area, null, TRUE)
		else
			handle = RD_CALL("rd_level_commit_begin")(job, depth, layer.z_value, layer.low_x, layer.low_y, areas, /turf/open/space/basic, basic_area)
	catch(var/exception/begin_error)
		log_mapping("Could not begin terrain band on z[layer.z_value]: [begin_error]")
	if(!handle)
		if(own_parked)
			rd_restore_nonphysical_occupants(parked, holding)
		return FALSE
	Master.rd_register_band(handle, layer.z_value, layer.low_x, layer.low_y, layer.high_x, layer.high_y)
	var/turf/conflict
	var/draining = FALSE
	var/list/receipt
#ifdef RUSTDREAM_BENCH
	var/bands = 0
	var/max_band_ms = 0
	var/start_tick = world.time
#endif
	while(!receipt)
		try
			check_budget(2)
			if(!build_owner_valid() || !check_substrate_bounds(layer))
				throw EXCEPTION("Lost claimed terrain during band commit")
#ifdef RUSTDREAM_BENCH
			var/start = TICK_USAGE_REAL
#endif
			var/list/step = rd_has("level_commit_bulk") ? RD_CALL("rd_level_band")(handle, layer.get_height(), 2000, TRUE) : RD_CALL("rd_level_band")(handle, 8, 2000)
#ifdef RUSTDREAM_BENCH
			max_band_ms = max(max_band_ms, (TICK_USAGE_REAL - start) * world.tick_lag)
			if(SSrustdream_bench?.response_phase)
				SSrustdream_bench.response_band_ms += (TICK_USAGE_REAL - start) * world.tick_lag
				SSrustdream_bench.response_bands++
			bands++
#endif
			if(!conflict && length(step["conflicts"]))
				conflict = step["conflicts"][1]
				throw EXCEPTION("Substrate changed during banded terrain commit")
			if(step["done"])
				receipt = RD_CALL("rd_level_finish")(handle)
				if(!islist(receipt))
					throw EXCEPTION("Missing banded terrain receipt")
		catch(var/exception/error)
			if(draining)
				// Neither cancel nor finish was possible. Protect the affected lease
				// and its live areas. An engine-level failure must not block peer builds.
				Master.rd_unclosed_band = handle
				Master.rd_unregister_band(handle)
				site.rd_failed_at = conflict
				site.rd_unclosed_band_z = layer.z_value
				log_mapping("Unclosed terrain band [handle] on z[layer.z_value]: [error.desc]")
				if(own_parked)
					rd_restore_nonphysical_occupants(parked, holding)
				return FALSE
			// Park any non-physical occupant that entered mid-band so cancellation can reset cleanly.
			rd_park_nonphysical_occupants(layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height(), parked, holding)
			try
				RD_CALL("rd_level_cancel")(handle)
			catch(var/exception/cancel_error)
				// A movable on an already published span can refuse cancellation.
				// Finish the cursor without touching skipped cells; retain this layer.
				draining = TRUE
				if(!conflict)
					conflict = locate(layer.low_x, layer.low_y, layer.z_value)
				log_mapping("Partial stack on z[layer.z_value] could not reset: [cancel_error.desc]")
				continue
			Master.rd_unregister_band(handle)
			if(conflict)
				if(own_parked)
					rd_restore_nonphysical_occupants(parked, holding)
				return null // Re-admit after a successful cancel.
			if(own_parked)
				rd_restore_nonphysical_occupants(parked, holding)
			log_mapping("Terrain band on z[layer.z_value] declined: [error]")
			return FALSE
	Master.rd_unregister_band(handle)
	if(islist(receipt["area_lists"]))
		publish_banded_areas(receipt, layer.z_value)
#ifdef RUSTDREAM_BENCH
	WRITE_LOG(GLOB.worldgen_log, "RD_LEVEL_BANDS op=commit z=[layer.z_value] calls=[bands] max_ms=[max_band_ms] ticks=[1 + (world.time - start_tick) / world.tick_lag] conflicts=[!!conflict]")
#endif
	if(draining)
		site.rd_failed_at = conflict
		if(!refused_detail && conflict)
			var/atom/movable/blocker = rd_first_physical_occupant(conflict.contents)
			substrate_refused(layer, conflict, blocker ? "movable [blocker.type]" : "substrate changed during banded terrain commit")
		receipt["preserved_partial"] = TRUE
	else
		restore_stack_light_links(layer)
	if(own_parked)
		rd_restore_nonphysical_occupants(parked, holding)
	return receipt

/// Whole-plane native release drops the retired plane's stack topology in the
/// engine so the release certificate can verify zero stale links. Re-register
/// every stack level's links on reuse across banded, recipe, table, and
/// one-shot commits (including 255x255 whole-level stacks after a 510x510 grow).
/datum/rd_planet_plan/proc/restore_stack_light_links(datum/map_footprint/layer)
	if(!SSlighting.rd_native || !layer)
		return
	var/list/stack_zs = SSmapping.z_level_to_stack[layer.z_value]
	if(length(stack_zs) <= 1 && !(layer.low_x == 1 && layer.low_y == 1 && layer.high_x == world.maxx && layer.high_y == world.maxy))
		return
	for(var/stack_z in stack_zs)
		SSmapping.rd_light_stack(stack_z)
		// On v2 an install keeps external shafts and the stack registration live.
		if(!SSlighting.rd_terrain_lighting_v2)
			addtimer(CALLBACK(SSmapping, TYPE_PROC_REF(/datum/controller/subsystem/mapping, rd_refresh_level_links), stack_z), 0, TIMER_UNIQUE)

/datum/rd_planet_plan/proc/commit_terrain_level(depth, datum/map_footprint/layer, list/areas, list/parked = null, turf/holding = null)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("terrain_commit_native")
#endif
	var/own_parked = !islist(parked)
	if(own_parked)
		parked = list()
		holding = rd_pick_nonphysical_holding_turf(layer.z_value, layer.low_x, layer.low_y, layer.high_x, layer.high_y, site?.get_stack_z_values())
	var/list/receipt = commit_claimed_terrain(depth, layer, areas, parked, holding)
	if(own_parked)
		rd_restore_nonphysical_occupants(parked, holding)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("terrain_commit_native")
#endif
	if(!islist(receipt))
		return null
	LAZYREMOVE(substrate_watches, layer)
	rd_restore_substrate_corners(substrate_corners?[layer])
	LAZYREMOVE(substrate_corners, layer)
	// Source references have no generation-checked cursor. Use the rolled state
	// while the placement is current, before this depth can yield to ChangeTurf.
#ifdef RUSTDREAM_BENCH
	var/start = rustg_time_milliseconds("bench_build")
	SSrustdream_bench?.wp244_phase_begin("terrain_sources")
#endif
	if(receipt)
		restore_stack_light_links(layer)
	var/list/source_rows = SSlighting.rd_native && islist(receipt?["lighting_tiles"]) ? list() : null
	for(var/turf/open/misc/asteroid/basalt/source as anything in receipt?["source_tiles"])
		source.set_basalt_light(source_rows)
		if(length(source_rows) == RD_TERRAIN_BATCH)
			rd_publish_terrain_sources(source_rows)
			source_rows.Cut()
		// The first v3 registry predates the separate lighting receipt.
		if(!islist(receipt["lighting_tiles"]))
			rd_build_terrain_light(source, FALSE)
	if(length(source_rows))
		rd_publish_terrain_sources(source_rows)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("terrain_sources")
	if(receipt)
		receipt["source_ms"] = rustg_time_milliseconds("bench_build") - start
#endif
	return receipt

/datum/rd_planet_plan/proc/commit_claimed_terrain(depth, datum/map_footprint/layer, list/areas, list/parked, turf/holding)
	var/list/receipt
	if((((stack_levels > 1 || layer.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET) && layer.is_whole_level()) || use_playing_budget()) && can_use_level_bands(layer) && !length(substrate_watches?[layer]) && !length(substrate_corners?[layer]))
		receipt = commit_terrain_bands(depth, layer, areas, null, parked, holding)
#ifdef RUSTDREAM_BENCH
		if(islist(receipt))
			receipt["wp250_used_bands"] = TRUE
#endif
		if(!islist(receipt) && !isnull(receipt))
			return null
		if(!receipt)
			if(!prepare_dense_substrate(layer))
				site.rd_failed_at = refused_at
				return null
			if(!claim_stack_commit_tick(layer.is_whole_level() ? RD_PLANET_FULL_INSTALL_RESERVE_MS : RD_PLANET_NATIVE_RESERVE_MS, layer, FALSE))
				return null
			if(!can_replace_stack_layer(layer))
				site.rd_failed_at = refused_at
				return null
	if(!receipt)
		if(!rd_park_nonphysical_occupants(layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height(), parked, holding))
			substrate_refused(layer, locate(layer.low_x, layer.low_y, layer.z_value), "non-physical occupant could not be parked")
			return null
		var/list/watches = substrate_watches?[layer]
		rd_set_substrate_watches(watches, TRUE)
		try
			receipt = rd_has("level_edge_smooth") \
				? RD_CALL("rd_level_commit")(job, depth, layer.z_value, layer.low_x, layer.low_y, areas, null, null, null, TRUE) \
				: RD_CALL("rd_level_commit")(job, depth, layer.z_value, layer.low_x, layer.low_y, areas)
		catch(var/exception/commit_error)
			log_mapping("Terrain commit on z[layer.z_value] declined: [commit_error]")
		rd_set_substrate_watches(watches, FALSE)
	return receipt

/// On a new single-level planet, the gutter is virgin space in the same area
/// before and after replacement. Keep the ordinary swap for any live state.
/datum/space_level/proc/rd_install_cordon_strip(list/strip, datum/rd_planet_plan/plan)
	var/x1 = strip[1]
	var/y1 = strip[2]
	var/w = strip[3] - x1 + 1
	var/h = strip[4] - y1 + 1
	// Bound the non-yielding validate/publish step to one ordinary lattice strip.
	if(w * h > 1536 || !istype(plan) || SSatoms.initialized != INITIALIZATION_INNEW_REGULAR || GLOB.use_preloader)
		return FALSE
	if(GET_Z_PLANE_OFFSET(z_value) || GET_LOWEST_STACK_OFFSET(z_value) || length(SSmapping.z_level_to_stack[z_value]) > 1)
		return FALSE
	plan.check_budget()
	var/turf/first = locate(x1, y1, z_value)
	var/area/ground = first.loc
	if(ground.type != /area/space || ground._listen_lookup?[COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON] || SSdcs._listen_lookup?[COMSIG_GLOB_ATOM_AFTER_POST_INIT])
		return FALSE
	if(length(RD_CALL("rd_region_touched")(z_value, x1, y1, w, h)) || length(RD_CALL("rd_region_contents")(z_value, x1, y1, w, h)))
		return FALSE
	var/list/strip_turfs = block(first, locate(strip[3], strip[4], z_value))
	for(var/turf/tile as anything in strip_turfs)
		if(tile.type != /turf/open/space/basic || tile.loc != ground)
			return FALSE
	// Release installs an arbitrary turf prototype in an empty rectangle. All
	// cells keep their original area and its membership index.
	RD_CALL("rd_level_release")(z_value, x1, y1, w, h, /turf/cordon, ground)
	for(var/turf/cordon/tile as anything in strip_turfs)
		tile.flags_1 |= INITIALIZED_1
		tile.turf_flags |= NO_RUINS
		tile.directional_opacity = ALL_CARDINALS
		if(!ground.area_has_base_lighting)
			tile.add_overlay(GLOB.starlight_overlays[GET_TURF_PLANE_OFFSET(tile) + 1])
	return TRUE

/datum/rd_planet_plan/proc/install_committed_terrain()
	var/z_level = site.z_value
	var/list/receipt
	var/list/parked = list()
	var/turf/holding = rd_pick_nonphysical_holding_turf(z_level, site.low_x, site.low_y, site.high_x, site.high_y, site.get_stack_z_values())
	receipt = commit_terrain_level(1, site, list(surface, cave), parked, holding)
	if(!islist(receipt))
		rd_restore_nonphysical_occupants(parked, holding)
		for(var/area/region as anything in list(cave, surface))
			if(region && !RD_CALL("rd_area_turf_count")(region, z_level))
				qdel(region)
		return FALSE
	committed_areas = receipt["area_tiles"]
	ruin_turfs = list()
	var/published = publish_committed_areas(receipt, z_level)
	rd_restore_nonphysical_occupants(parked, holding)
	if(!published)
		return FALSE
	if(!committed_areas[cave])
		QDEL_NULL(cave)
	info = RD_CALL("rd_planet_info")(job)
	if(!islist(info))
		return FALSE
	GLOB.rd_initializing_planets |= src
	var/initialized = initialize_committed_turfs(receipt, site, surface, cave)
	finish_terrain_smoothing()
	return initialized

/datum/rd_planet_plan/proc/publish_committed_areas(list/receipt, z_level)
	if(receipt["areas_published"])
		return TRUE
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("terrain_publish_areas")
#endif
	for(var/area/previous as anything in receipt["previous_areas"])
		if(stack_levels > 1 || size == PLANET_LARGE_SIZE || use_playing_budget())
			check_budget()
			if(!build_owner_valid())
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("terrain_publish_areas")
#endif
				return FALSE
		if(!previous.rd_refresh_turfs(z_level))
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("terrain_publish_areas")
#endif
			return FALSE
	for(var/area/region as anything in receipt["area_tiles"])
		if(stack_levels > 1 || size == PLANET_LARGE_SIZE || use_playing_budget())
			check_budget()
			if(!build_owner_valid())
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("terrain_publish_areas")
#endif
				return FALSE
		if(!region.rd_refresh_turfs(z_level))
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("terrain_publish_areas")
#endif
			return FALSE
		region.reg_in_areas_in_z()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("terrain_publish_areas")
#endif
	return TRUE

/// The watch spans the full physical plane. Finish omits these lists if a
/// coordinate changed between bands. Publish all pointers before callbacks or
/// yields, preserving live change_area() bookkeeping from here onward.
/datum/rd_planet_plan/proc/publish_banded_areas(list/receipt, z_level)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("terrain_publish_areas")
#endif
	var/list/views = receipt["area_lists"]
	for(var/area/previous as anything in receipt["previous_areas"])
		if(!views[previous])
			previous.rd_set_z_turfs(z_level, list())
	for(var/area/region as anything in views)
		region.rd_set_z_turfs(z_level, views[region])
	var/list/counts = receipt["area_type_counts"]
	for(var/area/overmap_encounter/planetoid/region as anything in views)
		if(!region.outdoors && length(region.get_zlevel_turf_lists()) == 1)
			region.rd_install_open_count = counts[region]
		region.reg_in_areas_in_z()
		region.rd_install_open_count = null
	receipt["areas_published"] = TRUE
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("terrain_publish_areas")
#endif

/area/overmap_encounter/planetoid/var/rd_install_open_count
/area/overmap_encounter/planetoid/var/rd_defer_areasize = 0
/area/overmap_encounter/planetoid/var/rd_areasize_dirty = FALSE
/area/overmap_encounter/planetoid/var/rd_beauty_dirty = FALSE

/area/overmap_encounter/planetoid/update_areasize()
	if(isnull(rd_install_open_count))
		if(outdoors)
			return FALSE
		if(rd_defer_areasize > 0)
			rd_areasize_dirty = TRUE
			return
		rd_areasize_dirty = FALSE
		if(rd_has("level_area_lists"))
			areasize = RD_CALL("rd_area_count_type")(get_zlevel_turf_lists(), /turf/open)
			return
		return ..()
	rd_areasize_dirty = FALSE
	areasize = rd_install_open_count
	rd_install_open_count = null

/area/overmap_encounter/planetoid/update_beauty()
	if(rd_defer_areasize > 0 && !outdoors)
		rd_beauty_dirty = TRUE
		return FALSE
	rd_beauty_dirty = FALSE
	return ..()

/area/overmap_encounter/planetoid/proc/rd_flush_deferred_areasize()
	if(rd_defer_areasize > 0)
		rd_defer_areasize--
	if(rd_defer_areasize > 0)
		return
	var/need_beauty = rd_beauty_dirty
	if(rd_areasize_dirty)
		update_areasize()
		need_beauty = TRUE
	if(need_beauty)
		update_beauty()

/datum/rd_planet_plan/var/list/deferred_areasize_areas

/datum/rd_planet_plan/proc/begin_deferred_areasize(list/extra_areas)
	if(deferred_areasize_areas)
		return
	var/list/candidates = list()
	if(surface)
		candidates[surface] = TRUE
	if(cave)
		candidates[cave] = TRUE
	for(var/area/region as anything in committed_areas)
		candidates[region] = TRUE
	for(var/area/region as anything in stack_population_areas)
		candidates[region] = TRUE
	for(var/area/region as anything in extra_areas)
		candidates[region] = TRUE
	var/list/held
	for(var/area/overmap_encounter/planetoid/region in candidates)
		if(QDELETED(region) || region.outdoors)
			continue
		region.rd_defer_areasize++
		LAZYADD(held, region)
	deferred_areasize_areas = held

/datum/rd_planet_plan/proc/finish_deferred_areasize()
	var/list/held = deferred_areasize_areas
	deferred_areasize_areas = null
	for(var/area/overmap_encounter/planetoid/region as anything in held)
		if(!QDELETED(region))
			region.rd_flush_deferred_areasize()

/datum/rd_planet_plan/var/needs_terrain_bleed = FALSE
/datum/rd_planet_plan/var/worker_rolled_ore = TRUE
/// All depths share one forward-only cursor. Choose its mode once per placement.
/proc/rd_keep_area_members(list/members, list/departures)
	return RD_CALL("rd_area_keep_members")(members, departures)

/turf/open/lava/proc/rd_surrounded_by_lava()
	return RD_CALL("rd_region_all_type")(z, x - 1, y - 1, 3, 3, /turf/open/lava)

/datum/rd_planet_plan/var/use_terrain_light_cursor
#ifdef RUSTDREAM_BENCH
/datum/rd_planet_plan/var/receiver_wait_ms = 0
#endif

/datum/rd_planet_plan/proc/initialize_committed_turfs(list/receipt, datum/map_footprint/layer, area/overmap_encounter/planetoid/layer_surface, area/overmap_encounter/planetoid/layer_cave, depth = 1)
	var/list/eager = receipt["eager_tiles"]
	var/z_level = layer.z_value
	var/plane_offset = GET_Z_PLANE_OFFSET(z_level)
	var/unstacked = !plane_offset && !GET_LOWEST_STACK_OFFSET(z_level) && length(SSmapping.z_level_to_stack[z_level]) <= 1
	var/wide_rivers = unstacked && layer.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET
	var/v3_images = rd_has("level_image", 3)
	var/supported_plane = unstacked || rd_has("level_stack")
	var/use_local_rows = unstacked && !v3_images
	// An authored generator queues its own air rebuilds in placement order.
	var/ordinary_air = receipt["ordinary_air"]
	var/native_air = !ordinary_air && supported_plane && rd_has("level_air") && islist(receipt["air_boundary"])
	var/list/air_tiles = native_air ? list() : null
	var/list/area_tiles = receipt["area_tiles"]
	var/ambient_surface = layer_surface?.ambient_lighting && !layer_surface.static_lighting && layer_surface.base_lighting_alpha
	var/cave_only = length(area_tiles) && layer_cave?.static_lighting && !layer_cave.ambient_lighting && area_tiles[layer_cave]
	if(cave_only && length(area_tiles) > 1)
		for(var/area/region as anything in area_tiles)
			if(!region.static_lighting || region.ambient_lighting)
				cave_only = FALSE
				break
	var/planned_light = supported_plane && ((ambient_surface && !isnull(info["bleed"])) || cave_only)
	for(var/path as anything in info["turf_types"])
		if(ispath(path, /turf/open/space))
			planned_light = FALSE
			break
#ifdef RUSTDREAM_BENCH
	var/start = rustg_time_milliseconds("bench_build")
	var/local_images = 0
	var/init_calls = 0
	var/direct_air = 0
	var/active_ms = 0
#endif
	// A fresh substrate has no turf listeners. Area and global observers can
	// still see InitAtom completion, including on cells initialized by the engine.
	for(var/area/region as anything in area_tiles)
		if(!region._listen_lookup?[COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON] && !SSdcs._listen_lookup?[COMSIG_GLOB_ATOM_AFTER_POST_INIT])
			continue
		for(var/turf/tile as anything in region.get_turfs_by_zlevel(z_level))
			if((tile.flags_1 & INITIALIZED_1) && layer.contains_turf(tile) && tile.loc == region)
				rd_signal_initialized_turf(tile)
			check_budget()
			if(!build_owner_valid())
				return FALSE
#ifdef RUSTDREAM_BENCH
	var/slice_start = rustg_time_milliseconds("bench_build")
	SSrustdream_bench?.wp244_phase_begin("terrain_eager_init")
	var/wp244_prev_tag = SSrustdream_bench?.wp244_init_tag
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "terrain_eager"
#endif
	var/list/rows = list()
	var/list/eager_receivers = SSlighting.rd_native && planned_light ? list() : null
	var/list/reviewed = SSrd_planet_tiles.eager_image_classes
	var/list/simple_air = SSrd_planet_tiles.horizontal_air_classes
	var/atmosphere = layer_surface?.planet_environment?.atmosphere || layer_cave?.planet_environment?.atmosphere
	for(var/turf/tile as anything in eager)
		// A callback or a budget yield can replace a later eager coordinate.
		// ChangeTurf owns initialization, air and lighting of its replacement.
		if((tile.flags_1 & INITIALIZED_1) || !area_tiles[tile.loc])
			check_budget()
			if(!build_owner_valid())
#ifdef RUSTDREAM_BENCH
				if(SSrustdream_bench?.wp244_active)
					SSrustdream_bench.wp244_init_tag = wp244_prev_tag
				SSrustdream_bench?.wp244_phase_end("terrain_eager_init")
#endif
				return FALSE
			continue
		var/interior = tile.x > layer.low_x && tile.x < layer.high_x && tile.y > layer.low_y && tile.y < layer.high_y
		var/datum/rd_local_turf_image/row
		// The worker's border mask cannot describe a neighboring tenant. A turf
		// already queued by a live change must also smooth against live neighbors.
		if(use_local_rows && interior && reviewed[tile.type] && !(tile.smoothing_flags & SMOOTH_QUEUED) && !length(tile.contents) && !tile._listen_lookup && !tile.requires_activation)
			row = rows[tile.type]
			if(!row)
				row = new(tile.type, atmosphere)
				rows[tile.type] = row
		if(row && (!isopenturf(tile) || row.air))
			row.install(tile)
#ifdef RUSTDREAM_BENCH
			local_images++
#endif
		else
			var/hints = (worker_rolled_ore ? RD_INSTALL_WORKER_ORE : NONE) | RD_INSTALL_REGION_LIGHT
			if(unstacked && interior && tile.type == /turf/open/lava/smooth/lava_land_surface/planetary && !(tile.smoothing_flags & SMOOTH_QUEUED))
				hints |= RD_INSTALL_BAKED_JUNCTION
			if(wide_rivers && (tile.type == /turf/open/lava/smooth/lava_land_surface/planetary || tile.type == /turf/open/lava/plasma/planetary))
				hints |= RD_INSTALL_WIDE_RIVER
			rd_install_turf(tile, hints)
#ifdef RUSTDREAM_BENCH
			init_calls++
#endif
		if(!ordinary_air && isopenturf(tile) && SSair.initialized)
			if(native_air)
				air_tiles += tile
			else if(!unstacked || !interior || !rd_connect_planet_air(tile, simple_air))
				CALCULATE_ADJACENT_TURFS(tile, NORMAL_TURF)
#ifdef RUSTDREAM_BENCH
			else
				direct_air++
#endif
		var/area/ground = tile.loc
		// Physical world edges have no exterior neighbor turfs to wake via rd_light_neighbors.
		var/light_interior = (tile.x > layer.low_x || layer.low_x == 1) && (tile.x < layer.high_x || layer.high_x == world.maxx) && (tile.y > layer.low_y || layer.low_y == 1) && (tile.y < layer.high_y || layer.high_y == world.maxy)
		var/planned_interior = planned_light && light_interior && (cave_only ? area_tiles[ground] : (ground == layer_surface || ground == layer_cave))
		if(eager_receivers && planned_interior)
			eager_receivers += tile
		else
			rd_build_terrain_light(tile, planned_interior)
		// Only the eager rows still owe ChangeTurf's lower-plane area overlay.
		if(plane_offset && length(ground.lighting_effects) > plane_offset)
			tile.luminosity = 1
			tile.add_overlay(ground.lighting_effects[plane_offset + 1])
		if(RD_BUDGET_DUE(src) || (legacy_ruin_budget && Master.map_loading))
#ifdef RUSTDREAM_BENCH
			active_ms += rustg_time_milliseconds("bench_build") - slice_start
#endif
			yield_budget()
			if(!build_owner_valid())
#ifdef RUSTDREAM_BENCH
				if(SSrustdream_bench?.wp244_active)
					SSrustdream_bench.wp244_init_tag = wp244_prev_tag
				SSrustdream_bench?.wp244_phase_end("terrain_eager_init")
#endif
				return FALSE
#ifdef RUSTDREAM_BENCH
			slice_start = rustg_time_milliseconds("bench_build")
	var/eager_end = rustg_time_milliseconds("bench_build")
	active_ms += eager_end - slice_start
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = wp244_prev_tag
	SSrustdream_bench?.wp244_phase_end("terrain_eager_init")
#endif
#ifdef RUSTDREAM_BENCH
	receiver_wait_ms = 0
	SSrustdream_bench?.wp244_phase_begin("terrain_lighting")
#endif
	var/receiver_batch = SSlighting.rd_terrain_lighting_v2 ? RD_NATIVE_RECEIVER_BATCH : RD_TERRAIN_BATCH
	for(var/offset = 1; offset <= length(eager_receivers); offset += receiver_batch)
		check_receiver_budget()
		if(!build_owner_valid())
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("terrain_lighting")
#endif
			return FALSE
		var/batch_end = min(offset + receiver_batch, length(eager_receivers) + 1)
		rd_publish_terrain_receivers(eager_receivers.Copy(offset, batch_end), layer, area_tiles)
	var/list/lighting = receipt["lighting_tiles"]
	receipt["lighting_built"] = install_image_lighting(lighting, layer, area_tiles, planned_light, depth)
	if(isnull(receipt["lighting_built"]))
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("terrain_lighting")
#endif
		return FALSE
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("terrain_lighting")
	var/light_end = rustg_time_milliseconds("bench_build")
	SSrustdream_bench?.wp244_phase_begin("terrain_air")
#endif
	var/rejected_count = 0
	if(!ordinary_air && SSair.initialized)
		for(var/list/candidates as anything in list(air_tiles, receipt["air_boundary"]))
			var/rejected = finish_terrain_air(candidates, layer, depth, native_air)
			if(isnull(rejected))
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("terrain_air")
#endif
				return FALSE
			rejected_count += rejected
	receipt["air_rejected"] = rejected_count
	receipt["air_finished"] = native_air && SSair.initialized ? length(air_tiles) + length(receipt["air_boundary"]) - rejected_count : 0
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("terrain_air")
	var/air_end = rustg_time_milliseconds("bench_build")
	SSrustdream_bench?.wp244_phase_begin("terrain_bleed")
#endif
	if(planned_light && ambient_surface && area_tiles[layer_surface] && SSlighting.initialized)
		needs_terrain_bleed = TRUE
	if(depth == stack_levels && needs_terrain_bleed && !install_terrain_bleed())
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("terrain_bleed")
#endif
		return FALSE
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("terrain_bleed")
	var/end = rustg_time_milliseconds("bench_build")
	WRITE_LOG(GLOB.worldgen_log, "RD_LEVEL_COMMIT tiles=[receipt["tiles"]] eager=[length(eager)] local_images=[local_images] init_atom=[init_calls] direct_air=[direct_air]" + \
		" convert_ms=[receipt["convert_ms"]] install_ms=[receipt["ms"]] eager_wall_ms=[eager_end-start] eager_active_ms=[active_ms] depth=[depth] images=[receipt["tiles"]-length(eager)]" + \
		" lighting_candidates=[length(lighting)] lighting_only=[receipt["lighting_built"]] sources=[length(receipt["source_tiles"])] air_boundary=[length(receipt["air_boundary"])]" + \
		" native_air=[receipt["air_finished"]] air_rejected=[rejected_count] source_ms=[receipt["source_ms"]] lighting_wall_ms=[light_end-eager_end] lighting_active_ms=[light_end-eager_end-receiver_wait_ms] lighting_wait_ms=[receiver_wait_ms] air_wall_ms=[air_end-light_end] bleed_wall_ms=[end-air_end]")
	WRITE_LOG(GLOB.worldgen_log, "RD_LIGHT_PHASES depth=[depth] terrain_holders=[SSlighting.rd_terrain_holders] holder_ms=[SSlighting.rd_terrain_holder_ms] region_plans=[SSrustdream_bench.terrain_receiver_runs] legacy_masks=[legacy_masks_installed] region_ms=[SSlighting.rd_receiver_run_ms] drain_rows=[SSlighting.rd_render_rows] render_ms=[SSlighting.rd_render_ms]")
	if(SSrustdream_bench?.wp244_active)
		var/list/prep = SSrustdream_bench.wp250_depth_prep?["[depth]"]
		SSrustdream_bench.wp250_depth_routes += list(list(
			"depth" = depth,
			"z" = z_level,
			"width" = layer.get_width(),
			"height" = layer.get_height(),
			"tiles" = receipt["tiles"],
			"used_bands" = !!receipt["wp250_used_bands"],
			"prepared_wash" = prep ? !!prep["prepared_wash"] : null,
			"images" = receipt["tiles"] - length(eager),
			"eager" = length(eager),
			"local_images" = local_images,
			"init_calls" = init_calls,
			"planned_light" = !!planned_light,
			"cave_only" = !!cave_only,
			"ambient_surface" = !!ambient_surface,
			"bulk_receivers" = !!SSrustdream_bench.wp250_last_bulk_receivers,
			"unregistered_light" = !!SSrustdream_bench.wp250_last_unregistered,
			"lighting_candidates" = length(lighting),
			"lighting_built" = receipt["lighting_built"],
			"sources" = length(receipt["source_tiles"]),
			"ordinary_air" = !!ordinary_air,
			"native_air" = !!native_air,
			"air_boundary" = length(receipt["air_boundary"]),
			"air_finished" = receipt["air_finished"],
			"air_rejected" = rejected_count,
			"convert_ms" = receipt["convert_ms"],
			"install_ms" = receipt["ms"],
			"eager_active_ms" = round(active_ms, 0.01),
			"eager_wall_ms" = round(eager_end - start, 0.01),
			"lighting_active_ms" = round(light_end - eager_end - receiver_wait_ms, 0.01),
			"lighting_wall_ms" = round(light_end - eager_end, 0.01),
			"air_wall_ms" = round(air_end - light_end, 0.01),
			"bleed_wall_ms" = round(end - air_end, 0.01),
		))
#endif
	return TRUE

/// Only actual waits need a timestamp.
/datum/rd_planet_plan/proc/check_receiver_budget()
	if(!budget_due() && !(legacy_ruin_budget && Master.map_loading))
		return
#ifdef RUSTDREAM_BENCH
	var/before = rustg_time_milliseconds("bench_build")
#endif
	yield_budget()
#ifdef RUSTDREAM_BENCH
	receiver_wait_ms += rustg_time_milliseconds("bench_build") - before
#endif

/// The cursor visits depths in commit order and charges for inspected entries,
/// including already-lit or replaced turfs. Never yield inside a claimed batch.
/datum/rd_planet_plan/proc/install_image_lighting(list/lighting, datum/map_footprint/layer, list/areas, planned_light, depth = 1)
	var/built = 0
	if(!length(lighting))
		return built
	if(isnull(use_terrain_light_cursor))
		use_terrain_light_cursor = rd_has("level_lighting")
	var/bulk_eligible = SSlighting.rd_terrain_lighting_v2 && SSlighting.rd_renderer_owned && planned_light
	if(bulk_eligible && SSlighting.initialized && rd_has("lighting") && rd_has("level_lighting_bulk"))
		var/bulk_done = FALSE
		while(!bulk_done)
			check_receiver_budget()
			if(!build_owner_valid())
				return null
			var/list/step = rd_has("level_lighting_openings") \
				? RD_CALL("rd_light_install_level")(job, depth, layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height(), /datum/lighting_object, GLOB.default_lighting_underlays_by_z[layer.z_value], areas, AMBIENT_BLEED_RANGE, 2000, TRUE) \
				: RD_CALL("rd_light_install_level")(job, depth, layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height(), /datum/lighting_object, GLOB.default_lighting_underlays_by_z[layer.z_value], areas, AMBIENT_BLEED_RANGE, 2000)
			if(!islist(step))
				break
			for(var/turf/tile as anything in step["visibility_changed"])
				tile.rd_dirty_overlay_cell()
			for(var/turf/tile as anything in step["fallback_interior"])
				built += rd_build_terrain_light(tile, TRUE)
			for(var/turf/tile as anything in step["fallback_border"])
				built += rd_build_terrain_light(tile, FALSE)
			built += step["accepted"]
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench.terrain_receiver_runs++
			SSrustdream_bench.terrain_receiver_tiles += step["accepted"]
#endif
			bulk_done = !!step["done"]
		if(bulk_done)
			return built
	var/unregistered = use_terrain_light_cursor && bulk_eligible
	// Legacy mode installs real holders with private masks. It has no native receiver registry.
	var/legacy_batch = layer.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET && !SSlighting.rd_native && planned_light && use_terrain_light_cursor
	var/bulk_receivers = SSlighting.initialized && rd_has("lighting") && ((unregistered && rd_has("terrain_holder_batches")) || (legacy_batch && rd_has("legacy_terrain_holder_batches")))
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp250_last_bulk_receivers = !!bulk_receivers
		SSrustdream_bench.wp250_last_unregistered = !!unregistered
#endif
	var/batch_size = bulk_receivers ? 96 : (unregistered ? RD_NATIVE_RECEIVER_BATCH : RD_TERRAIN_BATCH)
	for(var/offset = 1; offset <= length(lighting); offset += batch_size)
		check_receiver_budget()
		if(!build_owner_valid())
			return null
		var/count = min(batch_size, length(lighting) - offset + 1)
		var/list/batch = use_terrain_light_cursor ? RD_CALL("rd_planet_take")(job, unregistered ? "lighting_unregistered" : "lighting", count) : lighting.Copy(offset, offset + count)
		if(bulk_receivers && length(batch))
			var/list/installed = RD_CALL("rd_light_terrain_batch")(layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height(), /datum/lighting_object, GLOB.default_lighting_underlays_by_z[layer.z_value], batch, areas, AMBIENT_BLEED_RANGE, SSlighting.rd_native)
			if(islist(installed))
				rd_finish_receiver_plan(installed)
				built += length(batch)
#ifdef RUSTDREAM_BENCH
				legacy_masks_installed += installed["legacy_installed"] || 0
				SSrustdream_bench.terrain_receiver_runs++
				SSrustdream_bench.terrain_receiver_tiles += length(batch)
#endif
				continue
		if(SSlighting.rd_native && planned_light)
			built += rd_publish_terrain_receivers(batch, layer, areas, unregistered)
			continue
		for(var/turf/tile as anything in batch)
			if(!use_terrain_light_cursor && (!(tile.flags_1 & INITIALIZED_1) || !areas[tile.loc]))
				continue
			var/light_interior = (tile.x > layer.low_x || layer.low_x == 1) && (tile.x < layer.high_x || layer.high_x == world.maxx) && (tile.y > layer.low_y || layer.low_y == 1) && (tile.y < layer.high_y || layer.high_y == world.maxy)
			built += rd_build_terrain_light(tile, planned_light && light_interior)
	return built

/// A cursor batch is in row-major order. Publish each contiguous interior run once.
/// No yield between checking the live tile, publishing the run and installing its masks.
/proc/rd_publish_terrain_receivers(list/batch, datum/map_footprint/layer, list/areas, unregistered = FALSE)
	if(!SSlighting.initialized)
		return 0
	var/list/run = list()
	var/turf/last
	var/built = 0
	for(var/turf/tile as anything in batch)
		if(!(tile.flags_1 & INITIALIZED_1) || !areas[tile.loc] || (!unregistered && ((SSlighting.rd_renderer_owned && tile.rd_light_receiver()) || tile.lighting_object)) || !tile.rd_wants_light_receiver())
			continue
		if((tile.x <= layer.low_x && layer.low_x > 1) || (tile.x >= layer.high_x && layer.high_x < world.maxx) || (tile.y <= layer.low_y && layer.low_y > 1) || (tile.y >= layer.high_y && layer.high_y < world.maxy))
			built += rd_build_terrain_light(tile, FALSE)
			continue
		if(SSlighting.rd_renderer_owned && (tile.rd_explicit_light_links || (tile.turf_flags & RESERVATION_TURF) || HAS_TRAIT(tile, TURF_Z_TRANSPARENT_TRAIT)))
			built += rd_build_terrain_light(tile, TRUE)
			continue
		if(last && (tile.y != last.y || tile.x != last.x + 1))
			rd_publish_receiver_run(run)
			run.Cut()
		run += tile
		last = tile
		built++
	if(length(run))
		rd_publish_receiver_run(run)
	return built

/proc/rd_publish_terrain_sources(list/rows)
	RD_CALL("rd_light_batch")(rows)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench.terrain_source_batches++
	SSrustdream_bench.terrain_source_rows += length(rows)
#endif

/proc/rd_publish_receiver_run(list/run)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench.terrain_receiver_runs++
	SSrustdream_bench.terrain_receiver_tiles += length(run)
#endif
	var/turf/first = run[1]
	if(SSlighting.rd_renderer_owned)
#ifdef RUSTDREAM_BENCH
		var/plan_start = TICK_USAGE_REAL
#endif
		var/list/plan
		if(SSlighting.rd_terrain_lighting_v2)
			plan = RD_CALL("rd_light_receiver_plan")(first.z, first.x, first.y, length(run), 1, /datum/lighting_object, GLOB.default_lighting_underlays_by_z[first.z], TRUE)
		else
			plan = RD_CALL("rd_light_receiver_plan")(first.z, first.x, first.y, length(run), 1, /datum/lighting_object, GLOB.default_lighting_underlays_by_z[first.z])
#ifdef RUSTDREAM_BENCH
		SSlighting.rd_receiver_run_ms += (TICK_USAGE_REAL - plan_start) * world.tick_lag
#endif
		rd_finish_receiver_plan(plan)
		return
	RD_CALL("rd_light_region")(first.z, first.x, first.y, length(run), 1, TRUE)
	for(var/turf/tile as anything in run)
		new /datum/lighting_object(tile, planned_interior = TRUE, registered = TRUE)

/proc/rd_finish_receiver_plan(list/plan)
	for(var/turf/tile as anything in plan["visibility_changed"])
		tile.rd_dirty_overlay_cell()
	for(var/turf/tile as anything in plan["rejected"])
		// A previous constructor may have installed a holder on another rejected tile.
		rd_build_terrain_light(tile, TRUE)

/// All eager endpoints on this depth are initialized. The bridge validates its
/// retained worker masks, both live ends and the supplied placement before publishing.
/datum/rd_planet_plan/proc/finish_terrain_air(list/candidates, datum/map_footprint/layer, depth, native_air)
	var/rejected_count = 0
	var/batch_size = native_air ? 128 : RD_TERRAIN_BATCH
	for(var/offset = 1; offset <= length(candidates); offset += batch_size)
		check_budget(2)
		if(!build_owner_valid())
			return null
		var/list/batch = candidates.Copy(offset, min(offset + batch_size, length(candidates) + 1))
		var/list/rejected = native_air ? RD_CALL("rd_level_finish_air")(job, depth, layer.z_value, layer.low_x, layer.low_y, batch) : batch
		for(var/turf/tile as anything in rejected)
			CALCULATE_ADJACENT_TURFS(tile, NORMAL_TURF)
		rejected_count += length(rejected)
	return rejected_count

/proc/rd_build_terrain_light(turf/tile, planned_interior)
	if(!SSlighting.initialized || tile.space_lit || tile.lighting_object)
		return FALSE
	var/area/ground = tile.loc
	if(!ground.static_lighting && (!ground.ambient_lighting || tile.skips_lighting_object()))
		return FALSE
#ifdef RUSTDREAM_BENCH
	var/build_start = TICK_USAGE_REAL
#endif
	if(planned_interior)
		new /datum/lighting_object(tile, planned_interior = TRUE)
	else
		tile.lighting_build_overlay()
#ifdef RUSTDREAM_BENCH
	SSlighting.rd_terrain_holders++
	SSlighting.rd_terrain_holder_ms += (TICK_USAGE_REAL - build_start) * world.tick_lag
#endif
	return TRUE

#undef RD_NATIVE_RECEIVER_BATCH
#undef RD_TERRAIN_BATCH

/// The worker lists each surface tile adjoining a cave once. Recheck its live
/// neighbours after the eager objects exist, including ground reserved for ruins.
/datum/rd_planet_plan/proc/install_terrain_bleed()
	var/list/layers = stack_levels > 1 ? site.get_stack_footprints() : list(site)
	var/remaining = info["bleed"]
	while(remaining > 0)
		var/list/rows = RD_CALL("rd_planet_take")(job, "bleed", min(64, remaining))
		if(!length(rows) || length(rows) > remaining)
			return decline_build("Incomplete worker ambient lighting boundary")
		remaining -= length(rows)
		var/list/source_rows = SSlighting.rd_native ? list() : null
		for(var/list/row as anything in rows)
			// Flush before any possible yield so a live edit cannot be overwritten.
			if(RD_BUDGET_DUE(src) || (legacy_ruin_budget && Master.map_loading))
				if(length(source_rows))
					rd_publish_terrain_sources(source_rows)
					source_rows.Cut()
				yield_budget()
				if(!build_owner_valid())
					return FALSE
			var/datum/map_footprint/layer = layers[row[3]]
			var/turf/tile = locate(layer.low_x + row[1], layer.low_y + row[2], layer.z_value)
			tile.update_ambient_bleed(rd_source_rows = source_rows)
		if(length(source_rows))
			rd_publish_terrain_sources(source_rows)
	info["bleed"] = 0
	return TRUE

GLOBAL_LIST_EMPTY(rd_initializing_planets)

/// Smoothing reads the neighbour's converted group lists. Hold only work within
/// one tile of an unfinished receipt and release it as soon as its last turf inits.
/proc/rd_pending_smoothing(atom/subject)
	var/turf/tile = get_turf(subject)
	for(var/datum/rd_planet_plan/plan as anything in GLOB.rd_initializing_planets)
		var/datum/map_footprint/site = plan.site
		if(tile && ISINRANGE(tile.z, site.z_value - plan.stack_levels + 1, site.z_value) && tile.x >= site.low_x - 1 && tile.x <= site.high_x + 1 && tile.y >= site.low_y - 1 && tile.y <= site.high_y + 1)
			if(isnull(plan.ruin_smoothing))
				return plan
			for(var/i in length(plan.ruin_smoothing) to 1 step -1)
				var/datum/rd_template_load/load = plan.ruin_smoothing[i]
				var/list/bounds = load.bounds
				if(tile.x >= bounds[MAP_MINX] - 1 && tile.x <= bounds[MAP_MAXX] + 1 && tile.y >= bounds[MAP_MINY] - 1 && tile.y <= bounds[MAP_MAXY] + 1)
					return load

/datum/rd_planet_plan/proc/finish_terrain_smoothing()
	GLOB.rd_initializing_planets -= src
	for(var/datum/rd_template_load/load as anything in ruin_smoothing?.Copy())
		release_stamp_smoothing(load)
	ruin_smoothing = null
	if(SSicon_smooth.deferred_by_source[src])
		SSicon_smooth.free_deferred(src)
