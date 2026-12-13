/// An empty hull moved over several ticks arrives whole, and a derelict taken apart over several ticks leaves nothing behind.
/datum/unit_test/rustdream_hull_breakup
	var/list/obj/structure/overmap/ship/ships = list()
	var/obj/structure/overmap/planet/planet
	/// A hull tile with nothing recorded under it, and what was there when the rest of the hull had gone
	var/turf/odd_tile
	var/odd_tile_found

/datum/unit_test/rustdream_hull_breakup/Destroy()
	for(var/obj/structure/overmap/ship/ship as anything in ships)
		if(!QDELETED(ship))
			ship.shuttle?.admin_delete_shuttle()
			qdel(ship)
	if(planet)
		planet.mapzone = null
		planet.footprint = null
	return ..()

/datum/unit_test/rustdream_hull_breakup/proc/new_ship()
	var/obj/structure/overmap/ship/ship = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/goon)
	if(ship)
		ships += ship
	return ship

/// What stands on every tile of the hull, in an order that doesn't depend on where the hull is.
/datum/unit_test/rustdream_hull_breakup/proc/describe(obj/docking_port/mobile/port)
	. = list()
	for(var/turf/tile as anything in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(!port.shuttle_areas[tile.loc])
			. += "-"
			continue
		var/list/things = list()
		for(var/atom/movable/thing as anything in tile)
			things += "[thing.type] [thing.dir]"
		var/turf/open/floor = tile
		var/air = istype(floor) && floor.air ? "[round(floor.air.total_moles(), 1)] mol [round(floor.air.temperature, 1)] K" : "no air"
		. += "[tile.type] in [tile.loc.type], [air]: [jointext(sort_list(things), ", ")]"

/// The hull's own tiles.
/datum/unit_test/rustdream_hull_breakup/proc/hull_tiles(obj/docking_port/mobile/port)
	. = list()
	for(var/turf/tile as anything in port.return_turfs())
		if(port.shuttle_areas[tile.loc])
			. += tile

/datum/unit_test/rustdream_hull_breakup/proc/look_at_odd_tile()
	SIGNAL_HANDLER
	odd_tile_found = "[odd_tile.type][odd_tile.blocks_air ? " (airtight)" : ""]"

/datum/unit_test/rustdream_hull_breakup/proc/wait_gone(datum/thing, time)
	var/deadline = world.time + time
	while(!QDELETED(thing) && world.time < deadline)
		sleep(world.tick_lag)
	return QDELETED(thing)

/datum/unit_test/rustdream_hull_breakup/Run()
	var/obj/structure/overmap/ship/ship = new_ship()
	TEST_ASSERT_NOTNULL(ship, "The test ship could not be made")
	var/obj/docking_port/mobile/voidcrew/port = ship.shuttle
	var/list/tiles = hull_tiles(port)
	var/turf/open/cabin
	for(var/turf/open/tile in tiles)
		if(!tile.is_blocked_turf())
			cabin = tile
	TEST_ASSERT_NOTNULL(cabin, "The test ship has no free floor")
	var/mob/living/carbon/human/body = new /mob/living/carbon/human/consistent(cabin)
	var/obj/structure/closet/locker = new(cabin)
	var/obj/item/wrench/tool = new(locker)

	// Moving: a second transit dock is a berth nobody can see.
	var/obj/docking_port/stationary/transit/first_lane = port.assigned_transit
	TEST_ASSERT_EQUAL(port.get_docked(), first_lane, "The test ship isn't in transit")
	port.assigned_transit = null
	SSshuttle.generate_transit_dock(port)
	var/obj/docking_port/stationary/transit/second_lane = port.assigned_transit
	TEST_ASSERT(second_lane && second_lane != first_lane, "No second transit dock")
	var/list/before = describe(port)
	var/started = world.time
	TEST_ASSERT_EQUAL(port.initiate_docking(second_lane, force = TRUE), DOCKING_SUCCESS, "The empty hull did not move")
	if(rd_has("hull_transfer") && rd_feature_enabled("hull_unseen_move"))
		TEST_ASSERT(GLOB.rd_hull_split_until > started, "The empty hull moved in one go")
	TEST_ASSERT_EQUAL(port.get_docked(), second_lane, "The port did not arrive")
	var/list/after = describe(port)
	var/wrong = 0
	for(var/i in 1 to length(before))
		if(before[i] == after[i])
			continue
		if(++wrong <= 5)
			TEST_FAIL("Tile [i] changed in the move: [before[i]] became [after[i]]")
	TEST_ASSERT(!wrong, "[wrong] tiles of the hull changed in the move")
	for(var/turf/tile as anything in tiles)
		TEST_ASSERT(!port.shuttle_areas[tile.loc], "A tile of the old dock still belongs to the ship")
	TEST_ASSERT(tool.loc == locker && get_area(body) == get_area(locker), "Something aboard was left behind")
	qdel(first_lane, force = TRUE)

	// A derelict in flight leaves the map at once and its hull follows.
	tiles = hull_tiles(port)
	var/list/rooms = port.shuttle_areas.Copy()
	// Nothing is recorded under this tile any more, so it stays when the hull goes.
	odd_tile = get_turf(locker)
	odd_tile.assemble_baseturfs(/turf/open/floor/plating)
	var/odd_tile_type = "[odd_tile.type]"
	RegisterSignal(port, COMSIG_QDELETING, PROC_REF(look_at_odd_tile))
	TEST_ASSERT(ship.despawn_derelict(over_ticks = TRUE), "The derelict was not removed")
	TEST_ASSERT(QDELETED(ship), "The derelict is still on the map")
	if(rd_feature_enabled("hull_breakup"))
		TEST_ASSERT(!QDELETED(port), "The hull went in one go")
	TEST_ASSERT(wait_gone(port, 30 SECONDS), "The hull is still there after 30 seconds")
	TEST_ASSERT(QDELETED(body) && QDELETED(locker) && QDELETED(tool), "Something aboard outlived the hull")
	for(var/turf/tile as anything in tiles)
		TEST_ASSERT(!(tile.loc in rooms), "A tile of the hull is still ship")
		TEST_ASSERT(!(locate(/obj/machinery) in tile), "A machine of the hull was left behind")
	TEST_ASSERT_EQUAL(odd_tile_found, odd_tile_type, "The tile with nothing under it is not as it was")
	TEST_ASSERT(wait_gone(second_lane, 20 SECONDS), "The derelict's transit dock was not removed")

	// A berthed derelict holds its berth until the last tile is gone.
	var/obj/structure/overmap/ship/berthed = new_ship()
	TEST_ASSERT_NOTNULL(berthed, "The second test ship could not be made")
	port = berthed.shuttle
	var/datum/map_zone/zone = allocate(/datum/map_zone)
	zone.z_levels = list(reservation)
	var/datum/map_footprint/footprint = allocate(/datum/map_footprint)
	footprint.z_value = run_loc_floor_bottom_left.z
	footprint.set_rect(run_loc_floor_bottom_left.x, run_loc_floor_bottom_left.y, 1, 1)
	planet = allocate(/obj/structure/overmap/planet)
	planet.mapzone = zone
	planet.footprint = footprint
	planet.first_dock_taken = TRUE
	berthed.state = "idle" // OVERMAP_SHIP_IDLE
	berthed.docked = planet
	berthed.dock_index = 1
	TEST_ASSERT(berthed.despawn_derelict(over_ticks = TRUE), "The berthed derelict was not removed")
	if(rd_feature_enabled("hull_breakup"))
		TEST_ASSERT(!QDELETED(berthed) && planet.first_dock_taken, "The berth was free while the hull still stood on it")
		TEST_ASSERT(!(berthed in SSovermap.simulated_ships), "A hull being removed still counts as a ship")
	TEST_ASSERT(wait_gone(berthed, 30 SECONDS), "The berthed derelict is still there after 30 seconds")
	TEST_ASSERT(QDELETED(port), "The berthed derelict left its hull behind")
	TEST_ASSERT(!planet.first_dock_taken, "The deleted ship kept its berth")
	planet.cancel_despawn_timer()
