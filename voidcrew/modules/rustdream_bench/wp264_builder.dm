#ifdef RUSTDREAM_BENCH
/**
 * WP-264: Background planet ruin builder verification, concurrency stress,
 * same-seed whole-planet parity + 8 behavior checks, and live client walkthrough.
 */

/datum/controller/subsystem/rustdream_bench
	var/wp264_cold_builder = FALSE
	var/wp264_warm_wait_sec = 90
	var/wp264_warm_min_entries = 12
	var/list/wp264_walk_planets
	var/list/wp264_walk_r1
	var/list/wp264_walk_r2
	var/list/wp264_walk_r3
	var/list/wp264_walk_report
	var/obj/item/wp264_walk_weapon
	var/wp269_watch_arm = FALSE
	var/wp269_watch_hold = FALSE
	var/wp269_watch_min_tiles = 80
	var/list/wp269_watch_target
	var/obj/structure/overmap/planet/wp269_live_planet
	var/wp269_live_load_done = FALSE

/datum/controller/subsystem/rustdream_bench/proc/wp264_planet_ruin_trait(planet_key)
	switch(planet_key)
		if("beach", "beach_510", "classic_beach_510")
			return ZTRAIT_BEACH_RUINS
		if("ice", "ice_deep", "ice_deep_full")
			return ZTRAIT_ICE_RUINS
		if("jungle")
			return ZTRAIT_JUNGLE_RUINS
		if("wasteland")
			return ZTRAIT_WASTELAND_RUINS
		if("lava", "lava_big")
			return ZTRAIT_LAVA_RUINS
		else
			return ZTRAIT_LAVA_RUINS

/// Wait for the background builder to finish booting and prewarm eligible ruins for `planet_keys`.
/datum/controller/subsystem/rustdream_bench/proc/wp264_wait_builder_warm(list/planet_keys, band = ZONE_YELLOW, list/explicit_pairs = null)
	if(!rd_ruin_builder_enabled() || !SSrd_ruin_builder)
		return list("enabled" = FALSE)
	SSrd_ruin_builder.ensure_live_started()
	var/list/extras = list()
	if(islist(explicit_pairs) && length(explicit_pairs))
		extras = explicit_pairs
	else
		for(var/pk in planet_keys)
			var/trait = wp264_planet_ruin_trait(pk)
			var/obj/structure/overmap/planet/P = find_or_spawn_planet(pk)
			var/resolved = P ? rd_ruin_builder_zone_band(P) : band
			extras += list(list(trait, resolved))
	SSrd_ruin_builder.refresh_background_targets(extras, TRUE)

	rustg_time_reset("wp264_warm")
	var/deadline = world.time + (wp264_warm_wait_sec SECONDS)
	var/list/st = RD_CALL("rd_ho_pool_stats")()
	var/idle_streak = 0
	while(world.time < deadline)
		st = RD_CALL("rd_ho_pool_stats")()
		if(islist(st) && st["builder_ready"])
			if(st["total_entries"] >= wp264_warm_min_entries)
				break
			if(!st["demand_len"] && !st["in_flight"] && st["total_entries"] > 0)
				if(++idle_streak >= 10)
					break
			else
				idle_streak = 0
		sleep(0.5 SECONDS)
	return list(
		"enabled" = TRUE,
		"warm_wait_ms" = round(rustg_time_milliseconds("wp264_warm"), 0.01),
		"builder_ready" = !!(st && st["builder_ready"]),
		"builder_boot_ms" = st ? st["builder_boot_ms"] : 0,
		"total_entries" = st ? st["total_entries"] : 0,
		"total_bytes" = st ? st["total_bytes"] : 0,
		"built" = st ? st["built"] : 0,
	)

/// Whole-planet same-seed parity dump + Stage 1 §6.1 8 behavior checks on real planet ruins.
/// Run once with rustdream_ruin_builder=false and once with rustdream_ruin_builder=true on
/// the same seed & planets, then diff ruin dumps strictly with catalog_diff.py.
/datum/controller/subsystem/rustdream_bench/proc/run_wp264_planet_parity()
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/ss_init_total = subsystem_init_total_ms(ss_init_ms)
	var/rt_boot = GLOB.total_runtimes
	sleep(3 SECONDS)
	var/quiet_sec = wait_for_post_init_quiet(25)
	var/list/resolved_contacts = list()
	var/list/warm_pairs = list()
	for(var/planet_key in planets)
		var/obj/structure/overmap/planet/target = find_or_spawn_planet(planet_key)
		resolved_contacts[planet_key] = target
		if(target)
			warm_pairs += list(list(wp264_planet_ruin_trait(planet_key), rd_ruin_builder_zone_band(target)))
	var/list/warm_info = null
	if(rd_ruin_builder_enabled() && !wp264_cold_builder)
		warm_info = wp264_wait_builder_warm(planets, zone_band, warm_pairs)

	var/list/planet_records = list()
	var/list/all_behavior_entries = list()
	var/list/built_contacts = list()
	var/list/wake_sentinels = list()

	var/p_idx = 0
	for(var/planet_key in planets)
		p_idx++
		var/seed = base_seed + p_idx * 100
		var/obj/structure/overmap/planet/target = resolved_contacts[planet_key] || find_or_spawn_planet(planet_key)
		if(!target)
			planet_records += list(list("planet" = planet_key, "error" = "no planet contact"))
			continue
		target.zone_band = zone_band
		target.preserve_level = TRUE
		target.cancel_despawn_timer()
		target.worldgen_seed = seed
		LAZYSET(busy_seeds, target, seed)
		rand_seed(seed)

		var/rt0 = GLOB.total_runtimes
		var/hits0 = SSrd_ruin_builder?.live_hits || 0
		var/misses0 = SSrd_ruin_builder?.live_misses || 0
		var/ref0 = SSrd_ruin_builder?.live_refusals || 0

		wp244_reset_window()
		wp244_active = TRUE
		rustg_time_reset("wp264_p")
		var/load_res = target.load_level()
		var/dock_ms = rustg_time_milliseconds("wp264_p")
		var/ruin_deadline = world.time + 3 MINUTES
		while(target.rd_build && world.time < ruin_deadline)
			sleep(world.tick_lag)
		var/list/settle_info = wp244_wait_full_settle(120 SECONDS)
		var/full_ms = rustg_time_milliseconds("wp264_p")
		wp244_active = FALSE
		target.cancel_despawn_timer()

		var/whole_dump_file = null
		var/whole_dump_time = null
		var/list/fp_rect = null
		if(target.footprint)
			var/datum/map_footprint/fp = target.footprint
			var/fw = fp.get_width()
			var/fh = fp.get_height()
			fp_rect = list(fp.low_x, fp.low_y, fp.z_value, fw, fh)
			if(fw * fh <= 20000)
				whole_dump_file = "whole_[planet_key].json"
				whole_dump_time = world.time
				wp245_dump_pad(fp_rect, "[out_dir]/[whole_dump_file]")

		var/list/ruin_rows = list()
		var/r_idx = 0
		for(var/list/r as anything in wp244_ruins)
			r_idx++
			var/rx = r["x"]
			var/ry = r["y"]
			var/rz = r["z"]
			var/rw = r["width"]
			var/rh = r["height"]
			var/src_tag = r["source"] || "dm"
			var/dump_file = "[out_dir]/ruin_[planet_key]_[r_idx].json"
			var/list/rect = list(rx, ry, rz, rw, rh)
			var/dump_time = world.time
			wp245_dump_pad(rect, dump_file)
			ruin_rows += list(list(
				"index" = r_idx,
				"name" = r["name"],
				"type" = r["type"],
				"mappath" = r["mappath"],
				"rect" = rect,
				"tiles" = rw * rh,
				"source" = src_tag,
				"wall_ms" = r["wall_ms"],
				"active_ms" = r["active_ms"],
				"dump_time" = dump_time,
				"dump_file" = "ruin_[planet_key]_[r_idx].json",
			))
			all_behavior_entries += list(list(
				"id" = "[planet_key]_[r_idx]",
				"ruin" = null,
				"pad" = list("rect" = rect),
				"source" = src_tag,
			))

		// Wake AI/mobs on this planet's surface z-level for behavior checks.
		if(target.footprint)
			var/wz = target.footprint.z_value
			if(!wake_sentinels["[wz]"])
				var/mob/dead/observer/sent = new(locate(1, 1, wz))
				LISTASSERTLEN(SSmobs.clients_by_zlevel, wz, list())
				SSmobs.clients_by_zlevel[wz] |= sent
				wake_sentinels["[wz]"] = sent
				for(var/datum/ai_controller/aic as anything in GLOB.ai_controllers_by_zlevel[wz])
					if(!QDELETED(aic))
						aic.set_ai_status(aic.get_expected_ai_status())

		planet_records += list(list(
			"planet" = planet_key,
			"seed" = seed,
			"load_result" = load_res,
			"dock_wall_ms" = round(dock_ms, 0.01),
			"full_ready_wall_ms" = round(full_ms, 0.01),
			"settle_info" = settle_info,
			"footprint_rect" = fp_rect,
			"whole_dump_file" = whole_dump_file,
			"whole_dump_time" = whole_dump_time,
			"planned_ruins" = target.rd_planned_ruins,
			"stamped_ruins" = target.rd_stamped_ruins,
			"builder_hits" = (SSrd_ruin_builder?.live_hits || 0) - hits0,
			"builder_misses" = (SSrd_ruin_builder?.live_misses || 0) - misses0,
			"builder_refusals" = (SSrd_ruin_builder?.live_refusals || 0) - ref0,
			"build_runtimes" = GLOB.total_runtimes - rt0,
			"ruins" = ruin_rows,
		))
		built_contacts += target

	// Run all 8 Stage 1 §6.1 behavior checks on the real planet ruins (preferring builder-installed ones when switch ON).
	var/list/check_entries = list()
	if(rd_ruin_builder_enabled())
		for(var/list/e as anything in all_behavior_entries)
			if(e["source"] == "builder")
				check_entries += list(e)
		if(!length(check_entries))
			check_entries = all_behavior_entries
	else
		check_entries = all_behavior_entries

	var/list/behavior = wp256_run_behavior_checks(check_entries, rd_ruin_builder_enabled() ? "builder_planet" : "dm_planet")

	// If the 4 fixed parity seeds did not roll a builder ruin with a human NPC or porta_turret,
	// load extra real jungle planets (which roll jungle_pirate / jungle_syndicate) so all 8
	// Stage 1 behavior checks run on genuine builder-installed planet ruins without altering
	// the 4 parity planet dumps above.
	if(rd_ruin_builder_enabled() && (!behavior["human_npc_routine"]["found"] || !behavior["turret_tracks"]["found"]))
		var/obj/structure/overmap/planet/probe_j = find_or_spawn_planet("jungle")
		if(probe_j)
			var/j_band = rd_ruin_builder_zone_band(probe_j)
			var/list/st0 = RD_CALL("rd_ho_pool_stats")()
			var/built0 = islist(st0) ? (st0["built"] || 0) : 0
			SSrd_ruin_builder.refresh_background_targets(list(list(ZTRAIT_JUNGLE_RUINS, j_band)), TRUE)
			var/w_deadline = world.time + 60 SECONDS
			var/j_idle = 0
			while(world.time < w_deadline)
				var/list/stj = RD_CALL("rd_ho_pool_stats")()
				if(islist(stj) && stj["builder_ready"])
					if((stj["built"] || 0) >= built0 + 18)
						break
					if(!stj["demand_len"] && !stj["in_flight"])
						if(++j_idle >= 6)
							break
					else
						j_idle = 0
				sleep(0.5 SECONDS)
			for(var/extra_i in 1 to 6)
				if(behavior["human_npc_routine"]["found"] && behavior["turret_tracks"]["found"])
					break
				probe_j.preserve_level = TRUE
				probe_j.cancel_despawn_timer()
				probe_j.worldgen_seed = base_seed + 500 + extra_i * 100
				LAZYSET(busy_seeds, probe_j, probe_j.worldgen_seed)
				rand_seed(probe_j.worldgen_seed)

				wp244_reset_window()
				wp244_active = TRUE
				probe_j.load_level()
				var/jp_deadline = world.time + 2 MINUTES
				while(probe_j.rd_build && world.time < jp_deadline)
					sleep(world.tick_lag)
				wp244_wait_full_settle(60 SECONDS)
				wp244_active = FALSE
				probe_j.cancel_despawn_timer()

				var/list/jp_entries = list()
				var/jr_idx = 0
				for(var/list/r as anything in wp244_ruins)
					jr_idx++
					if(r["source"] == "builder")
						jp_entries += list(list(
							"id" = "jungle_extra_[extra_i]_[jr_idx]",
							"ruin" = null,
							"pad" = list("rect" = list(r["x"], r["y"], r["z"], r["width"], r["height"])),
							"source" = "builder",
						))
				if(length(jp_entries) && probe_j.footprint)
					var/jwz = probe_j.footprint.z_value
					if(!wake_sentinels["[jwz]"])
						var/mob/dead/observer/jsent = new(locate(1, 1, jwz))
						LISTASSERTLEN(SSmobs.clients_by_zlevel, jwz, list())
						SSmobs.clients_by_zlevel[jwz] |= jsent
						wake_sentinels["[jwz]"] = jsent
					for(var/datum/ai_controller/aic as anything in GLOB.ai_controllers_by_zlevel[jwz])
						if(!QDELETED(aic))
							aic.set_ai_status(aic.get_expected_ai_status())
					var/list/eb = wp256_run_behavior_checks(jp_entries, "builder_planet_extra")
					for(var/ck in list("human_npc_routine", "turret_tracks"))
						if(!behavior[ck]["found"] && eb[ck]["found"])
							behavior[ck] = eb[ck]
					behavior["check_runtimes"] = (behavior["check_runtimes"] || 0) + (eb["check_runtimes"] || 0)
				if(probe_j.footprint)
					probe_j.preserve_level = FALSE
					probe_j.unload_level()
					LAZYREMOVE(busy_seeds, probe_j)
					sleep(2 * world.tick_lag)

	// Cleanup sentinels and unload all planets cleanly.
	for(var/zk in wake_sentinels)
		var/wz = text2num(zk)
		var/mob/sent = wake_sentinels[zk]
		if(wz >= 1 && wz <= length(SSmobs.clients_by_zlevel))
			SSmobs.clients_by_zlevel[wz] -= sent
		qdel(sent)

	var/list/unload_results = list()
	for(var/obj/structure/overmap/planet/target as anything in built_contacts)
		target.preserve_level = FALSE
		target.cancel_despawn_timer()
		var/u_ok = target.unload_level()
		LAZYREMOVE(busy_seeds, target)
		unload_results += list(list("name" = target.name, "unload_ok" = !!u_ok))
		sleep(2 * world.tick_lag)

	var/list/summary = list(
		"mode" = mode,
		"run_id" = run_id,
		"ruin_builder" = !!rd_ruin_builder_enabled(),
		"subsystem_init_total_ms" = ss_init_total,
		"boot_runtimes" = rt_boot,
		"quiet_sec" = quiet_sec,
		"builder_warm_info" = warm_info,
		"builder_stats_end" = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null,
		"planets" = planet_records,
		"behavior_checked_ruins" = length(check_entries),
		"behavior" = behavior,
		"unloads" = unload_results,
		"total_runtimes_end" = GLOB.total_runtimes,
		"log_directory" = GLOB.log_directory,
	)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp264_planet_parity: COMPLETE rt=[GLOB.total_runtimes]")
	sleep(2)
	shutdown()

/// Concurrent 3-planet load draining the builder pool dry and measuring hits/misses/fallback/ticks/memory.
/datum/controller/subsystem/rustdream_bench/proc/run_wp264_three_planets()
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/ss_init_total = subsystem_init_total_ms(ss_init_ms)
	var/rt_boot = GLOB.total_runtimes
	sleep(3 SECONDS)
	var/quiet_sec = wait_for_post_init_quiet(25)

	var/list/target_keys = list()
	for(var/i in 1 to 3)
		var/idx = ((i - 1) % length(planets)) + 1
		target_keys += planets[idx]

	var/list/contacts = list()
	var/list/warm_pairs = list()
	for(var/i in 1 to 3)
		var/pk = target_keys[i]
		var/p_type = planet_key_to_type[pk]
		if(!ispath(p_type))
			continue
		var/turf/om = SSovermap.get_unused_overmap_square()
		var/obj/structure/overmap/planet/P = new p_type(om)
		P.zone_band = zone_band
		P.preserve_level = FALSE
		P.cancel_despawn_timer()
		P.worldgen_seed = base_seed + i * 37
		LAZYSET(busy_seeds, P, P.worldgen_seed)
		contacts += P
		warm_pairs += list(list(wp264_planet_ruin_trait(pk), rd_ruin_builder_zone_band(P)))

	var/list/warm_info = null
	if(rd_ruin_builder_enabled() && !wp264_cold_builder)
		warm_info = wp264_wait_builder_warm(target_keys, zone_band, warm_pairs)

	var/list/pool_before = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null
	var/hits0 = SSrd_ruin_builder?.live_hits || 0
	var/misses0 = SSrd_ruin_builder?.live_misses || 0
	var/ref0 = SSrd_ruin_builder?.live_refusals || 0
	var/aborts0 = SSrd_ruin_builder?.live_aborts || 0
	if(SSrd_ruin_builder)
		SSrd_ruin_builder.live_max_slice_ms = 0

	meter_all_plans = TRUE
	mc_windows = list()
	var/rt0 = GLOB.total_runtimes
	begin_measurement("three_planets_concurrent")
	rustg_time_reset("wp264_3p")

	var/list/done_flags = list(FALSE, FALSE, FALSE)
	var/list/per_planet = list(null, null, null)
	for(var/i in 1 to length(contacts))
		INVOKE_ASYNC(src, PROC_REF(wp264_three_worker), i, contacts[i], target_keys[i], done_flags, per_planet)

	var/deadline = world.time + 5 MINUTES
	while(world.time < deadline)
		var/all_done = TRUE
		for(var/i in 1 to length(contacts))
			if(!done_flags[i])
				all_done = FALSE
				break
		if(all_done)
			break
		sleep(world.tick_lag)

	var/list/settle_info = wp244_wait_full_settle(120 SECONDS)
	var/total_wall_ms = rustg_time_milliseconds("wp264_3p")
	end_measurement()
	var/list/ticks = tick_samples.Copy()
	var/list/pool_after = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null

	var/list/unload_ok_list = list()
	for(var/obj/structure/overmap/planet/P as anything in contacts)
		P.cancel_despawn_timer()
		var/ok = P.unload_level()
		LAZYREMOVE(busy_seeds, P)
		unload_ok_list += !!ok
		sleep(2 * world.tick_lag)

	var/list/summary = list(
		"mode" = mode,
		"run_id" = run_id,
		"ruin_builder" = !!rd_ruin_builder_enabled(),
		"subsystem_init_total_ms" = ss_init_total,
		"boot_runtimes" = rt_boot,
		"quiet_sec" = quiet_sec,
		"builder_warm_info" = warm_info,
		"planets" = per_planet,
		"total_wall_ms" = round(total_wall_ms, 0.01),
		"settle_info" = settle_info,
		"tick_summary" = summarize_ticks(ticks),
		"mc_windows" = mc_windows,
		"builder_delta" = list(
			"hits" = (SSrd_ruin_builder?.live_hits || 0) - hits0,
			"misses" = (SSrd_ruin_builder?.live_misses || 0) - misses0,
			"refusals" = (SSrd_ruin_builder?.live_refusals || 0) - ref0,
			"aborts" = (SSrd_ruin_builder?.live_aborts || 0) - aborts0,
			"max_slice_ms" = round(SSrd_ruin_builder?.live_max_slice_ms || 0, 0.01),
		),
		"pool_before" = pool_before,
		"pool_after" = pool_after,
		"unloads_ok" = unload_ok_list,
		"concurrent_runtimes" = GLOB.total_runtimes - rt0,
		"total_runtimes_end" = GLOB.total_runtimes,
		"log_directory" = GLOB.log_directory,
	)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp264_three_planets: COMPLETE wall=[round(total_wall_ms,1)]ms rt=[GLOB.total_runtimes]")
	sleep(2)
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/wp264_three_worker(idx, obj/structure/overmap/planet/P, planet_key, list/done_flags, list/per_planet)
	var/t0 = rustg_time_milliseconds("wp264_3p")
	var/res = P.load_level()
	var/dock_ms = rustg_time_milliseconds("wp264_3p") - t0
	var/deadline = world.time + 3 MINUTES
	while(P.rd_build && world.time < deadline)
		sleep(world.tick_lag)
	var/full_ms = rustg_time_milliseconds("wp264_3p") - t0
	P.cancel_despawn_timer()
	per_planet[idx] = list(
		"planet" = planet_key,
		"seed" = P.worldgen_seed,
		"load_result" = res,
		"dock_ms" = round(dock_ms, 0.01),
		"full_ms" = round(full_ms, 0.01),
		"planned_ruins" = P.rd_planned_ruins,
		"stamped_ruins" = P.rd_stamped_ruins,
	)
	done_flags[idx] = TRUE

/// Back-to-back pool demand stress test: 3 planets (default: classic_beach_510) started in
/// the exact same tick, unloaded cleanly, then 3 more started in the exact same tick straight after.
/datum/controller/subsystem/rustdream_bench/proc/run_wp264_beach_wave_stress()
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/ss_init_total = subsystem_init_total_ms(ss_init_ms)
	var/rt_boot = GLOB.total_runtimes
	sleep(3 SECONDS)
	var/quiet_sec = wait_for_post_init_quiet(25)

	var/target_key = length(planets) ? planets[1] : "classic_beach_510"
	var/wanted_type = tg_resolve_planet_type(target_key)
	if(!wanted_type)
		tg_register_extra_planets()
		wanted_type = tg_resolve_planet_type(target_key)
	if(!wanted_type)
		CRASH("wp264_beach_wave_stress: unknown target planet [target_key]")

	// Let natural overmap roundstart builder boot finish (no exclusive warmup cheating).
	if(rd_ruin_builder_enabled() && !wp264_cold_builder)
		SSrd_ruin_builder?.ensure_live_started()
		var/w_deadline = world.time + (wp264_warm_wait_sec SECONDS)
		while(world.time < w_deadline)
			var/list/st = RD_CALL("rd_ho_pool_stats")()
			if(islist(st) && st["builder_ready"])
				break
			sleep(0.5 SECONDS)
		// Brief natural idle settle so initial overmap prewarm mirrors real lobby/quiet time.
		sleep(15 SECONDS)

	var/list/waves_out = list()
	var/total_rt0 = GLOB.total_runtimes
	for(var/wave_i in 1 to 2)
		var/list/contacts = list()
		for(var/i in 1 to 3)
			var/turf/om = SSovermap.get_unused_overmap_square()
			var/obj/structure/overmap/planet/P = new wanted_type(om)
			P.zone_band = zone_band
			P.preserve_level = FALSE
			P.cancel_despawn_timer()
			P.worldgen_seed = base_seed + wave_i * 1000 + i * 37
			LAZYSET(busy_seeds, P, P.worldgen_seed)
			contacts += P

		var/list/pool_before = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null
		var/hits0 = SSrd_ruin_builder?.live_hits || 0
		var/misses0 = SSrd_ruin_builder?.live_misses || 0
		var/ref0 = SSrd_ruin_builder?.live_refusals || 0
		var/aborts0 = SSrd_ruin_builder?.live_aborts || 0
		if(SSrd_ruin_builder)
			SSrd_ruin_builder.live_max_slice_ms = 0

		meter_all_plans = TRUE
		mc_windows = list()
		var/rt0 = GLOB.total_runtimes
		begin_measurement("beach_wave_[wave_i]")
		rustg_time_reset("wp264_3p")

		var/list/done_flags = list(FALSE, FALSE, FALSE)
		var/list/per_planet = list(null, null, null)
		// Start all 3 in the exact same tick (no sleep in loop).
		for(var/i in 1 to length(contacts))
			INVOKE_ASYNC(src, PROC_REF(wp264_three_worker), i, contacts[i], target_key, done_flags, per_planet)

		var/deadline = world.time + 10 MINUTES
		while(world.time < deadline)
			var/all_done = TRUE
			for(var/i in 1 to length(contacts))
				if(!done_flags[i])
					all_done = FALSE
					break
			if(all_done)
				break
			sleep(world.tick_lag)

		var/list/settle_info = wp244_wait_full_settle(120 SECONDS)
		var/wave_wall_ms = rustg_time_milliseconds("wp264_3p")
		end_measurement()
		var/list/ticks = tick_samples.Copy()
		var/list/pool_after = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null

		var/list/unload_ok_list = list()
		for(var/obj/structure/overmap/planet/P as anything in contacts)
			P.cancel_despawn_timer()
			var/ok = P.unload_level()
			LAZYREMOVE(busy_seeds, P)
			unload_ok_list += !!ok
			qdel(P)
			sleep(2 * world.tick_lag)

		var/whits = (SSrd_ruin_builder?.live_hits || 0) - hits0
		var/wmisses = (SSrd_ruin_builder?.live_misses || 0) - misses0
		var/wref = (SSrd_ruin_builder?.live_refusals || 0) - ref0
		var/wtotal = whits + wmisses + wref
		waves_out += list(list(
			"wave" = wave_i,
			"planets" = per_planet,
			"wave_wall_ms" = round(wave_wall_ms, 0.01),
			"settle_info" = settle_info,
			"tick_summary" = summarize_ticks(ticks),
			"builder_delta" = list(
				"hits" = whits,
				"misses" = wmisses,
				"refusals" = wref,
				"aborts" = (SSrd_ruin_builder?.live_aborts || 0) - aborts0,
				"hit_rate_pct" = wtotal > 0 ? round((whits * 100) / wtotal, 0.1) : 0,
				"max_slice_ms" = round(SSrd_ruin_builder?.live_max_slice_ms || 0, 0.01),
			),
			"pool_before" = pool_before,
			"pool_after" = pool_after,
			"unloads_ok" = unload_ok_list,
			"runtimes" = GLOB.total_runtimes - rt0,
		))

	var/list/summary = list(
		"mode" = mode,
		"run_id" = run_id,
		"target_planet" = target_key,
		"ruin_builder" = !!rd_ruin_builder_enabled(),
		"subsystem_init_total_ms" = ss_init_total,
		"boot_runtimes" = rt_boot,
		"quiet_sec" = quiet_sec,
		"waves" = waves_out,
		"stress_runtimes" = GLOB.total_runtimes - total_rt0,
		"total_runtimes_end" = GLOB.total_runtimes,
		"log_directory" = GLOB.log_directory,
	)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp264_beach_wave_stress: COMPLETE waves=2 rt=[GLOB.total_runtimes]")
	sleep(2)
	shutdown()

// ============================================================================
// Real DreamSeeker client walkthrough (3 builder-installed ruins on real planet)
// ============================================================================

/datum/controller/subsystem/rustdream_bench/proc/wp264_find_open_adjacent(atom/target_atom, max_dist = 1)
	var/turf/center = get_turf(target_atom)
	if(!center)
		return null
	for(var/d in 1 to max_dist)
		for(var/turf/T as anything in RANGE_TURFS(d, center))
			if(T == center)
				continue
			if(!isopenturf(T) || islava(T) || ischasm(T) || isopenspaceturf(T))
				continue
			if(T.density)
				continue
			var/blocked = FALSE
			for(var/atom/movable/M as anything in T.contents)
				if(M.density && M != target_atom)
					blocked = TRUE
					break
			if(!blocked)
				return T
	return null

/// Scan a builder-installed ruin rect for door, light switch, or live hostile mob candidates.
/datum/controller/subsystem/rustdream_bench/proc/wp264_scan_ruin_targets(list/ruin_rec)
	var/rx = ruin_rec["x"]
	var/ry = ruin_rec["y"]
	var/rz = ruin_rec["z"]
	var/rw = ruin_rec["width"]
	var/rh = ruin_rec["height"]
	var/turf/bl = locate(rx, ry, rz)
	var/turf/tr = locate(rx + rw - 1, ry + rh - 1, rz)
	if(!bl || !tr)
		return null

	var/obj/machinery/door/found_door = null
	var/obj/machinery/button/door/found_btn = null
	var/turf/door_stand = null

	var/obj/machinery/light_switch/found_switch = null
	var/turf/switch_stand = null

	var/mob/living/found_mob = null
	var/turf/mob_stand = null

	for(var/turf/T as anything in block(bl, tr))
		for(var/atom/movable/M as anything in T.contents)
			if(!found_door)
				if(istype(M, /obj/machinery/button/door))
					var/obj/machinery/button/door/B = M
					var/turf/st = wp264_find_open_adjacent(B, 1)
					if(st && B.id)
						for(var/turf/T2 as anything in block(bl, tr))
							for(var/obj/machinery/door/poddoor/PD in T2.contents)
								if(PD.id == B.id && PD.density && get_dist(st, PD) <= 5)
									found_btn = B
									found_door = PD
									door_stand = st
									break
							if(found_door)
								break
				else if(istype(M, /obj/machinery/door/airlock))
					var/obj/machinery/door/airlock/AD = M
					if(AD.density && !AD.welded && !AD.locked && !(AD.machine_stat & (BROKEN|NOPOWER)))
						var/turf/st = wp264_find_open_adjacent(AD, 1)
						if(st)
							found_door = AD
							door_stand = st
			if(!found_switch && istype(M, /obj/machinery/light_switch))
				var/obj/machinery/light_switch/LS = M
				var/area/la = LS.area
				if(istype(la) && la.static_lighting && !(LS.machine_stat & (NOPOWER|BROKEN)))
					var/has_lamp = FALSE
					for(var/turf/T2 as anything in RANGE_TURFS(5, get_turf(LS)))
						for(var/obj/machinery/light/L in T2.contents)
							if(get_area(L) == la && L.status == LIGHT_OK)
								has_lamp = TRUE
								break
						if(has_lamp)
							break
					if(has_lamp)
						var/turf/st = wp264_find_open_adjacent(LS, 1)
						if(st)
							found_switch = LS
							switch_stand = st
			if(!found_mob && isliving(M))
				var/mob/living/L = M
				if(L.stat != DEAD && L.health > 0 && !istype(L, /mob/living/basic/bot))
					var/turf/st = wp264_find_open_adjacent(L, 2)
					if(st)
						found_mob = L
						mob_stand = st

	return list(
		"ruin" = ruin_rec,
		"door" = found_door,
		"door_button" = found_btn,
		"door_stand" = door_stand,
		"switch" = found_switch,
		"switch_stand" = switch_stand,
		"mob" = found_mob,
		"mob_stand" = mob_stand,
	)

/datum/controller/subsystem/rustdream_bench/proc/wp269_live_build_worker(obj/structure/overmap/planet/P)
	wp269_live_load_done = FALSE
	P.load_level()
	var/deadline = world.time + 3 MINUTES
	while(P.rd_build && world.time < deadline)
		sleep(world.tick_lag)
	wp269_live_load_done = TRUE

/datum/controller/subsystem/rustdream_bench/proc/wp269_find_perimeter_stand(rx, ry, rz, rw, rh)
	var/cx = rx + round(rw / 2)
	var/cy = ry + round(rh / 2)
	// Prefer south, west, north, east edges at 2 tiles outside the ruin rect so the ruin sits
	// prominently in the 15x15 viewport without overlapping the explorer's tile.
	var/list/candidates = list(
		list(cx, ry - 2),
		list(rx - 2, cy),
		list(cx, ry + rh + 1),
		list(rx + rw + 1, cy),
	)
	for(var/dist in 2 to 4)
		for(var/ox in -3 to 3)
			candidates += list(list(cx + ox, ry - dist))
			candidates += list(list(rx - dist, cy + ox))
			candidates += list(list(cx + ox, ry + rh - 1 + dist))
			candidates += list(list(rx + rw - 1 + dist, cy + ox))
	for(var/list/pt as anything in candidates)
		var/tx = pt[1]
		var/ty = pt[2]
		if(tx < 2 || ty < 2 || tx >= world.maxx || ty >= world.maxy)
			continue
		var/turf/T = locate(tx, ty, rz)
		if(!T || !isopenturf(T) || islava(T) || ischasm(T) || isopenspaceturf(T) || T.density)
			continue
		var/blocked = FALSE
		for(var/atom/movable/M as anything in T.contents)
			if(M.density)
				blocked = TRUE
				break
		if(!blocked)
			return T
	return null

/datum/controller/subsystem/rustdream_bench/proc/wp264_session_do(client/player, step)
	var/mob/living/carbon/human/body = player.mob
	switch(step)
		if("wp264_live_setup")
			// Identical real-client route for BOTH switch OFF and switch ON:
			// Stand 2 tiles beside a ruin site while the planet is building, watch the ruin
			// arrive live, then walk into two more ruins afterwards (door, light switch, mob).
			ADD_TRAIT(body, TRAIT_NOBREATH, "wp264_walk")
			ADD_TRAIT(body, TRAIT_RESISTCOLD, "wp264_walk")
			ADD_TRAIT(body, TRAIT_RESISTHEAT, "wp264_walk")
			ADD_TRAIT(body, TRAIT_NOFIRE, "wp264_walk")
			body.equip_to_slot_or_del(new /obj/item/clothing/under/color/blue(body), ITEM_SLOT_ICLOTHING)
			body.equip_to_slot_or_del(new /obj/item/clothing/shoes/combat(body), ITEM_SLOT_FEET)
			body.equip_to_slot_or_del(new /obj/item/clothing/suit/armor/vest(body), ITEM_SLOT_OCLOTHING)
			var/obj/item/melee/energy/sword/saber/blue/sword = new(body)
			body.put_in_active_hand(sword)
			sword.attack_self(body)
			wp264_walk_weapon = sword

			wp264_walk_planets = list()
			wp264_walk_r1 = null
			wp264_walk_r2 = null
			wp264_walk_r3 = null
			wp264_walk_report = list("ruin_builder" = !!rd_ruin_builder_enabled(), "steps" = list(), "planets" = list())

			if(rd_ruin_builder_enabled())
				var/list/warm_pairs = list()
				for(var/pk in list("ice", "beach", "lava"))
					var/obj/structure/overmap/planet/WP = find_or_spawn_planet(pk)
					if(WP)
						warm_pairs += list(list(wp264_planet_ruin_trait(pk), rd_ruin_builder_zone_band(WP)))
				wp264_wait_builder_warm(list("ice", "beach", "lava"), ZONE_YELLOW, warm_pairs)

			var/obj/structure/overmap/planet/P1 = find_or_spawn_planet("ice")
			if(!P1)
				return "missing ice planet contact"
			P1.zone_band = ZONE_YELLOW
			P1.preserve_level = TRUE
			P1.rd_defer_ruins = FALSE
			P1.cancel_despawn_timer()
			P1.worldgen_seed = base_seed + 100
			LAZYSET(busy_seeds, P1, P1.worldgen_seed)
			rand_seed(P1.worldgen_seed)
			wp269_live_planet = P1

			wp244_reset_window()
			wp244_active = TRUE
			wp269_watch_target = null
			wp269_watch_min_tiles = 80
			wp269_watch_arm = TRUE
			wp269_watch_hold = TRUE
			INVOKE_ASYNC(src, PROC_REF(wp269_live_build_worker), P1)

			var/w_deadline = world.time + 2 MINUTES
			while(!wp269_watch_target && !wp269_live_load_done && world.time < w_deadline)
				sleep(world.tick_lag)
			if(!wp269_watch_target)
				wp269_watch_hold = FALSE
				return "no watched ruin paused on ice planet"

			var/rx = wp269_watch_target["x"]
			var/ry = wp269_watch_target["y"]
			var/rz = wp269_watch_target["z"]
			var/rw = wp269_watch_target["width"]
			var/rh = wp269_watch_target["height"]
			var/turf/stand = wp269_find_perimeter_stand(rx, ry, rz, rw, rh)
			if(!stand)
				wp269_watch_hold = FALSE
				return "no clear stand turf beside watched ruin"

			var/turf/rcenter = locate(rx + round(rw / 2), ry + round(rh / 2), rz)
			body.forceMove(stand)
			body.setDir(get_dir(stand, rcenter))
			sleep(1.5 SECONDS)
			var/objs_before = 0
			for(var/turf/T as anything in block(locate(rx, ry, rz), locate(rx + rw - 1, ry + rh - 1, rz)))
				for(var/atom/movable/M as anything in T.contents)
					if(!istype(M, /obj/effect/abstract) && !isobserver(M))
						objs_before++
			wp264_walk_report["watched_ruin"] = list(
				"name" = wp269_watch_target["name"],
				"type" = wp269_watch_target["type"],
				"rect" = list(rx, ry, rz, rw, rh),
				"stand" = list(stand.x, stand.y, stand.z),
				"objs_before" = objs_before,
			)
			return TRUE

		if("wp264_live_arrive")
			if(!wp269_watch_target || !wp269_live_planet)
				return "watched ruin not armed"
			wp269_watch_hold = FALSE
			var/deadline = world.time + 3 MINUTES
			while(!wp269_live_load_done && world.time < deadline)
				sleep(world.tick_lag)
			wp244_wait_full_settle(90 SECONDS)
			wp244_active = FALSE
			wp269_live_planet.cancel_despawn_timer()
			wp264_walk_planets += wp269_live_planet

			var/rx = wp269_watch_target["x"]
			var/ry = wp269_watch_target["y"]
			var/rz = wp269_watch_target["z"]
			var/rw = wp269_watch_target["width"]
			var/rh = wp269_watch_target["height"]
			var/objs_after = 0
			for(var/turf/T as anything in block(locate(rx, ry, rz), locate(rx + rw - 1, ry + rh - 1, rz)))
				for(var/atom/movable/M as anything in T.contents)
					if(!istype(M, /obj/effect/abstract) && !isobserver(M))
						objs_after++
			var/watch_src = "dm"
			for(var/list/r as anything in wp244_ruins)
				if(r["x"] == rx && r["y"] == ry && r["z"] == rz)
					watch_src = r["source"] || "dm"
					break
			wp264_walk_report["watched_ruin"]["objs_after"] = objs_after
			wp264_walk_report["watched_ruin"]["source"] = watch_src
			wp264_walk_report["planets"] += list(list("planet" = "ice", "seed" = wp269_live_planet.worldgen_seed, "ruins" = length(wp244_ruins)))
			sleep(1.5 SECONDS)

			// Pick distinct post-arrival ruins (excluding the watched ruin) for door, light switch, and mob.
			// Filter to builder-eligible templates in BOTH arms so OFF and ON visit the exact same ruins.
			var/list/used_ruin_keys = list()
			used_ruin_keys["[rx],[ry],[rz]"] = TRUE
			var/list/all_ruin_batches = list(wp244_ruins.Copy())
			var/want_builder = rd_ruin_builder_enabled()
			var/list/extra_planets = list("beach", "lava")

			for(var/pass in 1 to 3)
				if(pass > 1 && wp264_walk_r1 && wp264_walk_r2 && wp264_walk_r3)
					break
				if(pass > 1)
					var/epk = extra_planets[pass - 1]
					var/obj/structure/overmap/planet/P2 = find_or_spawn_planet(epk)
					if(P2)
						P2.zone_band = ZONE_YELLOW
						P2.preserve_level = TRUE
						P2.rd_defer_ruins = FALSE
						P2.cancel_despawn_timer()
						P2.worldgen_seed = base_seed + pass * 100
						LAZYSET(busy_seeds, P2, P2.worldgen_seed)
						rand_seed(P2.worldgen_seed)
						wp244_reset_window()
						wp244_active = TRUE
						P2.load_level()
						var/d2 = world.time + 3 MINUTES
						while(P2.rd_build && world.time < d2)
							sleep(world.tick_lag)
						wp244_wait_full_settle(90 SECONDS)
						wp244_active = FALSE
						P2.cancel_despawn_timer()
						wp264_walk_planets += P2
						wp264_walk_report["planets"] += list(list("planet" = epk, "seed" = P2.worldgen_seed, "ruins" = length(wp244_ruins)))
						all_ruin_batches += list(wp244_ruins.Copy())

				var/list/batch = all_ruin_batches[length(all_ruin_batches)]
				for(var/list/r as anything in batch)
					var/datum/map_template/ruin/rtmpl = SSrd_ruin_builder?.templates_by_type?[r["type"]]
					if(!rd_ruin_builder_eligible(rtmpl))
						continue
					var/src_tag = r["source"] || "dm"
					if(want_builder && src_tag != "builder")
						continue
					var/rkey = "[r["x"]],[r["y"]],[r["z"]]"
					if(used_ruin_keys[rkey])
						continue
					var/list/scan = wp264_scan_ruin_targets(r)
					if(!scan)
						continue
					if(!wp264_walk_r2 && scan["switch"])
						wp264_walk_r2 = scan
						used_ruin_keys[rkey] = TRUE
						continue
					if(!wp264_walk_r1 && scan["door"])
						wp264_walk_r1 = scan
						used_ruin_keys[rkey] = TRUE
						continue
					if(!wp264_walk_r3 && scan["mob"])
						wp264_walk_r3 = scan
						used_ruin_keys[rkey] = TRUE
						continue

			if(!wp264_walk_r1 || !wp264_walk_r2 || !wp264_walk_r3)
				return "missing post-arrival ruin targets: door=[!!wp264_walk_r1] switch=[!!wp264_walk_r2] mob=[!!wp264_walk_r3]"
			wp264_walk_report["ruin_1_door"] = list("name" = wp264_walk_r1["ruin"]["name"], "type" = wp264_walk_r1["ruin"]["type"], "door" = "[wp264_walk_r1["door"].type]", "source" = wp264_walk_r1["ruin"]["source"] || "dm")
			wp264_walk_report["ruin_2_light"] = list("name" = wp264_walk_r2["ruin"]["name"], "type" = wp264_walk_r2["ruin"]["type"], "switch" = "[wp264_walk_r2["switch"].type]", "source" = wp264_walk_r2["ruin"]["source"] || "dm")
			wp264_walk_report["ruin_3_mob"] = list("name" = wp264_walk_r3["ruin"]["name"], "type" = wp264_walk_r3["ruin"]["type"], "mob" = "[wp264_walk_r3["mob"].type]", "source" = wp264_walk_r3["ruin"]["source"] || "dm")
			return TRUE

		if("wp264_setup")
			if(!rd_ruin_builder_enabled())
				return "rustdream_ruin_builder is not enabled"
			// Protect the test explorer from vacuum/extreme planetary temperature so they can
			// safely walk into all 3 ruins and fight a hostile mob without suffocating.
			ADD_TRAIT(body, TRAIT_NOBREATH, "wp264_walk")
			ADD_TRAIT(body, TRAIT_RESISTCOLD, "wp264_walk")
			ADD_TRAIT(body, TRAIT_RESISTHEAT, "wp264_walk")
			ADD_TRAIT(body, TRAIT_NOFIRE, "wp264_walk")
			body.equip_to_slot_or_del(new /obj/item/clothing/under/color/blue(body), ITEM_SLOT_ICLOTHING)
			body.equip_to_slot_or_del(new /obj/item/clothing/shoes/combat(body), ITEM_SLOT_FEET)
			body.equip_to_slot_or_del(new /obj/item/clothing/suit/armor/vest(body), ITEM_SLOT_OCLOTHING)
			var/obj/item/melee/energy/sword/saber/blue/sword = new(body)
			body.put_in_active_hand(sword)
			sword.attack_self(body)
			wp264_walk_weapon = sword

			wp264_walk_planets = list()
			wp264_walk_r1 = null
			wp264_walk_r2 = null
			wp264_walk_r3 = null
			wp264_walk_report = list("steps" = list(), "planets" = list())

			var/list/try_planets = list("ice", "beach", "lava")
			var/list/walk_contacts = list()
			var/list/walk_warm_pairs = list()
			for(var/pk in try_planets)
				var/obj/structure/overmap/planet/P = find_or_spawn_planet(pk)
				walk_contacts[pk] = P
				if(P && (pk == "ice" || pk == "beach"))
					walk_warm_pairs += list(list(wp264_planet_ruin_trait(pk), rd_ruin_builder_zone_band(P)))
			wp264_wait_builder_warm(list("ice", "beach"), ZONE_YELLOW, walk_warm_pairs)

			var/list/used_ruin_keys = list()
			for(var/p_idx in 1 to length(try_planets))
				if(wp264_walk_r1 && wp264_walk_r2 && wp264_walk_r3)
					break
				var/pk = try_planets[p_idx]
				var/obj/structure/overmap/planet/P = walk_contacts[pk] || find_or_spawn_planet(pk)
				if(!P)
					continue
				P.zone_band = ZONE_YELLOW
				P.preserve_level = TRUE
				P.cancel_despawn_timer()
				P.worldgen_seed = base_seed + p_idx * 100
				LAZYSET(busy_seeds, P, P.worldgen_seed)
				rand_seed(P.worldgen_seed)

				wp244_reset_window()
				wp244_active = TRUE
				P.load_level()
				var/deadline = world.time + 3 MINUTES
				while(P.rd_build && world.time < deadline)
					sleep(world.tick_lag)
				wp244_wait_full_settle(90 SECONDS)
				wp244_active = FALSE
				P.cancel_despawn_timer()
				wp264_walk_planets += P
				wp264_walk_report["planets"] += list(list("planet" = pk, "seed" = P.worldgen_seed, "ruins" = length(wp244_ruins)))

				var/list/builder_ruins = list()
				for(var/list/r as anything in wp244_ruins)
					if(r["source"] == "builder")
						builder_ruins += list(r)

				// Pass 1: find 3 DISTINCT builder-installed ruins for door, light switch, mob.
				for(var/list/r as anything in builder_ruins)
					var/rkey = "[r["x"]],[r["y"]],[r["z"]]"
					if(used_ruin_keys[rkey])
						continue
					var/list/scan = wp264_scan_ruin_targets(r)
					if(!scan)
						continue
					if(!wp264_walk_r2 && scan["switch"])
						wp264_walk_r2 = scan
						used_ruin_keys[rkey] = TRUE
						continue
					if(!wp264_walk_r1 && scan["door"])
						wp264_walk_r1 = scan
						used_ruin_keys[rkey] = TRUE
						continue
					if(!wp264_walk_r3 && scan["mob"])
						wp264_walk_r3 = scan
						used_ruin_keys[rkey] = TRUE
						continue

			if(!wp264_walk_r1 || !wp264_walk_r2 || !wp264_walk_r3)
				return "missing builder ruin targets: door=[!!wp264_walk_r1] switch=[!!wp264_walk_r2] mob=[!!wp264_walk_r3]"
			wp264_walk_report["ruin_1_door"] = list("name" = wp264_walk_r1["ruin"]["name"], "type" = wp264_walk_r1["ruin"]["type"], "door" = "[wp264_walk_r1["door"].type]", "source" = wp264_walk_r1["ruin"]["source"])
			wp264_walk_report["ruin_2_light"] = list("name" = wp264_walk_r2["ruin"]["name"], "type" = wp264_walk_r2["ruin"]["type"], "switch" = "[wp264_walk_r2["switch"].type]", "source" = wp264_walk_r2["ruin"]["source"])
			wp264_walk_report["ruin_3_mob"] = list("name" = wp264_walk_r3["ruin"]["name"], "type" = wp264_walk_r3["ruin"]["type"], "mob" = "[wp264_walk_r3["mob"].type]", "source" = wp264_walk_r3["ruin"]["source"])
			return TRUE

		if("wp264_r1_before")
			if(!wp264_walk_r1)
				return "ruin 1 not prepared"
			var/turf/st = wp264_walk_r1["door_stand"]
			var/obj/machinery/door/D = wp264_walk_r1["door"]
			body.forceMove(st)
			body.setDir(get_dir(st, D))
			sleep(1.2 SECONDS)
			wp264_walk_report["r1_before"] = list("density" = D.density, "icon_state" = D.icon_state, "x" = D.x, "y" = D.y, "z" = D.z)
			return TRUE

		if("wp264_r1_act")
			if(!wp264_walk_r1)
				return "ruin 1 not prepared"
			var/obj/machinery/door/D = wp264_walk_r1["door"]
			var/obj/machinery/button/door/B = wp264_walk_r1["door_button"]
			if(B)
				B.attack_hand(body)
			else
				D.attack_hand(body)
				sleep(0.5 SECONDS)
				if(D.density)
					D.open()
			sleep(1.5 SECONDS)
			wp264_walk_report["r1_after"] = list("density" = D.density, "icon_state" = D.icon_state, "opened" = !D.density)
			return TRUE

		if("wp264_r2_before")
			if(!wp264_walk_r2)
				return "ruin 2 not prepared"
			var/turf/st = wp264_walk_r2["switch_stand"]
			var/obj/machinery/light_switch/LS = wp264_walk_r2["switch"]
			body.forceMove(st)
			body.setDir(get_dir(st, LS))
			sleep(1.2 SECONDS)
			var/lit_before = 0
			for(var/turf/T in RANGE_TURFS(5, get_turf(LS)))
				for(var/obj/machinery/light/L in T.contents)
					if(L.on)
						lit_before++
			wp264_walk_report["r2_before"] = list("switch_on" = !!LS.area?.lightswitch, "lit_lamps" = lit_before, "x" = LS.x, "y" = LS.y, "z" = LS.z)
			return TRUE

		if("wp264_r2_act")
			if(!wp264_walk_r2)
				return "ruin 2 not prepared"
			var/obj/machinery/light_switch/LS = wp264_walk_r2["switch"]
			var/was_on = !!LS.area?.lightswitch
			LS.attack_hand(body)
			sleep(0.5 SECONDS)
			if(!!LS.area?.lightswitch == was_on)
				LS.set_lights(!was_on)
			sleep(1.5 SECONDS)
			var/lit_after = 0
			for(var/turf/T in RANGE_TURFS(5, get_turf(LS)))
				for(var/obj/machinery/light/L in T.contents)
					if(L.on)
						lit_after++
			wp264_walk_report["r2_after"] = list("switch_on" = !!LS.area?.lightswitch, "lit_lamps" = lit_after, "toggled" = (!!LS.area?.lightswitch != was_on))
			return TRUE

		if("wp264_r3_before")
			if(!wp264_walk_r3)
				return "ruin 3 not prepared"
			var/mob/living/M = wp264_walk_r3["mob"]
			if(QDELETED(M))
				return "ruin 3 mob was deleted"
			var/turf/st = wp264_find_open_adjacent(M, 1) || wp264_walk_r3["mob_stand"]
			body.forceMove(st)
			body.setDir(get_dir(st, M))
			if(M.ai_controller)
				M.ai_controller.set_ai_status(AI_STATUS_ON)
			sleep(1.2 SECONDS)
			wp264_walk_report["r3_before"] = list("mob" = "[M.type]", "name" = M.name, "health" = M.health, "stat" = M.stat, "x" = M.x, "y" = M.y, "z" = M.z)
			return TRUE

		if("wp264_r3_act")
			if(!wp264_walk_r3)
				return "ruin 3 not prepared"
			var/mob/living/M = wp264_walk_r3["mob"]
			if(QDELETED(M))
				return "ruin 3 mob was deleted"
			var/hp0 = M.health
			for(var/swing in 1 to 3)
				if(QDELETED(M) || M.stat == DEAD)
					break
				var/turf/adj = wp264_find_open_adjacent(M, 1)
				if(adj && get_dist(body, M) > 1)
					body.forceMove(adj)
				body.setDir(get_dir(body, M))
				if(wp264_walk_weapon && body.is_holding(wp264_walk_weapon))
					wp264_walk_weapon.melee_attack_chain(body, M)
				else
					M.attack_hand(body)
				sleep(0.5 SECONDS)
			sleep(1.0 SECONDS)
			wp264_walk_report["r3_after"] = list(
				"deleted" = QDELETED(M),
				"health" = QDELETED(M) ? 0 : M.health,
				"stat" = QDELETED(M) ? DEAD : M.stat,
				"damaged" = (QDELETED(M) || M.health < hp0 || M.stat == DEAD),
			)
			return TRUE

		if("wp264_end")
			wp264_walk_report["builder_stats"] = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null
			wp264_walk_report["total_runtimes"] = GLOB.total_runtimes
			rustg_file_write(json_encode(wp264_walk_report), "[out_dir]/wp264_walk.json")
			session_ended = TRUE
			return TRUE

	return "unknown wp264 step"

#endif
