/// Terrain-table fast route adapter for /datum/worldgen_v2/tidal (the owner's beach planet).
///
/// Wraps realize_stack() and place() without touching any file under voidcrew/modules/beach_planet/.
/// Predicts every tile across all stack levels (library family or DM fallback family), commits them
/// natively through the engine's banded terrain-table pipeline, then replays the generator's own
/// realization over the committed turfs. Hits return the already-installed turf (matching any custom
/// baseturfs learned by probing the real place() once per round per class); misses fall through to
/// the real ChangeTurf, so a stale prediction can only cost time and never alter the planet.
///
/// Controlled by RUSTDREAM_DISABLE=beach_table_route (or config rustdream_disable).

#define RD_TIDAL_BASETURF_DEFAULT "__rd_tidal_default__"

/// Learned baseturfs set by the real /datum/worldgen_v2/tidal/place() per turf class.
/// Value is RD_TIDAL_BASETURF_DEFAULT when place() matches rd_image_baseturfs(path),
/// otherwise the exact baseturfs value (path or interned string_list) produced by place().
GLOBAL_LIST_EMPTY(rd_tidal_place_baseturfs)

/// Most recent tidal table route hit/miss summary for diagnostics and benchmarks.
GLOBAL_LIST_EMPTY(rd_tidal_last_stats)

/datum/island_plan
	/// Decoded row documents cached during terrain prediction, popped when realize_islands() reads them.
	var/list/rd_cached_rows

/datum/island_plan/Destroy()
	rd_cached_rows = null
	return ..()

/datum/island_plan/part(name)
	var/cached = rd_cached_rows?[name]
	if(!isnull(cached))
		rd_cached_rows -= name
		return cached
	return ..(name)

/datum/worldgen_v2/tidal
	uses_terrain_table = TRUE
	rd_table_switch = "beach_table_route"
	/// Predicted flat turf path grids per depth during native replay.
	var/list/rd_tidal_predicted
	/// Z-value -> 1-based depth mapping retained through replay.
	var/list/rd_tidal_depth_by_z
	var/rd_tidal_ox = 1
	var/rd_tidal_oy = 1
	/// Set while probing the original place() on a private scratch turf.
	var/rd_tidal_probing_place = FALSE
	var/rd_tidal_hits = 0
	var/rd_tidal_misses = 0

/datum/worldgen_v2/tidal/Destroy()
	rd_tidal_predicted = null
	rd_tidal_depth_by_z = null
	return ..()

/// Learn once per round what baseturfs the owner's real place() assigns to each turf class.
/// Runs ..() on a private scratch turf in a temporary 3x3 reservation; never copies rules from worldgen.dm.
/datum/worldgen_v2/tidal/proc/rd_tidal_learn_place_baseturfs(list/turf_types)
	var/list/unseen = list()
	for(var/turf/turf_path as anything in turf_types)
		if(!ispath(turf_path, /turf))
			continue
		if(isnull(GLOB.rd_tidal_place_baseturfs[turf_path]))
			unseen += turf_path
	if(!length(unseen))
		return TRUE
	if(SSatoms.initialized != INITIALIZATION_INNEW_REGULAR)
		return FALSE
	var/datum/turf_reservation/pad = SSmapping.request_turf_block_reservation(3, 3, turf_type_override = /turf/open/space/basic, requester = "RustDream tidal place probe")
	if(!pad)
		log_mapping("RustDream tidal table route: scratch reservation unavailable for place() probe")
		return FALSE
	var/turf/corner = pad.bottom_left_turfs[1]
	var/list/pad_turfs = pad.reserved_turfs
	var/area/scratch_area = new /area/overmap_encounter/planetoid/tidal_isles
	var/list/prior_areas = list()
	for(var/turf/tile as anything in pad_turfs)
		prior_areas[tile] = tile.loc
		tile.change_area(tile.loc, scratch_area)
	var/turf/probe = locate(corner.x + 1, corner.y + 1, corner.z)
	var/previous_probing = GLOB.rd_probing_class
	GLOB.rd_probing_class = TRUE
#ifdef RUSTDREAM_BENCH
	var/previous_counting = GLOB.rustdream_bench_counting
	GLOB.rustdream_bench_counting = FALSE
#endif
	var/prev_probing_place = rd_tidal_probing_place
	rd_tidal_probing_place = TRUE
	for(var/turf/turf_path as anything in unseen)
		if(!isnull(GLOB.rd_tidal_place_baseturfs[turf_path]))
			continue
		var/turf/placed
		for(var/attempt in 1 to 5)
			rd_probe_ground(probe, TRUE)
			placed = place(probe, turf_path)
			if(placed && placed.type == turf_path)
				break
			rd_probe_clean(probe)
		if(placed && placed.type == turf_path)
			var/learned_base = placed.baseturfs
			var/default_base = rd_image_baseturfs(turf_path)
			if(learned_base == default_base)
				GLOB.rd_tidal_place_baseturfs[turf_path] = RD_TIDAL_BASETURF_DEFAULT
			else
				GLOB.rd_tidal_place_baseturfs[turf_path] = learned_base
		rd_probe_clean(probe)
		rd_probe_ground(probe, TRUE)
	rd_tidal_probing_place = prev_probing_place
#ifdef RUSTDREAM_BENCH
	GLOB.rustdream_bench_counting = previous_counting
#endif
	GLOB.rd_probing_class = previous_probing
	for(var/turf/tile as anything in pad_turfs)
		rd_probe_clean(tile)
		tile.change_area(tile.loc, prior_areas[tile])
	qdel(pad)
	qdel(scratch_area)
	return TRUE

/// Predict all three levels for the library family (islands.dm) and populate the terrain table.
/// Caches decoded row parts on `islands.rd_cached_rows` so realize_islands() does not decode twice.
/datum/worldgen_v2/tidal/proc/rd_tidal_predict_islands(list/fallback_turfs, list/seen_types, throttled)
	var/size = plan_size
	var/count = size * size
	var/list/legend = islands?.legend
	var/legend_len = islist(legend) ? length(legend) : 0
	if(!legend_len)
		return FALSE
	if(!islands.rd_cached_rows)
		islands.rd_cached_rows = list()
	for(var/depth in PLANET_STACK_DEPTH to 1 step -1)
		var/list/pred_grid = new /list(count)
		rd_tidal_predicted[depth] = pred_grid
		var/fallback_turf = fallback_turfs[depth]
		for(var/ly in 1 to size)
			var/row_key = "row [depth] [ly]"
			var/list/row = islands.part(row_key)
			if(islist(row))
				islands.rd_cached_rows[row_key] = row
			var/list/cells = islist(row) ? row["t"] : null
			var/cells_ok = islist(cells) && length(cells) == size
			var/row_offset = (ly - 1) * size
			for(var/lx in 1 to size)
				var/turf_path
				if(cells_ok)
					var/leg_idx = cells[lx]
					if(isnum(leg_idx) && leg_idx >= 1 && leg_idx <= legend_len)
						var/candidate = legend[leg_idx]
						if(ispath(candidate, /turf))
							turf_path = candidate
				if(turf_path)
					set_planned_turf(depth, lx, ly, turf_path)
					pred_grid[row_offset + lx] = turf_path
					seen_types[turf_path] = TRUE
				else
					set_planned_turf(depth, lx, ly, fallback_turf)
			if(throttled)
				SSovermap.worldgen_yield(throttled, min_iterations = 1)
	return TRUE

/// Predict all three levels for the DM fallback family (worldgen.dm) and populate the terrain table.
/datum/worldgen_v2/tidal/proc/rd_tidal_predict_dm(list/fallback_turfs, list/seen_types, throttled)
	var/size = plan_size
	var/count = size * size
	if(!islist(land) || length(land) != count || !islist(rubble) || !islist(cave_river) || !islist(cave_open))
		return FALSE
	var/list/pred_surface = new /list(count)
	var/list/pred_caves = new /list(count)
	var/list/pred_reef = new /list(count)
	rd_tidal_predicted[1] = pred_surface
	rd_tidal_predicted[2] = pred_caves
	rd_tidal_predicted[3] = pred_reef

	// Depth 3: reef
	for(var/ly in 1 to size)
		var/row_offset = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row_offset + lx
			var/turf_path = /turf/closed/mineral/tidal_seabed
			if(!land[idx])
				turf_path = rubble[idx] ? /turf/open/misc/tidal_reef/rubble : /turf/open/misc/tidal_reef
			set_planned_turf(3, lx, ly, turf_path)
			pred_reef[idx] = turf_path
			seen_types[turf_path] = TRUE
		if(throttled)
			SSovermap.worldgen_yield(throttled, min_iterations = 1)

	// Depth 2: caves and open water
	for(var/ly in 1 to size)
		var/row_offset = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row_offset + lx
			var/turf_path = /turf/closed/mineral/random/beach
			if(!land[idx])
				turf_path = /turf/open/openspace/tidal_water
			else if(cave_river[idx])
				turf_path = /turf/open/water/beach/tidal_stream
			else if(cave_open[idx])
				turf_path = /turf/open/misc/asteroid/sand/beach/dense
			set_planned_turf(2, lx, ly, turf_path)
			pred_caves[idx] = turf_path
			seen_types[turf_path] = TRUE
		if(throttled)
			SSovermap.worldgen_yield(throttled, min_iterations = 1)

	// Depth 1: surface (uses the owner's own surface_turf())
	for(var/ly in 1 to size)
		var/row_offset = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row_offset + lx
			var/turf_path = surface_turf(idx, size)
			if(!ispath(turf_path, /turf))
				turf_path = fallback_turfs[1]
				set_planned_turf(1, lx, ly, turf_path)
			else
				set_planned_turf(1, lx, ly, turf_path)
				pred_surface[idx] = turf_path
				seen_types[turf_path] = TRUE
		if(throttled)
			SSovermap.worldgen_yield(throttled, min_iterations = 1)
	return TRUE

/datum/worldgen_v2/tidal/realize_stack(datum/map_footprint/primary_fp, list/datum/space_level/levels, list/area/layer_areas, zone_band = ZONE_GREEN, throttled = TRUE)
	if(!rd_table_plan || rd_table_committed || !rd_feature_enabled("beach_table_route"))
		return ..(primary_fp, levels, layer_areas, zone_band, throttled)
	if(!primary_fp || length(levels) < PLANET_STACK_DEPTH)
		return FALSE

	rd_tidal_ox = primary_fp.low_x
	rd_tidal_oy = primary_fp.low_y
	rd_tidal_depth_by_z = rd_depth_by_z.Copy()
	rd_tidal_predicted = new /list(PLANET_STACK_DEPTH)
	rd_tidal_hits = 0
	rd_tidal_misses = 0

	var/list/fallback_turfs = list(
		/turf/open/misc/asteroid/sand/beach,
		/turf/open/misc/asteroid/sand/beach/dense,
		/turf/open/misc/tidal_reef,
	)
	var/list/seen_types = list()

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("tidal_table_predict")
#endif
	var/predicted_ok = islands \
		? rd_tidal_predict_islands(fallback_turfs, seen_types, throttled) \
		: rd_tidal_predict_dm(fallback_turfs, seen_types, throttled)
	if(!predicted_ok)
		// Fill complete fallback grids so native commit still completes cleanly; replay misses fix every tile.
		var/size = plan_size
		for(var/depth in 1 to PLANET_STACK_DEPTH)
			rd_tidal_predicted[depth] = new /list(size * size)
			var/fb = fallback_turfs[depth]
			for(var/ly in 1 to size)
				for(var/lx in 1 to size)
					set_planned_turf(depth, lx, ly, fb)
				if(throttled)
					SSovermap.worldgen_yield(throttled, min_iterations = 1)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("tidal_table_predict")
#endif

	if(length(seen_types))
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_begin("tidal_place_probe")
#endif
		rd_tidal_learn_place_baseturfs(seen_types)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("tidal_place_probe")
#endif

	if(!commit_planned_terrain())
		rd_tidal_predicted = null
		rd_tidal_depth_by_z = null
		if(islands)
			islands.rd_cached_rows = null
		return FALSE

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("tidal_table_replay")
#endif
	. = ..(primary_fp, levels, layer_areas, zone_band, throttled)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("tidal_table_replay")
#endif

	var/family = islands ? "library" : "dm"
	WRITE_LOG(GLOB.worldgen_log, "RD_TIDAL_TABLE family=[family] layout=[layout || "islands"] seed=[plan_seed] size=[plan_size] predicted_ok=[predicted_ok] hits=[rd_tidal_hits] misses=[rd_tidal_misses]")
	GLOB.rd_tidal_last_stats = list(
		"family" = family,
		"layout" = layout,
		"seed" = plan_seed,
		"size" = plan_size,
		"predicted_ok" = !!predicted_ok,
		"hits" = rd_tidal_hits,
		"misses" = rd_tidal_misses,
	)
	rd_tidal_predicted = null
	rd_tidal_depth_by_z = null
	if(islands)
		islands.rd_cached_rows = null

/datum/worldgen_v2/tidal/place(turf/target, turf_path)
	if(rd_tidal_probing_place || !rd_tidal_predicted)
		return ..(target, turf_path)
	var/z = target.z
	var/depth = (z <= length(rd_tidal_depth_by_z)) ? rd_tidal_depth_by_z[z] : 0
	if(depth)
		var/lx = target.x - rd_tidal_ox + 1
		var/ly = target.y - rd_tidal_oy + 1
		if(lx >= 1 && lx <= plan_size && ly >= 1 && ly <= plan_size)
			var/list/pred_grid = rd_tidal_predicted[depth]
			var/predicted = pred_grid[(ly - 1) * plan_size + lx]
			if(predicted == turf_path)
				var/learned = GLOB.rd_tidal_place_baseturfs[turf_path]
				if(!isnull(learned))
					rd_tidal_hits++
					if(learned != RD_TIDAL_BASETURF_DEFAULT && target.type == turf_path && target.baseturfs != learned)
						target.baseturfs = learned
					return target
	rd_tidal_misses++
	return ..(target, turf_path)

#undef RD_TIDAL_BASETURF_DEFAULT
