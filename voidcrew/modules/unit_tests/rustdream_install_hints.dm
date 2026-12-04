/// Records the install hints its Initialize saw, and can fail part way like a broken initializer.
/turf/closed/rd_install_fixture
	name = "install fixture"

/turf/closed/rd_install_fixture/Initialize(mapload)
	. = ..()
	var/datum/unit_test/rd_install_hints/test = GLOB.current_test
	if(!istype(test))
		return
	test.seen_hints = rd_install
	if(test.fail_next)
		test.fail_next = FALSE
		CRASH("Expected install fixture failure")

/// An install that fails part way leaves no hint behind: the next turf on that coordinate initializes normally.
/datum/unit_test/rd_install_hints
	var/seen_hints = -1
	var/fail_next = FALSE

/datum/unit_test/rd_install_hints/Run()
	var/turf/corner = get_step(run_loc_floor_bottom_left, NORTHEAST)
	var/original_type = corner.type
	var/states = length(SSatoms.initialized_state)

	fail_next = TRUE
	var/failed = FALSE
	try
		rd_install_new_turf(CALLBACK(corner, TYPE_PROC_REF(/turf, ChangeTurf), /turf/closed/rd_install_fixture), RD_INSTALL_WORKER_ORE)
	catch(var/exception/error)
		failed = "[error]"
	var/failed_hints = seen_hints
	var/left_hints = corner.rd_install
	var/left_states = length(SSatoms.initialized_state)

	seen_hints = -1
	var/turf/next = corner.ChangeTurf(/turf/closed/rd_install_fixture)
	var/next_hints = seen_hints
	var/next_initialized = next.flags_1 & INITIALIZED_1
	corner.ChangeTurf(original_type)

	TEST_ASSERT(failed, "The fixture's initializer did not fail the install.")
	TEST_ASSERT_EQUAL(failed_hints, RD_INSTALL_WORKER_ORE, "The failing initializer did not see its install hint.")
	TEST_ASSERT_EQUAL(left_hints, NONE, "A failed install left its hint on the turf.")
	TEST_ASSERT_EQUAL(left_states, states, "A failed install left SSatoms holding new turfs.")
	TEST_ASSERT_EQUAL(next_hints, NONE, "The next turf on the coordinate initialized with a stale install hint.")
	TEST_ASSERT(next_initialized, "The next turf on the coordinate did not initialize.")
