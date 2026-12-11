/// Fast-path adapter for /datum/worldgen_v2/tidal (the beach planet module).
///
/// Included after voidcrew/modules/beach_planet/ so every override wraps the owner's
/// procs cleanly with ..() and zero edits are made under voidcrew/modules/beach_planet/.
///
/// Switches (each controlled via RUSTDREAM_DISABLE / config rustdream_disable):
/// - beach_table_route: route terrain through the engine's banded native terrain table.
/// - beach_class_certify: certify beach water/openspace/reef/seabed classes + native see-through.
/// - beach_sea_area_native: commit depth-2 tidal_water directly into /area/overmap_encounter/planetoid/tidal_sea.
/// - beach_dm_native_plan: accelerate DM fallback planning with native grid v2 ops and cooperative yields.
/// - beach_fast_replay: skip redundant per-tile DM placement/walks after native terrain commit.

#define RD_TIDAL_BASETURF_DEFAULT "__rd_tidal_default__"
#define RD_TIDAL_SEA 0
#define RD_TIDAL_LAND 1
#define RD_TIDAL_LAYOUT_SINGLE "single"
#define RD_TIDAL_LAYOUT_CHAIN "chain"
#define RD_TIDAL_LAYOUT_ATOLL "atoll"
#define RD_TIDAL_LAYOUT_BAY "bay"

/// Learned baseturfs set by the real /datum/worldgen_v2/tidal/place() per turf class.
/// Value is RD_TIDAL_BASETURF_DEFAULT when place() matches rd_image_baseturfs(path),
/// otherwise the exact baseturfs value (path or interned string_list) produced by place().
GLOBAL_LIST_EMPTY(rd_tidal_place_baseturfs)

/// Most recent tidal table route hit/miss summary for diagnostics and benchmarks.
GLOBAL_LIST_EMPTY(rd_tidal_last_stats)

/// Active depth-2 z-levels where tidal_water was already committed into tidal_sea.
GLOBAL_LIST_EMPTY(rd_tidal_skip_sea_area_z)
GLOBAL_VAR_INIT(rd_tidal_skip_sea_area_count, 0)

// ---------------------------------------------------------------------------
// Class certification & engine-managed see-through (switch: beach_class_certify)
// ---------------------------------------------------------------------------

/proc/rd_tidal_water_static_overlay()
	var/static/mutable_appearance/overlay
	if(!overlay)
		overlay = mutable_appearance('icons/turf/beach.dmi', "water", alpha = 110)
	return overlay

/turf/open/openspace/tidal_canyon
	rd_see_through = TRUE
	lazy_openspace_init = TRUE

/turf/open/openspace/tidal_canyon/Initialize(mapload)
	if(!rd_feature_enabled("beach_class_certify"))
		rd_see_through = FALSE
		lazy_openspace_init = FALSE
	return ..()

/turf/open/openspace/tidal_water
	rd_see_through = TRUE
	lazy_openspace_init = TRUE

/turf/open/openspace/tidal_water/Initialize(mapload)
	if(!rd_feature_enabled("beach_class_certify"))
		rd_see_through = FALSE
		lazy_openspace_init = FALSE
	return ..()

/turf/open/water/beach/deep/tidal_open_sea
	rd_see_through = TRUE
	lazy_water_init = TRUE
	planetary_atmos = TRUE
	fish_source = /datum/fish_source/ocean
	alpha = 165

/turf/open/water/beach/deep/tidal_open_sea/Initialize(mapload)
	if(!rd_feature_enabled("beach_class_certify"))
		rd_see_through = FALSE
		lazy_water_init = FALSE
		planetary_atmos = FALSE
	return ..()

/turf/open/water/beach/deep/tidal_open_sea/blue_hole
	alpha = 235

/turf/open/water/beach/tidal_shallows
	lazy_water_init = TRUE
	planetary_atmos = TRUE
	fish_source = /datum/fish_source/ocean/beach

/turf/open/water/beach/tidal_shallows/Initialize(mapload)
	if(!rd_feature_enabled("beach_class_certify"))
		lazy_water_init = FALSE
		planetary_atmos = FALSE
	return ..()

/turf/open/water/beach/tidal_stream
	lazy_water_init = TRUE
	planetary_atmos = TRUE
	fish_source = /datum/fish_source/ocean/beach

/turf/open/water/beach/tidal_stream/Initialize(mapload)
	if(!rd_feature_enabled("beach_class_certify"))
		lazy_water_init = FALSE
		planetary_atmos = FALSE
	return ..()

/turf/open/water/beach/tidal_pond
	lazy_water_init = TRUE
	planetary_atmos = TRUE
	fish_source = /datum/fish_source/ocean/beach

/turf/open/water/beach/tidal_pond/Initialize(mapload)
	if(!rd_feature_enabled("beach_class_certify"))
		lazy_water_init = FALSE
		planetary_atmos = FALSE
	return ..()

/// Cave rock replaces itself and any rolled ore via match_cave_rock() in Initialize().
/// Keep its ore roll in DM so rolled ore turfs (e.g. gibtonite) still run match_cave_rock().
/turf/closed/mineral/random/beach/tidal
	planet_ore_recipe = null

/datum/rd_certified_class_provider/tidal/declarations()
	if(!rd_feature_enabled("beach_class_certify"))
		return list()
	var/list/groups = list(
		new /datum/rd_certified_class(list(
			/turf/open/water/beach/tidal_shallows,
			/turf/open/water/beach/tidal_stream,
			/turf/open/water/beach/tidal_stream/pool,
			/turf/open/water/beach/tidal_pond,
			/turf/open/water/beach/tidal_pond/crater,
			/turf/open/water/beach/tidal_pond/spring,
			/turf/open/water/beach/tidal_pond/spring/teal,
			/turf/open/water/beach/tidal_pond/spring/amber,
			/turf/open/misc/tidal_reef,
			/turf/open/misc/tidal_reef/rubble,
			/turf/open/misc/tidal_reef/flats,
			/turf/open/misc/tidal_reef/trench,
		), null, null, "probe", 0),
		new /datum/rd_certified_class(list(
			/turf/closed/mineral/tidal_seabed,
		), null, null, "reviewed", 0),
	)
	if(rd_has("level_see_through"))
		groups += new /datum/rd_certified_class(list(
			/turf/open/openspace/tidal_canyon,
		), null, null, "probe", 0, "open", TRUE)
		groups += new /datum/rd_certified_class(list(
			/turf/open/openspace/tidal_water,
		), null, null, "probe", 0, "open", TRUE, rd_tidal_water_static_overlay())
		groups += new /datum/rd_certified_class(list(
			/turf/open/water/beach/deep/tidal_open_sea,
			/turf/open/water/beach/deep/tidal_open_sea/blue_hole,
		), null, null, "probe", 0, "window", TRUE)
	return groups

// ---------------------------------------------------------------------------
// Native tidal_sea area replay guards (switch: beach_sea_area_native)
// ---------------------------------------------------------------------------

/turf/open/openspace/tidal_water/change_area(area/old_area, area/new_area)
	if(GLOB.rd_tidal_skip_sea_area_z["[z]"] && old_area && new_area && old_area.type == /area/overmap_encounter/planetoid/tidal_sea && new_area.type == /area/overmap_encounter/planetoid/tidal_sea)
		return
	return ..()

/area/overmap_encounter/planetoid/tidal_sea/reg_in_areas_in_z()
	if(GLOB.rd_tidal_skip_sea_area_count > 0 && !length(contents) && !has_contained_turfs())
		qdel(src)
		return
	return ..()

// ---------------------------------------------------------------------------
// Island plan row cache (avoid decoding row JSON twice)
// ---------------------------------------------------------------------------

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

// ---------------------------------------------------------------------------
// Generator state & DM-family native planning (switch: beach_dm_native_plan)
// ---------------------------------------------------------------------------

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
	/// Budget/throttled token active during plan() so helper overrides yield cooperatively.
	var/rd_plan_throttled = FALSE
	/// Set when native commit installed all three levels with native tidal_sea areas.
	var/rd_tidal_native_committed = FALSE
	var/rd_tidal_native_sea_area = FALSE
	/// Sparse list of depth-2 border cells where tidal_water touches an open non-water tile.
	var/list/rd_tidal_island_seals
	/// Sparse list of list(depth, idx, turf_path) for classes that need a custom baseturf rewrite.
	var/list/rd_tidal_baseturf_cells

/datum/worldgen_v2/tidal/Destroy()
	rd_tidal_predicted = null
	rd_tidal_depth_by_z = null
	rd_tidal_island_seals = null
	rd_tidal_baseturf_cells = null
	return ..()

/datum/worldgen_v2/tidal/proc/rd_dm_plan_native()
	return rd_feature_enabled("beach_dm_native_plan") && rd_has("grid", 2)

/datum/worldgen_v2/tidal/fbm(size, seed, period, octaves, warp, throttled)
	if(rd_dm_plan_native())
		var/list/native = rd_grid_octave_fbm(size, seed, period, octaves, warp, 30, throttled || rd_plan_throttled)
		if(native)
			return native
	return ..(size, seed, period, octaves, warp, throttled)

/datum/worldgen_v2/tidal/mask_distance(size, list/sources, throttled)
	if(rd_dm_plan_native())
		// from_truthy = FALSE treats truthy cells in `sources` as distance-0 seeds.
		var/list/native = rd_grid_distance_field(sources, size, FALSE, throttled || rd_plan_throttled)
		if(native)
			return native
	return ..(size, sources, throttled)

/datum/worldgen_v2/tidal/reach_from_sea(size, throttled)
	if(rd_dm_plan_native())
		var/list/native = rd_grid_flood_reach(cave_open, land, size, FALSE, throttled || rd_plan_throttled)
		if(native)
			return native
	return ..(size, throttled)

/datum/worldgen_v2/tidal/fill_sea_pockets(size)
	if(!rd_dm_plan_native())
		return ..(size)
	var/count = size * size
	var/budget = rd_plan_throttled
	pocket = new /list(count)
	var/list/is_sea = new /list(count)
	var/list/border_seeds = list()
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		var/on_y_edge = (ly == 1 || ly == size)
		for(var/lx in 1 to size)
			var/idx = row + lx
			if(!land[idx])
				is_sea[idx] = 1
				if(on_y_edge || lx == 1 || lx == size)
					border_seeds += idx
		if(budget && !(ly % 16))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
	var/list/open_sea
	if(length(border_seeds))
		open_sea = rd_grid_flood_reach(is_sea, border_seeds, size, null, budget)
	if(!open_sea)
		return ..(size)
	var/list/seen = new /list(count)
	for(var/start in 1 to count)
		if(budget && !(start % 4096))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(land[start] || open_sea[start] || seen[start])
			continue
		var/list/patch = list(start)
		seen[start] = TRUE
		var/head = 1
		while(head <= length(patch))
			var/idx = patch[head++]
			var/lx = (idx - 1) % size + 1
			var/ly = round((idx - 1) / size) + 1
			if(lx < size)
				var/nidx = idx + 1
				if(!land[nidx] && !open_sea[nidx] && !seen[nidx])
					seen[nidx] = TRUE
					patch += nidx
			if(lx > 1)
				var/nidx = idx - 1
				if(!land[nidx] && !open_sea[nidx] && !seen[nidx])
					seen[nidx] = TRUE
					patch += nidx
			if(ly < size)
				var/nidx = idx + size
				if(!land[nidx] && !open_sea[nidx] && !seen[nidx])
					seen[nidx] = TRUE
					patch += nidx
			if(ly > 1)
				var/nidx = idx - size
				if(!land[nidx] && !open_sea[nidx] && !seen[nidx])
					seen[nidx] = TRUE
					patch += nidx
			if(budget && !(head % 2048))
				SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(length(patch) >= 60)
			continue
		for(var/idx in patch)
			land[idx] = RD_TIDAL_LAND
			pocket[idx] = TRUE

/datum/worldgen_v2/tidal/drop_small(list/mask, size, minimum)
	if(!rd_dm_plan_native() || !rd_plan_throttled)
		return ..(mask, size, minimum)
	var/count = size * size
	var/budget = rd_plan_throttled
	var/list/seen = new /list(count)
	var/list/out = mask.Copy()
	for(var/start in 1 to count)
		if(!(start % 4096))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!mask[start] || seen[start])
			continue
		var/list/patch = list(start)
		seen[start] = TRUE
		var/head = 1
		while(head <= length(patch))
			var/idx = patch[head++]
			var/lx = (idx - 1) % size + 1
			if(lx < size)
				var/nidx = idx + 1
				if(mask[nidx] && !seen[nidx])
					seen[nidx] = TRUE
					patch += nidx
			if(lx > 1)
				var/nidx = idx - 1
				if(mask[nidx] && !seen[nidx])
					seen[nidx] = TRUE
					patch += nidx
			var/up = idx + size
			if(up <= count && mask[up] && !seen[up])
				seen[up] = TRUE
				patch += up
			var/dn = idx - size
			if(dn >= 1 && mask[dn] && !seen[dn])
				seen[dn] = TRUE
				patch += dn
		if(length(patch) < minimum)
			for(var/idx in patch)
				out[idx] = FALSE
	return out

/datum/worldgen_v2/tidal/layout_shape(size, datum/wg2_rng/rng, list/lagoon, throttled)
	if(!rd_dm_plan_native())
		return ..(size, rng, lagoon, throttled)
	var/budget = throttled || rd_plan_throttled
	var/list/shape = new /list(size * size)
	var/scale = size / 123
	var/north = size - dock_top
	switch(layout)
		if(RD_TIDAL_LAYOUT_SINGLE)
			var/cx = rng.rand_range(round(45 * scale), round(78 * scale))
			var/cy = dock_top + rng.rand_range(round(north * 0.4), round(north * 0.55))
			var/rx = rng.rand_range(36, 48) * scale
			var/ry = rng.rand_range(26, 34) * scale
			var/angle = rng.next_float() * 180
			var/ca = cos(angle)
			var/sa = sin(angle)
			for(var/ly in 1 to size)
				var/row = (ly - 1) * size
				var/dy = ly - cy
				for(var/lx in 1 to size)
					var/dx = lx - cx
					var/u = (dx * ca + dy * sa) / rx
					var/v = (-dx * sa + dy * ca) / ry
					shape[row + lx] = max(0, 1 - sqrt(u * u + v * v))
				if(budget && !(ly % 8))
					SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(RD_TIDAL_LAYOUT_CHAIN)
			var/list/blob_x = list()
			var/list/blob_y = list()
			var/list/blob_r = list()
			var/x = rng.rand_range(round(30 * scale), size - round(30 * scale))
			var/y = dock_top + rng.rand_range(6, 12)
			var/heading = PI / 2 + (rng.next_float() - 0.5) * 1.6
			var/blobs = rng.rand_range(4, 6)
			for(var/b in 1 to blobs)
				blob_x += x
				blob_y += y
				blob_r += rng.rand_range(9, 16) * scale
				var/step = rng.rand_range(15, 22) * scale
				heading += (rng.next_float() - 0.5) * 1.8
				var/nx = x + cos(TODEGREES(heading)) * step
				var/ny = y + sin(TODEGREES(heading)) * step
				if(nx < 18 * scale || nx > size - 18 * scale)
					heading = PI - heading
					nx = x + cos(TODEGREES(heading)) * step
				if(ny < dock_top + 6 || ny > size - 16 * scale)
					heading = -heading
					ny = y + sin(TODEGREES(heading)) * step
				x = nx
				y = ny
			for(var/ly in 1 to size)
				var/row = (ly - 1) * size
				for(var/lx in 1 to size)
					var/best = 0
					for(var/b in 1 to blobs)
						var/dx = lx - blob_x[b]
						var/dy = ly - blob_y[b]
						best = max(best, 1 - sqrt(dx * dx + dy * dy) / (blob_r[b] * 1.6))
					shape[row + lx] = best
				if(budget && !(ly % 4))
					SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(RD_TIDAL_LAYOUT_ATOLL)
			var/cx = rng.rand_range(round(50 * scale), round(73 * scale))
			var/cy = dock_top + round(north * 0.5) + rng.rand_range(-4, 4)
			var/radius = rng.rand_range(26, 32) * scale
			var/width = rng.rand_range(7, 10) * scale
			var/list/gap_x = list()
			var/list/gap_y = list()
			for(var/g in 1 to rng.rand_range(1, 2))
				var/gap = TODEGREES(rng.next_float() * 2 * PI)
				gap_x += cos(gap)
				gap_y += sin(gap)
			var/gap_count = length(gap_x)
			for(var/ly in 1 to size)
				var/row = (ly - 1) * size
				var/dy = (ly - cy) * 1.15
				for(var/lx in 1 to size)
					var/dx = lx - cx
					var/r = sqrt(dx * dx + dy * dy)
					var/value = max(0, 1 - abs(r - radius) / (width * 1.3))
					if(r > 0)
						for(var/g in 1 to gap_count)
							var/off = arccos(clamp((dx * gap_x[g] + dy * gap_y[g]) / r, -1, 1))
							if(off < 9.17)
								value *= off / 9.17
					var/idx = row + lx
					shape[idx] = value
					if(r < radius - width * 0.6)
						lagoon[idx] = TRUE
				if(budget && !(ly % 4))
					SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(RD_TIDAL_LAYOUT_BAY)
			var/side = rng.rand_range(1, 3)
			var/bx
			var/by
			if(side == 1)
				bx = -5
				by = dock_top + round(north * 0.55)
			else if(side == 2)
				bx = rng.rand_range(round(40 * scale), round(83 * scale))
				by = size + 6
			else
				bx = size + 6
				by = dock_top + round(north * 0.55)
			var/bite = rng.rand_range(30, 40) * scale
			for(var/ly in 1 to size)
				var/row = (ly - 1) * size
				var/dy = ly - by
				for(var/lx in 1 to size)
					var/d = sqrt((lx - bx) ** 2 + dy ** 2)
					shape[row + lx] = clamp(0.85 * min(1, (d - bite) / 14 + 0.5), 0, 1)
				if(budget && !(ly % 8))
					SSovermap.worldgen_yield(budget, min_iterations = 1)
	return shape

/datum/worldgen_v2/tidal/plan_cliffs(size, seed, throttled)
	if(!rd_dm_plan_native())
		return ..(size, seed, throttled)
	var/budget = throttled || rd_plan_throttled
	var/count = size * size
	cliff = new /list(count)
	var/share = layout_cliff_share()
	if(!share)
		return
	var/list/cliff_noise = fbm(size, seed + 31, 10, 2, 0, budget)
	var/list/score = new /list(count)
	var/list/scores = list()
	for(var/idx in 1 to count)
		if(budget && !(idx % 4096))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!land[idx] || land_depth[idx] > 2)
			continue
		var/lx = (idx - 1) % size + 1
		var/ly = round((idx - 1) / size) + 1
		if(ly <= dock_top + 2)
			continue
		var/peak = 0
		for(var/ny in max(1, ly - 2) to min(size, ly + 2))
			var/nrow = (ny - 1) * size
			for(var/nx in max(1, lx - 2) to min(size, lx + 2))
				var/nidx = nrow + nx
				if(land[nidx])
					peak = max(peak, height[nidx])
		score[idx] = peak * 2 + cliff_noise[idx]
		scores += score[idx]
	var/keep = round(length(scores) * share)
	if(!keep)
		return
	var/threshold = rd_grid_nth(scores, keep, TRUE)
	if(isnull(threshold))
		sortTim(scores, GLOBAL_PROC_REF(cmp_numeric_dsc))
		threshold = scores[keep]
	for(var/idx in 1 to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!isnull(score[idx]) && score[idx] >= threshold)
			cliff[idx] = TRUE
	cliff = smooth_bool_mask(cliff, size, 1, budget)
	for(var/idx in 1 to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(cliff[idx] && (!land[idx] || land_depth[idx] > 2))
			cliff[idx] = FALSE

/datum/worldgen_v2/tidal/plan_streams(size, list/jitter, throttled)
	if(!rd_dm_plan_native())
		return ..(size, jitter, throttled)
	var/budget = throttled || rd_plan_throttled
	var/count = size * size
	var/list/ground = new /list(count)
	for(var/idx in 1 to count)
		ground[idx] = height[idx] + jitter[idx] * 0.05
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
	var/list/pf = rd_grid_priority_flood(ground, land, size, 0.0005, budget)
	if(!islist(pf))
		return ..(size, jitter, throttled)
	var/list/filled = pf["filled"]
	var/list/down = pf["down"]
	var/list/order = pf["order"]

	lake = new /list(count)
	var/lake_min_y = dock_top + 2
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		if(ly > lake_min_y)
			for(var/lx in 1 to size)
				var/idx = row + lx
				if(land[idx] && !cliff[idx] && filled[idx] - ground[idx] > 0.03)
					lake[idx] = TRUE
		for(var/lx in 1 to size)
			var/idx = row + lx
			if(pocket[idx])
				lake[idx] = TRUE
		if(budget && !(ly % 16))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
	lake = drop_small(lake, size, 8)

	drainage = new /list(count)
	var/list/acc = drainage
	var/berth_cutoff = berth_top * size
	for(var/idx in 1 to count)
		acc[idx] = idx > berth_cutoff ? 1 : 0
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
	var/order_len = length(order)
	for(var/k in order_len to 1 step -1)
		var/idx = order[k]
		var/next = down[idx]
		if(next && land[next])
			acc[next] += acc[idx]
		if(budget && !(k % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
	var/list/mouth = new /list(count)
	for(var/k in 1 to order_len)
		var/idx = order[k]
		var/next = down[idx]
		mouth[idx] = (!next || !land[next]) ? idx : mouth[next]
		if(budget && !(k % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)

	stream = new /list(count)
	var/dock_cutoff = dock_top * size
	for(var/idx in dock_cutoff + 1 to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!land[idx] || acc[idx] < 55 || lake[idx])
			continue
		if(!mouth[idx] || acc[mouth[idx]] < 140)
			continue
		stream[idx] = TRUE
		var/next = down[idx]
		if(!next || !land[next])
			continue
		var/x1 = (idx - 1) % size + 1
		var/y1 = round((idx - 1) / size) + 1
		var/x2 = (next - 1) % size + 1
		var/y2 = round((next - 1) / size) + 1
		if(x1 != x2 && y1 != y2)
			var/corner_a = (y1 - 1) * size + x2
			var/corner_b = (y2 - 1) * size + x1
			stream[ground[corner_a] <= ground[corner_b] ? corner_a : corner_b] = TRUE
	for(var/idx in 1 to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(stream[idx] && (cliff[idx] || !land[idx]))
			stream[idx] = FALSE
	return down

/datum/worldgen_v2/tidal/plan_gorges(size, datum/wg2_rng/rng, list/down, list/jitter)
	if(!rd_dm_plan_native())
		return ..(size, rng, down, jitter)
	var/budget = rd_plan_throttled
	var/count = size * size
	canyon = new /list(count)
	cave_river = new /list(count)
	var/list/heads = list()

	var/list/rem_ids = list()
	var/list/rem_scores = list()
	var/min_idx = (dock_top + 6) * size + 1
	for(var/idx in min_idx to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(stream[idx] && land_depth[idx] >= 6)
			rem_ids += idx
			rem_scores += drainage[idx] * 1000 + idx - 1
	var/max_gorges = rng.rand_range(2, 4)
	while(length(rem_ids) && length(heads) < max_gorges)
		var/list/batch = list()
		var/list/next_ids = list()
		var/list/next_scores = list()
		var/rem_len = length(rem_ids)
		var/cutoff = (rem_len > 512) ? rd_grid_nth(rem_scores, 512, TRUE) : null
		if(isnull(cutoff))
			for(var/i in 1 to rem_len)
				batch["[rem_ids[i]]"] = rem_scores[i]
			sortTim(batch, GLOBAL_PROC_REF(cmp_numeric_dsc), associative = TRUE)
		else
			var/list/eq_ids = list()
			for(var/i in 1 to rem_len)
				var/sc = rem_scores[i]
				if(sc > cutoff)
					batch["[rem_ids[i]]"] = sc
				else if(sc == cutoff)
					eq_ids += rem_ids[i]
				else
					next_ids += rem_ids[i]
					next_scores += sc
				if(budget && !(i % 8192))
					SSovermap.worldgen_yield(budget, min_iterations = 1)
			if(length(batch))
				sortTim(batch, GLOBAL_PROC_REF(cmp_numeric_dsc), associative = TRUE)
			for(var/eq_id in eq_ids)
				batch["[eq_id]"] = cutoff
		for(var/key in batch)
			if(length(heads) >= max_gorges)
				break
			var/start = text2num(key)
			if(!far_from(start, heads, size, 24))
				continue
			var/length = rng.rand_range(8, 13)
			var/list/path = list()
			var/idx = start
			while(length(path) < length && idx && land[idx] && land_depth[idx] >= 4)
				path += idx
				idx = down[idx]
			if(length(path) < 6)
				continue
			heads += start
			for(var/step in path)
				canyon[step] = TRUE
				for(var/nidx in list(step + 1, step - 1, step + size, step - size))
					if(nidx >= 1 && nidx <= count && land[nidx] && land_depth[nidx] >= 3 && round((nidx - 1) / size) + 1 > dock_top + 4)
						canyon[nidx] = TRUE
		rem_ids = next_ids
		rem_scores = next_scores
		if(budget)
			SSovermap.worldgen_yield(budget, min_iterations = 1)

	if(length(heads) < 2)
		// Score is land_depth * 1000 + jitter * 999 with jitter in [0, 1], so higher
		// land_depth strictly dominates. Bucketing by land_depth and selecting top-512
		// bands via rd_grid_nth avoids unyielding sortTim stalls at 510x510.
		var/list/by_depth = list()
		var/max_depth = 0
		for(var/idx in min_idx to count)
			if(budget && !(idx % 8192))
				SSovermap.worldgen_yield(budget, min_iterations = 1)
			if(!land[idx] || stream[idx] || lake[idx])
				continue
			var/d = land_depth[idx]
			if(d < 3)
				continue
			if(d > max_depth)
				max_depth = d
			LAZYADD(by_depth["[d]"], idx)
		var/list/sinks = list()
		for(var/d in max_depth to 3 step -1)
			if(length(heads) + length(sinks) >= 3)
				break
			var/list/bucket_ids = by_depth["[d]"]
			if(!bucket_ids)
				continue
			var/list/b_rem_ids = bucket_ids
			var/list/b_rem_scores = new /list(length(b_rem_ids))
			for(var/bi in 1 to length(b_rem_ids))
				b_rem_scores[bi] = d * 1000 + jitter[b_rem_ids[bi]] * 999
				if(budget && !(bi % 8192))
					SSovermap.worldgen_yield(budget, min_iterations = 1)
			while(length(b_rem_ids) && length(heads) + length(sinks) < 3)
				var/list/bucket = list()
				var/list/b_next_ids = list()
				var/list/b_next_scores = list()
				var/b_len = length(b_rem_ids)
				var/b_cut = (b_len > 512) ? rd_grid_nth(b_rem_scores, 512, TRUE) : null
				if(isnull(b_cut))
					for(var/bi in 1 to b_len)
						bucket["[b_rem_ids[bi]]"] = b_rem_scores[bi]
					sortTim(bucket, GLOBAL_PROC_REF(cmp_numeric_dsc), associative = TRUE)
				else
					var/list/b_eq = list()
					for(var/bi in 1 to b_len)
						var/sc = b_rem_scores[bi]
						if(sc > b_cut)
							bucket["[b_rem_ids[bi]]"] = sc
						else if(sc == b_cut)
							b_eq += b_rem_ids[bi]
						else
							b_next_ids += b_rem_ids[bi]
							b_next_scores += sc
						if(budget && !(bi % 8192))
							SSovermap.worldgen_yield(budget, min_iterations = 1)
					if(length(bucket))
						sortTim(bucket, GLOBAL_PROC_REF(cmp_numeric_dsc), associative = TRUE)
					for(var/eq_id in b_eq)
						bucket["[eq_id]"] = b_cut
				for(var/key in bucket)
					if(length(heads) + length(sinks) >= 3)
						break
					var/center = text2num(key)
					if(!far_from(center, heads + sinks, size, 22))
						continue
					sinks += center
					for(var/dy in -2 to 2)
						for(var/dx in -2 to 2)
							var/nidx = center + dy * size + dx
							if(dx * dx + dy * dy <= 3 && nidx >= 1 && nidx <= count && land[nidx] && land_depth[nidx] >= 2)
								canyon[nidx] = TRUE
				b_rem_ids = b_next_ids
				b_rem_scores = b_next_scores
				if(budget)
					SSovermap.worldgen_yield(budget, min_iterations = 1)

	for(var/idx in 1 to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!canyon[idx] || !stream[idx])
			continue
		var/next = down[idx]
		while(next && land[next])
			if(!canyon[next])
				stream[next] = FALSE
				cave_river[next] = TRUE
			next = down[next]
	for(var/idx in 1 to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(canyon[idx])
			stream[idx] = FALSE

/datum/worldgen_v2/tidal/plan_caves(size, seed, throttled)
	if(!rd_dm_plan_native())
		return ..(size, seed, throttled)
	var/budget = throttled || rd_plan_throttled
	var/count = size * size
	var/list/tunnel_a = fbm(size, seed + 1301, 24, 2, 11, budget)
	var/list/tunnel_b = fbm(size, seed + 1409, 19, 2, 11, budget)
	var/list/chamber_n = fbm(size, seed + 1511, 12, 2, 4, budget)
	var/list/cliff_dist = mask_distance(size, cliff, budget)
	cave_open = new /list(count)
	for(var/idx in 1 to count)
		if(budget && !(idx % 4096))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!land[idx])
			continue
		var/width = cliff_dist[idx] <= 6 ? 0.035 : 0.022
		if(abs(tunnel_a[idx] - 0.5) < width || (tunnel_b[idx] > 0.5 && abs(tunnel_b[idx] - 0.56) < width * 0.7))
			cave_open[idx] = TRUE
	var/list/wide = cave_open.Copy()
	for(var/idx in 1 to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!cave_open[idx])
			continue
		var/n1 = idx + 1
		if(n1 <= count && land[n1])
			wide[n1] = TRUE
		var/n2 = idx + size
		if(n2 <= count && land[n2])
			wide[n2] = TRUE
	cave_open = wide
	for(var/idx in 1 to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(land[idx] && chamber_n[idx] > (cliff_dist[idx] <= 6 ? 0.6 : 0.7))
			cave_open[idx] = TRUE
	for(var/idx in 1 to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!canyon[idx] && !cave_river[idx])
			continue
		cave_open[idx] = TRUE
		if(idx + 1 <= count && land[idx + 1])
			cave_open[idx + 1] = TRUE
		if(idx - 1 >= 1 && land[idx - 1])
			cave_open[idx - 1] = TRUE
		if(idx + size <= count && land[idx + size])
			cave_open[idx + size] = TRUE
		if(idx - size >= 1 && land[idx - size])
			cave_open[idx - size] = TRUE
	cave_open = smooth_bool_mask(cave_open, size, 1, budget)
	for(var/idx in 1 to count)
		if(budget && !(idx % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!land[idx])
			cave_open[idx] = FALSE
		if(canyon[idx] || cave_river[idx])
			cave_open[idx] = TRUE

/datum/worldgen_v2/tidal/connect_gorges_to_sea(size, throttled)
	if(!rd_dm_plan_native())
		return ..(size, throttled)
	var/budget = throttled || rd_plan_throttled
	var/count = size * size
	for(var/attempt in 1 to 40)
		var/list/reached = reach_from_sea(size, budget)
		var/orphan = 0
		for(var/idx in 1 to count)
			if(canyon[idx] && !reached[idx])
				orphan = idx
				break
		if(!orphan)
			return
		var/ox = (orphan - 1) % size + 1
		var/oy = round((orphan - 1) / size) + 1
		var/best = 0
		var/best_dist = INFINITY
		for(var/ly in 1 to size)
			var/row = (ly - 1) * size
			var/dy = abs(ly - oy)
			if(dy < best_dist)
				for(var/lx in 1 to size)
					var/idx = row + lx
					if(!reached[idx])
						continue
					var/d = abs(lx - ox) + dy
					if(d < best_dist)
						best_dist = d
						best = idx
			if(budget && !(ly % 32))
				SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!best)
			return
		carve_tunnel(size, ox, oy, (best - 1) % size + 1, round((best - 1) / size) + 1)
		if(budget)
			SSovermap.worldgen_yield(budget, min_iterations = 1)

/datum/worldgen_v2/tidal/place_ladders(size)
	if(!rd_dm_plan_native() || !rd_plan_throttled)
		return ..(size)
	var/budget = rd_plan_throttled
	var/count = size * size
	ladders = list()
	var/list/seen = new /list(count)
	for(var/start in 1 to count)
		if(!(start % 8192))
			SSovermap.worldgen_yield(budget, min_iterations = 1)
		if(!canyon[start] || seen[start])
			continue
		var/spot = 0
		var/list/queue = list(start)
		seen[start] = TRUE
		var/head = 1
		while(head <= length(queue))
			var/idx = queue[head++]
			var/lx = (idx - 1) % size + 1
			var/ly = round((idx - 1) / size) + 1
			for(var/list/step as anything in list(list(1, 0), list(-1, 0), list(0, 1), list(0, -1)))
				var/nx = lx + step[1]
				var/ny = ly + step[2]
				if(nx < 2 || ny < 2 || nx > size - 1 || ny > size - 1)
					continue
				var/nidx = (ny - 1) * size + nx
				if(canyon[nidx])
					if(!seen[nidx])
						seen[nidx] = TRUE
						queue += nidx
				else if(!spot && land[nidx] && cave_open[nidx] && !cliff[nidx] && !stream[nidx] && !lake[nidx] && !cave_river[nidx])
					spot = nidx
		if(spot)
			ladders += spot

/datum/worldgen_v2/tidal/plan_rocks(size, datum/wg2_rng/rng)
	if(!rd_dm_plan_native() || !rd_plan_throttled)
		return ..(size, rng)
	var/budget = rd_plan_throttled
	var/count = size * size
	var/static/list/boulders = list(
		/obj/structure/flora/rock/tidal_boulder,
		/obj/structure/flora/rock/tidal_boulder/style_2,
		/obj/structure/flora/rock/tidal_boulder/style_3,
		/obj/structure/flora/rock/tidal_boulder/style_4,
	)
	var/static/list/loose = list(
		/obj/structure/flora/rock/pile/tidal_rubble,
		/obj/structure/flora/rock/pile/tidal_rubble/style_2,
	)
	var/list/ladder_at = list()
	for(var/idx in ladders)
		ladder_at["[idx]"] = TRUE
	rocks = new /list(count)
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row + lx
			if(!land[idx] || canyon[idx] || stream[idx] || lake[idx] || ladder_at["[idx]"])
				continue
			if(cliff[idx])
				if(rng.next_float() < 0.6)
					rocks[idx] = boulders[rng.rand_range(0, 3) + 1]
				else
					rocks[idx] = loose[rng.rand_range(0, 1) + 1]
				continue
			if(land_depth[idx] > 4)
				continue
			var/near_cliff = FALSE
			var/y0 = max(1, ly - 1)
			var/y1 = min(size, ly + 1)
			var/x0 = max(1, lx - 1)
			var/x1 = min(size, lx + 1)
			for(var/ny in y0 to y1)
				var/nrow = (ny - 1) * size
				for(var/nx in x0 to x1)
					if((nx != lx || ny != ly) && cliff[nrow + nx])
						near_cliff = TRUE
						break
				if(near_cliff)
					break
			if(near_cliff && rng.next_float() < 0.2)
				rocks[idx] = loose[rng.rand_range(0, 1) + 1]
		if(!(ly % 16))
			SSovermap.worldgen_yield(budget, min_iterations = 1)

/datum/worldgen_v2/tidal/plan(seed, size = 123, throttled = FALSE)
	if(!rd_dm_plan_native())
		return ..(seed, size, throttled)
	plan_seed = seed
	plan_size = size
	if(plan_islands(seed, size))
		return TRUE
	var/prev_throttled = rd_plan_throttled
	rd_plan_throttled = throttled
	var/count = size * size
	var/scale = size / 123
	berth_top = RESERVE_DOCK_DEFAULT_PADDING + RESERVE_DOCK_MAX_SIZE_SHORT + 1
	dock_top = berth_top + 2
	var/datum/wg2_rng/rng = new((seed % 2039) * 7919 + 9001)
	rng.next_float()
	var/list/layouts = list(RD_TIDAL_LAYOUT_SINGLE, RD_TIDAL_LAYOUT_CHAIN, RD_TIDAL_LAYOUT_ATOLL, RD_TIDAL_LAYOUT_BAY)
	layout = layouts[rng.rand_range(0, 3) + 1]
	var/list/lagoon = new /list(count)
	var/list/shape = layout_shape(size, rng, lagoon, throttled)
	var/list/detail = fbm(size, seed + 11, 28 * scale, 3, 7 * scale, throttled)
	var/list/ridge_n = fbm(size, seed + 23, 18 * scale, 2, 0, throttled)
	var/list/coast_n = build_smooth_noise(size, 14, seed + 61, throttled)

	var/edge_band = round(size / 9)
	var/list/raw = new /list(count)
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		var/top_edge = size - ly
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/value = 0.62 * shape[idx] + 0.55 * (detail[idx] - 0.5)
			var/edge = min(lx - 1, size - lx, top_edge)
			if(edge < edge_band)
				value -= (edge_band - edge) / edge_band * 0.45
			raw[idx] = value
		if(throttled && !(ly % 16))
			SSovermap.worldgen_yield(throttled, min_iterations = 1)

	var/above_start = (dock_top + 8) * size + 1
	var/above_len = count - above_start + 1
	var/sea_rank = round(above_len * (1 - layout_land_share())) + 1
	var/sea_level = rd_grid_nth(raw, sea_rank, FALSE, above_start)
	if(isnull(sea_level))
		var/list/above = raw.Copy(above_start)
		sortTim(above, GLOBAL_PROC_REF(cmp_numeric_asc))
		sea_level = above[sea_rank]

	var/list/elev = new /list(count)
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/value = raw[idx] - sea_level
			var/berth = berth_top + round(coast_n[lx] * 9)
			var/flat = 0.04 + 0.08 * detail[idx]
			if(ly <= berth)
				value = max(value, flat)
			else if(ly <= berth + 12)
				var/t = (berth + 12 - ly) / 12
				value = max(value, value * (1 - t) + flat * t - 0.06 * (1 - t))
			if(lagoon[idx])
				value = min(-0.01, max(value, -0.015 - 0.035 * detail[idx]))
			elev[idx] = value
		if(throttled && !(ly % 16))
			SSovermap.worldgen_yield(throttled, min_iterations = 1)

	land = new /list(count)
	for(var/idx in 1 to count)
		land[idx] = elev[idx] > 0 ? RD_TIDAL_LAND : RD_TIDAL_SEA
		if(throttled && !(idx % 8192))
			SSovermap.worldgen_yield(throttled, min_iterations = 1)
	land = smooth_bool_mask(land, size, 2, throttled)
	for(var/lx in 1 to size)
		for(var/ly in 1 to berth_top + round(coast_n[lx] * 4))
			land[(ly - 1) * size + lx] = RD_TIDAL_LAND
	fill_sea_pockets(size)
	var/list/is_sea = new /list(count)
	for(var/idx in 1 to count)
		is_sea[idx] = !land[idx]
		if(throttled && !(idx % 8192))
			SSovermap.worldgen_yield(throttled, min_iterations = 1)
	land_depth = mask_distance(size, is_sea, throttled)
	sea_depth = mask_distance(size, land, throttled)

	height = new /list(count)
	var/berth_cutoff = berth_top * size
	for(var/idx in 1 to count)
		if(throttled && !(idx % 8192))
			SSovermap.worldgen_yield(throttled, min_iterations = 1)
		if(!land[idx])
			height[idx] = elev[idx]
			continue
		var/inland = min(land_depth[idx], 8) / 8
		var/ridge = 1 - abs(ridge_n[idx] - 0.5) * 2
		var/value = max(0, elev[idx]) * 0.9 + inland * (0.12 + 0.28 * ridge * ridge)
		if(idx <= berth_cutoff)
			value = min(value, 0.12)
		height[idx] = value

	plan_cliffs(size, seed, throttled)
	var/list/jitter = fbm(size, seed + 41, 7, 2, 0, throttled)
	var/list/down = plan_streams(size, jitter, throttled)
	plan_gorges(size, rng, down, jitter)
	plan_caves(size, seed, throttled)
	connect_gorges_to_sea(size, throttled)
	place_ladders(size)
	plan_rocks(size, rng)

	var/list/reef_noise = build_smooth_noise(size, 9, seed + 1907, throttled)
	rubble = new /list(count)
	for(var/idx in 1 to count)
		rubble[idx] = !land[idx] && reef_noise[idx] > 0.62
		if(throttled && !(idx % 8192))
			SSovermap.worldgen_yield(throttled, min_iterations = 1)
	rd_plan_throttled = prev_throttled
	return TRUE

// ---------------------------------------------------------------------------
// Place baseturf probing & table prediction
// ---------------------------------------------------------------------------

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
/datum/worldgen_v2/tidal/proc/rd_tidal_predict_islands(list/fallback_turfs, list/seen_types, throttled, native_sea_area)
	var/size = plan_size
	var/count = size * size
	var/list/legend = islands?.legend
	var/legend_len = islist(legend) ? length(legend) : 0
	if(!legend_len)
		return FALSE
	if(!islands.rd_cached_rows)
		islands.rd_cached_rows = list()
	var/list/valid_legend = new /list(legend_len)
	for(var/li in 1 to legend_len)
		var/candidate = legend[li]
		if(ispath(candidate, /turf))
			valid_legend[li] = candidate
	var/yield_budget = rd_table_plan || throttled
	for(var/depth in PLANET_STACK_DEPTH to 1 step -1)
		var/list/table_grid = rd_table_turfs[depth]
		var/list/pred_grid = new /list(count)
		rd_tidal_predicted[depth] = pred_grid
		var/list/seen_depth = rd_table_seen[depth]
		var/list/legend_used = new /list(legend_len)
		var/used_fallback = FALSE
		var/fallback_turf = fallback_turfs[depth]
		var/list/area_grid
		if(native_sea_area && depth == 2)
			area_grid = new /list(count)
		var/any_area_override = FALSE
		for(var/ly in 1 to size)
			var/row_key = "row [depth] [ly]"
			var/list/row = islands.part(row_key)
			if(islist(row))
				islands.rd_cached_rows[row_key] = row
			var/list/cells = islist(row) ? row["t"] : null
			var/cells_ok = islist(cells) && length(cells) == size
			var/row_offset = (ly - 1) * size
			if(cells_ok)
				for(var/lx in 1 to size)
					var/idx = row_offset + lx
					var/leg_idx = cells[lx]
					var/turf_path = (isnum(leg_idx) && leg_idx >= 1 && leg_idx <= legend_len) ? valid_legend[leg_idx] : null
					if(turf_path)
						table_grid[idx] = turf_path
						pred_grid[idx] = turf_path
						legend_used[leg_idx] = TRUE
						if(area_grid && turf_path == /turf/open/openspace/tidal_water)
							area_grid[idx] = /area/overmap_encounter/planetoid/tidal_sea
							any_area_override = TRUE
					else
						table_grid[idx] = fallback_turf
						used_fallback = TRUE
			else
				for(var/lx in 1 to size)
					table_grid[row_offset + lx] = fallback_turf
				used_fallback = TRUE
			if(throttled && !(ly % 8))
				SSovermap.worldgen_yield(yield_budget, min_iterations = 1)
		if(any_area_override)
			rd_table_areas[depth] = area_grid
		for(var/li in 1 to legend_len)
			if(legend_used[li])
				var/turf_path = valid_legend[li]
				seen_depth[turf_path] = TRUE
				seen_types[turf_path] = TRUE
		if(used_fallback)
			seen_depth[fallback_turf] = TRUE
	return TRUE

/// Predict all three levels for the DM fallback family (worldgen.dm) and populate the terrain table.
/datum/worldgen_v2/tidal/proc/rd_tidal_predict_dm(list/fallback_turfs, list/seen_types, throttled, native_sea_area)
	var/size = plan_size
	var/count = size * size
	if(!islist(land) || length(land) != count || !islist(rubble) || !islist(cave_river) || !islist(cave_open))
		return FALSE
	var/yield_budget = rd_table_plan || throttled
	var/list/pred_surface = rd_table_turfs[1]
	var/list/pred_caves = rd_table_turfs[2]
	var/list/pred_reef = rd_table_turfs[3]
	rd_tidal_predicted[1] = pred_surface
	rd_tidal_predicted[2] = pred_caves
	rd_tidal_predicted[3] = pred_reef

	// Depth 3: reef (write directly into rd_table_turfs[3] without per-tile proc overhead)
	var/seen_seabed = FALSE
	var/seen_rubble = FALSE
	var/seen_reef = FALSE
	for(var/ly in 1 to size)
		var/row_offset = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row_offset + lx
			if(!land[idx])
				if(rubble[idx])
					pred_reef[idx] = /turf/open/misc/tidal_reef/rubble
					seen_rubble = TRUE
				else
					pred_reef[idx] = /turf/open/misc/tidal_reef
					seen_reef = TRUE
			else
				pred_reef[idx] = /turf/closed/mineral/tidal_seabed
				seen_seabed = TRUE
		if(throttled && !(ly % 16))
			SSovermap.worldgen_yield(yield_budget, min_iterations = 1)
	var/list/seen3 = rd_table_seen[3]
	if(seen_seabed)
		seen3[/turf/closed/mineral/tidal_seabed] = TRUE
		seen_types[/turf/closed/mineral/tidal_seabed] = TRUE
	if(seen_rubble)
		seen3[/turf/open/misc/tidal_reef/rubble] = TRUE
		seen_types[/turf/open/misc/tidal_reef/rubble] = TRUE
	if(seen_reef)
		seen3[/turf/open/misc/tidal_reef] = TRUE
		seen_types[/turf/open/misc/tidal_reef] = TRUE

	// Depth 2: caves and open water
	var/list/area_caves
	if(native_sea_area)
		area_caves = new /list(count)
		rd_table_areas[2] = area_caves
	var/seen_rock = FALSE
	var/seen_water = FALSE
	var/seen_cstream = FALSE
	var/seen_cdense = FALSE
	for(var/ly in 1 to size)
		var/row_offset = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row_offset + lx
			if(!land[idx])
				pred_caves[idx] = /turf/open/openspace/tidal_water
				if(area_caves)
					area_caves[idx] = /area/overmap_encounter/planetoid/tidal_sea
				seen_water = TRUE
			else if(cave_river[idx])
				pred_caves[idx] = /turf/open/water/beach/tidal_stream
				seen_cstream = TRUE
			else if(cave_open[idx])
				pred_caves[idx] = /turf/open/misc/asteroid/sand/beach/dense
				seen_cdense = TRUE
			else
				pred_caves[idx] = /turf/closed/mineral/random/beach
				seen_rock = TRUE
		if(throttled && !(ly % 16))
			SSovermap.worldgen_yield(yield_budget, min_iterations = 1)
	var/list/seen2 = rd_table_seen[2]
	if(seen_rock)
		seen2[/turf/closed/mineral/random/beach] = TRUE
		seen_types[/turf/closed/mineral/random/beach] = TRUE
	if(seen_water)
		seen2[/turf/open/openspace/tidal_water] = TRUE
		seen_types[/turf/open/openspace/tidal_water] = TRUE
	if(seen_cstream)
		seen2[/turf/open/water/beach/tidal_stream] = TRUE
		seen_types[/turf/open/water/beach/tidal_stream] = TRUE
	if(seen_cdense)
		seen2[/turf/open/misc/asteroid/sand/beach/dense] = TRUE
		seen_types[/turf/open/misc/asteroid/sand/beach/dense] = TRUE

	// Depth 1: surface (exact surface_turf() equivalence; sea_depth > 2 cannot touch any 8-neighbor cliff)
	var/seen_open_sea = FALSE
	var/seen_shallows = FALSE
	var/seen_canyon = FALSE
	var/seen_sdense = FALSE
	var/seen_pond = FALSE
	var/seen_sstream = FALSE
	var/seen_beach = FALSE
	for(var/ly in 1 to size)
		var/row_offset = (ly - 1) * size
		var/y0 = max(1, ly - 1)
		var/y1 = min(size, ly + 1)
		for(var/lx in 1 to size)
			var/idx = row_offset + lx
			if(!land[idx])
				var/sd = sea_depth[idx]
				if(-height[idx] < 0.04 || sd <= 1)
					var/near_cliff = FALSE
					if(sd <= 2)
						var/x0 = max(1, lx - 1)
						var/x1 = min(size, lx + 1)
						for(var/ny in y0 to y1)
							var/nrow = (ny - 1) * size
							for(var/nx in x0 to x1)
								if((nx != lx || ny != ly) && cliff[nrow + nx])
									near_cliff = TRUE
									break
							if(near_cliff)
								break
					if(near_cliff)
						pred_surface[idx] = /turf/open/water/beach/deep/tidal_open_sea
						seen_open_sea = TRUE
					else
						pred_surface[idx] = /turf/open/water/beach/tidal_shallows
						seen_shallows = TRUE
				else
					pred_surface[idx] = /turf/open/water/beach/deep/tidal_open_sea
					seen_open_sea = TRUE
			else if(canyon[idx])
				pred_surface[idx] = /turf/open/openspace/tidal_canyon
				seen_canyon = TRUE
			else if(cliff[idx])
				pred_surface[idx] = /turf/open/misc/asteroid/sand/beach/dense
				seen_sdense = TRUE
			else if(lake[idx])
				pred_surface[idx] = /turf/open/water/beach/tidal_pond
				seen_pond = TRUE
			else if(stream[idx])
				pred_surface[idx] = /turf/open/water/beach/tidal_stream
				seen_sstream = TRUE
			else
				pred_surface[idx] = /turf/open/misc/asteroid/sand/beach
				seen_beach = TRUE
		if(throttled && !(ly % 16))
			SSovermap.worldgen_yield(yield_budget, min_iterations = 1)
	var/list/seen1 = rd_table_seen[1]
	if(seen_open_sea)
		seen1[/turf/open/water/beach/deep/tidal_open_sea] = TRUE
		seen_types[/turf/open/water/beach/deep/tidal_open_sea] = TRUE
	if(seen_shallows)
		seen1[/turf/open/water/beach/tidal_shallows] = TRUE
		seen_types[/turf/open/water/beach/tidal_shallows] = TRUE
	if(seen_canyon)
		seen1[/turf/open/openspace/tidal_canyon] = TRUE
		seen_types[/turf/open/openspace/tidal_canyon] = TRUE
	if(seen_sdense)
		seen1[/turf/open/misc/asteroid/sand/beach/dense] = TRUE
		seen_types[/turf/open/misc/asteroid/sand/beach/dense] = TRUE
	if(seen_pond)
		seen1[/turf/open/water/beach/tidal_pond] = TRUE
		seen_types[/turf/open/water/beach/tidal_pond] = TRUE
	if(seen_sstream)
		seen1[/turf/open/water/beach/tidal_stream] = TRUE
		seen_types[/turf/open/water/beach/tidal_stream] = TRUE
	if(seen_beach)
		seen1[/turf/open/misc/asteroid/sand/beach] = TRUE
		seen_types[/turf/open/misc/asteroid/sand/beach] = TRUE
	return TRUE

// ---------------------------------------------------------------------------
// Fast replay paths (switch: beach_fast_replay)
// ---------------------------------------------------------------------------

/datum/worldgen_v2/tidal/seal_caves(datum/map_footprint/primary_fp, size, z, throttled)
	if(!rd_tidal_native_committed || !rd_tidal_predicted || !rd_feature_enabled("beach_fast_replay"))
		return ..(primary_fp, size, z, throttled)
	var/list/pred_caves = rd_tidal_predicted[2]
	if(!islist(pred_caves) || length(pred_caves) != size * size)
		return ..(primary_fp, size, z, throttled)
	var/yield_budget = rd_table_plan || throttled
	var/ox = primary_fp.low_x - 1
	var/oy = primary_fp.low_y - 1
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		var/y_edge = (ly == 1 || ly == size)
		for(var/lx in 1 to size)
			var/idx = row + lx
			if(pred_caves[idx] != /turf/open/openspace/tidal_water)
				continue
			var/needs_check = y_edge || lx == 1 || lx == size
			if(!needs_check)
				var/nb = pred_caves[idx + 1]
				if(nb != /turf/open/openspace/tidal_water && ispath(nb, /turf/open))
					needs_check = TRUE
			if(!needs_check)
				var/nb = pred_caves[idx - 1]
				if(nb != /turf/open/openspace/tidal_water && ispath(nb, /turf/open))
					needs_check = TRUE
			if(!needs_check)
				var/nb = pred_caves[idx + size]
				if(nb != /turf/open/openspace/tidal_water && ispath(nb, /turf/open))
					needs_check = TRUE
			if(!needs_check)
				var/nb = pred_caves[idx - size]
				if(nb != /turf/open/openspace/tidal_water && ispath(nb, /turf/open))
					needs_check = TRUE
			if(needs_check)
				tidal_seal(locate(ox + lx, oy + ly, z))
		if(throttled && !(ly % 16))
			SSovermap.worldgen_yield(yield_budget, min_iterations = 1)

/datum/worldgen_v2/tidal/realize_islands(datum/map_footprint/primary_fp, list/datum/space_level/levels, zone_band, throttled)
	if(!rd_tidal_native_committed || !rd_tidal_native_sea_area || !rd_tidal_predicted || !rd_feature_enabled("beach_fast_replay"))
		return ..(primary_fp, levels, zone_band, throttled)
	var/size = plan_size
	var/count = size * size
	var/yield_budget = rd_table_plan || throttled
	// Verify every predicted turf class has a learned baseturf entry; otherwise fall back to full replay.
	var/list/custom_baseturf_classes = list()
	for(var/depth in 1 to PLANET_STACK_DEPTH)
		var/list/pred_grid = rd_tidal_predicted[depth]
		if(!islist(pred_grid) || length(pred_grid) != count)
			return ..(primary_fp, levels, zone_band, throttled)
	for(var/turf/path as anything in islands.legend)
		if(!ispath(path, /turf))
			continue
		var/learned = GLOB.rd_tidal_place_baseturfs[path]
		if(isnull(learned))
			return ..(primary_fp, levels, zone_band, throttled)
		if(learned != RD_TIDAL_BASETURF_DEFAULT)
			custom_baseturf_classes[path] = learned

	log_mapping("Beach planet [plan_seed]")
	var/ox = primary_fp.low_x - 1
	var/oy = primary_fp.low_y - 1
	var/cave_z = levels[2].z_value

	// Banks + ground_painting setup (uses text2ascii instead of per-char copytext + text2num).
	var/list/datum/ground_painting/paintings = list()
	for(var/depth in 1 to 2)
		var/datum/ground_painting/painting = new(primary_fp, levels[depth].z_value, ox, oy, size)
		var/list/banks = islands.part("banks [depth]")
		var/water_str = banks["water"]
		var/own_str = banks["own"]
		var/list/wet_list = painting.wet
		var/list/fresh_list = painting.fresh
		for(var/i in 1 to count)
			wet_list[i] = text2ascii(water_str, i) - 48
			fresh_list[i] = text2ascii(own_str, i) - 48
			if(throttled && !(i % 1024))
				SSovermap.worldgen_yield(yield_budget, min_iterations = 1)
		paintings += painting

	// Populate painting.native and apply custom baseturfs only on classes that need them.
	// Surface (depth 1): no mineral/random replacement turfs exist; predicted types match live types.
	var/list/pred_surf = rd_tidal_predicted[1]
	paintings[1].native = pred_surf.Copy()
	if(length(custom_baseturf_classes))
		var/surf_z = levels[1].z_value
		for(var/ly in 1 to size)
			var/row = (ly - 1) * size
			for(var/lx in 1 to size)
				var/path = pred_surf[row + lx]
				var/learned = custom_baseturf_classes[path]
				if(learned)
					var/turf/tile = locate(ox + lx, oy + ly, surf_z)
					if(tile.type == path && tile.baseturfs != learned)
						tile.baseturfs = learned
			if(throttled && !(ly % 16))
				SSovermap.worldgen_yield(yield_budget, min_iterations = 1)

	// Caves (depth 2): read actual turf.type for random mineral walls (e.g. gibtonite ore rolls),
	// match place()'s assemble_baseturfs on rolled ores, and smooth queued cave rock before
	// draw_tile() appends slab overlays so rock-lip overlay order matches the DM path.
	var/list/pred_caves = rd_tidal_predicted[2]
	var/list/cave_native = pred_caves.Copy()
	paintings[2].native = cave_native
	var/has_custom_bt = length(custom_baseturf_classes)
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/path = pred_caves[idx]
			if(path == /turf/closed/mineral/random/beach/tidal || ispath(path, /turf/closed/mineral/random))
				var/turf/tile = locate(ox + lx, oy + ly, cave_z)
				cave_native[idx] = tile.type
				if(tile.type != path)
					tile.assemble_baseturfs(initial(tile.baseturfs) || tile.type)
				if(tile.smoothing_flags & SMOOTH_QUEUED)
					tile.smooth_icon()
			else if(has_custom_bt)
				var/learned = custom_baseturf_classes[path]
				if(learned)
					var/turf/tile = locate(ox + lx, oy + ly, cave_z)
					if(tile.type == path && tile.baseturfs != learned)
						tile.baseturfs = learned
		if(throttled && !(ly % 4))
			SSovermap.worldgen_yield(yield_budget, min_iterations = 1)

	rd_tidal_hits = count * PLANET_STACK_DEPTH
	seal_caves(primary_fp, size, cave_z, throttled)

	// Objects and ground looks (identical calls to the owner's build_entry, note_entry, draw_tile).
	for(var/depth in 1 to PLANET_STACK_DEPTH)
		var/z = levels[depth].z_value
		var/list/made = new(length(islands.looks))
		var/datum/ground_painting/painting = paintings[min(depth, 2)]
		var/known = depth <= 2
		for(var/ly in 1 to size)
			var/list/row = islands.part("row [depth] [ly]")
			if(!islist(row))
				continue
			for(var/list/entry as anything in row["o"])
				var/turf/spot = locate(ox + entry[1], oy + ly, z)
				var/obj/built = build_entry(entry, spot, zone_band)
				if(known)
					note_entry(entry, spot, built, depth, painting)
				if(throttled)
					SSovermap.worldgen_yield(yield_budget, min_iterations = 16)
			for(var/list/tile as anything in row["l"])
				draw_tile(locate(ox + tile[1], oy + ly, z), tile[2], made, painting, known)
				if(throttled)
					SSovermap.worldgen_yield(yield_budget, min_iterations = 8)
	for(var/datum/ground_painting/painting as anything in paintings)
		painting.watch()
	return TRUE

/datum/worldgen_v2/tidal/proc/rd_tidal_fast_replay_dm(datum/map_footprint/primary_fp, list/datum/space_level/levels, zone_band, throttled)
	var/size = plan_size
	var/ox = primary_fp.low_x
	var/oy = primary_fp.low_y
	var/surface_z = levels[1].z_value
	var/cave_z = levels[2].z_value
	var/yield_budget = rd_table_plan || throttled
	log_mapping("Tidal planet: layout [layout], seed [plan_seed]")
	rd_tidal_hits = size * size * PLANET_STACK_DEPTH

	// Seal the water where a cave opens onto it.
	for(var/ly in 2 to size - 1)
		var/row = (ly - 1) * size
		for(var/lx in 2 to size - 1)
			var/idx = row + lx
			if(land[idx])
				continue
			if(cave_open[idx + 1] || cave_open[idx - 1] || cave_open[idx + size] || cave_open[idx - size])
				new /obj/effect/abstract/tidal_seal(locate(ox + lx - 1, oy + ly - 1, cave_z))
		if(throttled && !(ly % 16))
			SSovermap.worldgen_yield(yield_budget, min_iterations = 1)

	// Rocky coast boulders and loose rock.
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			var/rock_path = rocks[row + lx]
			if(!rock_path)
				continue
			var/turf/surface = locate(ox + lx - 1, oy + ly - 1, surface_z)
			var/obj/structure/flora/rock/rock = new rock_path(surface)
			if(istype(rock, /obj/structure/flora/rock/tidal_boulder))
				var/obj/structure/flora/rock/tidal_boulder/boulder = rock
				boulder.ore_zone = zone_band
		if(throttled && !(ly % 16))
			SSovermap.worldgen_yield(yield_budget, min_iterations = 1)

	// Lower ladder first: the upper one links to it as it initializes.
	for(var/idx in ladders)
		var/lx = (idx - 1) % size + 1
		var/ly = round((idx - 1) / size) + 1
		new /obj/structure/ladder(locate(ox + lx - 1, oy + ly - 1, cave_z))
		new /obj/structure/ladder(locate(ox + lx - 1, oy + ly - 1, surface_z))
	return TRUE

// ---------------------------------------------------------------------------
// Top-level realize_stack() and place() wrappers
// ---------------------------------------------------------------------------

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
	rd_tidal_native_committed = FALSE
	rd_tidal_native_sea_area = rd_feature_enabled("beach_sea_area_native")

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
		? rd_tidal_predict_islands(fallback_turfs, seen_types, throttled, rd_tidal_native_sea_area) \
		: rd_tidal_predict_dm(fallback_turfs, seen_types, throttled, rd_tidal_native_sea_area)
	if(!predicted_ok)
		var/size = plan_size
		var/yield_budget = rd_table_plan || throttled
		for(var/depth in 1 to PLANET_STACK_DEPTH)
			rd_tidal_predicted[depth] = new /list(size * size)
			var/fb = fallback_turfs[depth]
			for(var/ly in 1 to size)
				for(var/lx in 1 to size)
					set_planned_turf(depth, lx, ly, fb)
				if(throttled && !(ly % 8))
					SSovermap.worldgen_yield(yield_budget, min_iterations = 1)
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

	rd_tidal_native_committed = predicted_ok
	var/cave_z_key = "[levels[2].z_value]"
	var/skip_sea_area = predicted_ok && rd_tidal_native_sea_area
	if(skip_sea_area)
		GLOB.rd_tidal_skip_sea_area_z[cave_z_key] = TRUE
		GLOB.rd_tidal_skip_sea_area_count++

	var/can_fast_dm = !islands && predicted_ok && rd_tidal_native_sea_area && rd_feature_enabled("beach_fast_replay")
	if(can_fast_dm)
		for(var/turf/seen_path as anything in seen_types)
			if(GLOB.rd_tidal_place_baseturfs[seen_path] != RD_TIDAL_BASETURF_DEFAULT)
				can_fast_dm = FALSE
				break

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("tidal_table_replay")
#endif
	if(can_fast_dm)
		. = rd_tidal_fast_replay_dm(primary_fp, levels, zone_band, throttled)
	else
		. = ..(primary_fp, levels, layer_areas, zone_band, throttled)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("tidal_table_replay")
#endif

	if(skip_sea_area)
		GLOB.rd_tidal_skip_sea_area_z -= cave_z_key
		GLOB.rd_tidal_skip_sea_area_count--

	var/family = islands ? "library" : "dm"
	WRITE_LOG(GLOB.worldgen_log, "RD_TIDAL_TABLE family=[family] layout=[layout || "islands"] seed=[plan_seed] size=[plan_size] predicted_ok=[predicted_ok] fast_replay=[rd_feature_enabled("beach_fast_replay")] native_sea=[rd_tidal_native_sea_area] hits=[rd_tidal_hits] misses=[rd_tidal_misses]")
	GLOB.rd_tidal_last_stats = list(
		"family" = family,
		"layout" = layout,
		"seed" = plan_seed,
		"size" = plan_size,
		"predicted_ok" = !!predicted_ok,
		"fast_replay" = !!rd_feature_enabled("beach_fast_replay"),
		"native_sea" = !!rd_tidal_native_sea_area,
		"hits" = rd_tidal_hits,
		"misses" = rd_tidal_misses,
	)
	rd_tidal_native_committed = FALSE
	rd_tidal_native_sea_area = FALSE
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
					if(target.type != turf_path && ispath(turf_path, /turf/closed/mineral/random))
						target.assemble_baseturfs(initial(target.baseturfs) || target.type)
					else if(learned != RD_TIDAL_BASETURF_DEFAULT && target.type == turf_path && target.baseturfs != learned)
						target.baseturfs = learned
					if(depth == 2 && (target.smoothing_flags & SMOOTH_QUEUED))
						target.smooth_icon()
					return target
	rd_tidal_misses++
	return ..(target, turf_path)

#undef RD_TIDAL_BASETURF_DEFAULT
#undef RD_TIDAL_SEA
#undef RD_TIDAL_LAND
#undef RD_TIDAL_LAYOUT_SINGLE
#undef RD_TIDAL_LAYOUT_CHAIN
#undef RD_TIDAL_LAYOUT_ATOLL
#undef RD_TIDAL_LAYOUT_BAY
