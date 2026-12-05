/**
 * # A landing's fauna is picked at once and built a few a tick
 *
 * SSplanet_mobs.fire() queues the planet's fauna instead of building the whole cap in one fire.
 * The budget is charged when the picks are made, every pick is built in order on its own turf,
 * and picks for a planet that emptied out before they were built are dropped.
 */
/datum/unit_test/voidcrew_planet_mobs_queued

/datum/unit_test/voidcrew_planet_mobs_queued/Run()
	var/datum/planet_mob_tracker/tracker = SSplanet_mobs.register_planet("queued fauna test tracker", run_loc_floor_bottom_left.z, null, 1) // ZONE_GREEN
	var/list/spots = list(run_loc_floor_bottom_left, get_step(run_loc_floor_bottom_left, EAST), get_step(run_loc_floor_bottom_left, NORTH))
	for(var/turf/spot as anything in spots)
		tracker.surface_spawn_turfs[spot] = /mob/living/basic/mouse
	tracker.mob_cap = length(spots)
	var/total_before = SSplanet_mobs.total_managed_mobs
	var/queued_before = length(SSplanet_mobs.spawn_queue)

	SSplanet_mobs.spawn_planet_mobs(tracker, queue = TRUE)
	TEST_ASSERT_EQUAL(tracker.spawned_count, 3, "The planet was not charged for its queued fauna")
	TEST_ASSERT_EQUAL(SSplanet_mobs.total_managed_mobs, total_before + 3, "The galaxy was not charged for queued fauna")
	TEST_ASSERT_EQUAL(length(SSplanet_mobs.spawn_queue), queued_before + 3, "The fauna was not queued")
	for(var/turf/spot as anything in spots)
		TEST_ASSERT_NULL(locate(/mob/living/basic/mouse) in spot, "Fauna was built before the queue ran")

	SSplanet_mobs.drain_spawn_queue(whole = TRUE)
	TEST_ASSERT_EQUAL(length(SSplanet_mobs.spawn_queue), 0, "The queue did not empty")
	for(var/turf/spot as anything in spots)
		var/mob/living/basic/mouse/built = locate() in spot
		TEST_ASSERT_NOTNULL(built, "No mouse was built on its picked turf")
		qdel(built)

	// A planet that emptied out before its fauna was built gets none of it.
	tracker.populated = FALSE
	SSplanet_mobs.spawn_for_tracker(tracker, 0, queue = TRUE)
	tracker.populated = FALSE
	SSplanet_mobs.drain_spawn_queue(whole = TRUE)
	for(var/turf/spot as anything in spots)
		TEST_ASSERT_NULL(locate(/mob/living/basic/mouse) in spot, "Fauna was built for a planet nobody is on")

	SSplanet_mobs.total_managed_mobs = total_before + tracker.spawned_count
	SSplanet_mobs.unregister_planet(tracker.name)
	SSplanet_mobs.total_managed_mobs = total_before
