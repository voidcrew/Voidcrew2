/proc/request(turf/source, turf/target, near = 0, turf/avoid, diagonal = DIAGONAL_REMOVE_CLUNKY)
	var/datum/pathfind/jps/job = new
	var/mob/requester = new(source)
	job.setup(requester,list(),30,TRUE,avoid,null,target,near,TRUE,diagonal)
	if(!job.start())
		CRASH("invalid fixture request")
	return job

/proc/check_batch(list/requests, change_map = FALSE)
	RD_CALL("rd_path_prepare")(requests,SSpathfinder.space_type_cache)
	if(change_map)
		// Invalidate even a path containing no blocked tile at prepare time.
		var/turf/blocked = locate(8,6,1)
		blocked.density = TRUE
	var/list/log_rows = list()
	for(var/i in length(requests) to 1 step -1)
		var/datum/pathfind/jps/candidate = requests[i]
		var/datum/pathfind/jps/oracle = request(candidate.start,candidate.end,candidate.mintargetdist,candidate.avoid,candidate.diagonal_handling)
		SSpathfinder.rd_level_path = FALSE
		oracle.search_step()
		SSpathfinder.rd_level_path = TRUE
		candidate.search_step()
		// These references remain observable if the MC pauses after search_step.
		if(length(candidate.open.L) != length(oracle.open.L) || length(candidate.found_turfs) != length(oracle.found_turfs))
			CRASH("request [i] frontier size mismatch")
		for(var/k in 1 to length(oracle.open.L))
			var/datum/jps_node/a = oracle.open.L[k]
			var/datum/jps_node/b = candidate.open.L[k]
			if(a.tile != b.tile || a.previous_node.tile != b.previous_node.tile || a.jumps != b.jumps || a.f_value != b.f_value)
				CRASH("request [i] frontier node [k] mismatch")
		for(var/k in 1 to length(oracle.found_turfs))
			if(oracle.found_turfs[k] != candidate.found_turfs[k] || !candidate.found_turfs[oracle.found_turfs[k]])
				CRASH("request [i] visited turf [k] mismatch")
		oracle.finished()
		candidate.finished()
		if(length(candidate.output) != length(oracle.output))
			CRASH("request [i] length mismatch")
		var/list/walk = list()
		for(var/j in 1 to length(oracle.output))
			var/turf/tile = candidate.output[j]
			if(tile != oracle.output[j])
				CRASH("request [i] step [j] mismatch")
			walk += "[tile.x],[tile.y],[tile.z]"
		log_rows += jointext(walk, "/")
	return log_rows

/world/New()
	..()
	var/list/requests = list()
	for(var/z in 1 to 2)
		for(var/y in list(3,4,5,6,7,8,9))
			requests += request(locate(12,6,z),locate(2,y,z),1)
		requests += request(locate(3,3,z),locate(8,8,z),0,null,DIAGONAL_REMOVE_ALL)
		requests += request(locate(5,6,z),locate(9,10,z),0,locate(6,7,z))
	var/list/walks = check_batch(requests)
	var/list/pre = RD_CALL("rd_path_stats")()
	if(pre["accepted"] < 4)
		CRASH("kernel admitted too few actual JPS requests: [json_encode(pre)]")
	walks += check_batch(list(request(locate(12,6,1),locate(2,6,1))),TRUE)
	var/list/post = RD_CALL("rd_path_stats")()
	if(post["stale"] <= pre["stale"])
		CRASH("stale passability was not rejected")
	new /obj/hook(locate(9,6,2))
	walks += check_batch(list(request(locate(12,6,2),locate(2,6,2))))
	var/list/final = RD_CALL("rd_path_stats")()
	if(final["accepted"] != post["accepted"])
		CRASH("dynamic passability was bypassed")
	world.log << "PATH_PROBE ORDER [json_encode(walks)]"
	world.log << "PATH_PROBE PASS [json_encode(final)]"
	shutdown()
