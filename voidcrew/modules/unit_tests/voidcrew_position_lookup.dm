/// Read the same points before and after every publication. A previously returned winner
/// must disappear immediately when the shared area moves, empties, or changes priority.
/datum/unit_test/voidcrew_position_lookup
	var/list/ports = list()
	var/obj/structure/overmap/space_ruin/ruin
	var/obj/structure/overmap/event/meteor/field

/datum/unit_test/voidcrew_position_lookup/Destroy()
	for(var/obj/docking_port/mobile/port as anything in ports)
		qdel(port, force = TRUE)
	if(ruin)
		ruin.vv_edit_var("footprint", null)
	if(field)
		field.vv_edit_var("footprint", null)
	return ..()

/datum/unit_test/voidcrew_position_lookup/Run()
	var/turf/west = run_loc_floor_bottom_left
	var/turf/east = get_step(west, EAST)
	var/area/room = west.loc
	TEST_ASSERT_EQUAL(east.loc, room, "The two fixture turfs must share an area")
	var/obj/docking_port/mobile/first = new(west)
	var/obj/docking_port/mobile/second = new(east)
	ports += first
	ports += second
	for(var/obj/docking_port/mobile/port as anything in ports)
		port.shuttle_areas = list((room) = TRUE)
		port.width = 2
		port.height = 1
		port.dwidth = 0
		port.dheight = 0
		port.setDir(NORTH)
		port.register()
	TEST_ASSERT_EQUAL(SSshuttle.indexed_containing_shuttle(east), first, "Overlapping registered hulls lost first-match order")
	first.setDir(SOUTH)
	TEST_ASSERT_EQUAL(SSshuttle.indexed_containing_shuttle(east), second, "Rotation retained the old overlap")
	first.forceMove(east)
	TEST_ASSERT_EQUAL(SSshuttle.indexed_containing_shuttle(east), first, "Moved hull retained its old position")
	first.vv_edit_var("shuttle_areas", list())
	TEST_ASSERT_EQUAL(SSshuttle.indexed_containing_shuttle(east), second, "Released area still resolved to its first hull")
	second.unregister()
	TEST_ASSERT_NULL(SSshuttle.indexed_containing_shuttle(east), "Removed hull retained its area")
	second.register()

	var/datum/map_footprint/ruin_rect = allocate(/datum/map_footprint)
	var/datum/map_footprint/field_rect = allocate(/datum/map_footprint)
	ruin_rect.z_value = west.z
	field_rect.z_value = west.z
	ruin_rect.set_rect(west.x, west.y, 2, 1)
	field_rect.set_rect(west.x, west.y, 2, 1)
	field = allocate(/obj/structure/overmap/event/meteor)
	ruin = allocate(/obj/structure/overmap/space_ruin)
	field.vv_edit_var("footprint", field_rect)
	ruin.vv_edit_var("footprint", ruin_rect)
	TEST_ASSERT_EQUAL(SSovermap_zones.get_overmap_object_for_turf(east), ruin, "Ruin must take precedence over field")
	ruin_rect.set_rect(west.x, west.y, 1, 1)
	TEST_ASSERT_EQUAL(SSovermap_zones.get_overmap_object_for_turf(east), field, "Narrowing the ruin hid the field")
	TEST_ASSERT_EQUAL(SSovermap_zones.get_overmap_object_for_turf(west), ruin, "Narrowing the ruin removed its retained tile")
	ruin.vv_edit_var("footprint", null)
	TEST_ASSERT_EQUAL(SSovermap_zones.get_overmap_object_for_turf(west), field, "Releasing the ruin hid the field")
