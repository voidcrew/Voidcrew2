
/// Stack depth commits share the VM's tick, even across simultaneous approaches.
/datum/controller/master/var/rd_stack_commit_tick = -1

/// Native lighting publishes after DM has yielded. Its last slice estimates
/// how much of this tick's apparent spare time will still be needed.
/datum/controller/master/var/rd_lighting_reserve_ms = 0

/// Plans with a waiting CPU continuation. Readers waiting on the preloader do not take a turn.
/datum/controller/master/var/list/rd_budget_waiters = list()
/// FIFO turn queue for plans sharing the playing-tick allowance.
/datum/controller/master/var/list/rd_playing_queue = list()

/datum/controller/master
	var/rd_budget_tick = -1
	var/rd_budget_epoch = 0
	var/rd_tick_end_ms
	var/rd_service_tick = -1
	var/rd_service_ms = 0
	/// Game deciseconds of allowance consumed by live work, including previous overruns.
	var/rd_playing_charge_ds = 0
	var/rd_playing_output_tick = -1
	var/rd_playing_output_ms = 0
	var/rd_indivisible_tick = -1
	var/datum/rd_planet_plan/rd_service_owner
	var/rd_service_start_ms
	/// Last tick in which a build or unload was given game-thread time.
	var/rd_served_tick = -1
	/// Controller passes that reached RunQueue, and the last of them that gave its dispatch up to waiting planet work.
	var/rd_reserve_pass = 0
	var/rd_stood_down_pass = -1
	/// Tick in which a continuation found the controller sleeping. See RD_BEFORE_MASTER.
	var/rd_master_absent_tick = -1
	/// Tick in which the controller last started on its queue.
	var/rd_pass_tick = -1

/// Track post-VM map output and native lighting publication once per tick, decaying
/// recent spikes across adjacent ticks so planet work leaves room for SendMaps.
/datum/controller/master/proc/rd_update_playing_output()
	if(rd_playing_output_tick == world.time)
		return rd_playing_output_ms
	var/publication_ms = SSlighting.rd_publication_timing ? RD_CALL("rd_light_publication_ms")() : 0
	var/recent_peak = (world.time == rd_playing_output_tick + world.tick_lag) ? rd_playing_output_ms * 0.5 : 0
	rd_playing_output_ms = max(world.map_cpu * world.tick_lag, publication_ms, recent_peak)
	rd_playing_output_tick = world.time
	return rd_playing_output_ms

/// Total active game-thread planet build/unload time spent in this tick, including any open slice.
/datum/controller/master/proc/rd_active_service_ms()
	if(rd_service_tick != world.time)
		return 0
	var/open_ms = rd_service_owner ? max(0, TICK_USAGE_REAL * world.tick_lag - rd_service_start_ms) : 0
	return rd_service_ms + open_ms

/// Shared per-tick busy-tick floor across all active planet builds and unloads.
/datum/controller/master/proc/rd_busy_floor_ms()
	var/tick_ms = world.tick_lag * 100
	return min(RD_PLANET_BUSY_FLOOR_MS, tick_ms * 0.24)

/// True when an active foreground planet build or planet unload needs the shared
/// busy-tick floor (so unapproached background deferred ruins defer to it).
/datum/controller/master/proc/rd_has_foreground_planet_work(datum/rd_planet_plan/caller)
	if(SSrd_cleanup?.active_recipe_releases > 0)
		return TRUE
	if(rd_service_owner && rd_service_owner != caller && (!rd_service_owner.late_running || istype(rd_service_owner, /datum/rd_planet_plan/release_budget)))
		return TRUE
	if(SSovermap && length(SSovermap.rd_active_planet_builds))
		for(var/obj/structure/overmap/planet/active as anything in SSovermap.rd_active_planet_builds)
			if(QDELETED(active) || active == caller?.owner_planet)
				continue
			if(active.loading || active.unloading)
				return TRUE
	for(var/datum/rd_planet_plan/peer as anything in rd_playing_queue)
		if(peer == caller || QDELETED(peer) || !peer.build_owner_valid())
			continue
		if(!peer.late_running || istype(peer, /datum/rd_planet_plan/release_budget))
			return TRUE
	return FALSE

/// Drop deleted, cancelled, or stale entries at the front of the fair turn queue.
/datum/controller/master/proc/rd_prune_playing_queue(datum/rd_planet_plan/caller)
	while(length(rd_playing_queue))
		var/datum/rd_planet_plan/head = rd_playing_queue[1]
		if(QDELETED(head) || !head.build_owner_valid() || (head != caller && world.time > head.playing_wait_tick + 2 * world.tick_lag))
			rd_playing_queue.Cut(1, 2)
			continue
		break

/// Close a continuous build slice before the VM runs a peer or the MC.
/datum/controller/master/proc/rd_end_service()
	if(rd_service_owner && rd_service_tick == world.time)
		var/elapsed_ms = max(0, TICK_USAGE_REAL * world.tick_lag - rd_service_start_ms)
		rd_service_ms += elapsed_ms
		if(rd_service_owner.playing_share && !rd_service_owner.legacy_ruin_budget)
			rd_playing_charge_ds += elapsed_ms / rd_service_owner.playing_share
#ifdef RUSTDREAM_BENCH
		if(SSrustdream_bench?.response_phase)
			SSrustdream_bench.landing_budget_stop(rd_service_owner)
#endif
	rd_service_owner = null

/datum/controller/master/proc/rd_advance_playing_clock()
	if(rd_service_tick != world.time)
		// Normalizing to game time keeps build and release continuations on one
		// allowance. Quiet ticks repay debt without banking spare time.
		rd_playing_charge_ds = max(0, rd_playing_charge_ds - (world.time - rd_service_tick))
		rd_service_tick = world.time
		rd_service_ms = 0
		rd_service_owner = null

/datum/controller/master/proc/rd_begin_service(datum/rd_planet_plan/owner, now_ms)
	rd_advance_playing_clock()
	rd_service_owner = owner
	rd_service_start_ms = now_ms
	rd_served_tick = world.time

/// Yield to everything else due this tick so the controller runs first. If it still has not run when we
/// resume, it is not running this tick at all (it backs off for several ticks after a busy one), and
/// waiting for it would stop the build until its next pass.
/datum/controller/master/proc/rd_after_master()
	if(!RD_BEFORE_MASTER)
		return
	sleep(0)
	if(RUNNING_BEFORE_MASTER)
		rd_master_absent_tick = world.time

/// Called once on entry to RunQueue. Earlier service is already in tick_usage.
/// Waiters have released the preloader; worker jobs and lock waits request no time.
/datum/controller/master/proc/rd_queue_reserve()
	if(rd_service_owner)
		rd_end_service()
	rd_budget_tick = -1 // Reopen the shared window after ordinary dispatches.
	rd_budget_epoch++
	rd_reserve_pass++
	rd_pass_tick = world.time
	if(!length(rd_budget_waiters) && !length(rd_playing_queue))
		return 0
	var/remaining_ms = max(0, rd_busy_floor_ms() - (rd_service_tick == world.time ? rd_service_ms : 0))
	var/floor_pct = remaining_ms / world.tick_lag
	var/reserve_pct = floor_pct
	// A waiter this old gets the whole pass: dispatching even one indivisible subsystem here could cost
	// it a third tick. A waiter with a large step asks for the start of the tick straight away.
	var/datum/rd_planet_plan/starved
	for(var/datum/rd_planet_plan/plan as anything in rd_budget_waiters)
		if(!starved && world.time >= plan.waiting_since + RD_PLANET_SKIP_LIMIT * world.tick_lag)
			starved = plan
		if(plan.waiting_reserve_ms)
			reserve_pct = max(reserve_pct, rd_step_reserve(plan.waiting_reserve_ms))
	if(!starved)
		for(var/datum/rd_planet_plan/plan as anything in rd_playing_queue)
			if(!QDELETED(plan) && !isnull(plan.waiting_since) && world.time >= plan.waiting_since + RD_PLANET_SKIP_LIMIT * world.tick_lag)
				starved = plan
				break
	// Standing down only helps a waiter the queue itself has kept out. If planet work ran in the last
	// tick, this one is waiting for its turn behind another plan and an idle controller gains it nothing,
	// unless its step is too large to start after a dispatch.
	if(starved && (rd_served_tick < world.time - world.tick_lag || rd_step_reserve(starved.waiting_reserve_ms) > floor_pct))
		reserve_pct = TICK_LIMIT_RUNNING
	if(reserve_pct <= floor_pct)
		return floor_pct
	// Never give up two passes running. Plans taking turns, or a controller that only wakes every few
	// ticks, always have a waiter old enough to ask, and granting it every time stopped every subsystem
	// for as long as the planets took.
	if(rd_stood_down_pass == rd_reserve_pass - 1)
		return floor_pct
	rd_stood_down_pass = rd_reserve_pass
	return reserve_pct

/// Share of the queue's allowance a waiting step of this size needs left free to finish under the wall ceiling.
/datum/controller/master/proc/rd_step_reserve(reserve_ms)
	if(!reserve_ms)
		return 0
	return TICK_LIMIT_RUNNING - (RD_PLANET_WALL_CEILING_MS - reserve_ms - 1) / world.tick_lag

/// A live template may yield between Initialize and pipeline construction.
/// Nested stamps can temporarily hold the same machine.
/obj/machinery/var/rd_template_atmos_pending = 0

/// The contact owns the worker job until load_level detaches it for the build.
/datum/rd_planet_plan
	var/playing_share = 0
	var/playing_share_limit = RD_PLANET_BUILD_SHARE
	var/mob_reserve_ms = RD_PLANET_MOB_RESERVE_MS
	var/job
	var/recipe_handle
	var/use_classic_recipe = FALSE
	/// The authored planner may still be yielding before it submits a job.
	var/preparing_recipe = FALSE
	var/worker_attempts = 0
	var/worker_wait_ms = 0
	var/seed
	var/size
	var/band
	var/recipe
	var/list/info
	var/use_level_commit = FALSE
	var/list/committed_areas
	/// Until every depth commits, rollback may clear only depths whose receipts we own.
	var/list/uninstalled_stack_layers
	var/list/ruin_turfs
	var/list/ruin_minerals
	/// Pre-drained worker ruin rows when the background ruin builder is enabled.
	var/list/planned_ruin_rows
	/// Turfs already built by the background ruin builder (skip duplicate generate_ruin_terrain).
	var/list/builder_ruin_turfs
	/// Prefetched async off-thread JSON parse job for the next pending ruin.
	var/rd_ho_prefetch_key
	var/rd_ho_prefetch_job
	/// Currently open pre-commit handover session handles owned by this plan (aborted on cancel/Destroy).
	var/list/rd_ho_active_sessions
	/// TRUE while scrubbing + committing a builder handover ruin (blocks urgent preemption and teardown race).
	var/rd_ho_in_commit = FALSE
	/// TRUE once this plan has pushed per-owner demand into the background ruin pool.
	var/rd_ho_demand_pushed = FALSE
	/// Lowest priority level already submitted for this plan's near ruins (smaller = higher priority).
	var/rd_ho_demand_priority = 99
	/// Active initialization receipts, in entry order for nested loads on this footprint.
	var/list/template_loads
	/// Active template stamps that may have created uninitialized atoms on this footprint.
	var/rd_active_stamps = 0
	/// The first writer pins the owner until the last writer leaves, including through qdel(force).
	var/obj/structure/overmap/planet/stamp_planet
	var/list/stamp_delete_requests
	var/close_stamps_when_idle = FALSE
	/// Null during terrain initialization. During worker ruins each active stamp owns its halo.
	var/list/ruin_smoothing
	/// Ordinary DM ruin loading keeps its original 35% slice and MC yield check.
	var/legacy_ruin_budget = FALSE
	/// A lone whole-level operation can use the nominal time left after the MC has run.
	var/use_spare_tick = FALSE
	/// This job runs behind due DM work and leaves time for the renderer and map output.
	var/recipe_headroom = FALSE
	var/recipe_ticket
	var/recipe_tick = -1
	var/recipe_end_ms = 0
	var/recipe_output_ms = 0
#ifdef RUSTDREAM_BENCH
	var/legacy_masks_installed = 0
	var/bench_label
#endif
	var/turn_tick = -1
	var/turn_end_ms
	var/fast_budget = TRUE
	var/fast_tick = -1
	var/fast_epoch = -1
	var/fast_end_pct = 0
	var/playing_wait_tick = -1
	/// Tick and end of the slice a cancelled build may still use. See yield_cancelled.
	var/cancelled_tick = -1
	var/cancelled_end_ms = 0
	var/waiting_since
	var/waiting_reserve_ms

	var/datum/map_footprint/site
	var/obj/structure/overmap/planet/owner_planet
	var/area/overmap_encounter/planetoid/surface
	var/area/overmap_encounter/planetoid/cave/cave

/// Whether planet builds and unloads are spread over many ticks once a round is being played.
/// Off: spreading the work kept play smooth but a full-size planet took minutes to be ready with
/// other planets loading, because the work itself still runs on the game thread.
GLOBAL_VAR_INIT(rd_planet_pacing, FALSE)

/// A prewarmed plan can outlive the empty round in which it was created.
/// Enable its live budget on first use after a player joins.
/datum/rd_planet_plan/proc/use_playing_budget()
	if(legacy_ruin_budget)
		return FALSE
	if(playing_share)
		return TRUE
	if(!GLOB.rd_planet_pacing)
		return FALSE
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.response_legacy_budget)
		return FALSE
#endif
	if(length(GLOB.clients) && SSticker?.HasRoundStarted() && SSrd_planet_tiles?.ready)
		playing_share = playing_share_limit
	return !!playing_share

/datum/rd_planet_plan/Destroy()
	finish_release_air()
	finish_cleanup_index()
	finish_deferred_areasize()
	Master.rd_budget_waiters -= src
	Master.rd_budget_epoch++
	Master.rd_playing_queue -= src
	if(Master.rd_service_owner == src)
		Master.rd_end_service()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.landing_budget_stop(src)
#endif
	discard_pending_ruins()
	finish_terrain_smoothing()
	if(job)
		var/free_handle = job
		job = null
		try
			RD_CALL("rd_job_free")(free_handle)
		catch(var/exception/err)
			log_mapping("Planet plan job free ignored stale handle [free_handle]: [err]")
	template_loads = null
	committed_areas = null
	stack_population_areas = null
	uninstalled_stack_layers = null
	stack_placed_links = null
	stack_commit_ms = null
	stack_convert_ms = null
	stack_eager_counts = null
	stack_eager_wall_ms = null
	info = null
	refused_at = null
	substrate_corners = null
	substrate_watches = null
	ruin_turfs = null
	planned_ruin_rows = null
	builder_ruin_turfs = null
	repeated_ruin_maps = null
	ruin_minerals = null
	site = null
	owner_planet = null
	surface = null
	cave = null
	return ..()

/obj/structure/overmap/planet
	var/datum/rd_planet_plan/rd_prewarm
	var/datum/rd_planet_plan/rd_build
	var/rd_plan_route_reason
	var/rd_last_refusal_detail
	var/rd_expiry
	var/rd_approach_poll
	/// Ship refs survive transfer of the worker job and publication of the surface.
	var/list/rd_courses
	/// Null for ordinary loads, zero while claimed by a course, otherwise the last course's grace deadline.
	var/rd_approach_release_at
	var/rd_built = FALSE
	var/rd_native_ground = FALSE
	/// Retain the installed carrier through play and config reloads until unload.
	var/rd_authored_recipe_ground = FALSE
#ifdef RUSTDREAM_BENCH
	var/rd_last_classic_recipe = FALSE
#endif

/obj/structure/overmap/planet/proc/rd_prepare_plan(worker_seed)
	if(!is_terrain_planet())
		return
	if(!rd_has("planet", 2) || !rd_has("job"))
		rd_plan_route_reason = "native planet bridge unavailable"
		rd_route_decline("native planet bridge unavailable; every planet uses the DM generator")
		return
	var/datum/planet/recipe = initial(planet.planet_template)
	if(ispath(recipe, /datum/planet/multiz))
		var/datum/planet_recipe/definition = initial(recipe.recipe_type)
		if(definition)
			var/block = rd_recipe_route_block(definition)
			if(!block)
				var/handle = rd_recipe_handle(definition)
				if(handle)
					return rd_prepare_recipe(recipe, handle, isnull(worker_seed) ? worldgen_seed : worker_seed)
				block = "recipe [definition] was not defined (see mapping.log)"
			rd_plan_route_reason = block
			rd_route_decline("planet [recipe] uses the DM generator: [block]")
			rd_drop_prewarm()
			return
		var/datum/planet/multiz/multiz_recipe = recipe
		var/datum/worldgen_v2/worldgen_type = initial(multiz_recipe.worldgen_type)
		var/table_block = rd_table_route_block(worldgen_type)
		if(!table_block)
			return rd_prepare_table(recipe, worldgen_type, isnull(worker_seed) ? worldgen_seed : worker_seed)
		rd_plan_route_reason = table_block
		rd_route_decline("planet [recipe] uses the DM generator: [table_block]")
		rd_drop_prewarm()
		return
	var/levels = initial(recipe.planet_levels)
	if(levels > 1 && !rd_can_commit_planet())
		rd_plan_route_reason = "native level commit unavailable for [levels] depths"
		rd_route_decline("planet [recipe] has [levels] levels and native level commit is unavailable")
		return
	var/size = initial(recipe.planet_size)
	if(initial(recipe.whole_level))
		if(size == PLANET_LARGE_SIZE)
			// Prewarming uses the recipe dimensions. The first live survey grows the map.
			var/lease_refusal = SSovermap.large_planet_lease_refusal_reason(levels)
			if(!SSmapping.rd_original_maxx || !rd_large_planet_template(recipe) || !rd_can_commit_planet() || !rd_has("level_cleanup") || lease_refusal)
				rd_plan_route_reason = !SSmapping.rd_original_maxx ? "large planets not enabled" : !rd_large_planet_template(recipe) ? "not a large planet template" : lease_refusal ? lease_refusal : "native level commit or cleanup unavailable"
				rd_route_decline("large planet [type] has no plan: [rd_plan_route_reason]")
				return
		else
			var/list/rect = map_slot_rect(MAP_TENANT_CLASS_WHOLE_PLANET)
			if(size != rect[3] || size != rect[4])
				rd_plan_route_reason = "size [size] does not match the whole-planet slot [rect[3]]x[rect[4]]"
				rd_route_decline("planet [recipe]: [rd_plan_route_reason]")
				return
	else
		size = min(size, MAP_SLOT_SIDE)
	var/band = clamp(get_effective_zone_band() - ZONE_GREEN, 0, 2)
	if(isnull(worker_seed))
		worker_seed = worldgen_seed
	var/want_classic = CONFIG_GET(flag/rustdream_classic_recipes) && rd_has("recipe") && rd_planet_classic_recipe_supported(recipe)
	if(rd_prewarm && rd_prewarm.recipe == recipe && rd_prewarm.size == size && rd_prewarm.band == band && rd_prewarm.use_classic_recipe == want_classic && (isnull(worker_seed) || rd_prewarm.seed == worker_seed))
		return rd_prewarm
	rd_drop_prewarm()
	var/datum/planet/definition = new recipe
	var/use_classic = want_classic && definition.rd_classic_recipe_supported()
	var/handle = use_classic ? definition.rd_classic_recipe_handle() : 0
	if(!handle)
		if(want_classic)
			rd_plan_route_reason = GLOB.rd_export_reason || "classic recipe unavailable"
			rd_route_decline("planet [recipe] classic recipe unavailable, trying the engine generator")
		use_classic = FALSE
		handle = definition.rd_type_handle(2)
	qdel(definition)
	if(!handle)
		rd_plan_route_reason = GLOB.rd_export_reason || rd_plan_route_reason
		rd_route_decline("planet [recipe] uses the DM generator (reason logged above)")
		return
	var/datum/rd_planet_plan/plan = new
	plan.owner_planet = src
	plan.recipe_handle = handle
	plan.use_classic_recipe = use_classic
	plan.use_level_commit = rd_can_commit_planet()
	plan.stack_levels = levels
	plan.recipe = recipe
	plan.band = band
	plan.size = size
	plan.recipe_headroom = size == PLANET_LARGE_SIZE
	if(plan.recipe_headroom)
		plan.mob_reserve_ms = 25
	plan.seed = isnull(worker_seed) ? rand(1, 16777215) : worker_seed
	if(!plan.submit_worker())
		rd_plan_route_reason = plan.refused_detail || "worker rejected submission"
		qdel(plan)
		return
	rd_prewarm = plan
	rd_set_prewarm_expiry(TRUE)
#ifdef RUSTDREAM_BENCH
	plan.bench_label = "[type]:[plan.seed]:[REF(src)]"
	rd_last_classic_recipe = plan.use_classic_recipe
#endif
	return plan

/datum/rd_planet_plan/proc/submit_worker()
	var/list/request = list("width" = size, "height" = size, "band" = band, "seed" = seed, "deadline" = null)
	if(use_classic_recipe)
		var/result = RD_CALL("rd_recipe_submit")(recipe_handle, request)
		job = isnum(result) && result > 0 ? result : 0
		if(!job && istext(result))
			refused_detail = result
			log_mapping("Classic recipe submission declined for [recipe]: [result]")
	else
		if(stack_levels > 1)
			request["levels"] = stack_levels
		job = RD_CALL("rd_planet_submit")(recipe_handle, request)
	worker_attempts++
	return job

/// Final ruin reservations sometimes enclose a pocket which the worker cannot
/// connect to a shaft. Retry that layout failure before claiming any live ground.
/datum/rd_planet_plan/proc/can_retry_worker(reason)
	return stack_levels > 1 && size > MAP_SLOT_SIDE && worker_attempts < 64 && rd_error_code(reason) == RD_ERR_RUINS_ISOLATE

/datum/rd_planet_plan/proc/await_worker()
	if(Master.rd_service_owner == src)
		Master.rd_end_service()
	var/static/clock_started = FALSE
	if(!clock_started)
		rustg_time_reset("rd_planet_workers")
		clock_started = TRUE
	var/start = rustg_time_milliseconds("rd_planet_workers")
	while(job)
		if(owner_planet?.rd_build_cancelled)
			return FALSE
		var/status = rd_job_wait(job)
		worker_wait_ms = rustg_time_milliseconds("rd_planet_workers") - start
		if(owner_planet?.rd_build_cancelled)
			return FALSE
		if(status == RD_JOB_DONE)
			return TRUE
		var/reason = RD_CALL("rd_job_error")(job)
		WRITE_LOG(GLOB.worldgen_log, "RD_WORKER_REFUSED size=[size] levels=[stack_levels] attempt=[worker_attempts] seed=[seed] status=[status] reason=[reason]")
		if(status != RD_JOB_FAILED || !can_retry_worker(reason))
			return FALSE
		RD_CALL("rd_job_free")(job)
		job = null
		seed = (seed % 16777215) + 1
		submit_worker()
	return FALSE

/obj/structure/overmap/planet/proc/rd_set_prewarm_expiry(expire)
	if(rd_expiry)
		deltimer(rd_expiry)
		rd_expiry = null
	if(expire)
		rd_expiry = addtimer(CALLBACK(src, PROC_REF(rd_drop_prewarm)), 2 MINUTES, TIMER_STOPPABLE | TIMER_DELETE_ME)

/obj/structure/overmap/planet/proc/rd_drop_prewarm()
	rd_set_prewarm_expiry(FALSE)
	if(rd_approach_poll)
		deltimer(rd_approach_poll)
		rd_approach_poll = null
	QDEL_NULL(rd_prewarm)

/obj/structure/overmap/planet/proc/rd_acquire_plan()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("acquire_prepare_plan")
#endif
	var/datum/rd_planet_plan/plan = rd_prepare_plan()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("acquire_prepare_plan")
#endif
	if(!plan)
		return
	rd_prewarm = null
	rd_drop_prewarm()
	if(plan.size == PLANET_LARGE_SIZE)
#ifdef RUSTDREAM_BENCH
		var/wp250_need_grow = world.maxx < PLANET_LARGE_SIZE || world.maxy < PLANET_LARGE_SIZE
		if(wp250_need_grow)
			SSrustdream_bench?.wp244_phase_begin("world_grow_255_to_510")
#endif
		var/grew_ok = SSmapping.rd_grow_large_planet_world(plan)
#ifdef RUSTDREAM_BENCH
		if(wp250_need_grow)
			SSrustdream_bench?.wp244_phase_end("world_grow_255_to_510")
#endif
		if(!grew_ok)
			rd_plan_route_reason = "could not grow the world to the requested size"
			qdel(plan)
			return
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("acquire_await_worker")
#endif
	if(!plan.await_worker())
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("acquire_await_worker")
#endif
		rd_plan_route_reason = plan.job ? RD_CALL("rd_job_error")(plan.job) : "worker returned no job"
		qdel(plan)
		return
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("acquire_await_worker")
#endif
	if(istype(plan, /datum/rd_planet_plan/authored/table) && !plan.job)
		return plan
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("acquire_planet_info")
#endif
	try
		plan.info = RD_CALL("rd_planet_info")(plan.job)
	catch(var/exception/error)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("acquire_planet_info")
#endif
		rd_plan_route_reason = "could not read worker plan: [error]"
		log_mapping("Could not read worker plan for [name]: [error]")
		qdel(plan)
		return
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("acquire_planet_info")
#endif
	if(!islist(plan.info) || plan.info["width"] != plan.size || plan.info["height"] != plan.size || plan.info["levels"] != plan.stack_levels || plan.info["tiles"] != plan.size * plan.size * plan.stack_levels)
		rd_plan_route_reason = "worker returned inconsistent planet dimensions"
		log_mapping("Worker returned inconsistent planet dimensions for [name].")
		qdel(plan)
		return
	if(rd_ruin_builder_enabled())
		plan.rd_request_builder_ruins(src)
	return plan

/obj/structure/overmap/ship/proc/rd_plot_course(obj/structure/overmap/planet/destination)
	if(istype(destination))
		destination.rd_add_course(src)

/obj/structure/overmap/planet/proc/rd_add_course(datum/requester)
	if(unloading || !is_terrain_planet() || !rd_has("planet", 2) || !rd_has("job"))
		return
	LAZYSET(rd_courses, REF(requester), TRUE)
	if(!loaded && !loading && !mapzone)
		rd_prepare_plan()
	if(!isnull(rd_approach_release_at))
		rd_approach_release_at = 0
		cancel_despawn_timer()
	if(rd_prewarm && rd_expiry)
		rd_set_prewarm_expiry(FALSE)
	if(rd_prewarm && !rd_approach_poll)
		rd_schedule_approach_poll()

/obj/structure/overmap/planet/proc/rd_schedule_approach_poll()
	rd_approach_poll = addtimer(CALLBACK(src, PROC_REF(rd_build_on_approach)), world.tick_lag, TIMER_STOPPABLE | TIMER_DELETE_ME)

/// Only the worker runs until ready. The normal load takes ownership before its first
/// yield, so another course or an arriving ship observes the same in-flight build.
/obj/structure/overmap/planet/proc/rd_build_on_approach()
	rd_approach_poll = null
	if(!length(rd_courses) || !rd_prewarm || loaded || loading || unloading || mapzone)
		return
	if(!rd_has("planet", 2) || !rd_has("job"))
		rd_drop_prewarm()
		return
	if(rd_prewarm.preparing_recipe)
		rd_schedule_approach_poll()
		return
	if(istype(rd_prewarm, /datum/rd_planet_plan/authored/table))
		var/datum/rd_planet_plan/authored/table/table_prewarm = rd_prewarm
		if(!table_prewarm.table_planned)
			rd_drop_prewarm()
			return
		rd_approach_release_at = 0
		load_level()
		if(!loaded)
			rd_approach_release_at = null
		return
	if(!rd_prewarm.job)
		rd_drop_prewarm()
		return
	var/status = RD_CALL("rd_job_poll")(rd_prewarm.job)
	if(status == RD_JOB_QUEUED || status == RD_JOB_RUNNING)
		rd_schedule_approach_poll()
		return
	if(status != RD_JOB_DONE && (status != RD_JOB_FAILED || !rd_prewarm.can_retry_worker(RD_CALL("rd_job_error")(rd_prewarm.job))))
		rd_drop_prewarm()
		return
	rd_approach_release_at = 0
	load_level()
	if(!loaded)
		rd_approach_release_at = null

/obj/structure/overmap/ship/proc/rd_leave_course(obj/structure/overmap/next_target, arrived = FALSE)
	var/obj/structure/overmap/planet/old = autopilot_dock_ref?.resolve()
	if(!istype(old) || old == next_target)
		return
	old.rd_remove_course(src, arrived)

/obj/structure/overmap/planet/proc/rd_remove_course(datum/requester, arrived)
	if(!LAZYACCESS(rd_courses, REF(requester)))
		return
	LAZYREMOVE(rd_courses, REF(requester))
	if(length(rd_courses))
		return
	if(rd_prewarm)
		// Arrival dispatches docking asynchronously. Give it the existing job even
		// when the flight was shorter than the worker's first poll.
		if(arrived)
			rd_set_prewarm_expiry(TRUE)
		else
			rd_drop_prewarm()
	if(!isnull(rd_approach_release_at))
		rd_approach_release_at = world.time + 2 MINUTES
	if(loaded)
		check_start_despawn()

/// RustDream's live tick_usage is elapsed wall time since tick entry. All builders
/// see the same deadline, even across MC work or a same-tick hand-off.
/datum/rd_planet_plan/proc/open_budget_tick(now_ms)
	if(Master.rd_budget_tick == world.time)
		return
	Master.rd_budget_tick = world.time
	Master.rd_budget_epoch++
	Master.rd_advance_playing_clock()
	var/tick_ms = world.tick_lag * 100
	var/output_ms = Master.rd_update_playing_output()
	Master.rd_lighting_reserve_ms = SSlighting.rd_publication_timing ? RD_CALL("rd_light_publication_ms")() : 0
	var/minimum_ms = max(0, Master.rd_busy_floor_ms() - Master.rd_active_service_ms())
	var/floor_cap_ms = min(RD_PLANET_WALL_CEILING_MS, tick_ms)
	if(RD_BEFORE_MASTER)
		// A fresh caller can arrive inside a dispatch, or before an MC that has yet
		// to run this tick. Never spend a full spare-time window ahead of a due queue.
		Master.rd_tick_end_ms = now_ms < floor_cap_ms ? min(floor_cap_ms, now_ms + minimum_ms) : now_ms
		return
	var/spare_end_ms = RD_QUEUE_BACKLOG ? now_ms : min(RD_PLANET_TICK_CEILING * world.tick_lag, tick_ms - max(4, tick_ms * 0.10) - output_ms)
	var/floor_end_ms = now_ms < floor_cap_ms ? min(floor_cap_ms, now_ms + minimum_ms) : now_ms
	Master.rd_tick_end_ms = max(spare_end_ms, floor_end_ms)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.on_worldgen_slice_start()
#endif

/// Shared busy-tick budget check for wide/authored planet builds and unloads.
/// Uses genuine spare headroom on quiet ticks and falls back to one shared
/// per-tick floor (RD_PLANET_BUSY_FLOOR_MS) across all concurrent plans when busy.
/datum/rd_planet_plan/proc/recipe_due(reserve_ms, headroom_waits = 0)
	if(RD_BEFORE_MASTER)
		return TRUE
	if(late_running && !urgent_ruin && !rd_ho_in_commit && !cancel_ruins && Master.rd_has_foreground_planet_work(src))
		return TRUE
	Master.rd_advance_playing_clock()
	var/now_ms = TICK_USAGE_REAL * world.tick_lag
	var/tick_ms = world.tick_lag * 100
	var/output_ms = Master.rd_update_playing_output()
	var/continuing = Master.rd_service_owner == src && Master.rd_service_tick == world.time
	if(!continuing)
		if(Master.rd_service_owner)
			Master.rd_end_service()
		Master.rd_prune_playing_queue(src)
		if(length(Master.rd_playing_queue) && Master.rd_playing_queue[1] != src)
			return TRUE
	var/spare_end_ms = RD_QUEUE_BACKLOG ? now_ms : min(TICK_LIMIT_RUNNING * world.tick_lag, tick_ms - max(4, tick_ms * 0.10) - output_ms)
	var/floor_ms = Master.rd_busy_floor_ms()
	var/spent_ms = Master.rd_active_service_ms()
	var/floor_rem_ms = max(0, floor_ms - spent_ms)
	var/floor_cap_ms = min(RD_PLANET_WALL_CEILING_MS, tick_ms)
	if(output_ms > 12 && rd_feature_enabled("fast_teardown_qdel"))
		floor_cap_ms = max(12, floor_cap_ms - output_ms)
	var/skipped = headroom_waits >= RD_PLANET_SKIP_LIMIT
	var/floor_end_ms = now_ms
	if(floor_rem_ms > 0)
		if(skipped)
			floor_end_ms = min(RD_PLANET_WALL_CEILING_MS, now_ms + floor_rem_ms)
			if(now_ms >= RD_PLANET_WALL_CEILING_MS && spent_ms == 0)
				floor_end_ms = now_ms + min(4, floor_rem_ms)
		else if(now_ms < floor_cap_ms)
			floor_end_ms = min(floor_cap_ms, now_ms + floor_rem_ms)
	if(istype(src, /datum/rd_planet_plan/release_budget) && rd_feature_enabled("fast_teardown_qdel"))
		var/release_floor_ms = min(20, tick_ms * 0.40)
		var/release_rem_ms = max(0, release_floor_ms - spent_ms)
		var/release_cap_ms = max(12, tick_ms - max(6, output_ms) - 4)
		if(release_rem_ms > 0 && now_ms < release_cap_ms)
			floor_end_ms = max(floor_end_ms, min(release_cap_ms, now_ms + release_rem_ms))
	var/end_ms = max(spare_end_ms, floor_end_ms)
	recipe_tick = world.time
	recipe_output_ms = output_ms
	recipe_end_ms = end_ms
	// Count live peers waiting behind us so multiple builds/unloads split one floor fairly.
	var/peer_count = length(Master.rd_playing_queue) - ((src in Master.rd_playing_queue) ? 1 : 0) + length(Master.rd_budget_waiters)
	var/quantum_ms = peer_count > 0 ? min(RD_PLANET_QUANTUM_MS, max(2, floor_ms / (peer_count + 1))) : end_ms
	if(continuing && peer_count > 0 && now_ms - Master.rd_service_start_ms >= quantum_ms)
		return TRUE
	var/due = FALSE
	if(reserve_ms <= 0)
		due = now_ms >= end_ms
	else if(reserve_ms <= floor_ms)
		if(now_ms + reserve_ms > end_ms)
			// On a fresh tick with no planet service spent yet, admit a bounded step
			// that fits within the shared busy floor instead of starving.
			due = !(spent_ms == 0 && (now_ms < floor_cap_ms || skipped))
	else
		// Large indivisible step (mob spawn, human qdel, seal). Prefer spare headroom
		// first, then admit at most one per tick on a fresh turn so it never deadlocks.
		if(Master.rd_indivisible_tick == world.time)
			due = TRUE
		else if(now_ms + reserve_ms <= spare_end_ms)
			due = FALSE
		else if(spent_ms > 0)
			due = TRUE
		else if(headroom_waits < 4 && !RD_QUEUE_BACKLOG && spare_end_ms >= tick_ms * 0.25 && now_ms > min(spare_end_ms, tick_ms * 0.35))
			due = TRUE
		else if(headroom_waits < RD_PLANET_SKIP_LIMIT && now_ms + reserve_ms > tick_ms)
			due = TRUE
		else
			due = now_ms >= RD_PLANET_WALL_CEILING_MS && headroom_waits < RD_PLANET_SKIP_LIMIT + 2
	if(due)
		return TRUE
	if(!continuing)
		Master.rd_begin_service(src, now_ms)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.landing_budget_sample(src, now_ms)
#endif
	if(reserve_ms > floor_ms)
		Master.rd_indivisible_tick = world.time
	if(fast_budget && !reserve_ms && !active_ruin && !playing_share && !GLOB.rd_planet_pacing && !legacy_ruin_budget && !RD_BEFORE_MASTER)
		var/slice_end_ms = peer_count > 0 ? min(end_ms, Master.rd_service_start_ms + quantum_ms) : end_ms
		fast_end_pct = slice_end_ms / world.tick_lag
		fast_tick = world.time
		fast_epoch = Master.rd_budget_epoch
	else
		fast_tick = -1
	return FALSE

/// A caller with one large step and many small ones sets this to the large step's cost before it checks
/// the budget for a small one. A wait then ends with offer_taken set when the new tick has room for the large one.
/datum/rd_planet_plan/var/offered_reserve_ms = 0
/datum/rd_planet_plan/var/offer_taken = FALSE
/// Ticks the large step has been offered and refused.
/datum/rd_planet_plan/var/offer_waits = 0
/datum/rd_planet_plan/var/offer_wait_tick = -1

/datum/rd_planet_plan/proc/yield_recipe_tick(reserve_ms, next_tick)
	fast_tick = -1
	var/headroom_waits = 0
	var/start_tick = world.time
	var/last_wait_tick = start_tick
	var/peer_hops = 0
	waiting_since = start_tick
	waiting_reserve_ms = reserve_ms
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.landing_budget_stop(src, "headroom")
	SSrustdream_bench?.on_worldgen_slice_yield()
	var/wp244_t0 = SSrustdream_bench?.wp244_active ? rustg_time_milliseconds("wp244_clock") : null
#endif
	if(Master.rd_service_owner == src)
		Master.rd_end_service()
	// Move to the tail of the turn queue when handing off after running, or join at the tail if new.
	var/was_in_queue = (src in Master.rd_playing_queue)
	if(!was_in_queue || (!next_tick && Master.rd_service_tick == world.time))
		Master.rd_playing_queue -= src
		Master.rd_playing_queue += src
		Master.rd_budget_epoch++
	playing_wait_tick = world.time
	var/now_ms = TICK_USAGE_REAL * world.tick_lag
	var/remaining_this_tick = !next_tick && (Master.rd_active_service_ms() < Master.rd_busy_floor_ms() || now_ms < recipe_end_ms)
	if(RD_BEFORE_MASTER)
		Master.rd_after_master()
	else if(remaining_this_tick && length(Master.rd_playing_queue) > 1)
		sleep(0)
	else
		sleep(world.tick_lag)
	while(TRUE)
		Master.rd_after_master()
		if(!build_owner_valid())
			Master.rd_playing_queue -= src
			Master.rd_budget_epoch++
			waiting_since = null
			waiting_reserve_ms = null
#ifdef RUSTDREAM_BENCH
			if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
				SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
#endif
			return FALSE
		if(active_ruin)
			var/ruin_tick = world.time
			if(!check_ruin_turn())
				Master.rd_playing_queue -= src
				Master.rd_budget_epoch++
				waiting_since = null
				waiting_reserve_ms = null
#ifdef RUSTDREAM_BENCH
				if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
					SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
#endif
				return FALSE
			if(world.time != ruin_tick)
				Master.rd_playing_queue -= src
				Master.rd_playing_queue += src
				Master.rd_budget_epoch++
				waiting_since = world.time
				headroom_waits = 0
		if(late_running && !urgent_ruin && !rd_ho_in_commit && !cancel_ruins && Master.rd_has_foreground_planet_work(src))
			if(Master.rd_service_owner == src)
				Master.rd_end_service()
			Master.rd_playing_queue -= src
			Master.rd_budget_epoch++
			headroom_waits = 0
			sleep(world.tick_lag)
			continue
		var/may_run = !next_tick || world.time != start_tick
		if(may_run && offered_reserve_ms)
			if(offer_wait_tick != world.time)
				offer_wait_tick = world.time
				offer_waits++
			if(!recipe_due(offered_reserve_ms, offer_waits - 1))
				offer_taken = TRUE
				offer_waits = 0
		if(may_run && (offer_taken || !recipe_due(reserve_ms, headroom_waits)))
			Master.rd_playing_queue -= src
			Master.rd_budget_epoch++
			waiting_since = null
			waiting_reserve_ms = null
			break
		if(Master.rd_service_owner == src)
			Master.rd_end_service()
		playing_wait_tick = world.time
		Master.rd_playing_queue |= src
		Master.rd_prune_playing_queue(src)
		var/at_head = !length(Master.rd_playing_queue) || Master.rd_playing_queue[1] == src
		now_ms = TICK_USAGE_REAL * world.tick_lag
		if(!at_head && peer_hops < max(2, length(Master.rd_playing_queue)) && (!next_tick || world.time != start_tick) && (Master.rd_active_service_ms() < Master.rd_busy_floor_ms() || now_ms < recipe_end_ms))
			peer_hops++
			sleep(0)
			continue
		if(at_head && world.time != last_wait_tick)
			headroom_waits++
			last_wait_tick = world.time
		peer_hops = 0
		sleep(world.tick_lag)
#ifdef RUSTDREAM_BENCH
	if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
	SSrustdream_bench?.landing_budget_sample(src, TICK_USAGE_REAL * world.tick_lag)
	SSrustdream_bench?.on_worldgen_slice_start()
#endif
	return TRUE

/// Charge only the current continuation. RunQueue, preloader waits and explicit
/// yields close the clock. Re-entry cannot grant a second allowance in this tick.
/datum/rd_planet_plan/proc/playing_budget_due(reserve_ms, headroom_waits = 0)
	// Never steal the tick ahead of the Master Controller.
	if(RD_BEFORE_MASTER)
		return TRUE
	if(late_running && !urgent_ruin && !rd_ho_in_commit && !cancel_ruins && Master.rd_has_foreground_planet_work(src))
		return TRUE
	Master.rd_advance_playing_clock()
	var/now_ms = TICK_USAGE_REAL * world.tick_lag
	var/tick_ms = world.tick_lag * 100
	var/output_ms = Master.rd_update_playing_output()
	// Leave at least 55% of the tick (and 25% margin plus recent map/lighting output)
	// for SendMaps, lighting publication, and between-tick player input dispatch,
	// with a shared busy-tick floor so populated rounds never starve builds/unloads.
	var/spare_ceiling_ms = RD_QUEUE_BACKLOG ? now_ms : min(TICK_LIMIT_MC * world.tick_lag, tick_ms * 0.45, tick_ms - max(10, tick_ms * 0.25) - output_ms)
	var/continuing = Master.rd_service_owner == src && Master.rd_service_tick == world.time
	if(!continuing)
		if(Master.rd_service_owner)
			Master.rd_end_service()
		Master.rd_prune_playing_queue(src)
		if(length(Master.rd_playing_queue) && Master.rd_playing_queue[1] != src)
			return TRUE
	var/active_ms = continuing ? max(0, now_ms - Master.rd_service_start_ms) : 0
	var/spent_ms = Master.rd_playing_charge_ds * playing_share + active_ms
	var/share_ms = playing_share * world.tick_lag
	var/floor_ms = Master.rd_busy_floor_ms()
	var/effective_share_ms = max(share_ms, floor_ms)
	var/floor_rem_ms = max(0, floor_ms - Master.rd_active_service_ms())
	var/floor_cap_ms = min(RD_PLANET_WALL_CEILING_MS, tick_ms)
	if(output_ms > 12 && rd_feature_enabled("fast_teardown_qdel"))
		floor_cap_ms = max(12, floor_cap_ms - output_ms)
	var/skipped = headroom_waits >= RD_PLANET_SKIP_LIMIT
	var/floor_ceiling_ms = now_ms
	if(floor_rem_ms > 0)
		if(skipped)
			floor_ceiling_ms = min(RD_PLANET_WALL_CEILING_MS, now_ms + floor_rem_ms)
			if(now_ms >= RD_PLANET_WALL_CEILING_MS && Master.rd_active_service_ms() == 0)
				floor_ceiling_ms = now_ms + min(4, floor_rem_ms)
		else if(now_ms < floor_cap_ms)
			floor_ceiling_ms = min(floor_cap_ms, now_ms + floor_rem_ms)
	var/ceiling_ms = max(spare_ceiling_ms, floor_ceiling_ms)
	// A reserve describes worst-case cost, including post-dispatch publication.
	// Charge actual service. Wait for a quiet tick before launching an indivisible
	// step larger than one slice, relaxing gradually to prevent starvation.
	var/due
	if(reserve_ms > effective_share_ms)
		if(spent_ms >= effective_share_ms * 0.5 || Master.rd_indivisible_tick == world.time)
			due = TRUE
		else if(headroom_waits < 10)
			var/quiet_entry_ms = min(ceiling_ms, max(12, tick_ms * 0.24) + headroom_waits * 2)
			due = now_ms > quiet_entry_ms || now_ms + reserve_ms > max(RD_PLANET_WALL_CEILING_MS, reserve_ms + 2)
		else if(headroom_waits < 14)
			due = now_ms + reserve_ms > max(RD_PLANET_WALL_CEILING_MS, reserve_ms + 2) || now_ms >= 50 * world.tick_lag
		else
			due = now_ms >= RD_PLANET_WALL_CEILING_MS && headroom_waits < 16
	else
		due = spent_ms + reserve_ms >= effective_share_ms || (now_ms + reserve_ms >= ceiling_ms && !(Master.rd_active_service_ms() == 0 && reserve_ms <= floor_ms && (now_ms < RD_PLANET_WALL_CEILING_MS || skipped)))
	if(due)
		return TRUE
	if(!continuing)
		Master.rd_begin_service(src, now_ms)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.landing_budget_sample(src, now_ms)
#endif
	if(reserve_ms > effective_share_ms)
		Master.rd_indivisible_tick = world.time
#ifdef RUSTDREAM_BENCH
		if(SSrustdream_bench?.response_phase)
			SSrustdream_bench.record_indivisible(src, reserve_ms, now_ms, spent_ms)
#endif
	return FALSE

/datum/rd_planet_plan/proc/yield_playing_tick(reserve_ms, next_tick = FALSE)
	fast_tick = -1
	var/headroom_waits = 0
	if(!next_tick && RD_BEFORE_MASTER)
		if(Master.rd_service_owner == src)
			Master.rd_end_service()
		Master.rd_after_master()
		if(!build_owner_valid() || (active_ruin && !check_ruin_turn()))
			Master.rd_playing_queue -= src
			return FALSE
		if(!playing_budget_due(reserve_ms, headroom_waits))
			Master.rd_playing_queue -= src
			return TRUE
	while(TRUE)
		if(Master.rd_service_owner == src)
			Master.rd_end_service()
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.landing_budget_stop(src, "playing share")
#endif
		playing_wait_tick = world.time
		Master.rd_playing_queue |= src
		sleep(world.tick_lag)
		Master.rd_after_master()
		if(!build_owner_valid())
			Master.rd_playing_queue -= src
			return FALSE
		if(active_ruin)
			var/ruin_tick = world.time
			if(!check_ruin_turn())
				Master.rd_playing_queue -= src
				return FALSE
			if(world.time != ruin_tick)
				Master.rd_playing_queue -= src
		if(late_running && !urgent_ruin && !rd_ho_in_commit && !cancel_ruins && Master.rd_has_foreground_planet_work(src))
			Master.rd_playing_queue -= src
			headroom_waits = 0
			continue
		if(!playing_budget_due(reserve_ms, headroom_waits))
			Master.rd_playing_queue -= src
			return TRUE
		if(length(Master.rd_playing_queue) && Master.rd_playing_queue[1] == src && Master.rd_playing_charge_ds <= world.tick_lag * 0.5)
			headroom_waits++

/datum/rd_planet_plan/proc/budget_due(reserve_ms = 0)
	if(!reserve_ms && fast_tick == world.time && fast_epoch == Master.rd_budget_epoch && TICK_USAGE_REAL < fast_end_pct)
		return FALSE
	if(active_ruin && (cancel_ruins || ruin_guard_tick != world.time))
		return TRUE
	if(use_playing_budget())
		return playing_budget_due(reserve_ms)
	// Preserve guaranteed service for an indivisible legacy operation (or an
	// unusually short configured tick) which cannot fit a normal recipe slice.
	if(recipe_headroom && reserve_ms < min(RD_PLANET_FULL_INSTALL_RESERVE_MS, world.tick_lag * 70))
		return recipe_due(reserve_ms)
	if(legacy_ruin_budget && !length(rd_ho_active_sessions) && !rd_ho_in_commit)
		var/static/legacy_tick = -1
		if(legacy_tick != world.time)
			legacy_tick = world.time
			rustg_time_reset("rd_legacy_ruin_budget")
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.on_worldgen_slice_start()
#endif
		return TICK_CHECK || rustg_time_milliseconds("rd_legacy_ruin_budget") >= 35 * world.tick_lag
	if(late_running && !urgent_ruin && !rd_ho_in_commit && !cancel_ruins && Master.rd_has_foreground_planet_work(src))
		return TRUE
	var/now_ms = TICK_USAGE_REAL * world.tick_lag
	if(Master.rd_budget_tick != world.time)
		open_budget_tick(now_ms)
	var/peer_count = length(Master.rd_budget_waiters) - ((src in Master.rd_budget_waiters) ? 1 : 0) + length(Master.rd_playing_queue)
	var/quantum_ms = peer_count > 0 ? min(RD_PLANET_QUANTUM_MS, max(2, Master.rd_busy_floor_ms() / (peer_count + 1))) : RD_PLANET_QUANTUM_MS
	if(turn_tick != world.time || Master.rd_service_owner != src)
		if(turn_tick != world.time && now_ms >= 100 * world.tick_lag)
			return TRUE
		if(turn_tick != world.time)
			turn_tick = world.time
			turn_end_ms = now_ms + quantum_ms
		Master.rd_begin_service(src, now_ms)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.landing_budget_sample(src, now_ms)
#endif
	// An indivisible unit larger than a normal tick share can start early
	// enough to fit under the hard ceiling, including on its first request.
	var/end_ms = Master.rd_tick_end_ms
	if(use_spare_tick && reserve_ms <= 2 && !RD_BEFORE_MASTER && !RD_QUEUE_BACKLOG && !peer_count)
		end_ms = max(end_ms, min(RD_PLANET_WALL_CEILING_MS, 100 * world.tick_lag - max(4, world.tick_lag * 10) - Master.rd_update_playing_output()))
	if(now_ms >= end_ms)
		return TRUE
	if(reserve_ms)
		var/reserve_end_ms = reserve_ms >= RD_PLANET_TICK_CEILING * world.tick_lag ? RD_PLANET_WALL_CEILING_MS : end_ms
		if(now_ms + reserve_ms >= reserve_end_ms)
			return TRUE
	var/due = peer_count > 0 && now_ms >= turn_end_ms
	if(!due && !reserve_ms && fast_budget && !active_ruin && !playing_share && !GLOB.rd_planet_pacing && !legacy_ruin_budget)
		var/fast_end_ms = peer_count > 0 ? min(end_ms, turn_end_ms) : end_ms
		fast_end_pct = fast_end_ms / world.tick_lag
		fast_tick = world.time
		fast_epoch = Master.rd_budget_epoch
	return due

/datum/rd_planet_plan/proc/check_budget(reserve_ms = 0)
	if(!build_owner_valid())
		return yield_cancelled()
	if(!reserve_ms && fast_tick == world.time && fast_epoch == Master.rd_budget_epoch && TICK_USAGE_REAL < fast_end_pct)
		return TRUE
	if(budget_due(reserve_ms) || (legacy_ruin_budget && Master.map_loading))
		return yield_budget(reserve_ms)
	return TRUE

/// Always FALSE, and at once while the tick has room, so a caller that checks can unwind.
/// Generators that ignore the answer finish what they started. They must still hand the tick back.
/datum/rd_planet_plan/proc/yield_cancelled()
	fast_tick = -1
	if(Master.rd_service_owner == src)
		Master.rd_end_service()
	if((src in Master.rd_playing_queue) || (src in Master.rd_budget_waiters))
		Master.rd_playing_queue -= src
		Master.rd_budget_waiters -= src
		Master.rd_budget_epoch++
	waiting_since = null
	waiting_reserve_ms = null
	var/now_ms = TICK_USAGE_REAL * world.tick_lag
	if(cancelled_tick == world.time && now_ms >= cancelled_end_ms)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.on_worldgen_slice_yield()
#endif
		sleep(world.tick_lag)
		Master.rd_after_master()
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.on_worldgen_slice_start()
#endif
		now_ms = TICK_USAGE_REAL * world.tick_lag
	if(cancelled_tick != world.time)
		cancelled_tick = world.time
		// Half a quiet tick, the shared floor on a busy one, a token step on an overrun one.
		cancelled_end_ms = now_ms >= RD_PLANET_WALL_CEILING_MS ? now_ms + 4 : max(now_ms + Master.rd_busy_floor_ms(), world.tick_lag * 50)
	return FALSE

/// Parsed readers and atom initializers have returned their globals before entering.
/// sleep(0) puts this continuation behind the VM's other due tasks in the same tick.
/datum/rd_planet_plan/proc/yield_budget(reserve_ms = 0, next_tick = FALSE)
	if(!build_owner_valid())
		return yield_cancelled()
	fast_tick = -1
	if(use_playing_budget())
		return yield_playing_tick(reserve_ms, next_tick)
	if(recipe_headroom && reserve_ms < min(RD_PLANET_FULL_INSTALL_RESERVE_MS, world.tick_lag * 70))
		return yield_recipe_tick(reserve_ms, next_tick)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.on_worldgen_slice_yield()
	var/wp244_t0 = SSrustdream_bench?.wp244_active ? rustg_time_milliseconds("wp244_clock") : null
#endif
	if(legacy_ruin_budget && !length(rd_ho_active_sessions) && !rd_ho_in_commit)
		do
			sleep(world.tick_lag)
			if(!build_owner_valid())
#ifdef RUSTDREAM_BENCH
				if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
					SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
#endif
				return FALSE
		while(Master.map_loading || Master.rd_map_reader)
#ifdef RUSTDREAM_BENCH
		if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
			SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
#endif
		return TRUE
	var/now_ms = TICK_USAGE_REAL * world.tick_lag
	if(Master.rd_service_owner == src)
		Master.rd_end_service()
	open_budget_tick(now_ms)
	var/start_tick = world.time
	waiting_since = start_tick
	waiting_reserve_ms = reserve_ms
	Master.rd_budget_waiters |= src
	Master.rd_budget_epoch++
	var/large_unit = reserve_ms >= RD_PLANET_TICK_CEILING * world.tick_lag
	var/handoff = !next_tick && now_ms < min(100 * world.tick_lag, Master.rd_tick_end_ms) && now_ms + reserve_ms < (large_unit ? RD_PLANET_WALL_CEILING_MS : Master.rd_tick_end_ms)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.landing_budget_stop(src, handoff ? "peer" : (reserve_ms ? "headroom" : "tick"))
#endif
	if(handoff)
		sleep(0)
	// A large atomic operation may exceed the soft target on a fresh turn,
	// but its full reserve must still fit under the hard wall ceiling.
	while(TRUE)
		if(!build_owner_valid())
			Master.rd_budget_waiters -= src
			Master.rd_budget_epoch++
#ifdef RUSTDREAM_BENCH
			if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
				SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
#endif
			return FALSE
		if(active_ruin)
			Master.rd_budget_waiters -= src
			Master.rd_budget_epoch++
			if(!check_ruin_turn())
#ifdef RUSTDREAM_BENCH
				if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
					SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
#endif
				return FALSE
			Master.rd_budget_waiters |= src
			Master.rd_budget_epoch++
		if(late_running && !urgent_ruin && !rd_ho_in_commit && !cancel_ruins && Master.rd_has_foreground_planet_work(src))
			if(Master.rd_service_owner == src)
				Master.rd_end_service()
			Master.rd_budget_waiters -= src
			Master.rd_budget_epoch++
			start_tick = world.time
			waiting_since = start_tick
			sleep(world.tick_lag)
			continue
		Master.rd_budget_waiters |= src
		now_ms = TICK_USAGE_REAL * world.tick_lag
		open_budget_tick(now_ms)
		var/waited_skip = world.time >= start_tick + RD_PLANET_SKIP_LIMIT * world.tick_lag
		var/entry_cap_ms = waited_skip ? max(Master.rd_tick_end_ms, min(RD_PLANET_WALL_CEILING_MS, now_ms + max(1, Master.rd_busy_floor_ms() - Master.rd_active_service_ms()))) : min(100 * world.tick_lag, Master.rd_tick_end_ms)
		var/reserve_end_ms = (large_unit || world.time != start_tick) ? max(RD_PLANET_WALL_CEILING_MS, reserve_ms + 2) : Master.rd_tick_end_ms
		if((!next_tick || world.time != start_tick) && (now_ms < entry_cap_ms || (waited_skip && Master.rd_active_service_ms() == 0)) && (now_ms + reserve_ms < reserve_end_ms || (waited_skip && Master.rd_active_service_ms() == 0)))
			if(waited_skip && Master.rd_tick_end_ms <= now_ms)
				Master.rd_tick_end_ms = min(RD_PLANET_WALL_CEILING_MS, now_ms + max(2, Master.rd_busy_floor_ms() - Master.rd_active_service_ms()))
			break
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.landing_wait(src, reserve_ms ? "headroom" : "tick")
#endif
		sleep(world.tick_lag)
		// Queue order lets the MC spend its reduced allowance first. On recovery
		// it leaves the queue for the following tick, including for large units.
		Master.rd_after_master()
	Master.rd_budget_waiters -= src
	Master.rd_budget_epoch++
	var/peer_count = length(Master.rd_budget_waiters) + length(Master.rd_playing_queue)
	var/quantum_ms = peer_count > 0 ? min(RD_PLANET_QUANTUM_MS, max(2, Master.rd_busy_floor_ms() / (peer_count + 1))) : RD_PLANET_QUANTUM_MS
	turn_tick = world.time
	turn_end_ms = now_ms + quantum_ms
	Master.rd_begin_service(src, now_ms)
#ifdef RUSTDREAM_BENCH
	if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
	SSrustdream_bench?.landing_wait(src, null)
	SSrustdream_bench?.landing_budget_sample(src, now_ms)
	SSrustdream_bench?.on_worldgen_slice_start()
#endif
	return TRUE

/datum/rd_planet_plan/proc/build_owner_valid()
	return !cancel_ruins && !QDELETED(src) && (!owner_planet || (!QDELETED(owner_planet) && !owner_planet.rd_build_cancelled)) && (!recipe_ticket || recipe_ticket == SSovermap.worldgen_active_ticket) && (!site || (!QDELETED(site) && site.owner))

/// Whether a cancelled ruin stamp can still slice through initializing atoms it already
/// placed on the map before releasing the footprint to teardown.
/datum/rd_planet_plan/proc/can_drain_init()
	return !QDELETED(src) && (!owner_planet || !QDELETED(owner_planet)) && (!site || !QDELETED(site))

/datum/rd_planet_plan/proc/begin_stamp()
	if(!rd_active_stamps)
		stamp_planet = site?.owner || owner_planet
		RegisterSignal(src, COMSIG_PREQDELETED, PROC_REF(defer_stamp_deletion))
		if(stamp_planet)
			RegisterSignal(stamp_planet, COMSIG_PREQDELETED, PROC_REF(defer_stamp_deletion))
	rd_active_stamps++

/datum/rd_planet_plan/proc/defer_stamp_deletion(datum/source, force)
	SIGNAL_HANDLER
	cancel_ruins = TRUE
	if(source == stamp_planet)
		stamp_planet.rd_build_cancelled = TRUE
	LAZYINITLIST(stamp_delete_requests)
	stamp_delete_requests[source] = force || stamp_delete_requests[source] || FALSE
	return TRUE

/datum/rd_planet_plan/proc/end_stamp()
	if(--rd_active_stamps)
		return
	var/obj/structure/overmap/planet/planet = stamp_planet
	if(planet)
		UnregisterSignal(planet, COMSIG_PREQDELETED)
	UnregisterSignal(src, COMSIG_PREQDELETED)
	stamp_planet = null
	for(var/datum/request as anything in stamp_delete_requests)
		addtimer(CALLBACK(GLOBAL_PROC, GLOBAL_PROC_REF(qdel), request, stamp_delete_requests[request]), 0)
	stamp_delete_requests = null
	if(close_stamps_when_idle && planet?.rd_ruin_budget == src)
		close_stamps_when_idle = FALSE
		planet.rd_end_ruins()

/// This initializer's scheduler may drain constructed atoms after cancellation. Other users of
/// the owning plan keep the original cancellation, yard, deferred callbacks and service state.
/datum/rd_planet_plan/init_drain
	var/datum/rd_planet_plan/stamp_owner

/datum/rd_planet_plan/init_drain/New(datum/rd_planet_plan/owner)
	..()
	stamp_owner = owner
	mob_reserve_ms = owner.mob_reserve_ms
	playing_share = owner.playing_share
	playing_share_limit = owner.playing_share_limit
	recipe_headroom = owner.recipe_headroom
	legacy_ruin_budget = owner.legacy_ruin_budget
	use_spare_tick = owner.use_spare_tick

/datum/rd_planet_plan/init_drain/build_owner_valid()
	return !QDELETED(src) && stamp_owner?.can_drain_init()

/datum/rd_planet_plan/init_drain/Destroy()
	stamp_owner = null
	return ..()

/// Claim the empty terrain rectangle using the strongest available bridge.
/datum/rd_planet_plan/proc/install(area/overmap_encounter/planetoid/ground, datum/map_footprint/footprint)
	site = footprint
	// A wide build runs through many ticks with pending lighting, atmos and
	// network publication after DM yields. Leave the normal queue headroom.
	use_spare_tick = site.is_exclusive_planet() && site.tenant_class != MAP_TENANT_CLASS_LARGE_PLANET
	surface = ground
	if(site.get_width() != size || site.get_height() != size)
		return decline_build("Planet plan dimensions differ from the claimed slot")
	if(!check_substrate_bounds(site))
		return FALSE
	var/datum/map_generator/planet_generator/generator = surface.map_generator
	if(ispath(generator))
		generator = new generator
		surface.map_generator = generator
	var/datum/planet/definition = surface.planet_type
	var/list/level_rows = definition.rd_level_specs()
	var/list/area_pair = definition.classic_level_areas(1, LAZYACCESS(level_rows, 1), surface.type)
	var/cave_type = area_pair[2]
	if(use_level_commit)
		if(stack_levels > 1 || site.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET)
			return install_stack_terrain()
		var/eligible = rd_can_commit_planet() && prepare_dense_substrate(site)
		if(eligible)
			cave = new cave_type(null, GET_Z_PLANE_OFFSET(site.z_value), FALSE, definition)
			cave.map_generator = generator
		if(use_playing_budget() && can_use_level_bands(site))
			var/can_band = !length(substrate_watches?[site]) && !length(substrate_corners?[site])
			if(!claim_stack_commit_tick(can_band ? 2 : RD_PLANET_NATIVE_RESERVE_MS, site, can_band))
				QDEL_NULL(cave)
				return FALSE
		else
			check_budget(RD_PLANET_NATIVE_RESERVE_MS)
		if(!eligible || !can_replace_substrate())
			QDEL_NULL(cave)
			use_level_commit = FALSE
			if(!check_substrate_bounds(site))
				return FALSE
			if(!info["terrain"])
				// The old parent bridge has no callback-preserving terrain rows.
				return decline_build("Parent terrain plan cannot replace this substrate")
	if(use_level_commit)
		if(!install_committed_terrain())
			return FALSE
	else if(!info["terrain"])
		return decline_build("Worker terrain plan has no terrain rows")
	else
		if(info["cave_tiles"])
			cave = new cave_type(null, GET_Z_PLANE_OFFSET(site.z_value), FALSE, definition)
			cave.map_generator = generator
		var/installed = 0
		while(installed < info["terrain"])
			var/list/rows = RD_CALL("rd_planet_take")(job, "terrain", 32)
			if(!length(rows))
				return decline_build("Incomplete worker terrain")
			for(var/list/row as anything in rows)
				if(!RD_CHECK_BUDGET(src) || !build_owner_valid())
					return FALSE
				var/turf/tile = locate(site.low_x + row[1], site.low_y + row[2], site.z_value)
				var/area/destination = row[6] ? cave : surface
				tile.change_area(tile.loc, destination)
				// The worker chose this wall's ore: skip its random roll.
				if(ispath(row[4], /turf/closed/mineral/random))
					// A failed placement keeps the coordinate (a turf ref is its coordinate).
					tile = rd_install_new_turf(CALLBACK(generator, TYPE_PROC_REF(/datum/map_generator/planet_generator, place_biome_turf), tile, row[4], row[6]), RD_INSTALL_WORKER_ORE) || tile
				else
					tile = generator.place_biome_turf(tile, row[4], row[6])
				tile.generating_biome = SSmapping.biomes[row[5]]
				tile.planet_river = row[7]
				if(ismineralturf(tile))
					var/turf/closed/mineral/rock = tile
					if(row[8])
						rock.Change_Ore(row[8])
						rock.mineralAmt = row[9]
					if(row[10])
						rock.turf_type = row[10]
				installed++
		surface.reg_in_areas_in_z()
		cave?.reg_in_areas_in_z()
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.mode == "compare_dm")
		SSrustdream_bench.distribution_installs++
		SSrustdream_bench.distribution_terrain_seed = seed
#endif
	return TRUE

/datum/rd_planet_plan/proc/populate(obj/structure/overmap/planet/owner, list/areas)
	var/list/candidates = list()
	var/strip_top = owner.get_dock_strip_top_y(site.level)
	var/list/kinds = list("bleed", "objects", "mobs", "spawners", "megafauna", "anomalies")
	for(var/kind in kinds)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_begin("populate_[kind]")
		var/wp244_prev_tag = SSrustdream_bench?.wp244_init_tag
		if(SSrustdream_bench?.wp244_active)
			SSrustdream_bench.wp244_init_tag = "populate_[kind]"
#endif
		var/remaining = info[kind]
		var/use_native_objects = kind == "objects" && remaining > 0 && rd_has("planet_populate_native") && rd_has("probe")
#ifdef RUSTDREAM_BENCH
		if(use_native_objects && !isnull(SSrustdream_bench?.distribution_sites))
			use_native_objects = FALSE
#endif
		if(use_native_objects)
			rd_certify_populate_objects(RD_CALL("rd_planet_object_types")(job), src)
			while(remaining > 0)
				if(!RD_CHECK_BUDGET(src) || !build_owner_valid())
#ifdef RUSTDREAM_BENCH
					if(SSrustdream_bench?.wp244_active)
						SSrustdream_bench.wp244_init_tag = wp244_prev_tag
					SSrustdream_bench?.wp244_phase_end("populate_[kind]")
#endif
					return FALSE
				var/list/step = RD_CALL("rd_planet_populate_objects")(job, site.z_value, site.low_x, site.low_y, strip_top, areas, 2000)
				if(!islist(step))
					break
#ifdef RUSTDREAM_BENCH
				if(GLOB.rustdream_bench_counting)
					GLOB.rustdream_bench_atoms_created += step["spawned"]
#endif
				remaining -= step["processed"]
				var/list/fallback = step["fallback"]
				if(length(fallback))
					for(var/list/row as anything in fallback)
						if(!RD_CHECK_BUDGET(src) || !build_owner_valid())
#ifdef RUSTDREAM_BENCH
							if(SSrustdream_bench?.wp244_active)
								SSrustdream_bench.wp244_init_tag = wp244_prev_tag
							SSrustdream_bench?.wp244_phase_end("populate_[kind]")
#endif
							return FALSE
						var/turf/tile = locate(site.low_x + row[1], site.low_y + row[2], site.z_value - row[3] + 1)
						if(!tile || tile.density || (tile.turf_flags & TURF_BLOCKS_POPULATE_TERRAIN_FLORAFEATURES))
							continue
						var/spawn_type = row[4]
						new spawn_type(tile)
				if(step["done"] || !step["processed"])
					if(step["done"])
						remaining = 0
					break
		while(remaining > 0)
			var/list/rows = RD_CALL("rd_planet_take")(job, kind, min(remaining, 32))
			if(!length(rows))
#ifdef RUSTDREAM_BENCH
				if(SSrustdream_bench?.wp244_active)
					SSrustdream_bench.wp244_init_tag = wp244_prev_tag
				SSrustdream_bench?.wp244_phase_end("populate_[kind]")
#endif
				log_mapping("Incomplete worker [kind] plan for [owner].")
				return FALSE
			remaining -= length(rows)
			for(var/list/row as anything in rows)
				if(!RD_CHECK_BUDGET(src) || !build_owner_valid())
#ifdef RUSTDREAM_BENCH
					if(SSrustdream_bench?.wp244_active)
						SSrustdream_bench.wp244_init_tag = wp244_prev_tag
					SSrustdream_bench?.wp244_phase_end("populate_[kind]")
#endif
					return FALSE
				var/depth = row[3]
				var/turf/tile = locate(site.low_x + row[1], site.low_y + row[2], site.z_value - depth + 1)
				if(!tile || !areas[tile.loc])
					continue
				if((depth > 1 || tile.y > strip_top) && (tile.turf_flags & NO_RUINS))
					continue // A live template has claimed even its unchanged yard cells.
				if(kind == "bleed")
					tile.update_ambient_bleed()
					continue
				var/datum/biome/biome = tile.generating_biome
				if(tile.density || tile.planet_river || !biome || !(tile.type in biome.open_turf_types))
					continue
				var/spawn_type = row[4]
				switch(kind)
					if("objects")
						if(tile.turf_flags & TURF_BLOCKS_POPULATE_TERRAIN_FLORAFEATURES)
							continue
						new spawn_type(tile)
					if("mobs")
						candidates[tile] = spawn_type
					else
						if(tile.turf_flags & NO_RUINS)
							continue
						if(kind == "anomalies")
							if((locate(/obj/structure) in tile) || (locate(/mob/living) in tile))
								continue
							new spawn_type(tile)
						else
							var/datum/npc_spawn_context/context = new(surface.map_generator, owner.zone_band, "auto", source_turf = tile)
							spawn_npc_in_zone(spawn_type, tile, context)
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.distribution_site(kind == "objects" ? ((spawn_type in biome.flora_spawn_list) ? "flora" : "features") : kind, tile, spawn_type)
#endif
#ifdef RUSTDREAM_BENCH
		if(SSrustdream_bench?.wp244_active)
			SSrustdream_bench.wp244_init_tag = wp244_prev_tag
		SSrustdream_bench?.wp244_phase_end("populate_[kind]")
#endif
	var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[owner.planet_key]
	tracker.surface_spawn_turfs = candidates
	return TRUE

/datum/rd_planet_plan/proc/finish_lighting()
	if(SSlighting.rd_native)
		return // The next engine boundary publishes the lights. SSlighting owns the cursor.
	if(committed_areas)
		// Each cave/ruin object has already entered the lighting subsystem.
		for(var/datum/lighting_object/light as anything in SSlighting.objects_queue.Copy())
			if(!QDELETED(light) && light.needs_update && site.contains_turf(light.affected_turf))
				light.update()
			if(!check_budget())
				return
		return
	for(var/turf/tile as anything in site.get_block())
		if(!check_budget())
			return
		if(tile.lighting_object?.needs_update)
			tile.lighting_object.update()

/datum/rd_planet_plan/proc/create_template_corpses(list/markers)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("corpses")
	var/wp244_prev_tag = SSrustdream_bench?.wp244_init_tag
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "ruin_corpse"
#endif
	for(var/obj/effect/mob_spawn/corpse/human/marker as anything in markers)
		if(!check_budget())
			break
		if(QDELETED(marker) || !site.contains_turf(get_turf(marker)))
			continue
		marker.rd_spawn_budget = src
		marker.create()
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = wp244_prev_tag
	SSrustdream_bench?.wp244_ruin_step_end("corpses")
#endif

/datum/rd_planet_plan/proc/finish_template_appearances(list/requests)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("appearances")
	var/wp244_prev_tag = SSrustdream_bench?.wp244_init_tag
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "ruin_appearance"
#endif
	for(var/list/request as anything in requests)
		if(!check_budget())
			break
		set_dynamic_human_appearance(request, src)
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = wp244_prev_tag
	SSrustdream_bench?.wp244_ruin_step_end("appearances")
#endif

#ifdef RUSTDREAM_BENCH
/// One synchronous call, measured only if control returned in its starting tick.
/datum/rd_planet_plan/proc/profile_eager_step(step, class, start_tick, start_usage)
	if(start_tick != world.time)
		return
	var/elapsed = TICK_USAGE_TO_MS(start_usage)
	if(elapsed >= world.tick_lag * 50)
		log_world("rd-eager-step wt=[world.time] step=[step] type=[class] ms=[round(elapsed, 0.1)]")
#endif

#ifdef UNIT_TESTS
/// Witness the actual parsed-map critical section on the gas-station fixture.
/datum/rd_planet_plan/ruin_reader_test
	fast_budget = FALSE
	var/reader_slices = 0
	var/took_map_loading = FALSE

/datum/rd_planet_plan/ruin_reader_test/budget_due(reserve_ms = 0)
	. = ..()
	if(Master.rd_map_reader?.rd_budget == src)
		took_map_loading ||= Master.map_loading
		if(.)
			reader_slices++

/datum/unit_test/rd_planet_pair
	priority = TEST_LONGER
	var/pending = 2
	var/list/errors = list()

/datum/unit_test/rd_planet_pair/proc/on_built(obj/structure/overmap/planet/target, success)
	SIGNAL_HANDLER
	UnregisterSignal(target, COMSIG_VOIDCREW_SITE_LOAD_FINISHED)
	if(!success || !target.rd_built)
		errors += "[target.type]: v2 build failed"
	pending--

/// Reproduce the six active pumps that ran before their pipelines existed during
/// a live gas-station stamp. Use the same queued loader as the build.
/datum/unit_test/rd_planet_pair/proc/check_gas_station(obj/structure/overmap/planet/owner)
	var/datum/map_template/ruin/lavaland/lizgas/station
	for(var/key in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[key]
		if(istype(ruin, /datum/map_template/ruin/lavaland/lizgas))
			station = ruin
			break
	if(!station)
		return FALSE
	var/datum/map_footprint/fp = owner.footprint
	var/turf/center = locate(fp.low_x + 30, fp.low_y + 30, fp.z_value)
	var/datum/rd_planet_plan/ruin_reader_test/budget = new
	owner.rd_build = budget
	owner.rd_build.site = fp
	owner.rd_begin_ruins()
	var/placed = station.load(center, centered = TRUE)
	var/reader_yielded = budget.reader_slices && !budget.took_map_loading && !Master.rd_map_reader
	// Drive the same deferred appearance path even when the chosen ruins contain no undead.
	var/datum/rd_template_load/receipt = new
	receipt.begin_deferred(budget, list(center.x, center.y, center.z, center.x, center.y, center.z))
	var/mob/living/basic/zombie/zombie = new(center)
	var/list/requests = receipt.appearances
	receipt.end_deferred()
	owner.rd_build.finish_template_appearances(requests)
	var/zombie_ready = length(requests) && zombie.icon == 'icons/mob/human/human.dmi' && length(zombie.overlays)
	qdel(zombie)
	owner.rd_end_ruins()
	QDEL_NULL(owner.rd_build)
	if(!placed || !reader_yielded || !zombie_ready)
		return FALSE
	var/connected = 0
	for(var/turf/tile as anything in station.get_affected_turfs(center, TRUE))
		for(var/obj/machinery/atmospherics/components/binary/pump/on/pink/pump in tile)
			if(pump.rd_template_atmos_pending || !pump.parents[2]?.air)
				return FALSE
			connected++
	return connected >= 1

/datum/unit_test/rd_planet_pair/Run()
	if(!rd_has("planet", 2))
		return
	var/obj/structure/overmap/planet/lava/a = allocate(/obj/structure/overmap/planet/lava, SSovermap.get_unused_overmap_square())
	var/obj/structure/overmap/planet/ice/b = allocate(/obj/structure/overmap/planet/ice, SSovermap.get_unused_overmap_square())
	a.zone_band = ZONE_YELLOW
	b.zone_band = ZONE_YELLOW
	a.rd_add_course(src)
	var/first_job = a.rd_prewarm?.job
	if(!(first_job && !a.footprint))
		return TEST_FAIL("Course submission must not claim a slot.")
	a.rd_add_course(b)
	a.rd_remove_course(src)
	if(a.rd_prewarm?.job != first_job)
		return TEST_FAIL("Replot cancelled another ship's job.")
	a.rd_remove_course(b)
	TEST_ASSERT_NULL(a.rd_prewarm, "Last departed course retained the job.")
	a.rd_add_course(src)
	a.rd_remove_course(src, arrived = TRUE)
	TEST_ASSERT_NOTNULL(a.rd_prewarm, "Autopilot arrival freed its job before asynchronous docking.")
	b.rd_add_course(src)
	b.rd_add_course(a)
	var/lava_job = a.rd_prewarm.job
	var/ice_job = b.rd_prewarm?.job
	RegisterSignal(a, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(on_built))
	RegisterSignal(b, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(on_built))
	// A arrives before the worker poll. B builds solely on the strength of its course.
	a.start_level_load()
	var/overlapped = FALSE
	var/reused_jobs = FALSE
	var/timeout = world.time + 5 MINUTES
	while(pending && world.time < timeout)
		if(a.rd_build?.site && b.rd_build?.site)
			overlapped = TRUE
			reused_jobs = a.rd_build.job == lava_job && b.rd_build.job == ice_job
			if(LAZYACCESS(b.rd_courses, REF(a)))
				b.rd_remove_course(a, arrived = TRUE)
				if(!(b.load_level() && b.rd_build?.job == ice_job))
					return TEST_FAIL("An arrival mid-build did not join the existing load.")
				b.rd_remove_course(src)
				if(b.rd_approach_release_at != world.time + 2 MINUTES)
					return TEST_FAIL("Last course leaving mid-build did not start its grace.")
				b.rd_add_course(src)
		sleep(world.tick_lag)
	if(!(!pending && !length(errors)))
		return TEST_FAIL("Concurrent builds failed: [jointext(errors, ", ")]")
	if(!(overlapped))
		return TEST_FAIL("The two builds never owned active terrain plans at the same time.")
	if(!(reused_jobs))
		return TEST_FAIL("Arrival discarded a prewarmed job.")
	if(!(!b.despawn_timer_id && !b.can_release_interior()))
		return TEST_FAIL("A surface with an inbound ship could be released.")
	b.rd_remove_course(src)
	var/grace = b.get_interior_hold_remaining()
	if(!(grace > 0 && grace <= 2 MINUTES && !b.can_release_interior()))
		return TEST_FAIL("An abandoned approach did not arm and protect its grace.")
	b.rd_add_course(src)
	TEST_ASSERT_NULL(b.despawn_timer_id, "Renewing a course did not disarm teardown.")
	b.rd_remove_course(src)
	if(!(a.footprint != b.footprint && !a.footprint.contains_turf(b.reserve_dock.loc)))
		return TEST_FAIL("Sites overlapped.")
	for(var/obj/structure/overmap/planet/owner as anything in list(a,b))
		if(!(owner.loaded && owner.footprint.contains_turf(owner.reserve_dock.loc) && owner.footprint.contains_turf(owner.reserve_dock_secondary.loc)))
			return TEST_FAIL("Bad dock ownership.")
		TEST_ASSERT_NOTNULL(owner.weather_site, "Missing weather registration.")
		var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[owner.planet_key]
		if(!(tracker?.footprint == owner.footprint && length(tracker.surface_spawn_turfs)))
			return TEST_FAIL("Missing local mob candidates.")
		var/ore = 0
		var/rivers = 0
		for(var/turf/tile as anything in owner.footprint.get_block())
			if(tile.planet_river)
				rivers++
			if(ismineralturf(tile))
				var/turf/closed/mineral/wall = tile
				if(wall.mineralType)
					ore++
		if(!(ore && rivers))
			return TEST_FAIL("Missing ore or river on [owner.type].")
		TEST_NOTICE(src, "[owner.type]: [ore] ore walls, [rivers] river tiles, [length(tracker.surface_spawn_turfs)] mob candidates.")
	if(!(check_gas_station(a)))
		return TEST_FAIL("The gas-station fixture failed to connect its pump or finish the zombie appearance.")
	// A hot spring in a lava ruin continues a filter animation during Initialize.
	var/turf/spring = locate(a.footprint.low_x + 2, a.footprint.low_y + 2, a.footprint.z_value)
	spring = spring.ChangeTurf(/turf/open/water/hot_spring/lavaland_atmos)
	if(!spring.get_filter("hot_spring_waves"))
		return TEST_FAIL("The hot spring lost its named wave filter.")
	var/turf/other_dock = b.reserve_dock.loc
	var/area/other_area = other_dock.loc
	if(!(a.unload_level()))
		return TEST_FAIL("First teardown failed.")
	if(!(b.reserve_dock?.loc == other_dock && other_dock.loc == other_area && b.footprint.contains_turf(other_dock)))
		return TEST_FAIL("First teardown damaged its neighbour.")
	// Advance the grace for this fixture only. The real release still checks the berths and occupants.
	b.cancel_despawn_timer()
	b.rd_approach_release_at = world.time
	if(!(b.unload_level()))
		return TEST_FAIL("Second teardown failed.")
#endif
