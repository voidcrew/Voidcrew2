/// One system per config line. "all" disables the entire bridge.
/datum/config_entry/str_list/rustdream_disable
	lowercase = TRUE

/datum/controller/subsystem/mapping/OnConfigLoad()
	. = ..()
	var/api = rd_api()
	log_config("RustDream bridge [api ? "API [api]" : "off"].")

/// Cache the handshake for the world. Configuration can be loaded or reloaded after an early caller.
/proc/rd_api()
	if(global.config?.loaded && ("all" in CONFIG_GET(str_list/rustdream_disable)))
		return 0
	var/static/confirmed_level
	if(!isnull(confirmed_level))
		return confirmed_level
	confirmed_level = 0
	var/level = text2num(world.GetConfig("env", "RUSTDREAM_API"))
	if(!isnum(level) || level < 1 || round(level) != level)
		return 0
	try
		var/hello = RD_CALL("rd_hello")()
		var/list/parts = istext(hello) ? splittext(hello, " ") : null
		if(length(parts) == 4 && parts[1] == "rustdream" && length(parts[2]) && parts[3] == "api" && parts[4] == "[level]")
			confirmed_level = level
	catch(var/exception/error)
		log_config("RustDream handshake failed: [error]")
	return confirmed_level

/proc/rd_has(system, version = 1)
	if(!rd_api() || (global.config?.loaded && (system in CONFIG_GET(str_list/rustdream_disable))))
		return FALSE
	var/static/list/caps
	if(isnull(caps))
		caps = RD_CALL("rd_caps")()
	if(isnum(caps[system]) && caps[system] >= version)
		return TRUE
	var/static/list/reported = list()
	if(!(system in reported))
		reported += system
		log_config("RustDream system [system] version [version] unavailable.")
	return FALSE

/// A disabled job system has no runnable jobs. An enabled system owns handle validation.
/proc/rd_job_wait(job)
	if(!rd_has("job"))
		return RD_JOB_FAILED
	var/status = RD_CALL("rd_job_wait")(job)
	while(status == RD_JOB_QUEUED || status == RD_JOB_RUNNING)
		sleep(world.tick_lag)
		status = RD_CALL("rd_job_poll")(job)
	return status

/proc/rd_job_done(job)
	SHOULD_NOT_SLEEP(TRUE)
	if(!rd_has("job"))
		return TRUE
	return RD_CALL("rd_job_poll")(job) >= RD_JOB_DONE
