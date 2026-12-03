/// A successful transfer fills the caller's moved_atoms and keeps takeoff's ordinary null return.
/obj/docking_port/mobile/proc/rd_transfer_hull(list/old_turfs, list/new_turfs, list/moved_atoms, movement_direction, obj/docking_port/stationary/old_dock, area/fallback_area)
	// A runtime error returns the proc's current result. A previous row may already have moved.
	. = DOCKING_BLOCKED
	var/list/receipt = RD_CALL("rd_hull_transfer")(old_turfs, new_turfs, moved_atoms, src, movement_force, movement_direction, old_dock, fallback_area)
	if(!islist(receipt) || receipt != moved_atoms)
		CRASH("Invalid native hull transfer receipt")
	return null

/// Called by the guarded physical transfer's LINDA update after its source passability check.
/proc/rd_hull_prune_air(turf/source, list/adjacent, list/directions)
	return RD_CALL("rd_hull_prune_air")(source, adjacent, directions)
