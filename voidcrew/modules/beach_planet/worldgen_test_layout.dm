// Planet test builds can load a drawn-up planet from data/planet_test/planet.json in place of a generated one.

#if defined(PLANET_TEST) || defined(RUSTDREAM_BENCH)

/// The layout on disk, else the one there was when this was compiled, else null.
/proc/tidal_test_layout()
	if(fexists("data/planet_test/planet.json"))
		return file2text("data/planet_test/planet.json")
#if fexists("../../../data/planet_test/planet.json") // from this file, where the line below is from the project
	return file2text('data/planet_test/planet.json')
#endif

/datum/worldgen_v2/tidal/plan(seed, size = 123, throttled = FALSE)
	if(!tidal_test_layout())
		return ..()
	plan_seed = seed
	plan_size = size
	return TRUE

/datum/worldgen_v2/tidal/realize_stack(datum/map_footprint/primary_fp, list/datum/space_level/levels, list/area/layer_areas, zone_band = ZONE_GREEN, throttled = TRUE)
	var/layout_text = tidal_test_layout()
	if(!layout_text)
		return ..()
	var/list/layout = json_decode(layout_text)
	var/size = layout["size"]
	if(!primary_fp || length(levels) < PLANET_STACK_DEPTH || size > plan_size)
		return FALSE
	log_mapping("Tidal planet: test layout, seed [layout["seed"]]")
	var/ox = primary_fp.low_x - 1
	var/oy = primary_fp.low_y - 1
	var/list/legend = list()
	for(var/path in layout["legend"])
		var/turf_path = text2path(path)
		if(!ispath(turf_path, /turf))
			log_mapping("Tidal planet: unknown turf [path]")
			turf_path = /turf/open/misc/asteroid/sand/beach
		legend += turf_path

	var/cave_z = levels[2].z_value
	var/area/overmap_encounter/planetoid/tidal_sea/sea_area = new(null, GET_Z_PLANE_OFFSET(cave_z))
	sea_area.zone_band = zone_band
	var/list/datum/ground_painting/paintings = list()
	for(var/depth in 1 to 2)
		var/datum/ground_painting/painting = new(primary_fp, levels[depth].z_value, ox, oy, size)
		for(var/i in 1 to size * size)
			painting.wet[i] = text2num(copytext(layout["bank_water"][depth], i, i + 1))
			painting.fresh[i] = text2num(copytext(layout["bank_own"][depth], i, i + 1))
		paintings += painting
	// Bottom up, so things dropped through a hole have something to land on.
	for(var/depth in list(3, 2, 1))
		var/z = levels[depth].z_value
		var/list/cells = layout["levels"][depth]
		for(var/ly in 1 to size)
			for(var/lx in 1 to size)
				if(throttled && !(lx % 16))
					SSovermap.worldgen_yield(TRUE, min_iterations = 1)
				var/turf/placed = place(locate(ox + lx, oy + ly, z), legend[cells[(ly - 1) * size + lx]])
				if(depth <= 2)
					paintings[depth].native[(ly - 1) * size + lx] = placed.type
				if(istype(placed, /turf/open/openspace/tidal_water))
					placed.change_area(get_area(placed), sea_area)
		if(depth == 2)
			seal_caves(primary_fp, size, cave_z, throttled)
	sea_area.reg_in_areas_in_z()

	var/count = 0
	var/list/ground = list()
	for(var/list/entry as anything in layout["objects"])
		if(throttled && !(++count % 16))
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		var/turf/spot = locate(ox + entry[2], oy + entry[3], levels[entry[1]].z_value)
		var/datum/ground_painting/painting = entry[1] <= 2 ? paintings[entry[1]] : paintings[1]
		if(entry[4] == "g")
			var/look = painting.look(entry[5], entry[6], entry[7], entry[8], entry[9], spot, entry[11], entry[12])
			LAZYADDASSOCLIST(ground, spot, look)
			if(entry[1] > 2)
				continue
			var/place = painting.place_of(spot)
			if(!(entry[5] in list("base", "ground", "fresh")))
				LAZYADD(painting.fixed[place], look)
			// The open sea is see-through, so its own sprite would show under the coast's.
			if(entry[5] == "coast" && istype(spot, /turf/open/water/beach/deep/tidal_open_sea))
				spot.icon = layout_icon("sea")
				spot.icon_state = "none"
				spot.alpha = 255
				painting.sea_state[place] = "none"
		else
			var/obj/built = build_entry(entry, spot, zone_band)
			if(entry[1] <= 2 && entry[4] == "s")
				painting.sea_state[painting.place_of(spot)] = entry[6]
			else if(entry[1] == 1 && findtext(entry[5], "fall_") == 1)
				var/list/across = get_icon_dimensions(built.icon)
				painting.add_scenery(built, spot, round(across["width"] / ICON_SIZE_X), round(across["height"] / ICON_SIZE_Y))
			else if(entry[1] == 1 && entry[4] == "o" && isopenspaceturf(spot))
				painting.add_scenery(built, spot)
	for(var/turf/spot as anything in ground)
		spot.add_overlay(ground[spot])
		for(var/datum/ground_painting/painting as anything in paintings)
			if(spot.z == painting.z)
				painting.worn[painting.place_of(spot)] = ground[spot]
		if(throttled && !(++count % 16))
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
	for(var/datum/ground_painting/painting as anything in paintings)
		painting.watch()
	return TRUE

/// Keeps the sea out where a cave opens onto it.
/datum/worldgen_v2/tidal/proc/seal_caves(datum/map_footprint/primary_fp, size, z, throttled)
	for(var/turf/open/openspace/tidal_water/water in block(primary_fp.low_x, primary_fp.low_y, z, primary_fp.low_x + size - 1, primary_fp.low_y + size - 1, z))
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
		for(var/dir in GLOB.cardinals)
			var/turf/beside = get_step(water, dir)
			if(isopenturf(beside) && !istype(beside, /turf/open/openspace/tidal_water))
				new /obj/effect/abstract/tidal_seal(water)
				break

/datum/worldgen_v2/tidal/proc/layout_icon(name)
	var/static/list/icons = list(
		"arch2" = 'voidcrew/icons/beach_planet/arch2.dmi',
		"base" = 'voidcrew/icons/beach_planet/base.dmi',
		"cavemouth" = 'voidcrew/icons/beach_planet/cavemouth.dmi',
		"cliffs" = 'voidcrew/icons/beach_planet/cliffs.dmi',
		"cluster" = 'voidcrew/icons/beach_planet/cluster.dmi',
		"coast" = 'voidcrew/icons/beach_planet/coast.dmi',
		"columns" = 'voidcrew/icons/beach_planet/columns.dmi',
		"columns_low" = 'voidcrew/icons/beach_planet/columns_low.dmi',
		"depth" = 'voidcrew/icons/beach_planet/depth.dmi',
		"dunes" = 'voidcrew/icons/beach_planet/dunes.dmi',
		"edges" = 'voidcrew/icons/beach_planet/edges.dmi',
		"fall_cliff2" = 'voidcrew/icons/beach_planet/fall_cliff2.dmi',
		"fall_cliff3" = 'voidcrew/icons/beach_planet/fall_cliff3.dmi',
		"fresh" = 'voidcrew/icons/beach_planet/fresh.dmi',
		"ground" = 'voidcrew/icons/beach_planet/ground.dmi',
		"palms" = 'voidcrew/icons/beach_planet/palms.dmi',
		"pools" = 'voidcrew/icons/beach_planet/pools.dmi',
		"slabs" = 'voidcrew/icons/beach_planet/slabs.dmi',
		"fall_gorge" = 'voidcrew/icons/beach_planet/fall_gorge.dmi',
		"hexground" = 'voidcrew/icons/beach_planet/hexground.dmi',
		"lightshaft" = 'voidcrew/icons/beach_planet/lightshaft.dmi',
		"rims" = 'voidcrew/icons/beach_planet/rims.dmi',
		"rockground" = 'voidcrew/icons/beach_planet/rockground.dmi',
		"rocks" = 'voidcrew/icons/beach_planet/rocks.dmi',
		"sea" = 'voidcrew/icons/beach_planet/sea.dmi',
		"seastack" = 'voidcrew/icons/beach_planet/seastack.dmi',
		"seastack_small" = 'voidcrew/icons/beach_planet/seastack_small.dmi',
		"slab" = 'voidcrew/icons/beach_planet/slab.dmi',
		"spire" = 'voidcrew/icons/beach_planet/spire.dmi',
		"splash" = 'voidcrew/icons/beach_planet/splash.dmi',
		"stack" = 'voidcrew/icons/beach_planet/stack.dmi',
		"travertine" = 'voidcrew/icons/beach_planet/travertine.dmi',
		"trees" = 'voidcrew/icons/beach_planet/trees.dmi',
		"twin" = 'voidcrew/icons/beach_planet/twin.dmi',
		"walls" = 'voidcrew/icons/beach_planet/walls.dmi',
		"waves" = 'voidcrew/icons/beach_planet/waves.dmi',
	)
	return icons[name]

/datum/worldgen_v2/tidal/proc/build_entry(list/entry, turf/spot, zone_band)
	var/obj/built
	switch(entry[4])
		if("t")
			var/path = text2path(entry[5])
			if(path)
				new path(spot)
			return
		if("in")
			new /obj/structure/tidal_cave_mouth(spot)
			return
		if("out")
			new /obj/effect/tidal_cave_exit(spot)
			return
		if("d")
			var/path = text2path(entry[5])
			new path(spot)
			return
		if("s")
			spot.icon = layout_icon("sea")
			spot.icon_state = entry[6]
			spot.color = null
			spot.alpha = 255
			return
		if("c")
			built = new /obj/structure/tidal_cliff(spot)
		if("r")
			var/obj/structure/flora/rock/tidal_boulder/boulder = new(spot)
			boulder.ore_zone = zone_band
			built = boulder
		if("f")
			built = entry[5] == "palms" ? new /obj/structure/flora/tree/palm/tidal(spot) : new /obj/structure/flora/tree/jungle/small/tidal(spot)
		if("p")
			built = new /obj/structure/flora/rock/pile/tidal_rubble(spot)
		else
			built = new /obj/effect/overlay/tidal_scenery(spot)
	built.icon = layout_icon(entry[5])
	built.icon_state = entry[6]
	built.pixel_x = entry[7]
	built.pixel_y = entry[8]
	built.layer = entry[9]
	if(entry[10])
		SET_PLANE_EXPLICIT(built, FLOOR_PLANE, spot)
	built.color = entry[11]
	built.alpha = entry[12]
	return built

#endif
