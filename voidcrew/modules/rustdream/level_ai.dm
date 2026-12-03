/// Predict controllers which can skip this action tick. Check live state at dispatch.
/datum/config_entry/number/rustdream_level_ai
	default = 0
	min_val = 0
	max_val = 1

/datum/controller/subsystem/processing/ai_behaviors
	var/rd_level_ai = FALSE

/datum/controller/subsystem/processing/ai_behaviors/OnConfigLoad()
	. = ..()
	rd_level_ai = CONFIG_GET(number/rustdream_level_ai) && rd_has("level_ai")

/datum/controller/subsystem/processing/ai_behaviors/fire(resumed = FALSE)
	if(rd_level_ai && !resumed && length(processing))
		RD_CALL("rd_ai_plan")(processing)
	return ..()

/proc/rd_ai_waiting(datum/ai_controller/controller, seconds_per_tick)
	return RD_CALL("rd_ai_waiting")(controller, seconds_per_tick)
