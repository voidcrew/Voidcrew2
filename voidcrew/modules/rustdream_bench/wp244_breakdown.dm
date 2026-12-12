#ifdef RUSTDREAM_BENCH
/**
 * WP-244: Full single-threaded planet build & teardown attribution harness,
 * world-tie census, and class certifiability probe runner.
 *
 * Compiled ONLY under -DRUSTDREAM_BENCH. Zero effect on production builds or
 * other benchmark modes (all hooks gated on SSrustdream_bench?.wp244_active).
 */

/// Bench-only stacked 510x510x3 classic recipe beach for cold-vs-warm measurement.
/datum/planet_ruins/beach/rd_wp267_beach_510
	budget_multiplier = 5
	mineral_budget = 100

/datum/planet/beach/rd_wp267_beach_510
	whole_level = TRUE
	planet_size = PLANET_LARGE_SIZE
	planet_levels = PLANET_STACK_DEPTH
	ruin_settings = /datum/planet_ruins/beach/rd_wp267_beach_510

/datum/planet/beach/rd_wp267_beach_510/rd_level_specs()
	return list(
		list(
			"cave_only" = FALSE,
			"links_down" = 8,
			"link_spacing" = 48,
			"link_type" = /obj/structure/stairs/stone,
		),
		list(
			"cave_only" = TRUE,
			"links_down" = 6,
			"link_spacing" = 48,
			"link_type" = /obj/structure/stairs/stone,
		),
		list(
			"cave_only" = TRUE,
		),
	)

/datum/overmap/planet/beach/rd_wp267_beach_510
	name = "Large Classic Beach"
	spawn_rate = -1
	planet_template = /datum/planet/beach/rd_wp267_beach_510

/obj/structure/overmap/planet/beach/rd_wp267_beach_510
	planet = /datum/overmap/planet/beach/rd_wp267_beach_510

/datum/controller/master/OnConfigLoad()
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job))
			if(!isnull(job["rustdream_ruin_builder"]))
				CONFIG_SET(flag/rustdream_ruin_builder, !!job["rustdream_ruin_builder"])
				if(job["rustdream_ruin_builder"])
					CONFIG_SET(number/rustdream_native_lighting, 1)
			if(!isnull(job["rustdream_classic_recipes"]))
				CONFIG_SET(flag/rustdream_classic_recipes, !!job["rustdream_classic_recipes"])
			if(job["rustdream_big_planet"])
				CONFIG_SET(string/rustdream_big_planet, "[job["rustdream_big_planet"]]")
			if(job["mode"] in list("wp244_breakdown", "wp244_probe", "wp255_verify", "wp264_planet_parity", "wp264_three_planets", "wp264_beach_wave_stress"))
				CONFIG_SET(number/rustdream_native_lighting, 1)
				CONFIG_SET(flag/rustdream_checked_unload, TRUE)
				CONFIG_SET(flag/rustdream_recipe_planets, TRUE)
				CONFIG_SET(flag/enable_stacked_planets, TRUE)
				CONFIG_SET(string/tts_http_url, "")
	return ..()

/datum/controller/subsystem/rustdream_bench
	/// Master gate for WP-244 phase & sleep hooks (zero overhead when FALSE).
	var/wp244_active = FALSE
	/// Fine-grained per-atom InitAtom / LateInitialize / build_coordinate timers (Arm B1 only).
	var/wp244_detail_timers = FALSE
	/// Emit rdprof_begin_sample / rdprof_end_sample around each build & teardown (Arm B1).
	var/wp244_round_profile = FALSE
	/// Capture world.Profile JSON around each build & teardown (Arm B2).
	var/wp244_world_profile = FALSE
	/// Run the post-build world-tie census on rep 1 of each planet (outside timed window).
	var/wp244_do_census = FALSE
	/// Reuse the rep-1 seed for warmup so cold and warm builds share one seed.
	var/wp244_same_seed = FALSE
	/// Class probe specs for mode == "wp244_probe".
	var/list/wp244_probe_classes

	/// Monotonic sleep accumulator (ms) for active build/teardown coroutine.
	var/wp244_sleep_ms = 0
	/// Monotonic worker-wait accumulator (ms) spent sleeping inside rd_job_wait.
	var/wp244_worker_wait_ms = 0
	/// Phase summary table: phase_name -> list("calls", "wall_ms", "active_ms", "sleep_ms").
	var/list/wp244_phases
	/// Open phase stacks for nested or re-entered phase calls: name -> list(list(t0_ms, sleep0_ms)).
	var/list/wp244_open_phases
	/// Per-ruin-template breakdown records for the current build.
	var/list/wp244_ruins
	/// Currently stamping ruin record (null outside ruin stamps).
	var/list/wp244_cur_ruin
	/// Open ruin step stacks: step_name -> list(t0_ms, sleep0_ms).
	var/list/wp244_cur_ruin_steps
	/// Context tag for InitAtom attribution.
	var/wp244_init_tag = "other"
	/// Stack of child inclusive ms for computing exact exclusive InitAtom time.
	var/list/wp244_init_child_ms
	/// Per-(tag|type) InitAtom stats: key -> list(count, excl_ms, incl_ms).
	var/list/wp244_init_stats
	/// Per-type LateInitialize stats: "[type]" -> list(count, ms).
	var/list/wp244_late_stats
	/// Per-flag obligation counts during checked teardown: "[flags]" -> count.
	var/list/wp244_td_flag_counts
	/// Teardown counters.
	var/wp244_td_movables = 0
	var/wp244_td_retired = 0
	var/wp255_bulk_deleted = 0
	var/wp255_bulk_skipped = 0
	var/wp255_checked_unload_ran = FALSE
	var/wp255_bounded_cleanup = FALSE
	/// Current round-profile sample index (matches NDJSON "workload" rows).
	var/wp244_prof_index = 0
	/// Index of all round-profile windows emitted in this boot.
	var/list/wp244_prof_manifest
	/// WP-250: world growth telemetry (255 -> 510, first large load only).
	var/list/wp250_grow_info
	/// WP-250: per-depth preparation & native/fallback route records.
	var/list/wp250_depth_prep
	var/list/wp250_depth_routes
	var/wp250_last_bulk_receivers = FALSE
	var/wp250_last_unregistered = FALSE
	/// WP-250: unload route & per-level certificate records.
	var/list/wp250_unload_info
	var/list/wp250_unload_certs
	var/list/wp250_td_flags_by_z
	var/list/wp250_td_retired_by_z
	var/list/wp250_td_movables_by_z
	/// WP-250: worldgen watchdog events fired during this window.
	var/list/wp250_watchdog_events
	/// WP-250: tidal DM generator counters (wp250b).
	var/wp250_tidal_connect_attempts = 0
	var/wp250_tidal_tunnels = 0
	var/wp250_tidal_seals = 0
	var/wp250_tidal_ladders = 0

/datum/controller/subsystem/rustdream_bench/proc/wp244_reset_window()
	rustg_time_reset("wp244_clock")
	wp244_sleep_ms = 0
	wp244_worker_wait_ms = 0
	wp244_phases = list()
	wp244_open_phases = list()
	wp244_ruins = list()
	wp244_cur_ruin = null
	wp244_cur_ruin_steps = null
	wp244_init_tag = "other"
	wp244_init_child_ms = list()
	wp244_init_stats = list()
	wp244_late_stats = list()
	wp244_td_flag_counts = list()
	wp244_td_movables = 0
	wp244_td_retired = 0
	wp250_grow_info = null
	wp250_depth_prep = list()
	wp250_depth_routes = list()
	wp250_last_bulk_receivers = FALSE
	wp250_last_unregistered = FALSE
	wp250_unload_info = list()
	wp250_unload_certs = list()
	wp250_td_flags_by_z = list()
	wp250_td_retired_by_z = list()
	wp250_td_movables_by_z = list()
	wp250_watchdog_events = list()
	wp250_tidal_connect_attempts = 0
	wp250_tidal_tunnels = 0
	wp250_tidal_seals = 0
	wp250_tidal_ladders = 0

/datum/controller/subsystem/rustdream_bench/proc/wp244_phase_begin(name)
	if(!wp244_active)
		return
	var/t0 = rustg_time_milliseconds("wp244_clock")
	var/list/stack = wp244_open_phases[name]
	if(!stack)
		stack = list()
		wp244_open_phases[name] = stack
	stack += list(list(t0, wp244_sleep_ms))

/datum/controller/subsystem/rustdream_bench/proc/wp244_phase_end(name)
	if(!wp244_active)
		return
	var/list/stack = wp244_open_phases?[name]
	if(!length(stack))
		return
	var/list/frame = stack[length(stack)]
	stack.len--
	var/t1 = rustg_time_milliseconds("wp244_clock")
	var/d_wall = max(0, t1 - frame[1])
	var/d_sleep = max(0, wp244_sleep_ms - frame[2])
	var/d_active = max(0, d_wall - d_sleep)
	var/list/rec = wp244_phases[name]
	if(!rec)
		rec = list("calls" = 0, "wall_ms" = 0, "active_ms" = 0, "sleep_ms" = 0)
		wp244_phases[name] = rec
	rec["calls"]++
	rec["wall_ms"] += d_wall
	rec["active_ms"] += d_active
	rec["sleep_ms"] += d_sleep

/datum/controller/subsystem/rustdream_bench/proc/wp244_ruin_begin(datum/map_template/ruin/ruin, turf/corner, is_deferred)
	if(wp269_watch_arm && !wp269_watch_target && corner && rd_ruin_builder_eligible(ruin) && ruin.width * ruin.height >= wp269_watch_min_tiles)
		wp269_watch_arm = FALSE
		wp269_watch_target = list(
			"ruin" = ruin,
			"corner" = corner,
			"x" = corner.x,
			"y" = corner.y,
			"z" = corner.z,
			"width" = ruin.width,
			"height" = ruin.height,
			"name" = ruin.name,
			"type" = "[ruin.type]",
			"mappath" = ruin.mappath,
		)
		while(wp269_watch_hold)
			sleep(world.tick_lag)
	if(!wp244_active)
		return
	var/t0 = rustg_time_milliseconds("wp244_clock")
	wp244_cur_ruin = list(
		"name" = ruin.name,
		"type" = "[ruin.type]",
		"mappath" = ruin.mappath,
		"width" = ruin.width,
		"height" = ruin.height,
		"tiles" = ruin.width * ruin.height,
		"deferred" = !!is_deferred,
		"cached_parse" = FALSE,
		"x" = corner?.x,
		"y" = corner?.y,
		"z" = corner?.z,
		"start_ms" = t0,
		"start_sleep_ms" = wp244_sleep_ms,
		"turfs_created" = 0,
		"objs_created" = 0,
		"mobs_created" = 0,
		"atoms_init" = 0,
		"atoms_late" = 0,
		"coord_area_ms" = 0,
		"coord_turf_ms" = 0,
		"coord_obj_ms" = 0,
		"steps" = list(),
	)
	wp244_cur_ruin_steps = list()

/datum/controller/subsystem/rustdream_bench/proc/wp244_ruin_step_begin(step_name)
	if(!wp244_active || !wp244_cur_ruin)
		return
	wp244_cur_ruin_steps[step_name] = list(rustg_time_milliseconds("wp244_clock"), wp244_sleep_ms)

/datum/controller/subsystem/rustdream_bench/proc/wp244_ruin_step_end(step_name)
	if(!wp244_active || !wp244_cur_ruin)
		return
	var/list/frame = wp244_cur_ruin_steps?[step_name]
	if(!frame)
		return
	wp244_cur_ruin_steps -= step_name
	var/t1 = rustg_time_milliseconds("wp244_clock")
	var/d_wall = max(0, t1 - frame[1])
	var/d_sleep = max(0, wp244_sleep_ms - frame[2])
	var/d_active = max(0, d_wall - d_sleep)
	var/list/steps = wp244_cur_ruin["steps"]
	var/list/rec = steps[step_name]
	if(!rec)
		rec = list("wall_ms" = 0, "active_ms" = 0, "sleep_ms" = 0)
		steps[step_name] = rec
	rec["wall_ms"] += d_wall
	rec["active_ms"] += d_active
	rec["sleep_ms"] += d_sleep

/datum/controller/subsystem/rustdream_bench/proc/wp244_ruin_end()
	if(!wp244_active || !wp244_cur_ruin)
		return
	var/t1 = rustg_time_milliseconds("wp244_clock")
	var/d_wall = max(0, t1 - wp244_cur_ruin["start_ms"])
	var/d_sleep = max(0, wp244_sleep_ms - wp244_cur_ruin["start_sleep_ms"])
	wp244_cur_ruin["wall_ms"] = round(d_wall, 0.01)
	wp244_cur_ruin["active_ms"] = round(max(0, d_wall - d_sleep), 0.01)
	wp244_cur_ruin["sleep_ms"] = round(d_sleep, 0.01)
	wp244_cur_ruin["coord_area_ms"] = round(wp244_cur_ruin["coord_area_ms"], 0.01)
	wp244_cur_ruin["coord_turf_ms"] = round(wp244_cur_ruin["coord_turf_ms"], 0.01)
	wp244_cur_ruin["coord_obj_ms"] = round(wp244_cur_ruin["coord_obj_ms"], 0.01)
	wp244_cur_ruin -= "start_ms"
	wp244_cur_ruin -= "start_sleep_ms"
	// Round step timings
	var/list/steps = wp244_cur_ruin["steps"]
	for(var/sname in steps)
		var/list/s = steps[sname]
		s["wall_ms"] = round(s["wall_ms"], 0.01)
		s["active_ms"] = round(s["active_ms"], 0.01)
		s["sleep_ms"] = round(s["sleep_ms"], 0.01)
	wp244_ruins += list(wp244_cur_ruin)
	wp244_cur_ruin = null
	wp244_cur_ruin_steps = null

/datum/controller/subsystem/rustdream_bench/proc/wp244_record_init(type_path, excl_ms, incl_ms)
	var/key = "[wp244_init_tag]|[type_path]"
	var/list/row = wp244_init_stats[key]
	if(!row)
		wp244_init_stats[key] = list(1, excl_ms, incl_ms)
	else
		row[1]++
		row[2] += excl_ms
		row[3] += incl_ms

/datum/controller/subsystem/rustdream_bench/proc/wp244_record_late(type_path, elapsed_ms)
	var/key = "[type_path]"
	var/list/row = wp244_late_stats[key]
	if(!row)
		wp244_late_stats[key] = list(1, elapsed_ms)
	else
		row[1]++
		row[2] += elapsed_ms

/// Snapshot SSgarbage counters + per-type qdel_item totals outside timed windows.
/datum/controller/subsystem/rustdream_bench/proc/wp244_gc_snapshot()
	var/list/q_lens = list()
	for(var/list/q as anything in SSgarbage.queues)
		q_lens += length(q)
	var/list/items_snap = list()
	for(var/path in SSgarbage.items)
		var/datum/qdel_item/item = SSgarbage.items[path]
		items_snap["[path]"] = list(item.qdels, item.destroy_time, item.hard_deletes, item.hard_delete_time, item.failures)
	return list(
		"totaldels" = SSgarbage.totaldels,
		"totalgcs" = SSgarbage.totalgcs,
		"queues" = q_lens,
		"pass_counts" = SSgarbage.pass_counts.Copy(),
		"fail_counts" = SSgarbage.fail_counts.Copy(),
		"items" = items_snap,
	)

/datum/controller/subsystem/rustdream_bench/proc/wp244_gc_delta(list/before, list/after)
	var/list/b_items = before["items"]
	var/list/a_items = after["items"]
	var/list/type_deltas = list()
	var/total_qdels = 0
	var/total_destroy_ms = 0
	var/total_harddels = 0
	var/total_harddel_ms = 0
	for(var/key in a_items)
		var/list/a = a_items[key]
		var/list/b = b_items[key]
		var/dq = a[1] - (b ? b[1] : 0)
		var/dt = a[2] - (b ? b[2] : 0)
		var/dh = a[3] - (b ? b[3] : 0)
		var/dht = a[4] - (b ? b[4] : 0)
		var/df = a[5] - (b ? b[5] : 0)
		if(dq || dh || df)
			total_qdels += dq
			total_destroy_ms += dt
			total_harddels += dh
			total_harddel_ms += dht
			type_deltas[key] = list("qdels" = dq, "destroy_ms" = round(dt, 0.01), "hard_deletes" = dh, "hard_delete_ms" = round(dht, 0.01), "failures" = df)
	return list(
		"delta_totaldels" = after["totaldels"] - before["totaldels"],
		"delta_totalgcs" = after["totalgcs"] - before["totalgcs"],
		"queues_before" = before["queues"],
		"queues_after" = after["queues"],
		"total_qdels" = total_qdels,
		"total_destroy_ms" = round(total_destroy_ms, 0.01),
		"total_hard_deletes" = total_harddels,
		"total_hard_delete_ms" = round(total_harddel_ms, 0.01),
		"by_type" = type_deltas,
	)

/datum/controller/subsystem/rustdream_bench/proc/wp244_lighting_snapshot()
	return list(
		"render_ms" = SSlighting.rd_render_ms,
		"render_rows" = SSlighting.rd_render_rows,
		"terrain_holders" = SSlighting.rd_terrain_holders,
		"terrain_holder_ms" = SSlighting.rd_terrain_holder_ms,
		"receiver_run_ms" = SSlighting.rd_receiver_run_ms,
		"source_batches" = terrain_source_batches,
		"source_rows" = terrain_source_rows,
		"receiver_runs" = terrain_receiver_runs,
		"receiver_tiles" = terrain_receiver_tiles,
		"holder_stats" = SSlighting.rd_native ? RD_CALL("rd_light_holder_stats")() : null,
	)

/datum/controller/subsystem/rustdream_bench/proc/wp244_lighting_delta(list/before, list/after)
	var/list/out = list()
	for(var/k in after)
		if(k == "holder_stats")
			continue
		out[k] = round(after[k] - before[k], 0.01)
	if(islist(after["holder_stats"]) && islist(before["holder_stats"]))
		var/list/hb = before["holder_stats"]
		var/list/ha = after["holder_stats"]
		var/list/hd = list()
		for(var/hk in list("accepted", "legacy_installed", "materialized", "dropped", "replaced", "disabled", "unsupported_class", "unsupported_template"))
			hd[hk] = (ha[hk] || 0) - (hb[hk] || 0)
		hd["anonymous_after"] = ha["anonymous"]
		if(islist(ha["callers"]))
			var/list/cd = list()
			var/list/cb = hb["callers"]
			for(var/cname in ha["callers"])
				var/dc = ha["callers"][cname] - (cb?[cname] || 0)
				if(dc)
					cd[cname] = dc
			hd["materialized_callers"] = cd
		out["holder_delta"] = hd
	return out

/// Wait until all background queues triggered by a planet build have completely drained.
/datum/controller/subsystem/rustdream_bench/proc/wp244_wait_full_settle(cap_ds = 120 SECONDS)
	var/start_wt = world.time
	var/deadline = start_wt + cap_ds
	var/idle_ticks = 0
	var/smoothing_waits = 0
	var/air_waits = 0
	var/light_waits = 0
	while(world.time < deadline)
		var/smooth_busy = rd_census_smoothing_pending()
		var/air_busy = length(SSair.adjacent_rebuild) || length(SSair.rebuild_queue) || length(SSair.expansion_queue)
		var/light_busy = SSlighting.rd_native && (SSlighting.rd_render_idle_tick < start_wt || length(SSlighting.rd_dirty_overlay_cells) || length(SSlighting.rd_overlay_queue))
		if(smooth_busy)
			smoothing_waits++
		if(air_busy)
			air_waits++
		if(light_busy)
			light_waits++
		if(!smooth_busy && !air_busy && !light_busy)
			idle_ticks++
			if(idle_ticks >= 2)
				return list("ok" = TRUE, "waited_ds" = world.time - start_wt, "smooth_ticks" = smoothing_waits, "air_ticks" = air_waits, "light_ticks" = light_waits)
		else
			idle_ticks = 0
		sleep(world.tick_lag)
	return list("ok" = FALSE, "waited_ds" = world.time - start_wt, "smooth_ticks" = smoothing_waits, "air_ticks" = air_waits, "light_ticks" = light_waits,
		"rem_smooth" = rd_census_smoothing_pending(), "rem_air_adj" = length(SSair.adjacent_rebuild), "rem_air_reb" = length(SSair.rebuild_queue),
		"rem_light_dirty" = length(SSlighting.rd_dirty_overlay_cells), "rem_light_oq" = length(SSlighting.rd_overlay_queue))

/// Non-materializing layer audit: never reads tile.lighting_object/underlays/appearance/vars,
/// so anonymous renderer-owned lighting holders stay unmaterialized before teardown.
/datum/controller/subsystem/rustdream_bench/proc/wp244_audit_layer(datum/map_footprint/fp)
	var/list/result = list()
	if(!fp)
		return result
	var/list/turf/block_turfs = fp.get_block()
	result["footprint_rect"] = list(fp.low_x, fp.low_y, fp.high_x, fp.high_y, fp.z_value)
	result["slot_index"] = fp.slot_index
	result["tile_count"] = length(block_turfs)
	var/list/turf_types = list()
	var/list/area_types = list()
	var/dm_holders = 0
	var/native_receivers = 0
	var/turf_lights = 0
	var/movables = 0
	var/mobs = 0
	var/objs = 0
	var/genturf_remaining = 0
	var/native_light = !!SSlighting.rd_native
	for(var/turf/tile as anything in block_turfs)
		var/tkey = "[tile.type]"
		turf_types[tkey] = (turf_types[tkey] || 0) + 1
		var/akey = "[tile.loc ? tile.loc.type : "null"]"
		area_types[akey] = (area_types[akey] || 0) + 1
		if(native_light)
			if(RD_CALL("rd_light_dm_holder")(tile))
				dm_holders++
			if(RD_CALL("rd_light_receiver")(tile))
				native_receivers++
		else if(tile.lighting_object)
			dm_holders++
		if(tile.light || tile.rd_light_registered)
			turf_lights++
		if(istype(tile, /turf/open/genturf))
			genturf_remaining++
		for(var/atom/movable/thing as anything in tile.contents)
			if(!native_light && thing == tile.lighting_object)
				continue
			if(istype(thing, /obj/effect/temp_visual) || istype(thing, /obj/effect/dummy/lighting_obj))
				continue
			movables++
			if(ismob(thing))
				mobs++
			else if(isobj(thing))
				objs++
		CHECK_TICK
	result["turf_types"] = turf_types
	result["area_types"] = area_types
	result["dm_lighting_holders"] = dm_holders
	result["native_light_receivers"] = native_receivers
	result["turf_lights"] = turf_lights
	result["movables"] = movables
	result["mobs"] = mobs
	result["objs"] = objs
	result["genturf_remaining"] = genturf_remaining
	if(rd_has("level_vertical"))
		result["vertical_stats"] = RD_CALL("rd_vertical_stats")(fp.z_value, fp.low_x, fp.low_y, fp.get_width(), fp.get_height())
	return result

/// Audit all layers of a planet footprint (single-level or stacked).
/datum/controller/subsystem/rustdream_bench/proc/wp244_audit_all_layers(datum/map_footprint/root)
	var/list/out = list()
	if(!root)
		return out
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		out += list(wp244_audit_layer(layer))
		CHECK_TICK
	return out

/// Collect exact counts of every world tie held by a real built planet (runs outside timed windows).
/datum/controller/subsystem/rustdream_bench/proc/wp244_census_planet(obj/structure/overmap/planet/target)
	var/datum/map_footprint/root = target?.footprint
	if(!root)
		return list("error" = "no footprint")
	var/list/layers = root.get_stack_footprints()
	var/list/z_set = list()
	var/list/in_planet = list()
	var/list/areas = list()
	var/list/turfs = list()
	var/list/top_movables = list()
	var/list/nested_movables = list()
	var/list/components = list()
	var/list/ai_ctrls = list()
	var/list/dm_holders = list()

	var/turf_total = 0
	var/turf_open = 0
	var/turf_closed = 0
	var/turf_openspace = 0
	var/turf_shared_air = 0
	var/turf_private_air = 0
	var/turf_no_air = 0
	var/turf_with_adj = 0
	var/turf_adj_edges = 0
	var/turf_adj_cross_boundary = 0
	var/turf_with_biome = 0
	var/turf_with_vis = 0
	var/turf_vis_entries = 0
	var/turf_baseturf_list = 0
	var/turf_light_dm_holder = 0
	var/turf_light_native_receiver = 0
	var/turf_light_registered = 0
	var/turf_dm_light_source = 0
	var/turf_with_traits = 0
	var/turf_with_filters = 0
	var/turf_with_weakref = 0

	var/movable_light_registered = 0
	var/movable_dm_light_source = 0
	var/movable_with_contents = 0
	var/movable_with_spatial_key = 0
	var/movable_with_traits = 0
	var/movable_with_filters = 0
	var/movable_with_weakref = 0
	var/movable_with_ai = 0
	var/cables_with_powernet = 0
	var/atmos_with_nodes = 0
	var/ladders_linked = 0
	var/mobs_living = 0
	var/mobs_dead = 0
	var/mobs_with_faction = 0
	var/z_holders = 0
	var/list/movable_types = list()

	for(var/datum/map_footprint/layer as anything in layers)
		z_set["[layer.z_value]"] = TRUE

	for(var/datum/map_footprint/layer as anything in layers)
		for(var/turf/tile as anything in layer.get_block())
			turf_total++
			in_planet[tile] = TRUE
			turfs += tile
			var/area/a = tile.loc
			if(a && !areas[a])
				areas[a] = TRUE
				in_planet[a] = TRUE
			if(isopenspaceturf(tile))
				turf_openspace++
			if(isopenturf(tile))
				turf_open++
				var/turf/open/ot = tile
				if(ot.has_shared_planet_air())
					turf_shared_air++
				else if(ot.air)
					turf_private_air++
				else
					turf_no_air++
			else
				turf_closed++
			if(length(tile.atmos_adjacent_turfs))
				turf_with_adj++
				turf_adj_edges += length(tile.atmos_adjacent_turfs)
				for(var/turf/nb as anything in tile.atmos_adjacent_turfs)
					if(!z_set["[nb.z]"] || !ISINRANGE(nb.x, root.low_x, root.high_x) || !ISINRANGE(nb.y, root.low_y, root.high_y))
						turf_adj_cross_boundary++
			if(tile.generating_biome)
				turf_with_biome++
			if(length(tile.vis_contents))
				turf_with_vis++
				turf_vis_entries += length(tile.vis_contents)
			if(islist(tile.baseturfs))
				turf_baseturf_list++
			if(tile.rd_light_registered)
				turf_light_registered++
			if(tile.light)
				turf_dm_light_source++
			if(SSlighting.rd_native)
				var/datum/lighting_object/holder = RD_CALL("rd_light_dm_holder")(tile)
				if(holder)
					turf_light_dm_holder++
					dm_holders += holder
					in_planet[holder] = TRUE
				if(RD_CALL("rd_light_receiver")(tile))
					turf_light_native_receiver++
			else if(tile.lighting_object)
				turf_light_dm_holder++
				dm_holders += tile.lighting_object
				in_planet[tile.lighting_object] = TRUE
			if(length(tile._status_traits))
				turf_with_traits++
			if(length(tile.filter_data))
				turf_with_filters++
			if(tile.weak_reference)
				turf_with_weakref++

			for(var/atom/movable/m as anything in tile.contents)
				if(SSlighting.rd_native ? FALSE : (m == tile.lighting_object))
					continue
				if(in_planet[m])
					continue
				in_planet[m] = TRUE
				top_movables += m
				var/list/all_c = m.get_all_contents()
				if(length(all_c) > 1)
					movable_with_contents++
					for(var/i in 2 to length(all_c))
						var/atom/movable/sub = all_c[i]
						if(ismovable(sub) && !in_planet[sub])
							in_planet[sub] = TRUE
							nested_movables += sub
			CHECK_TICK

	var/list/all_movables = top_movables + nested_movables
	for(var/atom/movable/m as anything in all_movables)
		movable_types["[m.type]"]++
		if(m.rd_light_registered)
			movable_light_registered++
		if(m.light)
			movable_dm_light_source++
		if(m.spatial_grid_key)
			movable_with_spatial_key++
		if(length(m._status_traits))
			movable_with_traits++
		if(length(m.filter_data))
			movable_with_filters++
		if(m.weak_reference)
			movable_with_weakref++
		if(m.ai_controller && isdatum(m.ai_controller))
			movable_with_ai++
			if(!in_planet[m.ai_controller])
				in_planet[m.ai_controller] = TRUE
				ai_ctrls += m.ai_controller
		if(istype(m, /obj/effect/abstract/z_holder))
			z_holders++
		if(istype(m, /obj/structure/cable))
			var/obj/structure/cable/c = m
			if(c.powernet)
				cables_with_powernet++
		if(istype(m, /obj/machinery/atmospherics))
			var/obj/machinery/atmospherics/am = m
			if(length(am.nodes))
				atmos_with_nodes++
		if(istype(m, /obj/structure/ladder))
			var/obj/structure/ladder/lad = m
			if(lad.up || lad.down)
				ladders_linked++
		if(isliving(m))
			var/mob/living/ml = m
			if(ml.stat == DEAD)
				mobs_dead++
			else
				mobs_living++
			if(length(ml.faction))
				mobs_with_faction++
		CHECK_TICK

	// Collect all components owned by areas, turfs, and movables.
	var/list/atoms_all = list()
	for(var/area/a as anything in areas)
		atoms_all += a
	atoms_all += turfs
	atoms_all += all_movables

	var/comp_host_atoms = 0
	var/comp_total = 0
	var/comp_transferable = 0
	var/list/comp_by_type = list()
	for(var/datum/d as anything in atoms_all)
		var/list/dc = d._datum_components
		if(length(dc))
			comp_host_atoms++
			for(var/ctype in dc)
				var/val = dc[ctype]
				if(islist(val))
					for(var/datum/component/c as anything in val)
						comp_total++
						comp_by_type["[c.type]"]++
						if(c.can_transfer)
							comp_transferable++
						if(!in_planet[c])
							in_planet[c] = TRUE
							components += c
				else if(istype(val, /datum/component))
					var/datum/component/c = val
					comp_total++
					comp_by_type["[c.type]"]++
					if(c.can_transfer)
						comp_transferable++
					if(!in_planet[c])
						in_planet[c] = TRUE
						components += c
		CHECK_TICK

	// Collect signal, timer, and cooldown ties across ALL planet datums (atoms + components + AI controllers + holders).
	var/list/all_datums = atoms_all + components + ai_ctrls + dm_holders
	var/listen_atoms = 0
	var/listen_edges_total = 0
	var/listen_edges_internal = 0
	var/listen_edges_element = 0
	var/listen_edges_subsystem = 0
	var/listen_edges_other_ext = 0
	var/list/listen_by_signal = list()
	var/list/listen_ext_listener_types = list()

	var/sigproc_atoms = 0
	var/sigproc_edges_total = 0
	var/sigproc_edges_internal = 0
	var/sigproc_edges_subsystem = 0
	var/sigproc_edges_other_ext = 0
	var/list/sigproc_by_signal = list()
	var/list/sigproc_ext_target_types = list()

	var/timer_datums = 0
	var/timer_total = 0
	var/list/timer_owner_types = list()
	var/cooldown_datums = 0
	var/cooldown_total = 0

	for(var/datum/d as anything in all_datums)
		var/list/ll = d._listen_lookup
		if(length(ll))
			listen_atoms++
			for(var/sig in ll)
				var/entry = ll[sig]
				var/list/listeners = islist(entry) ? entry : list(entry)
				for(var/datum/L as anything in listeners)
					listen_edges_total++
					listen_by_signal["[sig]"]++
					if(in_planet[L])
						listen_edges_internal++
					else if(istype(L, /datum/element))
						listen_edges_element++
						listen_ext_listener_types["[L.type]"]++
					else if(istype(L, /datum/controller))
						listen_edges_subsystem++
						listen_ext_listener_types["[L.type]"]++
					else
						listen_edges_other_ext++
						listen_ext_listener_types["[L ? L.type : "null"]"]++
		var/list/sp = d._signal_procs
		if(length(sp))
			sigproc_atoms++
			for(var/datum/tgt as anything in sp)
				var/list/sigs = sp[tgt]
				var/n_sigs = islist(sigs) ? length(sigs) : 1
				sigproc_edges_total += n_sigs
				if(islist(sigs))
					for(var/s in sigs)
						sigproc_by_signal["[s]"]++
				if(in_planet[tgt])
					sigproc_edges_internal += n_sigs
				else if(istype(tgt, /datum/controller))
					sigproc_edges_subsystem += n_sigs
					sigproc_ext_target_types["[tgt.type]"] += n_sigs
				else
					sigproc_edges_other_ext += n_sigs
					sigproc_ext_target_types["[tgt ? tgt.type : "null"]"] += n_sigs
		if(length(d._active_timers))
			timer_datums++
			timer_total += length(d._active_timers)
			timer_owner_types["[d.type]"] += length(d._active_timers)
		if(length(d.cooldowns))
			cooldown_datums++
			cooldown_total += length(d.cooldowns)
		CHECK_TICK

	// Area state
	var/area_count = length(areas)
	var/area_with_apc = 0
	var/area_in_areas_by_type = 0
	var/area_in_glob_areas = 0
	var/area_in_areas_in_z = 0
	var/list/area_types = list()
	for(var/area/a as anything in areas)
		area_types["[a.type]"]++
		if(a.apc)
			area_with_apc++
		if(GLOB.areas_by_type[a.type] == a)
			area_in_areas_by_type++
		if(a in GLOB.areas)
			area_in_glob_areas++
	for(var/z_key in z_set)
		var/list/az = SSmapping.areas_in_z[z_key]
		for(var/area/a as anything in az)
			if(areas[a])
				area_in_areas_in_z++

	// Global & subsystem list memberships
	var/list/lists_counts = list()
	lists_counts["SSmachines.processing"] = wp244_count_in(SSmachines.processing, in_planet)
	lists_counts["SSmachines.processing_early"] = wp244_count_in(SSmachines.processing_early, in_planet)
	lists_counts["SSmachines.processing_late"] = wp244_count_in(SSmachines.processing_late, in_planet)
	lists_counts["SSmachines.processing_apcs"] = wp244_count_in(SSmachines.processing_apcs, in_planet)
	lists_counts["SSmachines.all_machines"] = wp244_count_in(SSmachines.get_machines_by_type_and_subtypes(/obj/machinery), in_planet)
	var/pnet_count = 0
	for(var/datum/powernet/pn as anything in SSmachines.powernets)
		var/hit = FALSE
		for(var/obj/structure/cable/c as anything in pn.cables)
			if(in_planet[c])
				hit = TRUE
				break
		if(hit)
			pnet_count++
	lists_counts["SSmachines.powernets"] = pnet_count
	lists_counts["SSobj.processing"] = wp244_count_in(SSobj.processing, in_planet)
	lists_counts["SSprocessing.processing"] = wp244_count_in(SSprocessing.processing, in_planet)
	lists_counts["SSfastprocess.processing"] = wp244_count_in(SSfastprocess.processing, in_planet)
	lists_counts["SSair.active_turfs"] = wp244_count_in(SSair.active_turfs, in_planet)
	var/eg_count = 0
	for(var/datum/excited_group/eg as anything in SSair.excited_groups)
		for(var/turf/t as anything in eg.turf_list)
			if(in_planet[t])
				eg_count++
				break
	lists_counts["SSair.excited_groups"] = eg_count
	lists_counts["SSair.adjacent_rebuild"] = wp244_count_in(SSair.adjacent_rebuild, in_planet)
	lists_counts["SSair.atmos_machinery"] = wp244_count_in(SSair.atmos_machinery, in_planet)
	lists_counts["SSair.atom_process"] = wp244_count_in(SSair.atom_process, in_planet)
	var/pipe_net_count = 0
	for(var/datum/pipeline/pl as anything in SSair.networks)
		for(var/atom/m as anything in pl.members)
			if(in_planet[m])
				pipe_net_count++
				break
	lists_counts["SSair.networks"] = pipe_net_count
	lists_counts["SSair.high_pressure_delta"] = wp244_count_in(SSair.high_pressure_delta, in_planet)
	lists_counts["SSair.active_super_conductivity"] = wp244_count_in(SSair.active_super_conductivity, in_planet)
	lists_counts["SSicon_smooth.smooth_queue"] = wp244_count_in(SSicon_smooth.smooth_queue, in_planet)
	lists_counts["SSicon_smooth.deferred"] = wp244_count_in(SSicon_smooth.deferred, in_planet)
	lists_counts["SSlighting.rd_overlay_watchers"] = wp244_count_in(SSlighting.rd_overlay_watchers, in_planet)
	lists_counts["SSlighting.rd_overlay_queue"] = wp244_count_in(SSlighting.rd_overlay_queue, in_planet)
	lists_counts["SSshuttle.stationary_docking_ports"] = wp244_count_in(SSshuttle.stationary_docking_ports, in_planet)

	var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[target.planet_key]
	lists_counts["SSplanet_mobs.surface_spawn_turfs"] = length(tracker?.surface_spawn_turfs)
	lists_counts["SSweather.owned_areas"] = length(target.weather_site?.owned_areas)

	// Spatial grid entries in our z-levels
	var/sg_hearing = 0
	var/sg_clients = 0
	var/sg_atmos = 0
	for(var/datum/map_footprint/layer as anything in layers)
		var/list/z_grid = LAZYACCESS(SSspatial_grid.grids_by_z_level, layer.z_value)
		for(var/list/row as anything in z_grid)
			for(var/datum/spatial_grid_cell/cell as anything in row)
				if(length(cell.hearing_contents))
					sg_hearing += wp244_count_in(cell.hearing_contents, in_planet)
				if(length(cell.client_contents))
					sg_clients += wp244_count_in(cell.client_contents, in_planet)
				if(length(cell.atmos_contents))
					sg_atmos += wp244_count_in(cell.atmos_contents, in_planet)
		CHECK_TICK
	lists_counts["SSspatial_grid.hearing"] = sg_hearing
	lists_counts["SSspatial_grid.clients"] = sg_clients
	lists_counts["SSspatial_grid.atmos"] = sg_atmos

	// AI controllers
	lists_counts["GLOB.ai_controllers_ON"] = wp244_count_in(GLOB.ai_controllers_by_status[AI_STATUS_ON], in_planet)
	lists_counts["GLOB.ai_controllers_IDLE"] = wp244_count_in(GLOB.ai_controllers_by_status[AI_STATUS_IDLE], in_planet)
	lists_counts["GLOB.ai_controllers_OFF"] = wp244_count_in(GLOB.ai_controllers_by_status[AI_STATUS_OFF], in_planet)

	// Global lists
	lists_counts["GLOB.mob_list"] = wp244_count_in(GLOB.mob_list, in_planet)
	lists_counts["GLOB.alive_mob_list"] = wp244_count_in(GLOB.alive_mob_list, in_planet)
	lists_counts["GLOB.dead_mob_list"] = wp244_count_in(GLOB.dead_mob_list, in_planet)
	lists_counts["GLOB.mob_living_list"] = wp244_count_in(GLOB.mob_living_list, in_planet)
	lists_counts["GLOB.carbon_list"] = wp244_count_in(GLOB.carbon_list, in_planet)
	lists_counts["GLOB.human_list"] = wp244_count_in(GLOB.human_list, in_planet)
	var/sa_count = 0
	for(var/list/sa_bucket as anything in GLOB.simple_animals)
		sa_count += wp244_count_in(sa_bucket, in_planet)
	lists_counts["GLOB.simple_animals"] = sa_count
	lists_counts["GLOB.cable_list"] = wp244_count_in(GLOB.cable_list, in_planet)
	lists_counts["GLOB.landmarks_list"] = wp244_count_in(GLOB.landmarks_list, in_planet)
	lists_counts["GLOB.ruin_landmarks"] = wp244_count_in(GLOB.ruin_landmarks, in_planet)
	lists_counts["GLOB.starlight"] = wp244_count_in(GLOB.starlight, in_planet)
	lists_counts["GLOB.station_turfs"] = wp244_count_in(GLOB.station_turfs, in_planet)
	lists_counts["GLOB.ladders"] = wp244_count_in(GLOB.ladders, in_planet)
	lists_counts["GLOB.stairs"] = wp244_count_in(GLOB.stairs, in_planet)
	lists_counts["GLOB.mob_spawners"] = wp244_count_in(GLOB.mob_spawners, in_planet)
	lists_counts["GLOB.portals"] = wp244_count_in(GLOB.portals, in_planet)
	lists_counts["GLOB.mechas_list"] = wp244_count_in(GLOB.mechas_list, in_planet)
	lists_counts["GLOB.intercoms_list"] = wp244_count_in(GLOB.intercoms_list, in_planet)
	lists_counts["GLOB.all_abstract_markers"] = wp244_count_in(GLOB.all_abstract_markers, in_planet)
	lists_counts["GLOB.areas"] = area_in_glob_areas
	lists_counts["GLOB.areas_by_type"] = area_in_areas_by_type
	lists_counts["SSmapping.areas_in_z"] = area_in_areas_in_z

	var/list/result = list(
		"planet_type" = "[target.type]",
		"levels" = length(layers),
		"dims" = list(root.get_width(), root.get_height(), length(layers)),
		"counts" = list(
			"areas" = area_count,
			"area_with_apc" = area_with_apc,
			"turfs" = turf_total,
			"turf_open" = turf_open,
			"turf_closed" = turf_closed,
			"turf_openspace" = turf_openspace,
			"top_movables" = length(top_movables),
			"nested_movables" = length(nested_movables),
			"total_movables" = length(all_movables),
			"components" = comp_total,
			"component_host_atoms" = comp_host_atoms,
			"components_transferable" = comp_transferable,
			"ai_controllers" = length(ai_ctrls),
			"dm_lighting_holders" = length(dm_holders),
			"z_holders" = z_holders,
		),
		"turf_state" = list(
			"shared_planet_air" = turf_shared_air,
			"private_air" = turf_private_air,
			"no_air" = turf_no_air,
			"with_atmos_adj" = turf_with_adj,
			"atmos_adj_edges" = turf_adj_edges,
			"atmos_adj_cross_boundary" = turf_adj_cross_boundary,
			"with_biome_ref" = turf_with_biome,
			"with_vis_contents" = turf_with_vis,
			"vis_contents_entries" = turf_vis_entries,
			"baseturf_list" = turf_baseturf_list,
			"light_dm_holder" = turf_light_dm_holder,
			"light_native_receiver" = turf_light_native_receiver,
			"light_registered" = turf_light_registered,
			"dm_light_source" = turf_dm_light_source,
			"with_traits" = turf_with_traits,
			"with_filters" = turf_with_filters,
			"with_weakref" = turf_with_weakref,
		),
		"movable_state" = list(
			"light_registered" = movable_light_registered,
			"dm_light_source" = movable_dm_light_source,
			"with_contents" = movable_with_contents,
			"with_spatial_key" = movable_with_spatial_key,
			"with_traits" = movable_with_traits,
			"with_filters" = movable_with_filters,
			"with_weakref" = movable_with_weakref,
			"with_ai_controller" = movable_with_ai,
			"cables_with_powernet" = cables_with_powernet,
			"atmos_with_nodes" = atmos_with_nodes,
			"ladders_linked" = ladders_linked,
			"mobs_living" = mobs_living,
			"mobs_dead" = mobs_dead,
			"mobs_with_faction" = mobs_with_faction,
		),
		"signals" = list(
			"listen_datums" = listen_atoms,
			"listen_edges_total" = listen_edges_total,
			"listen_edges_internal" = listen_edges_internal,
			"listen_edges_element" = listen_edges_element,
			"listen_edges_subsystem" = listen_edges_subsystem,
			"listen_edges_other_ext" = listen_edges_other_ext,
			"listen_by_signal" = listen_by_signal,
			"listen_ext_listener_types" = listen_ext_listener_types,
			"sigproc_datums" = sigproc_atoms,
			"sigproc_edges_total" = sigproc_edges_total,
			"sigproc_edges_internal" = sigproc_edges_internal,
			"sigproc_edges_subsystem" = sigproc_edges_subsystem,
			"sigproc_edges_other_ext" = sigproc_edges_other_ext,
			"sigproc_by_signal" = sigproc_by_signal,
			"sigproc_ext_target_types" = sigproc_ext_target_types,
		),
		"timers" = list(
			"active_timer_datums" = timer_datums,
			"active_timers_total" = timer_total,
			"timer_owner_types" = timer_owner_types,
			"cooldown_datums" = cooldown_datums,
			"cooldowns_total" = cooldown_total,
		),
		"components_by_type" = comp_by_type,
		"area_types" = area_types,
		"movable_types" = movable_types,
		"global_and_subsystem_lists" = lists_counts,
	)
	// Release census list references synchronously so teardown does not see
	// stale refcounts from the benchmark census itself under the tick collector.
	in_planet.Cut()
	areas.Cut()
	turfs.Cut()
	top_movables.Cut()
	nested_movables.Cut()
	all_movables.Cut()
	components.Cut()
	ai_ctrls.Cut()
	dm_holders.Cut()
	return result

/datum/controller/subsystem/rustdream_bench/proc/wp244_count_in(list/haystack, list/membership)
	if(!length(haystack))
		return 0
	var/n = 0
	for(var/item as anything in haystack)
		if(membership[item])
			n++
	return n

/// Dump certified/discovered turf class table and routes for our 5 target planets.
/datum/controller/subsystem/rustdream_bench/proc/wp244_collect_certification_table()
	var/list/target_templates = list(
		/datum/planet/snow/deep/full,
		/datum/planet/multiz/mycelial_abyss,
		/datum/planet/snow/deep,
		/datum/planet/lava,
		/datum/planet/beach,
	)
	var/list/routes = list()
	var/list/classes_info = list()
	var/list/certified = rd_local_image_classes()
	for(var/template in target_templates)
		var/list/r = rd_planet_route(template)
		routes["[template]"] = list("route" = r["route"], "why" = r["why"])
		for(var/path in r["classes"])
			var/pkey = "[path]"
			if(!classes_info[pkey])
				classes_info[pkey] = list(
					"certified" = !!(path in certified),
					"discovered_reason" = SSrd_planet_tiles.discovered_classes[path],
					"planets" = list(),
				)
			classes_info[pkey]["planets"] += "[template]"
	var/list/all_cert = list()
	for(var/path in certified)
		all_cert += "[path]"
	return list("routes" = routes, "target_classes" = classes_info, "all_certified" = all_cert)

/datum/controller/subsystem/rustdream_bench/proc/wp244_run_one(planet_key, rep, is_warmup, seed)
	var/obj/structure/overmap/planet/target = find_or_spawn_planet(planet_key)
	if(!target)
		log_world("wp244: FAILED to find/spawn planet '[planet_key]'")
		return list("planet" = planet_key, "rep" = rep, "warmup" = is_warmup, "error" = "no planet contact")

	var/band = (planet_key == "mycelial") ? ZONE_RED : zone_band
	target.zone_band = band
	target.preserve_level = FALSE
	target.cancel_despawn_timer()
	target.worldgen_seed = seed
	LAZYSET(busy_seeds, target, seed)
	rand_seed(seed)

	var/pre_maxx = world.maxx
	var/pre_maxy = world.maxy
	var/pre_maxz = world.maxz
	var/pre_runtimes = GLOB.total_runtimes
	var/list/gc_before_build = wp244_gc_snapshot()
	var/list/light_before_build = wp244_lighting_snapshot()
	var/builder_hits_0 = SSrd_ruin_builder?.live_hits || 0
	var/builder_misses_0 = SSrd_ruin_builder?.live_misses || 0
	var/builder_refusals_0 = SSrd_ruin_builder?.live_refusals || 0
	var/builder_aborts_0 = SSrd_ruin_builder?.live_aborts || 0
	var/list/builder_pool_before = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null
	if(SSrd_ruin_builder)
		SSrd_ruin_builder.live_max_slice_ms = 0

	var/detail_tag = is_warmup ? "warmup_[planet_key]_[rep]" : "[planet_key]_[rep]"
	mycelial_phases = list()
	request_memory_sample("[detail_tag]_pre_build", planet_key, rep)

	// Align to clean tick boundary with meter_all_plans = TRUE BEFORE resetting wp244_clock
	begin_measurement("[detail_tag]_build")
	wp244_reset_window()
	var/build_start_wt = world.time
	var/build_start_tick = GLOB.rustdream_bench_ticks
	wp244_active = TRUE
	var/build_prof_idx = null
	if(wp244_round_profile)
		rdprof_begin_sample()
		build_prof_idx = ++wp244_prof_index
		wp244_prof_manifest += list(list("idx" = build_prof_idx, "planet" = planet_key, "rep" = rep, "warmup" = is_warmup, "seed" = seed, "op" = "build", "wt" = world.time))
	if(wp244_world_profile)
		world.Profile(PROFILE_REFRESH)
		world.Profile(PROFILE_REFRESH, "sendmaps")

	var/load_result = target.load_level()
	var/dock_wall_ms = rustg_time_milliseconds("wp244_clock")
	var/dock_sleep_ms = wp244_sleep_ms
	var/dock_active_ms = max(0, dock_wall_ms - dock_sleep_ms)
	var/dock_worker_wait_ms = wp244_worker_wait_ms
	var/dock_wt = world.time
	var/deferred_at_ready = target.rd_deferred_at_ready

	// Wait for deferred ruins (whole-level planets)
	var/deferred_wait_start = rustg_time_milliseconds("wp244_clock")
	var/ruin_deadline = world.time + 10 MINUTES
	while(target.rd_build && world.time < ruin_deadline)
		sleep(world.tick_lag)
	var/ruins_done_wall_ms = rustg_time_milliseconds("wp244_clock")
	var/deferred_wall_ms = ruins_done_wall_ms - deferred_wait_start

	// Wait for smoothing, air adjacent_rebuild, and native lighting drain
	var/settle_start_ms = rustg_time_milliseconds("wp244_clock")
	var/list/settle_info = wp244_wait_full_settle(300 SECONDS)
	var/full_ready_wall_ms = rustg_time_milliseconds("wp244_clock")
	var/settle_wall_ms = full_ready_wall_ms - settle_start_ms
	var/full_ready_wt = world.time
	var/full_ready_tick = GLOB.rustdream_bench_ticks

	if(wp244_world_profile)
		var/wp_procs = world.Profile(PROFILE_STOP, format = "json")
		var/wp_maps = world.Profile(PROFILE_STOP, "sendmaps", format = "json")
		var/tag = is_warmup ? "warmup_[planet_key]_[rep]" : "[planet_key]_[rep]"
		rustg_file_write("[wp_procs]", "[out_dir]/world_profile_[tag]_build.json")
		rustg_file_write("[wp_maps]", "[out_dir]/world_profile_[tag]_build_sendmaps.json")
	if(wp244_round_profile)
		rdprof_end_sample()

	wp244_active = FALSE
	var/total_load_window_ms = end_measurement()
	request_memory_sample("[detail_tag]_post_build", planet_key, rep)
	var/list/build_ticks = tick_samples.Copy()
	var/list/build_stages = stage_records.Copy()
	var/list/build_phases = wp244_phases.Copy()
	var/list/build_ruins = wp244_ruins.Copy()
	var/list/build_init_stats = wp244_init_stats.Copy()
	var/list/build_late_stats = wp244_late_stats.Copy()
	var/list/build_mycelial_phases = mycelial_phases.Copy()
	var/list/build_grow_info = islist(wp250_grow_info) ? wp250_grow_info.Copy() : null
	var/list/build_depth_routes = wp250_depth_routes.Copy()
	var/list/build_watchdog_events = wp250_watchdog_events.Copy()
	var/list/build_tidal_counts = list(
		"connect_attempts" = wp250_tidal_connect_attempts,
		"tunnels" = wp250_tidal_tunnels,
		"seals" = wp250_tidal_seals,
		"ladders" = wp250_tidal_ladders,
	)
	mycelial_phases = null
	mycelial_inputs = null

	var/list/gc_after_build = wp244_gc_snapshot()
	var/list/light_after_build = wp244_lighting_snapshot()
	var/list/build_gc_delta = wp244_gc_delta(gc_before_build, gc_after_build)
	var/list/build_light_delta = wp244_lighting_delta(light_before_build, light_after_build)
	var/list/builder_pool_after = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null
	var/list/build_builder_summary = list(
		"enabled" = !!rd_ruin_builder_enabled(),
		"hits" = (SSrd_ruin_builder?.live_hits || 0) - builder_hits_0,
		"misses" = (SSrd_ruin_builder?.live_misses || 0) - builder_misses_0,
		"refusals" = (SSrd_ruin_builder?.live_refusals || 0) - builder_refusals_0,
		"aborts" = (SSrd_ruin_builder?.live_aborts || 0) - builder_aborts_0,
		"max_slice_ms" = round(SSrd_ruin_builder?.live_max_slice_ms || 0, 0.01),
		"pool_before" = builder_pool_before,
		"pool_after" = builder_pool_after,
	)

	var/post_maxx = world.maxx
	var/post_maxy = world.maxy
	var/post_maxz = world.maxz
	var/build_runtimes = GLOB.total_runtimes - pre_runtimes
	var/build_atoms = GLOB.rustdream_bench_atoms_created
	var/build_turfs_new = GLOB.rustdream_bench_turfs_new
	var/build_changeturfs = GLOB.rustdream_bench_changeturfs
	var/build_raw_swaps = GLOB.rustdream_bench_raw_swaps
	var/used_plan = target.rd_built
	var/used_classic = target.rd_last_classic_recipe
	var/used_authored = target.rd_authored_recipe_ground
	var/plan_route_reason = target.rd_plan_route_reason
	var/planned_ruins = target.rd_planned_ruins
	var/stamped_ruins = target.rd_stamped_ruins
	var/list/stack_metrics = islist(target.rd_stack_last_metrics) ? target.rd_stack_last_metrics.Copy() : null

	target.cancel_despawn_timer()

	// Post-build GC tail window (4s so SSgarbage 1s filter + 2s fire processes queued build garbage)
	begin_measurement("[detail_tag]_post_build_gc")
	GLOB.rustdream_bench_counting = FALSE
	var/post_build_gc_prof_idx = null
	if(wp244_round_profile)
		rdprof_begin_sample()
		post_build_gc_prof_idx = ++wp244_prof_index
		wp244_prof_manifest += list(list("idx" = post_build_gc_prof_idx, "planet" = planet_key, "rep" = rep, "warmup" = is_warmup, "seed" = seed, "op" = "post_build_gc", "wt" = world.time))
	sleep(4 SECONDS)
	if(wp244_round_profile)
		rdprof_end_sample()
	end_measurement()
	request_memory_sample("[detail_tag]_post_build_gc", planet_key, rep)
	var/list/post_build_gc_ticks = tick_samples.Copy()
	var/list/gc_after_build_tail = wp244_gc_snapshot()
	var/list/post_build_gc_delta = wp244_gc_delta(gc_after_build, gc_after_build_tail)

	// Audit footprint (outside timed window)
	var/list/audit_layers = wp244_audit_all_layers(target.footprint)

	// World-tie census (outside timed window; emit per-tag when enabled plus legacy filename on rep 1)
	if(wp244_do_census)
		var/list/census = wp244_census_planet(target)
		rustg_file_write(json_encode(census), "[out_dir]/census_[detail_tag].json")
		if(!is_warmup && rep == 1)
			rustg_file_write(json_encode(census), "[out_dir]/census_[planet_key].json")

	// Teardown measurement
	var/pre_td_runtimes = GLOB.total_runtimes
	var/list/gc_before_td = wp244_gc_snapshot()
	var/list/light_before_td = wp244_lighting_snapshot()
	target.cancel_despawn_timer()
	request_memory_sample("[detail_tag]_pre_teardown", planet_key, rep)

	begin_measurement("[detail_tag]_teardown")
	wp244_reset_window()
	var/td_start_wt = world.time
	var/td_start_tick = GLOB.rustdream_bench_ticks
	wp244_active = TRUE
	var/td_prof_idx = null
	if(wp244_round_profile)
		rdprof_begin_sample()
		td_prof_idx = ++wp244_prof_index
		wp244_prof_manifest += list(list("idx" = td_prof_idx, "planet" = planet_key, "rep" = rep, "warmup" = is_warmup, "seed" = seed, "op" = "teardown", "wt" = world.time))
	if(wp244_world_profile)
		world.Profile(PROFILE_REFRESH)
		world.Profile(PROFILE_REFRESH, "sendmaps")

	var/unload_ok = target.unload_level()
	var/td_wall_ms = rustg_time_milliseconds("wp244_clock")
	var/td_sleep_ms = wp244_sleep_ms
	var/td_active_ms = max(0, td_wall_ms - td_sleep_ms)
	// Allow 2 ticks for final publication boundary
	sleep(2 * world.tick_lag)
	var/td_end_wt = world.time
	var/td_end_tick = GLOB.rustdream_bench_ticks

	if(wp244_world_profile)
		var/wp_td_procs = world.Profile(PROFILE_STOP, format = "json")
		var/wp_td_maps = world.Profile(PROFILE_STOP, "sendmaps", format = "json")
		var/tag = is_warmup ? "warmup_[planet_key]_[rep]" : "[planet_key]_[rep]"
		rustg_file_write("[wp_td_procs]", "[out_dir]/world_profile_[tag]_teardown.json")
		rustg_file_write("[wp_td_maps]", "[out_dir]/world_profile_[tag]_teardown_sendmaps.json")
	if(wp244_round_profile)
		rdprof_end_sample()

	wp244_active = FALSE
	var/total_td_window_ms = end_measurement()
	request_memory_sample("[detail_tag]_post_teardown", planet_key, rep)
	var/list/td_ticks = tick_samples.Copy()
	var/list/td_stages = stage_records.Copy()
	var/list/td_phases = wp244_phases.Copy()
	var/list/td_flag_counts = wp244_td_flag_counts.Copy()
	var/list/td_unload_info = wp250_unload_info.Copy()
	var/list/td_unload_certs = wp250_unload_certs.Copy()
	var/list/td_flags_by_z = wp250_td_flags_by_z.Copy()
	var/list/td_retired_by_z = wp250_td_retired_by_z.Copy()
	var/list/td_movables_by_z = wp250_td_movables_by_z.Copy()
	var/list/td_watchdog_events = wp250_watchdog_events.Copy()
	var/td_movables = wp244_td_movables
	var/td_retired = wp244_td_retired
	var/td_runtimes = GLOB.total_runtimes - pre_td_runtimes
	var/td_changeturfs = GLOB.rustdream_bench_changeturfs
	var/td_atoms = GLOB.rustdream_bench_atoms_created
	LAZYREMOVE(busy_seeds, target)

	var/list/gc_after_td = wp244_gc_snapshot()
	var/list/light_after_td = wp244_lighting_snapshot()
	var/list/td_gc_delta = wp244_gc_delta(gc_before_td, gc_after_td)
	var/list/td_light_delta = wp244_lighting_delta(light_before_td, light_after_td)

	// Post-teardown GC tail window (4s)
	begin_measurement("[detail_tag]_post_teardown_gc")
	GLOB.rustdream_bench_counting = FALSE
	var/post_td_gc_prof_idx = null
	if(wp244_round_profile)
		rdprof_begin_sample()
		post_td_gc_prof_idx = ++wp244_prof_index
		wp244_prof_manifest += list(list("idx" = post_td_gc_prof_idx, "planet" = planet_key, "rep" = rep, "warmup" = is_warmup, "seed" = seed, "op" = "post_teardown_gc", "wt" = world.time))
	sleep(4 SECONDS)
	if(wp244_round_profile)
		rdprof_end_sample()
	end_measurement()
	request_memory_sample("[detail_tag]_post_teardown_gc", planet_key, rep)
	var/list/post_td_gc_ticks = tick_samples.Copy()
	var/list/gc_after_td_tail = wp244_gc_snapshot()
	var/list/post_td_gc_delta = wp244_gc_delta(gc_after_td, gc_after_td_tail)

	// Round phase numbers for compact JSON
	for(var/pname in build_phases)
		var/list/p = build_phases[pname]
		p["wall_ms"] = round(p["wall_ms"], 0.01)
		p["active_ms"] = round(p["active_ms"], 0.01)
		p["sleep_ms"] = round(p["sleep_ms"], 0.01)
	for(var/pname in td_phases)
		var/list/p = td_phases[pname]
		p["wall_ms"] = round(p["wall_ms"], 0.01)
		p["active_ms"] = round(p["active_ms"], 0.01)
		p["sleep_ms"] = round(p["sleep_ms"], 0.01)

	var/list/detail = list(
		"planet" = planet_key,
		"rep" = rep,
		"warmup" = is_warmup,
		"seed" = seed,
		"build_phases" = build_phases,
		"build_mycelial_phases" = build_mycelial_phases,
		"build_ruins" = build_ruins,
		"build_init_stats" = build_init_stats,
		"build_late_stats" = build_late_stats,
		"build_gc_delta" = build_gc_delta,
		"post_build_gc_delta" = post_build_gc_delta,
		"build_ticks" = build_ticks,
		"post_build_gc_ticks" = post_build_gc_ticks,
		"teardown_phases" = td_phases,
		"teardown_flag_counts" = td_flag_counts,
		"teardown_gc_delta" = td_gc_delta,
		"post_teardown_gc_delta" = post_td_gc_delta,
		"teardown_ticks" = td_ticks,
		"post_teardown_gc_ticks" = post_td_gc_ticks,
	)
	rustg_file_write(json_encode(detail), "[out_dir]/detail_[detail_tag].json")

	var/list/record = list(
		"run_id" = run_id,
		"planet" = planet_key,
		"rep" = rep,
		"warmup" = is_warmup,
		"seed" = seed,
		"zone_band" = band,
		"z_minted" = (post_maxz > pre_maxz),
		"pre_maxx" = pre_maxx,
		"pre_maxy" = pre_maxy,
		"pre_maxz" = pre_maxz,
		"post_maxx" = post_maxx,
		"post_maxy" = post_maxy,
		"post_maxz" = post_maxz,
		"grow_info" = build_grow_info,
		"depth_routes" = build_depth_routes,
		"plan_route_reason" = plan_route_reason,
		"tidal_counts" = build_tidal_counts,
		"build_watchdog_events" = build_watchdog_events,
		"load_result" = load_result,
		"plan_built" = used_plan,
		"used_classic_recipe" = !!used_classic,
		"used_authored_recipe" = !!used_authored,
		"planned_ruins" = planned_ruins,
		"stamped_ruins" = stamped_ruins,
		"deferred_at_ready" = deferred_at_ready,
		"ruin_count_recorded" = length(build_ruins),
		"build_start_wt" = build_start_wt,
		"dock_wt" = dock_wt,
		"full_ready_wt" = full_ready_wt,
		"build_start_tick" = build_start_tick,
		"full_ready_tick" = full_ready_tick,
		"dock_wall_ms" = round(dock_wall_ms, 0.01),
		"dock_active_ms" = round(dock_active_ms, 0.01),
		"dock_sleep_ms" = round(dock_sleep_ms, 0.01),
		"dock_worker_wait_ms" = round(dock_worker_wait_ms, 0.01),
		"deferred_wall_ms" = round(deferred_wall_ms, 0.01),
		"settle_wall_ms" = round(settle_wall_ms, 0.01),
		"settle_info" = settle_info,
		"full_ready_wall_ms" = round(full_ready_wall_ms, 0.01),
		"total_load_window_ms" = round(total_load_window_ms, 0.01),
		"build_atoms_created" = build_atoms,
		"build_turfs_new" = build_turfs_new,
		"build_changeturfs" = build_changeturfs,
		"build_raw_swaps" = build_raw_swaps,
		"build_runtimes" = build_runtimes,
		"build_stages" = build_stages,
		"build_phases" = build_phases,
		"build_mycelial_phases" = build_mycelial_phases,
		"build_light_delta" = build_light_delta,
		"build_builder_summary" = build_builder_summary,
		"build_gc_summary" = list(
			"delta_totaldels" = build_gc_delta["delta_totaldels"],
			"delta_totalgcs" = build_gc_delta["delta_totalgcs"],
			"total_qdels" = build_gc_delta["total_qdels"],
			"total_destroy_ms" = build_gc_delta["total_destroy_ms"],
			"total_hard_deletes" = build_gc_delta["total_hard_deletes"],
			"total_hard_delete_ms" = build_gc_delta["total_hard_delete_ms"],
			"tail_delta_totaldels" = post_build_gc_delta["delta_totaldels"],
			"tail_delta_totalgcs" = post_build_gc_delta["delta_totalgcs"],
			"tail_total_qdels" = post_build_gc_delta["total_qdels"],
			"tail_total_destroy_ms" = post_build_gc_delta["total_destroy_ms"],
		),
		"stack_metrics" = stack_metrics,
		"build_tick_summary" = summarize_ticks(build_ticks),
		"audit_layers" = audit_layers,
		"unload_ok" = !!unload_ok,
		"td_start_wt" = td_start_wt,
		"td_end_wt" = td_end_wt,
		"td_start_tick" = td_start_tick,
		"td_end_tick" = td_end_tick,
		"td_wall_ms" = round(td_wall_ms, 0.01),
		"td_active_ms" = round(td_active_ms, 0.01),
		"td_sleep_ms" = round(td_sleep_ms, 0.01),
		"total_td_window_ms" = round(total_td_window_ms, 0.01),
		"td_movables" = td_movables,
		"td_retired" = td_retired,
		"td_flag_counts" = td_flag_counts,
		"td_unload_info" = td_unload_info,
		"td_unload_certs" = td_unload_certs,
		"td_flags_by_z" = td_flags_by_z,
		"td_retired_by_z" = td_retired_by_z,
		"td_movables_by_z" = td_movables_by_z,
		"td_watchdog_events" = td_watchdog_events,
		"td_changeturfs" = td_changeturfs,
		"td_atoms_created" = td_atoms,
		"td_runtimes" = td_runtimes,
		"td_stages" = td_stages,
		"td_phases" = td_phases,
		"td_light_delta" = td_light_delta,
		"td_gc_summary" = list(
			"delta_totaldels" = td_gc_delta["delta_totaldels"],
			"delta_totalgcs" = td_gc_delta["delta_totalgcs"],
			"total_qdels" = td_gc_delta["total_qdels"],
			"total_destroy_ms" = td_gc_delta["total_destroy_ms"],
			"total_hard_deletes" = td_gc_delta["total_hard_deletes"],
			"total_hard_delete_ms" = td_gc_delta["total_hard_delete_ms"],
			"tail_delta_totaldels" = post_td_gc_delta["delta_totaldels"],
			"tail_delta_totalgcs" = post_td_gc_delta["delta_totalgcs"],
			"tail_total_qdels" = post_td_gc_delta["total_qdels"],
			"tail_total_destroy_ms" = post_td_gc_delta["total_destroy_ms"],
		),
		"td_tick_summary" = summarize_ticks(td_ticks),
		"prof_indices" = list("build" = build_prof_idx, "post_build_gc" = post_build_gc_prof_idx, "teardown" = td_prof_idx, "post_teardown_gc" = post_td_gc_prof_idx),
	)
	rustg_file_append("[json_encode(record)]\n", "[out_dir]/builds.ndjson")
	log_world("wp244: [planet_key] rep=[rep] warmup=[is_warmup] seed=[seed] dock_wall=[round(dock_wall_ms,1)]ms dock_act=[round(dock_active_ms,1)]ms def_wall=[round(deferred_wall_ms,1)]ms full_wall=[round(full_ready_wall_ms,1)]ms td_wall=[round(td_wall_ms,1)]ms td_act=[round(td_active_ms,1)]ms ruins=[stamped_ruins]/[planned_ruins] rt=[build_runtimes]/[td_runtimes]")
	return record

/datum/controller/subsystem/rustdream_bench/proc/wp244_run_breakdown()
	SSticker.delay_end = TRUE
	SSticker.roundend_check_paused = TRUE
	var/init_world_time = world.time
	var/init_runtimes = GLOB.total_runtimes
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/ss_init_total = subsystem_init_total_ms(ss_init_ms)
	log_world("wp244: run_id=[run_id] ss_init=[ss_init_total]ms detail=[wp244_detail_timers] rprof=[wp244_round_profile] wprof=[wp244_world_profile] census=[wp244_do_census] legacy_budget=[response_legacy_budget] native_light=[SSlighting.rd_native] checked_unload=[CONFIG_GET(flag/rustdream_checked_unload)] recipe_planets=[CONFIG_GET(flag/rustdream_recipe_planets)]")

	sleep(5 SECONDS)
	var/settled_sec = wait_for_post_init_quiet(25)
	log_world("wp244: post-init quiet reached after [settled_sec + 5]s")
	request_memory_sample("post_init", "", 0)
	var/list/builder_warm_info = null
	if(rd_ruin_builder_enabled() && !wp264_cold_builder)
		builder_warm_info = wp264_wait_builder_warm(planets, zone_band)
		log_world("wp244: builder warm done: [json_encode(builder_warm_info)]")
		request_memory_sample("post_builder_warm", "", 0)

	rd_log_route_table()
	var/list/cert_table = wp244_collect_certification_table()

	meter_all_plans = TRUE
	mc_windows = list()
	wp244_prof_manifest = list()
	wp244_prof_index = 0

	// 10-second idle baseline before any planet builds
	begin_measurement("idle_baseline")
	GLOB.rustdream_bench_counting = FALSE
	var/idle_prof_idx = null
	if(wp244_round_profile)
		rdprof_begin_sample()
		idle_prof_idx = ++wp244_prof_index
		wp244_prof_manifest += list(list("idx" = idle_prof_idx, "planet" = "idle", "rep" = 0, "warmup" = FALSE, "seed" = 0, "op" = "idle_baseline", "wt" = world.time))
	sleep(10 SECONDS)
	if(wp244_round_profile)
		rdprof_end_sample()
	end_measurement()
	var/list/idle_ticks = tick_samples.Copy()
	var/list/idle_summary = summarize_ticks(idle_ticks)
	rustg_file_write(json_encode(idle_ticks), "[out_dir]/idle_ticks.json")

	fdel("[out_dir]/builds.ndjson")

	// Cold warmups: 1 per planet (mints 3-z stack on ice_deep_full, 1-z on lava, compiles all recipe handles)
	if(do_warmup)
		var/w_idx = 0
		for(var/planet_key in planets)
			w_idx++
			var/w_seed = wp244_same_seed ? (base_seed + w_idx * 100 + 1) : (base_seed + w_idx * 10)
			wp244_run_one(planet_key, 0, is_warmup = TRUE, seed = w_seed)

	// Measured builds: wait for pool refill between reps when warm-pool builder is enabled (outside timed window).
	var/list/builder_refill_info = list()
	var/p_idx = 0
	for(var/planet_key in planets)
		p_idx++
		for(var/rep in 1 to reps)
			if(rd_ruin_builder_enabled() && !wp264_cold_builder)
				var/list/rf = wp264_wait_builder_warm(list(planet_key), zone_band)
				builder_refill_info += list(list("planet" = planet_key, "rep" = rep, "info" = rf))
				log_world("wp244: builder refill before [planet_key] rep=[rep]: [json_encode(rf)]")
			var/seed = base_seed + p_idx * 100 + rep
			wp244_run_one(planet_key, rep, is_warmup = FALSE, seed = seed)

	var/list/summary = list(
		"run_id" = run_id,
		"mode" = mode,
		"wp244_detail_timers" = wp244_detail_timers,
		"wp244_round_profile" = wp244_round_profile,
		"wp244_world_profile" = wp244_world_profile,
		"wp244_do_census" = wp244_do_census,
		"response_legacy_budget" = response_legacy_budget,
		"native_lighting" = !!SSlighting.rd_native,
		"checked_unload" = !!CONFIG_GET(flag/rustdream_checked_unload),
		"recipe_planets" = !!CONFIG_GET(flag/rustdream_recipe_planets),
		"classic_recipes" = !!CONFIG_GET(flag/rustdream_classic_recipes),
		"native_ruins" = !!CONFIG_GET(flag/rustdream_native_ruins),
		"ruin_builder" = !!rd_ruin_builder_enabled(),
		"builder_warm_info" = builder_warm_info,
		"builder_refill_info" = builder_refill_info,
		"builder_stats_end" = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null,
		"builder_live_totals" = SSrd_ruin_builder ? list("hits" = SSrd_ruin_builder.live_hits, "misses" = SSrd_ruin_builder.live_misses, "refusals" = SSrd_ruin_builder.live_refusals, "aborts" = SSrd_ruin_builder.live_aborts, "total_install_ms" = round(SSrd_ruin_builder.live_total_install_ms, 0.01), "last_refusals" = SSrd_ruin_builder.last_refusals) : null,
		"world_fps" = world.fps,
		"world_tick_lag" = world.tick_lag,
		"log_directory" = GLOB.log_directory,
		"init_world_time" = init_world_time,
		"init_runtimes" = init_runtimes,
		"total_runtimes_end" = GLOB.total_runtimes,
		"subsystem_init_total_ms" = ss_init_total,
		"subsystem_init_ms" = ss_init_ms,
		"idle_tick_summary" = idle_summary,
		"idle_prof_idx" = idle_prof_idx,
		"mc_windows" = mc_windows,
		"prof_manifest" = wp244_prof_manifest,
		"certification_table" = cert_table,
	)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp244: COMPLETE, requesting shutdown")
	sleep(2)
	shutdown()

/// Mode "wp244_probe": runs rd_probe_class_at() on a supplied list of turf & object types
/// to collect live write-barrier reports for Section 4(a) certifiability analysis.
/datum/controller/subsystem/rustdream_bench/proc/wp244_run_probe()
	SSticker.delay_end = TRUE
	SSticker.roundend_check_paused = TRUE
	var/list/ss_init_ms = collect_subsystem_init_times()
	sleep(3 SECONDS)
	var/output = "[out_dir]/probe_results.jsonl"
	fdel(output)
	var/count = 0
	for(var/spec in wp244_probe_classes)
		var/list/options = islist(spec) ? spec : list("type" = spec)
		var/mapload = !!options["mapload"]
		var/path = text2path(options["type"])
		var/area_type = options["area"] ? text2path(options["area"]) : (mapload ? /area/ruin : /area/overmap_encounter/planetoid/beach)
		var/samples = isnull(options["samples"]) ? 4 : options["samples"]
		log_world("wp244_probe: [count + 1] [options["type"]] mapload=[mapload] area=[area_type]")
		var/list/result = rd_probe_class_at(path, samples, area_type, mapload)
		if(!islist(result))
			result = list("type" = options["type"], "verdict" = "eager", "completed" = 0, "reasons" = list("probe aborted"))
		result["type"] = options["type"]
		var/list/display_row = list()
		var/list/live_row = result["row"]
		for(var/field in live_row)
			display_row[field] = rd_probe_value(live_row[field])
		result["row"] = display_row
		rustg_file_append("[json_encode(result)]\n", output)
		count++
		CHECK_TICK
	var/list/summary = list(
		"run_id" = run_id,
		"mode" = mode,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init_ms),
		"probed_classes" = count,
		"total_runtimes_end" = GLOB.total_runtimes,
	)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp244_probe: COMPLETE ([count] classes)")
	sleep(2)
	shutdown()
#endif
