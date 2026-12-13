// Beach planets are worked out by a library of our own, on a thread of its own, so the game never waits on it.
// What comes back is the turfs, looks and things for each row of each level. Building them is done here.

#define ISLANDS_LIBRARY "planetgen64"

/// One planet from the library.
/datum/island_plan
	var/id
	/// Turf types, by the numbers the rows use for them.
	var/list/legend
	/// Looks, by the numbers the rows use for them: sheet, state, pixel x, pixel y, layer, colour, alpha.
	var/list/looks
	/// By look: whether the turf it's on keeps it, or the ground redraws it.
	var/list/lasting
	/// One fitted sheet and its row runs per mountain range.
	var/list/mountains

/datum/island_plan/Destroy()
	release_job()
	return ..()

/datum/island_plan/proc/release_job()
	if(id)
		call_ext(ISLANDS_LIBRARY, "planet_drop")(id)
		id = null

/// Works out the planet with this number. Sleeps until it's done. FALSE if there's no library, or it failed.
/datum/island_plan/proc/draw_up(seed, size, throttled)
	// The stock 32-bit daemon cannot load the native 64-bit library.
	if(!rd_api() || !fexists("[ISLANDS_LIBRARY].dll"))
		return FALSE
	id = call_ext(ISLANDS_LIBRARY, "planet_start")(num2text(seed, 12), size ? num2text(size) : "", "regional")
	var/state = "working"
	while(state == "working")
		sleep(world.tick_lag)
		state = call_ext(ISLANDS_LIBRARY, "planet_state")(id)
	if(state != "done")
		log_mapping("Beach planet [seed]: [state]")
		return FALSE
	// Table plans run outside the worldgen queue. Charge their own budget
	// instead of borrowing whichever job happens to hold the queue.
	SSovermap.worldgen_yield(throttled, min_iterations = 1)
	var/list/head = part("head")
	if(!islist(head) || (size && head["size"] != size))
		log_mapping("Beach planet [seed]: library returned size [head?["size"]], expected [size]")
		return FALSE
	legend = list()
	for(var/path in head["legend"])
		var/turf_path = text2path(path)
		if(!ispath(turf_path, /turf))
			log_mapping("Beach planet [seed]: unknown turf [path]")
			return FALSE
		legend += turf_path
	looks = list()
	for(var/n in 1 to head["looks"])
		looks += part("looks [n]")
		SSovermap.worldgen_yield(throttled, min_iterations = 1)
	lasting = list()
	for(var/list/look as anything in looks)
		lasting += !(look[1] in list("base", "ground", "fresh", "dune_pool"))
		if(!(length(lasting) % 256))
			SSovermap.worldgen_yield(throttled, min_iterations = 1)
	for(var/index in 1 to (head["mountains"] || 0))
		var/list/ridge = part("mountain [index]")
		var/sheet = read_atlas(index, throttled)
		if(!sheet)
			log_mapping("Beach planet [seed]: missing mountain sheet [index]")
			return FALSE
		ridge["sheet"] = sheet
		LAZYADD(mountains, list(ridge))
	return TRUE

/// All chunks except the last encode 24 KiB, so padding occurs only at the end.
/// Import the DMI as one resource. Decoding to DM text would lose binary zeros.
/datum/island_plan/proc/read_atlas(index, throttled)
	var/count = text2num(call_ext(ISLANDS_LIBRARY, "planet_part")(id, "atlas [index]"))
	if(!count)
		return
	var/list/chunks = list("face = filedata(\"name=range[id]_[index].dmi;encoding=base64\",{\"\n")
	for(var/i in 1 to count)
		var/chunk = call_ext(ISLANDS_LIBRARY, "planet_part")(id, "atlas [index] [i]")
		if(!length(chunk))
			return
		chunks += chunk
		SSovermap.worldgen_yield(throttled, min_iterations = 1)
	chunks += "\n\"})\n"
	// The savefile decoder needs the complete DMI. Give the string join,
	// import and resource read separate turns behind input processing.
	sleep(world.tick_lag)
	SSovermap.worldgen_yield(throttled, min_iterations = 1)
	var/encoded = jointext(chunks, "")
	sleep(world.tick_lag)
	SSovermap.worldgen_yield(throttled, min_iterations = 1)
	var/savefile/buffer = new
	buffer.ImportText("/", encoded)
	sleep(world.tick_lag)
	SSovermap.worldgen_yield(throttled, min_iterations = 1)
	var/sheet
	READ_FILE(buffer["face"], sheet)
	sleep(world.tick_lag)
	return sheet

// At most 36 slices per group. An exposed turf needs at most 8 by 6 groups
// for a 19 by 15 view, leaving space for its own ground and decorations.
#define RIDGE_GROUP_SIZE 6

/// Leave the collision, visibility and lighting of every cell intact. The original
/// face casts the cliff shadow. Only the fitted art can extend past the first wall.
/datum/island_plan/proc/draw_ranges(datum/map_footprint/site, z, throttled)
	for(var/list/ridge as anything in mountains)
		var/list/slices = list()
		var/list/accents = list()
		for(var/list/run as anything in ridge["runs"])
			var/y = site.low_y + run[1] - 1
			var/start = site.low_x + run[2] - 1
			for(var/i in 0 to length(run[4]) - 1)
				var/turf/closed/massif/rock = locate(start + i, y, z)
				if(!istype(rock))
					log_mapping("Beach mountain outside closed rock at [start + i], [y], [z]")
					return FALSE
				var/mutable_appearance/face = mutable_appearance(ridge["sheet"], "[run[3] + i]", ridge["layer"], rock, ridge["plane"], 255, RESET_COLOR|RESET_ALPHA|RESET_TRANSFORM)
				face.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
				beach_mark_cliff(face)
				rock.add_overlay(face)
				slices[rock] = face.icon_state
				// Only the baked wind and stream belong to the hidden face.
				for(var/obj/effect/overlay/tidal_scenery/accent in rock)
					if(accent.icon == 'voidcrew/icons/beach_planet/mountain_wind.dmi' || accent.icon == 'voidcrew/icons/beach_planet/mountain_fall.dmi')
						LAZYADD(accents[rock], accent)
				if(throttled)
					SSovermap.worldgen_yield(TRUE, min_iterations = 8)

		var/list/visited = list()
		for(var/turf/start as anything in slices)
			if(!visited[start])
				draw_shoulder(start, ridge, slices, accents, visited, throttled)
	return TRUE

/// The atlas packs several separate shoulders into one sheet. Follow cardinal
/// neighbours just as the painter does. A pass, even one tile wide, splits the
/// picture. Grouping by coordinates alone could show the opposite wall.
/datum/island_plan/proc/draw_shoulder(turf/start, list/ridge, list/slices, list/accents, list/visited, throttled)
	var/list/queue = list(start)
	visited[start] = TRUE
	var/list/groups = list()
	var/list/border = list()
	var/index = 1
	while(index <= length(queue))
		var/turf/rock = queue[index++]
		for(var/direction in GLOB.cardinals)
			var/turf/neighbor = get_step(rock, direction)
			if(!slices[neighbor])
				border |= rock
			else if(!visited[neighbor])
				visited[neighbor] = TRUE
				queue += neighbor

		var/dx = (rock.x - 1) % RIDGE_GROUP_SIZE
		var/dy = (rock.y - 1) % RIDGE_GROUP_SIZE
		var/turf/origin = locate(rock.x - dx, rock.y - dy, rock.z)
		var/mutable_appearance/group = groups[origin]
		if(!group)
			// A transparent parent positions the same set of states on each carrier.
			group = mutable_appearance('voidcrew/icons/beach_planet/sea.dmi', "none", ridge["layer"], rock, BEACH_RIDGE_PLANE, 255, RESET_COLOR|RESET_ALPHA|RESET_TRANSFORM)
			group.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
			groups[origin] = group
		var/mutable_appearance/piece = mutable_appearance(ridge["sheet"], slices[rock], ridge["layer"])
		piece.pixel_x = dx * world.icon_size
		piece.pixel_y = dy * world.icon_size
		piece.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
		group.overlays += piece
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 16)

	// The carrier can be at the opposite edge of the view, including the
	// extra row or column sent while gliding. Half a view leaves a straight
	// cut across the shoulder when only its tip is in sight.
	for(var/turf/rim as anything in border)
		var/list/visible_groups = list()
		for(var/turf/origin as anything in groups)
			var/dx = origin.x - rim.x
			var/dy = origin.y - rim.y
			if(dx > 19 || dy > 15 || dx + RIDGE_GROUP_SIZE <= -19 || dy + RIDGE_GROUP_SIZE <= -15)
				continue
			var/mutable_appearance/group = groups[origin]
			group.pixel_x = dx * world.icon_size
			group.pixel_y = dy * world.icon_size
			visible_groups += group.appearance
		rim.add_overlay(visible_groups)
		draw_rock_base(rim)
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)

	// A translucent wind strip would become solid if every nearby carrier
	// repeated it. Only the first exposed rock along each axis carries it.
	for(var/turf/source as anything in accents)
		if(!(source in queue))
			continue
		for(var/direction in GLOB.cardinals)
			var/turf/rim = source
			for(var/distance in 1 to 9)
				rim = get_step(rim, direction)
				if(!slices[rim])
					break
				if(slices[get_step(rim, direction)])
					continue
				for(var/obj/effect/overlay/tidal_scenery/accent as anything in accents[source])
					var/mutable_appearance/detail = mutable_appearance(accent.icon, accent.icon_state, accent.layer, rim, BEACH_RIDGE_PLANE, accent.alpha, RESET_COLOR|RESET_ALPHA|RESET_TRANSFORM)
					detail.pixel_x = (source.x - rim.x) * world.icon_size + accent.pixel_x
					detail.pixel_y = (source.y - rim.y) * world.icon_size + accent.pixel_y
					detail.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
					rim.add_overlay(detail)
				break

/// At grazing angles you can see the ground right up to a hidden wall.
/// The painted lip is inset a few pixels from the tile boundary. Carry the
/// two actual 16px slab quarters under that lip from the adjoining ground.
/// Nothing from an open cell or the opposite half of the wall is projected.
/datum/island_plan/proc/draw_rock_base(turf/closed/massif/rock)
	for(var/direction in GLOB.cardinals)
		var/turf/ground = get_step(rock, direction)
		if(!isopenturf(ground))
			continue
		for(var/image/slab as anything in rock.overlays)
			if(slab.icon != 'voidcrew/icons/beach_planet/slabs.dmi')
				continue
			if((direction == NORTH && !slab.pixel_y) || (direction == SOUTH && slab.pixel_y))
				continue
			if((direction == EAST && !slab.pixel_x) || (direction == WEST && slab.pixel_x))
				continue
			var/mutable_appearance/piece = new(slab)
			piece.plane = BEACH_RIDGE_BASE_PLANE
			piece.pixel_x += (rock.x - ground.x) * world.icon_size
			piece.pixel_y += (rock.y - ground.y) * world.icon_size
			piece.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
			ground.add_overlay(piece)

#undef RIDGE_GROUP_SIZE

/datum/island_plan/proc/part(name)
	return json_decode(call_ext(ISLANDS_LIBRARY, "planet_part")(id, name))

/datum/worldgen_v2/tidal
	/// The planet the library made, if there is one.
	var/datum/island_plan/islands

/datum/worldgen_v2/tidal/Destroy()
	QDEL_NULL(islands)
	return ..()

/datum/worldgen_v2/tidal/proc/plan_islands(seed, size, throttled)
#if defined(PLANET_TEST) || defined(RUSTDREAM_BENCH)
	seed = planet_test_seed() || seed
#endif
	plan_seed = seed
	plan_size = size
	// Register before spawning the first stack. Water handles immersion as soon as a rock arrives.
	GLOB.immerse_ignored_movable[/obj/structure/flora/rock/tidal_boulder/standing] = TRUE
	GLOB.immerse_ignored_movable[/obj/structure/flora/tree/jungle/mangrove] = TRUE
	islands = new
	if(islands.draw_up(seed, size, throttled))
		return TRUE
	QDEL_NULL(islands)
	return FALSE

/datum/worldgen_v2/tidal/proc/realize_islands(datum/map_footprint/primary_fp, list/datum/space_level/levels, zone_band, throttled)
	log_mapping("Beach planet [plan_seed]")
	var/size = plan_size
	var/ox = primary_fp.low_x - 1
	var/oy = primary_fp.low_y - 1
	var/cave_z = levels[2].z_value
	var/area/overmap_encounter/planetoid/tidal_sea/sea_area = new(null, GET_Z_PLANE_OFFSET(cave_z))
	sea_area.zone_band = zone_band
	var/list/datum/ground_painting/paintings = list()
	for(var/depth in 1 to 2)
		var/datum/ground_painting/painting = new(primary_fp, levels[depth].z_value, ox, oy, size)
		var/list/banks = islands.part("banks [depth]")
		for(var/i in 1 to size * size)
			painting.wet[i] = text2ascii(banks["water"], i) - 48
			painting.fresh[i] = text2ascii(banks["own"], i) - 48
			if(throttled && !(i % 64))
				SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		paintings += painting

	// Every turf first, from the bottom up, so things dropped through a hole have something to land on.
	var/list/rows = new(PLANET_STACK_DEPTH)
	for(var/depth in PLANET_STACK_DEPTH to 1 step -1)
		var/z = levels[depth].z_value
		rows[depth] = list()
		for(var/ly in 1 to size)
			var/list/row = islands.part("row [depth] [ly]")
			rows[depth] += list(row)
			if(throttled)
				SSovermap.worldgen_yield(TRUE, min_iterations = 1)
			var/list/cells = row["t"]
			for(var/lx in 1 to size)
				if(throttled && !(lx % 16))
					SSovermap.worldgen_yield(TRUE, min_iterations = 1)
				var/turf/placed = place(locate(ox + lx, oy + ly, z), islands.legend[cells[lx]])
				if(depth <= 2)
					paintings[depth].native[(ly - 1) * size + lx] = placed.type
				if(istype(placed, /turf/open/openspace/tidal_water))
					placed.change_area(get_area(placed), sea_area)
			row["t"] = null
		if(depth == 2)
			seal_caves(primary_fp, size, cave_z, throttled)
	sea_area.reg_in_areas_in_z()

	for(var/depth in 1 to PLANET_STACK_DEPTH)
		var/list/made = new(length(islands.looks)) // this level's looks
		for(var/ly in 1 to size)
			var/list/row = rows[depth][ly]
			rows[depth][ly] = null
			for(var/list/entry as anything in row["o"])
				var/turf/spot = locate(ox + entry[1], oy + ly, levels[depth].z_value)
				var/obj/built = build_entry(entry, spot, zone_band)
				if(depth <= 2)
					note_entry(entry, spot, built, depth, paintings[depth])
				if(throttled)
					SSovermap.worldgen_yield(TRUE, min_iterations = 16)
			for(var/list/tile as anything in row["l"])
				draw_tile(locate(ox + tile[1], oy + ly, levels[depth].z_value), tile[2], made, paintings[min(depth, 2)], depth <= 2)
				if(throttled)
					SSovermap.worldgen_yield(TRUE, min_iterations = 8)
		rows[depth] = null
	for(var/datum/ground_painting/painting as anything in paintings)
		painting.watch()
	return TRUE

/// What redrawing the ground needs to know about a thing that was just put down.
/datum/worldgen_v2/tidal/proc/note_entry(list/entry, turf/spot, obj/built, depth, datum/ground_painting/painting)
	if(entry[2] == "s")
		var/place = painting.place_of(spot)
		painting.sea_state[place] = entry[4]
		if(entry[9])
			painting.note_water(spot, place, entry[9])
	else if(!built)
		return
	else if(entry[2] == "out")
		LAZYSET(painting.cave_exits, spot, built)
	else if(findtext(entry[3], "fall_") == 1)
		// The ceiling fall depends on its two landing tiles. Surface falls also need their rock face.
		var/static/list/rock_height = list("fall_cliff3" = 3, "fall_cliff2" = 2, "fall_gorge" = 2)
		if(entry[3] == "fall_cave" || entry[3] == "fall_cave_pool")
			painting.add_scenery(built, spot, 2, 1)
			if(entry[3] == "fall_cave" && findtext(entry[4], "column_") == 1)
				draw_cave_flow(built, spot, painting, copytext(entry[4], -1))
		else
			painting.add_scenery(built, locate(spot.x, spot.y - 1, spot.z), 2, (rock_height[entry[3]] || 1) + 1)
	else if(depth == 1 && entry[2] == "o" && isopenspaceturf(spot))
		painting.add_scenery(built, spot)

/// One row per turf keeps the stream in view when the landing scrolls off screen.
/// Opaque rock can hide a row before plane sorting. Project just the water from the
/// visible landing too, without exposing the rock's contents or changing its light.
/datum/worldgen_v2/tidal/proc/draw_cave_flow(obj/landing, turf/spot, datum/ground_painting/painting, phase)
	var/flow_icon = 'voidcrew/icons/beach_planet/fall_cave_flow.dmi'
	var/turf/above = spot
	// Allow a full 15-row view beyond the four rows of water north of impact.
	for(var/row in 0 to 19)
		var/state = "flow[row % 6]_[phase]"
		var/mutable_appearance/water = mutable_appearance(flow_icon, state, ABOVE_MOB_LAYER, spot, ABOVE_LIGHTING_PLANE, 211)
		water.pixel_x = -landing.pixel_x
		water.pixel_y = (row + 1) * world.icon_size - landing.pixel_y
		water.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
		landing.add_overlay(water)

		if(above)
			above = get_step(above, NORTH)
		if(!above || !painting.place_of(above))
			above = null
			continue
		var/obj/effect/overlay/tidal_scenery/slice = new(above)
		slice.icon = flow_icon
		slice.icon_state = state
		slice.layer = ABOVE_MOB_LAYER
		slice.alpha = 155
		SET_PLANE_EXPLICIT(slice, ABOVE_LIGHTING_PLANE, above)
		painting.add_scenery(slice, spot, 2, 1)

/// Draws the ground on one turf. numbers: which looks. made: this level's looks so far, by number. known: whether the painting covers this level.
/datum/worldgen_v2/tidal/proc/draw_tile(turf/spot, list/numbers, list/made, datum/ground_painting/painting, known)
	var/list/drawn = list()
	var/place = known && painting.place_of(spot)
	for(var/n in numbers)
		var/list/look = islands.looks[n]
		var/appearance = made[n]
		if(!appearance)
			appearance = made[n] = painting.look(look[1], look[2], look[3], look[4], look[5], spot, look[6], look[7])
		if(known)
			switch(look[1])
				if("blacksand_tube", "blacksand_pits", "mangrove_mud", "mangrove_reflect")
					regional_ground(look, spot, appearance, painting)
				if("dune_pool")
					painting.note_water(spot, place, null, copytext(look[2], 1, 3))
				if("fresh")
					if(look[6])
						painting.note_water(spot, place, look[6])
		drawn += appearance
		if(!known || !islands.lasting[n])
			continue
		LAZYADD(painting.fixed[place], appearance)
		// The open sea is see-through, so its own sprite would show under the coast's.
		if(look[1] == "coast" && istype(spot, /turf/open/water/beach/deep/tidal_open_sea))
			spot.icon = ground_sheet("sea")
			spot.icon_state = "none"
			spot.alpha = 255
			painting.sea_state[place] = "none"
	spot.add_overlay(drawn)
	if(known)
		painting.worn[place] = drawn

/// Keeps the sea out where a cave opens onto it.
/datum/worldgen_v2/tidal/proc/seal_caves(datum/map_footprint/primary_fp, size, z, throttled)
	for(var/turf/open/openspace/tidal_water/water in block(primary_fp.low_x, primary_fp.low_y, z, primary_fp.low_x + size - 1, primary_fp.low_y + size - 1, z))
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		tidal_seal(water)

/proc/tidal_seal(turf/water)
	if(locate(/obj/effect/abstract/tidal_seal) in water)
		return
	for(var/dir in GLOB.cardinals)
		var/turf/beside = get_step(water, dir)
		if(isopenturf(beside) && !istype(beside, /turf/open/openspace/tidal_water))
			new /obj/effect/abstract/tidal_seal(water)
			return

/// Puts one thing on a turf. entry: where along the row, what kind of thing, then its look.
/datum/worldgen_v2/tidal/proc/build_entry(list/entry, turf/spot, zone_band)
	var/obj/built
	switch(entry[2])
		if("t")
			var/path = text2path(entry[3])
			if(path)
				built = new path(spot)
				if(istype(built, /obj/structure/flora) && !GET_Z_PLANE_OFFSET(spot.z))
					beach_mark_height(built, entry)
			return
		if("in")
			new /obj/structure/tidal_cave_mouth(spot)
			return
		if("out")
			return new /obj/effect/tidal_cave_exit(spot)
		if("d")
			var/path = text2path(entry[3])
			new path(spot)
			return
		if("s")
			spot.icon = ground_sheet("sea")
			spot.icon_state = entry[4]
			spot.color = entry[9]
			spot.alpha = 255
			return
		if("c")
			built = new /obj/structure/tidal_cliff(spot)
		if("r")
			if(istype(spot, /turf/closed/massif))
				built = new /obj/effect/overlay/tidal_scenery(spot)
			else
				var/obj/structure/flora/rock/tidal_boulder/boulder
				if(entry[3] == "seastack" || entry[3] == "seastack_small")
					boulder = new /obj/structure/flora/rock/tidal_boulder/standing(spot)
				else
					boulder = new(spot)
				boulder.ore_zone = zone_band
				built = boulder
		if("f")
			built = entry[3] == "palms" ? new /obj/structure/flora/tree/palm/tidal(spot) : new /obj/structure/flora/tree/jungle/small/tidal(spot)
		if("p")
			built = new /obj/structure/flora/rock/pile/tidal_rubble(spot)
		else
			if(findtext(entry[3], "surf_") == 1)
				wash_rock(entry, spot)
				return
			built = regional_object(entry, spot, zone_band)
	built.icon = ground_sheet(entry[3])
	built.icon_state = entry[4]
	built.pixel_x = entry[5]
	built.pixel_y = entry[6]
	built.layer = entry[7]
	if(entry[8])
		SET_PLANE_EXPLICIT(built, FLOOR_PLANE, spot)
	else if(istype(spot, /turf/closed/massif) && istype(built, /obj/effect/overlay/tidal_scenery))
		// Adjacent rim slices can overlap the two-cell entrance. Keep the
		// visible cave arch and cliff details above those projected slices.
		SET_PLANE_EXPLICIT(built, BEACH_RIDGE_PLANE, spot)
	else if(istype(built, /obj/structure/flora/tree))
		// Tree parents normally sit above the game plane. Mist must cross the crowns.
		SET_PLANE_EXPLICIT(built, GAME_PLANE, spot)
	built.color = entry[9]
	built.alpha = entry[10]
	if(length(entry) > 10 && entry[11])
		var/flip = entry[11]
		built.transform = matrix((flip & 1) ? -1 : 1, 0, 0, 0, (flip & 2) ? -1 : 1, 0)
	var/cave_spray = entry[3] == "fall_cave" && findtext(built.icon_state, "spray_") == 1
	if((entry[3] == "fall_cave" && !cave_spray) || entry[3] == "fall_cliff2" || entry[3] == "fall_cliff3")
		// Keep the main flow behind the swimmer, with a translucent copy in front.
		built.add_overlay(mutable_appearance(built.icon, built.icon_state, built.layer, alpha = 126))
		built.layer = BELOW_MOB_LAYER
	else if(cave_spray || (entry[3] == "fall_foot" && !entry[8]))
		// The pool already carries the foam. Only a thin veil of spray crosses the swimmer.
		built.add_overlay(mutable_appearance(built.icon, built.icon_state, built.layer, alpha = 90))
		built.layer = BELOW_MOB_LAYER + 0.01
	if(entry[2] == "r" && !istype(spot, /turf/closed/massif))
		var/static/list/tall = icon_states_fast('voidcrew/icons/beach_planet/rocktops.dmi')
		if(built.icon_state in tall) // people walk in front of its foot and behind its top
			built.add_overlay(mutable_appearance('voidcrew/icons/beach_planet/rocktops.dmi', built.icon_state, ABOVE_MOB_LAYER))
			built.AddComponent(/datum/component/seethrough, SEE_THROUGH_MAP_THREE_X_TWO)
	if(!GET_Z_PLANE_OFFSET(spot.z))
		beach_mark_height(built, entry)
	return built

/// Attach the surf to its stack so the foam disappears when the rock is mined.
/datum/worldgen_v2/tidal/proc/wash_rock(list/entry, turf/spot)
	var/obj/structure/flora/rock/tidal_boulder/rock = locate() in spot
	if(!rock)
		return
	var/mutable_appearance/surf = mutable_appearance(ground_sheet(entry[3]), entry[4], entry[7])
	surf.pixel_x = entry[5] - rock.pixel_x
	surf.pixel_y = entry[6] - rock.pixel_y
	rock.add_overlay(surf)

#if defined(PLANET_TEST) || defined(RUSTDREAM_BENCH)
/// Test builds can ask for one planet in particular: the number on disk, else the one there was when this was compiled.
/proc/planet_test_seed()
	if(fexists("data/planet_test/seed.txt"))
		return text2num(file2text("data/planet_test/seed.txt"))
#if fexists("../../../data/planet_test/seed.txt") // from this file, where the line below is from the project
	return text2num(file2text('data/planet_test/seed.txt'))
#endif
#endif

#undef ISLANDS_LIBRARY
