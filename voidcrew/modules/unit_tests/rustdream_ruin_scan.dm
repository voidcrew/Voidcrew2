/// A planet building its far ruins puts a yard first when a player gets near it or tries to enter it. The distances
/// are measured once a tick, an attempt to enter counts at once, and they are the ones the movement guard uses.
/datum/unit_test/rd_ruin_scan

/datum/unit_test/rd_ruin_scan/Run()
	var/turf/origin = run_loc_floor_bottom_left
	var/z = origin.z
	var/datum/map_template/ruin/template = allocate(/datum/map_template/ruin)
	template.width = 6
	template.height = 4
	var/list/yards = list()
	for(var/list/corner as anything in list(list(5, 5), list(40, 5), list(5, 60), list(70, 70)))
		yards += allocate(/datum/rd_ruin_site, template, locate(corner[1], corner[2], z), null, length(yards) + 1)

	// Every side and corner of a yard, inside it, and views that reach it or fall short.
	for(var/datum/rd_ruin_site/yard as anything in yards)
		for(var/list/half as anything in list(list(0, 0), list(8, 8), list(11, 3)))
			for(var/x in 1 to 90 step 7)
				for(var/y in 1 to 90 step 7)
					var/turf/point = locate(x, y, z)
					var/expected = yard.distance(point, half[1], half[2])
					var/found = yard.nearest_guard_view(list(list(point, half[1], half[2])))
					if(found != expected)
						TEST_FAIL("yard at [yard.corner.x],[yard.corner.y] is [found] from a view at [x],[y] ([half[1]],[half[2]]), expected [expected]")
						return
	var/datum/rd_ruin_site/first = yards[1]
	var/datum/rd_ruin_site/second = yards[2]
	var/datum/rd_ruin_site/last = yards[4]
	TEST_ASSERT_EQUAL(first.nearest_guard_view(list()), INFINITY, "no views still gave a distance")

	var/datum/rd_planet_plan/plan = allocate(/datum/rd_planet_plan)
	plan.pending_ruins = yards.Copy()
	var/list/near_second = list(list(locate(40, 20, z), 8, 8), list(locate(20, 20, z), 0, 0))
	var/list/far_away = list(list(locate(45, 40, z), 0, 0))
	TEST_ASSERT_EQUAL(plan.find_urgent_ruin(near_second), second, "the yard nearest a view did not go first")
	plan.urgent_scan_tick = null
	TEST_ASSERT_NULL(plan.find_urgent_ruin(far_away), "a yard went first with nobody near it")
	// Later in the same tick: nothing is measured again, but an attempt to enter is seen.
	TEST_ASSERT_NULL(plan.find_urgent_ruin(near_second), "the yards were measured twice in one tick")
	last.ingress_requested = TRUE
	TEST_ASSERT_EQUAL(plan.find_urgent_ruin(far_away), last, "an attempt to enter a yard waited for the next tick")
	plan.urgent_scan_tick = null
	TEST_ASSERT_EQUAL(plan.find_urgent_ruin(near_second), last, "an attempt to enter did not beat a nearby view")
	plan.pending_ruins = null
