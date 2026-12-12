/// A ruin stamp cancelled by a teardown stops initializing part way. Its held smoothers must be
/// dropped, not released onto turfs whose smoothing groups were never parsed ("bad index").
/datum/unit_test/rd_cancelled_stamp_smoothing

/datum/unit_test/rd_cancelled_stamp_smoothing/Run()
	var/turf/corner = get_step(run_loc_floor_bottom_left, NORTHEAST)
	var/turf/beside = get_step(corner, EAST)
	var/turf/above = get_step(corner, NORTH)
	var/beside_type = beside.type
	var/above_type = above.type
	beside = beside.ChangeTurf(/turf/closed/wall)
	above = above.ChangeTurf(/turf/closed/wall)
	SSicon_smooth.remove_from_queues(beside)
	SSicon_smooth.remove_from_queues(above)

	var/datum/rd_planet_plan/plan = allocate(/datum/rd_planet_plan)
	plan.ruin_smoothing = list()

	// A finished stamp still hands its held smoothers back to the queue.
	var/datum/rd_template_load/finished = allocate(/datum/rd_template_load, null)
	plan.hold_stamp_smoothing(finished, corner, 1, 1)
	hold(beside, finished)
	plan.release_stamp_smoothing(finished)
	TEST_ASSERT(beside in SSicon_smooth.smooth_queue, "A finished stamp did not release its held smoother.")
	SSicon_smooth.remove_from_queues(beside)

	// A cancelled one keeps neither the smoother it deferred nor one still waiting in the queue.
	var/datum/rd_template_load/cancelled = allocate(/datum/rd_template_load, null)
	plan.hold_stamp_smoothing(cancelled, corner, 1, 1)
	hold(beside, cancelled)
	QUEUE_SMOOTH(above)
	plan.cancel_ruins = TRUE
	plan.release_stamp_smoothing(cancelled)
	var/beside_queued = (beside in SSicon_smooth.smooth_queue) || (beside.smoothing_flags & SMOOTH_QUEUED)
	var/above_queued = (above in SSicon_smooth.smooth_queue) || (above.smoothing_flags & SMOOTH_QUEUED)
	var/still_deferred = !isnull(SSicon_smooth.deferred_by_source[cancelled])
	SSicon_smooth.remove_from_queues(beside)
	SSicon_smooth.remove_from_queues(above)
	SSicon_smooth.deferred_by_source -= cancelled
	beside.ChangeTurf(beside_type)
	above.ChangeTurf(above_type)
	TEST_ASSERT(!beside_queued, "A cancelled stamp released the smoother it held.")
	TEST_ASSERT(!above_queued, "A smoother beside a cancelled stamp stayed queued.")
	TEST_ASSERT(!still_deferred, "A cancelled stamp kept its deferred smoothers.")

/// What SSicon_smooth.fire does with a smoother inside a held stamp.
/datum/unit_test/rd_cancelled_stamp_smoothing/proc/hold(atom/smoother, datum/rd_template_load/load)
	smoother.smoothing_flags |= SMOOTH_QUEUED
	LAZYADD(SSicon_smooth.deferred_by_source[load], smoother)

/// The atoms a cancelled stamp never initialized stay on the map until the teardown deletes them,
/// one at a time over many ticks, each deletion queueing its neighbours. A smoother that runs beside
/// one in that time must not read its unparsed smoothing groups ("bad index" in bitmask_smooth).
/datum/unit_test/rd_cancelled_stamp_raw_neighbour

/datum/unit_test/rd_cancelled_stamp_raw_neighbour/Run()
	var/turf/corner = get_step(run_loc_floor_bottom_left, NORTHEAST)
	var/turf/beside = get_step(corner, EAST)
	var/obj/structure/table/ready = allocate(/obj/structure/table, beside)
	// What a refused initializer leaves behind: built by the map loader, never initialized.
	var/loader = REF(src)
	SSatoms.map_loader_begin(loader)
	var/obj/structure/table/raw = new(corner)
	SSatoms.map_loader_stop(loader)
	allocated += raw
	TEST_ASSERT(!(raw.flags_1 & INITIALIZED_1) && istext(raw.smoothing_groups), "The stand-in table was initialized; this case needs one that was not.")

	var/datum/rd_planet_plan/plan = allocate(/datum/rd_planet_plan)
	plan.ruin_smoothing = list()
	var/datum/rd_template_load/cancelled = allocate(/datum/rd_template_load, null)
	plan.hold_stamp_smoothing(cancelled, corner, 1, 1)
	plan.cancel_ruins = TRUE
	plan.release_stamp_smoothing(cancelled)

	TEST_ASSERT(isnull(raw.smoothing_groups) && isnull(raw.canSmoothWith), "A cancelled stamp left unparsed smoothing groups on an atom it never initialized.")
	TEST_ASSERT(!(raw.smoothing_flags & (USES_SMOOTHING|SMOOTH_QUEUED)), "An atom a cancelled stamp never initialized can still be queued for smoothing.")
	TEST_ASSERT(!(ready.smoothing_flags & SMOOTH_QUEUED), "A smoother beside a cancelled stamp stayed queued.")
	// What the teardown does next: something beside the stamp is queued and smoothed.
	QUEUE_SMOOTH_NEIGHBORS(raw)
	TEST_ASSERT(!(raw in SSicon_smooth.smooth_queue), "An atom a cancelled stamp never initialized was queued for smoothing.")
	SSicon_smooth.remove_from_queues(ready)
	ready.smooth_icon()
	TEST_ASSERT(!(ready.smoothing_junction & WEST), "A table joined a neighbour that never initialized.")

/// Inspect the receipt from inside Initialize while the private drain pacer is active.
/obj/effect/rd_test_stamp_observer
	var/datum/rd_planet_plan/expected_plan
	var/saw_cancelled_yard = FALSE

/obj/effect/rd_test_stamp_observer/Initialize(mapload)
	. = ..()
	var/datum/rd_template_load/receipt = SSatoms.rd_init_batches[SSatoms.get_initialized_source()]
	saw_cancelled_yard = receipt?.budget == expected_plan && expected_plan?.active_ruin && !expected_plan.check_budget()

/// Cancelling a ruin stamp after atoms have been constructed under INITIALIZATION_INSSATOMS
/// must still initialize every placed atom before teardown can qdel them (matching stock's
/// mapload invariant), without running LateInitialize on the cancelled stamp.
/datum/unit_test/rd_cancelled_stamp_initializes_atoms

/datum/unit_test/rd_cancelled_stamp_initializes_atoms/Run()
	var/turf/corner = get_step(run_loc_floor_bottom_left, NORTHEAST)
	var/turf/next_tile = get_step(corner, EAST)
	TEST_ASSERT(isturf(corner) && isturf(next_tile), "Test area too small for cancelled stamp init test")

	var/loader = REF(src)
	SSatoms.map_loader_begin(loader)
	var/obj/machinery/atmospherics/components/unary/vent_pump/vent = new(corner)
	var/obj/machinery/jukebox/jukebox = new(corner)
	var/obj/effect/rd_test_stamp_observer/observer = new(corner)
	var/mob/living/basic/mouse/critter = new(next_tile)
	SSatoms.map_loader_stop(loader)
	allocated += list(vent, jukebox, critter, observer)
	TEST_ASSERT(!(vent.flags_1 & INITIALIZED_1), "Fixture vent was initialized prematurely")
	TEST_ASSERT(!(jukebox.flags_1 & INITIALIZED_1), "Fixture jukebox was initialized prematurely")
	TEST_ASSERT(!(critter.flags_1 & INITIALIZED_1) && ispath(critter.ai_controller), "Fixture mob did not start with uninitialized ai_controller path")

	var/datum/rd_planet_plan/plan = allocate(/datum/rd_planet_plan)
	plan.cancel_ruins = TRUE
	plan.active_ruin = allocate(/datum/rd_ruin_site/test_urgent_failure, null, corner, list(), 1)
	observer.expected_plan = plan
	var/datum/map_template/tmpl = allocate(/datum/map_template)
	var/datum/rd_template_load/receipt = allocate(/datum/rd_template_load, null)
	var/list/bounds = list(
		min(corner.x, next_tile.x),
		min(corner.y, next_tile.y),
		corner.z,
		max(corner.x, next_tile.x),
		max(corner.y, next_tile.y),
		corner.z,
	)

	// Path 1: pre-CreateAtoms cancellation drain initializes all placed atoms cleanly.
	tmpl.rd_finish_cancelled_stamp_init(bounds, plan, receipt)
	TEST_ASSERT(observer.saw_cancelled_yard, "A drain initializer lost its original receipt or resumed normal work on the cancelled yard")
	TEST_ASSERT(!receipt.init_pacer, "A completed drain kept its scheduler")
	TEST_ASSERT(vent.flags_1 & INITIALIZED_1, "Cancelled stamp left vent uninitialized")
	TEST_ASSERT(jukebox.flags_1 & INITIALIZED_1, "Cancelled stamp left jukebox uninitialized")
	TEST_ASSERT((critter.flags_1 & INITIALIZED_1) && istype(critter.ai_controller, /datum/ai_controller), "Cancelled stamp left mob ai_controller uninitialized")

	// Path 2: mid-CreateAtoms cancellation drain finishes remaining atoms in the batch.
	SSatoms.map_loader_begin(loader)
	var/obj/machinery/atmospherics/components/unary/vent_pump/second_vent = new(corner)
	var/mob/living/basic/mouse/second_critter = new(next_tile)
	SSatoms.map_loader_stop(loader)
	allocated += list(second_vent, second_critter)
	// Force a budget yield before the second atom while cancel_ruins is already TRUE.
	plan.active_ruin = null
	plan.turn_tick = world.time
	plan.turn_end_ms = 0
	var/datum/rd_template_load/second_receipt = allocate(/datum/rd_template_load, null)
	SSatoms.InitializeAtoms(list(second_vent, second_critter), rd_budget = plan, rd_receipt = second_receipt)
	TEST_ASSERT(second_vent.flags_1 & INITIALIZED_1, "Cancelled CreateAtoms left vent uninitialized")
	TEST_ASSERT((second_critter.flags_1 & INITIALIZED_1) && istype(second_critter.ai_controller, /datum/ai_controller), "Cancelled CreateAtoms left mob uninitialized")

	// Teardown deletes every initialized atom cleanly without nullify_node, bad del, or unlisten_all runtimes.
	qdel(vent)
	qdel(jukebox)
	qdel(critter)
	qdel(second_vent)
	qdel(second_critter)

/// Helper site whose yard records whether release() ran.
/datum/rd_ruin_site/test_urgent_failure
	var/released = FALSE

/datum/rd_ruin_site/test_urgent_failure/Destroy()
	ruin = null
	corner = null
	row = null
	return ..()

/datum/rd_ruin_site/test_urgent_failure/release()
	released = TRUE

/datum/rd_ruin_site/test_urgent_failure/collect_guard_views()
	return list()

/datum/rd_ruin_site/test_urgent_failure/nearest_guard_view(list/views)
	return 100

/datum/rd_ruin_site/test_urgent_failure/display_blocked()
	return FALSE

/// Helper plan whose urgent stamp fails once while the outer planet remains loaded.
/datum/rd_planet_plan/test_urgent_failure
	var/datum/rd_ruin_site/failing_site
	var/list/stamped_sites = list()

/datum/rd_planet_plan/test_urgent_failure/Destroy()
	failing_site = null
	active_ruin = null
	urgent_ruin = null
	pending_ruins = null
	stamped_sites = null
	return ..()

/datum/rd_planet_plan/test_urgent_failure/stamp_guarded_ruin(datum/rd_ruin_site/placement)
	if(placement == failing_site)
		return FALSE
	stamped_sites += placement
	placement.release()
	pending_ruins -= placement
	return TRUE

/// A failed urgent ruin on a planet that is staying loaded must NOT trip cancel_ruins:
/// it must release only the failed yard and let the interrupted outer stamp continue.
/datum/unit_test/rd_failed_urgent_ruin_keeps_planet_healthy

/datum/unit_test/rd_failed_urgent_ruin_keeps_planet_healthy/Run()
	var/turf/origin = run_loc_floor_bottom_left
	var/datum/map_template/ruin/dummy = allocate(/datum/map_template/ruin)
	dummy.name = "test ruin"
	var/datum/rd_ruin_site/test_urgent_failure/outer_site = allocate(/datum/rd_ruin_site/test_urgent_failure, dummy, origin, null, 1)
	var/datum/rd_ruin_site/test_urgent_failure/urgent_site = allocate(/datum/rd_ruin_site/test_urgent_failure, dummy, origin, null, 2)
	var/datum/rd_planet_plan/test_urgent_failure/plan = allocate(/datum/rd_planet_plan/test_urgent_failure)
	plan.failing_site = urgent_site
	plan.pending_ruins = list(outer_site, urgent_site)
	plan.active_ruin = outer_site
	plan.urgent_ruin = urgent_site

	TEST_ASSERT(plan.check_ruin_turn(), "Failed urgent ruin aborted the interrupted outer stamp on a staying-loaded planet")
	TEST_ASSERT(!plan.cancel_ruins, "Failed urgent ruin permanently set cancel_ruins on a staying-loaded planet")
	TEST_ASSERT(urgent_site.released, "Failed urgent ruin kept its yard closed")
	TEST_ASSERT(!(urgent_site in plan.pending_ruins), "Failed urgent ruin remained in pending_ruins")
	TEST_ASSERT(outer_site in plan.pending_ruins, "Outer pending ruin was dropped when only the urgent ruin failed")

/// A cancelled build answers FALSE at once, but generators that ignore the answer keep working.
/// What they have left must still spread over ticks instead of running as one freeze.
/datum/unit_test/rd_cancelled_build_keeps_yielding

/datum/unit_test/rd_cancelled_build_keeps_yielding/Run()
	var/datum/rd_planet_plan/plan = allocate(/datum/rd_planet_plan)
	plan.cancel_ruins = TRUE
	sleep(world.tick_lag)
	var/tick = world.time
	TEST_ASSERT(!plan.check_budget() && !plan.yield_budget(), "A cancelled build was told to carry on")
	TEST_ASSERT_EQUAL(world.time, tick, "A cancelled build with time left in the tick could not stop at once")

	// Six ticks' worth of steps, each a fifth of a tick, from a caller that never looks at the answer.
	var/ticks = 1
	var/run = 0
	var/longest_run = 0
	for(var/step in 1 to 30)
		var/busy_until = TICK_USAGE_REAL + 20
		while(TICK_USAGE_REAL < busy_until)
			continue
		run++
		longest_run = max(longest_run, run)
		SSovermap.worldgen_yield(plan)
		if(world.time != tick)
			tick = world.time
			ticks++
			run = 0
	TEST_ASSERT(ticks >= 6, "A cancelled build spread six ticks of leftover work over [ticks]")
	TEST_ASSERT(longest_run <= 5, "A cancelled build ran [longest_run] steps in a row without giving up the tick")
	TEST_ASSERT(!(plan in Master.rd_playing_queue) && !(plan in Master.rd_budget_waiters), "A cancelled build kept a place in the build queue")
