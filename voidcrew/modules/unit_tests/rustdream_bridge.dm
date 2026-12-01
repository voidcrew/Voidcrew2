/// Find stray raw calls with: rg -n 'RD_CALL\(' -g '*.dm' -g '!voidcrew/modules/rustdream/**' -g '!voidcrew/_DEFINES/rustdream.dm'
/datum/unit_test/rustdream_bridge/Run()
	var/list/disabled = CONFIG_GET(str_list/rustdream_disable)
	var/expected = text2num(world.GetConfig("env", "RUSTDREAM_API")) && !("all" in disabled) ? 1 : 0
	// An explicit expectation also catches an engine which fails to advertise itself.
	var/override = world.GetConfig("env", "RUSTDREAM_TEST_API")
	if(!isnull(override))
		expected = text2num(override)
	if(rd_api() != expected || rd_api() != expected)
		return TEST_FAIL("Expected bridge API [expected], received [rd_api()].")
	if(!expected)
		if(rd_has("planet") || rd_has("job") || rd_job_wait(0) != RD_JOB_FAILED || !rd_job_done(0))
			TEST_FAIL("Disabled bridge exposed a system or a pending job.")
		return
	if(rd_has("core") != !("core" in disabled) || rd_has("unknown-test-system") || rd_has("core", 16777215))
		TEST_FAIL("Capability or minimum version check failed.")
