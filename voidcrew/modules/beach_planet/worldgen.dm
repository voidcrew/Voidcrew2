// Lays out the beach planet's three levels from one height map.
// Surface: islands in one of four layouts, sandy or rocky coasts, streams and ponds, gorges and sinkholes into the caves.
// Caves: tunnels and chambers under the land, open water under the sea; streams that fall into a gorge run on underground.
// Reef: sea floor under the sea, rock under the islands.

#define TIDAL_SEA 0
#define TIDAL_LAND 1

#define TIDAL_LAYOUT_SINGLE "single"
#define TIDAL_LAYOUT_CHAIN "chain"
#define TIDAL_LAYOUT_ATOLL "atoll"
#define TIDAL_LAYOUT_BAY "bay"

/datum/worldgen_v2/tidal
	/// Which island layout this planet rolled.
	var/layout
	/// The top row of the ship berths: everything at or below it stays dry.
	var/berth_top
	/// Rows at or below this keep clear of streams, gorges and cliffs.
	var/dock_top
	/// TIDAL_LAND or TIDAL_SEA for each column.
	var/list/land
	/// Height above the sea on land, minus the depth at sea.
	var/list/height
	/// Steps from the nearest sea column (0 on the sea).
	var/list/land_depth
	/// Steps from the nearest land column (0 on land).
	var/list/sea_depth
	/// Surface columns that are rock where a high coast meets the sea.
	var/list/cliff
	/// How many columns of rain drain through each land column.
	var/list/drainage
	/// Surface columns with a stream running through them.
	var/list/stream
	/// Surface columns that are ponds.
	var/list/lake
	/// Small pockets of sea cut off from the ocean: land now, ponds on the surface.
	var/list/pocket
	/// Surface columns that are gorges or sinkholes.
	var/list/canyon
	/// Cave-level columns that are open floor (under land only).
	var/list/cave_open
	/// Cave-level columns where a stream runs on underground.
	var/list/cave_river
	/// Columns that get a ladder on the surface and in the caves.
	var/list/ladders
	/// Reef columns that are coral rubble.
	var/list/rubble
	/// The rock placed on each surface column of a rocky coast, if any.
	var/list/rocks

/datum/worldgen_v2/tidal/plan(seed, size = 123, throttled = FALSE)
	..()
	if(plan_islands(seed, size, throttled)) // islands.dm
		return TRUE
	var/count = size * size
	var/scale = size / 123
	berth_top = RESERVE_DOCK_DEFAULT_PADDING + RESERVE_DOCK_MAX_SIZE_SHORT + 1
	dock_top = berth_top + 2
	var/datum/wg2_rng/rng = new((seed % 2039) * 7919 + 9001)
	rng.next_float()
	var/list/layouts = list(TIDAL_LAYOUT_SINGLE, TIDAL_LAYOUT_CHAIN, TIDAL_LAYOUT_ATOLL, TIDAL_LAYOUT_BAY)
	layout = layouts[rng.rand_range(0, 3) + 1]
	var/list/lagoon = new /list(count)
	var/list/shape = layout_shape(size, rng, lagoon, throttled)
	var/list/detail = fbm(size, seed + 11, 28 * scale, 3, 7 * scale, throttled)
	var/list/ridge_n = fbm(size, seed + 23, 18 * scale, 2, 0, throttled)
	var/list/coast_n = build_smooth_noise(size, 14, seed + 61)

	// Land where the layout and the noise agree, sea round the edges.
	var/edge_band = round(size / 9)
	var/list/raw = new /list(count)
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/value = 0.62 * shape[idx] + 0.55 * (detail[idx] - 0.5)
			var/edge = min(lx - 1, size - lx, size - ly)
			if(edge < edge_band)
				value -= (edge_band - edge) / edge_band * 0.45
			raw[idx] = value
	// Sea level: the value that leaves the layout's share of the open map (above the docks) as land.
	var/list/above = raw.Copy((dock_top + 8) * size + 1)
	sortTim(above, GLOBAL_PROC_REF(cmp_numeric_asc))
	var/sea_level = above[round(length(above) * (1 - layout_land_share())) + 1]

	var/list/elev = new /list(count)
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/value = raw[idx] - sea_level
			// The berths: dry, low and flat, with a ragged coast above them.
			var/berth = berth_top + round(coast_n[lx] * 9)
			var/flat = 0.04 + 0.08 * detail[idx]
			if(ly <= berth)
				value = max(value, flat)
			else if(ly <= berth + 12)
				var/t = (berth + 12 - ly) / 12
				value = max(value, value * (1 - t) + flat * t - 0.06 * (1 - t))
			// A lagoon is shallow enough to wade, with a few deeper holes.
			if(lagoon[idx])
				value = min(-0.01, max(value, -0.015 - 0.035 * detail[idx]))
			elev[idx] = value
	land = new /list(count)
	for(var/idx in 1 to count)
		land[idx] = elev[idx] > 0 ? TIDAL_LAND : TIDAL_SEA
	land = smooth_bool_mask(land, size, 2, throttled)
	for(var/lx in 1 to size)
		for(var/ly in 1 to berth_top + round(coast_n[lx] * 4))
			land[(ly - 1) * size + lx] = TIDAL_LAND
	fill_sea_pockets(size)
	var/list/is_sea = new /list(count)
	for(var/idx in 1 to count)
		is_sea[idx] = !land[idx]
	land_depth = mask_distance(size, is_sea, throttled)
	sea_depth = mask_distance(size, land, throttled)

	// Height grows inland, with ridges.
	height = new /list(count)
	for(var/idx in 1 to count)
		if(!land[idx])
			height[idx] = elev[idx]
			continue
		var/inland = min(land_depth[idx], 8) / 8
		var/ridge = 1 - abs(ridge_n[idx] - 0.5) * 2
		var/value = max(0, elev[idx]) * 0.9 + inland * (0.12 + 0.28 * ridge * ridge)
		if(round((idx - 1) / size) + 1 <= berth_top)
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
	return TRUE

/// Sea cut off from the ocean: big pockets stay as inland lagoons, small ones become ponds.
/datum/worldgen_v2/tidal/proc/fill_sea_pockets(size)
	var/count = size * size
	pocket = new /list(count)
	var/list/seen = new /list(count)
	for(var/start in 1 to count)
		if(land[start] || seen[start])
			continue
		var/list/patch = list(start)
		seen[start] = TRUE
		var/open = FALSE
		var/head = 1
		while(head <= length(patch))
			var/idx = patch[head++]
			var/lx = (idx - 1) % size + 1
			var/ly = round((idx - 1) / size) + 1
			if(lx == 1 || lx == size || ly == 1 || ly == size)
				open = TRUE
			for(var/nidx in list(lx < size ? idx + 1 : 0, lx > 1 ? idx - 1 : 0, ly < size ? idx + size : 0, ly > 1 ? idx - size : 0))
				if(nidx && !land[nidx] && !seen[nidx])
					seen[nidx] = TRUE
					patch += nidx
		if(open || length(patch) >= 60)
			continue
		for(var/idx in patch)
			land[idx] = TIDAL_LAND
			pocket[idx] = TRUE

/datum/worldgen_v2/tidal/proc/layout_land_share()
	switch(layout)
		if(TIDAL_LAYOUT_SINGLE)
			return 0.42
		if(TIDAL_LAYOUT_CHAIN)
			return 0.3
		if(TIDAL_LAYOUT_ATOLL)
			return 0.22
	return 0.5

/datum/worldgen_v2/tidal/proc/layout_cliff_share()
	switch(layout)
		if(TIDAL_LAYOUT_SINGLE)
			return 0.35
		if(TIDAL_LAYOUT_CHAIN)
			return 0.25
		if(TIDAL_LAYOUT_ATOLL)
			return 0
	return 0.3

/// How strongly each column belongs to the layout's land, 0 to 1, before noise.
/datum/worldgen_v2/tidal/proc/layout_shape(size, datum/wg2_rng/rng, list/lagoon, throttled)
	var/list/shape = new /list(size * size)
	var/scale = size / 123
	var/north = size - dock_top
	switch(layout)
		if(TIDAL_LAYOUT_SINGLE)
			var/cx = rng.rand_range(round(45 * scale), round(78 * scale))
			var/cy = dock_top + rng.rand_range(round(north * 0.4), round(north * 0.55))
			var/rx = rng.rand_range(36, 48) * scale
			var/ry = rng.rand_range(26, 34) * scale
			var/angle = rng.next_float() * 180
			var/ca = cos(angle)
			var/sa = sin(angle)
			for(var/ly in 1 to size)
				for(var/lx in 1 to size)
					var/dx = lx - cx
					var/dy = ly - cy
					var/u = (dx * ca + dy * sa) / rx
					var/v = (-dx * sa + dy * ca) / ry
					shape[(ly - 1) * size + lx] = max(0, 1 - sqrt(u * u + v * v))
		if(TIDAL_LAYOUT_CHAIN)
			var/list/blob_x = list()
			var/list/blob_y = list()
			var/list/blob_r = list()
			var/x = rng.rand_range(round(30 * scale), size - round(30 * scale))
			var/y = dock_top + rng.rand_range(6, 12)
			// Radians, turned to degrees where DM's trig wants them.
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
				// Bounce off the edges and the docks.
				if(nx < 18 * scale || nx > size - 18 * scale)
					heading = PI - heading
					nx = x + cos(TODEGREES(heading)) * step
				if(ny < dock_top + 6 || ny > size - 16 * scale)
					heading = -heading
					ny = y + sin(TODEGREES(heading)) * step
				x = nx
				y = ny
			for(var/ly in 1 to size)
				for(var/lx in 1 to size)
					var/best = 0
					for(var/b in 1 to blobs)
						var/dx = lx - blob_x[b]
						var/dy = ly - blob_y[b]
						best = max(best, 1 - sqrt(dx * dx + dy * dy) / (blob_r[b] * 1.6))
					shape[(ly - 1) * size + lx] = best
				if(throttled)
					SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		if(TIDAL_LAYOUT_ATOLL)
			var/cx = rng.rand_range(round(50 * scale), round(73 * scale))
			var/cy = dock_top + round(north * 0.5) + rng.rand_range(-4, 4)
			var/radius = rng.rand_range(26, 32) * scale
			var/width = rng.rand_range(7, 10) * scale
			// Channels through the ring, as unit vectors.
			var/list/gap_x = list()
			var/list/gap_y = list()
			for(var/g in 1 to rng.rand_range(1, 2))
				var/gap = TODEGREES(rng.next_float() * 2 * PI)
				gap_x += cos(gap)
				gap_y += sin(gap)
			for(var/ly in 1 to size)
				for(var/lx in 1 to size)
					var/dx = lx - cx
					var/dy = (ly - cy) * 1.15
					var/r = sqrt(dx * dx + dy * dy)
					var/value = max(0, 1 - abs(r - radius) / (width * 1.3))
					if(r > 0)
						for(var/g in 1 to length(gap_x))
							var/off = arccos(clamp((dx * gap_x[g] + dy * gap_y[g]) / r, -1, 1))
							if(off < 9.17)
								value *= off / 9.17
					var/idx = (ly - 1) * size + lx
					shape[idx] = value
					if(r < radius - width * 0.6)
						lagoon[idx] = TRUE
		if(TIDAL_LAYOUT_BAY)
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
				for(var/lx in 1 to size)
					var/d = sqrt((lx - bx) ** 2 + (ly - by) ** 2)
					shape[(ly - 1) * size + lx] = clamp(0.85 * min(1, (d - bite) / 14 + 0.5), 0, 1)
	return shape

/// Octave value noise in 0..1, domain-warped by warp tiles when warp is set.
/datum/worldgen_v2/tidal/proc/fbm(size, seed, period, octaves, warp, throttled)
	var/list/layers = list()
	var/list/weights = list()
	var/total = 0
	var/layer_period = period
	var/weight = 1
	for(var/octave in 1 to octaves)
		layers += list(build_smooth_noise(size, max(3, layer_period), seed + 97 * octave, throttled))
		weights += weight
		total += weight
		layer_period /= 2
		weight *= 0.5
	var/list/wx
	var/list/wy
	if(warp)
		wx = build_smooth_noise(size, 30, seed + 5001, throttled)
		wy = build_smooth_noise(size, 30, seed + 5002, throttled)
	var/list/out = new /list(size * size)
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/sidx = idx
			if(warp)
				var/sx = clamp(round(lx + (wx[idx] - 0.5) * 2 * warp), 1, size)
				var/sy = clamp(round(ly + (wy[idx] - 0.5) * 2 * warp), 1, size)
				sidx = (sy - 1) * size + sx
			var/value = 0
			for(var/octave in 1 to octaves)
				var/list/layer = layers[octave]
				value += layer[sidx] * weights[octave]
			out[idx] = value / total
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
	return out

/// Steps from each column to the nearest column where sources is set (0 on a source; size if none is reachable).
/datum/worldgen_v2/tidal/proc/mask_distance(size, list/sources, throttled)
	var/count = size * size
	var/list/dist = new /list(count)
	var/list/queue = list()
	for(var/idx in 1 to count)
		if(sources[idx])
			dist[idx] = 0
			queue += idx
		else
			dist[idx] = -1
	var/head = 1
	while(head <= length(queue))
		var/idx = queue[head++]
		if(throttled && !(head % 2048))
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		var/lx = (idx - 1) % size + 1
		var/ly = round((idx - 1) / size) + 1
		for(var/list/step as anything in list(list(1, 0), list(-1, 0), list(0, 1), list(0, -1)))
			var/nx = lx + step[1]
			var/ny = ly + step[2]
			if(nx < 1 || ny < 1 || nx > size || ny > size)
				continue
			var/nidx = (ny - 1) * size + nx
			if(dist[nidx] != -1)
				continue
			dist[nidx] = dist[idx] + 1
			queue += nidx
	for(var/idx in 1 to count)
		if(dist[idx] == -1)
			dist[idx] = size
	return dist

/// Clears connected patches of mask smaller than minimum columns.
/datum/worldgen_v2/tidal/proc/drop_small(list/mask, size, minimum)
	var/count = size * size
	var/list/seen = new /list(count)
	var/list/out = mask.Copy()
	for(var/start in 1 to count)
		if(!mask[start] || seen[start])
			continue
		var/list/patch = list(start)
		seen[start] = TRUE
		var/head = 1
		while(head <= length(patch))
			var/idx = patch[head++]
			var/lx = (idx - 1) % size + 1
			for(var/nidx in list(lx < size ? idx + 1 : 0, lx > 1 ? idx - 1 : 0, idx + size, idx - size))
				if(nidx < 1 || nidx > count || !mask[nidx] || seen[nidx])
					continue
				seen[nidx] = TRUE
				patch += nidx
		if(length(patch) < minimum)
			for(var/idx in patch)
				out[idx] = FALSE
	return out

/// The eight neighbours of a column, inside the map.
/datum/worldgen_v2/tidal/proc/neighbours8(idx, size)
	. = list()
	var/lx = (idx - 1) % size + 1
	var/ly = round((idx - 1) / size) + 1
	for(var/dy in -1 to 1)
		for(var/dx in -1 to 1)
			if((dx || dy) && lx + dx >= 1 && lx + dx <= size && ly + dy >= 1 && ly + dy <= size)
				. += idx + dy * size + dx

/// Steep shores become rock: the highest share of the coast, in stretches.
/datum/worldgen_v2/tidal/proc/plan_cliffs(size, seed, throttled)
	var/count = size * size
	cliff = new /list(count)
	var/share = layout_cliff_share()
	if(!share)
		return
	var/list/cliff_noise = fbm(size, seed + 31, 10, 2, 0, throttled)
	var/list/score = new /list(count)
	var/list/scores = list()
	for(var/idx in 1 to count)
		if(!land[idx] || land_depth[idx] > 2)
			continue
		var/lx = (idx - 1) % size + 1
		var/ly = round((idx - 1) / size) + 1
		if(ly <= dock_top + 2)
			continue
		// Highest land within two steps.
		var/peak = 0
		for(var/ny in max(1, ly - 2) to min(size, ly + 2))
			for(var/nx in max(1, lx - 2) to min(size, lx + 2))
				var/nidx = (ny - 1) * size + nx
				if(land[nidx])
					peak = max(peak, height[nidx])
		score[idx] = peak * 2 + cliff_noise[idx]
		scores += score[idx]
	var/keep = round(length(scores) * share)
	if(!keep)
		return
	sortTim(scores, GLOBAL_PROC_REF(cmp_numeric_dsc))
	var/threshold = scores[keep]
	for(var/idx in 1 to count)
		if(!isnull(score[idx]) && score[idx] >= threshold)
			cliff[idx] = TRUE
	cliff = smooth_bool_mask(cliff, size, 1, throttled)
	for(var/idx in 1 to count)
		if(cliff[idx] && (!land[idx] || land_depth[idx] > 2))
			cliff[idx] = FALSE

/// Rain runs downhill to the sea: priority flood from the coast, ponds in the hollows, streams where enough water gathers.
/// Returns, for each land column, the column its water runs to next.
/datum/worldgen_v2/tidal/proc/plan_streams(size, list/jitter, throttled)
	var/count = size * size
	var/list/ground = new /list(count)
	for(var/idx in 1 to count)
		ground[idx] = height[idx] + jitter[idx] * 0.05
	var/list/filled = new /list(count)
	var/list/down = new /list(count)
	var/list/order = list()
	var/list/heap_key = list()
	var/list/heap_idx = list()
	for(var/idx in 1 to count)
		if(land[idx])
			continue
		for(var/nidx in neighbours8(idx, size))
			if(land[nidx] && isnull(filled[nidx]))
				filled[nidx] = ground[nidx]
				down[nidx] = idx
				heap_push(heap_key, heap_idx, filled[nidx], nidx)
	var/popped = 0
	while(length(heap_key))
		var/level = heap_key[1]
		var/idx = heap_pop(heap_key, heap_idx)
		if(level > filled[idx])
			continue
		order += idx
		if(throttled && !(++popped % 1024))
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		for(var/nidx in neighbours8(idx, size))
			if(land[nidx] && isnull(filled[nidx]))
				filled[nidx] = max(ground[nidx], level + 0.0005)
				down[nidx] = idx
				heap_push(heap_key, heap_idx, filled[nidx], nidx)

	lake = new /list(count)
	for(var/idx in 1 to count)
		if(land[idx] && round((idx - 1) / size) + 1 > dock_top + 2 && !cliff[idx] && filled[idx] - ground[idx] > 0.03)
			lake[idx] = TRUE
	for(var/idx in 1 to count)
		if(pocket[idx])
			lake[idx] = TRUE
	lake = drop_small(lake, size, 8)

	drainage = new /list(count)
	var/list/acc = drainage
	for(var/idx in 1 to count)
		acc[idx] = round((idx - 1) / size) + 1 > berth_top ? 1 : 0
	for(var/k in length(order) to 1 step -1)
		var/idx = order[k]
		var/next = down[idx]
		if(next && land[next])
			acc[next] += acc[idx]
	// Which mouth each column drains to; downstream columns come first in order.
	var/list/mouth = new /list(count)
	for(var/idx in order)
		var/next = down[idx]
		mouth[idx] = (!next || !land[next]) ? idx : mouth[next]

	stream = new /list(count)
	for(var/idx in 1 to count)
		if(!land[idx] || acc[idx] < 55 || lake[idx] || round((idx - 1) / size) + 1 <= dock_top)
			continue
		if(!mouth[idx] || acc[mouth[idx]] < 140)
			continue
		stream[idx] = TRUE
		// A diagonal step needs a corner column so the stream is joined edge to edge.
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
		if(stream[idx] && (cliff[idx] || !land[idx]))
			stream[idx] = FALSE
	return down

/datum/worldgen_v2/tidal/proc/heap_push(list/keys, list/values, key, value)
	keys += key
	values += value
	var/child = length(keys)
	while(child > 1)
		var/parent = round(child / 2)
		if(keys[parent] < keys[child] || (keys[parent] == keys[child] && values[parent] <= values[child]))
			break
		keys.Swap(parent, child)
		values.Swap(parent, child)
		child = parent

/datum/worldgen_v2/tidal/proc/heap_pop(list/keys, list/values)
	. = values[1]
	var/last = length(keys)
	keys[1] = keys[last]
	values[1] = values[last]
	keys.len--
	values.len--
	var/n = last - 1
	var/parent = 1
	while(TRUE)
		var/smallest = parent
		for(var/child in list(parent * 2, parent * 2 + 1))
			if(child <= n && (keys[child] < keys[smallest] || (keys[child] == keys[smallest] && values[child] < values[smallest])))
				smallest = child
		if(smallest == parent)
			break
		keys.Swap(parent, smallest)
		values.Swap(parent, smallest)
		parent = smallest

/// The middle course of the biggest streams drops into the caves; where none can, sinkholes do.
/datum/worldgen_v2/tidal/proc/plan_gorges(size, datum/wg2_rng/rng, list/down, list/jitter)
	var/count = size * size
	canyon = new /list(count)
	cave_river = new /list(count)
	var/list/heads = list()

	var/list/candidates = list()
	for(var/idx in 1 to count)
		if(stream[idx] && land_depth[idx] >= 6 && round((idx - 1) / size) + 1 > dock_top + 6)
			candidates["[idx]"] = drainage[idx] * 1000 + idx - 1
	sortTim(candidates, GLOBAL_PROC_REF(cmp_numeric_dsc), associative = TRUE)
	var/max_gorges = rng.rand_range(2, 4)
	for(var/key in candidates)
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

	if(length(heads) < 2)
		var/list/spots = list()
		for(var/idx in 1 to count)
			if(land[idx] && !stream[idx] && !lake[idx] && land_depth[idx] >= 3 && round((idx - 1) / size) + 1 > dock_top + 6)
				spots["[idx]"] = land_depth[idx] * 1000 + jitter[idx] * 999
		sortTim(spots, GLOBAL_PROC_REF(cmp_numeric_dsc), associative = TRUE)
		var/list/sinks = list()
		for(var/key in spots)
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

	// The stream below a gorge runs on underground: its surface bed is dry.
	for(var/idx in 1 to count)
		if(!canyon[idx] || !stream[idx])
			continue
		var/next = down[idx]
		while(next && land[next])
			if(!canyon[next])
				stream[next] = FALSE
				cave_river[next] = TRUE
			next = down[next]
	for(var/idx in 1 to count)
		if(canyon[idx])
			stream[idx] = FALSE

/datum/worldgen_v2/tidal/proc/far_from(idx, list/others, size, distance)
	var/lx = (idx - 1) % size
	var/ly = round((idx - 1) / size)
	for(var/other in others)
		var/dx = lx - (other - 1) % size
		var/dy = ly - round((other - 1) / size)
		if(sqrt(dx * dx + dy * dy) < distance)
			return FALSE
	return TRUE

/// Winding tunnels where a noise field crosses its middle, chambers where another peaks; more of both behind cliffs.
/datum/worldgen_v2/tidal/proc/plan_caves(size, seed, throttled)
	var/count = size * size
	var/list/tunnel_a = fbm(size, seed + 1301, 24, 2, 11, throttled)
	var/list/tunnel_b = fbm(size, seed + 1409, 19, 2, 11, throttled)
	var/list/chamber_n = fbm(size, seed + 1511, 12, 2, 4, throttled)
	var/list/cliff_dist = mask_distance(size, cliff, throttled)
	cave_open = new /list(count)
	for(var/idx in 1 to count)
		if(!land[idx])
			continue
		var/width = cliff_dist[idx] <= 6 ? 0.035 : 0.022
		if(abs(tunnel_a[idx] - 0.5) < width || (tunnel_b[idx] > 0.5 && abs(tunnel_b[idx] - 0.56) < width * 0.7))
			cave_open[idx] = TRUE
	// Tunnels at least two wide.
	var/list/wide = cave_open.Copy()
	for(var/idx in 1 to count)
		if(!cave_open[idx])
			continue
		for(var/nidx in list(idx + 1, idx + size))
			if(nidx <= count && land[nidx])
				wide[nidx] = TRUE
	cave_open = wide
	for(var/idx in 1 to count)
		if(land[idx] && chamber_n[idx] > (cliff_dist[idx] <= 6 ? 0.6 : 0.7))
			cave_open[idx] = TRUE
	// Floor under every gorge and underground stream, with a step of ledge round it.
	for(var/idx in 1 to count)
		if(!canyon[idx] && !cave_river[idx])
			continue
		cave_open[idx] = TRUE
		for(var/nidx in list(idx + 1, idx - 1, idx + size, idx - size))
			if(nidx >= 1 && nidx <= count && land[nidx])
				cave_open[nidx] = TRUE
	cave_open = smooth_bool_mask(cave_open, size, 1, throttled)
	for(var/idx in 1 to count)
		if(!land[idx])
			cave_open[idx] = FALSE
		if(canyon[idx] || cave_river[idx])
			cave_open[idx] = TRUE

/// Every cave under a gorge reaches the open water. Unreached ones get a tunnel to the nearest reached floor.
/datum/worldgen_v2/tidal/proc/connect_gorges_to_sea(size, throttled)
	for(var/attempt in 1 to 40)
		var/list/reached = reach_from_sea(size, throttled)
		var/orphan = 0
		for(var/idx in 1 to size * size)
			if(canyon[idx] && !reached[idx])
				orphan = idx
				break
		if(!orphan)
			return
		var/ox = (orphan - 1) % size + 1
		var/oy = round((orphan - 1) / size) + 1
		var/best = 0
		var/best_dist = INFINITY
		for(var/idx in 1 to size * size)
			if(!reached[idx])
				continue
			var/d = abs((idx - 1) % size + 1 - ox) + abs(round((idx - 1) / size) + 1 - oy)
			if(d < best_dist)
				best_dist = d
				best = idx
		if(!best)
			return
		carve_tunnel(size, ox, oy, (best - 1) % size + 1, round((best - 1) / size) + 1)
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)

/// Columns on the cave level reachable on foot or swimming from the open water.
/datum/worldgen_v2/tidal/proc/reach_from_sea(size, throttled)
	var/count = size * size
	var/list/reached = new /list(count)
	var/list/queue = list()
	for(var/idx in 1 to count)
		if(!land[idx])
			reached[idx] = TRUE
			queue += idx
	var/head = 1
	while(head <= length(queue))
		var/idx = queue[head++]
		if(throttled && !(head % 2048))
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		var/lx = (idx - 1) % size + 1
		var/ly = round((idx - 1) / size) + 1
		for(var/list/step as anything in list(list(1, 0), list(-1, 0), list(0, 1), list(0, -1)))
			var/nx = lx + step[1]
			var/ny = ly + step[2]
			if(nx < 1 || ny < 1 || nx > size || ny > size)
				continue
			var/nidx = (ny - 1) * size + nx
			if(reached[nidx] || !cave_open[nidx])
				continue
			reached[nidx] = TRUE
			queue += nidx
	return reached

/// A two-wide L-shaped tunnel through the rock.
/datum/worldgen_v2/tidal/proc/carve_tunnel(size, x1, y1, x2, y2)
	var/x = x1
	var/y = y1
	while(x != x2)
		open_cave(size, x, y)
		open_cave(size, x, y + 1)
		x += x2 > x ? 1 : -1
	while(y != y2)
		open_cave(size, x, y)
		open_cave(size, x + 1, y)
		y += y2 > y ? 1 : -1
	open_cave(size, x, y)

/datum/worldgen_v2/tidal/proc/open_cave(size, x, y)
	if(x < 1 || y < 1 || x > size || y > size)
		return
	var/idx = (y - 1) * size + x
	if(land[idx])
		cave_open[idx] = TRUE

/// Rocky coasts are boulders with gaps of loose rock, and loose rock spills a little way inland.
/datum/worldgen_v2/tidal/proc/plan_rocks(size, datum/wg2_rng/rng)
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
	for(var/idx in 1 to count)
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
		for(var/nidx in neighbours8(idx, size))
			if(cliff[nidx])
				if(rng.next_float() < 0.2)
					rocks[idx] = loose[rng.rand_range(0, 1) + 1]
				break

/// One ladder beside each gorge: a dry surface tile next to it, with cave floor below.
/datum/worldgen_v2/tidal/proc/place_ladders(size)
	ladders = list()
	var/list/seen = new /list(size * size)
	for(var/start in 1 to size * size)
		if(!canyon[start] || seen[start])
			continue
		// Walk this gorge, remembering the first good ladder spot.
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

/datum/worldgen_v2/tidal/realize_stack(datum/map_footprint/primary_fp, list/datum/space_level/levels, list/area/layer_areas, zone_band = ZONE_GREEN, throttled = TRUE)
	if(!primary_fp || length(levels) < PLANET_STACK_DEPTH)
		return FALSE
	if(islands)
		if(!realize_islands(primary_fp, levels, zone_band, throttled))
			return FALSE
		if(islands.mountains && !islands.draw_ranges(primary_fp, levels[1].z_value, throttled))
			return FALSE
		// Release the worker result on a fresh tick, after both replay paths finish.
		if(throttled)
			sleep(world.tick_lag)
		islands.release_job()
		return TRUE
	var/size = plan_size
	var/ox = primary_fp.low_x
	var/oy = primary_fp.low_y
	var/surface_z = levels[1].z_value
	var/cave_z = levels[2].z_value
	var/reef_z = levels[3].z_value
	log_mapping("Tidal planet: layout [layout], seed [plan_seed]")

	// Reef first, so things dropped through the water above land on it.
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			if(throttled && !(lx % 16))
				SSovermap.worldgen_yield(TRUE, min_iterations = 1)
			var/idx = row + lx
			var/turf_path = /turf/closed/mineral/tidal_seabed
			if(!land[idx])
				turf_path = rubble[idx] ? /turf/open/misc/tidal_reef/rubble : /turf/open/misc/tidal_reef
			place(locate(ox + lx - 1, oy + ly - 1, reef_z), turf_path)

	var/area/overmap_encounter/planetoid/tidal_sea/sea_area = new(null, GET_Z_PLANE_OFFSET(cave_z))
	sea_area.zone_band = zone_band
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			if(throttled && !(lx % 16))
				SSovermap.worldgen_yield(TRUE, min_iterations = 1)
			var/idx = row + lx
			var/turf_path = /turf/closed/mineral/random/beach
			if(!land[idx])
				turf_path = /turf/open/openspace/tidal_water
			else if(cave_river[idx])
				turf_path = /turf/open/water/beach/tidal_stream
			else if(cave_open[idx])
				turf_path = /turf/open/misc/asteroid/sand/beach/dense
			var/turf/placed = place(locate(ox + lx - 1, oy + ly - 1, cave_z), turf_path)
			if(!land[idx])
				placed.change_area(get_area(placed), sea_area)
	sea_area.reg_in_areas_in_z()
	// Seal the water where a cave opens onto it.
	for(var/ly in 2 to size - 1)
		var/row = (ly - 1) * size
		for(var/lx in 2 to size - 1)
			var/idx = row + lx
			if(land[idx])
				continue
			if(cave_open[idx + 1] || cave_open[idx - 1] || cave_open[idx + size] || cave_open[idx - size])
				new /obj/effect/abstract/tidal_seal(locate(ox + lx - 1, oy + ly - 1, cave_z))

	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			if(throttled && !(lx % 16))
				SSovermap.worldgen_yield(TRUE, min_iterations = 1)
			var/idx = row + lx
			var/turf/surface = place(locate(ox + lx - 1, oy + ly - 1, surface_z), surface_turf(idx, size))
			var/rock_path = rocks[idx]
			if(rock_path)
				var/obj/structure/flora/rock/rock = new rock_path(surface)
				if(istype(rock, /obj/structure/flora/rock/tidal_boulder))
					var/obj/structure/flora/rock/tidal_boulder/boulder = rock
					boulder.ore_zone = zone_band

	// Lower ladder first: the upper one links to it as it initializes.
	for(var/idx in ladders)
		var/lx = (idx - 1) % size + 1
		var/ly = round((idx - 1) / size) + 1
		new /obj/structure/ladder(locate(ox + lx - 1, oy + ly - 1, cave_z))
		new /obj/structure/ladder(locate(ox + lx - 1, oy + ly - 1, surface_z))
	return TRUE

/datum/worldgen_v2/tidal/proc/surface_turf(idx, size)
	if(!land[idx])
		// Rocky coasts drop straight into deep water.
		for(var/nidx in neighbours8(idx, size))
			if(cliff[nidx])
				return /turf/open/water/beach/deep/tidal_open_sea
		if(-height[idx] < 0.04 || sea_depth[idx] <= 1)
			return /turf/open/water/beach/tidal_shallows
		return /turf/open/water/beach/deep/tidal_open_sea
	if(canyon[idx])
		return /turf/open/openspace/tidal_canyon
	if(cliff[idx])
		return /turf/open/misc/asteroid/sand/beach/dense
	if(lake[idx])
		return /turf/open/water/beach/tidal_pond
	if(stream[idx])
		return /turf/open/water/beach/tidal_stream
	return /turf/open/misc/asteroid/sand/beach

/datum/worldgen_v2/tidal/proc/place(turf/target, turf_path)
	if(target.type == turf_path)
		return target
	var/turf/placed = target.ChangeTurf(turf_path, flags = CHANGETURF_IGNORE_AIR)
	placed.assemble_baseturfs(initial(placed.baseturfs) || placed.type)
	// What's under the green here is mud, then sand. Elsewhere there's a chasm.
	if(istype(placed, /turf/open/misc/grass/jungle))
		placed.baseturfs = baseturfs_string_list(list(/turf/open/misc/asteroid/sand/beach, /turf/open/misc/dirt/jungle/dark), placed)
	else if(istype(placed, /turf/open/misc/grass) || istype(placed, /turf/open/misc/dirt))
		placed.baseturfs = baseturfs_string_list(list(/turf/open/misc/asteroid/sand/beach), placed)
	return placed

#undef TIDAL_SEA
#undef TIDAL_LAND
#undef TIDAL_LAYOUT_SINGLE
#undef TIDAL_LAYOUT_CHAIN
#undef TIDAL_LAYOUT_ATOLL
#undef TIDAL_LAYOUT_BAY
