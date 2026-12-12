/// One system per config line. "all" disables the entire bridge.
/datum/config_entry/str_list/rustdream_disable
	lowercase = TRUE

/// A biome charts one large contact. Its "_pair" setting charts two.
/datum/config_entry/string/rustdream_big_planet
	lowercase = TRUE

/datum/config_entry/string/rustdream_big_planet/ValidateAndSet(str_val)
	if(!(lowertext(trim(str_val)) in list("", "lava", "ice", "lava_pair", "ice_pair")))
		return FALSE
	return ..()

/datum/controller/subsystem/mapping
	/// Original extent used by reservations and the overmap after adding room for a large planet.
	var/rd_original_maxx
	var/rd_original_maxy

/// Authorize the extra chart contact without allocating any terrain or changing the live grid.
/datum/controller/subsystem/mapping/proc/rd_enable_large_planet()
	if(world.maxx > PLANET_LARGE_SIZE || world.maxy > PLANET_LARGE_SIZE || world.turf != /turf/open/space/basic)
		log_mapping("Large planet requires a basic-space world no larger than [PLANET_LARGE_SIZE] per axis.")
		return FALSE
	if(!rd_has("level", 2) || !rd_has("vars") || !rd_has("planet", 2) || !rd_has("job") || !rd_has("level_cleanup") || !rd_has("stable_turf_refs"))
		log_mapping("Large planet disabled because the native planet bridge is unavailable.")
		return FALSE
	if(rd_original_maxx)
		return TRUE
	rd_original_maxx = world.maxx
	rd_original_maxy = world.maxy
	return TRUE

/// Each strip publishes the native turfs, their DM area membership and the spatial grid
/// without sleeping. Players and ordinary loads see a complete map at every yield.
/datum/controller/subsystem/mapping/proc/rd_grow_large_planet_world(datum/rd_planet_plan/plan)
	if(!rd_original_maxx || world.maxx > PLANET_LARGE_SIZE || world.maxy > PLANET_LARGE_SIZE)
		return FALSE
	if(world.maxx == PLANET_LARGE_SIZE && world.maxy == PLANET_LARGE_SIZE)
		return TRUE
	if(!RD_CALL("rd_preserve_turf_refs")(PLANET_LARGE_SIZE, PLANET_LARGE_SIZE))
		return FALSE
#ifdef RUSTDREAM_BENCH
	var/start = world.time
	var/strips = 0
	var/max_strip_ms = 0
#endif
	while(world.maxx < PLANET_LARGE_SIZE || world.maxy < PLANET_LARGE_SIZE)
		plan.check_budget(2)
		if(Master.rd_unclosed_band)
			return FALSE
		if(adding_new_zlevel || Master.rd_band_handle || Master.map_loading || Master.rd_map_reader)
			if(Master.rd_service_owner == plan)
				Master.rd_end_service()
			sleep(world.tick_lag)
			continue
		var/old_x = world.maxx
		var/old_y = world.maxy
		// Another request or a map load can advance the bounds during a budget yield.
		if(old_x >= PLANET_LARGE_SIZE && old_y >= PLANET_LARGE_SIZE)
			break
		var/first_strip = old_x == rd_original_maxx && old_y == rd_original_maxy
		var/list/edge_levels
		if(first_strip)
			edge_levels = rd_occupied_edge_levels()
			if(isnull(edge_levels))
				if(Master.rd_service_owner == plan)
					Master.rd_end_service()
				sleep(world.tick_lag)
				continue
#ifdef RUSTDREAM_BENCH
		var/strip_start = TICK_USAGE_REAL
#endif
		// Bound the sum of the area block sizes across all existing z levels.
		// A live server with more levels takes narrower strips.
		var/extend_x = old_x < PLANET_LARGE_SIZE
		var/rows = max(1, round(16384 / (world.maxz * (extend_x ? old_y : old_x))))
		if(first_strip)
			// Open both old boundaries together. Existing whole planets used the
			// map edge itself to stop movement and air before this tick.
			world.increase_max_x(min(PLANET_LARGE_SIZE, old_x + 1))
			world.increase_max_y(min(PLANET_LARGE_SIZE, old_y + 1))
		else if(extend_x)
			world.increase_max_x(min(PLANET_LARGE_SIZE, old_x + rows))
		else
			world.increase_max_y(min(PLANET_LARGE_SIZE, old_y + rows))
		if(world.maxx == old_x && world.maxy == old_y)
			return FALSE
		SEND_GLOBAL_SIGNAL(COMSIG_GLOB_EXPANDED_WORLD_BOUNDS, world.maxx > old_x, world.maxy > old_y)
		for(var/datum/space_level/level as anything in edge_levels)
			level.rd_seal_exposed_edges(old_x, old_y)
#ifdef RUSTDREAM_BENCH
		strips++
		max_strip_ms = max(max_strip_ms, (TICK_USAGE_REAL - strip_start) * world.tick_lag)
	WRITE_LOG(GLOB.worldgen_log, "RD_WORLD_GROW strips=[strips] max_strip_ms=[max_strip_ms] elapsed_ticks=[1 + (world.time - start) / world.tick_lag] world=[world.maxx]x[world.maxy]x[world.maxz]")
#endif
	return world.maxx == PLANET_LARGE_SIZE && world.maxy == PLANET_LARGE_SIZE

/datum/controller/subsystem/mapping/OnConfigLoad()
	. = ..()
	rd_feature_enabled(null, TRUE)
	var/api = rd_api()
	log_config("RustDream bridge [api ? "API [api]" : "off"].")

/// Cache optional comma-separated env-level rollback disables alongside config disables.
/proc/rd_env_disabled()
	var/static/list/disabled
	if(isnull(disabled))
		disabled = list()
		var/raw = world.GetConfig("env", "RUSTDREAM_DISABLE")
		if(istext(raw) && length(raw))
			for(var/part in splittext(raw, ","))
				var/name = lowertext(trim(part))
				if(length(name))
					disabled[name] = TRUE
	return disabled

/// Whether a named optimization switch is enabled (not listed in RUSTDREAM_DISABLE or config).
/proc/rd_feature_enabled(feature, reset = FALSE)
	var/static/list/feature_cache = list()
	if(reset)
		feature_cache.Cut()
		return TRUE
	var/cached = feature_cache[feature]
	if(!isnull(cached))
		return cached
	var/key = lowertext(feature)
	var/list/env_disabled = rd_env_disabled()
	if(("all" in env_disabled) || (key in env_disabled))
		if(global.config?.loaded)
			feature_cache[feature] = FALSE
		return FALSE
	if(global.config?.loaded)
		var/list/cfg = CONFIG_GET(str_list/rustdream_disable)
		var/enabled = !(("all" in cfg) || (key in cfg) || (feature in cfg))
		feature_cache[feature] = enabled
		return enabled
	return TRUE

/// Clear a dying datum's incoming and outgoing signal tables natively when the engine supports it.
/proc/rd_clear_signal_refs(datum/target)
	var/static/has_native_clear
	if(isnull(has_native_clear) && global.config?.loaded)
		has_native_clear = rd_feature_enabled("fast_teardown_qdel") && rd_has("signal_clear")
	if(!has_native_clear)
		return FALSE
	RD_CALL("rd_clear_signal_refs")(target)
	return TRUE

GLOBAL_LIST_EMPTY(rd_ai_z_transition_gen)
GLOBAL_LIST_EMPTY(rd_ai_z_transition_running)

/// Slice z-level AI status wake/sleep transitions across ticks so large planets
/// (thousands of AI controllers) never stall the game thread on client arrival or departure.
/proc/rd_schedule_ai_z_transition(z_level)
	if(!z_level || z_level < 1 || z_level > length(GLOB.ai_controllers_by_zlevel))
		return
	var/key = "[z_level]"
	GLOB.rd_ai_z_transition_gen[key] = (GLOB.rd_ai_z_transition_gen[key] || 0) + 1
	if(GLOB.rd_ai_z_transition_running[key])
		return
	GLOB.rd_ai_z_transition_running[key] = TRUE
	INVOKE_ASYNC(GLOBAL_PROC, GLOBAL_PROC_REF(rd_drain_ai_z_transition), z_level)

/proc/rd_drain_ai_z_transition(z_level)
	sleep(world.tick_lag)
	var/key = "[z_level]"
	while(TRUE)
		var/gen = GLOB.rd_ai_z_transition_gen[key]
		if(z_level < 1 || z_level > length(GLOB.ai_controllers_by_zlevel) || z_level > length(SSmobs.clients_by_zlevel))
			break
		var/has_clients = length(SSmobs.clients_by_zlevel[z_level]) > 0
		var/list/controllers = GLOB.ai_controllers_by_zlevel[z_level].Copy()
		var/slice_start = TICK_USAGE_REAL
		var/step = 0
		var/restarted = FALSE
		for(var/datum/ai_controller/controller as anything in controllers)
			if(QDELETED(controller))
				continue
			var/turf/pawn_turf = get_turf(controller.pawn)
			if(pawn_turf && pawn_turf.z != z_level)
				continue
			if(has_clients)
				var/expected = controller.get_expected_ai_status()
				if(controller.ai_status != expected)
					controller.set_ai_status(expected)
			else if(controller.ai_status != AI_STATUS_OFF)
				controller.set_ai_status(AI_STATUS_OFF)
			if(!(++step & 7) && ((TICK_USAGE_REAL - slice_start) * world.tick_lag >= 4 || TICK_USAGE_REAL >= 65))
				sleep(world.tick_lag)
				if(GLOB.rd_ai_z_transition_gen[key] != gen)
					restarted = TRUE
					break
				if(z_level > length(SSmobs.clients_by_zlevel))
					break
				has_clients = length(SSmobs.clients_by_zlevel[z_level]) > 0
				slice_start = TICK_USAGE_REAL
		if(!restarted && GLOB.rd_ai_z_transition_gen[key] == gen)
			break
	GLOB.rd_ai_z_transition_running -= key

/// Cache the handshake for the world. Configuration can be loaded or reloaded after an early caller.
/proc/rd_api()
	if(("all" in rd_env_disabled()) || (global.config?.loaded && ("all" in CONFIG_GET(str_list/rustdream_disable))))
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

/// True unless `name` (or "all") is listed in RUSTDREAM_DISABLE or config rustdream_disable.
/// Works for game-side switches that are not engine capabilities.
/proc/rd_feature_enabled(name)
	var/key = lowertext(name)
	var/list/env_off = rd_env_disabled()
	if(("all" in env_off) || (key in env_off))
		return FALSE
	if(global.config?.loaded)
		var/list/cfg_off = CONFIG_GET(str_list/rustdream_disable)
		if(("all" in cfg_off) || (key in cfg_off))
			return FALSE
	return TRUE

/proc/rd_has(system, version = 1)
	if(!rd_api() || !rd_feature_enabled(system))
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

/// The stable `[RD_E_...]` code an engine error message carries (RD_ERR_*), or null.
/proc/rd_error_code(message)
	if(!istext(message))
		return null
	var/static/regex/code_pattern = regex(@"\[(RD_E_[A-Z0-9_]+)\]")
	if(!code_pattern.Find(message))
		return null
	return code_pattern.group[1]

/// A disabled job system has no runnable jobs. An enabled system owns handle validation.
/proc/rd_job_wait(job)
	if(!rd_has("job"))
		return RD_JOB_FAILED
#ifdef RUSTDREAM_BENCH
	var/wp244_wait_t0 = SSrustdream_bench?.wp244_active ? rustg_time_milliseconds("wp244_clock") : null
#endif
	var/status = RD_CALL("rd_job_wait")(job)
#ifdef RUSTDREAM_BENCH
	if(!isnull(wp244_wait_t0) && SSrustdream_bench?.wp244_active)
		var/wp244_wait_dt = max(0, rustg_time_milliseconds("wp244_clock") - wp244_wait_t0)
		SSrustdream_bench.wp244_sleep_ms += wp244_wait_dt
		SSrustdream_bench.wp244_worker_wait_ms += wp244_wait_dt
#endif
	while(status == RD_JOB_QUEUED || status == RD_JOB_RUNNING)
#ifdef RUSTDREAM_BENCH
		var/wp244_t0 = SSrustdream_bench?.wp244_active ? rustg_time_milliseconds("wp244_clock") : null
#endif
		sleep(world.tick_lag)
#ifdef RUSTDREAM_BENCH
		if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
			var/wp244_dt = rustg_time_milliseconds("wp244_clock") - wp244_t0
			SSrustdream_bench.wp244_sleep_ms += wp244_dt
			SSrustdream_bench.wp244_worker_wait_ms += wp244_dt
#endif
		status = RD_CALL("rd_job_poll")(job)
	return status

/proc/rd_job_done(job)
	SHOULD_NOT_SLEEP(TRUE)
	if(!rd_has("job"))
		return TRUE
	return RD_CALL("rd_job_poll")(job) >= RD_JOB_DONE
