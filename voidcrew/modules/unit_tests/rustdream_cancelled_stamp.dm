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
