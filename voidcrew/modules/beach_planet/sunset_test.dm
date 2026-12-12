#ifdef RUSTDREAM_BENCH

// rdbreak "sun midday|golden|sunset|dusk|night|cycle" on a charted beach.
// One session planet, one ship. Rebuild the rim index only after the ship moves.
GLOBAL_LIST_EMPTY(beach_test_exits)

/datum/controller/subsystem/rustdream_bench
	var/list/beach_sky = list("midday" = "#FFF9EE", "golden" = "#FFD59F", "sunset" = "#FF927E", "dusk" = "#A981AC", "night" = "#608BCD")
	var/beach_fading = FALSE

/area/overmap_encounter/planetoid/tidal_isles
	var/list/test_rim
	var/test_berth

/area/overmap_encounter/planetoid/tidal_isles/proc/index_beach_rim(obj/docking_port/mobile/port, surface_z)
	var/berth = "[port.x],[port.y],[port.z],[port.dir]"
	if(test_berth == berth)
		return
	test_berth = berth
	test_rim = list()
	if(port.z != surface_z)
		return
	for(var/turf/deck in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(!port.shuttle_areas[deck.loc])
			continue
		for(var/turf/edge as anything in RANGE_TURFS(1, deck))
			if(edge.loc == src && edge.light_on && edge.light_range == AMBIENT_BLEED_RANGE)
				test_rim[edge] = TRUE

/// Only the top plane changes RGB. Keep full alpha, luminosity and receiver policy intact.
/// set_base_lighting() would reconcile every turf, including all the open ocean.
/area/overmap_encounter/planetoid/tidal_isles/proc/test_sunlight(tint)
	if(base_lighting_color == tint)
		return
	var/mutable_appearance/old = lighting_effects[1]
	var/mutable_appearance/replacement = new(old)
	replacement.color = tint
	cut_overlay(old)
	add_overlay(replacement)
	lighting_effects[1] = replacement
	base_lighting_color = tint
	refresh_projected_wash()
	// Publish the existing sources together, just as during terrain installation.
	var/list/sources = SSlighting.rd_native ? list() : null
	for(var/turf/edge in test_rim)
		if(edge.loc == src && edge.light_on && edge.light_range == AMBIENT_BLEED_RANGE)
			edge.enable_ambient_bleed(src, sources)
	// Follow just the daylight at paired mouths. The grotto, sea and reef keep their own light.
	for(var/obj/effect/tidal_cave_exit/mouth in GLOB.beach_test_exits)
		var/turf/below = get_turf(mouth)
		var/turf/above = GET_TURF_ABOVE(below)
		if(above?.loc == src)
			mouth.set_light(l_color = tint == initial(base_lighting_color) ? initial(mouth.light_color) : tint, rd_source_rows = sources)
	if(length(sources))
		rd_publish_terrain_sources(sources)

/datum/controller/subsystem/rustdream_bench/proc/beach_sun(key)
	if(!session_course || !session_site?.loaded || !session_site.footprint || !session_ship?.shuttle || beach_fading)
		return
	var/datum/map_footprint/site = session_site.footprint
	var/turf/corner = locate(site.low_x, site.low_y, site.z_value)
	var/area/overmap_encounter/planetoid/tidal_isles/surface = corner.loc
	if(!istype(surface) || GET_Z_PLANE_OFFSET(corner.z) || !length(surface.lighting_effects))
		return
	if(surface.base_lighting_alpha != 255 || surface.static_lighting || !surface.ambient_lighting)
		return
	surface.index_beach_rim(session_ship.shuttle, corner.z)
	if(beach_sky[key])
		surface.test_sunlight(beach_sky[key])
		return
	if(key != "cycle")
		return
	beach_fading = TRUE
	surface.test_sunlight(beach_sky["midday"])
	for(var/i in 1 to length(beach_sky))
		var/start = beach_sky[beach_sky[i]]
		var/finish = beach_sky[beach_sky[i % length(beach_sky) + 1]]
		for(var/frame in 1 to 8)
			sleep(1.5)
			if(QDELETED(surface) || session_site?.footprint != site)
				beach_fading = FALSE
				return
			surface.test_sunlight(frame == 8 ? finish : BlendRGB(start, finish, frame / 8))
	beach_fading = FALSE

#endif
