/// One system per config line. "all" disables the entire bridge.
/datum/config_entry/str_list/rustdream_disable
	lowercase = TRUE

/// At startup "lava" or "ice" adds one large chart contact. Empty keeps normal world dimensions.
/datum/config_entry/string/rustdream_big_planet
	lowercase = TRUE

/datum/config_entry/string/rustdream_big_planet/ValidateAndSet(str_val)
	if(!(lowertext(trim(str_val)) in list("", "lava", "ice")))
		return FALSE
	return ..()

/datum/controller/subsystem/mapping
	/// Original extent used by reservations and the overmap after adding room for a large planet.
	var/rd_original_maxx
	var/rd_original_maxy

/// Mapping, atom, air and lighting initialization have already visited the authored game maps.
/// Grow once before laying out the overmap or its ships. The added substrate is basic space
/// (inert New, no initial air or lighting object). A later planet commit installs live terrain.
/datum/controller/subsystem/mapping/proc/rd_prepare_large_planet_world()
	if(!CONFIG_GET(string/rustdream_big_planet) || rd_original_maxx)
		return
	if(world.maxx > PLANET_LARGE_SIZE || world.maxy > PLANET_LARGE_SIZE || world.turf != /turf/open/space/basic)
		log_mapping("Large planet requires a basic-space world no larger than [PLANET_LARGE_SIZE] per axis.")
		return
	if(!rd_has("level", 2) || !rd_has("vars") || !rd_has("planet", 2) || !rd_has("job"))
		log_mapping("Large planet disabled because the native planet bridge is unavailable.")
		return
	rd_original_maxx = world.maxx
	rd_original_maxy = world.maxy
	world.increase_max_x(PLANET_LARGE_SIZE)
	world.increase_max_y(PLANET_LARGE_SIZE)
	SEND_GLOBAL_SIGNAL(COMSIG_GLOB_EXPANDED_WORLD_BOUNDS, world.maxx > rd_original_maxx, world.maxy > rd_original_maxy)
	log_mapping("Large planet world prepared: [world.maxx]x[world.maxy] with [rd_original_maxx]x[rd_original_maxy] transit levels.")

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
