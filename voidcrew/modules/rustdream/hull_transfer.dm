/// A successful transfer fills the caller's moved_atoms and keeps takeoff's ordinary null return.
/obj/docking_port/mobile/proc/rd_transfer_hull(list/old_turfs, list/new_turfs, list/moved_atoms, movement_direction, obj/docking_port/stationary/old_dock, area/fallback_area)
	// A runtime error returns the proc's current result. A previous row may already have moved.
	. = DOCKING_BLOCKED
	var/list/receipt
	if(rd_has("hull_relocation"))
		receipt = RD_CALL("rd_hull_transfer")(old_turfs, new_turfs, moved_atoms, src, movement_force, movement_direction, old_dock, fallback_area, TRUE)
	else
		receipt = RD_CALL("rd_hull_transfer")(old_turfs, new_turfs, moved_atoms, src, movement_force, movement_direction, old_dock, fallback_area)
	if(!islist(receipt) || receipt != moved_atoms)
		CRASH("Invalid native hull transfer receipt")
	return null
