/// When a level's neighbours change, only turfs with light links of their own are refreshed, and the engine lists
/// them. The list has to hold every turf the refresh would act on, on every level, and nothing without a sign of one.
/datum/unit_test/rd_light_link_turfs
	var/turf/linked
	var/turf/reserved
	var/turf/traited
	var/turf/clear
	var/turf/swapped
	var/swapped_type

/datum/unit_test/rd_light_link_turfs/Run()
	if(!rd_has("region_turfs_with"))
		return
	var/turf/corner = run_loc_floor_bottom_left
	linked = locate(corner.x, corner.y, corner.z)
	linked.rd_explicit_light_links = TRUE
	reserved = locate(corner.x + 1, corner.y, corner.z)
	reserved.turf_flags |= RESERVATION_TURF
	traited = locate(corner.x + 2, corner.y, corner.z)
	ADD_TRAIT(traited, TRAIT_GENERIC, TRAIT_SOURCE_UNIT_TESTS)
	clear = locate(corner.x + 3, corner.y, corner.z)
	clear.rd_see_through = TRUE
	swapped = locate(corner.x + 4, corner.y, corner.z)
	swapped_type = swapped.type
	swapped = swapped.ChangeTurf(/turf/open/misc/asteroid/sand/beach/rd_see_through_window_fixture)

	var/list/near = rd_turfs_with_links(corner.z, corner.y, 1)
	for(var/turf/tile as anything in list(linked, reserved, traited, clear, swapped))
		TEST_ASSERT(tile in near, "the turf at [tile.x],[tile.y] was marked and not listed")

	for(var/z in 1 to world.maxz)
		for(var/low_y in 1 to world.maxy step 40)
			CHECK_TICK
			var/height = min(40, world.maxy - low_y + 1)
			var/list/listed = list()
			for(var/turf/tile as anything in rd_turfs_with_links(z, low_y, height))
				listed[tile] = TRUE
				if(!tile.rd_explicit_light_links && !(tile.turf_flags & RESERVATION_TURF) && !tile.rd_see_through && !length(tile._status_traits))
					return TEST_FAIL("[tile.type] at [tile.x],[tile.y],[z] was listed with nothing to refresh")
			for(var/turf/tile as anything in block(1, low_y, z, world.maxx, low_y + height - 1, z))
				if((tile.rd_explicit_light_links || (tile.turf_flags & RESERVATION_TURF) || istransparentturf(tile)) && !listed[tile])
					return TEST_FAIL("[tile.type] at [tile.x],[tile.y],[z] has links to refresh and was not listed")

/datum/unit_test/rd_light_link_turfs/Destroy()
	linked?.rd_explicit_light_links = FALSE
	reserved?.turf_flags &= ~RESERVATION_TURF
	if(traited)
		REMOVE_TRAIT(traited, TRAIT_GENERIC, TRAIT_SOURCE_UNIT_TESTS)
	clear?.rd_see_through = FALSE
	swapped?.ChangeTurf(swapped_type)
	linked = null
	reserved = null
	traited = null
	clear = null
	swapped = null
	return ..()
