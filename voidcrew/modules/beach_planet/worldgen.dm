// Lays out the beach planet's three levels from one land/sea map.
// Surface: islands, shallows, open sea, gorges into the caves.
// Caves: tunnels under the islands, open water under the sea; the caves open onto the water.
// Reef: sea floor under the sea, rock under the islands.

#define TIDAL_SEA 0
#define TIDAL_LAND 1

/datum/worldgen_v2/tidal
	/// TIDAL_LAND or TIDAL_SEA for each column.
	var/list/land
	/// Steps from the nearest sea column (0 on the sea).
	var/list/land_depth
	/// Steps from the nearest land column (0 on land).
	var/list/sea_depth
	/// Surface columns that are gorges.
	var/list/canyon
	/// Cave-level columns that are open floor (under land only).
	var/list/cave_open
	/// Columns that get a ladder on the surface and in the caves.
	var/list/ladders
	/// Reef columns that are coral rubble.
	var/list/rubble

/datum/worldgen_v2/tidal/plan(seed, size = 123, throttled = FALSE)
	..()
	var/count = size * size
	// Ships berth along the south edge, in the bottom rows.
	var/dry_rows = 46
	var/edge_band = round(size / 10)
	var/list/height = build_warped_fbm(size, seed, round(size / 6), round(size / 18), throttled)
	land = new /list(count)
	for(var/ly in 1 to size)
		var/row = (ly - 1) * size
		for(var/lx in 1 to size)
			var/idx = row + lx
			var/value = height[idx]
			// The docks sit along the south edge: keep it dry.
			if(ly <= dry_rows)
				value += 1
			else if(ly <= dry_rows + 12)
				value += (dry_rows + 12 - ly) / 12 * 0.4
			// Sea all round the other three edges.
			var/edge = min(lx - 1, size - lx, size - ly)
			if(edge < edge_band)
				value -= (edge_band - edge) / edge_band * 0.35
			land[idx] = value > 0.56 ? TIDAL_LAND : TIDAL_SEA
	land = smooth_bool_mask(land, size, 3, throttled)

	land_depth = distance_field(size, TRUE, throttled)
	sea_depth = distance_field(size, FALSE, throttled)

	// Gorges: narrow ridges of a second noise field, inland, away from the docks.
	var/list/gorge_noise = build_smooth_noise(size, 16, seed + 707, throttled)
	canyon = new /list(count)
	for(var/idx in 1 to count)
		var/ly = round((idx - 1) / size) + 1
		if(land[idx] && land_depth[idx] >= 5 && ly > dry_rows + 6 && abs(gorge_noise[idx] - 0.5) < 0.045)
			canyon[idx] = TRUE
	canyon = smooth_bool_mask(canyon, size, 1, throttled)
	for(var/idx in 1 to count)
		if(canyon[idx] && (!land[idx] || land_depth[idx] < 4))
			canyon[idx] = FALSE

	// Caves under the land. More of them near the coast, so they open onto the water.
	var/list/cave_noise = build_warped_fbm(size, seed + 1301, 12, 5, throttled)
	cave_open = new /list(count)
	for(var/idx in 1 to count)
		if(!land[idx])
			continue
		var/limit = land_depth[idx] <= 6 ? 0.5 : 0.58
		if(cave_noise[idx] > limit)
			cave_open[idx] = TRUE
	// Floor under every gorge, with a step of ledge round it.
	for(var/ly in 2 to size - 1)
		var/row = (ly - 1) * size
		for(var/lx in 2 to size - 1)
			var/idx = row + lx
			if(canyon[idx] || canyon[idx + 1] || canyon[idx - 1] || canyon[idx + size] || canyon[idx - size])
				if(land[idx])
					cave_open[idx] = TRUE
	cave_open = smooth_bool_mask(cave_open, size, 1, throttled)
	for(var/idx in 1 to count)
		if(!land[idx])
			cave_open[idx] = FALSE
	connect_gorges_to_sea(size, throttled)
	place_ladders(size)

	var/list/reef_noise = build_smooth_noise(size, 9, seed + 1907, throttled)
	rubble = new /list(count)
	for(var/idx in 1 to count)
		rubble[idx] = !land[idx] && reef_noise[idx] > 0.62
	return TRUE

/// Steps from each column to the nearest column of the other kind (from_land: measured on land).
/datum/worldgen_v2/tidal/proc/distance_field(size, from_land, throttled)
	var/count = size * size
	var/list/dist = new /list(count)
	var/list/queue = list()
	for(var/idx in 1 to count)
		if(!!land[idx] == from_land)
			dist[idx] = -1
		else
			dist[idx] = 0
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
			if(dist[nidx] != -1)
				continue
			dist[nidx] = dist[idx] + 1
			queue += nidx
	for(var/idx in 1 to count)
		if(dist[idx] == -1)
			dist[idx] = size
	return dist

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
				else if(!spot && land[nidx] && cave_open[nidx])
					spot = nidx
		if(spot)
			ladders += spot

/datum/worldgen_v2/tidal/realize_stack(datum/map_footprint/primary_fp, list/datum/space_level/levels, list/area/layer_areas, zone_band = ZONE_GREEN, throttled = TRUE)
	if(!primary_fp || length(levels) < PLANET_STACK_DEPTH)
		return FALSE
	var/size = plan_size
	var/ox = primary_fp.low_x
	var/oy = primary_fp.low_y
	var/surface_z = levels[1].z_value
	var/cave_z = levels[2].z_value
	var/reef_z = levels[3].z_value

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
			var/turf_path = /turf/open/misc/asteroid/sand/beach
			if(!land[idx])
				turf_path = sea_depth[idx] <= 3 ? /turf/open/water/beach/tidal_shallows : /turf/open/water/beach/deep/tidal_open_sea
			else if(canyon[idx])
				turf_path = /turf/open/openspace/tidal_canyon
			place(locate(ox + lx - 1, oy + ly - 1, surface_z), turf_path)

	// Lower ladder first: the upper one links to it as it initializes.
	for(var/idx in ladders)
		var/lx = (idx - 1) % size + 1
		var/ly = round((idx - 1) / size) + 1
		new /obj/structure/ladder(locate(ox + lx - 1, oy + ly - 1, cave_z))
		new /obj/structure/ladder(locate(ox + lx - 1, oy + ly - 1, surface_z))
	return TRUE

/datum/worldgen_v2/tidal/proc/place(turf/target, turf_path)
	if(target.type == turf_path)
		return target
	var/turf/placed = target.ChangeTurf(turf_path, flags = CHANGETURF_IGNORE_AIR)
	placed.assemble_baseturfs(initial(placed.baseturfs) || placed.type)
	return placed

#undef TIDAL_SEA
#undef TIDAL_LAND
