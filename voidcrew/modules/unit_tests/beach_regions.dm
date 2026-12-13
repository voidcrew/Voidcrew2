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

	// A bent shoulder and an unrelated rock touching it only diagonally.
	// Use a five-state sheet so this runs on the stock daemon too.
	var/datum/island_plan/plan = allocate(/datum/island_plan)
	var/datum/map_footprint/site = allocate(/datum/map_footprint)
	site.low_x = start.x
	site.low_y = start.y
	var/sheet = 'voidcrew/icons/beach_planet/base.dmi'
	var/list/runs = list(list(1, 1, 0, "1"), list(1, 4, 1, "1"), list(2, 1, 2, "111"))
	plan.mountains = list(list("sheet" = sheet, "plane" = GAME_PLANE, "layer" = 2.35, "runs" = runs))
	var/list/rocks = list()
	for(var/list/run as anything in runs)
		for(var/i in 0 to length(run[4]) - 1)
			var/turf/cell = locate(site.low_x + run[2] - 1 + i, site.low_y + run[1] - 1, start.z)
			rocks += cell.ChangeTurf(/turf/closed/massif)
	TEST_ASSERT(plan.draw_ranges(site, start.z, FALSE), "Could not paint the test range.")
	var/turf/rim = rocks[1]
	var/list/expected = list("2", "3", "4")
	for(var/image/group as anything in rim.overlays)
		for(var/image/piece as anything in group.overlays)
			if(piece.icon != sheet || piece.icon_state == "0")
				continue
			TEST_ASSERT(piece.icon_state in expected, "Unexpected slice [piece.icon_state] across the pass.")
			TEST_ASSERT_EQUAL(group.pixel_x + piece.pixel_x, (text2num(piece.icon_state) - 2) * world.icon_size, "Misaligned rock column.")
			TEST_ASSERT_EQUAL(group.pixel_y + piece.pixel_y, world.icon_size, "Misaligned rock row.")
			TEST_ASSERT_EQUAL(piece.mouse_opacity, MOUSE_OPACITY_TRANSPARENT, "Projected rock intercepts clicks.")
			expected -= piece.icon_state
	TEST_ASSERT_EQUAL(length(expected), 0, "Missing rock around the bend.")
	for(var/turf/cell as anything in rocks)
		cell.ChangeTurf(/turf/open/floor/iron)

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

/// Exercise both loaders' shared object and painting hooks even without the 64-bit island library.
/datum/unit_test/beach_cave_arch/Run()
	var/turf/start = run_loc_floor_bottom_left
	var/datum/map_footprint/footprint = allocate(/datum/map_footprint)
	var/datum/ground_painting/painting = allocate(/datum/ground_painting, footprint, start.z, start.x - 1, start.y - 1, 7)
	var/datum/worldgen_v2/tidal/generator = allocate(/datum/worldgen_v2/tidal)
	// Two pairs in reverse order, a gap, a single and a surface mouth.
	for(var/x in list(4, 3, 6, 2, 1, 7))
		var/turf/spot = locate(start.x + x - 1, start.y, start.z)
		var/list/entry = list(x, x == 7 ? "in" : "out")
		var/obj/built = generator.build_entry(entry, spot)
		generator.note_entry(entry, spot, built, x == 7 ? 1 : 2, painting)
	painting.watch()

	var/list/expected = list("west", "east", "west", "east", null, "single", null)
	var/sheet = 'voidcrew/icons/beach_planet/cave_arch.dmi'
	var/list/states = icon_states(sheet)
	for(var/x in 1 to 7)
		for(var/y in 0 to 1)
			var/turf/spot = locate(start.x + x - 1, start.y + y, start.z)
			var/side = y ? null : expected[x]
			var/list/missing = side ? list("floor_[side]", "shoulder_[side]", "crown_[side]") : list()
			var/obj/effect/tidal_cave_exit/exit = locate() in spot
			TEST_ASSERT_EQUAL(!!exit, !!side, "Wrong exit placement at [x],[y].")
			for(var/atom/anchor as anything in spot.contents + list(spot))
				for(var/mutable_appearance/piece as anything in anchor.overlays)
					if(piece.icon != sheet)
						continue
					TEST_ASSERT(exit && anchor == exit, "Arch off its exit at [x],[y].")
					TEST_ASSERT((piece.icon_state in states) && (piece.icon_state in missing), "Unexpected arch piece [piece.icon_state] at [x],[y].")
					TEST_ASSERT_EQUAL(piece.mouse_opacity, MOUSE_OPACITY_TRANSPARENT, "Arch intercepts clicks.")
					TEST_ASSERT(piece.appearance_flags & RESET_ALPHA, "Arch inherits the invisible exit's alpha.")
					missing -= piece.icon_state
			TEST_ASSERT(!length(missing), "Missing arch pieces at [x],[y]: [jointext(missing, ", ")].")
