// =============================================================================
// WORLDGEN V2 — MULTI-Z DETERMINISTIC PLANNER & BOTTOM-UP REALIZER
//
// Two-phase architecture:
//   1. Plan (pure memory): Pass 1 coupled 3D geology -> Pass 2 south-facing
//      3-tier waterfall chains with NO_BRIDGE exclusion boxes -> Pass 3 dual
//      river & chasm root bridges -> Pass 4 sinuous single-tile-wide Z1 vein
//      network (anti-2x2 guard) -> Pass 5 vertical traversal & 3D BFS proof.
//   2. Realize Bottom-Up (Z1 -> Z2 -> Z3): paints turfs, rebuilds baseturfs,
//      attaches chasm cliffs, modular waterfalls, pulsing veins & traversal.
// =============================================================================

/// 24-bit IEEE-754 float-safe deterministic LCG (Hull-Dobell full period 32,768).
/// Never perturbs DM's global rand() state and produces exact identical maps across runs.
/datum/wg2_rng
	var/state = 1

/datum/wg2_rng/New(seed = 1)
	state = (abs(round(seed)) % 32767) + 1

/datum/wg2_rng/proc/next_float()
	state = (state * 485 + 6921) % 32768
	return state / 32768

/datum/wg2_rng/proc/rand_range(low, high)
	if(high <= low)
		return low
	return clamp(low + round(next_float() * (high - low + 1)), low, high)

/// Reusable base class for Worldgen v2 multi-z planet generators.
/datum/worldgen_v2
	var/plan_size = 123
	var/plan_seed = 1
	/// Opt in to the engine terrain-table install route (place_turf + commit_planned_terrain).
	var/uses_terrain_table = FALSE

/datum/worldgen_v2/proc/plan(seed, size = 123, throttled = FALSE)
	plan_seed = seed
	plan_size = size
	return TRUE

/datum/worldgen_v2/proc/audit_invariants()
	return list()

/datum/worldgen_v2/proc/realize_stack(datum/map_footprint/primary_fp, list/datum/space_level/levels, list/area/layer_areas, zone_band = ZONE_GREEN, throttled = TRUE)
	return TRUE

/datum/worldgen_v2/proc/generate_stack(datum/map_footprint/primary_fp, list/datum/space_level/levels, list/area/layer_areas, seed, zone_band = ZONE_GREEN, throttled = TRUE)
	var/size = primary_fp ? min(primary_fp.get_width(), primary_fp.get_height()) : PLANET_MIN_SIZE
	rd_table_zone_band = zone_band
	if(primary_fp && length(levels))
		rd_table_ox = primary_fp.low_x
		rd_table_oy = primary_fp.low_y
		rd_z_by_depth = new /list(length(levels))
		for(var/depth in 1 to length(levels))
			var/datum/space_level/level = levels[depth]
			rd_z_by_depth[depth] = level.z_value
	return plan(seed, size, throttled) && realize_stack(primary_fp, levels, layer_areas, zone_band, throttled)

/// Reference DM implementation of smooth bilinear value noise over a 1-based flat list [1 .. size*size].
/datum/worldgen_v2/proc/dm_build_smooth_noise(size, period, seed, throttled = FALSE)
	var/datum/wg2_rng/rng = new(seed)
	var/gw = round(size / period) + 4
	var/gh = round(size / period) + 4
	var/list/grid = new /list(gw * gh)
	for(var/i in 1 to gw * gh)
		grid[i] = rng.next_float()

	var/list/out = new /list(size * size)
	for(var/ly in 1 to size)
		var/fy = (ly - 1) / period
		var/iy = round(fy)
		var/ty = fy - iy
		var/sy = ty * ty * (3 - 2 * ty)
		var/row0 = iy * gw
		var/row1 = (iy + 1) * gw
		var/out_row = (ly - 1) * size
		for(var/lx in 1 to size)
			var/fx = (lx - 1) / period
			var/ix = round(fx)
			var/tx = fx - ix
			var/sx = tx * tx * (3 - 2 * tx)
			var/v00 = grid[row0 + ix + 1]
			var/v10 = grid[row0 + ix + 2]
			var/v01 = grid[row1 + ix + 1]
			var/v11 = grid[row1 + ix + 2]
			var/top_v = v00 + (v10 - v00) * sx
			var/bot_v = v01 + (v11 - v01) * sx
			out[out_row + lx] = top_v + (bot_v - top_v) * sy
		if(throttled)
			SSovermap.worldgen_yield(throttled, min_iterations = 1)
	return out

/// Smooth bilinear value noise over a 1-based flat list [1 .. size*size].
/datum/worldgen_v2/proc/build_smooth_noise(size, period, seed, throttled = FALSE)
	var/list/native = rd_grid_smooth_noise(size, period, seed, throttled)
	if(native)
		return native
	return dm_build_smooth_noise(size, period, seed, throttled)

/// Reference DM implementation of domain-warped 2-octave fBm.
/datum/worldgen_v2/proc/dm_build_warped_fbm(size, seed, scale = 24, warp_amp = 8, throttled = FALSE)
	var/list/wx = dm_build_smooth_noise(size, 32, seed + 101, throttled)
	var/list/wy = dm_build_smooth_noise(size, 32, seed + 202, throttled)
	var/list/b1 = dm_build_smooth_noise(size, scale, seed + 303, throttled)
	var/list/b2 = dm_build_smooth_noise(size, max(4, scale * 0.48), seed + 404, throttled)
	var/list/out = new /list(size * size)
	for(var/ly in 1 to size)
		var/row_base = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row_base + lx
			var/sx = clamp(round(lx + (wx[idx] - 0.5) * 2 * warp_amp), 1, size)
			var/sy = clamp(round(ly + (wy[idx] - 0.5) * 2 * warp_amp), 1, size)
			var/sidx = (sy - 1) * size + sx
			out[idx] = clamp(0.68 * b1[sidx] + 0.32 * b2[sidx], 0, 1)
		if(throttled)
			SSovermap.worldgen_yield(throttled, min_iterations = 1)
	return out

/// Domain-warped 2-octave fBm matching our Python Worldgen v2 prototype.
/datum/worldgen_v2/proc/build_warped_fbm(size, seed, scale = 24, warp_amp = 8, throttled = FALSE)
	var/list/native = rd_grid_warped_fbm(size, seed, scale, warp_amp, throttled)
	if(native)
		return native
	return dm_build_warped_fbm(size, seed, scale, warp_amp, throttled)

/// Reference DM implementation of majority-rule smoothing on a flat boolean mask.
/datum/worldgen_v2/proc/dm_smooth_bool_mask(list/mask, size, passes = 2, throttled = FALSE)
	var/list/cur = mask
	for(var/p in 1 to passes)
		var/list/nxt = cur.Copy()
		for(var/ly in 2 to size - 1)
			var/row = (ly - 1) * size
			for(var/lx in 2 to size - 1)
				var/idx = row + lx
				var/nb = (cur[idx + size] ? 1 : 0) + (cur[idx - size] ? 1 : 0) + (cur[idx + 1] ? 1 : 0) + (cur[idx - 1] ? 1 : 0)
				if(nb >= 3)
					nxt[idx] = TRUE
				else if(nb <= 1)
					nxt[idx] = FALSE
			if(throttled)
				SSovermap.worldgen_yield(throttled, min_iterations = 1)
		cur = nxt
	return cur

/// Majority-rule smoothing pass on a flat boolean mask (eliminates 1-tile pinholes).
/datum/worldgen_v2/proc/smooth_bool_mask(list/mask, size, passes = 2, throttled = FALSE)
	if(passes <= 0 || size <= 2)
		return mask
	var/list/native = rd_grid_smooth_mask(mask, size, passes, throttled)
	if(native)
		return native
	return dm_smooth_bool_mask(mask, size, passes, throttled)

/// Reference DM implementation of 4-connected Manhattan distance field.
/// When from_truthy is TRUE, measures steps on truthy mask cells to the nearest falsy cell (and vice versa).
/datum/worldgen_v2/proc/dm_build_distance_field(list/mask, size, from_truthy = TRUE, throttled = FALSE)
	var/count = size * size
	var/target = !!from_truthy
	var/list/dist = new /list(count)
	var/list/queue = new /list(count)
	var/tail = 0
	for(var/idx in 1 to count)
		if(!!mask[idx] == target)
			dist[idx] = -1
		else
			dist[idx] = 0
			queue[++tail] = idx
	var/head = 1
	while(head <= tail)
		var/idx = queue[head++]
		if(throttled && !(head % 2048))
			SSovermap.worldgen_yield(throttled, min_iterations = 1)
		var/lx = (idx - 1) % size + 1
		var/ly = round((idx - 1) / size) + 1
		var/next_dist = dist[idx] + 1
		if(lx < size && dist[idx + 1] == -1)
			dist[idx + 1] = next_dist
			queue[++tail] = idx + 1
		if(lx > 1 && dist[idx - 1] == -1)
			dist[idx - 1] = next_dist
			queue[++tail] = idx - 1
		if(ly < size && dist[idx + size] == -1)
			dist[idx + size] = next_dist
			queue[++tail] = idx + size
		if(ly > 1 && dist[idx - size] == -1)
			dist[idx - size] = next_dist
			queue[++tail] = idx - size
	for(var/idx in 1 to count)
		if(dist[idx] == -1)
			dist[idx] = size
	return dist

/// 4-connected Manhattan distance field over a flat mask [1 .. size*size].
/datum/worldgen_v2/proc/build_distance_field(list/mask, size, from_truthy = TRUE, throttled = FALSE)
	var/list/native = rd_grid_distance_field(mask, size, from_truthy, throttled)
	if(native)
		return native
	return dm_build_distance_field(mask, size, from_truthy, throttled)

/// Reference DM implementation of 4-connected flood reachability over walkable cells.
/// When seed_truthy is null, seeds is a list of 1-based cell indices; otherwise seeds is a flat mask
/// where cells matching !!seeds[idx] == !!seed_truthy act as initial seeds.
/datum/worldgen_v2/proc/dm_build_flood_reach(list/walkable, list/seeds, size, seed_truthy = null, throttled = FALSE)
	var/count = size * size
	var/list/reached = new /list(count)
	var/list/queue = new /list(count)
	var/tail = 0
	if(isnull(seed_truthy))
		for(var/idx in seeds)
			if(idx >= 1 && idx <= count && !reached[idx])
				reached[idx] = TRUE
				queue[++tail] = idx
	else
		var/want = !!seed_truthy
		for(var/idx in 1 to count)
			if(!!seeds[idx] == want)
				reached[idx] = TRUE
				queue[++tail] = idx
	var/head = 1
	while(head <= tail)
		var/idx = queue[head++]
		if(throttled && !(head % 2048))
			SSovermap.worldgen_yield(throttled, min_iterations = 1)
		var/lx = (idx - 1) % size + 1
		var/ly = round((idx - 1) / size) + 1
		if(lx < size && !reached[idx + 1] && walkable[idx + 1])
			reached[idx + 1] = TRUE
			queue[++tail] = idx + 1
		if(lx > 1 && !reached[idx - 1] && walkable[idx - 1])
			reached[idx - 1] = TRUE
			queue[++tail] = idx - 1
		if(ly < size && !reached[idx + size] && walkable[idx + size])
			reached[idx + size] = TRUE
			queue[++tail] = idx + size
		if(ly > 1 && !reached[idx - size] && walkable[idx - size])
			reached[idx - size] = TRUE
			queue[++tail] = idx - size
	return reached

/// 4-connected flood reachability over walkable cells from seed indices or a seed mask.
/datum/worldgen_v2/proc/build_flood_reach(list/walkable, list/seeds, size, seed_truthy = null, throttled = FALSE)
	var/list/native = rd_grid_flood_reach(walkable, seeds, size, seed_truthy, throttled)
	if(native)
		return native
	return dm_build_flood_reach(walkable, seeds, size, seed_truthy, throttled)

/// Reference DM implementation of 4-connected weighted Dijkstra shortest path
/// using a 1-based binary min-heap and +x/-x/+y/-y neighbor order.
/// Positive entries in `costs` are step costs; null or <= 0 entries are impassable.
/// Returns a 1-based list of cell indices from dst_idx back to src_idx, or empty if unreachable.
/datum/worldgen_v2/proc/dm_build_weighted_path(list/costs, size, src_idx, dst_idx, min_x = 1, max_x = size, min_y = 1, max_y = size, throttled = FALSE)
	var/total = size * size
	var/list/dist_map = new /list(total)
	var/list/prev_map = new /list(total)
	var/list/heap_k = list(0)
	var/list/heap_v = list(src_idx)
	dist_map[src_idx] = 0
	var/found = FALSE
	var/steps = 0

	while(length(heap_k))
		var/cur_d = heap_k[1]
		var/cur_idx = heap_v[1]
		var/last = length(heap_k)
		if(last == 1)
			heap_k.len = 0
			heap_v.len = 0
		else
			heap_k[1] = heap_k[last]
			heap_v[1] = heap_v[last]
			heap_k.len = last - 1
			heap_v.len = last - 1
			var/p = 1
			var/n = last - 1
			while(TRUE)
				var/l = p * 2
				var/r = l + 1
				var/sm = p
				if(l <= n && heap_k[l] < heap_k[sm])
					sm = l
				if(r <= n && heap_k[r] < heap_k[sm])
					sm = r
				if(sm == p)
					break
				var/tk = heap_k[p]
				var/tv = heap_v[p]
				heap_k[p] = heap_k[sm]
				heap_v[p] = heap_v[sm]
				heap_k[sm] = tk
				heap_v[sm] = tv
				p = sm

		if(!isnull(dist_map[cur_idx]) && cur_d > dist_map[cur_idx])
			continue
		if(cur_idx == dst_idx)
			found = TRUE
			break

		var/cx = ((cur_idx - 1) % size) + 1
		var/cy = round((cur_idx - 1) / size) + 1
		for(var/dir_i in 1 to 4)
			var/nx = cx
			var/ny = cy
			switch(dir_i)
				if(1) nx++
				if(2) nx--
				if(3) ny++
				if(4) ny--
			if(nx < min_x || nx > max_x || ny < min_y || ny > max_y)
				continue
			var/nidx = (ny - 1) * size + nx
			var/step_cost = costs[nidx]
			if(!isnum(step_cost) || step_cost <= 0)
				continue
			var/nd = cur_d + step_cost
			if(isnull(dist_map[nidx]) || nd < dist_map[nidx])
				dist_map[nidx] = nd
				prev_map[nidx] = cur_idx
				heap_k += nd
				heap_v += nidx
				var/c = length(heap_k)
				while(c > 1)
					var/par = round(c / 2)
					if(heap_k[par] <= heap_k[c])
						break
					var/tk = heap_k[par]
					var/tv = heap_v[par]
					heap_k[par] = heap_k[c]
					heap_v[par] = heap_v[c]
					heap_k[c] = tk
					heap_v[c] = tv
					c = par
		steps++
		if(throttled && (steps % 128) == 0)
			SSovermap.worldgen_yield(throttled, min_iterations = 1)

	if(!found)
		return list()
	var/list/path = list()
	var/cur = dst_idx
	while(cur)
		path += cur
		cur = prev_map[cur]
	return path

/// 4-connected weighted Dijkstra shortest path over a flat cost grid [1 .. size*size].
/datum/worldgen_v2/proc/build_weighted_path(list/costs, size, src_idx, dst_idx, min_x = 1, max_x = size, min_y = 1, max_y = size, throttled = FALSE)
	var/list/native = rd_grid_weighted_path(costs, size, src_idx, dst_idx, min_x, max_x, min_y, max_y, throttled)
	if(native)
		return native
	return dm_build_weighted_path(costs, size, src_idx, dst_idx, min_x, max_x, min_y, max_y, throttled)

// =============================================================================
// MYCELIAL ABYSS 3-TIER WORLDGEN V2 IMPLEMENTATION
// Coordinate convention: BYOND native 1-based (lx, ly) where ly = 1 is SOUTH
// (dock landing strip) and ly = size is NORTH (deep canopy / Sovereign Sanctum).
// All waterfalls pour SOUTH (-ly).
// =============================================================================

/datum/worldgen_v2/mycelial_abyss
	var/dock_top_y = 46
	var/list/z3_grid
	var/list/z2_grid
	var/list/z1_grid
	var/list/z1_vein
	var/list/no_bridge_z2
	var/list/wf_z3_kind
	var/list/wf_z3_mode
	var/list/wf_z2_kind
	var/list/wf_z2_mode
	var/list/wf_z1_kind
	var/list/wf_z1_mode
	var/list/ramps_32
	var/list/ramps_21
	var/list/cushions_z2
	var/list/updrafts_z1
	var/list/updrafts_z2
	var/list/tap_roots_z1
	var/list/wf_z1_shores
	var/sanctum_cx = 60
	var/sanctum_cy = 92
	var/waterfall_count = 0
	var/river_bridge_count = 0
	var/chasm_bridge_count = 0
	var/sanctum_reachable = FALSE
	var/list/placed_landmarks

/datum/worldgen_v2/mycelial_abyss/proc/horiz_mode(zero_idx, width)
	if(width <= 1)
		return "single"
	if(zero_idx == 0)
		return "left"
	if(zero_idx == width - 1)
		return "right"
	return "mid"

/datum/worldgen_v2/mycelial_abyss/proc/is_z3_walk(val)
	return val != WG2_OPEN && val != WG2_Z3_WATER

/datum/worldgen_v2/mycelial_abyss/proc/is_z2_walk(val)
	return val != WG2_OPEN && val != WG2_Z2_WALL && val != WG2_Z2_WATER

/datum/worldgen_v2/mycelial_abyss/proc/is_z1_walk(val)
	return val != WG2_Z1_WALL && val != WG2_Z1_WATER

/datum/worldgen_v2/mycelial_abyss/proc/dist_2d(x1, y1, x2, y2)
	var/dx = x1 - x2
	var/dy = y1 - y2
	return sqrt(dx * dx + dy * dy)

/datum/worldgen_v2/mycelial_abyss/plan(seed, size = 123, throttled = FALSE)
	. = ..()
	var/total = size * size
	var/datum/wg2_rng/rng = new(seed)
	var/datum/rd_planet_plan/recipe_budget = istype(throttled, /datum/rd_planet_plan) ? throttled : (throttled ? SSovermap.worldgen_recipe_budget : null)

	z3_grid = new /list(total)
	z2_grid = new /list(total)
	z1_grid = new /list(total)
	z1_vein = new /list(total)
	no_bridge_z2 = new /list(total)
	wf_z3_kind = new /list(total)
	wf_z3_mode = new /list(total)
	wf_z2_kind = new /list(total)
	wf_z2_mode = new /list(total)
	wf_z1_kind = new /list(total)
	wf_z1_mode = new /list(total)
	ramps_32 = list()
	ramps_21 = list()
	cushions_z2 = list()
	updrafts_z1 = list()
	updrafts_z2 = list()
	tap_roots_z1 = list()
	wf_z1_shores = list()
	waterfall_count = 0
	river_bridge_count = 0
	chasm_bridge_count = 0
	sanctum_reachable = FALSE

	// =========================================================================
	// PASS 1: Coupled 3D Macro-Geology + Multi-Biome Regions (9 Sub-Biomes!)
	// =========================================================================
	var/list/canopy_f
	var/list/terrace_f
	var/list/cavern_f
	var/list/moisture_f
	var/list/biome_f
	var/list/fbm_batch = rd_grid_pipeline(size, list(
		list("name" = "canopy_f", "op" = "warped_fbm", "seed" = seed + 1, "scale" = 24, "warp_amp" = 9),
		list("name" = "terrace_f", "op" = "warped_fbm", "seed" = seed + 2, "scale" = 22, "warp_amp" = 8),
		list("name" = "cavern_f", "op" = "warped_fbm", "seed" = seed + 3, "scale" = 20, "warp_amp" = 7.5),
		list("name" = "moisture_f", "op" = "warped_fbm", "seed" = seed + 4, "scale" = 18, "warp_amp" = 6),
		list("name" = "biome_f", "op" = "warped_fbm", "seed" = seed + 5, "scale" = 26, "warp_amp" = 8),
	), null, null, throttled)
	if(fbm_batch)
		canopy_f = fbm_batch["canopy_f"]
		terrace_f = fbm_batch["terrace_f"]
		cavern_f = fbm_batch["cavern_f"]
		moisture_f = fbm_batch["moisture_f"]
		biome_f = fbm_batch["biome_f"]
	else
		canopy_f = build_warped_fbm(size, seed + 1, 24, 9, throttled)
		terrace_f = build_warped_fbm(size, seed + 2, 22, 8, throttled)
		cavern_f = build_warped_fbm(size, seed + 3, 20, 7.5, throttled)
		moisture_f = build_warped_fbm(size, seed + 4, 18, 6, throttled)
		biome_f = build_warped_fbm(size, seed + 5, 26, 8, throttled)

	var/list/z3_solid = new /list(total)
	var/list/z2_open = new /list(total)
	var/list/z2_elev = new /list(total)
	var/list/z1_open = new /list(total)

	var/overlook_cy = dock_top_y + 16
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		var/dock_blend = clamp(((dock_top_y + 8) - ly) / 10, 0, 1)
		var/ov_d = (ly - overlook_cy) / 9
		var/ov_bell = 1 / (1 + ov_d * ov_d * 1.4)
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/edge_d = min(min(lx - 1, size - lx), min(ly - 1, size - ly))
			var/border_boost = clamp((7 - edge_d) / 7, 0, 1) * 0.45
			var/overlook_dip = ov_bell * 0.16 * clamp((edge_d - 6) / 8, 0, 1)
			var/z3_e = clamp(canopy_f[idx] + border_boost + dock_blend * 0.65 - overlook_dip, 0, 1)
			z3_solid[idx] = (z3_e >= 0.46)

			var/z2_e = clamp(0.55 * terrace_f[idx] + 0.35 * (1 - canopy_f[idx] * 0.5) + border_boost * 0.3, 0, 1)
			z2_elev[idx] = z2_e
			z2_open[idx] = (z2_e < 0.41 && edge_d > 7 && ly > 10)
			z1_open[idx] = (cavern_f[idx] > 0.38 && edge_d >= 5)
		if(throttled)
			SSovermap.worldgen_yield(throttled, min_iterations = 1)

	z3_solid = smooth_bool_mask(z3_solid, size, 2, throttled)
	z2_open = smooth_bool_mask(z2_open, size, 2, throttled)
	for(var/i in 1 to total)
		if(z2_open[i])
			z1_open[i] = TRUE
	z1_open = smooth_bool_mask(z1_open, size, 2, throttled)

	// Hard border & Z3 south landing shelf locks (zero openspace holes on the twin berth strip!)
	var/berth_cx = size * 0.5
	var/berth_cy = 24
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/edge_d = min(min(lx - 1, size - lx), min(ly - 1, size - ly))
			if(ly <= dock_top_y + 2 || ly >= size - 4 || lx <= 5 || lx >= size - 4)
				z3_solid[idx] = TRUE
			if(z2_open[idx])
				z1_open[idx] = TRUE
			if(ly <= 4 || ly >= size - 3 || lx <= 4 || lx >= size - 3)
				z1_open[idx] = FALSE

			// Paint Z3 Canopy Shelf (3 distinct surface biomes: Slate Highlands, Emerald Forest, Amber Spore-Meadow)
			if(!z3_solid[idx])
				z3_grid[idx] = WG2_OPEN
			else
				var/dx_b = abs(lx - berth_cx) / 44
				var/dy_b = abs(ly - berth_cy) / 17
				var/d4 = dx_b * dx_b * dx_b * dx_b + dy_b * dy_b * dy_b * dy_b
				var/pad_dist = sqrt(sqrt(d4)) + (moisture_f[idx] - 0.5) * 0.42 + (canopy_f[idx] - 0.5) * 0.25
				if(pad_dist < 0.88 && moisture_f[idx] < 0.62)
					z3_grid[idx] = WG2_Z3_STONE
				else if(ly > dock_top_y + 2 && biome_f[idx] > 0.58 && moisture_f[idx] <= 0.58)
					z3_grid[idx] = WG2_Z3_AMBER
				else if(moisture_f[idx] > 0.48)
					z3_grid[idx] = WG2_Z3_MOSS
				else
					z3_grid[idx] = WG2_Z3_LOAM

			// Paint Z2 Root Terraces (3 distinct mid-layer biomes: Lantern-Grove, Amber Fen, Crystal Terrace Canyon)
			if(z2_open[idx])
				z2_grid[idx] = WG2_OPEN
			else if((z2_elev[idx] > 0.72 && z3_solid[idx]) || edge_d < 4)
				z2_grid[idx] = WG2_Z2_WALL
			else if(biome_f[idx] > 0.59 && moisture_f[idx] <= 0.54)
				z2_grid[idx] = WG2_Z2_CRYSTAL
			else if(moisture_f[idx] > 0.50)
				z2_grid[idx] = WG2_Z2_LICHEN
			else
				z2_grid[idx] = WG2_Z2_HUMUS

			// Paint Z1 Mycelial Abyss
			if(!z1_open[idx])
				z1_grid[idx] = WG2_Z1_WALL
			else if(moisture_f[idx] > 0.56)
				z1_grid[idx] = WG2_Z1_CARPET
			else
				z1_grid[idx] = WG2_Z1_BASALT
		if(throttled)
			SSovermap.worldgen_yield(throttled, min_iterations = 1)

	// Stamp vaulted Sovereign Sanctum in the deep northern Z1 interior
	sanctum_cx = rng.rand_range(24, size - 24)
	sanctum_cy = rng.rand_range(size - 42, size - 20)
	for(var/ly in max(7, sanctum_cy - 11) to min(size - 6, sanctum_cy + 11))
		var/row = (ly - 1) * size
		for(var/lx in max(7, sanctum_cx - 12) to min(size - 6, sanctum_cx + 12))
			var/dx = (lx - sanctum_cx) / 1.15
			var/dy = (ly - sanctum_cy) / 0.92
			if(sqrt(dx * dx + dy * dy) <= 9.5)
				z1_grid[row + lx] = WG2_Z1_SANCTUM
	// Clear vaulted approach hallway extending SOUTH from Sanctum
	for(var/ly in max(6, sanctum_cy - 15) to max(6, sanctum_cy - 8))
		var/row = (ly - 1) * size
		for(var/lx in max(6, sanctum_cx - 2) to min(size - 5, sanctum_cx + 2))
			z1_grid[row + lx] = WG2_Z1_BASALT

	// =========================================================================
	// PASS 2: WATERFALL SOLVER (South-Facing Cliff -> Z2 Pool -> Offset River -> Z2->Z1 Drop)
	// =========================================================================
	var/list/wf_candidates = list()
	var/list/wf_scores = new /list(total)
	for(var/ly in (dock_top_y + 12) to (size - 18))
		recipe_budget?.check_budget(1)
		var/row = (ly - 1) * size
		for(var/lx in 16 to (size - 20))
			var/idx = row + lx
			var/c0 = z3_grid[idx]
			var/c1 = z3_grid[idx + 1]
			if((c0 != WG2_Z3_LOAM && c0 != WG2_Z3_MOSS && c0 != WG2_Z3_AMBER) || (c1 != WG2_Z3_LOAM && c1 != WG2_Z3_MOSS && c1 != WG2_Z3_AMBER))
				continue
			if(z3_grid[idx - 1] == WG2_OPEN || z3_grid[idx + 2] == WG2_OPEN)
				continue
			// Require 4-wide x 3-deep clean Z3 openspace bay SOUTH (ly-3..ly-1, lx-1..lx+2)
			var/bay_ok = TRUE
			for(var/by in (ly - 3) to (ly - 1))
				var/brow = (by - 1) * size
				for(var/bx in (lx - 1) to (lx + 2))
					if(z3_grid[brow + bx] != WG2_OPEN)
						bay_ok = FALSE
						break
				if(!bay_ok)
					break
			if(!bay_ok)
				continue
			// Require solid Z3 plateau depth NORTH (ly+1..ly+3, lx-1..lx+2)
			var/back_ok = TRUE
			for(var/by in (ly + 1) to (ly + 3))
				var/brow = (by - 1) * size
				for(var/bx in (lx - 1) to (lx + 2))
					if(z3_grid[brow + bx] == WG2_OPEN)
						back_ok = FALSE
						break
				if(!back_ok)
					break
			if(!back_ok)
				continue
			var/sc = moisture_f[idx] + (z2_grid[(ly - 3) * size + lx] != WG2_Z2_WALL ? 0.35 : 0)
			wf_candidates += idx
			wf_scores[idx] = sc

	// Greedy top-score selection with >= 24 tile spacing (target 3 cascades)
	var/list/used_wf_x = list()
	var/list/used_wf_y = list()
	var/list/remaining_cands = wf_candidates.Copy()
	while(waterfall_count < 3 && length(remaining_cands))
		recipe_budget?.check_budget(1)
		var/best_idx = 0
		var/best_sc = -999
		for(var/c_idx in remaining_cands)
			if(wf_scores[c_idx] > best_sc)
				best_sc = wf_scores[c_idx]
				best_idx = c_idx
		if(!best_idx)
			break
		remaining_cands -= best_idx
		var/lx = ((best_idx - 1) % size) + 1
		var/ly = round((best_idx - 1) / size) + 1
		var/too_close = FALSE
		for(var/ui in 1 to length(used_wf_x))
			if(dist_2d(lx, ly, used_wf_x[ui], used_wf_y[ui]) < 24)
				too_close = TRUE
				break
		if(too_close)
			continue
		carve_waterfall_chain(lx, ly, size)
		used_wf_x += lx
		used_wf_y += ly
		if(throttled)
			SSovermap.worldgen_yield(throttled, min_iterations = 1)

	// =========================================================================
	// PASS 3B: CHASM-SPANNING ROOT BRIDGES (Straight 3..7 tile E-W Z2 Openspace Spans)
	// =========================================================================
	var/list/chasm_bx = list()
	var/list/chasm_by = list()
	for(var/ly in 16 to (size - 16) step 3)
		recipe_budget?.check_budget(1)
		if(chasm_bridge_count >= 5)
			break
		var/row = (ly - 1) * size
		for(var/lx in 14 to (size - 22))
			if(chasm_bridge_count >= 5)
				break
			var/c_start = z2_grid[row + lx]
			if((c_start != WG2_Z2_HUMUS && c_start != WG2_Z2_LICHEN && c_start != WG2_Z2_CRYSTAL) || z2_grid[row + lx + 1] != WG2_OPEN)
				continue
			var/span = 0
			while(lx + 1 + span < size - 12 && z2_grid[row + lx + 1 + span] == WG2_OPEN && span < 8)
				span++
			if(span < 3 || span > 7)
				continue
			var/end_x = lx + 1 + span
			var/c_end = z2_grid[row + end_x]
			if(c_end != WG2_Z2_HUMUS && c_end != WG2_Z2_LICHEN && c_end != WG2_Z2_CRYSTAL)
				continue
			// Require 2-tile deep solid approaches on both ends
			var/c_pre = z2_grid[row + lx - 1]
			var/c_post = z2_grid[row + end_x + 1]
			if((c_pre != WG2_Z2_HUMUS && c_pre != WG2_Z2_LICHEN && c_pre != WG2_Z2_CRYSTAL) || (c_post != WG2_Z2_HUMUS && c_post != WG2_Z2_LICHEN && c_post != WG2_Z2_CRYSTAL))
				continue
			// Strictly clear of waterfall exclusion boxes & curtains
			var/blocked = FALSE
			for(var/bx in (lx + 1) to (end_x - 1))
				var/bidx = row + bx
				if(no_bridge_z2[bidx] || wf_z2_kind[bidx] || wf_z2_kind[bidx + size])
					blocked = TRUE
					break
			if(blocked)
				continue
			var/mid_x = lx + 1 + round(span / 2)
			if(z2_grid[(ly - 2) * size + mid_x] != WG2_OPEN && z2_grid[ly * size + mid_x] != WG2_OPEN)
				continue
			var/too_near = FALSE
			for(var/ci in 1 to length(chasm_bx))
				if(dist_2d(mid_x, ly, chasm_bx[ci], chasm_by[ci]) < 18)
					too_near = TRUE
					break
			if(too_near)
				continue
			for(var/bx in (lx + 1) to (end_x - 1))
				z2_grid[row + bx] = WG2_Z2_BRIDGE_OPEN
			chasm_bx += mid_x
			chasm_by += ly
			chasm_bridge_count++

	// =========================================================================
	// PASS 4: SINGLE-TILE-WIDE BRANCHING Z1 MYCELIAL VEIN TREE (ZERO 2x2 LOOPS!)
	// =========================================================================
	var/list/vein_nodes = list((sanctum_cy - 11) * size + sanctum_cx)
	for(var/attempt in 1 to 180)
		if(length(tap_roots_z1) >= 5)
			break
		var/tx = rng.rand_range(10, size - 10)
		var/ty = rng.rand_range(10, size - 10)
		var/tidx = (ty - 1) * size + tx
		if(z1_grid[tidx] != WG2_Z1_BASALT && z1_grid[tidx] != WG2_Z1_CARPET)
			continue
		var/far_ok = TRUE
		for(var/nidx in vein_nodes)
			var/nx = ((nidx - 1) % size) + 1
			var/ny = round((nidx - 1) / size) + 1
			if(dist_2d(tx, ty, nx, ny) < 22)
				far_ok = FALSE
				break
		if(far_ok)
			tap_roots_z1 += tidx
			vein_nodes += tidx
	for(var/sidx in wf_z1_shores)
		if(z1_grid[sidx] == WG2_Z1_BASALT || z1_grid[sidx] == WG2_Z1_CARPET)
			vein_nodes += sidx

	var/list/vein_noise = build_warped_fbm(size, seed + 777, 11, 4.5, throttled)
	var/list/vein_costs = new /list(total)
	for(var/i in 1 to total)
		var/cell = z1_grid[i]
		if(cell == WG2_Z1_BASALT || cell == WG2_Z1_CARPET)
			vein_costs[i] = z1_vein[i] ? 0.35 : (1 + 4.8 * vein_noise[i])
	var/list/connected = list(vein_nodes[1])
	var/list/rem_nodes = vein_nodes.Copy(2)
	while(length(rem_nodes))
		var/best_a = 0
		var/best_b = 0
		var/best_d = 999999
		for(var/a in connected)
			var/ax = ((a - 1) % size) + 1
			var/ay = round((a - 1) / size) + 1
			for(var/b in rem_nodes)
				var/bx = ((b - 1) % size) + 1
				var/by = round((b - 1) / size) + 1
				var/d = dist_2d(ax, ay, bx, by)
				if(d < best_d)
					best_d = d
					best_a = a
					best_b = b
		if(!best_b)
			break
		carve_vein_path_dijkstra(best_a, best_b, size, vein_noise, throttled, vein_costs)
		connected += best_b
		rem_nodes -= best_b

	// =========================================================================
	// PASS 5: GUARANTEED VERTICAL TRAVERSAL & 3D BIDIRECTIONAL BFS PROOF
	// =========================================================================
	// 5A: Z3 <-> Z2 Root Ramps (dir=NORTH climbs from Z2(lx,ly) UP onto Z3(lx,ly+1))
	// Prefer existing Z2 cliff walls directly north (idx+size) so ramps visibly climb a cliff face;
	// fallback anchors a 1-tile terrace cliff buttress behind the stair if safe.
	for(var/pass_mode in list(1, 2))
		for(var/ly in (dock_top_y + 4) to (size - 14))
			recipe_budget?.check_budget(1)
			if(length(ramps_32) >= 5)
				break
			var/row = (ly - 1) * size
			for(var/lx in 10 to (size - 10))
				if(length(ramps_32) >= 5)
					break
				var/idx = row + lx
				if(is_z3_walk(z3_grid[idx + size]) && z3_grid[idx] == WG2_OPEN && is_z2_walk(z2_grid[idx]) && is_z2_walk(z2_grid[idx - size]))
					if(wf_z3_kind[idx] || wf_z2_kind[idx] || no_bridge_z2[idx])
						continue
					var/north_z2 = z2_grid[idx + size]
					if(pass_mode == 1 && north_z2 != WG2_Z2_WALL)
						continue
					if(pass_mode == 2 && (north_z2 == WG2_Z2_BRIDGE_WATER || north_z2 == WG2_Z2_BRIDGE_OPEN || north_z2 == WG2_Z2_WATER || wf_z2_kind[idx + size]))
						continue
					if(far_from_all(lx, ly, ramps_32, size, 20))
						if(pass_mode == 2 && north_z2 != WG2_Z2_WALL)
							z2_grid[idx + size] = WG2_Z2_WALL
						ramps_32 += idx

	// 5B: Z2 <-> Z1 Root Ramps (dir=NORTH climbs from Z1(lx,ly) UP onto Z2(lx,ly+1))
	for(var/pass_mode in list(1, 2))
		for(var/ly in 14 to (size - 12))
			recipe_budget?.check_budget(1)
			if(length(ramps_21) >= 5)
				break
			var/row = (ly - 1) * size
			for(var/lx in 10 to (size - 10))
				if(length(ramps_21) >= 5)
					break
				var/idx = row + lx
				if(is_z2_walk(z2_grid[idx + size]) && z2_grid[idx] == WG2_OPEN && is_z1_walk(z1_grid[idx]) && is_z1_walk(z1_grid[idx - size]))
					if(wf_z2_kind[idx] || wf_z1_kind[idx])
						continue
					var/north_z1 = z1_grid[idx + size]
					if(pass_mode == 1 && north_z1 != WG2_Z1_WALL)
						continue
					if(pass_mode == 2 && (north_z1 == WG2_Z1_SANCTUM || north_z1 == WG2_Z1_WATER || wf_z1_kind[idx + size]))
						continue
					if(far_from_all(lx, ly, ramps_21, size, 18))
						if(pass_mode == 2 && north_z1 != WG2_Z1_WALL)
							z1_grid[idx + size] = WG2_Z1_WALL
						ramps_21 += idx

	// 5C: Cushion-Cap Safe Drop Pads on Z2 directly below scenic Z3 cliff edges
	for(var/ly in (dock_top_y + 4) to (size - 14))
		recipe_budget?.check_budget(1)
		if(length(cushions_z2) >= 6)
			break
		var/row = (ly - 1) * size
		for(var/lx in 10 to (size - 10))
			if(length(cushions_z2) >= 6)
				break
			var/idx = row + lx
			if(z3_grid[idx] == WG2_OPEN && is_z2_walk(z2_grid[idx]) && !wf_z3_kind[idx] && !wf_z2_kind[idx])
				if(is_z3_walk(z3_grid[idx + size]) || is_z3_walk(z3_grid[idx - 1]) || is_z3_walk(z3_grid[idx + 1]))
					if(far_from_all(lx, ly, cushions_z2 + ramps_32, size, 16))
						cushions_z2 += idx

	// 5D: Updraft Spore-Chimneys (Z1 -> Z2 and Z2 -> Z3, with guaranteed >= 2 Z1 vent fallback!)
	for(var/min_sep in list(18, 9))
		for(var/ly in 14 to (size - 12))
			recipe_budget?.check_budget(1)
			if(length(updrafts_z1) >= 4)
				break
			var/row = (ly - 1) * size
			for(var/lx in 12 to (size - 12))
				if(length(updrafts_z1) >= 4)
					break
				var/idx = row + lx
				if(is_z1_walk(z1_grid[idx]) && z2_grid[idx] == WG2_OPEN && !wf_z1_kind[idx] && !wf_z2_kind[idx])
					if(is_z2_walk(z2_grid[idx + size]) || is_z2_walk(z2_grid[idx - size]) || is_z2_walk(z2_grid[idx + 1]) || is_z2_walk(z2_grid[idx - 1]))
						if(far_from_all(lx, ly, updrafts_z1 + ramps_21, size, min_sep))
							updrafts_z1 += idx
	if(length(updrafts_z1) < 2)
		for(var/ly in 22 to (size - 20) step 6)
			recipe_budget?.check_budget(1)
			if(length(updrafts_z1) >= 2)
				break
			var/row = (ly - 1) * size
			for(var/lx in 18 to (size - 18) step 6)
				if(length(updrafts_z1) >= 2)
					break
				var/idx = row + lx
				if(!is_z1_walk(z1_grid[idx]))
					continue
				if(z2_grid[idx] != WG2_Z2_HUMUS && z2_grid[idx] != WG2_Z2_LICHEN && z2_grid[idx] != WG2_Z2_CRYSTAL)
					continue
				if(no_bridge_z2[idx] || wf_z2_kind[idx])
					continue
				var/clear_ring = TRUE
				for(var/dy in -2 to 2)
					var/r2 = (ly + dy - 1) * size
					for(var/dx in -2 to 2)
						var/cell = z2_grid[r2 + lx + dx]
						if(cell == WG2_Z2_WATER || cell == WG2_Z2_WALL || cell == WG2_Z2_BRIDGE_WATER || cell == WG2_Z2_BRIDGE_OPEN)
							clear_ring = FALSE
							break
					if(!clear_ring)
						break
				if(clear_ring && far_from_all(lx, ly, updrafts_z1 + ramps_21, size, 22))
					z2_grid[idx] = WG2_OPEN
					updrafts_z1 += idx

	for(var/ly in (dock_top_y + 4) to (size - 14))
		recipe_budget?.check_budget(1)
		if(length(updrafts_z2) >= 4)
			break
		var/row = (ly - 1) * size
		for(var/lx in 12 to (size - 12))
			if(length(updrafts_z2) >= 4)
				break
			var/idx = row + lx
			if(is_z2_walk(z2_grid[idx]) && z3_grid[idx] == WG2_OPEN && !wf_z2_kind[idx] && !wf_z3_kind[idx])
				if(is_z3_walk(z3_grid[idx + size]) || is_z3_walk(z3_grid[idx - size]) || is_z3_walk(z3_grid[idx + 1]) || is_z3_walk(z3_grid[idx - 1]))
					if(far_from_all(lx, ly, updrafts_z2 + ramps_32, size, 20))
						updrafts_z2 += idx

	// 5D-CLEANUP: Strict Bridge Integrity Guard — strip any orphan/stray bridge tile sitting on dry land!
	for(var/ly in 2 to (size - 1))
		recipe_budget?.check_budget(1)
		var/row = (ly - 1) * size
		for(var/lx in 2 to (size - 1))
			var/idx = row + lx
			var/cell = z2_grid[idx]
			if(cell == WG2_Z2_BRIDGE_WATER)
				var/has_water = (z2_grid[idx - 1] == WG2_Z2_WATER || z2_grid[idx + 1] == WG2_Z2_WATER)
				var/has_span = (z2_grid[idx + size] == WG2_Z2_BRIDGE_WATER || z2_grid[idx - size] == WG2_Z2_BRIDGE_WATER)
				if(!has_water || !has_span)
					z2_grid[idx] = WG2_Z2_LICHEN
			else if(cell == WG2_Z2_BRIDGE_OPEN)
				var/has_chasm = (z2_grid[idx + size] == WG2_OPEN || z2_grid[idx - size] == WG2_OPEN)
				var/has_span = (z2_grid[idx - 1] == WG2_Z2_BRIDGE_OPEN || z2_grid[idx + 1] == WG2_Z2_BRIDGE_OPEN)
				if(!has_chasm || !has_span)
					z2_grid[idx] = WG2_Z2_LICHEN

	// 5E: Full 3D Bidirectional BFS from Z3 Dock Center (auto-connect Sanctum if Z1 was pocketed!)
	var/list/vis = run_3d_reachability_bfs(size, throttled)
	var/sanc_key = (sanctum_cy - 1) * size + sanctum_cx // layer 1 flat key = 1..total
	if(!vis[sanc_key])
		// Connect Sanctum directly to the nearest reachable Z1 tile!
		var/best_z1 = 0
		var/best_d = 999999
		for(var/i in 1 to total)
			if(recipe_budget && !(i % 256))
				recipe_budget.check_budget(1)
			if(vis[i])
				var/tx = ((i - 1) % size) + 1
				var/ty = round((i - 1) / size) + 1
				var/d = dist_2d(tx, ty, sanctum_cx, sanctum_cy)
				if(d < best_d)
					best_d = d
					best_z1 = i
		if(best_z1)
			var/tx = ((best_z1 - 1) % size) + 1
			var/ty = round((best_z1 - 1) / size) + 1
			var/cx = sanctum_cx
			var/cy = sanctum_cy
			while(cx != tx)
				for(var/dy in -1 to 1)
					var/ny = clamp(cy + dy, 5, size - 5)
					z1_grid[(ny - 1) * size + cx] = WG2_Z1_BASALT
				cx += (tx > cx ? 1 : -1)
			while(cy != ty)
				for(var/dx in -1 to 1)
					var/nx = clamp(cx + dx, 5, size - 5)
					z1_grid[(cy - 1) * size + nx] = WG2_Z1_BASALT
				cy += (ty > cy ? 1 : -1)
			vis = run_3d_reachability_bfs(size, throttled)
	sanctum_reachable = vis[sanc_key] ? TRUE : FALSE
	return TRUE

/datum/worldgen_v2/mycelial_abyss/proc/far_from_all(lx, ly, list/indices, size, min_dist)
	for(var/idx in indices)
		var/ox = ((idx - 1) % size) + 1
		var/oy = round((idx - 1) / size) + 1
		if(dist_2d(lx, ly, ox, oy) < min_dist)
			return FALSE
	return TRUE

/// Pass 2 helper: carves one coupled 3-tier waterfall cascade flowing SOUTH (-ly).
/datum/worldgen_v2/mycelial_abyss/proc/carve_waterfall_chain(lx, ly, size)
	var/wf_w = 2
	// A) Organic Z3 feeding lagoon NORTH of lip (strict 8-neighbor solid plateau guard -> 0 stray cliff water!)
	var/lag_cx = lx + 0.5
	var/lag_cy = ly + 3
	for(var/py in (ly + 1) to min(size - 6, ly + 7))
		var/prow = (py - 1) * size
		for(var/px in max(6, lx - 5) to min(size - 6, lx + wf_w + 5))
			var/dx = (px - lag_cx) / 1.45
			var/dy = (py - lag_cy) / 0.95
			if(sqrt(dx * dx + dy * dy) <= 3.1 + 0.6 * sin((px * 40 + py * 28)))
				var/safe = TRUE
				for(var/ny in (py - 1) to (py + 1))
					var/nrow = (ny - 1) * size
					for(var/nx in (px - 1) to (px + 1))
						if(z3_grid[nrow + nx] == WG2_OPEN)
							safe = FALSE
							break
					if(!safe)
						break
				if(safe)
					z3_grid[prow + px] = WG2_Z3_WATER

	// Connect spillway throat (lx..lx+1, ly..ly+1) & place Z3 lip + soft upper brink mist
	// (lower Z2 carries the sole full falling column so 0.965x multiz parallax never double-renders curtains!)
	for(var/i in 0 to (wf_w - 1))
		var/x_i = lx + i
		var/m = horiz_mode(i, wf_w)
		z3_grid[ly * size + x_i] = WG2_Z3_WATER
		z3_grid[(ly - 1) * size + x_i] = WG2_Z3_WATER
		wf_z3_kind[(ly - 1) * size + x_i] = WG2_WF_LIP
		wf_z3_mode[(ly - 1) * size + x_i] = m
		wf_z3_kind[(ly - 2) * size + x_i] = WG2_WF_BRINK_MIST
		wf_z3_mode[(ly - 2) * size + x_i] = m

	// Flanking moss banks & mist-fed canopy moss halo around lagoon
	z3_grid[(ly - 1) * size + lx - 1] = WG2_Z3_MOSS
	z3_grid[(ly - 1) * size + lx + wf_w] = WG2_Z3_MOSS
	for(var/my in ly to min(size - 5, ly + 5))
		var/mrow = (my - 1) * size
		for(var/mx in max(5, lx - 5) to min(size - 5, lx + wf_w + 5))
			if(z3_grid[mrow + mx] == WG2_Z3_LOAM && dist_2d(mx, my, lx + 0.5, ly + 1.5) <= 4.6 + 0.7 * sin((mx + my) * 57))
				z3_grid[mrow + mx] = WG2_Z3_MOSS

	// B) Organic Z2 Bedrock Cliff Massif NORTH (ly..ly+5) strictly under solid Z3
	for(var/wy in ly to min(size - 4, ly + 5))
		var/row_dist = wy - ly
		var/wrow = (wy - 1) * size
		for(var/wx in max(4, lx - 4) to min(size - 4, lx + wf_w + 4))
			if(z3_grid[wrow + wx] == WG2_OPEN)
				continue
			var/half_w = (wf_w * 0.5 + 1.8) + 1.4 * sin((wy * 40 + wx * 23)) - row_dist * 0.22
			var/cx_rel = abs((wx + 0.5) - (lx + wf_w * 0.5))
			if(wy == ly && wx >= lx - 2 && wx <= lx + wf_w + 1)
				z2_grid[wrow + wx] = WG2_Z2_WALL
			else if(wy <= ly + 3 && cx_rel <= max(2.2, half_w))
				z2_grid[wrow + wx] = WG2_Z2_WALL
			else if(cx_rel <= half_w - 0.6)
				z2_grid[wrow + wx] = WG2_Z2_WALL

	// Keep Z3 skylight open cleanly over the Z2 plunge pool SOUTH (ly-4..ly-1, lx-1..lx+wf_w)
	for(var/oy in max(dock_top_y + 3, ly - 4) to (ly - 1))
		var/orow = (oy - 1) * size
		for(var/ox in max(6, lx - 1) to min(size - 6, lx + wf_w))
			var/oidx = orow + ox
			if(z3_grid[oidx] != WG2_Z3_WATER && !wf_z3_kind[oidx])
				z3_grid[oidx] = WG2_OPEN
	// Seal any stray Z3 water exposed by widening the bay
	for(var/oy in max(dock_top_y + 2, ly - 5) to min(size - 5, ly + 2))
		var/orow = (oy - 1) * size
		for(var/ox in max(5, lx - 3) to min(size - 5, lx + wf_w + 3))
			var/oidx = orow + ox
			if(z3_grid[oidx] == WG2_Z3_WATER && !wf_z3_kind[oidx])
				if(z3_grid[oidx + size] == WG2_OPEN || z3_grid[oidx - size] == WG2_OPEN || z3_grid[oidx + 1] == WG2_OPEN || z3_grid[oidx - 1] == WG2_OPEN)
					z3_grid[oidx] = WG2_Z3_LOAM

	// Wide unobstructed Z2 Plunge Pool SOUTH (ly-3..ly-1, lx-1..lx+wf_w+1) + mist-fed lichen shores
	var/pool_x0 = lx - 1
	var/pool_x1 = lx + wf_w + 1
	var/pool_y_top = ly - 1
	var/pool_y_bot = ly - 3
	for(var/py in max(4, pool_y_bot - 1) to pool_y_top)
		var/prow = (py - 1) * size
		for(var/px in max(4, pool_x0 - 2) to min(size - 4, pool_x1 + 2))
			var/pidx = prow + px
			if(z2_grid[pidx] == WG2_OPEN || z2_grid[pidx] == WG2_Z2_WALL)
				z2_grid[pidx] = (((px + py * 3) % 3) != 0) ? WG2_Z2_LICHEN : WG2_Z2_HUMUS
			else if(z2_grid[pidx] == WG2_Z2_HUMUS && dist_2d(px, py, lx + 0.5, ly - 2) <= 4.2)
				if(((px * 5 + py * 7) % 5) < 3)
					z2_grid[pidx] = WG2_Z2_LICHEN

	for(var/py in pool_y_bot to pool_y_top)
		var/prow = (py - 1) * size
		for(var/px in pool_x0 to pool_x1)
			z2_grid[prow + px] = WG2_Z2_WATER

	for(var/i in 0 to (wf_w - 1))
		var/x_i = lx + i
		var/m = horiz_mode(i, wf_w)
		wf_z2_kind[(ly - 1) * size + x_i] = WG2_WF_WALL_ENTRY
		wf_z2_mode[(ly - 1) * size + x_i] = m
		wf_z2_kind[(ly - 2) * size + x_i] = WG2_WF_CURTAIN
		wf_z2_mode[(ly - 2) * size + x_i] = m
		wf_z2_kind[(ly - 3) * size + x_i] = WG2_WF_PLUNGE
		wf_z2_mode[(ly - 3) * size + x_i] = m

	// Strict NO_BRIDGE_Z2 exclusion box covering plunge foam (never "waterfall -> dirt -> waterfall"!)
	for(var/by in max(4, ly - 4) to ly)
		var/brow = (by - 1) * size
		for(var/bx in max(4, pool_x0 - 1) to min(size - 4, pool_x1 + 1))
			no_bridge_z2[brow + bx] = TRUE

	// C) Laterally offset Z2 River Outflow (4 tiles E or W along ly-2..ly-3) + River Bridge + Z2->Z1 Drop!
	var/side_dir = (lx < round(size / 2)) ? 1 : -1
	var/riv_y_top = ly - 2
	var/riv_y_bot = ly - 3
	var/riv_len = 4
	var/rx_start = (side_dir > 0) ? (pool_x1 + 1) : (pool_x0 - 1)
	for(var/step_i in 0 to (riv_len - 1))
		var/rx = rx_start + side_dir * step_i
		if(rx < 10 || rx >= size - 9)
			break
		// Solid walkable lush lichen anchor banks for bridge (no harsh dark dirt squares in mossy banks!)
		var/n_idx = riv_y_top * size + rx
		var/s_idx = (riv_y_bot - 2) * size + rx
		if(z2_grid[n_idx] == WG2_OPEN || z2_grid[n_idx] == WG2_Z2_WALL)
			z2_grid[n_idx] = WG2_Z2_LICHEN
		if(z2_grid[s_idx] == WG2_OPEN || z2_grid[s_idx] == WG2_Z2_WALL)
			z2_grid[s_idx] = WG2_Z2_LICHEN
		z2_grid[(riv_y_top - 1) * size + rx] = WG2_Z2_WATER
		z2_grid[(riv_y_bot - 1) * size + rx] = WG2_Z2_WATER

	// Offset 2-wide Z2 -> Z1 Waterfall Drop turning SOUTH at drop_y = riv_y_bot - 1 (= ly - 4)
	var/drop_x = (side_dir > 0) ? (rx_start + side_dir * (riv_len - 2)) : (rx_start + side_dir * (riv_len - 1))
	var/drop_y = riv_y_bot - 1
	if(drop_x >= 12 && drop_x <= size - 14 && drop_y - 5 > 8)
		for(var/i in 0 to 1)
			var/dx_i = drop_x + i
			var/m = horiz_mode(i, 2)
			z2_grid[drop_y * size + dx_i] = WG2_Z2_WATER
			z2_grid[(drop_y - 1) * size + dx_i] = WG2_Z2_WATER
			wf_z2_kind[(drop_y - 1) * size + dx_i] = WG2_WF_LIP
			wf_z2_mode[(drop_y - 1) * size + dx_i] = m
		z2_grid[(drop_y - 1) * size + drop_x - 1] = WG2_Z2_LICHEN
		z2_grid[(drop_y - 1) * size + drop_x + 2] = WG2_Z2_LICHEN

		// Carve clean Z2 openspace chasm SOUTH (drop_y-2..drop_y-1, drop_x-2..drop_x+3)
		for(var/cy in (drop_y - 2) to (drop_y - 1))
			var/crow = (cy - 1) * size
			for(var/cx in (drop_x - 2) to (drop_x + 3))
				z2_grid[crow + cx] = WG2_OPEN
		// Seal any non-lip Z2 water bordering the new chasm
		for(var/sy in (drop_y - 3) to drop_y)
			var/srow = (sy - 1) * size
			for(var/sx in (drop_x - 3) to (drop_x + 4))
				var/sidx = srow + sx
				if(z2_grid[sidx] == WG2_Z2_WATER && !(sy == drop_y && (sx == drop_x || sx == drop_x + 1)))
					if(z2_grid[sidx + size] == WG2_OPEN || z2_grid[sidx - size] == WG2_OPEN || z2_grid[sidx + 1] == WG2_OPEN || z2_grid[sidx - 1] == WG2_OPEN)
						z2_grid[sidx] = WG2_Z2_LICHEN

		for(var/i in 0 to 1)
			wf_z2_kind[(drop_y - 2) * size + drop_x + i] = WG2_WF_BRINK_MIST
			wf_z2_mode[(drop_y - 2) * size + drop_x + i] = horiz_mode(i, 2)

		// If Z3 openspace reveals part of this Z2->Z1 waterfall lip, open BOTH columns symmetrically on Z3
		// (outside the dock safe zone) so Z3 never half-clips a single column of the Z2->Z1 fall.
		var/z3_sees_drop = (z3_grid[(drop_y - 1) * size + drop_x] == WG2_OPEN || z3_grid[(drop_y - 1) * size + drop_x + 1] == WG2_OPEN)
		if(z3_sees_drop && drop_y - 3 > dock_top_y + 2)
			for(var/oy in (drop_y - 2) to drop_y)
				var/orow = (oy - 1) * size
				for(var/ox in drop_x to (drop_x + 1))
					var/oidx = orow + ox
					if(z3_grid[oidx] != WG2_Z3_WATER && !wf_z3_kind[oidx])
						z3_grid[oidx] = WG2_OPEN
			// Seal any stray Z3 water exposed by symmetric Z3 skylight opening
			for(var/oy in (drop_y - 3) to (drop_y + 1))
				var/orow = (oy - 1) * size
				for(var/ox in (drop_x - 1) to (drop_x + 2))
					var/oidx = orow + ox
					if(z3_grid[oidx] == WG2_Z3_WATER && !wf_z3_kind[oidx])
						if(z3_grid[oidx + size] == WG2_OPEN || z3_grid[oidx - size] == WG2_OPEN || z3_grid[oidx + 1] == WG2_OPEN || z3_grid[oidx - 1] == WG2_OPEN)
							z3_grid[oidx] = WG2_Z3_LOAM

		// Directly underneath on Z1: organic obsidian cliff massif NORTH (drop_y..drop_y+4) + glowing Z1 plunge pool SOUTH!
		for(var/wy in drop_y to min(size - 4, drop_y + 4))
			var/rd = wy - drop_y
			var/wrow = (wy - 1) * size
			for(var/wx in max(4, drop_x - 4) to min(size - 4, drop_x + 5))
				var/widx = wrow + wx
				if(z1_grid[widx] == WG2_Z1_SANCTUM)
					continue
				var/cx_r = abs((wx + 0.5) - (drop_x + 1))
				var/half_w = 2.7 + 1.2 * sin((wy * 52 + wx * 29)) - rd * 0.35
				if(wy == drop_y && wx >= drop_x - 2 && wx <= drop_x + 3)
					z1_grid[widx] = WG2_Z1_WALL
				else if(wy <= drop_y + 3 && cx_r <= half_w)
					z1_grid[widx] = WG2_Z1_WALL

		for(var/py in max(4, drop_y - 4) to (drop_y - 1))
			var/prow = (py - 1) * size
			for(var/px in max(4, drop_x - 3) to min(size - 4, drop_x + 4))
				var/pidx = prow + px
				if(z1_grid[pidx] != WG2_Z1_SANCTUM)
					z1_grid[pidx] = (abs(px - (drop_x + 0.5)) >= 2.2 && ((px * 3 + py) % 2) == 0) ? WG2_Z1_CARPET : WG2_Z1_BASALT
		for(var/py in (drop_y - 3) to (drop_y - 1))
			var/prow = (py - 1) * size
			for(var/px in (drop_x - 1) to (drop_x + 2))
				z1_grid[prow + px] = WG2_Z1_WATER

		for(var/i in 0 to 1)
			var/dx_i = drop_x + i
			var/m = horiz_mode(i, 2)
			wf_z1_kind[(drop_y - 1) * size + dx_i] = WG2_WF_WALL_ENTRY
			wf_z1_mode[(drop_y - 1) * size + dx_i] = m
			wf_z1_kind[(drop_y - 2) * size + dx_i] = WG2_WF_CURTAIN
			wf_z1_mode[(drop_y - 2) * size + dx_i] = m
			wf_z1_kind[(drop_y - 3) * size + dx_i] = WG2_WF_PLUNGE
			wf_z1_mode[(drop_y - 3) * size + dx_i] = m

		if(drop_x + 3 < size - 5 && drop_y - 2 > 5)
			wf_z1_shores += (drop_y - 3) * size + (drop_x + 3)

		// PASS 3A: Automatic River Bridge across the calm horizontal outflow neck (outside NO_BRIDGE_Z2!)
		var/bridge_x = rx_start + side_dir
		var/b_top = (riv_y_top - 1) * size + bridge_x
		var/b_bot = (riv_y_bot - 1) * size + bridge_x
		if(!no_bridge_z2[b_top] && !no_bridge_z2[b_bot] && bridge_x != drop_x && bridge_x != drop_x + 1)
			var/north_bank = z2_grid[riv_y_top * size + bridge_x]
			var/south_bank = z2_grid[(riv_y_bot - 2) * size + bridge_x]
			if((north_bank == WG2_Z2_HUMUS || north_bank == WG2_Z2_LICHEN || north_bank == WG2_Z2_CRYSTAL) && (south_bank == WG2_Z2_HUMUS || south_bank == WG2_Z2_LICHEN || south_bank == WG2_Z2_CRYSTAL))
				z2_grid[b_top] = WG2_Z2_BRIDGE_WATER
				z2_grid[b_bot] = WG2_Z2_BRIDGE_WATER
				river_bridge_count++

	waterfall_count++

/// Pass 4 helper: Noise-weighted binary-heap Dijkstra with strict anti-2x2 waffle guard.
/datum/worldgen_v2/mycelial_abyss/proc/carve_vein_path_dijkstra(src_idx, dst_idx, size, list/vein_noise, throttled = FALSE, list/vein_costs = null)
	if(!vein_costs)
		var/total = size * size
		vein_costs = new /list(total)
		for(var/i in 1 to total)
			var/cell = z1_grid[i]
			if(cell == WG2_Z1_BASALT || cell == WG2_Z1_CARPET)
				vein_costs[i] = z1_vein[i] ? 0.35 : (1 + 4.8 * vein_noise[i])

	var/list/path = build_weighted_path(vein_costs, size, src_idx, dst_idx, 6, size - 5, 6, size - 5, throttled)
	if(!length(path))
		return
	for(var/cur in path)
		var/px = ((cur - 1) % size) + 1
		var/py = round((cur - 1) / size) + 1
		var/makes_2x2 = FALSE
		for(var/dy0 in -1 to 0)
			for(var/dx0 in -1 to 0)
				var/cnt = 0
				for(var/jy in 0 to 1)
					var/qy = py + dy0 + jy
					var/qrow = (qy - 1) * size
					for(var/jx in 0 to 1)
						var/qx = px + dx0 + jx
						if((qx == px && qy == py) || z1_vein[qrow + qx])
							cnt++
				if(cnt == 4)
					makes_2x2 = TRUE
		if(!makes_2x2)
			z1_vein[cur] = TRUE
			vein_costs[cur] = 0.35

/// Pass 5E helper: 3D BFS over Z1/Z2/Z3 using flat keys: layer 1 = 1..total, layer 2 = total+1..2*total, layer 3 = 2*total+1..3*total.
/datum/worldgen_v2/mycelial_abyss/proc/run_3d_reachability_bfs(size, throttled = FALSE)
	var/total = size * size
	var/list/walk1 = new /list(total)
	var/list/walk2 = new /list(total)
	var/list/walk3 = new /list(total)
	for(var/ly in 2 to size - 1)
		var/row = (ly - 1) * size
		for(var/lx in 2 to size - 1)
			var/idx = row + lx
			if(z1_grid[idx] != WG2_Z1_WALL)
				walk1[idx] = TRUE
			var/c2 = z2_grid[idx]
			if(c2 != WG2_OPEN && c2 != WG2_Z2_WALL)
				walk2[idx] = TRUE
			if(z3_grid[idx] != WG2_OPEN)
				walk3[idx] = TRUE
		if(throttled)
			SSovermap.worldgen_yield(throttled, min_iterations = 1)

	var/list/vis1
	var/list/vis2
	var/list/vis3
	var/list/seeds1 = list()
	var/list/seeds2 = list()
	var/list/seeds3 = list((20 - 1) * size + round(size / 2))
	var/list/down_32 = ramps_32 + cushions_z2
	var/list/cardinal_offs = list(1, -1, size, -size)

	while(length(seeds1) || length(seeds2) || length(seeds3))
		if(length(seeds3))
			var/list/r3 = build_flood_reach(walk3, seeds3, size, null, throttled)
			seeds3.Cut()
			if(!vis3)
				vis3 = r3
			else
				for(var/i in 1 to total)
					if(r3[i])
						vis3[i] = TRUE
			for(var/p in down_32)
				if(vis2 && vis2[p])
					continue
				var/px = ((p - 1) % size) + 1
				var/py = round((p - 1) / size) + 1
				if(px < 2 || px > size - 1 || py < 2 || py > size - 1)
					continue
				if(vis3[p + 1] || vis3[p - 1] || vis3[p + size] || vis3[p - size])
					seeds2 |= p

		if(length(seeds2))
			var/list/r2 = build_flood_reach(walk2, seeds2, size, null, throttled)
			seeds2.Cut()
			if(!vis2)
				vis2 = r2
			else
				for(var/i in 1 to total)
					if(r2[i])
						vis2[i] = TRUE
			for(var/p in ramps_21)
				if(vis1 && vis1[p])
					continue
				var/px = ((p - 1) % size) + 1
				var/py = round((p - 1) / size) + 1
				if(px < 2 || px > size - 1 || py < 2 || py > size - 1)
					continue
				if(vis2[p + 1] || vis2[p - 1] || vis2[p + size] || vis2[p - size])
					seeds1 |= p
			for(var/p in ramps_32)
				if(vis2[p] && round((p - 1) / size) + 1 < size)
					var/target = p + size
					if(!vis3 || !vis3[target])
						seeds3 |= target
			for(var/p in updrafts_z2)
				if(!vis2[p])
					continue
				for(var/off in cardinal_offs)
					var/nidx = p + off
					if(nidx >= 1 && nidx <= total && z3_grid[nidx] != WG2_OPEN && (!vis3 || !vis3[nidx]))
						seeds3 |= nidx

		if(length(seeds1))
			var/list/r1 = build_flood_reach(walk1, seeds1, size, null, throttled)
			seeds1.Cut()
			if(!vis1)
				vis1 = r1
			else
				for(var/i in 1 to total)
					if(r1[i])
						vis1[i] = TRUE
			for(var/p in ramps_21)
				if(vis1[p] && round((p - 1) / size) + 1 < size)
					var/target = p + size
					if(!vis2 || !vis2[target])
						seeds2 |= target
			for(var/p in updrafts_z1)
				if(!vis1[p])
					continue
				cardinal_offs = list(1, -1, size, -size)
				for(var/off in cardinal_offs)
					var/nidx = p + off
					if(nidx >= 1 && nidx <= total && z2_grid[nidx] != WG2_OPEN && z2_grid[nidx] != WG2_Z2_WALL && (!vis2 || !vis2[nidx]))
						seeds2 |= nidx

	if(!vis1)
		vis1 = new /list(total)
	if(!vis2)
		vis2 = new /list(total)
	if(!vis3)
		vis3 = new /list(total)
	return vis1 + vis2 + vis3

/// Computes every hard geological & connectivity invariant for automated unit tests and diagnostics.
/datum/worldgen_v2/mycelial_abyss/audit_invariants()
	var/size = plan_size
	var/dock_holes = 0
	for(var/ly in 1 to dock_top_y)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			if(z3_grid[row + lx] == WG2_OPEN)
				dock_holes++

	var/stray_z3_water = 0
	for(var/ly in 2 to size - 1)
		var/row = (ly - 1) * size
		for(var/lx in 2 to size - 1)
			var/idx = row + lx
			if(z3_grid[idx] == WG2_Z3_WATER && !wf_z3_kind[idx])
				if(z3_grid[idx + size] == WG2_OPEN || z3_grid[idx - size] == WG2_OPEN || z3_grid[idx + 1] == WG2_OPEN || z3_grid[idx - 1] == WG2_OPEN)
					stray_z3_water++

	var/bad_bridges = 0
	var/orphan_bridges = 0
	var/amber_meadow_tiles = 0
	var/crystal_terrace_tiles = 0
	var/total = size * size
	for(var/i in 1 to total)
		if(z3_grid[i] == WG2_Z3_AMBER)
			amber_meadow_tiles++
		if(z2_grid[i] == WG2_Z2_CRYSTAL)
			crystal_terrace_tiles++
		if((z2_grid[i] == WG2_Z2_BRIDGE_WATER || z2_grid[i] == WG2_Z2_BRIDGE_OPEN) && no_bridge_z2[i])
			bad_bridges++
	for(var/ly in 2 to size - 1)
		var/row = (ly - 1) * size
		for(var/lx in 2 to size - 1)
			var/idx = row + lx
			if(z2_grid[idx] == WG2_Z2_BRIDGE_WATER)
				if(!(z2_grid[idx - 1] == WG2_Z2_WATER || z2_grid[idx + 1] == WG2_Z2_WATER))
					orphan_bridges++
			else if(z2_grid[idx] == WG2_Z2_BRIDGE_OPEN)
				if(!(z2_grid[idx + size] == WG2_OPEN || z2_grid[idx - size] == WG2_OPEN))
					orphan_bridges++

	var/vein_2x2 = 0
	for(var/ly in 1 to size - 1)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size - 1)
			var/idx = row + lx
			if(z1_vein[idx] && z1_vein[idx + 1] && z1_vein[idx + size] && z1_vein[idx + size + 1])
				vein_2x2++

	return list(
		"waterfalls" = waterfall_count,
		"river_bridges" = river_bridge_count,
		"chasm_bridges" = chasm_bridge_count,
		"ramps_32" = length(ramps_32),
		"ramps_21" = length(ramps_21),
		"cushions_z2" = length(cushions_z2),
		"updrafts_z1" = length(updrafts_z1),
		"updrafts_z2" = length(updrafts_z2),
		"sanctum_reachable" = sanctum_reachable,
		"dock_holes" = dock_holes,
		"stray_z3_water" = stray_z3_water,
		"bad_bridges" = bad_bridges,
		"orphan_bridges" = orphan_bridges,
		"amber_meadow_tiles" = amber_meadow_tiles,
		"crystal_terrace_tiles" = crystal_terrace_tiles,
		"vein_2x2" = vein_2x2,
	)

/// Helper to place a turf cleanly while rebuilding baseturfs (never leaves space beneath planet ground!).
/datum/worldgen_v2/mycelial_abyss/proc/place_planned_turf(turf/target, turf_path, depth)
	// The recipe already placed this coordinate. When queues_terrain_air is set,
	// replay ChangeTurf's bottom-up air queueing; otherwise native air finish already
	// published horizontal and vertical adjacency.
	if(rd_terrain_job)
		if(rd_queues_terrain_air && target.type == turf_path)
			// New normally publishes a shaft's downward edge after its gas exists
			// and before AfterChange queues the horizontal rebuild.
			if(turf_path == /turf/open/openspace/mycelial)
				RD_CALL("rd_planet_eager_vertical")(rd_terrain_job, depth, target)
			if(!SSair.adjacent_rebuild[target])
				CALCULATE_ADJACENT_TURFS(target, NORMAL_TURF)
		// A live replacement owns its own air and may have queued an activation.
		return target
	var/turf/placed = target.ChangeTurf(turf_path, flags = CHANGETURF_IGNORE_AIR)
	placed.assemble_baseturfs(initial(placed.baseturfs) || placed.type)
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.mode == "mycelial_appearance_dm")
		SSrustdream_bench.mycelial_after_init(placed)
#endif
	return placed

/datum/worldgen_v2/mycelial_abyss/proc/spawn_waterfall_overlay(turf/tile, kind, mode)
	if(!kind || !mode)
		return
	var/obj/effect/overlay/mycelial_waterfall/wf
	switch(kind)
		if(WG2_WF_LIP)
			wf = new /obj/effect/overlay/mycelial_waterfall/lip(tile)
			wf.set_waterfall_state("waterfall_lip-[mode]")
		if(WG2_WF_CURTAIN)
			wf = new /obj/effect/overlay/mycelial_waterfall/curtain(tile)
			wf.set_waterfall_state("waterfall_curtain-[mode]")
		if(WG2_WF_PLUNGE)
			wf = new /obj/effect/overlay/mycelial_waterfall/plunge(tile)
			wf.set_waterfall_state("waterfall_plunge-[mode]")
		if(WG2_WF_WALL_ENTRY)
			wf = new /obj/effect/overlay/mycelial_waterfall/wall_entry(tile)
			wf.set_waterfall_state("waterfall_wall_entry-[mode]")
		if(WG2_WF_BRINK_MIST)
			wf = new /obj/effect/overlay/mycelial_waterfall/brink_mist(tile)
			wf.set_waterfall_state("waterfall_brink_mist-[mode]")

/// Realizes the planned 3-tier world strictly BOTTOM-UP (Z1 -> Z2 -> Z3) so openspace
/// turf_z_transparency binds cleanly to finished lower layers in one pass.
/datum/worldgen_v2/mycelial_abyss/realize_stack(datum/map_footprint/primary_fp, list/datum/space_level/levels, list/area/layer_areas, zone_band = ZONE_GREEN, throttled = TRUE)
	if(!primary_fp || length(levels) < PLANET_STACK_DEPTH)
		return FALSE

	var/size = plan_size
	var/ox = primary_fp.low_x
	var/oy = primary_fp.low_y
	var/z1_val = levels[3].z_value
	var/z2_val = levels[2].z_value
	var/z3_val = levels[1].z_value

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.mycelial_realization_stage("abyss_scenery")
	SSrustdream_bench?.wp244_phase_begin("mycelial_abyss_scenery")
	var/wp244_prev_tag = SSrustdream_bench?.wp244_init_tag
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "mycelial_abyss_scenery"
#endif
	// --- LAYER 1 (Z1 MYCELIAL ABYSS + SOVEREIGN SANCTUM + BRANCHING VEINS) ---
	var/native_terrain = rd_terrain_job && !rd_queues_terrain_air
	var/area/overmap_encounter/planetoid/mycelial_sanctum/sanctum_area
	if(!rd_terrain_job)
		sanctum_area = new(null, GET_Z_PLANE_OFFSET(z1_val))
		sanctum_area.zone_band = zone_band

	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		if(native_terrain && throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/cell = z1_grid[idx]
			var/turf/placed
			if(native_terrain)
				if(cell != WG2_Z1_SANCTUM && !z1_vein[idx] && !wf_z1_kind[idx])
					continue
				if(throttled && !(lx % 8))
					SSovermap.worldgen_yield(TRUE, min_iterations = 1)
				placed = locate(ox + lx - 1, oy + ly - 1, z1_val)
			else
				if(throttled && !(lx % 8))
					SSovermap.worldgen_yield(TRUE, min_iterations = 1)
				var/turf/tile = locate(ox + lx - 1, oy + ly - 1, z1_val)
				var/turf_path = /turf/open/misc/mycelial/abyss_basalt
				switch(cell)
					if(WG2_Z1_WALL)
						var/hash = (lx * 17 + ly * 31 + plan_seed) % 29
						if(hash == 0)
							turf_path = /turf/closed/mineral/mycelial/abyss/amethyst
						else if(hash == 1)
							turf_path = /turf/closed/mineral/mycelial/abyss/amber
						else if(hash == 2)
							turf_path = /turf/closed/mineral/mycelial/abyss/fungi
						else
							turf_path = /turf/closed/mineral/mycelial/abyss
					if(WG2_Z1_CARPET)
						turf_path = /turf/open/misc/mycelial/spore_carpet
					if(WG2_Z1_SANCTUM)
						turf_path = /turf/open/misc/mycelial/sanctum_floor
					if(WG2_Z1_WATER)
						turf_path = /turf/open/water/mycelial
				placed = place_planned_turf(tile, turf_path, 3)
			if(cell == WG2_Z1_SANCTUM && !istype(placed.loc, /area/overmap_encounter/planetoid/mycelial_sanctum))
				if(!sanctum_area)
					sanctum_area = new(null, GET_Z_PLANE_OFFSET(z1_val))
					sanctum_area.zone_band = zone_band
				placed.change_area(get_area(placed), sanctum_area)
			if(z1_vein[idx])
				var/j = compute_vein_junction(lx, ly, size)
				var/obj/effect/overlay/mycelial_vein/vein = new(placed)
				vein.icon_state = "mycelial_vein-[j]"
				// Soft glowing pulse light on spaced nodes & branch hubs without flooding SSlighting
				if(((lx + ly) % 5) == 0 || j == 0 || (j & (NORTH_JUNCTION|SOUTH_JUNCTION|EAST_JUNCTION)) == (NORTH_JUNCTION|SOUTH_JUNCTION|EAST_JUNCTION))
					vein.set_light(2, 0.7, "#E87CF8")
			if(wf_z1_kind[idx])
				spawn_waterfall_overlay(placed, wf_z1_kind[idx], wf_z1_mode[idx])
	sanctum_area?.reg_in_areas_in_z()

	// Warm gilded Sanctum lanterns ringing the Sovereign Sanctum perimeter
	for(var/list/off as anything in list(list(-6, 5), list(6, 5), list(-7, -2), list(7, -2), list(-4, -7), list(4, -7)))
		var/turf/lt = locate(ox + sanctum_cx + off[1] - 1, oy + sanctum_cy + off[2] - 1, z1_val)
		if(lt && isopenturf(lt) && !istype(lt, /turf/open/water))
			new /obj/structure/mycelial_sanctum_lantern(lt)

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("mycelial_abyss_scenery")
	SSrustdream_bench?.mycelial_realization_stage("terrace_scenery")
	SSrustdream_bench?.wp244_phase_begin("mycelial_terrace_scenery")
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "mycelial_terrace_scenery"
#endif
	// --- LAYER 2 (Z2 ROOT TERRACES + RIVER & CHASM BRIDGES + CUSHION-CAPS) ---
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		if(native_terrain && throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/cell = z2_grid[idx]
			var/turf/placed
			if(native_terrain)
				if(cell != WG2_OPEN && !wf_z2_kind[idx])
					continue
				if(throttled && !(lx % 8))
					SSovermap.worldgen_yield(TRUE, min_iterations = 1)
				placed = locate(ox + lx - 1, oy + ly - 1, z2_val)
			else
				if(throttled && !(lx % 8))
					SSovermap.worldgen_yield(TRUE, min_iterations = 1)
				var/turf/tile = locate(ox + lx - 1, oy + ly - 1, z2_val)
				var/turf_path = /turf/open/misc/mycelial/humus_loam
				switch(cell)
					if(WG2_OPEN)
						turf_path = /turf/open/openspace/mycelial
					if(WG2_Z2_LICHEN)
						turf_path = /turf/open/misc/mycelial/gloom_lichen
					if(WG2_Z2_CRYSTAL)
						turf_path = /turf/open/misc/mycelial/crystal_terrace
					if(WG2_Z2_WATER)
						turf_path = /turf/open/water/mycelial
					if(WG2_Z2_WALL)
						turf_path = /turf/closed/mineral/mycelial/terrace
					if(WG2_Z2_BRIDGE_WATER)
						turf_path = /turf/open/misc/mycelial/root_bridge/water
					if(WG2_Z2_BRIDGE_OPEN)
						turf_path = /turf/open/misc/mycelial/root_bridge/chasm
				placed = place_planned_turf(tile, turf_path, 2)
			if(cell == WG2_OPEN && !wf_z2_kind[idx])
				place_chasm_cliff_edges(placed, z2_grid, lx, ly, size, "z2", WG2_Z2_WATER)
			if(wf_z2_kind[idx])
				spawn_waterfall_overlay(placed, wf_z2_kind[idx], wf_z2_mode[idx])

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("mycelial_terrace_scenery")
	SSrustdream_bench?.mycelial_realization_stage("canopy_scenery")
	SSrustdream_bench?.wp244_phase_begin("mycelial_canopy_scenery")
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "mycelial_canopy_scenery"
#endif
	// --- LAYER 3 (Z3 CANOPY SHELF + LAGOONS + WATERFALLS) ---
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		if(native_terrain && throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/cell = z3_grid[idx]
			var/turf/placed
			if(native_terrain)
				if(cell != WG2_OPEN && !wf_z3_kind[idx])
					continue
				if(throttled && !(lx % 8))
					SSovermap.worldgen_yield(TRUE, min_iterations = 1)
				placed = locate(ox + lx - 1, oy + ly - 1, z3_val)
			else
				if(throttled && !(lx % 8))
					SSovermap.worldgen_yield(TRUE, min_iterations = 1)
				var/turf/tile = locate(ox + lx - 1, oy + ly - 1, z3_val)
				var/turf_path = /turf/open/misc/mycelial/canopy_loam
				switch(cell)
					if(WG2_OPEN)
						turf_path = /turf/open/openspace/mycelial
					if(WG2_Z3_MOSS)
						turf_path = /turf/open/misc/mycelial/canopy_moss
					if(WG2_Z3_AMBER)
						turf_path = /turf/open/misc/mycelial/amber_meadow
					if(WG2_Z3_STONE)
						turf_path = /turf/open/misc/mycelial/canopy_stone
					if(WG2_Z3_WATER)
						turf_path = /turf/open/water/mycelial
				placed = place_planned_turf(tile, turf_path, 1)
			if(cell == WG2_OPEN && !wf_z3_kind[idx])
				place_chasm_cliff_edges(placed, z3_grid, lx, ly, size, "z3", WG2_Z3_WATER)
			if(wf_z3_kind[idx])
				spawn_waterfall_overlay(placed, wf_z3_kind[idx], wf_z3_mode[idx])

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("mycelial_canopy_scenery")
	SSrustdream_bench?.mycelial_realization_stage("traversal")
	SSrustdream_bench?.wp244_phase_begin("mycelial_traversal")
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "mycelial_traversal"
#endif
	// --- VERTICAL TRAVERSAL STRUCTURES ---
	for(var/idx in ramps_21)
		var/rx = ((idx - 1) % size) + 1
		var/ry = round((idx - 1) / size) + 1
		var/turf/t = locate(ox + rx - 1, oy + ry - 1, z1_val)
		if(t && isopenturf(t))
			var/obj/structure/stairs/mycelial_root_ramp/ramp = new(t)
			ramp.dir = NORTH

	for(var/idx in ramps_32)
		var/rx = ((idx - 1) % size) + 1
		var/ry = round((idx - 1) / size) + 1
		var/turf/t = locate(ox + rx - 1, oy + ry - 1, z2_val)
		if(t && isopenturf(t))
			var/obj/structure/stairs/mycelial_root_ramp/ramp = new(t)
			ramp.dir = NORTH

	for(var/idx in cushions_z2)
		var/cx = ((idx - 1) % size) + 1
		var/cy = round((idx - 1) / size) + 1
		var/turf/t = locate(ox + cx - 1, oy + cy - 1, z2_val)
		if(t && isopenturf(t) && !isopenspaceturf(t))
			new /obj/structure/mycelial_cushion_cap(t)

	for(var/idx in updrafts_z1)
		var/ux = ((idx - 1) % size) + 1
		var/uy = round((idx - 1) / size) + 1
		var/turf/t = locate(ox + ux - 1, oy + uy - 1, z1_val)
		if(t && isopenturf(t))
			new /obj/structure/mycelial_updraft_chimney(t)

	for(var/idx in updrafts_z2)
		var/ux = ((idx - 1) % size) + 1
		var/uy = round((idx - 1) / size) + 1
		var/turf/t = locate(ox + ux - 1, oy + uy - 1, z2_val)
		if(t && isopenturf(t) && !isopenspaceturf(t))
			new /obj/structure/mycelial_updraft_chimney(t)

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("mycelial_traversal")
	SSrustdream_bench?.mycelial_realization_stage("flora_and_landmarks")
	SSrustdream_bench?.wp244_phase_begin("mycelial_flora_and_landmarks")
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "mycelial_flora"
#endif
	// --- INTERACTIVE ANIMATED FLORA, MICRO-POI LANDMARKS & 64x64 GIANT CANOPY TREES ---
	populate_flora_stack(ox, oy, z1_val, z2_val, z3_val, size, zone_band, throttled)

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("mycelial_flora_and_landmarks")
	SSrustdream_bench?.mycelial_realization_stage("fauna_registration")
	SSrustdream_bench?.wp244_phase_begin("mycelial_fauna_reg")
#endif
	// --- PER-LAYER ECOLOGICAL FAUNA REGISTRATION (SSplanet_mobs) ---
	register_fauna_spawns(ox, oy, z1_val, z2_val, z3_val, size, zone_band)

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("mycelial_fauna_reg")
	SSrustdream_bench?.mycelial_realization_stage("smoothing_queue")
	SSrustdream_bench?.wp244_phase_begin("mycelial_smoothing_queue")
#endif
	// Queue smoothing cleanly across all 3 realized footprints
	for(var/stack_idx in 1 to PLANET_STACK_DEPTH)
		if(rd_baked_depths?[stack_idx])
			continue
		var/datum/map_footprint/lfp = primary_fp.footprint_for_depth(stack_idx)
		for(var/turf/t as anything in lfp.get_block())
			QUEUE_SMOOTH(t)
			if(throttled)
				SSovermap.worldgen_yield(TRUE)

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("mycelial_smoothing_queue")
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = wp244_prev_tag
	SSrustdream_bench?.mycelial_realization_stage(null)
#endif
	return TRUE

/// Computes canonical 47-state bitmask junction for Z1 single-tile-wide branching veins.
/datum/worldgen_v2/mycelial_abyss/proc/compute_vein_junction(lx, ly, size)
	var/idx = (ly - 1) * size + lx
	var/n = (ly < size && z1_vein[idx + size]) ? NORTH_JUNCTION : 0
	var/s = (ly > 1 && z1_vein[idx - size]) ? SOUTH_JUNCTION : 0
	var/e = (lx < size && z1_vein[idx + 1]) ? EAST_JUNCTION : 0
	var/w = (lx > 1 && z1_vein[idx - 1]) ? WEST_JUNCTION : 0
	var/j = n | s | e | w
	if(n && e && lx < size && ly < size && z1_vein[idx + size + 1])
		j |= NORTHEAST_JUNCTION
	if(s && e && lx < size && ly > 1 && z1_vein[idx - size + 1])
		j |= SOUTHEAST_JUNCTION
	if(s && w && lx > 1 && ly > 1 && z1_vein[idx - size - 1])
		j |= SOUTHWEST_JUNCTION
	if(n && w && lx > 1 && ly < size && z1_vein[idx + size - 1])
		j |= NORTHWEST_JUNCTION
	return j

/// Places 3/4 vertical chasm cliff wall overlays on openspace tiles bordering dry land.
/datum/worldgen_v2/mycelial_abyss/proc/place_chasm_cliff_edges(turf/tile, list/grid, lx, ly, size, prefix, water_id)
	var/idx = (ly - 1) * size + lx
	if(ly < size)
		var/nc = grid[idx + size]
		if(nc != WG2_OPEN && nc != water_id && nc != WG2_Z2_BRIDGE_WATER && nc != WG2_Z2_BRIDGE_OPEN)
			var/obj/effect/overlay/mycelial_cliff/c = new(tile)
			c.icon_state = "[prefix]_cliff_n"
	if(lx > 1)
		var/wc = grid[idx - 1]
		if(wc != WG2_OPEN && wc != water_id && wc != WG2_Z2_BRIDGE_WATER && wc != WG2_Z2_BRIDGE_OPEN)
			var/obj/effect/overlay/mycelial_cliff/c = new(tile)
			c.icon_state = "[prefix]_cliff_w"
	if(lx < size)
		var/ec = grid[idx + 1]
		if(ec != WG2_OPEN && ec != water_id && ec != WG2_Z2_BRIDGE_WATER && ec != WG2_Z2_BRIDGE_OPEN)
			var/obj/effect/overlay/mycelial_cliff/c = new(tile)
			c.icon_state = "[prefix]_cliff_e"

/// Deterministic ecology dressing pass: Tap-Roots on every Z1 vein hub, spaced 64x64 Canopy Trees on Z3
/// (strictly clear of the south docking berth, water, and ramps), plus interactive flora across all 3 tiers.
/datum/worldgen_v2/mycelial_abyss/proc/populate_flora_stack(ox, oy, z1_val, z2_val, z3_val, size, zone_band = ZONE_GREEN, throttled = TRUE)
	var/datum/wg2_rng/rng = new(plan_seed + 909)
	var/total = size * size

	// Build fast traversal & bridge-approach exclusion masks so flora never blocks stairs, drops, or bridges.
	var/list/reserved_z1 = new /list(total)
	var/list/reserved_z2 = new /list(total)
	var/list/reserved_z3 = new /list(total)
	for(var/idx in ramps_21)
		reserved_z1[idx] = TRUE
		if(idx + size <= total) reserved_z1[idx + size] = TRUE
		if(idx - size >= 1) reserved_z1[idx - size] = TRUE
	for(var/idx in updrafts_z1)
		reserved_z1[idx] = TRUE
	for(var/idx in ramps_32)
		reserved_z2[idx] = TRUE
		if(idx + size <= total) reserved_z3[idx + size] = TRUE
		if(idx - size >= 1) reserved_z2[idx - size] = TRUE
	for(var/idx in cushions_z2)
		reserved_z2[idx] = TRUE
	for(var/idx in updrafts_z2)
		reserved_z2[idx] = TRUE

	// 1) Z1 Tap-Roots on every planned vein hub (guaranteed finite wild Heart-Mycelium + Light Wave anchors!)
	for(var/idx in tap_roots_z1)
		var/tx = ((idx - 1) % size) + 1
		var/ty = round((idx - 1) / size) + 1
		var/turf/tile = locate(ox + tx - 1, oy + ty - 1, z1_val)
		if(tile && isopenturf(tile) && !istype(tile, /turf/open/water))
			new /obj/structure/flora/mycelial/tap_root(tile)
			reserved_z1[idx] = TRUE

	// 1B) Bespoke Multi-Z Micro-POI Landmarks & Z1 Sanctum Guardian (reserves 3x3 pads before flora scatter)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("mycelial_landmarks")
	var/wp244_lm_tag = SSrustdream_bench?.wp244_init_tag
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "mycelial_landmark"
#endif
	placed_landmarks = populate_landmarks_stack(ox, oy, z1_val, z2_val, z3_val, size, zone_band, reserved_z1, reserved_z2, reserved_z3)
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = wp244_lm_tag
	SSrustdream_bench?.wp244_phase_end("mycelial_landmarks")
#endif

	// 2) Z3 Canopy Biomes: Emerald Fungal Forest (MOSS), Amber Spore-Meadow (AMBER), Slate Highlands (LOAM/STONE)
	// Rich biome coverage (~18-26% non-blocking foliage/decals matching jungle/beach/snow feel!) clear of south dock!
	var/list/tree_indices = list()
	var/list/hazard_z3 = list()
	var/z3_lanterns = 0
	var/z3_lichen = 0
	var/z3_blisters = 0
	var/z3_spores = 0
	for(var/ly in (dock_top_y + 4) to (size - 6))
		var/row = (ly - 1) * size
		for(var/lx in 7 to (size - 7))
			var/idx = row + lx
			if(reserved_z3[idx] || wf_z3_kind[idx])
				continue
			var/cell = z3_grid[idx]
			if(cell == WG2_OPEN || cell == WG2_Z3_WATER)
				continue
			var/roll = rng.next_float()
			var/turf/t = locate(ox + lx - 1, oy + ly - 1, z3_val)
			if(!t || !isopenturf(t) || (locate(/obj/structure) in t))
				continue

			// Ambient floating canopy spores drifting gently across biomes
			if(roll > 0.986 && z3_spores < 110)
				if(cell == WG2_Z3_AMBER)
					new /obj/effect/overlay/mycelial_ambient_spores/gold(t)
				else
					new /obj/effect/overlay/mycelial_ambient_spores/teal(t)
				z3_spores++

			if(cell == WG2_Z3_MOSS)
				// EMERALD FUNGAL FOREST: dense 64x64 Canopy Trees, spore ferns, toadstool rings, lanterns, lichen
				if(roll < 0.085 && length(tree_indices) < 150)
					if(z3_grid[idx + size] != WG2_OPEN && z3_grid[idx - size] != WG2_OPEN && z3_grid[idx + 1] != WG2_OPEN && z3_grid[idx - 1] != WG2_OPEN)
						if(z3_grid[idx + size] != WG2_Z3_WATER && z3_grid[idx - size] != WG2_Z3_WATER && far_from_all(lx, ly, tree_indices, size, 4))
							var/variant = ((lx * 3 + ly * 5 + plan_seed) % 3) + 1
							new /obj/structure/flora/tree/mycelial_canopy(t, variant)
							tree_indices += idx
							continue
				if(roll < 0.112 && z3_lanterns < 64)
					new /obj/structure/flora/mycelial/lantern_tendril(t)
					z3_lanterns++
				else if(roll < 0.145 && z3_lichen < 68)
					new /obj/structure/flora/mycelial/gloom_lichen_tuft(t)
					z3_lichen++
				else if(roll < 0.245)
					new /obj/structure/flora/mycelial_decor/spore_ferns(t)
				else if(roll < 0.285)
					new /obj/structure/flora/mycelial_decor/toadstool_ring(t)
				else if(roll < 0.305)
					new /obj/structure/flora/mycelial_decor/fallen_log(t)
				else if(roll < 0.318)
					new /obj/structure/flora/mycelial_decor/mossy_boulder(t)
			else if(cell == WG2_Z3_AMBER)
				// AMBER SPORE-MEADOW: golden spore-reeds, glowing dew-caps, spaced blister-pods, sparse golden trees
				if(roll < 0.020 && length(tree_indices) < 150)
					if(z3_grid[idx + size] != WG2_OPEN && z3_grid[idx - size] != WG2_OPEN && far_from_all(lx, ly, tree_indices, size, 6))
						new /obj/structure/flora/tree/mycelial_canopy(t, 2)
						tree_indices += idx
						continue
				if(roll < 0.165)
					new /obj/structure/flora/mycelial_decor/amber_reeds(t)
				else if(roll < 0.205)
					new /obj/structure/flora/mycelial_decor/dew_caps(t)
				else if(roll < 0.220 && z3_blisters < 18 && far_from_all(lx, ly, hazard_z3, size, 7))
					new /obj/structure/flora/mycelial/blister_pod(t)
					hazard_z3 += idx
					z3_blisters++
				else if(roll < 0.250)
					new /obj/structure/flora/mycelial_decor/toadstool_ring(t)
			else
				// SLATE HIGHLANDS & MIST OVERLOOKS (LOAM/STONE)
				if(roll < 0.055)
					new /obj/structure/flora/mycelial_decor/spore_ferns(t)
				else if(roll < 0.088)
					new /obj/structure/flora/mycelial_decor/toadstool_ring(t)
				else if(roll < 0.112)
					new /obj/structure/flora/mycelial_decor/mossy_boulder(t)
				else if(roll < 0.130)
					new /obj/structure/flora/mycelial_decor/fallen_log(t)
				else if(roll < 0.145 && z3_lanterns < 64)
					new /obj/structure/flora/mycelial/lantern_tendril(t)
					z3_lanterns++
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)

	// 3) Z2 Root Terraces (3 Distinct Lit Biomes: Lantern-Grove, Amber Fen, Crystal Terrace Canyon)
	// Heavily enriched with spaced glowing bioluminescent flora, crystals, puddles, and drifting spores!
	var/z2_lanterns = 0
	var/z2_lichen = 0
	var/z2_blisters = 0
	var/z2_pitchers = 0
	var/z2_lights = 0
	var/z2_spores = 0
	var/list/hazard_z2 = list()
	var/list/lights_z2 = list()
	for(var/ly in 7 to (size - 7))
		var/row = (ly - 1) * size
		for(var/lx in 7 to (size - 7))
			var/idx = row + lx
			if(reserved_z2[idx] || no_bridge_z2[idx] || wf_z2_kind[idx])
				continue
			var/cell = z2_grid[idx]
			if(cell != WG2_Z2_HUMUS && cell != WG2_Z2_LICHEN && cell != WG2_Z2_CRYSTAL)
				continue
			// Keep bridge approaches clear of hazards & dense boulders
			if(z2_grid[idx + 1] == WG2_Z2_BRIDGE_WATER || z2_grid[idx - 1] == WG2_Z2_BRIDGE_WATER || z2_grid[idx + size] == WG2_Z2_BRIDGE_WATER || z2_grid[idx - size] == WG2_Z2_BRIDGE_WATER)
				continue
			if(z2_grid[idx + 1] == WG2_Z2_BRIDGE_OPEN || z2_grid[idx - 1] == WG2_Z2_BRIDGE_OPEN)
				continue
			var/roll = rng.next_float()
			var/turf/t = locate(ox + lx - 1, oy + ly - 1, z2_val)
			if(!t || !isopenturf(t) || (locate(/obj/structure) in t))
				continue

			// Drifting Z2 ambient bioluminescent spores
			if(roll > 0.985 && z2_spores < 100)
				if(cell == WG2_Z2_HUMUS)
					new /obj/effect/overlay/mycelial_ambient_spores/gold(t)
				else
					new /obj/effect/overlay/mycelial_ambient_spores/teal(t)
				z2_spores++

			if(cell == WG2_Z2_LICHEN)
				// LUMINOUS LANTERN-GROVE: cyan glowshrooms, glowing root mounds, lantern tendrils, ferns
				if(roll < 0.040 && z2_lights < 145 && far_from_all(lx, ly, lights_z2, size, 5))
					new /obj/structure/flora/mycelial_decor/cyan_glowshrooms(t)
					lights_z2 += idx
					z2_lights++
				else if(roll < 0.068 && z2_lights < 145 && far_from_all(lx, ly, lights_z2, size, 5))
					new /obj/structure/flora/mycelial_decor/glow_vine_mound(t)
					lights_z2 += idx
					z2_lights++
				else if(roll < 0.095 && z2_lanterns < 56)
					new /obj/structure/flora/mycelial/lantern_tendril(t)
					z2_lanterns++
				else if(roll < 0.125 && z2_lichen < 52)
					new /obj/structure/flora/mycelial/gloom_lichen_tuft(t)
					z2_lichen++
				else if(roll < 0.140 && z2_pitchers < 18 && far_from_all(lx, ly, hazard_z2, size, 6))
					new /obj/structure/flora/mycelial/snap_pitcher(t)
					hazard_z2 += idx
					z2_pitchers++
				else if(roll < 0.220)
					new /obj/structure/flora/mycelial_decor/spore_ferns(t)
				else if(roll < 0.255)
					new /obj/structure/flora/mycelial_decor/toadstool_ring(t)
				else if(roll < 0.280)
					new /obj/structure/flora/mycelial_decor/root_gnarl(t)
			else if(cell == WG2_Z2_CRYSTAL)
				// CRYSTALLINE ROOT-ARCH CANYON: lavender-cyan crystal spires, glowshrooms, geodes, puddles
				if(roll < 0.048 && z2_lights < 145 && far_from_all(lx, ly, lights_z2, size, 5))
					new /obj/structure/flora/mycelial_decor/crystal_spire(t)
					lights_z2 += idx
					z2_lights++
				else if(roll < 0.075 && z2_lights < 145 && far_from_all(lx, ly, lights_z2, size, 5))
					new /obj/structure/flora/mycelial_decor/cyan_glowshrooms(t)
					lights_z2 += idx
					z2_lights++
				else if(roll < 0.130)
					new /obj/structure/flora/mycelial_decor/spore_puddle(t)
				else if(roll < 0.165)
					new /obj/structure/flora/mycelial_decor/mossy_boulder(t)
				else if(roll < 0.195)
					new /obj/structure/flora/mycelial_decor/abyss_rubble(t)
			else
				// CARNIVOROUS AMBER FEN (HUMUS): warm amber lantern-caps, spore puddles, pitchers, blisters, root gnarls
				if(roll < 0.045 && z2_lights < 145 && far_from_all(lx, ly, lights_z2, size, 5))
					new /obj/structure/flora/mycelial_decor/amber_lantern_caps(t)
					lights_z2 += idx
					z2_lights++
				else if(roll < 0.070 && z2_lanterns < 56)
					new /obj/structure/flora/mycelial/lantern_tendril(t)
					z2_lanterns++
				else if(roll < 0.088 && z2_blisters < 22 && far_from_all(lx, ly, hazard_z2, size, 6))
					new /obj/structure/flora/mycelial/blister_pod(t)
					hazard_z2 += idx
					z2_blisters++
				else if(roll < 0.102 && z2_pitchers < 18 && far_from_all(lx, ly, hazard_z2, size, 6))
					new /obj/structure/flora/mycelial/snap_pitcher(t)
					hazard_z2 += idx
					z2_pitchers++
				else if(roll < 0.160)
					new /obj/structure/flora/mycelial_decor/spore_puddle(t)
				else if(roll < 0.215)
					new /obj/structure/flora/mycelial_decor/root_gnarl(t)
				else if(roll < 0.245)
					new /obj/structure/flora/mycelial_decor/amber_reeds(t)
				else if(roll < 0.265)
					new /obj/structure/flora/mycelial_decor/fallen_log(t)
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)

	// 4) Z1 Mycelial Abyss Biomes (Violet Spore-Cathedral, Obsidian Hollows, Gilded Sanctum Approaches)
	var/z1_lanterns = 0
	var/z1_blisters = 0
	var/z1_lights = 0
	var/z1_spores = 0
	var/list/hazard_z1 = list()
	var/list/lights_z1 = list()
	for(var/ly in 7 to (size - 7))
		var/row = (ly - 1) * size
		for(var/lx in 7 to (size - 7))
			var/idx = row + lx
			if(reserved_z1[idx] || wf_z1_kind[idx] || z1_vein[idx])
				continue
			var/cell = z1_grid[idx]
			if(cell != WG2_Z1_BASALT && cell != WG2_Z1_CARPET)
				continue
			var/roll = rng.next_float()
			var/turf/t = locate(ox + lx - 1, oy + ly - 1, z1_val)
			if(!t || !isopenturf(t) || (locate(/obj/structure) in t))
				continue

			var/near_sanctum = (dist_2d(lx, ly, sanctum_cx, sanctum_cy) <= 17)
			if(roll > 0.984 && z1_spores < 90)
				if(near_sanctum)
					new /obj/effect/overlay/mycelial_ambient_spores/gold(t)
				else
					new /obj/effect/overlay/mycelial_ambient_spores/violet(t)
				z1_spores++

			if(near_sanctum && roll < 0.085)
				new /obj/structure/flora/mycelial_decor/sanctum_ruin_tiles(t)
				continue

			if(cell == WG2_Z1_CARPET)
				// VIOLET SPORE-CATHEDRAL
				if(roll < 0.036 && z1_lights < 85 && far_from_all(lx, ly, lights_z1, size, 6))
					new /obj/structure/flora/mycelial_decor/violet_coral(t)
					lights_z1 += idx
					z1_lights++
				else if(roll < 0.055 && z1_blisters < 20 && far_from_all(lx, ly, hazard_z1, size, 7))
					new /obj/structure/flora/mycelial/blister_pod(t)
					hazard_z1 += idx
					z1_blisters++
				else if(roll < 0.130)
					new /obj/structure/flora/mycelial_decor/toadstool_ring(t)
				else if(roll < 0.175)
					new /obj/structure/flora/mycelial_decor/spore_puddle(t)
			else
				// CRYSTALLINE OBSIDIAN HOLLOWS
				if(roll < 0.030 && z1_lights < 85 && far_from_all(lx, ly, lights_z1, size, 6))
					new /obj/structure/flora/mycelial_decor/obsidian_geode(t)
					lights_z1 += idx
					z1_lights++
				else if(roll < 0.048 && z1_lanterns < 32)
					new /obj/structure/flora/mycelial/lantern_tendril(t)
					z1_lanterns++
				else if(roll < 0.125)
					new /obj/structure/flora/mycelial_decor/abyss_rubble(t)
				else if(roll < 0.155)
					new /obj/structure/flora/mycelial_decor/root_gnarl(t)
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)

/// Registers curated fauna spawn turfs across Z3, Z2, and Z1 into each layer's SSplanet_mobs tracker.
/// Keeps south docking shelf and the Z1 Sovereign Sanctum free of ambient spawns.
/datum/worldgen_v2/mycelial_abyss/proc/register_fauna_spawns(ox, oy, z1_val, z2_val, z3_val, size, zone_band = ZONE_GREEN)
	var/datum/wg2_rng/rng = new(plan_seed + 1313)
	var/hostile_bias = (zone_band == ZONE_RED) ? 0.20 : ((zone_band == ZONE_YELLOW) ? 0.10 : 0)

	// Z3 Canopy Shelf (ly > dock_top_y + 6): Spore-Moths, Root-Stalkers, sparse Blight-Spitters
	var/z3_pts = 0
	for(var/ly in (dock_top_y + 7) to (size - 7) step 4)
		var/row = (ly - 1) * size
		for(var/lx in 8 to (size - 8) step 4)
			if(z3_pts >= 48)
				break
			var/cell = z3_grid[row + lx]
			if(cell != WG2_Z3_MOSS && cell != WG2_Z3_LOAM && cell != WG2_Z3_AMBER)
				continue
			var/roll = rng.next_float()
			if(roll > 0.40)
				continue
			var/turf/t = locate(ox + lx - 1, oy + ly - 1, z3_val)
			if(!t || t.density || isopenspaceturf(t))
				continue
			var/pick_r = rng.next_float()
			var/mob_type = /mob/living/basic/mycelial/spore_moth
			if(cell != WG2_Z3_AMBER && pick_r < 0.15 + hostile_bias)
				mob_type = /mob/living/basic/mycelial/blight_spitter
			else if(pick_r < 0.48 + hostile_bias)
				mob_type = /mob/living/basic/mycelial/root_stalker
			SSplanet_mobs.register_spawn_turf(t, mob_type)
			z3_pts++

	// Z2 Root Terraces: Lantern-Beetles, Root-Stalkers, airborne Blight-Spitters
	var/z2_pts = 0
	for(var/ly in 8 to (size - 8) step 4)
		var/row = (ly - 1) * size
		for(var/lx in 8 to (size - 8) step 4)
			if(z2_pts >= 48)
				break
			var/cell = z2_grid[row + lx]
			if(cell != WG2_Z2_HUMUS && cell != WG2_Z2_LICHEN && cell != WG2_Z2_CRYSTAL)
				continue
			var/roll = rng.next_float()
			if(roll > 0.35)
				continue
			var/turf/t = locate(ox + lx - 1, oy + ly - 1, z2_val)
			if(!t || t.density || isopenspaceturf(t))
				continue
			var/pick_r = rng.next_float()
			var/mob_type = /mob/living/basic/mycelial/lantern_beetle
			if(pick_r < 0.35 + hostile_bias * 0.5)
				mob_type = /mob/living/basic/mycelial/blight_spitter
			else if(pick_r < 0.70 + hostile_bias * 0.5)
				mob_type = /mob/living/basic/mycelial/root_stalker
			SSplanet_mobs.register_spawn_turf(t, mob_type)
			z2_pts++

	// Z1 Mycelial Abyss (strictly outside Sovereign Sanctum): Abyssal Weavers, Blight-Spitters, Root-Stalkers
	var/z1_pts = 0
	for(var/ly in 8 to (size - 8) step 4)
		var/row = (ly - 1) * size
		for(var/lx in 8 to (size - 8) step 4)
			if(z1_pts >= 38)
				break
			var/cell = z1_grid[row + lx]
			if(cell != WG2_Z1_BASALT && cell != WG2_Z1_CARPET)
				continue
			var/roll = rng.next_float()
			if(roll > 0.35)
				continue
			var/turf/t = locate(ox + lx - 1, oy + ly - 1, z1_val)
			if(!t || t.density)
				continue
			var/pick_r = rng.next_float()
			var/mob_type = /mob/living/basic/mycelial/abyssal_weaver
			if(pick_r < 0.15)
				mob_type = /mob/living/basic/mycelial/root_stalker
			else if(pick_r < 0.45)
				mob_type = /mob/living/basic/mycelial/blight_spitter
			SSplanet_mobs.register_spawn_turf(t, mob_type)
			z1_pts++
