/proc/request(turf/source, turf/target, near = 0, turf/avoid, diagonal = DIAGONAL_REMOVE_CLUNKY, label)
	var/datum/pathfind/jps/job = new
	var/mob/requester = new(source)
	var/datum/callback/receipt = new
	receipt.job = job
	receipt.label = label
	job.setup(requester,list(),30,TRUE,avoid,list(receipt),target,near,TRUE,diagonal)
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

/// Exercise the real subsystem, finish, early_exit, callbacks and Destroy.
/proc/check_queue(native)
	queue_events.Cut()
	SSpathfinder.rd_level_path = native
	var/list/jobs = list()
	for(var/label in list("oldest","deleted","error","duplicate","trigger","new"))
		jobs += request(locate(3,3,2),locate(10,3,2),label = label)
	var/datum/pathfind/jps/bad = jobs[3]
	qdel(bad.requester) // search_step returns FALSE at its original dispatch point.
	var/datum/pathfind/jps/trigger = jobs[5]
	var/datum/callback/action = trigger.on_finish[1]
	action.cancel = jobs[2]
	action.enqueue = jobs[6]
	SSpathfinder.active_pathing = list(jobs[1],jobs[2],bad,jobs[4],trigger,jobs[4])
	pause_next = TRUE
	SSpathfinder.fire(FALSE)
	if(length(queue_events) || length(SSpathfinder.currentrun) != 6)
		CRASH("a paused search was popped before its completion")
	SSpathfinder.fire(TRUE)
	var/expected = "duplicate-ok,trigger-ok,deleted-cancel,error-cancel,oldest-ok"
	if(jointext(queue_events,",") != expected || length(SSpathfinder.currentrun) || length(SSpathfinder.active_pathing) != 1)
		CRASH("unexpected callback order or remaining queue: [json_encode(queue_events)]")
	SSpathfinder.fire(FALSE)
	if(jointext(queue_events,",") != "[expected],new-ok" || length(SSpathfinder.active_pathing))
		CRASH("callback's new request was lost")
	return jointext(queue_events,",")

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
	var/serial_order = check_queue(FALSE)
	var/worker_order = check_queue(TRUE)
	if(isnull(serial_order) || serial_order != worker_order)
		CRASH("native and serial callback order differs")
	world.log << "PATH_QUEUE PASS [worker_order]"
	world.log << "PATH_PROBE ORDER [json_encode(walks)]"
	world.log << "PATH_PROBE PASS [json_encode(final)]"
	shutdown()
