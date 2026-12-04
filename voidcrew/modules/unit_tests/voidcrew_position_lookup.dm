/// A template's dimensions without a map file. SS mapping ignores shuttle types without a suffix.
/datum/map_template/shuttle/position_lookup_dimensions
	width = 2
	height = 1
	port_x_offset = 1
	port_y_offset = 1

/datum/map_template/shuttle/position_lookup_dimensions/preload_size(path, cache)
	return

/// Runs only in a checked benchmark (after its profiling window) or the game unit test.
/datum/position_lookup_fixture
	var/list/labels = list()
	var/list/rows = list()
	var/failures = 0
	var/obj/docking_port/mobile/first
	var/obj/docking_port/mobile/second
	var/datum/map_template/shuttle/position_lookup_dimensions/dimensions
	var/datum/map_zone/zone
	var/datum/space_level/test_level
	var/datum/map_footprint/stack
	var/obj/structure/overmap/space_ruin/ruin
	var/obj/structure/overmap/event/meteor/field

/datum/position_lookup_fixture/proc/result_name(atom/value)
	if(!value)
		return "none"
	return labels[value] || "[value.type]"

/datum/position_lookup_fixture/proc/check_result(label, atom/expected, atom/indexed, atom/walked)
	rows[label] = list("expected" = result_name(expected), "indexed" = result_name(indexed), "walk" = result_name(walked))
	if(expected != indexed || expected != walked)
		failures++

/datum/position_lookup_fixture/proc/check_port(label, turf/tile, obj/docking_port/mobile/expected)
	check_result(label, expected, SSshuttle.get_containing_shuttle(tile), SSshuttle.walk_containing_shuttle(tile))

/datum/position_lookup_fixture/proc/check_site(label, turf/tile, obj/structure/overmap/expected)
	check_result(label, expected, SSovermap_zones.get_overmap_object_for_turf(tile), SSovermap_zones.walk_overmap_object_for_turf(tile))

/datum/position_lookup_fixture/proc/check_layer(label, x, y, z, expected)
	var/indexed = !!stack.indexed_stack_coords(x, y, z)
	var/walked = !!stack.walk_stack_coords(x, y, z)
	rows[label] = list("expected" = expected, "indexed" = indexed, "walk" = walked)
	if(expected != indexed || expected != walked)
		failures++

/datum/position_lookup_fixture/proc/open_pair(turf/west)
	var/turf/east = get_step(west, EAST)
	return west && east && west.loc == east.loc && !SSshuttle.walk_containing_shuttle(west) && !SSshuttle.walk_containing_shuttle(east) && !SSovermap_zones.walk_overmap_object_for_turf(west) && !SSovermap_zones.walk_overmap_object_for_turf(east)

/datum/position_lookup_fixture/proc/exercise(turf/west)
	if(!open_pair(west))
		west = null
		for(var/z in 1 to world.maxz)
			var/turf/corner = locate(2, 2, z)
			if(open_pair(corner))
				west = corner
				break
	if(!west)
		return "No adjacent unowned test turfs"
	var/turf/east = get_step(west, EAST)
	var/area/room = west.loc
	first = new(west)
	second = new(east)
	labels[first] = "first hull"
	labels[second] = "second hull"
	for(var/obj/docking_port/mobile/port as anything in list(first, second))
		port.shuttle_id = "position-check-[REF(port)]"
		port.shuttle_areas = list((room) = TRUE)
		port.width = 1
		port.height = 1
		port.dwidth = 0
		port.dheight = 0
		port.setDir(NORTH)
		port.register()
	check_port("separate hulls", east, second)
	dimensions = new
	first.calculate_docking_port_information(dimensions)
	check_port("expanded hull wins overlap", east, first)
	first.setDir(SOUTH)
	check_port("rotated hull leaves overlap", east, second)
	first.forceMove(east)
	check_port("moved hull wins overlap", east, first)
	first.vv_edit_var("shuttle_areas", list())
	check_port("remove first area", east, second)
	SSshuttle.assoc_mobile -= second.shuttle_id
	qdel(second, force = TRUE)
	second = null
	check_port("unregister last owner", east, null)

	// Use the true physical z number on a private level datum. The slot manager can claim
	// and release rectangles here without painting ground or changing the game's space level.
	zone = new("Position lookup check")
	test_level = new(west.z, "Position lookup check")
	zone.add_space_level(test_level)
	ruin = new(null)
	field = new(null)
	labels[ruin] = "ruin"
	labels[field] = "meteor field"
	var/datum/map_footprint/ruin_rect = zone.claim_slot(MAP_TENANT_CLASS_FLAT, ruin)
	var/datum/map_footprint/field_rect = zone.claim_slot(MAP_TENANT_CLASS_FLAT, field)
	if(!ruin_rect || !field_rect)
		return "Claiming two private slots failed"
	ruin_rect.set_rect(west.x, west.y, 2, 1)
	field_rect.set_rect(west.x, west.y, 2, 1)
	check_site("claimed but unpublished", east, null)
	field.vv_edit_var("footprint", field_rect)
	check_site("publish field", east, field)
	ruin.vv_edit_var("footprint", ruin_rect)
	check_site("ruin wins overlap", east, ruin)
	ruin_rect.set_rect(west.x, west.y, 1, 1)
	check_site("resized ruin yields eastern tile", east, field)
	check_site("resized ruin keeps western tile", west, ruin)
	ruin.vv_edit_var("footprint", null)
	if(!zone.release_slot(ruin_rect))
		return "Releasing the ruin slot failed"
	check_site("released ruin reveals field", west, field)
	field.vv_edit_var("footprint", null)
	if(!zone.release_slot(field_rect))
		return "Releasing the field slot failed"
	check_site("released last owner", west, null)
	if(world.maxz > 1)
		// Duplicate-z children exercise the first eligible layer rule on a detached stack.
		var/other_z = west.z == 1 ? 2 : 1
		stack = new
		stack.init_stack(3)
		stack.z_value = west.z
		stack.set_rect(west.x, west.y, 1, 1)
		var/datum/map_footprint/upper = stack.footprint_for_depth(2)
		var/datum/map_footprint/lower = stack.footprint_for_depth(3)
		upper.z_value = other_z
		lower.z_value = other_z
		upper.set_rect(west.x, west.y, 1, 1)
		lower.set_rect(east.x, east.y, 1, 1)
		check_layer("first duplicate layer excludes east", east.x, east.y, other_z, FALSE)
		upper.set_rect(west.x, west.y, 2, 1)
		check_layer("resized first layer includes east", east.x, east.y, other_z, TRUE)
		qdel(upper)
		check_layer("removed first layer reveals lower west boundary", west.x, west.y, other_z, FALSE)
	return null

/datum/position_lookup_fixture/Destroy()
	for(var/obj/docking_port/mobile/port in list(first, second))
		if(!QDELETED(port))
			SSshuttle.assoc_mobile -= port.shuttle_id
			qdel(port, force = TRUE)
	if(ruin)
		ruin.vv_edit_var("footprint", null)
	if(field)
		field.vv_edit_var("footprint", null)
	QDEL_NULL(ruin)
	QDEL_NULL(field)
	QDEL_NULL(zone)
	QDEL_NULL(test_level)
	QDEL_NULL(stack)
	QDEL_NULL(dimensions)
	labels = null
	return ..()

/proc/check_position_lookup_lifecycle(turf/west)
	var/datum/position_lookup_fixture/fixture = new
	var/runtimes = GLOB.total_runtimes
	var/previous_mode = GLOB.position_lookup_mode
	GLOB.position_lookup_mode = 2
	var/error_text
	try
		error_text = fixture.exercise(west)
	catch(var/exception/problem)
		error_text = "[problem.desc] ([problem.file]:[problem.line])"
	var/list/results = list("steps" = fixture.rows, "failures" = fixture.failures, "error" = error_text)
	qdel(fixture)
	GLOB.position_lookup_mode = previous_mode
	results["runtimes"] = GLOB.total_runtimes - runtimes
	return results

#if defined(UNIT_TESTS) || defined(SPACEMAN_DMM)
/datum/unit_test/voidcrew_position_lookup/Run()
	var/list/result = check_position_lookup_lifecycle(run_loc_floor_bottom_left)
	TEST_ASSERT_NULL(result["error"], "Fixture setup or cleanup failed")
	if(result["runtimes"])
		return TEST_FAIL("Lifecycle fixture raised a runtime")
	if(result["failures"])
		return TEST_FAIL("Unexpected position lookup: [json_encode(result["steps"])]")
#endif
