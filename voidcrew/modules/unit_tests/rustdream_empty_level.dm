/// A level the last player left has every NPC controller off within a second, and one a player came back to keeps them.
/datum/unit_test/rustdream_empty_level/Run()
	if(!rd_feature_enabled("idle_empty_level"))
		return
	var/turf/place = run_loc_floor_bottom_left
	var/list/controllers = list()
	for(var/i in 1 to 60)
		var/mob/living/basic/mouse/mouse = allocate(/mob/living/basic/mouse, place)
		controllers += mouse.ai_controller
	for(var/datum/ai_controller/controller as anything in controllers)
		controller.set_ai_status(AI_STATUS_ON)
	TEST_ASSERT(rd_idle_empty_level(place.z), "A level with 60 controllers was not spread over ticks.")
	TEST_ASSERT_EQUAL(count_awake(controllers), 60, "Controllers were switched off in the tick the players left.")
	sleep(1 SECONDS)
	TEST_ASSERT_EQUAL(count_awake(controllers), 0, "Controllers are still awake a second after the last player left.")

	for(var/datum/ai_controller/controller as anything in controllers)
		controller.set_ai_status(AI_STATUS_ON)
	rd_idle_empty_level(place.z)
	var/datum/ai_controller/first = controllers[1]
	var/mob/living/visitor = first.pawn
	SSmobs.clients_by_zlevel[place.z] += visitor
	sleep(1 SECONDS)
	var/still_awake = count_awake(controllers)
	SSmobs.clients_by_zlevel[place.z] -= visitor
	TEST_ASSERT_EQUAL(still_awake, 60, "Controllers were switched off after a player came back.")

/datum/unit_test/rustdream_empty_level/proc/count_awake(list/controllers)
	. = 0
	for(var/datum/ai_controller/controller as anything in controllers)
		if(controller.ai_status && controller.ai_status != AI_STATUS_OFF)
			.++
