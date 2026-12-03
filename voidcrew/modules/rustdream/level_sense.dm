/// Native spatial scans for AI. The strategy, RNG and blackboard stay in their original DM call.
/datum/config_entry/number/rustdream_level_sense
	default = 0
	min_val = 0
	max_val = 1

/datum/controller/subsystem/processing/ai_behaviors
	var/rd_level_sense = FALSE

/datum/controller/subsystem/processing/ai_behaviors/OnConfigLoad()
	. = ..()
	rd_level_sense = CONFIG_GET(number/rustdream_level_sense) && rd_has("level_sense")

/proc/rd_target_hearers(radius, turf/center)
	var/list/candidates = RD_CALL("rd_ai_hearers")(center, radius)
	if(islist(candidates))
		return candidates
	return hearers(radius, center)

/proc/rd_closest_target(turf/center, list/candidates)
	var/atom/target = RD_CALL("rd_ai_closest")(center, candidates)
	if(target)
		return target
	return get_closest_atom(/atom/, candidates, center)
