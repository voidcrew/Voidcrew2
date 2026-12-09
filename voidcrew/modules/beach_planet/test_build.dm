// Planet test builds (compiled with -DPLANET_TEST): the chart holds only the planet under
// test, and it is built as soon as the server is up, so an observer can jump straight to it.

#ifdef PLANET_TEST

/datum/controller/subsystem/overmap/proc/setup_test_planet()
	var/obj/structure/overmap/planet/planet = spawn_dynamic_planet(/obj/structure/overmap/planet/beach, 1, ZONE_GREEN)
	if(!planet)
		log_mapping("PLANET_TEST: no room on the chart for the test planet")
		return
	planet.preserve_level = TRUE
	// After init, once atoms, air and lighting are running.
	addtimer(CALLBACK(planet, TYPE_PROC_REF(/obj/structure/overmap, start_level_load)), 1 SECONDS)

#endif
