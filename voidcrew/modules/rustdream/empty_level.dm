/// The last player left a level: switch its NPC controllers off a few at a time, not all in the tick the players move in.
/// A level with few of them, or with "idle_empty_level" in RUSTDREAM_DISABLE or rustdream_disable, returns FALSE
/// and the caller switches them off at once.
/proc/rd_idle_empty_level(z_value)
	var/list/controllers = GLOB.ai_controllers_by_zlevel[z_value]
	if(length(controllers) < 50 || !rd_feature_enabled("idle_empty_level"))
		return FALSE
	rd_idle_controllers(z_value, controllers.Copy())
	return TRUE

/proc/rd_idle_controllers(z_value, list/controllers)
	set waitfor = FALSE
	var/end_usage = 0
	for(var/datum/ai_controller/controller as anything in controllers)
		if(TICK_USAGE_REAL >= end_usage)
			sleep(world.tick_lag)
			end_usage = TICK_USAGE_REAL + RD_IDLE_CONTROLLERS_MS / world.tick_lag
			// Whoever came back has already woken the level.
			if(length(SSmobs.clients_by_zlevel[z_value]))
				return
		if(QDELETED(controller))
			continue
		var/turf/place = get_turf(controller.pawn)
		if(place?.z != z_value)
			continue
		controller.set_ai_status(AI_STATUS_OFF)
