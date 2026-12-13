// Planet test builds (compiled with -DPLANET_TEST): the chart holds only the planet under
// test, and it is built as soon as the server is up, so an observer can jump straight to it.

#ifdef PLANET_TEST

#ifdef PLANET_TEST_LARGE
// The test chart skips normal large-planet registration. Reserve the original
// bounds for other sites and expand before mapping initializes any levels.
/datum/controller/master/OnConfigLoad()
	CONFIG_SET(flag/enable_stacked_planets, TRUE)
	if(SSmapping.rd_enable_large_planet())
		world.maxx = PLANET_LARGE_SIZE
		world.maxy = PLANET_LARGE_SIZE
	return ..()
#endif

/datum/controller/subsystem/overmap/proc/setup_test_planet()
	var/obj/structure/overmap/planet/planet = spawn_dynamic_planet(/obj/structure/overmap/planet/beach, 1, ZONE_GREEN)
	if(!planet)
		log_mapping("PLANET_TEST: no room on the chart for the test planet")
		return
	planet.preserve_level = TRUE
	// After init, once atoms, air and lighting are running.
	addtimer(CALLBACK(planet, TYPE_PROC_REF(/obj/structure/overmap, start_level_load)), 1 SECONDS)

#endif
