/// A single-level planet whose worker plan is declined is built by the DM generator, and the route log says so.
/datum/unit_test/rustdream_planet_fallback
	priority = TEST_LONGER
	var/obj/structure/overmap/planet/beach/target

/datum/unit_test/rustdream_planet_fallback/Destroy()
	if(!QDELETED(target))
		target.preserve_level = FALSE
		target.cancel_despawn_timer()
		if(target.mapzone || target.loaded)
			target.unload_level()
	target = null
	return ..()

/datum/unit_test/rustdream_planet_fallback/Run()
	if(!rd_has("planet", 2) || !rd_has("job"))
		if(world.GetConfig("env", "RUSTDREAM_TEST_PLANET") == "1")
			TEST_FAIL("The plan decline test requires the native planet bridge.")
		return
	target = allocate(/obj/structure/overmap/planet/beach, SSovermap.get_unused_overmap_square())
	target.preserve_level = FALSE
	target.cancel_despawn_timer()
	target.display_name = "rd fallback test [world.time] [rand(1, 1000000)]"
	// A real worker plan, then the decline rd_acquire_plan() takes when the worker returns nothing.
	var/datum/rd_planet_plan/plan = target.rd_prepare_plan()
	TEST_ASSERT_NOTNULL(plan, "Could not submit the beach worker plan.")
	rd_job_wait(plan.job)
	RD_CALL("rd_job_free")(plan.job)
	plan.job = 0
	var/load_error = target.load_level()
	if(load_error || !target.loaded)
		return TEST_FAIL("The declined landing did not load: [load_error]")
	if(target.rd_built || target.rd_native_ground || target.rd_build)
		return TEST_FAIL("A declined plan still built through the engine.")
	var/list/block_turfs = target.footprint?.get_block()
	var/generated = 0
	for(var/turf/tile as anything in block_turfs)
		if(tile.generating_biome)
			generated++
	if(generated * 2 < length(block_turfs))
		return TEST_FAIL("Only [generated] of [length(block_turfs)] tiles came from the DM generator.")
	var/log_text = file2text(GLOB.worldgen_log)
	if(!findtext(log_text, "RD-ROUTE planet [target.display_name] ([/datum/planet/beach]) built by the DM generator"))
		TEST_FAIL("The fall to the DM generator is missing from the route log.")
