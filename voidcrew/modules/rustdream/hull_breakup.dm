/**
 * Takes a derelict's hull apart over a few seconds. In one go it stops the server for 0.3 to 0.6 s.
 *
 * A ship in flight leaves the map at once, as it always did, and its hull follows tile by tile. A berthed ship keeps
 * its berth until the last tile is gone, so nothing can land on it and its site can't unload under it.
 *
 * Returns FALSE when the hull has to go in one go: a living player could see it, a ship is docking with it, it is
 * moving, or "hull_breakup" is in RUSTDREAM_DISABLE or rustdream_disable. Called by despawn_derelict(), which has
 * already made sure nobody is aboard.
 */
/obj/structure/overmap/ship/proc/rd_break_up_hull()
	if(!shuttle || !rd_feature_enabled("hull_breakup"))
		return FALSE
	if(state != OVERMAP_SHIP_IDLE && state != OVERMAP_SHIP_FLYING)
		return FALSE
	if(shuttle.move_in_flight() || istype(docked, /obj/structure/overmap/ship) || length(get_docking_ships()))
		return FALSE

	var/list/ground = shuttle.return_ordered_turfs(shuttle.x, shuttle.y, shuttle.z, shuttle.dir)
	if(rd_player_near(ground))
		return FALSE

	var/list/people = list()
	var/list/hull = list()
	for(var/turf/hull_turf as anything in ground)
		if(!hull_turf)
			continue
		for(var/mob/living/aboard in hull_turf.get_all_contents())
			people += aboard
		if(istype(hull_turf.loc, shuttle.area_type))
			hull += hull_turf

	var/obj/docking_port/mobile/voidcrew/port = detach_shuttle()
	forget_derelict()
	SSovermap.simulated_ships -= src
	if(docked)
		admin_operation = "delete"
		STOP_PROCESSING(SSfastprocess, src)
		STOP_PROCESSING(SSobj, src)
		QDEL_NULL(ai_controller)
		rd_remove_hull(port, hull, people, src)
	else
		rd_remove_hull(port, hull, people)
		qdel(src)
	return TRUE

/// TRUE if a living player is near enough to see the box these turfs fill, or to reach it within a few seconds.
/proc/rd_player_near(list/ground)
	var/turf/first = ground[1]
	var/turf/last = ground[length(ground)]
	if(!first || !last)
		return TRUE
	var/low_x = min(first.x, last.x) - RD_HULL_SIGHT_RANGE
	var/high_x = max(first.x, last.x) + RD_HULL_SIGHT_RANGE
	var/low_y = min(first.y, last.y) - RD_HULL_SIGHT_RANGE
	var/high_y = max(first.y, last.y) + RD_HULL_SIGHT_RANGE
	var/list/levels = SSmapping.get_connected_levels(first)
	// Hulls in flight share a level, each in a walled plot of its own.
	var/datum/turf_reservation/plot = SSmapping.used_turfs[first]
	for(var/mob/living/player in GLOB.player_list)
		for(var/atom/eye as anything in list(player, player.client?.eye))
			var/turf/place = get_turf(eye)
			if(!place || !(place.z in levels) || place.x < low_x || place.x > high_x || place.y < low_y || place.y > high_y)
				continue
			if(!plot || SSmapping.used_turfs[place] == plot)
				return TRUE
	return FALSE

/// TRUE if no living player is aboard this ship or near enough to see what happens aboard it.
/obj/structure/overmap/ship/proc/rd_hull_unseen()
	return shuttle && !rd_player_near(shuttle.return_ordered_turfs(shuttle.x, shuttle.y, shuttle.z, shuttle.dir))

/// TRUE while a living player stands on the hull.
/proc/rd_player_on_hull(obj/docking_port/mobile/port)
	for(var/mob/living/player in GLOB.player_list)
		var/area/place = get_area(player)
		if(place && (place in port.shuttle_areas))
			return TRUE
	return FALSE

/// The area under a hull that is being deleted, as in jumpToNullSpace().
/proc/rd_area_under_hull(obj/docking_port/mobile/port)
	var/area_path = port.get_docked()?.area_type || SHUTTLE_DEFAULT_UNDERLYING_AREA
	return GLOB.areas_by_type[area_path] || new area_path(null)

/// Deletes the people, then the hull tiles, then the port and its transit lane. `ship` is a berthed ship that still holds its berth.
/proc/rd_remove_hull(obj/docking_port/mobile/voidcrew/port, list/hull, list/people, obj/structure/overmap/ship/ship)
	set waitfor = FALSE
	// The hull has to keep its air while it has holes in it, or what is loose aboard blows out and is never deleted.
	var/list/sealed = list()
	for(var/turf/open/hull_turf in hull)
		if(hull_turf.blocks_air)
			continue
		hull_turf.blocks_air = TRUE
		CALCULATE_ADJACENT_TURFS(hull_turf, KILL_EXCITED)
		sealed += hull_turf

	var/area/ground = null
	var/end_usage = 0
	var/next_person = 1
	var/next_turf = 1
	while(next_person <= length(people) || next_turf <= length(hull))
		if(TICK_USAGE_REAL >= end_usage)
			sleep(world.tick_lag)
			while(!QDELETED(port) && rd_player_on_hull(port))
				sleep(1 SECONDS)
			if(QDELETED(port))
				break
			ground = rd_area_under_hull(port)
			end_usage = TICK_USAGE_REAL + RD_HULL_BREAKUP_MS / world.tick_lag
		if(next_person <= length(people))
			var/mob/living/aboard = people[next_person++]
			if(!QDELETED(aboard))
				aboard.ghostize(FALSE) // a disconnected player's body still holds their key
				qdel(aboard)
			continue
		var/turf/hull_turf = hull[next_turf++]
		if(istype(hull_turf.loc, port.area_type))
			port.remove_hull_turf(hull_turf, ground)
	// A deck with no ground recorded under it stays where it is, as it does when a hull goes in one go.
	for(var/turf/hull_turf as anything in sealed)
		if(hull_turf.blocks_air && !initial(hull_turf.blocks_air))
			hull_turf.blocks_air = FALSE
			CALCULATE_ADJACENT_TURFS(hull_turf, MAKE_ACTIVE)

	sleep(world.tick_lag)
	if(!QDELETED(ship))
		// The berth is handed back by a ship that still has its port, as in despawn_derelict().
		if(!QDELETED(port))
			ship.shuttle = port
			port.current_ship = ship
		ship.hand_back_berth()
		ship.shuttle = null
		if(port)
			port.current_ship = null
	var/obj/docking_port/stationary/transit/lane = null
	if(!QDELETED(port))
		lane = port.assigned_transit
		port.assigned_transit = null
		if(lane)
			lane.owner = null
			SSshuttle.transit_docking_ports -= lane
		port.intoTheSunset() // anything left, and the port itself
	if(!QDELETED(ship))
		qdel(ship)
	if(!QDELETED(lane))
		rd_remove_transit_lane(lane)

/// Deletes a transit dock nothing uses any more: its reservation first, and its area once the turfs have left it.
/proc/rd_remove_transit_lane(obj/docking_port/stationary/transit/lane)
	sleep(world.tick_lag)
	lane.reserved_area?.Release()
	for(var/i in 1 to 10)
		sleep(1 SECONDS)
		if(QDELETED(lane) || !lane.assigned_area?.has_contained_turfs())
			break
	if(!QDELETED(lane))
		qdel(lane, force = TRUE)
