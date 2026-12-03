/// Index a closed rectangle in z/y/x order. Adjacent rows with the same prior contents share
/// their replacement row. Painting a whole level takes one width pass and one height pass.
/// Callers paint in reverse priority, so the original first match gets the last word.
/proc/paint_position_rect(list/levels, z, left, bottom, right, top, atom/owner)
	if(z < 1 || z > world.maxz || z != round(z))
		return
	left = max(1, ceil(left))
	bottom = max(1, ceil(bottom))
	right = min(world.maxx, floor(right))
	top = min(world.maxy, floor(top))
	if(right < left || top < bottom)
		return
	if(length(levels) < z)
		levels.len = z
	var/list/rows = levels[z]
	if(!rows)
		rows = new /list(world.maxy)
		levels[z] = rows
	var/list/previous
	var/list/painted
	for(var/y in bottom to top)
		var/list/original = rows[y]
		if(!painted || previous != original)
			previous = original
			painted = original ? original.Copy() : new /list(world.maxx)
			for(var/x in left to right)
				painted[x] = owner
		rows[y] = painted

/// Ownership can change between any two callbacks. No turf refs are retained by the indexes.
/proc/check_position_lookup(kind, turf/where, datum/indexed, datum/walked)
	GLOB.position_lookup_checks++
	if(indexed == walked)
		return
	GLOB.position_lookup_mismatches++
	if(GLOB.position_lookup_mismatches <= 10)
		world.log << "Position lookup disagreement [kind] ([where?.x],[where?.y],[where?.z]) indexed=[REF(indexed)] walked=[REF(walked)]"

/datum/controller/subsystem/overmap_zones
	var/list/interior_positions

/datum/turf_reservation
	/// Ordinary reservations never participate in overmap lookup. A published concourse can be resized or released.
	var/indexed_concourse = FALSE

/datum/controller/subsystem/overmap_zones/proc/index_footprint(obj/structure/overmap/holder, datum/map_footprint/root)
	if(!root?.z_value || isnull(root.low_x))
		return
	paint_position_rect(interior_positions, root.z_value, root.low_x, root.low_y, root.high_x, root.high_y, holder)
	if(!length(root.stack_footprints))
		return
	// contains_coords stops at the first eligible layer on each z, even outside its rectangle.
	var/list/seen_levels = list("[root.z_value]" = TRUE)
	for(var/i in 2 to length(root.stack_footprints))
		var/datum/map_footprint/layer = root.stack_footprints[i]
		if(!layer?.z_value || isnull(layer.low_x) || seen_levels["[layer.z_value]"])
			continue
		seen_levels["[layer.z_value]"] = TRUE
		paint_position_rect(interior_positions, layer.z_value, layer.low_x, layer.low_y, layer.high_x, layer.high_y, holder)

/datum/controller/subsystem/overmap_zones/proc/index_zoned_site(obj/structure/overmap/holder, datum/map_zone/zone, datum/map_footprint/footprint)
	if(!zone)
		return
	if(footprint)
		index_footprint(holder, footprint)
		return
	for(var/datum/space_level/level as anything in zone.z_levels)
		paint_position_rect(interior_positions, level.z_value, 1, 1, world.maxx, world.maxy, holder)

/datum/controller/subsystem/overmap_zones/proc/build_interior_positions()
	interior_positions = list()
	for(var/i in length(GLOB.player_outposts) to 1 step -1)
		var/obj/structure/overmap/dynamic/player_outpost/site = GLOB.player_outposts[i]
		index_zoned_site(site, site.mapzone, site.footprint)
	for(var/i in length(GLOB.overmap_planets) to 1 step -1)
		var/obj/structure/overmap/planet/site = GLOB.overmap_planets[i]
		index_zoned_site(site, site.mapzone, site.footprint)
	for(var/i in length(GLOB.trader_outposts) to 1 step -1)
		var/obj/structure/overmap/trader_outpost/site = GLOB.trader_outposts[i]
		var/datum/turf_reservation/reservation = site.reservation
		if(!reservation)
			continue
		reservation.indexed_concourse = TRUE
		if(!length(reservation.bottom_left_turfs))
			continue
		var/turf/corner = reservation.bottom_left_turfs[1]
		if(corner)
			paint_position_rect(interior_positions, corner.z, corner.x, corner.y, corner.x + reservation.width - 1, corner.y + reservation.height - 1, site)
	for(var/i in length(GLOB.meteor_fields) to 1 step -1)
		var/obj/structure/overmap/event/meteor/site = GLOB.meteor_fields[i]
		index_footprint(site, site.footprint)
	for(var/i in length(GLOB.space_ruin_signals) to 1 step -1)
		var/obj/structure/overmap/space_ruin/site = GLOB.space_ruin_signals[i]
		index_footprint(site, site.footprint)

/datum/controller/subsystem/shuttle
	/// Area -> sole port, or ports in registration order when a guest shares areas with its host.
	var/list/ports_by_area
	/// Shared area -> z/y/x table. Single-owner areas always read their port's live geometry.
	var/list/shared_area_positions
	/// Move and direction callbacks may query immediately before or after the underlying atom changes.
	var/port_transitions = 0

/datum/controller/subsystem/shuttle/proc/invalidate_port_areas()
	ports_by_area = null
	shared_area_positions = null

/datum/controller/subsystem/shuttle/proc/index_port_areas()
	ports_by_area = list()
	for(var/obj/docking_port/mobile/port as anything in mobile_docking_ports)
		for(var/area/room as anything in port.shuttle_areas)
			if(!port.shuttle_areas[room])
				continue
			var/old = ports_by_area[room]
			if(!old)
				ports_by_area[room] = port
			else if(islist(old))
				var/list/owners = old
				owners += port
			else
				ports_by_area[room] = list(old, port)

/datum/controller/subsystem/shuttle/proc/indexed_containing_shuttle(atom/target)
	var/turf/tile = get_turf(target)
	if(!tile)
		return null
	if(!ports_by_area)
		index_port_areas()
	var/area/room = isarea(target) ? target : tile.loc
	var/entry = ports_by_area[room]
	if(!entry)
		return null
	if(!islist(entry))
		var/obj/docking_port/mobile/port = entry
		return port.is_in_shuttle_bounds_geometric(tile) ? port : null
	var/list/ports = entry
	// Queries inside Entered/Exited or a pre/post direction signal must see that exact stage.
	if(port_transitions)
		return live_shared_shuttle(ports, tile)
	if(!shared_area_positions)
		shared_area_positions = list()
	var/list/levels = shared_area_positions[room]
	if(!levels)
		levels = list()
		for(var/i in length(ports) to 1 step -1)
			var/obj/docking_port/mobile/port = ports[i]
			// An admin can nest a port in a movable. The container may move between queries.
			if(ismovable(port.loc))
				return live_shared_shuttle(ports, tile)
			var/list/corners = port.return_coords()
			paint_position_rect(levels, port.z, min(corners[1], corners[3]), min(corners[2], corners[4]), max(corners[1], corners[3]), max(corners[2], corners[4]), port)
		shared_area_positions[room] = levels
	if(tile.z <= length(levels))
		var/list/rows = levels[tile.z]
		return rows?[tile.y]?[tile.x]
	return null

/datum/controller/subsystem/shuttle/proc/live_shared_shuttle(list/ports, turf/tile)
	for(var/obj/docking_port/mobile/port as anything in ports)
		if(port.is_in_shuttle_bounds_geometric(tile))
			return port

// A native hull transfer calls Moved immediately after committing the port's location.
/obj/docking_port/mobile/Moved(atom/old_loc, movement_dir, forced, list/old_locs, momentum_change = TRUE)
	SSshuttle.shared_area_positions = null
	return ..()

/obj/docking_port/mobile/Move(atom/newloc, direct, glide_size_override = 0, update_dir = TRUE)
	SSshuttle.port_transitions++
	try
		. = ..()
	catch(var/error)
		SSshuttle.port_transitions--
		SSshuttle.shared_area_positions = null
		throw error
	SSshuttle.port_transitions--
	SSshuttle.shared_area_positions = null

/obj/docking_port/mobile/doMove(atom/destination)
	SSshuttle.port_transitions++
	try
		. = ..()
	catch(var/error)
		SSshuttle.port_transitions--
		SSshuttle.shared_area_positions = null
		throw error
	SSshuttle.port_transitions--
	SSshuttle.shared_area_positions = null

/obj/docking_port/mobile/setDir(newdir)
	SSshuttle.port_transitions++
	try
		. = ..()
	catch(var/error)
		SSshuttle.port_transitions--
		SSshuttle.shared_area_positions = null
		throw error
	SSshuttle.port_transitions--
	SSshuttle.shared_area_positions = null
