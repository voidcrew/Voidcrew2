/**
 * A hostile simple animal that has gone AI_IDLE must be able to wake back up.
 *
 * SSnpcpool only ticks GLOB.simple_animals[AI_ON], and a hostile with no target idles
 * itself out of that list on its first tick. Upstream deleted the subsystem that walked
 * the idle list (tg #82469), which silently made AI_IDLE permanent - every mapped hermit
 * in the wasteland ruins loaded, idled, and then ignored players for the rest of the
 * round. (Hermits are human NPCs now; the polar bear stands in as a mapped hostile.) SSidlenpcpool + consider_wakeup() (voidcrew/controllers/subsystem/idle_npc_wakeup.dm)
 * restore the wakeup; this guards it against being dropped in an upstream merge.
 */
/datum/unit_test/voidcrew_simple_mob_wakeup

/datum/unit_test/voidcrew_simple_mob_wakeup/Run()
	var/mob/living/simple_animal/hostile/asteroid/polarbear/hermit = allocate(/mob/living/simple_animal/hostile/asteroid/polarbear)
	var/turf/hermit_turf = get_turf(hermit)
	TEST_ASSERT(hermit_turf, "the test hermit was allocated without a turf")

	// The state handle_automated_action() leaves a hostile in when it finds nothing to fight.
	hermit.toggle_ai(AI_IDLE)
	TEST_ASSERT_EQUAL(hermit.AIStatus, AI_IDLE, "toggle_ai(AI_IDLE) did not take")

	// No living clients on the z-level: staying asleep is the whole point of the idle state.
	hermit.consider_wakeup()
	TEST_ASSERT_EQUAL(hermit.AIStatus, AI_IDLE, "an idle hostile woke up with nobody on its z-level")

	// Now put someone it wants to kill in front of it. Both mobs are allocated onto
	// run_loc_floor_bottom_left, so this is well inside the bear's vision_range of 2.
	var/mob/living/carbon/human/consistent/victim = allocate(/mob/living/carbon/human/consistent)
	SSmobs.clients_by_zlevel[hermit_turf.z] += victim
	hermit.consider_wakeup()
	SSmobs.clients_by_zlevel[hermit_turf.z] -= victim

	TEST_ASSERT_EQUAL(hermit.AIStatus, AI_ON, "an idle hostile failed to wake up for a valid target standing on top of it")
	TEST_ASSERT_EQUAL(hermit.target, victim, "the woken hostile did not take the only valid target as its target")

/// A target field keeps its arrival callbacks and its full starting area.
/datum/unit_test/voidcrew_ai_target_field_signals/Run()
	var/mob/living/basic/mouse/pawn = allocate(/mob/living/basic/mouse)
	var/turf/center = get_turf(pawn)
	var/turf/edge = get_step(get_step(center, EAST), EAST)
	var/datum/ai_behavior/find_potential_targets/behavior = GET_AI_BEHAVIOR(/datum/ai_behavior/find_potential_targets)
	var/previous_setting = GLOB.optimize_signal_updates
	for(var/enabled in list(FALSE, TRUE))
		GLOB.optimize_signal_updates = enabled
		var/datum/proximity_monitor/advanced/ai_target_tracking/field = allocate(/datum/proximity_monitor/advanced/ai_target_tracking, pawn, 2, TRUE, behavior, pawn.ai_controller, BB_BASIC_MOB_CURRENT_TARGET, BB_TARGETING_STRATEGY, BB_BASIC_MOB_CURRENT_TARGET_HIDING_LOCATION)
		var/datum/proximity_monitor/ordinary = allocate(/datum/proximity_monitor, pawn, 2)
		GLOB.optimize_signal_updates = previous_setting

		TEST_ASSERT(center in field.field_turfs, "Target monitor lost its initial center")
		TEST_ASSERT(edge in field.edge_turfs, "Target monitor lost its initial edge")
		TEST_ASSERT(!field.first_build, "Target monitor still suppresses discoveries after its first build")
		for(var/turf/tile as anything in list(center, edge))
			var/list/callbacks = field._signal_procs[tile]
			TEST_ASSERT_EQUAL(callbacks[COMSIG_ATOM_ENTERED], TYPE_PROC_REF(/datum/proximity_monitor, on_entered), "Missing arrival callback")
			TEST_ASSERT_EQUAL(callbacks[COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON], TYPE_PROC_REF(/datum/proximity_monitor, on_initialized), "Missing initialization callback")
			TEST_ASSERT_EQUAL(!!callbacks[COMSIG_ATOM_EXITED], !enabled, "Unexpected exit subscription")
			TEST_ASSERT(ordinary._signal_procs[tile][COMSIG_ATOM_EXITED], "A different proximity monitor lost its exit hook")
			var/list/listeners = tile._listen_lookup[COMSIG_ATOM_ENTERED]
			TEST_ASSERT(listeners.Find(field) && listeners.Find(field) < listeners.Find(ordinary), "Arrival callback order changed")

		field.set_range(0)
		TEST_ASSERT_NULL(field._signal_procs[edge], "A resized monitor still watches its previous edge")
		TEST_ASSERT_EQUAL(!!field._signal_procs[center][COMSIG_ATOM_EXITED], !enabled, "Resizing changed the monitor's signal selection")
		qdel(field)
		qdel(ordinary)

/datum/targeting_strategy/basic/test_ignore_sight
	ignore_sight = TRUE

/// Moving a tracked mob into sight of a target destroys the target field during
/// COMSIG_MOVABLE_MOVED; the queued connect_range callback must not call
/// parent.RegisterSignal() after its parent has already been destroyed.
/datum/unit_test/voidcrew_connect_range_destroyed_on_move/Run()
	var/turf/start = run_loc_floor_bottom_left
	var/turf/step_east = get_step(start, EAST)
	var/turf/target_turf = get_step(get_step(step_east, EAST), EAST)
	TEST_ASSERT(isturf(step_east) && isturf(target_turf), "Test area too small for connect_range movement test")

	var/mob/living/basic/carp/pawn = allocate(/mob/living/basic/carp, start)
	var/mob/living/carbon/human/consistent/victim = allocate(/mob/living/carbon/human/consistent, target_turf)
	TEST_ASSERT_NOTNULL(pawn.ai_controller, "Carp pawn missing ai_controller")
	TEST_ASSERT(!QDELETED(victim), "Victim failed to allocate")

	var/datum/ai_behavior/find_potential_targets/behavior = GET_AI_BEHAVIOR(/datum/ai_behavior/find_potential_targets)
	pawn.ai_controller.set_blackboard_key(BB_TARGETING_STRATEGY, /datum/targeting_strategy/basic/test_ignore_sight)
	pawn.ai_controller.set_blackboard_key(BB_TARGET_MINIMUM_STAT, UNCONSCIOUS)
	var/datum/proximity_monitor/advanced/ai_target_tracking/field = allocate(
		/datum/proximity_monitor/advanced/ai_target_tracking,
		pawn,
		2,
		TRUE,
		behavior,
		pawn.ai_controller,
		BB_BASIC_MOB_CURRENT_TARGET,
		BB_TARGETING_STRATEGY,
		BB_BASIC_MOB_CURRENT_TARGET_HIDING_LOCATION,
	)
	pawn.ai_controller.set_blackboard_key(BB_FIND_TARGETS_FIELD(behavior.type), field)

	// One tile east brings victim from distance 3 into edge_turfs at range=2, so
	// field.on_moved qdels field before connect_range.on_moved runs from the same
	// SendSignal snapshot.
	pawn.forceMove(step_east)
	TEST_ASSERT(QDELETED(field), "Target field did not self-delete after moving into sight of a target")
