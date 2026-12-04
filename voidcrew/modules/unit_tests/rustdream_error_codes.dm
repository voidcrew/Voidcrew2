/// The game reads engine error codes, not the wording of engine messages.
/datum/unit_test/rustdream_error_codes

/datum/unit_test/rustdream_error_codes/Run()
	var/list/cases = list(
		"rustdream: rd_level_release: \[RD_E_RECT_MOVABLE\] rectangle contains a movable" = RD_ERR_RECT_MOVABLE,
		"\[RD_E_RUINS_ISOLATE\] reserved ruins isolate open space from level links: seed=4" = RD_ERR_RUINS_ISOLATE,
		"stage 2: \[RD_E_RUINS_ISOLATE\] anything at all" = RD_ERR_RUINS_ISOLATE,
		"rectangle contains a movable" = null,
		"reserved ruins isolate open space from level links" = null,
		"\[RD_E_lower\] not a code" = null,
	)
	for(var/message in cases)
		var/code = rd_error_code(message)
		if(code != cases[message])
			TEST_FAIL("rd_error_code(\"[message]\") returned [code || "null"], expected [cases[message] || "null"].")
	if(!isnull(rd_error_code(null)) || !isnull(rd_error_code(5)))
		TEST_FAIL("rd_error_code must ignore non-text values.")

	// A ruin-layout refusal is retried only for an above-slot stack and only when coded.
	var/datum/rd_planet_plan/plan = allocate(/datum/rd_planet_plan)
	plan.stack_levels = 3
	plan.size = MAP_SLOT_SIDE + 1
	if(!plan.can_retry_worker("\[RD_E_RUINS_ISOLATE\] reserved ruins isolate open space from level links"))
		TEST_FAIL("A coded ruin-layout refusal must be retried.")
	if(plan.can_retry_worker("reserved ruins isolate open space from level links"))
		TEST_FAIL("An uncoded message must not be retried by its wording.")
	if(plan.can_retry_worker("\[RD_E_RECT_MOVABLE\] rectangle contains a movable"))
		TEST_FAIL("Only the ruin-layout code is retried with a new seed.")
