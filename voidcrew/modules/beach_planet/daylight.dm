#define BEACH_FOOT_PLANE 43
#define BEACH_EDGE_PLANE 44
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

// The area light ends at the first opaque wall. Keep the projected slices
// and their details together just above lighting, below weather and camera masks.
/atom/movable/screen/plane_master/beach_height/ridge
	name = "Mountain faces"
	documentation = "Rock projected from the visible rim, tinted by the local sky."
	plane = BEACH_RIDGE_PLANE
	render_target = "*beach_ridge"

/atom/movable/screen/plane_master/beach_height/ridge/Initialize(mapload, datum/hud/hud_owner, datum/plane_master_group/home, offset = 0)
	. = ..()
	if(. != INITIALIZE_HINT_QDEL)
		add_relay_to(RENDER_PLANE_GAME, relay_layer = BEACH_LAYER + ABOVE_LIGHTING_PLANE - 0.1)

/atom/movable/screen/plane_master/beach_height/ridge_base
	name = "Mountain base"
	documentation = "Slabs under the near lip of a cliff seen at a grazing angle."
	plane = BEACH_RIDGE_BASE_PLANE
	render_target = "*beach_ridge_base"

// Neither mask draws into the world. The first limits the second to the
// neighbourhood of actual mountain art, including the far end of a pass.
/atom/movable/screen/plane_master/beach_height/foot
	name = "Mountain foot"
	documentation = "Limit ground clipping to the vicinity of a visible mountain."
	plane = BEACH_FOOT_PLANE
	render_target = "*beach_foot"

/atom/movable/screen/plane_master/beach_height/edge
	name = "Mountain ground edge"
	documentation = "Trim the exposed ends of the floor at the sight boundary."
	plane = BEACH_EDGE_PLANE
	render_target = "*beach_edge"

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

/// Follow the painted wall or the original mountain slice. Never cast a second
/// shadow from the scenery projected into hidden rock.
/proc/beach_mark_cliff(mutable_appearance/face)
	var/mutable_appearance/mark = mutable_appearance(face.icon, face.icon_state, plane = BEACH_HIGH_PLANE, offset_const = 0, appearance_flags = KEEP_APART)
	mark.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	face.overlays += mark

/// Attach shared appearances once during placement. Harvesting removes them with the object.
/proc/beach_mark_height(obj/scenery, list/entry)
	var/target
	var/tree = istype(scenery, /obj/structure/flora/tree)
	switch(entry[2])
		if("f", "p")
			target = BEACH_FLAT_PLANE
		if("r")
			target = (entry[3] in list("spire", "twin", "stack", "seastack", "seastack_small")) ? BEACH_HIGH_PLANE : BEACH_LOW_PLANE
		if("o")
			// Ground paintings and projected weather don't enter the moving silhouette.
			if(entry[8] && entry[3] != "walls")
				return
			if(tree)
				target = BEACH_FLAT_PLANE
			else
				switch(entry[3])
					if("arch2", "cavemouth", "walls", "saltpan_tufa", "saltpan_tufa_tops", "hero_obsidian")
						target = BEACH_HIGH_PLANE
					if("cloudforest_log", "cloudforest_rock", "cloudforest_rock_small", "blacksand_rocks", "coral", "saltpan_nodes", "hero_pumice")
						target = BEACH_LOW_PLANE
					else
						target = istype(scenery, /obj/structure/flora) ? BEACH_LOW_PLANE : BEACH_FLAT_PLANE
		if("t")
			target = findtext(entry[3], "grass") ? BEACH_FLAT_PLANE : BEACH_LOW_PLANE
		else
			return
	var/static/list/cache = list()
	var/id = "[target]-[tree]-[entry[3]]-[scenery.icon_state]"
	var/list/marks = cache[id]
	if(!marks)
		var/mutable_appearance/height = mutable_appearance(scenery.icon, scenery.icon_state, plane = target, offset_const = 0, appearance_flags = KEEP_APART | RESET_COLOR)
		height.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
		marks = list(height)
		if(tree)
			// Project about the foot of the trunk, including the regional canopies.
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
	documentation = "The exposed part of the beach."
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
	var/last_side
	var/last_revision
	var/area/overmap_encounter/planetoid/tidal_isles/current_sky
	var/show_shadows
	var/list/sunlight_only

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
	. = ..()
	if(. && !home.map && mymob?.client)
		sync_sky(mymob.client, TRUE)

/// The eye can be on a ship deck inside the footprint, or looking through a remote camera.
/atom/movable/screen/plane_master/beach_sun/proc/sync_sky(client/viewer, redisplay = FALSE)
	if(home.map || !(src in viewer.screen))
		return
	var/area/overmap_encounter/planetoid/tidal_isles/sky = SSbeach_sky?.surface_at(get_turf(viewer.eye))
	var/effects = viewer.beach_shadows
	if(redisplay || sky != current_sky || effects != show_shadows)
		if(shade)
			viewer.screen -= relays
		current_sky = sky
		show_shadows = effects
		last_revision = null
		if(sky)
			if(!shade)
				prepare_beach()
				sunlight_only = list(glow, spill)
				prepare_ground_edge()
			viewer.screen |= (effects ? relays : sunlight_only)
		else if(shade)
			var/atom/movable/screen/plane_master/ridge = home.our_hud.get_plane_master(BEACH_RIDGE_PLANE)
			ridge.color = null
	if(sky && last_revision != sky.sun_revision)
		apply_sun(sky)

/atom/movable/screen/plane_master/beach_sun/Destroy()
	current_sky = null
	sunlight_only = null
	return ..()

/// Only subtract from the visible floor. Round off the corners of the area
/// mask, vary the outline a few pixels and threshold it back to a hard edge.
/// Leave sprites, the ridge itself, and the actual sight mask alone.
/atom/movable/screen/plane_master/beach_sun/proc/prepare_ground_edge()
	// When the rock itself is visible, its own floor painting already
	// has the right light and shadows. Only carry the missing quarters.
	var/atom/movable/render_plane_relay/base = sample(BEACH_RIDGE_BASE_PLANE, BEACH_RIDGE_PLANE, 0)
	base.layer = LOW_FLOOR_LAYER
	base.filters = list(alpha_mask_filter(render_source = render_target, flags = MASK_INVERSE))
	var/atom/movable/render_plane_relay/foot = sample(BEACH_RIDGE_PLANE, BEACH_FOOT_PLANE, 0)
	foot.filters = list(
		gauss_blur_filter(112),
		color_matrix_filter(list(0,0,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,128, 0,0,0,-0.5)),
	)
	var/atom/movable/render_plane_relay/edge = sample(BEACH_SUN_PLANE, BEACH_EDGE_PLANE, 0)
	edge.filters = list(
		// Where the cliff meets visible ground, the far rim can be out of
		// sight. Count its painted pixels too or we cut a slit at the join.
		layering_filter(render_source = foot.render_source),
		// Start with the missing area so the viewport border itself does
		// not get mistaken for occlusion.
		color_matrix_filter(list(0,0,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,-1, 0,0,0,1)),
		gauss_blur_filter(11),
		wave_filter(37, 13, 2, 0, WAVE_SIDEWAYS),
		wave_filter(-7, 19, 1.5, 0, WAVE_SIDEWAYS),
		color_matrix_filter(list(0,0,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,32, 0,0,0,-10)),
		alpha_mask_filter(render_source = render_target),
		alpha_mask_filter(render_source = OFFSET_RENDER_TARGET("*beach_foot", 0)),
	)
	sunlight_only += list(base, foot, edge)
	var/atom/movable/screen/plane_master/ground = home.our_hud.get_plane_master(FLOOR_PLANE)
	ground.add_filter("mountain edge", 1, alpha_mask_filter(render_source = OFFSET_RENDER_TARGET("*beach_edge", 0), flags = MASK_INVERSE))

/atom/movable/screen/plane_master/beach_sun/proc/prepare_beach()
	// Cloud forest soil has more blue than red too. Require a stronger
	// difference before a floor pixel can reflect the sun (40/255).
	var/atom/movable/render_plane_relay/water = sample(FLOOR_PLANE, BEACH_WATER_PLANE, 0)
	water.color = list(
		0,0,0,-8, 0,0,0,0, 0,0,0,8, 0,0,0,0, 0,0,0,-1.25,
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

/atom/movable/screen/plane_master/beach_sun/proc/apply_sun(area/overmap_encounter/planetoid/tidal_isles/sky)
	last_revision = sky.sun_revision
	var/atom/movable/screen/plane_master/ridge = home.our_hud.get_plane_master(BEACH_RIDGE_PLANE)
	ridge.color = sky.base_lighting_color
	glow.alpha = sky.beach_strength
	spill.alpha = sky.beach_lamp
	if(!show_shadows)
		return
	var/angle = sky.beach_angle
	var/side = sky.beach_side
	if(angle != last_angle || side != last_side)
		last_angle = angle
		last_side = side
		// The 11 by 15 sheet fits inside the view. Its core is 112 pixels
		// from the seaward edge, with more space on the inland side.
		glints.screen_loc = side > 0 ? "CENTER-1,CENTER-7" : "CENTER-9,CENTER-7"
		glints.transform = matrix().Scale(side, 1)
		rim.remove_filter("lit")
		rim.add_filter("lit", 2, alpha_mask_filter(x = -2 * side, y = -2, render_source = rim.render_source, flags = MASK_INVERSE))
		// The visible rock ends at the sight boundary, but the face continues
		// on the ridge plane. That join is not a sunward edge.
		rim.remove_filter("ridge")
		rim.add_filter("ridge", 3, alpha_mask_filter(x = -2 * side, y = -2, render_source = OFFSET_RENDER_TARGET("*beach_ridge", 0), flags = MASK_INVERSE))
		low.alpha = high.alpha = angle ? 255 : 0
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
	// The tree projection has a fixed root. Fade it through the composite's
	// 1/4 alpha cutoff as direct light rises, instead of popping in a full crown.
	trees.alpha = angle ? min(255, 64 + 2 * sky.beach_strength) : 0
	shade.alpha = sky.beach_shadow
	rim.alpha = min(255, sky.beach_strength * 1.5)
	path.alpha = sky.beach_reflection


#define BEACH_DAY (48 MINUTES)
#define BEACH_TIDE (18 MINUTES)
#define BEACH_STEP (4 SECONDS)

/datum/preference/toggle/beach_shadows
	category = PREFERENCE_CATEGORY_GAME_PREFERENCES
	savefile_key = "beach_shadows"
	savefile_identifier = PREFERENCE_PLAYER
	default_value = TRUE

/client/var/beach_shadows = TRUE

/datum/preference/toggle/beach_shadows/apply_to_client(client/user, value)
	user.beach_shadows = value
	if(user.mob?.hud_used?.master_groups?[PLANE_GROUP_MAIN])
		var/atom/movable/screen/plane_master/beach_sun/sun = user.mob.hud_used.get_plane_master(BEACH_SUN_PLANE)
		sun?.sync_sky(user)

/// Time belongs to the chart entry. Its rectangle, area and ship occupants can all be replaced.
/obj/structure/overmap/planet/beach
	var/day_offset
	var/tide_offset
	var/area/overmap_encounter/planetoid/tidal_isles/surface_sky
	var/datum/map_footprint/sky_footprint
	var/tide_stage
	var/wet_strips
#ifdef RUSTDREAM_BENCH
	var/hold_sun = FALSE
#endif

/obj/structure/overmap/planet/beach/Initialize(mapload)
	. = ..()
	day_offset = rand(0, BEACH_DAY - 1)
	tide_offset = rand(0, BEACH_TIDE - 1)
	RegisterSignal(src, COMSIG_VOIDCREW_PLANET_LOADED, PROC_REF(start_sky))

/obj/structure/overmap/planet/beach/Destroy()
	stop_sky()
	return ..()

/obj/structure/overmap/planet/beach/proc/start_sky()
	SIGNAL_HANDLER
	if(sky_footprint && sky_footprint != footprint)
		stop_sky()
	if(surface_sky || !footprint?.z_value)
		return
	var/turf/corner = locate(footprint.low_x, footprint.low_y, footprint.z_value)
	var/area/overmap_encounter/planetoid/tidal_isles/sky = corner?.loc
	if(!istype(sky) || !length(sky.lighting_effects) || GET_Z_PLANE_OFFSET(corner.z))
		return
	surface_sky = sky
	sky_footprint = footprint
	RegisterSignal(footprint, COMSIG_QDELETING, PROC_REF(stop_sky))
	SSbeach_sky.active |= src
	update_sky(SSbeach_sky.elapsed(), TRUE)

/obj/structure/overmap/planet/beach/proc/stop_sky()
	SIGNAL_HANDLER
	SSbeach_sky.active -= src
	if(sky_footprint)
		UnregisterSignal(sky_footprint, COMSIG_QDELETING)
		sky_footprint = null
	surface_sky = null
	tide_stage = null

/obj/structure/overmap/planet/beach/proc/update_sky(elapsed, force = FALSE)
	var/minute = floor(((elapsed + tide_offset) % BEACH_TIDE) / (1 MINUTES))
	var/stage = minute < 6 ? "low" : (minute < 9 ? "flood" : (minute < 15 ? "high" : "ebb"))
	// Flood at 6, 7, 8. Ebb announces at 15, then drains at 16, 17 and the wrap.
	var/strips = min(3, max(0, minute - 5), 18 - minute)
	if(stage != tide_stage || strips != wet_strips)
		tide_stage = stage
		wet_strips = strips
		SEND_SIGNAL(src, COMSIG_BEACH_TIDE_CHANGED, stage, strips)
#ifdef RUSTDREAM_BENCH
	if(hold_sun)
		return
#endif
	surface_sky.set_daylight((elapsed + day_offset) % BEACH_DAY, force)

SUBSYSTEM_DEF(beach_sky)
	name = "Beach daylight"
	wait = 1 SECONDS
	flags = SS_BACKGROUND
	runlevels = RUNLEVEL_LOBBY | RUNLEVELS_DEFAULT
	var/epoch
	var/list/active = list()
	var/list/pending
	var/had_beaches = FALSE

/datum/controller/subsystem/beach_sky/Initialize()
	RegisterSignal(SSticker, COMSIG_TICKER_ROUND_STARTING, PROC_REF(begin_round))
	return SS_INIT_SUCCESS

/datum/controller/subsystem/beach_sky/proc/begin_round()
	SIGNAL_HANDLER
	epoch = REALTIMEOFDAY

/// Recompute from real time after a delayed tick. Never replay a queue of missed steps.
/datum/controller/subsystem/beach_sky/proc/elapsed()
	return isnull(epoch) ? 0 : max(0, REALTIMEOFDAY - epoch)

/datum/controller/subsystem/beach_sky/fire(resumed)
	if(!resumed)
		if(!length(active) && !had_beaches)
			return
		pending = active.Copy()
	var/now = elapsed()
	while(length(pending))
		var/obj/structure/overmap/planet/beach/site = pending[pending.len]
		pending.len--
		if(QDELETED(site))
			continue
		if(site.footprint != site.sky_footprint || QDELETED(site.surface_sky))
			site.stop_sky()
		else if(site.loaded && !site.unloading)
			site.update_sky(now)
		if(MC_TICK_CHECK)
			return
	had_beaches = length(active)
	refresh_views()

/datum/controller/subsystem/beach_sky/proc/surface_at(turf/eye)
	if(!eye)
		return
	for(var/obj/structure/overmap/planet/beach/site in active)
		if(site.footprint?.z_value == eye.z && site.footprint == site.sky_footprint && site.footprint.contains_turf(eye) && !site.unloading && !QDELETED(site.surface_sky))
			return site.surface_sky

/datum/controller/subsystem/beach_sky/proc/refresh_views()
	for(var/client/viewer in GLOB.clients)
		if(!viewer.mob?.hud_used?.master_groups?[PLANE_GROUP_MAIN])
			continue
		var/atom/movable/screen/plane_master/beach_sun/sun = viewer.mob.hud_used.get_plane_master(BEACH_SUN_PLANE)
		sun?.sync_sky(viewer)

/area/overmap_encounter/planetoid/tidal_isles
	var/list/sun_edges = list()
	var/list/sun_exits = list()
	var/mutable_appearance/sun_mask
	var/sun_revision = 0
	var/last_step
	var/rim_tint
	var/beach_side = 1
	var/beach_angle = 0
	var/beach_strength = 0
	var/beach_shadow = 55
	var/beach_reflection = 0
	var/beach_lamp = 0

	// Shared ambient, direct light, shadow, reflection, lamp spill, cast angle.
	var/static/list/sun_keys = list(
		"midday" = list("#FFF9EE", 0, 55, 0, 0, 0),
		"golden" = list("#C8B5AF", 96, 94, 213, 120, 4),
		"sunset" = list("#727C84", 255, 112, 240, 150, 6),
		"dusk" = list("#7A8BC2", 0, 0, 0, 220, 0),
		"night" = list("#608BCD", 0, 0, 0, 255, 0),
		"dawn" = list("#D4A9B6", 82, 87, 180, 130, 5),
	)

/// Dawn 0-4, day 4-20, gold 20-26, sunset through blue hour 26-32, night 32-48.
/area/overmap_encounter/planetoid/tidal_isles/proc/set_daylight(local_time, force = FALSE)
	var/step = floor(local_time / BEACH_STEP)
	if(!force && step == last_step)
		return
	var/refresh_rim = force || isnull(last_step) || floor(last_step / 2) != floor(step / 2)
	last_step = step
	var/time = step * BEACH_STEP
	var/static/list/times = list(0, 2 MINUTES, 4 MINUTES, 20 MINUTES, 23 MINUTES, 26 MINUTES, 29 MINUTES, 31 MINUTES, 32 MINUTES, BEACH_DAY)
	var/static/list/keys = list("night", "dawn", "midday", "midday", "golden", "sunset", "sunset", "dusk", "night", "night")
	var/i = 1
	while(time >= times[i + 1])
		i++
	var/fraction = (time - times[i]) / (times[i + 1] - times[i])
	blend_sun(keys[i], keys[i + 1], fraction, time < 12 MINUTES ? 1 : -1, refresh_rim)

/area/overmap_encounter/planetoid/tidal_isles/proc/blend_sun(from_key, to_key, fraction, side, refresh_rim)
	var/list/start = sun_keys[from_key]
	var/list/finish = sun_keys[to_key]
	var/tint = !fraction || start == finish ? start[1] : (fraction == 1 ? finish[1] : BlendRGB(start[1], finish[1], fraction))
	var/angle = round(start[6] + (finish[6] - start[6]) * fraction, 1)
	if(sun_mask && start == finish && base_lighting_color == tint && beach_side == side && (!refresh_rim || rim_tint == tint))
		return
	beach_side = side
	beach_angle = angle
	beach_strength = round(start[2] + (finish[2] - start[2]) * fraction, 1)
	beach_shadow = round(start[3] + (finish[3] - start[3]) * fraction, 1)
	beach_reflection = round(start[4] + (finish[4] - start[4]) * fraction, 1)
	beach_lamp = round(start[5] + (finish[5] - start[5]) * fraction, 1)
	sun_revision++
	apply_daylight(tint, refresh_rim)

/// Swap only the shared light. set_base_lighting() would reconcile every turf.
/area/overmap_encounter/planetoid/tidal_isles/proc/apply_daylight(tint, refresh_rim)
	var/changed = !sun_mask || base_lighting_color != tint
	var/list/sources = SSlighting.rd_native ? list() : null
	if(changed)
		var/mutable_appearance/old = lighting_effects[1]
		var/mutable_appearance/replacement = new(old)
		replacement.color = tint
		cut_overlay(old)
		add_overlay(replacement)
		lighting_effects[1] = replacement
		base_lighting_color = tint
		if(!sun_mask)
			sun_mask = new(replacement)
			sun_mask.color = COLOR_WHITE
			sun_mask.blend_mode = BLEND_OVERLAY
			SET_PLANE_W_SCALAR(sun_mask, BEACH_SUN_PLANE, 0)
			add_overlay(sun_mask)
		refresh_projected_wash()
		for(var/obj/effect/tidal_cave_exit/mouth in sun_exits)
			var/turf/below = get_turf(mouth)
			mouth.update_daylight(GET_TURF_ABOVE(below), sources)
	if(refresh_rim && rim_tint != tint)
		rim_tint = tint
		for(var/turf/edge in sun_edges)
			if(edge.loc != src || !edge.light_on || edge.light_range != AMBIENT_BLEED_RANGE)
				sun_edges -= edge
				continue
			edge.set_light(l_color = tint, rd_source_rows = sources)
	if(length(sources))
		rd_publish_terrain_sources(sources)

ADMIN_VERB(beach_time, R_DEBUG, "Set Beach Time", "Set a beach planet's local minute without changing its tide.", ADMIN_CATEGORY_DEBUG)
	var/list/choices = list()
	for(var/obj/structure/overmap/planet/beach/candidate in SSbeach_sky.active)
		if(candidate.loaded && !candidate.unloading)
			choices["[candidate] ([candidate.x], [candidate.y], [candidate.z])"] = candidate
	var/choice = tgui_input_list(user, "Planet", "Set Beach Time", choices)
	var/obj/structure/overmap/planet/beach/site = choices[choice]
	if(!site)
		return
	var/minute = tgui_input_number(user, "Minute of the 48-minute day", "Set Beach Time", 26, 47, 0)
	if(!isnum(minute) || minute < 0 || minute >= 48 || !(site in SSbeach_sky.active) || !site.loaded || site.unloading || !check_rights(R_DEBUG))
		return
	var/now = SSbeach_sky.elapsed()
	site.day_offset = ((minute MINUTES) + BEACH_DAY - (now % BEACH_DAY)) % BEACH_DAY
	site.update_sky(now, TRUE)
	SSbeach_sky.refresh_views()
	log_admin("[key_name(user)] set [site] to beach minute [minute].")
	BLACKBOX_LOG_ADMIN_VERB("Set Beach Time")

#undef BEACH_DAY
#undef BEACH_TIDE
#undef BEACH_STEP

#undef BEACH_EDGE_PLANE
#undef BEACH_FOOT_PLANE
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
