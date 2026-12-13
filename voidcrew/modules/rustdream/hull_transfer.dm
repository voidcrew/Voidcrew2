/// World time until which an empty hull may be in two pieces. Renewed every tick while one is being moved.
GLOBAL_VAR_INIT(rd_hull_split_until, 0)

/// A successful transfer fills the caller's moved_atoms and keeps takeoff's ordinary null return.
/obj/docking_port/mobile/proc/rd_transfer_hull(list/old_turfs, list/new_turfs, list/moved_atoms, movement_direction, obj/docking_port/stationary/old_dock, area/fallback_area)
	// A runtime error returns the proc's current result. A previous row may already have moved.
	. = DOCKING_BLOCKED
	if(rd_moves_unseen(old_turfs, new_turfs))
		return rd_transfer_hull_unseen(old_turfs, new_turfs, moved_atoms, movement_direction, old_dock, fallback_area)
	var/list/receipt = RD_CALL("rd_hull_transfer")(old_turfs, new_turfs, moved_atoms, src, movement_force, movement_direction, old_dock, fallback_area)
	if(!islist(receipt) || receipt != moved_atoms)
		CRASH("Invalid native hull transfer receipt")
	return null

/// TRUE if no living player is aboard this hull or near either end of the move. "hull_unseen_move" in RUSTDREAM_DISABLE or rustdream_disable turns it off.
/obj/docking_port/mobile/proc/rd_moves_unseen(list/old_turfs, list/new_turfs)
	return FALSE

/obj/docking_port/mobile/voidcrew/rd_moves_unseen(list/old_turfs, list/new_turfs)
	if(landing_now || launching_now || !current_ship || !rd_feature_enabled("hull_unseen_move"))
		return FALSE
	return !length(current_ship.get_docking_ships()) && !rd_player_near(old_turfs) && !rd_player_near(new_turfs)

/**
 * Moves an empty hull a few tiles per tick, over about 0.3 s. In one go it stops the server for 0.2 s or more.
 * The port's own tile goes last: until then the hull counts as still at its old dock.
 * Until it is whole again the NPCs aboard stand still, air doesn't move and cables across the gap don't snap.
 */
/obj/docking_port/mobile/proc/rd_transfer_hull_unseen(list/old_turfs, list/new_turfs, list/moved_atoms, movement_direction, obj/docking_port/stationary/old_dock, area/fallback_area)
	. = DOCKING_BLOCKED
	var/turf/port_turf = loc
	var/list/rows = list()
	for(var/i in 1 to length(old_turfs))
		if(old_turfs[old_turfs[i]] && old_turfs[i] != port_turf)
			rows += i
	var/next_row = 1
	var/end_usage = TICK_USAGE_REAL + RD_HULL_MOVE_MS / world.tick_lag
	var/in_one_go = FALSE
	for(var/i in rows)
		var/turf/old_turf = old_turfs[i]
		for(var/mob/living/aboard in old_turf.get_all_contents())
			if(aboard.ai_controller && aboard.ai_controller.paused_until < world.time + 1 SECONDS)
				aboard.ai_controller.PauseAi(1 SECONDS)
	while(next_row <= length(rows))
		if(!in_one_go && TICK_USAGE_REAL >= end_usage)
			GLOB.rd_hull_split_until = world.time + 2 * world.tick_lag
			if(SSair.state == SS_IDLE)
				SSair.next_fire = max(SSair.next_fire, GLOB.rd_hull_split_until)
			sleep(world.tick_lag)
			if(QDELETED(src))
				return
			end_usage = TICK_USAGE_REAL + RD_HULL_MOVE_MS / world.tick_lag
			in_one_go = rd_player_on_hull(src)
		var/list/sources = list()
		var/list/targets = list()
		for(var/i in next_row to min(next_row + RD_HULL_MOVE_ROWS - 1, length(rows)))
			var/turf/old_turf = old_turfs[rows[i]]
			sources[old_turf] = old_turfs[old_turf]
			targets[new_turfs[rows[i]]] = NONE
		next_row += RD_HULL_MOVE_ROWS
		if(!rd_transfer_rows(sources, targets, moved_atoms, movement_direction, old_dock, fallback_area))
			return
	// The port's tile, and whatever walked back onto a tile that had already gone.
	var/list/last_sources = list()
	var/list/last_targets = list()
	for(var/i in 1 to length(old_turfs))
		var/turf/old_turf = old_turfs[i]
		var/flags = old_turf == port_turf ? old_turfs[old_turf] : (old_turfs[old_turf] & MOVE_CONTENTS)
		if(!flags)
			continue
		last_sources[old_turf] = flags
		last_targets[new_turfs[i]] = NONE
	if(!rd_transfer_rows(last_sources, last_targets, moved_atoms, movement_direction, old_dock, fallback_area))
		return
	return null

/// Moves some of a hull's tiles and adds what they carried to moved_atoms. FALSE if the engine refused them.
/obj/docking_port/mobile/proc/rd_transfer_rows(list/sources, list/targets, list/moved_atoms, movement_direction, obj/docking_port/stationary/old_dock, area/fallback_area)
	var/list/moved = list()
	var/list/receipt = RD_CALL("rd_hull_transfer")(sources, targets, moved, src, movement_force, movement_direction, old_dock, fallback_area)
	if(!islist(receipt) || receipt != moved)
		CRASH("Invalid native hull transfer receipt")
	for(var/atom/movable/carried as anything in moved)
		moved_atoms[carried] = moved[carried]
	return TRUE

/// Called by the guarded physical transfer's LINDA update after its source passability check.
/proc/rd_hull_prune_air(turf/source, list/adjacent, list/directions)
	return RD_CALL("rd_hull_prune_air")(source, adjacent, directions)
