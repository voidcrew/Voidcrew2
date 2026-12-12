/// Holds are keyed by physical z. Coordinates survive a template's ChangeTurf calls.
GLOBAL_LIST_EMPTY(rd_ruin_holds_by_z)

/datum/rd_ruin_site
	var/ingress_requested = FALSE

/datum/rd_ruin_site/proc/hold()
	var/key = "[corner.z]"
	LAZYOR(GLOB.rd_ruin_holds_by_z[key], src)
	// The same yard reservation that excludes ordinary planet population on a finished stamp.
	for(var/turf/tile as anything in block(corner, locate(corner.x + ruin.width - 1, corner.y + ruin.height - 1, corner.z)))
		tile.turf_flags |= NO_RUINS

/datum/rd_ruin_site/proc/release()
	if(!corner)
		return
	var/key = "[corner.z]"
	var/list/held = GLOB.rd_ruin_holds_by_z[key]
	held?.Remove(src)
	if(!length(held))
		GLOB.rd_ruin_holds_by_z -= key

/// Signed axis gaps from the inclusive rectangle. Contact or overlap has distance zero.
/datum/rd_ruin_site/proc/distance(turf/point, half_x = 0, half_y = 0)
	if(!point)
		return INFINITY
	return max(0, corner.x - point.x - half_x, point.x - (corner.x + ruin.width - 1) - half_x, \
		corner.y - point.y - half_y, point.y - (corner.y + ruin.height - 1) - half_y)

/datum/rd_ruin_site/proc/could_project_to(turf/eye)
	if(!eye || eye.z < corner.z)
		return FALSE
	return eye.z == corner.z || (corner.z in SSmapping.z_level_to_stack[eye.z])

/proc/rd_ruin_view_size(client/viewer)
	var/static/list/view_sizes = list()
	var/key = "[viewer.view]"
	var/list/size = view_sizes[key]
	if(!size)
		size = getviewsize(viewer.view)
		view_sizes[key] = size
	return size

/// Scopes change view, and panning or recoil can shift the viewport away from the eye.
/// Widen both sides conservatively, including a tile for fractional scrolling.
/datum/rd_ruin_site/proc/screen_distance(client/viewer, turf/eye)
	if(!could_project_to(eye))
		return INFINITY
	var/list/size = rd_ruin_view_size(viewer)
	var/half_x = CEILING((size[1] - 1) / 2 + abs(viewer.pixel_x + viewer.pixel_w) / ICON_SIZE_X, 1) + 1
	var/half_y = CEILING((size[2] - 1) / 2 + abs(viewer.pixel_y + viewer.pixel_z) / ICON_SIZE_Y, 1) + 1
	return distance(eye, half_x, half_y)

/// Every pending yard in this plan is on this physical level. Only the main eye projects down.
/// Each row holds an eye or body turf and its two half-extents. No caller keeps it across a yield.
/datum/rd_ruin_site/proc/collect_guard_views()
	var/list/views = list()
	for(var/client/viewer as anything in GLOB.clients)
		var/turf/body = get_turf(viewer.mob)
		var/turf/eye = get_turf(viewer.eye || viewer.mob)
		if(body && body != eye && body.z == corner.z)
			views += list(list(body, 0, 0))
		if(!could_project_to(eye))
			continue
		var/list/size = rd_ruin_view_size(viewer)
		var/half_x = CEILING((size[1] - 1) / 2 + abs(viewer.pixel_x + viewer.pixel_w) / ICON_SIZE_X, 1) + 1
		var/half_y = CEILING((size[2] - 1) / 2 + abs(viewer.pixel_y + viewer.pixel_z) / ICON_SIZE_Y, 1) + 1
		views += list(list(eye, half_x, half_y))
	return views

/// The smallest distance() to any of these views. Measured here because it runs for every waiting yard.
/datum/rd_ruin_site/proc/nearest_guard_view(list/views)
	var/nearest = INFINITY
	if(!length(views))
		return nearest
	var/low_x = corner.x
	var/low_y = corner.y
	var/high_x = low_x + ruin.width - 1
	var/high_y = low_y + ruin.height - 1
	for(var/list/view_rect as anything in views)
		var/turf/point = view_rect[1]
		var/half_x = view_rect[2]
		var/half_y = view_rect[3]
		nearest = min(nearest, max(0, low_x - point.x - half_x, point.x - high_x - half_x, low_y - point.y - half_y, point.y - high_y - half_y))
		if(!nearest)
			break
	return nearest

#ifdef RUSTDREAM_RUIN_SHADOW
GLOBAL_VAR_INIT(rd_guard_comparisons, 0)
GLOBAL_VAR_INIT(rd_block_comparisons, 0)
GLOBAL_VAR_INIT(rd_guard_disagreements, 0)

/datum/rd_ruin_site/proc/guard_distance()
	if(ingress_requested)
		return 0
	var/nearest = INFINITY
	for(var/client/viewer as anything in GLOB.clients)
		var/turf/body = get_turf(viewer.mob)
		if(body?.z == corner.z)
			nearest = min(nearest, distance(body))
		var/turf/eye = get_turf(viewer.eye || viewer.mob)
		// A zoomed/panned camera needs the same lead time as a body on approach.
		nearest = min(nearest, screen_distance(viewer, eye))
	return nearest
#endif

/datum/rd_ruin_site/proc/shows_tiles(list/tiles)
	for(var/turf/tile in tiles)
		if(could_project_to(tile) && !distance(tile))
			return TRUE
	return FALSE

/datum/rd_ruin_site/proc/display_blocked()
	if(rd_has("screen_objects"))
		// A display shared by several clients has one set of projected turfs.
		var/list/displays = RD_CALL("rd_screen_objects")(GLOB.clients, /atom/movable/screen/map_view, /atom/movable/screen/movable/pic_in_pic)
		if(islist(displays))
			for(var/atom/movable/display as anything in displays)
				if(istype(display, /atom/movable/screen/map_view))
					if(shows_tiles(display.vis_contents))
						return TRUE
				else
					var/atom/movable/screen/movable/pic_in_pic/picture = display
					if(shows_tiles(picture.viewing_turfs))
						return TRUE
			return FALSE
	for(var/client/viewer as anything in GLOB.clients)
		// These displays stream live map turfs independently of the main eye.
		for(var/atom/movable/screen/map_view/display in viewer.screen)
			if(shows_tiles(display.vis_contents))
				return TRUE
		for(var/atom/movable/screen/movable/pic_in_pic/picture in viewer.screen)
			if(shows_tiles(picture.viewing_turfs))
				return TRUE
	return FALSE

#ifdef RUSTDREAM_RUIN_SHADOW
/datum/rd_ruin_site/proc/view_blocked()
	for(var/client/viewer as anything in GLOB.clients)
		var/turf/body = get_turf(viewer.mob)
		if(body?.z == corner.z && !distance(body))
			return TRUE
		if(!screen_distance(viewer, get_turf(viewer.eye || viewer.mob)))
			return TRUE
		// These displays stream live map turfs independently of the main eye.
		for(var/atom/movable/screen/map_view/display in viewer.screen)
			if(shows_tiles(display.vis_contents))
				return TRUE
		for(var/atom/movable/screen/movable/pic_in_pic/picture in viewer.screen)
			if(shows_tiles(picture.viewing_turfs))
				return TRUE
	return FALSE
#endif

/// Movement into a reserved yard, including a client carried in a mech, locker or nested carrier.
/// Only a newly intersecting view is held. A viewer already looking in can always back out.
/proc/rd_ruin_blocks_move(atom/movable/mover, atom/destination, guard_view = TRUE)
	var/turf/target = get_turf(destination)
	if(!target || !length(GLOB.clients))
		return FALSE
	var/list/held = GLOB.rd_ruin_holds_by_z["[target.z]"]
	if(!length(held))
		return FALSE
	// contains() walks loc upward. From an atom standing on a turf that walk only meets
	// the turf and its area, so a movable mover cannot contain it: skip the call then.
	var/movable_mover = ismovable(mover)
	// Nothing is inside an empty mover either, wherever the body stands (a body in a locker).
	var/carries = length(mover.contents)
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.ruin_move_contains_every_client)
		movable_mover = FALSE
		carries = TRUE
#endif
	for(var/client/viewer as anything in GLOB.clients)
		var/mob/body = viewer.mob
		var/atom/eye = viewer.eye || body
		var/moves_body = mover == body || (carries && (!movable_mover || !isturf(body?.loc)) && mover.contains(body))
		var/moves_eye = mover == eye || (carries && (!movable_mover || !isturf(eye?.loc)) && mover.contains(eye))
		if(!moves_body && !moves_eye)
			continue
		var/turf/old_eye = get_turf(eye)
		for(var/datum/rd_ruin_site/site as anything in held)
			if(!site.distance(target) || (guard_view && moves_eye && !site.screen_distance(viewer, target) && site.screen_distance(viewer, old_eye)))
				site.ingress_requested = TRUE
				return TRUE
	return FALSE

/// Use the reservation check shared by normal docking, survey ports and forced shuttle moves.
/// The whole hull must be admitted before the first turf or passenger transfers.
/proc/rd_ruin_blocks_dock(obj/docking_port/mobile/hull, obj/docking_port/stationary/dock)
	var/list/held = GLOB.rd_ruin_holds_by_z["[dock.z]"]
	if(!length(held))
		return FALSE
	var/list/bounds = hull.return_coords(dock.x, dock.y, dock.dir)
	for(var/datum/rd_ruin_site/site as anything in held)
		if(max(bounds[1], bounds[3]) < site.corner.x || min(bounds[1], bounds[3]) >= site.corner.x + site.ruin.width)
			continue
		if(max(bounds[2], bounds[4]) < site.corner.y || min(bounds[2], bounds[4]) >= site.corner.y + site.ruin.height)
			continue
		site.ingress_requested = TRUE
		return TRUE
	return FALSE

/// Login fires during client attachment and can precede registration in GLOB.clients.
/proc/rd_held_ruin_at(turf/point, list/held)
	for(var/datum/rd_ruin_site/site as anything in held)
		if(!site.distance(point))
			return site

/// Taking control of a mob already inside a yard (including reconnecting) bypasses Move.
/// Admit the new player on nearby dry, unclaimed ground within the same planet.
/mob/proc/rd_admit_ruin_login()
	var/turf/here = get_turf(src)
	var/list/held = GLOB.rd_ruin_holds_by_z["[here?.z]"]
	var/datum/rd_ruin_site/site = rd_held_ruin_at(here, held)
	if(!site)
		return
	site.ingress_requested = TRUE
	var/datum/map_footprint/planet = map_footprint_containing_turf(here)
	if(!planet)
		return
	for(var/turf/open/ground in spiral_range_turfs(max(site.ruin.width, site.ruin.height) + 2, here))
		if(!planet.contains_turf(ground) || isgroundlessturf(ground) || islava(ground) || ground.is_blocked_turf())
			continue
		if(!rd_held_ruin_at(ground, held))
			forceMove(ground)
			return
	// The berth anchor is on the reserved, ruin-free landing strip.
	forceMove(locate(planet.low_x + RESERVE_DOCK_DEFAULT_PADDING + 1, planet.low_y + RESERVE_DOCK_DEFAULT_PADDING + 1, here.z))
