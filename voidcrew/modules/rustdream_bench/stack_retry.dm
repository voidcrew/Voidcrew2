#ifdef RUSTDREAM_BENCH
/// Bench-only overrides applied strictly while `mode == "stack_retry"` runs, with zero new
/// DM types so compiled DMB class IDs (and canonical classic_parity hashes) never shift.
/// Making snow/deep/full surface caves dense ensures the 40x40 asteroid ruin isolates cave
/// pockets (triggering [RD_E_RUINS_ISOLATE] on both routes) while the 3x6 phonebooth fits
/// cleanly on the retry seed.
/datum/map_generator/planet_generator/snow/New()
	..()
	if(SSrustdream_bench?.stack_retry_active)
		mountain_height = -1
		initial_closed_chance = 85
		smoothing_iterations = 0

/datum/planet_ruins/snow/full/New()
	..()
	if(SSrustdream_bench?.stack_retry_active)
		budget_multiplier = 0.2
		mineral_budget = 0
		templates = list(
			/datum/map_template/ruin/icemoon/asteroid,
			/datum/map_template/ruin/icemoon/frozen_phonebooth,
		)

/datum/planet/snow/deep/full/rd_type_handle(version = 1)
	if(!SSrustdream_bench?.stack_retry_active)
		return ..()
	if(!(version in list(1, 2)) || !rd_has("planet", version))
		return 0
	var/use_images = version == 2 && rd_can_commit_planet()
	var/list/spec = rd_spec(version)
	if(isnull(spec))
		return 0
	if(use_images)
		var/list/classes = spec["tile_classes"]
		for(var/turf/open/path as anything in rd_reviewed_turfs())
			if(classes[path])
				rd_register_image_context(path, classes[path])
	return RD_CALL("rd_planet_define")(spec)

/datum/planet/snow/deep/full/rd_classic_recipe_handle()
	if(!SSrustdream_bench?.stack_retry_active)
		return ..()
	if(!rd_has("recipe"))
		return 0
	var/list/spec_args = rd_classic_recipe_spec(FALSE, rd_can_commit_planet())
	if(isnull(spec_args))
		return 0
	var/result = RD_CALL("rd_recipe_define")(spec_args[1], spec_args[2], spec_args[3], spec_args[4])
	return isnum(result) && result > 0 ? result : 0

/datum/controller/subsystem/rustdream_bench/proc/run_stack_retry_arm(use_classic, seed, list/errors)
	var/label = use_classic ? "classic_recipe" : "old_v2"
	CONFIG_SET(flag/rustdream_classic_recipes, !!use_classic)
	var/turf/spot = SSovermap.get_unused_overmap_square()
	if(!spot)
		errors += "[label]: no unused overmap square"
		return list("route" = label, "error" = "no unused overmap square")
	var/obj/structure/overmap/planet/ice/deep/full/target = new(spot)
	target.zone_band = zone_band
	target.preserve_level = FALSE
	target.apply_planet_identity()
	LAZYSET(busy_seeds, target, seed)
	stack_retry_active = TRUE

	var/start_runtimes = GLOB.total_runtimes
	rustg_time_reset("stack_retry_arm")
	rand_seed(seed)
	var/load_err = target.load_level()
	var/load_ms = round(rustg_time_milliseconds("stack_retry_arm"), 0.01)

	var/deadline = world.time + 2 MINUTES
	while(target.rd_build && world.time < deadline)
		sleep(world.tick_lag)
	var/settled_ms = round(rustg_time_milliseconds("stack_retry_arm"), 0.01)
	var/build_runtimes = GLOB.total_runtimes - start_runtimes
	stack_retry_active = FALSE

	var/list/metrics = islist(target.rd_stack_last_metrics) ? target.rd_stack_last_metrics.Copy() : null
	var/fp_width = target.footprint?.get_width()
	var/fp_levels = length(target.footprint?.get_stack_z_values())
	var/planned_ruins = target.rd_planned_ruins
	var/stamped_ruins = target.rd_stamped_ruins
	var/used_classic = !!target.rd_last_classic_recipe
	var/built_ok = !load_err && target.loaded && target.rd_built && target.rd_native_ground && !target.rd_build

	if(!built_ok)
		errors += "[label]: load failed (load_err=[load_err], loaded=[target.loaded], rd_built=[target.rd_built], native=[target.rd_native_ground], pending_build=[!!target.rd_build])"
	if(used_classic != !!use_classic)
		errors += "[label]: used_classic_recipe=[used_classic], expected [!!use_classic]"
	if(fp_width != PLANET_FULL_SIZE || fp_levels != 3)
		errors += "[label]: unexpected footprint [fp_width]x[fp_levels], expected [PLANET_FULL_SIZE]x3"
	if(!islist(metrics) || metrics["worker_attempts"] < 2)
		errors += "[label]: expected worker_attempts >= 2 (retry), got [metrics?["worker_attempts"]]"
	if(!islist(metrics) || metrics["seed"] == seed)
		errors += "[label]: accepted seed stayed [seed] instead of advancing on retry"
	if(planned_ruins < 1 || stamped_ruins != planned_ruins)
		errors += "[label]: ruins stamped=[stamped_ruins] planned=[planned_ruins]"
	if(!islist(metrics) || !length(metrics["links"]))
		errors += "[label]: missing vertical stack links"
	if(build_runtimes)
		errors += "[label]: [build_runtimes] runtime(s) during build"

	target.cancel_despawn_timer()
	target.rd_approach_release_at = world.time
	var/unloaded = target.unload_level()
	if(!unloaded || target.loaded || target.footprint)
		errors += "[label]: unload failed (unloaded=[unloaded], loaded=[target.loaded])"
	LAZYREMOVE(busy_seeds, target)
	qdel(target)

	return list(
		"route" = label,
		"requested_seed" = seed,
		"accepted_seed" = metrics?["seed"],
		"worker_attempts" = metrics?["worker_attempts"],
		"used_classic_recipe" = used_classic,
		"built_ok" = built_ok,
		"footprint_width" = fp_width,
		"footprint_levels" = fp_levels,
		"planned_ruins" = planned_ruins,
		"stamped_ruins" = stamped_ruins,
		"links_placed" = length(metrics?["links"]),
		"gen_ms" = metrics?["gen_ms"],
		"worker_wait_ms" = metrics?["worker_wait_ms"],
		"load_ms" = load_ms,
		"settled_ms" = settled_ms,
		"build_runtimes" = build_runtimes,
		"unloaded" = !!unloaded,
	)

/datum/controller/subsystem/rustdream_bench/proc/run_stack_retry()
	var/list/cfg = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
	var/retry_seed = isnum(cfg?["retry_seed"]) ? cfg["retry_seed"] : 42002
	var/saved_flag = CONFIG_GET(flag/rustdream_classic_recipes)
	var/list/errors = list()
	var/list/old_arm = run_stack_retry_arm(FALSE, retry_seed, errors)
	var/list/recipe_arm = run_stack_retry_arm(TRUE, retry_seed, errors)
	CONFIG_SET(flag/rustdream_classic_recipes, saved_flag)

	if(old_arm["worker_attempts"] != recipe_arm["worker_attempts"])
		errors += "worker_attempts diverged: old=[old_arm["worker_attempts"]] recipe=[recipe_arm["worker_attempts"]]"
	if(old_arm["accepted_seed"] != recipe_arm["accepted_seed"])
		errors += "accepted_seed diverged: old=[old_arm["accepted_seed"]] recipe=[recipe_arm["accepted_seed"]]"
	if(old_arm["planned_ruins"] != recipe_arm["planned_ruins"])
		errors += "planned_ruins diverged: old=[old_arm["planned_ruins"]] recipe=[recipe_arm["planned_ruins"]]"
	if(old_arm["links_placed"] != recipe_arm["links_placed"])
		errors += "links_placed diverged: old=[old_arm["links_placed"]] recipe=[recipe_arm["links_placed"]]"

	var/list/summary = list(
		"mode" = "stack_retry",
		"log_directory" = GLOB.log_directory,
		"subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()),
		"retry_seed" = retry_seed,
		"old_v2" = old_arm,
		"classic_recipe" = recipe_arm,
		"errors" = errors,
		"passed" = !length(errors),
	)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()
#endif
