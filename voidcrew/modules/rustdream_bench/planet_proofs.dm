#ifdef RUSTDREAM_BENCH

/datum/controller/subsystem/rustdream_bench
	/// When TRUE, connected_round runs run_failure_reclaim_proof() with live connected client(s).
	var/failure_reclaim_proof = FALSE
	/// When TRUE, rd_reader_for_load() appends parse receipts to rd_ruin_parse_log.
	var/rd_record_ruin_parses = FALSE
	var/list/rd_ruin_parse_log
	var/list/rd_ruin_stamp_snaps

/// Forces all four failure-reclaim cases (watchdog expiry, refused ruin, cancelled charting,
/// and client leaving mid-build) plus post-failure slot/level reuse and retained-release
/// fallback recovery, asserting zero leaked leases, zero retained slots, and zero stuck flags.
/datum/controller/subsystem/rustdream_bench/proc/run_failure_reclaim_proof()
	var/init_runtimes = GLOB.total_runtimes
	var/list/ss_init_ms = collect_subsystem_init_times()
	SSticker.delay_end = TRUE
	SSticker.roundend_check_paused = TRUE
	sleep(3 SECONDS)
	// Signal connected.py to connect the live load client for the client_left failure case.
	rustg_file_write("ready", "[out_dir]/load_ready.txt")

	// Enable 510x510 large planets so the proof exercises real large-planet leases and z-levels.
	CONFIG_SET(string/rustdream_big_planet, "ice")
	if(!SSmapping.rd_enable_large_planet())
		CRASH("failure_reclaim: rd_enable_large_planet() failed")

	var/list/builder_warm = null
	if(rd_ruin_builder_enabled())
		builder_warm = wp264_wait_builder_warm(list("ice"), ZONE_YELLOW, list(list(ZTRAIT_ICE_RUINS, ZONE_YELLOW)))

	var/list/cases = list()
	var/all_passed = TRUE

	// Helper: find a free overmap tile and create a fresh 510x510 large ice planet.
	var/obj/structure/overmap/planet/ice/big/target = new(SSovermap.get_unused_overmap_square())
	target.zone_band = ZONE_YELLOW
	target.worldgen_seed = base_seed + 11

	// ---- Case 1: Watchdog expiry ----
	cases["watchdog"] = proof_case_watchdog(target)
	if(!cases["watchdog"]["passed"])
		all_passed = FALSE

	// ---- Case 2: Refused ruin ----
	target.worldgen_seed = base_seed + 22
	cases["refused_ruin"] = proof_case_refused_ruin(target)
	if(!cases["refused_ruin"]["passed"])
		all_passed = FALSE

	// ---- Case 3: Cancelled charting ----
	target.worldgen_seed = base_seed + 33
	cases["cancelled_charting"] = proof_case_cancelled_charting(target)
	if(!cases["cancelled_charting"]["passed"])
		all_passed = FALSE

	// ---- Case 4: Client leaving mid-build ----
	target.worldgen_seed = base_seed + 44
	cases["client_left"] = proof_case_client_left(target)
	if(!cases["client_left"]["passed"])
		all_passed = FALSE

	// ---- Case 5: Clean build & unload reusing the returned levels + retained fallback recovery ----
	target.worldgen_seed = base_seed + 55
	cases["reuse_and_retained_recovery"] = proof_case_reuse_and_retained(target)
	if(!cases["reuse_and_retained_recovery"]["passed"])
		all_passed = FALSE

	qdel(target)

	var/list/report = list(
		"run_id" = run_id,
		"mode" = mode,
		"ruin_builder" = !!rd_ruin_builder_enabled(),
		"builder_warm" = builder_warm,
		"builder_aborts" = SSrd_ruin_builder?.live_aborts || 0,
		"builder_pool_end" = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null,
		"air_releasing_rects_end" = length(SSair?.rd_releasing_rects),
		"all_passed" = all_passed && !length(SSair?.rd_releasing_rects),
		"cases" = cases,
		"large_planet_leases_end" = SSovermap.large_planet_leases(),
		"retained_cleanups_end" = length(SSovermap.rd_retained_cleanups),
		"active_planet_builds_end" = length(SSovermap.rd_active_planet_builds),
		"world_maxx" = world.maxx,
		"world_maxy" = world.maxy,
		"world_maxz" = world.maxz,
		"init_runtimes" = init_runtimes,
		"total_runtimes_end" = GLOB.total_runtimes,
		"new_runtimes" = GLOB.total_runtimes - init_runtimes,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init_ms),
	)
	rustg_file_write(json_encode(report), "[out_dir]/failure_reclaim.json")
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("finished", "[out_dir]/load_finished.txt")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("rustdream_bench: failure_reclaim all_passed=[all_passed] leases_end=[SSovermap.large_planet_leases()] new_rt=[GLOB.total_runtimes - init_runtimes]")
	sleep(5)
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/proof_wait_reclaimed(obj/structure/overmap/planet/target, timeout_ds = 90 SECONDS)
	var/deadline = world.time + timeout_ds
	while(world.time < deadline)
		if(!target.loading && !target.unloading && !target.rd_reclaiming && !target.footprint && !target.mapzone && !target.rd_build && SSovermap.large_planet_leases() == 0 && !length(SSovermap.rd_retained_cleanups) && !length(SSair?.rd_releasing_rects))
			return TRUE
		sleep(world.tick_lag)
	return FALSE

/// Wait until `target` holds its large-planet lease (and when ruin builder is enabled, wait
/// until a handover session/prefetch/commit is actively in flight so abort/reclaim proves it).
/datum/controller/subsystem/rustdream_bench/proc/proof_wait_lease_or_handover(obj/structure/overmap/planet/target, timeout_ds = 90 SECONDS)
	var/claim_deadline = world.time + timeout_ds
	var/saw_lease = 0
	var/saw_ho = FALSE
	var/want_ho = rd_ruin_builder_enabled()
	while(world.time < claim_deadline && target.loading)
		if(target.footprint && SSovermap.large_planet_leases() > 0)
			saw_lease = SSovermap.large_planet_leases()
			if(!want_ho)
				break
			var/datum/rd_planet_plan/plan = target.rd_build
			if(plan && (length(plan.rd_ho_active_sessions) || plan.rd_ho_in_commit || plan.rd_ho_prefetch_job))
				saw_ho = TRUE
				break
		sleep(world.tick_lag)
	return list("lease" = saw_lease, "handover" = saw_ho)

/datum/controller/subsystem/rustdream_bench/proc/proof_case_watchdog(obj/structure/overmap/planet/target)
	var/orig_timeout = SSovermap.rd_planet_build_timeout
	var/rt_before = GLOB.total_runtimes
	var/t0 = world.time
	var/orig_defer = target.rd_defer_ruins
	if(rd_ruin_builder_enabled())
		target.rd_defer_ruins = FALSE
	// Start the build, let it claim its large-planet lease (and open a handover if builder is ON), then trip watchdog.
	target.start_level_load()
	var/list/wait_res = proof_wait_lease_or_handover(target, 90 SECONDS)
	var/saw_lease = wait_res["lease"]
	var/saw_ho = wait_res["handover"]
	SSovermap.rd_planet_build_timeout = 5
	target.rd_build_started_at = world.time - 10
	var/reclaimed = proof_wait_reclaimed(target, 90 SECONDS)
	SSovermap.rd_planet_build_timeout = orig_timeout
	target.rd_defer_ruins = orig_defer
	var/passed = saw_lease >= 1 && (!rd_ruin_builder_enabled() || saw_ho) && reclaimed && !target.loaded && !target.loading && !target.footprint && !target.mapzone && SSovermap.large_planet_leases() == 0 && !length(SSovermap.rd_retained_cleanups)
	return list(
		"passed" = passed,
		"saw_lease_during_build" = saw_lease,
		"saw_handover_in_flight" = saw_ho,
		"reclaimed" = reclaimed,
		"elapsed_s" = round((world.time - t0) / 10, 0.01),
		"leases_after" = SSovermap.large_planet_leases(),
		"retained_after" = length(SSovermap.rd_retained_cleanups),
		"air_rects_after" = length(SSair?.rd_releasing_rects),
		"loading_after" = target.loading,
		"loaded_after" = target.loaded,
		"runtimes" = GLOB.total_runtimes - rt_before,
	)

/datum/controller/subsystem/rustdream_bench/proc/proof_case_refused_ruin(obj/structure/overmap/planet/target)
	var/rt_before = GLOB.total_runtimes
	var/t0 = world.time
	target.rd_bench_force_refuse_ruin = TRUE
	var/result_msg = target.load_level()
	var/reclaimed = proof_wait_reclaimed(target, 30 SECONDS)
	var/passed = !isnull(result_msg) && reclaimed && !target.loaded && !target.loading && !target.footprint && !target.mapzone && SSovermap.large_planet_leases() == 0 && !length(SSovermap.rd_retained_cleanups)
	return list(
		"passed" = passed,
		"result_msg" = result_msg,
		"reclaimed" = reclaimed,
		"elapsed_s" = round((world.time - t0) / 10, 0.01),
		"leases_after" = SSovermap.large_planet_leases(),
		"retained_after" = length(SSovermap.rd_retained_cleanups),
		"loading_after" = target.loading,
		"loaded_after" = target.loaded,
		"runtimes" = GLOB.total_runtimes - rt_before,
	)

/datum/controller/subsystem/rustdream_bench/proc/proof_case_cancelled_charting(obj/structure/overmap/planet/target)
	var/rt_before = GLOB.total_runtimes
	var/t0 = world.time
	var/orig_defer = target.rd_defer_ruins
	if(rd_ruin_builder_enabled())
		target.rd_defer_ruins = FALSE
	var/obj/structure/overmap/ship/hull = length(SSovermap.simulated_ships) ? SSovermap.simulated_ships[1] : new /obj/structure/overmap/ship(SSovermap.get_unused_overmap_square())
	var/spawned_hull = !(hull in SSovermap.simulated_ships)
	hull.request_site_load(target, null)
	var/list/wait_res = proof_wait_lease_or_handover(target, 90 SECONDS)
	var/saw_lease = wait_res["lease"]
	var/saw_ho = wait_res["handover"]
	var/cancelled = hull.cancel_site_load("proof-cancelled-charting")
	var/reclaimed = proof_wait_reclaimed(target, 90 SECONDS)
	target.rd_defer_ruins = orig_defer
	if(spawned_hull)
		qdel(hull)
	var/passed = saw_lease >= 1 && (!rd_ruin_builder_enabled() || saw_ho) && cancelled && reclaimed && !target.loaded && !target.loading && !target.footprint && !target.mapzone && SSovermap.large_planet_leases() == 0 && !length(SSovermap.rd_retained_cleanups)
	return list(
		"passed" = passed,
		"saw_lease_during_build" = saw_lease,
		"saw_handover_in_flight" = saw_ho,
		"cancelled" = cancelled,
		"reclaimed" = reclaimed,
		"elapsed_s" = round((world.time - t0) / 10, 0.01),
		"leases_after" = SSovermap.large_planet_leases(),
		"retained_after" = length(SSovermap.rd_retained_cleanups),
		"air_rects_after" = length(SSair?.rd_releasing_rects),
		"loading_after" = target.loading,
		"loaded_after" = target.loaded,
		"runtimes" = GLOB.total_runtimes - rt_before,
	)

/datum/controller/subsystem/rustdream_bench/proc/proof_case_client_left(obj/structure/overmap/planet/target)
	var/rt_before = GLOB.total_runtimes
	var/t0 = world.time
	var/wait_deadline = world.time + 30 SECONDS
	while(!length(GLOB.clients) && world.time < wait_deadline)
		sleep(world.tick_lag)
	var/client/victim_client = length(GLOB.clients) ? GLOB.clients[1] : null
	var/mob/victim = victim_client?.mob
	var/used_real_client = !!victim_client
	if(!victim)
		return list("passed" = FALSE, "error" = "no connected client available for client_left proof")
	var/orig_defer = target.rd_defer_ruins
	if(rd_ruin_builder_enabled())
		target.rd_defer_ruins = FALSE
	target.start_level_load(victim, null)
	var/list/wait_res = proof_wait_lease_or_handover(target, 90 SECONDS)
	var/saw_lease = wait_res["lease"]
	var/saw_ho = wait_res["handover"]
	qdel(victim_client)
	var/reclaimed = proof_wait_reclaimed(target, 90 SECONDS)
	target.rd_defer_ruins = orig_defer
	var/passed = used_real_client && saw_lease >= 1 && (!rd_ruin_builder_enabled() || saw_ho) && reclaimed && !target.loaded && !target.loading && !target.footprint && !target.mapzone && SSovermap.large_planet_leases() == 0 && !length(SSovermap.rd_retained_cleanups)
	return list(
		"passed" = passed,
		"used_real_client" = used_real_client,
		"saw_lease_during_build" = saw_lease,
		"saw_handover_in_flight" = saw_ho,
		"reclaimed" = reclaimed,
		"elapsed_s" = round((world.time - t0) / 10, 0.01),
		"leases_after" = SSovermap.large_planet_leases(),
		"retained_after" = length(SSovermap.rd_retained_cleanups),
		"air_rects_after" = length(SSair?.rd_releasing_rects),
		"loading_after" = target.loading,
		"loaded_after" = target.loaded,
		"runtimes" = GLOB.total_runtimes - rt_before,
	)

/datum/controller/subsystem/rustdream_bench/proc/proof_case_reuse_and_retained(obj/structure/overmap/planet/target)
	var/rt_before = GLOB.total_runtimes
	var/maxz_before = world.maxz
	var/t0 = world.time
	target.load_level()
	var/loaded_ok = target.loaded && !target.loading && !!target.footprint && !!target.mapzone
	var/reused_levels = (world.maxz == maxz_before)
	var/datum/map_zone/zone = target.mapzone
	var/datum/map_footprint/root = target.footprint?.get_stack_root()

	// Exercise the retained-cleanup background recovery queue directly: simulate an uncertified
	// release by detaching the planet while marking rd_cleanup_pending = TRUE and enqueuing it.
	var/recovered_retained = FALSE
	if(loaded_ok && zone && root)
		target.rd_stop_pending_ruins()
		if(target.planet_key)
			SSplanet_mobs.unregister_planet(target.planet_key)
			target.planet_key = null
		target.remove_docks()
		SSweather.unregister_weather_site(target.weather_site)
		target.weather_site = null
		root.rd_cleanup_pending = TRUE
		root.set_owner(null)
		zone.rd_clearing_last_slot = TRUE
		target.mapzone = null
		target.footprint = null
		target.loaded = FALSE
		target.rd_built = FALSE
		target.rd_native_ground = FALSE
		QDEL_NULL(target.rd_build)
		SSovermap.rd_enqueue_retained_cleanup(zone, root, TRUE)
		// Run retry promptly instead of waiting for the 5s backoff.
		if(length(SSovermap.rd_retained_cleanups))
			SSovermap.rd_retained_cleanups[1][4] = world.time
		var/deadline = world.time + 90 SECONDS
		while(world.time < deadline)
			if(SSovermap.large_planet_leases() == 0 && !length(SSovermap.rd_retained_cleanups) && !zone.used_slot_count() && !zone.rd_clearing_last_slot)
				recovered_retained = TRUE
				break
			sleep(world.tick_lag)
	var/passed = loaded_ok && reused_levels && recovered_retained && SSovermap.large_planet_leases() == 0 && !length(SSovermap.rd_retained_cleanups)
	return list(
		"passed" = passed,
		"loaded_ok" = loaded_ok,
		"reused_levels" = reused_levels,
		"maxz_before" = maxz_before,
		"maxz_after" = world.maxz,
		"recovered_retained" = recovered_retained,
		"elapsed_s" = round((world.time - t0) / 10, 0.01),
		"leases_after" = SSovermap.large_planet_leases(),
		"retained_after" = length(SSovermap.rd_retained_cleanups),
		"runtimes" = GLOB.total_runtimes - rt_before,
	)

/// Charts two same-biome planets in the exact same tick sharing ruin templates across `reps`
/// (default 20) iterations, forcing fresh uncached DMM parses each time, and verifies:
///   1. Zero parse errors and zero runtimes across all iterations.
///   2. Tile-and-object state of every concurrent pair matches sequential builds of the same two seeds.
/datum/controller/subsystem/rustdream_bench/proc/run_ruin_parse_parity_proof()
	var/init_runtimes = GLOB.total_runtimes
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/iterations = reps > 0 ? reps : 20
	var/planet_path = /obj/structure/overmap/planet/ice
	if(length(planets))
		switch(planets[1])
			if("lava")
				planet_path = /obj/structure/overmap/planet/lava
			if("beach")
				planet_path = /obj/structure/overmap/planet/beach
			if("jungle")
				planet_path = /obj/structure/overmap/planet/jungle
			if("wasteland")
				planet_path = /obj/structure/overmap/planet/wasteland
	sleep(2 SECONDS)

	var/list/iter_reports = list()
	var/total_parse_errors = 0
	var/total_parses = 0
	var/total_shared_templates = 0
	var/total_def_mismatches = 0
	var/total_tile_mismatches = 0
	var/total_object_mismatches = 0
	var/total_terrain_mismatches = 0
	var/total_leftover_spawners = 0
	var/all_passed = TRUE

	var/obj/structure/overmap/planet/pa = new planet_path(SSovermap.get_unused_overmap_square())
	var/obj/structure/overmap/planet/pb = new planet_path(SSovermap.get_unused_overmap_square())
	pa.zone_band = ZONE_YELLOW
	pb.zone_band = ZONE_YELLOW
	pa.rd_defer_ruins = FALSE
	pb.rd_defer_ruins = FALSE
	var/ref_a = REF(pa)
	var/ref_b = REF(pb)

	for(var/iter in 1 to iterations)
		var/seed_a = base_seed + iter * 2 - 1
		var/seed_b = base_seed + iter * 2
		var/rt_iter_before = GLOB.total_runtimes

		// ---- Sequential baseline (A then B) ----
		proof_clear_ruin_caches()
		rd_ruin_parse_log = list()
		rd_ruin_stamp_snaps = list()
		rd_record_ruin_parses = TRUE
		pa.worldgen_seed = seed_a
		pa.load_level()
		rd_record_ruin_parses = FALSE
		var/list/seq_parses_a = proof_collect_def_hashes(rd_ruin_parse_log, ref_a)
		var/list/seq_stamp_a = rd_ruin_stamp_snaps[ref_a] || list("tiles" = list(), "objects" = list())
		var/list/seq_terrain_a = proof_snapshot_terrain(pa)
		pa.unload_level()

		proof_clear_ruin_caches()
		rd_ruin_parse_log = list()
		rd_ruin_stamp_snaps = list()
		rd_record_ruin_parses = TRUE
		pb.worldgen_seed = seed_b
		pb.load_level()
		rd_record_ruin_parses = FALSE
		var/list/seq_parses_b = proof_collect_def_hashes(rd_ruin_parse_log, ref_b)
		var/list/seq_stamp_b = rd_ruin_stamp_snaps[ref_b] || list("tiles" = list(), "objects" = list())
		var/list/seq_terrain_b = proof_snapshot_terrain(pb)
		pb.unload_level()

		// ---- Same-tick concurrent pair (A and B launched together) ----
		proof_clear_ruin_caches()
		rd_ruin_parse_log = list()
		rd_ruin_stamp_snaps = list()
		rd_record_ruin_parses = TRUE
		pa.worldgen_seed = seed_a
		pb.worldgen_seed = seed_b
		var/launch_tick = world.time
		INVOKE_ASYNC(pa, TYPE_PROC_REF(/obj/structure/overmap/planet, load_level))
		INVOKE_ASYNC(pb, TYPE_PROC_REF(/obj/structure/overmap/planet, load_level))
		var/wait_deadline = world.time + 120 SECONDS
		while((pa.loading || pb.loading) && world.time < wait_deadline)
			sleep(world.tick_lag)
		rd_record_ruin_parses = FALSE

		var/same_tick = (pa.rd_build_started_at == 0 || pb.rd_build_started_at == 0) ? TRUE : (pa.rd_build_started_at == pb.rd_build_started_at)
		var/both_loaded = pa.loaded && pb.loaded
		var/list/con_parses_a = proof_collect_def_hashes(rd_ruin_parse_log, ref_a)
		var/list/con_parses_b = proof_collect_def_hashes(rd_ruin_parse_log, ref_b)
		var/list/con_stamp_a = rd_ruin_stamp_snaps[ref_a] || list("tiles" = list(), "objects" = list())
		var/list/con_stamp_b = rd_ruin_stamp_snaps[ref_b] || list("tiles" = list(), "objects" = list())
		var/list/con_terrain_a = pa.loaded ? proof_snapshot_terrain(pa) : null
		var/list/con_terrain_b = pb.loaded ? proof_snapshot_terrain(pb) : null
		if(pa.loaded)
			pa.unload_level()
		if(pb.loaded)
			pb.unload_level()

		// Count fresh parses, parse errors, and templates shared by both planets in this iteration.
		var/iter_parses = length(rd_ruin_parse_log)
		var/iter_parse_errors = 0
		var/list/seen_a = list()
		var/list/seen_b = list()
		for(var/list/rec as anything in rd_ruin_parse_log)
			if(rec["errors"])
				iter_parse_errors++
			if(rec["planet"] == ref_a)
				seen_a[rec["mappath"]] = TRUE
			else if(rec["planet"] == ref_b)
				seen_b[rec["mappath"]] = TRUE
		var/shared_count = 0
		for(var/path in seen_a)
			if(seen_b[path])
				shared_count++

		var/iter_def_diff = proof_compare_def_hashes(seq_parses_a, con_parses_a) + proof_compare_def_hashes(seq_parses_b, con_parses_b)
		var/list/cmp_a = proof_compare_snapshots(seq_stamp_a, con_stamp_a)
		var/list/cmp_b = proof_compare_snapshots(seq_stamp_b, con_stamp_b)
		var/list/cmp_ta = proof_compare_snapshots(seq_terrain_a, con_terrain_a)
		var/list/cmp_tb = proof_compare_snapshots(seq_terrain_b, con_terrain_b)
		var/iter_rt = GLOB.total_runtimes - rt_iter_before
		var/iter_tile_diff = cmp_a["tile_mismatches"] + cmp_b["tile_mismatches"]
		var/iter_obj_diff = cmp_a["object_mismatches"] + cmp_b["object_mismatches"]
		var/iter_terrain_diff = cmp_ta["tile_mismatches"] + cmp_tb["tile_mismatches"]
		var/iter_spawners = (con_terrain_a ? con_terrain_a["leftover_spawners"] : 1) + (con_terrain_b ? con_terrain_b["leftover_spawners"] : 1)
		var/iter_ok = both_loaded && same_tick && iter_parse_errors == 0 && iter_rt == 0 && iter_def_diff == 0 && iter_tile_diff == 0 && iter_obj_diff == 0 && iter_terrain_diff == 0 && iter_spawners == 0
		if(!iter_ok)
			all_passed = FALSE
		total_parses += iter_parses
		total_parse_errors += iter_parse_errors
		total_shared_templates += shared_count
		total_def_mismatches += iter_def_diff
		total_tile_mismatches += iter_tile_diff
		total_object_mismatches += iter_obj_diff
		total_terrain_mismatches += iter_terrain_diff
		total_leftover_spawners += iter_spawners

		iter_reports += list(list(
			"iter" = iter,
			"seed_a" = seed_a,
			"seed_b" = seed_b,
			"launch_tick" = launch_tick,
			"both_loaded" = both_loaded,
			"parses" = iter_parses,
			"shared_templates" = shared_count,
			"parse_errors" = iter_parse_errors,
			"runtimes" = iter_rt,
			"def_mismatches" = iter_def_diff,
			"stamp_tiles_a" = length(con_stamp_a["tiles"]),
			"stamp_tiles_b" = length(con_stamp_b["tiles"]),
			"tile_mismatches" = iter_tile_diff,
			"object_mismatches" = iter_obj_diff,
			"terrain_mismatches" = iter_terrain_diff,
			"leftover_spawners" = iter_spawners,
			"sample_diffs_a" = cmp_a["samples"],
			"sample_diffs_b" = cmp_b["samples"],
			"passed" = iter_ok,
		))
		log_world("rustdream_bench: ruin_parse_parity iter=[iter]/[iterations] ok=[iter_ok] parses=[iter_parses] shared=[shared_count] err=[iter_parse_errors] rt=[iter_rt] def_diff=[iter_def_diff] tile_diff=[iter_tile_diff] obj_diff=[iter_obj_diff] terrain_diff=[iter_terrain_diff] spawners=[iter_spawners]")

	qdel(pa)
	qdel(pb)

	var/list/report = list(
		"run_id" = run_id,
		"mode" = mode,
		"planet_type" = "[planet_path]",
		"iterations" = iterations,
		"all_passed" = all_passed,
		"total_parses" = total_parses,
		"total_shared_templates" = total_shared_templates,
		"total_parse_errors" = total_parse_errors,
		"total_def_mismatches" = total_def_mismatches,
		"total_tile_mismatches" = total_tile_mismatches,
		"total_object_mismatches" = total_object_mismatches,
		"total_terrain_mismatches" = total_terrain_mismatches,
		"total_leftover_spawners" = total_leftover_spawners,
		"init_runtimes" = init_runtimes,
		"total_runtimes_end" = GLOB.total_runtimes,
		"new_runtimes" = GLOB.total_runtimes - init_runtimes,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init_ms),
		"iterations_detail" = iter_reports,
	)
	rustg_file_write(json_encode(report), "[out_dir]/ruin_parse_parity.json")
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("rustdream_bench: ruin_parse_parity COMPLETE all_passed=[all_passed] iters=[iterations] shared=[total_shared_templates] parse_err=[total_parse_errors] def_diff=[total_def_mismatches] tile_diff=[total_tile_mismatches] obj_diff=[total_object_mismatches] terrain_diff=[total_terrain_mismatches] new_rt=[GLOB.total_runtimes - init_runtimes]")
	sleep(5)
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/proof_hash_parsed_map(datum/parsed_map/definition)
	if(!definition)
		return ""
	var/list/grids = list()
	for(var/datum/grid_set/gs as anything in definition.gridSets)
		grids += list(list(gs.xcrd, gs.ycrd, gs.zcrd, gs.gridLines))
	return md5(json_encode(list(
		definition.key_len,
		definition.line_len,
		definition.parsed_bounds,
		definition.grid_models,
		grids,
	)))

/datum/controller/subsystem/rustdream_bench/proc/proof_collect_def_hashes(list/parse_log, planet_ref)
	var/list/hashes = list()
	for(var/list/rec as anything in parse_log)
		if(rec["planet"] == planet_ref)
			hashes[rec["mappath"]] = rec["def_hash"]
	return hashes

/datum/controller/subsystem/rustdream_bench/proc/proof_compare_def_hashes(list/seq_hashes, list/con_hashes)
	var/diff = 0
	for(var/path in seq_hashes)
		if(seq_hashes[path] != con_hashes[path])
			diff++
	for(var/path in con_hashes)
		if(!(path in seq_hashes))
			diff++
	return diff

/datum/controller/subsystem/rustdream_bench/proc/proof_record_ruin_stamp(datum/map_footprint/site, list/bounds)
	var/owner = site?.owner
	if(!owner)
		return
	var/owner_ref = REF(owner)
	var/list/snap = rd_ruin_stamp_snaps?[owner_ref]
	if(!snap)
		snap = list("tiles" = list(), "objects" = list())
		LAZYSET(rd_ruin_stamp_snaps, owner_ref, snap)
	var/list/tiles = snap["tiles"]
	var/list/objects = snap["objects"]
	var/lx = site.low_x
	var/ly = site.low_y
	var/z = bounds[MAP_MINZ]
	for(var/y in bounds[MAP_MINY] to bounds[MAP_MAXY])
		for(var/x in bounds[MAP_MINX] to bounds[MAP_MAXX])
			var/turf/tile = locate(x, y, z)
			var/area/a = tile.loc
			var/coord = "[x - lx],[y - ly]"
			tiles[coord] = "[tile.type]|[a?.type]|[tile.dir]"
			var/list/items
			for(var/atom/movable/item in tile)
				if(QDELETED(item) || item == tile.lighting_object || istype(item, /obj/effect/abstract) || istype(item, /obj/docking_port/stationary) || isobserver(item))
					continue
				LAZYADD(items, "[item.type]|[item.dir]|[item.name]")
			if(length(items))
				sortTim(items, GLOBAL_PROC_REF(cmp_text_asc))
				objects[coord] = jointext(items, ",")
			else
				objects -= coord

/datum/controller/subsystem/rustdream_bench/proc/proof_snapshot_terrain(obj/structure/overmap/planet/owner)
	var/datum/map_footprint/root = owner.footprint?.get_stack_root()
	if(!root)
		return null
	var/list/tiles = list()
	var/leftover_spawners = 0
	var/depth_idx = 0
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		depth_idx++
		var/lx = layer.low_x
		var/ly = layer.low_y
		for(var/y in ly to layer.high_y)
			for(var/x in lx to layer.high_x)
				var/turf/tile = locate(x, y, layer.z_value)
				var/area/a = tile.loc
				if(istype(a, /area/overmap_encounter/planetoid))
					tiles["[depth_idx]:[x - lx],[y - ly]"] = "[tile.type]|[a.type]|[tile.dir]"
				for(var/obj/effect/spawner/random/spawner in tile)
					if(!QDELETED(spawner))
						leftover_spawners++
			CHECK_TICK
	return list("tiles" = tiles, "objects" = list(), "leftover_spawners" = leftover_spawners)

/datum/controller/subsystem/rustdream_bench/proc/proof_clear_ruin_caches()
	for(var/key in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[key]
		ruin.cached_map = null
	GLOB.cached_maps?.Cut()

/datum/controller/subsystem/rustdream_bench/proc/proof_snapshot_planet(obj/structure/overmap/planet/owner)
	var/datum/map_footprint/root = owner.footprint?.get_stack_root()
	if(!root)
		return null
	var/list/tiles = list()
	var/list/objects = list()
	var/depth_idx = 0
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		depth_idx++
		var/lx = layer.low_x
		var/ly = layer.low_y
		for(var/y in ly to layer.high_y)
			for(var/x in lx to layer.high_x)
				var/turf/tile = locate(x, y, layer.z_value)
				var/area/a = tile.loc
				var/coord = "[depth_idx]:[x - lx],[y - ly]"
				tiles[coord] = "[tile.type]|[a?.type]|[tile.dir]"
				var/list/types
				for(var/atom/movable/item in tile)
					if(QDELETED(item) || item == tile.lighting_object || istype(item, /obj/effect/abstract) || istype(item, /obj/docking_port/stationary) || isobserver(item))
						continue
					LAZYADD(types, "[item.type]")
				if(length(types))
					sortTim(types, GLOBAL_PROC_REF(cmp_text_asc))
					objects[coord] = jointext(types, ",")
			CHECK_TICK
	return list("tiles" = tiles, "objects" = objects, "tile_count" = length(tiles), "object_tile_count" = length(objects))

/datum/controller/subsystem/rustdream_bench/proc/proof_compare_snapshots(list/seq_snap, list/con_snap)
	if(!islist(seq_snap) || !islist(con_snap))
		return list("tile_mismatches" = 1, "object_mismatches" = 1, "samples" = list("missing snapshot"))
	var/list/seq_tiles = seq_snap["tiles"]
	var/list/con_tiles = con_snap["tiles"]
	var/list/seq_objs = seq_snap["objects"]
	var/list/con_objs = con_snap["objects"]
	var/tile_mismatches = 0
	var/object_mismatches = 0
	var/list/samples = list()
	for(var/coord in seq_tiles)
		if(seq_tiles[coord] != con_tiles[coord])
			tile_mismatches++
			if(length(samples) < 12)
				samples += "tile [coord]: seq=[seq_tiles[coord]] con=[con_tiles[coord]]"
		if(seq_objs[coord] != con_objs[coord])
			object_mismatches++
			if(length(samples) < 12)
				samples += "obj [coord]: seq=[seq_objs[coord]] con=[con_objs[coord]]"
	if(length(seq_tiles) != length(con_tiles))
		tile_mismatches += abs(length(seq_tiles) - length(con_tiles))
	return list("tile_mismatches" = tile_mismatches, "object_mismatches" = object_mismatches, "samples" = samples)

#endif
