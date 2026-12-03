/// Solve eligible JPS requests on a frozen level before their next subsystem fire.
/datum/config_entry/number/rustdream_level_path
	default = 0
	min_val = 0
	max_val = 1

/datum/controller/subsystem/pathfinder
	var/rd_level_path = FALSE

/datum/controller/subsystem/pathfinder/OnConfigLoad()
	. = ..()
	rd_level_path = CONFIG_GET(number/rustdream_level_path) && rd_has("level_path")

/datum/controller/subsystem/pathfinder/fire(resumed = FALSE)
	if(rd_level_path && !resumed && length(active_pathing))
		RD_CALL("rd_path_prepare")(active_pathing, space_type_cache)
	return ..()

/datum/pathfind/jps/proc/rd_take_path()
	var/list/result = RD_CALL("rd_path_take")(src, SSpathfinder.space_type_cache)
	if(isnull(result))
		return FALSE
	// The next MC budget check can expose these lists before finished().
	// Update the original objects so references held outside the search agree.
	var/datum/jps_node/origin = open.pop()
	for(var/turf/visited as anything in result[2])
		found_turfs[visited] = TRUE
	var/list/jumps = result[3]
	for(var/i in 1 to length(jumps) step 2)
		var/turf/turn = jumps[i]
		var/turf/child = jumps[i+1]
		var/datum/jps_node/lateral
		if(child)
			lateral = new(child, null, get_dist(turn, child))
		var/datum/jps_node/branch = new(turn, origin, get_dist(origin.tile, turn))
		open.insert(branch)
		if(lateral)
			lateral.update_parent(branch)
			open.insert(lateral)
#ifdef RUSTDREAM_LOADED_REPLAY
	// A successful first JPS expansion reaches the same one TICK_CHECK in search_step.
	rd_loaded_budget_usage()
#endif
	path = result[1]
	return TRUE
