/// Records the install hints its Initialize saw, and can warn part way like an ordinary initializer.
/turf/closed/rd_install_fixture
	name = "install fixture"

/turf/closed/rd_install_fixture/Initialize(mapload)
	. = ..()
	var/datum/unit_test/rd_install_hints/test = GLOB.current_test
	if(!istype(test))
		return
	test.seen_hints += rd_install
	if(test.warn_next)
		test.warn_next = FALSE
		test.warn_line = __LINE__ + 1
		stack_trace("Expected install fixture warning")
		test.continued_after_warning = TRUE

/// A warning inside one turf's Initialize ends only that warning: the rest of the turf and the
/// install go on, and no hint is left behind for the next turf on the coordinate.
/datum/unit_test/rd_install_hints
	var/list/seen_hints = list()
	var/warn_next = FALSE
	var/warn_line
	var/continued_after_warning = FALSE
	var/installs_done = 0

/// The runner counts every reported runtime. Excuse only the fixture's own warning.
/datum/unit_test/rd_install_hints/Fail(reason, file, line)
	if(findtext(reason, "Runtime in ") && findtext(file, "rustdream_install_hints.dm") && line == warn_line)
		GLOB.total_runtimes--
		return
	return ..()

/datum/unit_test/rd_install_hints/Run()
	var/turf/first = get_step(run_loc_floor_bottom_left, NORTHEAST)
	var/turf/second = get_step(first, EAST)
	var/first_type = first.type
	var/second_type = second.type
	var/states = length(SSatoms.initialized_state)

	warn_next = TRUE
	// Asynchronous so an install that unwinds cannot also end this test before its checks.
	INVOKE_ASYNC(src, PROC_REF(install_pair), first, second)
	var/list/install_hints = seen_hints.Copy()
	var/first_initialized = first.flags_1 & INITIALIZED_1
	var/second_initialized = second.flags_1 & INITIALIZED_1
	var/left_hints = first.rd_install | second.rd_install
	var/left_states = length(SSatoms.initialized_state)

	seen_hints = list()
	var/turf/next = first.ChangeTurf(/turf/closed/rd_install_fixture)
	var/list/next_hints = seen_hints.Copy()
	var/next_initialized = next.flags_1 & INITIALIZED_1
	first.ChangeTurf(first_type)
	second.ChangeTurf(second_type)

	TEST_ASSERT(continued_after_warning, "A warning ended the rest of the turf's Initialize.")
	TEST_ASSERT_EQUAL(installs_done, 2, "A warning in one turf's Initialize ended the install.")
	TEST_ASSERT(first_initialized && second_initialized, "An installed turf did not initialize.")
	TEST_ASSERT_EQUAL(json_encode(install_hints), json_encode(list(RD_INSTALL_WORKER_ORE, RD_INSTALL_WORKER_ORE)), "An initializer did not see its install hint.")
	TEST_ASSERT_EQUAL(left_hints, NONE, "An install left its hint on the turf.")
	TEST_ASSERT_EQUAL(left_states, states, "An install left SSatoms holding new turfs.")
	TEST_ASSERT_EQUAL(json_encode(next_hints), json_encode(list(NONE)), "The next turf on the coordinate initialized with a stale install hint.")
	TEST_ASSERT(next_initialized, "The next turf on the coordinate did not initialize.")

/datum/unit_test/rd_install_hints/proc/install_pair(turf/first, turf/second)
	rd_install_new_turf(CALLBACK(first, TYPE_PROC_REF(/turf, ChangeTurf), /turf/closed/rd_install_fixture), RD_INSTALL_WORKER_ORE)
	installs_done++
	rd_install_new_turf(CALLBACK(second, TYPE_PROC_REF(/turf, ChangeTurf), /turf/closed/rd_install_fixture), RD_INSTALL_WORKER_ORE)
	installs_done++
