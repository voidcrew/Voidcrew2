#ifdef RUSTDREAM_BENCH

// rdbreak "sun midday|golden|sunset|dusk|night|cycle" on a charted beach.
// One session planet, one ship. Rebuild the rim index only after the ship moves.
GLOBAL_LIST_EMPTY(beach_test_exits)

#define BEACH_FLAT_PLANE 32
#define BEACH_LOW_PLANE 38
#define BEACH_HIGH_PLANE 39
#define BEACH_EAST_PLANE 33
#define BEACH_WEST_PLANE 34
#define BEACH_PATH_PLANE 6
#define BEACH_SHADE_PLANE 7
#define BEACH_WATER_PLANE 8
#define BEACH_SUN_PLANE 9
#define BEACH_LAYER (abs(LOWEST_EVER_PLANE * 30))

/obj/structure/flora/rock/tidal_boulder/sea_stack

// Isolate the alpha channels before any drop shadows are applied. Flat
// scenery and unprojected trees only need to mask the moving-object cast.
/atom/movable/screen/plane_master/beach_height
	name = "Beach ground cover"
	documentation = "Exclude ground cover and trees from the standing silhouette."
	plane = BEACH_FLAT_PLANE
	render_target = "*beach_flat"
	render_relay_planes = list()
	offsetting_flags = BLOCKS_PLANE_OFFSETTING
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	appearance_flags = PLANE_MASTER | NO_CLIENT_COLOR
	multiz_scaled = FALSE

/atom/movable/screen/plane_master/beach_height/low
	name = "Beach rocks"
	documentation = "Boulders and bushes."
	plane = BEACH_LOW_PLANE
	render_target = "*beach_low"

/atom/movable/screen/plane_master/beach_height/high
	name = "Beach cliffs"
	documentation = "Cliffs and rock spires."
	plane = BEACH_HIGH_PLANE
	render_target = "*beach_high"

/atom/movable/screen/plane_master/beach_height/east
	name = "East sun"
	documentation = "Tree shadows falling west."
	plane = BEACH_EAST_PLANE
	render_target = "*beach_east"

/atom/movable/screen/plane_master/beach_height/west
	name = "West sun"
	documentation = "Tree shadows falling east."
	plane = BEACH_WEST_PLANE
	render_target = "*beach_west"

/// The solid cliff objects are blank. Follow the visible wall pieces on the floor.
/proc/beach_mark_cliff(mutable_appearance/face)
	var/mutable_appearance/mark = mutable_appearance(face.icon, face.icon_state, plane = BEACH_HIGH_PLANE, offset_const = 0, appearance_flags = KEEP_APART)
	mark.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	face.overlays += mark

/// Attach shared appearances once during placement. Harvesting removes them with the object.
/proc/beach_mark_height(obj/scenery, list/entry)
	var/target
	switch(entry[2])
		if("f", "p")
			target = BEACH_FLAT_PLANE
		if("r")
			target = (entry[3] in list("spire", "twin", "stack", "seastack", "seastack_small")) ? BEACH_HIGH_PLANE : BEACH_LOW_PLANE
		if("t")
			target = findtext(entry[3], "grass") ? BEACH_FLAT_PLANE : BEACH_LOW_PLANE
		else
			return
	var/static/list/cache = list()
	var/id = "[target]-[entry[3]]-[scenery.icon_state]"
	var/list/marks = cache[id]
	if(!marks)
		var/mutable_appearance/height = mutable_appearance(scenery.icon, scenery.icon_state, plane = target, offset_const = 0, appearance_flags = KEEP_APART | RESET_COLOR)
		height.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
		marks = list(height)
		if(entry[2] == "f")
			// Both sheets have their trunk five pixels above the bottom. Project
			// each row about that point, so even a leaning palm stays rooted.
			var/list/dimensions = get_icon_dimensions(scenery.icon)
			var/pivot = dimensions["height"] / 2 - 5
			for(var/side in list(-1, 1))
				var/mutable_appearance/leaf = new(height)
				SET_PLANE_W_SCALAR(leaf, side > 0 ? BEACH_EAST_PLANE : BEACH_WEST_PLANE, 0)
				var/slope = -side * 1.05
				leaf.transform = matrix(1, slope, slope * pivot, 0, -0.65, -1.65 * pivot)
				marks += leaf
		cache[id] = marks
	scenery.add_overlay(marks)

/atom/movable/screen/plane_master/beach_sun
	name = "Beach sunlight"
	documentation = "The exposed part of the test beach."
	plane = BEACH_SUN_PLANE
	render_target = "*beach_sun"
	render_relay_planes = list()
	offsetting_flags = BLOCKS_PLANE_OFFSETTING
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	appearance_flags = PLANE_MASTER | NO_CLIENT_COLOR
	multiz_scaled = FALSE
	var/atom/movable/render_plane_relay/shade
	var/atom/movable/render_plane_relay/cast
	var/atom/movable/render_plane_relay/low
	var/atom/movable/render_plane_relay/high
	var/atom/movable/render_plane_relay/trees
	var/atom/movable/render_plane_relay/glow
	var/atom/movable/render_plane_relay/path
	var/atom/movable/render_plane_relay/glints
	var/atom/movable/render_plane_relay/spill
	var/atom/movable/render_plane_relay/rim
	var/last_angle = -1

/atom/movable/screen/plane_master/beach_water
	name = "Beach water"
	documentation = "Cool pixels of the floor under the beach."
	plane = BEACH_WATER_PLANE
	render_target = "*beach_water"
	render_relay_planes = list()
	offsetting_flags = BLOCKS_PLANE_OFFSETTING
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	appearance_flags = PLANE_MASTER | NO_CLIENT_COLOR
	multiz_scaled = FALSE

/atom/movable/screen/plane_master/beach_shade
	name = "Beach shadows"
	documentation = "The combined silhouettes of standing objects."
	plane = BEACH_SHADE_PLANE
	render_target = "*beach_shade"
	render_relay_planes = list()
	offsetting_flags = BLOCKS_PLANE_OFFSETTING
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	appearance_flags = PLANE_MASTER | NO_CLIENT_COLOR
	multiz_scaled = FALSE

/atom/movable/screen/plane_master/beach_path
	name = "Beach reflection"
	documentation = "Glitter before clipping to the water."
	plane = BEACH_PATH_PLANE
	render_target = "*beach_path"
	render_relay_planes = list()
	offsetting_flags = BLOCKS_PLANE_OFFSETTING
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	appearance_flags = PLANE_MASTER | NO_CLIENT_COLOR
	multiz_scaled = FALSE

// Keep the extra screen objects in the HUD's normal show, hide and deletion path.
/atom/movable/screen/plane_master/beach_sun/proc/sample(source_plane, destination, sort_order, blending = BLEND_OVERLAY)
	var/atom/movable/render_plane_relay/result = new
	result.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	result.appearance_flags = NO_CLIENT_COLOR | KEEP_TOGETHER
	result.plane = destination
	result.screen_loc = "1,1"
	result.layer = BEACH_LAYER + sort_order
	result.blend_mode = blending
	if(source_plane)
		var/atom/movable/screen/plane_master/source = home.our_hud.get_plane_master(source_plane)
		result.render_source = source.render_target
	relays += result
	return result

/atom/movable/screen/plane_master/beach_sun/show_to(mob/mymob)
	if(!shade && !home.map && home.our_hud && SSrustdream_bench?.session_course)
		prepare_beach()
		apply_sun()
	return ..()

/atom/movable/screen/plane_master/beach_sun/proc/prepare_beach()
	// Sea has more blue than red. Sample the floor before it gets lit or covered.
	var/atom/movable/render_plane_relay/water = sample(FLOOR_PLANE, BEACH_WATER_PLANE, 0)
	water.color = list(
		0,0,0,-7, 0,0,0,0, 0,0,0,7, 0,0,0,0, 0,0,0,-0.12,
	)
	var/sea = OFFSET_RENDER_TARGET("*beach_water", 0)
	cast = sample(RENDER_PLANE_GAME_WORLD, BEACH_SHADE_PLANE, 0)
	cast.color = COLOR_BLACK
	low = sample(BEACH_LOW_PLANE, BEACH_SHADE_PLANE, 1)
	high = sample(BEACH_HIGH_PLANE, BEACH_SHADE_PLANE, 2)
	trees = sample(BEACH_EAST_PLANE, BEACH_SHADE_PLANE, 3)
	low.color = COLOR_BLACK
	high.color = COLOR_BLACK
	trees.color = COLOR_BLACK
	shade = sample(BEACH_SHADE_PLANE, RENDER_PLANE_UNLIT_GAME, FLOOR_PLANE + 0.5)
	shade.add_filter("edge", 0, color_matrix_filter(list(0,0,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,2, 0,0,0,-0.5)))
	shade.add_filter("faces", 1, alpha_mask_filter(render_source = high.render_source, flags = MASK_INVERSE))
	shade.add_filter("land", 2, alpha_mask_filter(render_source = sea, flags = MASK_INVERSE))
	shade.add_filter("outside", 3, alpha_mask_filter(render_source = render_target))

	glints = sample(null, BEACH_PATH_PLANE, 0)
	glints.icon = 'voidcrew/icons/beach_planet/sunpath.dmi'
	glints.icon_state = "glints"
	path = sample(BEACH_PATH_PLANE, RENDER_PLANE_GAME, RENDER_PLANE_LIGHTING + 0.4, BLEND_ADD)
	path.add_filter("sea", 1, alpha_mask_filter(render_source = sea))
	path.add_filter("outside", 2, alpha_mask_filter(render_source = render_target))
	// Only the visible sprite blocks a glint, never the projection onto land.
	path.add_filter("occlusion", 3, alpha_mask_filter(render_source = cast.render_source, flags = MASK_INVERSE))

	// Add direct sun to the sky light before local light attenuation. Warm, bright
	// surfaces catch red. The negative bias keeps most of the canopy in shade.
	glow = sample(RENDER_PLANE_UNLIT_GAME, RENDER_PLANE_TURF_LIGHTING, LIGHTING_PLANE + 0.5, BLEND_ADD)
	glow.color = list(
		1.70, 0, -1.90, 0,
		-0.50, 0.10, 0, 0,
		0, 0.42, 1.60, 0,
		0, 0, 0, 1,
		-0.43, -0.164, 0.13, 0,
	)
	glow.add_filter("outside", 1, alpha_mask_filter(render_source = render_target))
	// Catch the sunward outline of a stack or crown. Only existing pixels
	// of the object can brighten. This keeps a halo out of the background.
	rim = sample(RENDER_PLANE_GAME_WORLD, RENDER_PLANE_GAME, RENDER_PLANE_LIGHTING + 0.3, BLEND_ADD)
	rim.color = list(0.8,0.27,0.045,0, 0,0,0,0, 0,0,0,0, 0,0,0,1, 0,0,0,0)
	rim.add_filter("outside", 1, alpha_mask_filter(render_source = render_target))
	spill = sample(O_LIGHTING_VISUAL_PLANE, RENDER_PLANE_GAME, RENDER_PLANE_LIGHTING + 0.5, BLEND_ADD)
	spill.color = list(0.45,0.08,0.025,0, 0,0,0,0, 0,0,0,0, 0,0,0,1, 0,0,0,0)
	spill.add_filter("outside", 1, alpha_mask_filter(render_source = render_target))

/atom/movable/screen/plane_master/beach_sun/proc/apply_sun()
	if(!shade)
		return
	var/datum/controller/subsystem/rustdream_bench/bench = SSrustdream_bench
	var/angle = bench.beach_angle
	if(angle != last_angle)
		last_angle = angle
		var/side = bench.beach_side
		// The 11 by 15 sheet fits inside the view. Its core is 112 pixels
		// from the seaward edge, with more space on the inland side.
		glints.screen_loc = side > 0 ? "CENTER-1,CENTER-7" : "CENTER-9,CENTER-7"
		glints.transform = matrix().Scale(side, 1)
		rim.remove_filter("lit")
		rim.add_filter("lit", 2, alpha_mask_filter(x = -2 * side, y = -2, render_source = rim.render_source, flags = MASK_INVERSE))
		low.alpha = high.alpha = trees.alpha = angle ? 255 : 0
		if(angle)
			trees.render_source = OFFSET_RENDER_TARGET((side > 0 ? "*beach_east" : "*beach_west"), 0)
			var/dx = -side * angle
			// Each hard offset doubles the number of samples. Combine them
			// before applying opacity so overlapping shadows stay one tone.
			low.filters = list(
				filter(type = "drop_shadow", x = dx / 2, y = -2, size = 0.5, color = COLOR_BLACK),
				filter(type = "drop_shadow", x = dx, y = -4, size = 0.5, color = COLOR_BLACK),
			)
			cast.filters = list(
				filter(type = "alpha", render_source = low.render_source, flags = MASK_INVERSE),
				filter(type = "alpha", render_source = high.render_source, flags = MASK_INVERSE),
				filter(type = "alpha", render_source = OFFSET_RENDER_TARGET("*beach_flat", 0), flags = MASK_INVERSE),
				// A partly transparent pixel masked by itself leaves a*(1-a),
				// at most 1/4. Cut that fringe before repeating the live silhouette.
				filter(type = "color", color = list(0,0,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,2, 0,0,0,-0.5)),
				filter(type = "drop_shadow", x = dx, y = -5, size = 0.5, color = COLOR_BLACK),
				filter(type = "drop_shadow", x = dx * 2, y = -10, size = 0.5, color = COLOR_BLACK),
			)
			high.filters = list(
				filter(type = "drop_shadow", x = dx, y = -4, size = 0.5, color = COLOR_BLACK),
				filter(type = "drop_shadow", x = dx * 2, y = -8, size = 0.5, color = COLOR_BLACK),
				filter(type = "drop_shadow", x = dx * 4, y = -16, size = 0.5, color = COLOR_BLACK),
			)
		else
			cast.filters = filter(type = "drop_shadow", x = 0, y = -3, size = 1, color = COLOR_BLACK)
	shade.alpha = bench.beach_shadow
	rim.alpha = min(255, bench.beach_strength * 1.5)
	glow.alpha = bench.beach_strength
	path.alpha = bench.beach_reflection
	spill.alpha = bench.beach_lamp


/datum/controller/subsystem/rustdream_bench
	var/list/beach_sky = list("midday" = "#FFF9EE", "golden" = "#C8B5AF", "sunset" = "#727C84", "dusk" = "#7A8BC2", "night" = "#608BCD")
	// Direct sunlight, ground shadow, reflected light and warm lamp spill.
	var/list/beach_levels = list(
		"midday" = list(0, 55, 0, 0),
		"golden" = list(96, 94, 213, 120),
		"sunset" = list(255, 112, 240, 150),
		"dusk" = list(0, 0, 0, 220),
		"night" = list(0, 0, 0, 255),
	)
	var/beach_angle = 0
	var/beach_side = 1
	var/beach_strength = 0
	var/beach_shadow = 55
	var/beach_reflection = 0
	var/beach_lamp = 0
	var/beach_fading = FALSE

/area/overmap_encounter/planetoid/tidal_isles
	var/mutable_appearance/test_sun_mask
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
/area/overmap_encounter/planetoid/tidal_isles/proc/test_sunlight(tint, start_key, end_key, frame = 0)
	var/refresh_rim = !(frame % 2)
	if(base_lighting_color == tint && test_sun_mask)
		return
	var/mutable_appearance/old = lighting_effects[1]
	var/mutable_appearance/replacement = new(old)
	replacement.color = tint
	cut_overlay(old)
	add_overlay(replacement)
	lighting_effects[1] = replacement
	base_lighting_color = tint
	if(!test_sun_mask)
		test_sun_mask = new(replacement)
		test_sun_mask.color = COLOR_WHITE
		test_sun_mask.blend_mode = BLEND_OVERLAY
		SET_PLANE_W_SCALAR(test_sun_mask, BEACH_SUN_PLANE, 0)
		add_overlay(test_sun_mask)
	SSrustdream_bench.beach_effects(start_key, end_key, frame)
	refresh_projected_wash()
	// Publish the existing sources together, just as during terrain installation.
	var/list/sources = SSlighting.rd_native ? list() : null
	if(refresh_rim)
		// These are already active sources. Range, power and direction stay fixed.
		for(var/turf/edge in test_rim)
			if(edge.loc == src && edge.light_on && edge.light_range == AMBIENT_BLEED_RANGE)
				edge.set_light(l_color = tint, rd_source_rows = sources)
	// Follow just the daylight at paired mouths. The grotto, sea and reef keep their own light.
	for(var/obj/effect/tidal_cave_exit/mouth in GLOB.beach_test_exits)
		var/turf/below = get_turf(mouth)
		var/turf/above = GET_TURF_ABOVE(below)
		if(above?.loc == src)
			mouth.set_light(l_color = tint == initial(base_lighting_color) ? initial(mouth.light_color) : tint, rd_source_rows = sources)
	if(length(sources))
		rd_publish_terrain_sources(sources)

/datum/controller/subsystem/rustdream_bench/proc/beach_effects(start_key, end_key, frame)
	var/list/start = beach_levels[start_key]
	var/list/finish = beach_levels[end_key || start_key]
	var/list/levels = list()
	for(var/i in 1 to 4)
		levels += round((start[i] * (8 - frame) + finish[i] * frame) / 8, 1)
	beach_strength = levels[1]
	beach_shadow = levels[2]
	beach_reflection = levels[3]
	beach_lamp = levels[4]
	var/pose = frame >= 4 ? end_key : start_key
	beach_angle = pose == "sunset" ? 6 : (pose == "golden" ? 4 : 0)
	for(var/client/viewer in GLOB.clients)
		var/atom/movable/screen/plane_master/beach_sun/sun = viewer.mob?.hud_used?.get_plane_master(BEACH_SUN_PLANE)
		sun?.apply_sun()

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
	if(key == "west" || key == "east")
		beach_side = key == "west" ? -1 : 1
		for(var/client/viewer in GLOB.clients)
			var/atom/movable/screen/plane_master/beach_sun/sun = viewer.mob?.hud_used?.get_plane_master(BEACH_SUN_PLANE)
			if(sun)
				sun.last_angle = -1
				sun.apply_sun()
		return
	if(beach_sky[key])
		surface.test_sunlight(beach_sky[key], key)
		return
	if(key != "cycle")
		return
	beach_fading = TRUE
	surface.test_sunlight(beach_sky["midday"], "midday")
	for(var/i in 1 to length(beach_sky))
		var/from_key = beach_sky[i]
		var/to_key = beach_sky[i % length(beach_sky) + 1]
		var/start = beach_sky[from_key]
		var/finish = beach_sky[to_key]
		for(var/frame in 1 to 8)
			sleep(1.5)
			if(QDELETED(surface) || session_site?.footprint != site)
				beach_fading = FALSE
				return
			// The rim gets four samples per leg, including every endpoint.
			surface.test_sunlight(frame == 8 ? finish : BlendRGB(start, finish, frame / 8), from_key, to_key, frame)
	beach_fading = FALSE

#undef BEACH_FLAT_PLANE
#undef BEACH_LOW_PLANE
#undef BEACH_HIGH_PLANE
#undef BEACH_EAST_PLANE
#undef BEACH_WEST_PLANE
#undef BEACH_SUN_PLANE
#undef BEACH_LAYER
#undef BEACH_WATER_PLANE
#undef BEACH_SHADE_PLANE
#undef BEACH_PATH_PLANE

#endif
