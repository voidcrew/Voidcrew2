/// Solid rock must remain closed even for forced arrivals and projected hulls.
/datum/unit_test/beach_regions/Run()
	var/turf/start = run_loc_floor_bottom_left
	var/turf/closed/massif/rock = get_step(start, NORTH).ChangeTurf(/turf/closed/massif)
	TEST_ASSERT(rock.density && rock.opacity && rock.blocks_air, "The range must block passage, vision and air.")
	TEST_ASSERT(!ismineralturf(rock), "The range must not expose a drillable ore wall.")
	var/obj/item/stack/sheet/iron/cargo = allocate(/obj/item/stack/sheet/iron, start)
	TEST_ASSERT(!do_teleport(cargo, rock, no_effects = TRUE, forced = TRUE), "Forced landing in rock succeeded.")
	TEST_ASSERT_EQUAL(cargo.loc, start, "The rock swallowed the cargo.")
	TEST_ASSERT(!(rock in get_teleport_turfs(start, 1)), "The range was offered as a scattered destination.")
	var/obj/machinery/computer/camera_advanced/shuttle_docker/survey/console = allocate(/obj/machinery/computer/camera_advanced/shuttle_docker/survey, start)
	TEST_ASSERT_EQUAL(console.checkLandingTurf(rock, list()), SHUTTLE_DOCKER_BLOCKED, "The survey accepted a mountain.")
	rock.ChangeTurf(/turf/open/floor/iron)
	for(var/turf/open/water/beach/path as anything in list(/turf/open/water/beach/tidal_channel, /turf/open/water/beach/tidal_flat, /turf/open/water/beach/saltpan_brine))
		TEST_ASSERT(!initial(path.density) && !initial(path.tidal_swim) && !initial(path.is_swimming_tile), "[path] must be wading water.")
	var/turf/open/sand = /turf/open/misc/asteroid/sand/beach/dense
	var/turf/open/slope = /turf/open/misc/asteroid/sand/beach/dense/slip
	TEST_ASSERT(initial(slope.slowdown) > initial(sand.slowdown), "The slip face must slow walkers.")

/// Exercise the actual atlas transfer when the optional native library is installed.
/datum/unit_test/beach_atlas/Run()
	if(!rd_api() || !fexists("planetgen64.dll"))
		return
	var/datum/island_plan/plan = allocate(/datum/island_plan)
	TEST_ASSERT(plan.draw_up(95, 123), "The regional island plan failed.")
	TEST_ASSERT_EQUAL(length(plan.mountains), 1, "Expected a fitted range.")
	var/list/ridge = plan.mountains[1]
	var/list/states = icon_states(ridge["sheet"])
	var/count = 0
	for(var/list/run as anything in ridge["runs"])
		TEST_ASSERT_EQUAL(run[3], count, "Gap in mountain slices.")
		count += length(run[4])
	TEST_ASSERT_EQUAL(length(states), count, "Every solid cell needs a state.")
	TEST_ASSERT(("0" in states) && ("[count - 1]" in states), "The first or last slice is missing.")
