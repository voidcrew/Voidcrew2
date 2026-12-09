#ifdef RUSTDREAM_BENCH
/**
 * WP-257: Native liquid simulation benchmark, scripted picture check, and real-client pad.
 *
 * Activated under mode "connected_round" when job JSON sets "liquids_scenario" to one of:
 *   - "pad": 2-level stacked test pad (upper basin + 2x2 openspace waterfall + lower cave + sea)
 *     supporting both scripted wire pictures (load_picture = true) and real DreamSeeker
 *     captures (external_client = true via the `rdliquid` verb).
 *   - "beach_scale": 123x123x3 stacked planet with tides, waterfalls, sea caves, and 20 players
 *     (paired via "liquids_enabled": true / false).
 *   - "sea_510": 510x510 level with 91,800 sea tiles, cycling tides, and 20 players
 *     (requires "boot_world_size": 510; paired via "liquids_enabled": true / false).
 */

/datum/controller/master/OnConfigLoad()
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job) && job["mode"] == "connected_round" && job["liquids_scenario"])
			CONFIG_SET(flag/enable_stacked_planets, TRUE)
			CONFIG_SET(string/tts_http_url, "")
	return ..()

/datum/controller/subsystem/rustdream_bench
	var/liquids_scenario = null
	var/liquids_enabled = TRUE
	var/liquids_tick_sampling = FALSE
	var/list/liquids_tick_rows = null
	var/liquids_ext_ended = FALSE
	var/liquids_ext_error = null
	var/liquids_ext_busy = null
	var/obj/structure/overmap/ship/liquids_ship = null
	var/obj/structure/overmap/planet/liquids_site = null
	var/liquids_z_top = 0
	var/liquids_z_bot = 0
	var/liquids_cx = 0
	var/liquids_cy = 0
	var/obj/item/liquids_watch_item = null

/client/verb/rd_liquid_step(step as text)
	set name = "rdliquid"
	set hidden = TRUE
	if(!rd_load_slot || !SSrustdream_bench?.liquids_scenario)
		return
	SSrustdream_bench.liquids_ext_step(src, step)

/datum/controller/subsystem/rustdream_bench/proc/liquids_register_water()
	rd_liquid_register_kind("water", list(
		"bands" = list(1, 250, 600, 1000),
		"flow_rate" = 1000,
		"fall_rate" = 1000,
		"spread_min" = 1,
		"full_amount" = 1000,
	))
	rd_liquid_set_look("water", RD_LIQUID_BAND_PUDDLE, list(
		"icon" = 'icons/turf/floors.dmi',
		"icon_state" = "riverwater_motion",
		"layer" = ABOVE_NORMAL_TURF_LAYER,
		"plane" = GAME_PLANE,
		"alpha" = 115,
		"color" = "#99dcff",
	))
	rd_liquid_set_look("water", RD_LIQUID_BAND_WADING, list(
		"icon" = 'icons/turf/floors.dmi',
		"icon_state" = "riverwater_motion",
		"layer" = ABOVE_NORMAL_TURF_LAYER,
		"plane" = GAME_PLANE,
		"alpha" = 170,
		"color" = "#4da8f0",
	))
	rd_liquid_set_look("water", RD_LIQUID_BAND_DEEP, list(
		"icon" = 'icons/turf/floors.dmi',
		"icon_state" = "riverwater_motion",
		"layer" = ABOVE_NORMAL_TURF_LAYER,
		"plane" = GAME_PLANE,
		"alpha" = 220,
		"color" = "#1f6fd4",
	))
	rd_liquid_set_look("water", RD_LIQUID_BAND_FULL, list(
		"icon" = 'icons/turf/floors.dmi',
		"icon_state" = "riverwater_motion",
		"layer" = ABOVE_NORMAL_TURF_LAYER,
		"plane" = GAME_PLANE,
		"alpha" = 250,
		"color" = "#0d47a1",
	))
	rd_liquid_watch_classes(list(/mob/living, /obj/item))

/datum/controller/subsystem/rustdream_bench/proc/liquids_on_tick(wall_ms)
	if(!liquids_tick_sampling)
		return
	var/drain_ms = 0
	var/events_n = 0
	var/step_worker_ms = 0
	var/step_game_ms = 0
	var/wet = 0
	var/active = 0
	var/mem = 0
	var/vis = 0
	if(liquids_enabled)
		rustg_time_reset("liq_drain")
		var/list/evs = rd_liquid_drain_events(256)
		drain_ms = rustg_time_milliseconds("liq_drain")
		events_n = length(evs)
		var/list/st = rd_liquid_stats()
		if(islist(st))
			step_worker_ms = st["last_step_worker_ms"]
			step_game_ms = st["last_step_game_ms"]
			wet = st["wet_tiles"]
			active = st["active_tiles"]
			mem = st["memory_bytes"]
			vis = st["visual_updates_last_tick"]
	liquids_tick_rows += list(list(
		"wt" = world.time,
		"wall_ms" = round(wall_ms, 0.01),
		"step_worker_ms" = round(step_worker_ms, 0.001),
		"step_game_ms" = round(step_game_ms, 0.001),
		"drain_ms" = round(drain_ms, 0.001),
		"total_game_ms" = round(step_game_ms + drain_ms, 0.001),
		"events" = events_n,
		"wet_tiles" = wet,
		"active_tiles" = active,
		"memory_bytes" = mem,
		"visual_updates" = vis,
	))

/datum/controller/subsystem/rustdream_bench/proc/liquids_summarize_metric(list/rows, key)
	var/list/vals = list()
	var/sum = 0
	var/hi = 0
	for(var/list/row as anything in rows)
		var/v = row[key]
		if(isnull(v))
			continue
		vals += v
		sum += v
		if(v > hi)
			hi = v
	var/n = length(vals)
	if(!n)
		return list("count" = 0, "mean" = 0, "p50" = 0, "p95" = 0, "p99" = 0, "max" = 0)
	sortTim(vals, GLOBAL_PROC_REF(cmp_numeric_asc))
	var/p50 = vals[clamp(round(n * 0.50 + 0.5), 1, n)]
	var/p95 = vals[clamp(round(n * 0.95 + 0.5), 1, n)]
	var/p99 = vals[clamp(round(n * 0.99 + 0.5), 1, n)]
	return list(
		"count" = n,
		"mean" = round(sum / n, 0.001),
		"p50" = round(p50, 0.001),
		"p95" = round(p95, 0.001),
		"p99" = round(p99, 0.001),
		"max" = round(hi, 0.001),
	)

/datum/controller/subsystem/rustdream_bench/proc/liquids_finish(list/report)
	liquids_tick_sampling = FALSE
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("finished", "[out_dir]/load_finished.txt")
	rustg_time_reset("load_drain")
	while(load_players && !external_client && rustg_time_milliseconds("load_drain") < 5000 && !rustg_file_exists("[out_dir]/load_drained.txt"))
		sleep(world.tick_lag)
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/liquids_seat_players(list/ships, expected, list/report)
	rustg_file_write("ready", "[out_dir]/load_ready.txt")
	busy_mark("load_ready")
	rustg_time_reset("load_join")
	var/list/seated = list()
	while(length(seated) < expected)
		for(var/client/player as anything in GLOB.clients.Copy())
			if(!player.rd_load_slot || !player.fully_created || !isnewplayer(player.mob) || player.rd_load_seated)
				continue
			var/slot = player.rd_load_slot
			var/list/receipt = list()
			queue_connected_seat(player, ships, receipt)
			while(!receipt["done"] && rustg_time_milliseconds("load_join") < load_join_timeout * 1000)
				sleep(world.tick_lag)
			if(receipt["result"] != TRUE || !player?.rd_load_seated)
				report["error"] = "Slot [slot] latejoin failed: [receipt["result"]]"
				return null
			seated["[slot]"] = load_seats["[slot]"]
		if(rustg_time_milliseconds("load_join") >= load_join_timeout * 1000)
			report["error"] = "Timed out waiting for scripted clients ([length(seated)]/[expected] seated)"
			return null
		if(length(seated) < expected)
			sleep(world.tick_lag)
	return seated

/datum/controller/subsystem/rustdream_bench/proc/liquids_build_pad(z_top, z_bot, cx, cy)
	// Clear & carve upper basin (cx-5..cx+5, cy-5..cy+5) and lower cave (cx-5..cx+9, cy-5..cy+5).
	for(var/dy in -6 to 6)
		for(var/dx in -6 to 10)
			var/turf/top_t = locate(cx + dx, cy + dy, z_top)
			if(top_t)
				for(var/atom/movable/m in top_t)
					if(!ismob(m))
						qdel(m)
				var/is_top_wall = (dx == -5 || dx == 5 || dy == -5 || dy == 5) && dx >= -5 && dx <= 5 && dy >= -5 && dy <= 5
				var/is_hole = (dx >= 1 && dx <= 2 && dy >= 0 && dy <= 1)
				if(is_top_wall)
					top_t.ChangeTurf(/turf/closed/wall)
				else if(is_hole)
					top_t.ChangeTurf(/turf/open/openspace)
				else
					top_t.ChangeTurf(/turf/open/floor/plating)
			var/turf/bot_t = locate(cx + dx, cy + dy, z_bot)
			if(bot_t)
				for(var/atom/movable/m in bot_t)
					if(!ismob(m))
						qdel(m)
				var/is_bot_wall = (dx == -5 || dx == 9 || dy == -5 || dy == 5) && dx >= -5 && dx <= 9 && dy >= -5 && dy <= 5
				if(is_bot_wall)
					bot_t.ChangeTurf(/turf/closed/wall)
				else
					bot_t.ChangeTurf(/turf/open/floor/plating)

	// Place bright lights so DreamSeeker and lighting show both upper basin and lower cave clearly.
	for(var/list/pt in list(list(-3, -3), list(3, 3), list(-3, 3), list(3, -3)))
		var/obj/effect/light_emitter/lt = new(locate(cx + pt[1], cy + pt[2], z_top))
		lt.set_light(8, 2.5, "#ffffff")
	for(var/list/pt in list(list(-3, -3), list(2, 0), list(7, 0), list(2, -3), list(7, 3)))
		var/obj/effect/light_emitter/lb = new(locate(cx + pt[1], cy + pt[2], z_bot))
		lb.set_light(8, 2.5, "#ffffff")

	// Register liquid kinds, looks, stack linkage, and lower cave sea chamber.
	liquids_register_water()
	rd_liquid_set_stack(z_top, z_bot, 0, GET_Z_PLANE_OFFSET(z_top))
	rd_liquid_set_stack(z_bot, 0, z_top, GET_Z_PLANE_OFFSET(z_bot))

	// Lower cave gentle slope from west (elev 200) toward eastern sea chamber (elev 0).
	rd_liquid_set_region(z_bot, cx - 4, cy - 4, 3, 9, 0, 200)
	rd_liquid_set_region(z_bot, cx - 1, cy - 4, 3, 9, 0, 100)
	rd_liquid_set_region(z_bot, cx + 2, cy - 4, 3, 9, 0, 0)
	// Eastern sea chamber on z_bot (cx+5..cx+8, cy-4..cy+4).
	rd_liquid_set_region(z_bot, cx + 5, cy - 4, 4, 9, RD_LIQUID_TILE_SEA, 0)

	// Place a watched item in the cave under the waterfall to verify watched-class band events.
	liquids_watch_item = new /obj/item/crowbar(locate(cx + 1, cy - 1, z_bot))

/datum/controller/subsystem/rustdream_bench/proc/liquids_picture(client/player, marker)
	player << output("RD_PICTURE [marker]", "rdpicture")
	sleep(2 * world.tick_lag)

/datum/controller/subsystem/rustdream_bench/proc/liquids_ext_mark(client/player, label)
	busy_mark("liquid_[label]")
	if(player)
		player << output("RD_MARK liquid_[label] [world.time]", "rdmark")

/datum/controller/subsystem/rustdream_bench/proc/liquids_ext_step(client/player, step)
	set waitfor = FALSE
	if(liquids_ext_ended || liquids_ext_busy)
		return
	liquids_ext_busy = step
	var/mob/living/carbon/human/body = load_seats?["1"]
	switch(step)
		if("join")
			var/list/receipt = list()
			queue_connected_seat(player, list(liquids_ship), receipt)
			while(!receipt["done"])
				sleep(world.tick_lag)
			body = load_seats?["1"]
			if(istype(body))
				body.add_traits(list(TRAIT_NOFIRE), "connected_round")
		if("close_popups")
			winset(player, "changelog", "is-visible=false")
			winset(player, "rpane.hostb", "is-visible=false")
		if("top_dry")
			if(istype(body))
				body.forceMove(locate(liquids_cx - 2, liquids_cy - 3, liquids_z_top))
				sleep(4 * world.tick_lag)
		if("bot_dry")
			if(istype(body))
				body.zMove(target = locate(liquids_cx - 1, liquids_cy - 2, liquids_z_bot), z_move_flags = ZMOVE_ALLOW_BUCKLED)
				sleep(4 * world.tick_lag)
		if("pour")
			if(istype(body))
				body.zMove(target = locate(liquids_cx - 2, liquids_cy - 3, liquids_z_top), z_move_flags = ZMOVE_ALLOW_BUCKLED)
			var/turf/pour_t = locate(liquids_cx - 2, liquids_cy + 2, liquids_z_top)
			rd_liquid_add(pour_t, "water", 18000)
			rd_liquid_set_source(pour_t, "water", 900, 1200)
			sleep(3 SECONDS)
			rd_liquid_set_source(pour_t, null, 0)
			sleep(1 SECONDS)
		if("bot_wet")
			if(istype(body))
				body.zMove(target = locate(liquids_cx + 2, liquids_cy - 2, liquids_z_bot), z_move_flags = ZMOVE_ALLOW_BUCKLED)
				sleep(4 * world.tick_lag)
		if("high_tide")
			rd_liquid_set_sea(liquids_z_bot, "water", 1050)
			sleep(3 SECONDS)
		if("low_tide")
			rd_liquid_set_sea(liquids_z_bot, "water", 0)
			sleep(5 SECONDS)
		if("end")
			liquids_ext_ended = TRUE
	liquids_ext_busy = null
	liquids_ext_mark(player, step)

/datum/controller/subsystem/rustdream_bench/proc/run_liquids_pad(list/report, obj/structure/overmap/ship/phalanx)
	liquids_ship = phalanx
	var/obj/structure/overmap/planet/site = busy_contact("ice_deep", base_seed)
	if(!site || site.loaded)
		report["error"] = "Could not spawn fresh stacked ice_deep planet for pad"
		liquids_finish(report)
		return
	site.preserve_level = TRUE
	rand_seed(base_seed)
	var/load_err = site.load_level()
	if(load_err || !site.loaded || !site.footprint)
		report["error"] = "Failed to load ice_deep for pad: [load_err]"
		liquids_finish(report)
		return
	site.cancel_despawn_timer()
	liquids_site = site

	var/list/datum/map_footprint/layers = site.footprint.get_stack_footprints()
	if(length(layers) < 2)
		report["error"] = "Expected at least 2 stacked layers for pad"
		liquids_finish(report)
		return
	var/datum/map_footprint/top_layer = layers[1]
	var/datum/map_footprint/bot_layer = layers[2]
	liquids_z_top = top_layer.z_value
	liquids_z_bot = bot_layer.z_value
	liquids_cx = round((top_layer.low_x + top_layer.high_x) / 2)
	liquids_cy = round((top_layer.low_y + top_layer.high_y) / 2)

	liquids_build_pad(liquids_z_top, liquids_z_bot, liquids_cx, liquids_cy)
	report["pad"] = list(
		"z_top" = liquids_z_top,
		"z_bot" = liquids_z_bot,
		"top_offset" = GET_Z_PLANE_OFFSET(liquids_z_top),
		"bot_offset" = GET_Z_PLANE_OFFSET(liquids_z_bot),
		"cx" = liquids_cx,
		"cy" = liquids_cy,
	)

	if(external_client)
		rustg_file_write("ready", "[out_dir]/load_ready.txt")
		busy_mark("load_ready")
		rustg_time_reset("load_window")
		var/client/seen = null
		var/limit_ms = load_seconds * 1000
		while(!liquids_ext_ended)
			sleep(world.tick_lag)
			var/client/player = null
			for(var/client/c as anything in GLOB.clients)
				if(c?.rd_load_slot == 1)
					player = c
					break
			if(player && player != seen && player.fully_created)
				seen = player
				liquids_ext_mark(player, "lobby")
			if(rustg_time_milliseconds("load_window") > limit_ms)
				report["error"] = "External liquid pad timed out after [load_seconds]s"
				break
		report["stats"] = rd_liquid_stats()
		report["complete"] = !report["error"]
		report["runtimes"] = GLOB.total_runtimes - report["boot_runtimes"]
		liquids_finish(report)
		return

	var/list/seated = liquids_seat_players(list(phalanx), 1, report)
	if(!seated)
		liquids_finish(report)
		return
	var/mob/living/carbon/human/body = seated["1"]
	var/client/player = body?.client
	if(!istype(body) || !player)
		report["error"] = "Missing seated human/client for pad"
		liquids_finish(report)
		return
	body.add_traits(list(TRAIT_NOFIRE), "connected_round")

	var/list/stages = list()
	report["stages"] = stages

	// Stage 1: upper level dry
	body.forceMove(locate(liquids_cx - 2, liquids_cy - 3, liquids_z_top))
	sleep(4 * world.tick_lag)
	liquids_picture(player, "pad_top_dry")
	var/turf/sample_top = locate(liquids_cx - 1, liquids_cy, liquids_z_top)
	var/turf/sample_hole = locate(liquids_cx + 1, liquids_cy, liquids_z_top)
	var/turf/sample_bot = locate(liquids_cx + 1, liquids_cy, liquids_z_bot)
	var/turf/sample_sea = locate(liquids_cx + 6, liquids_cy, liquids_z_bot)
	var/top_dm_overlays_before = length(sample_top.overlays)
	var/bot_dm_overlays_before = length(sample_bot.overlays)
	stages["top_dry"] = list(
		"top_band" = rd_liquid_get_band(sample_top),
		"bot_band" = rd_liquid_get_band(sample_bot),
		"hole_has_below_vis" = (sample_bot in sample_hole.vis_contents),
	)

	// Stage 2: lower level dry
	body.zMove(target = locate(liquids_cx + 2, liquids_cy - 2, liquids_z_bot), z_move_flags = ZMOVE_ALLOW_BUCKLED)
	sleep(4 * world.tick_lag)
	liquids_picture(player, "pad_bot_dry")

	// Stage 3: return to z_top, pour water so it spreads on z_top AND falls through hole onto z_bot
	body.zMove(target = locate(liquids_cx - 2, liquids_cy - 3, liquids_z_top), z_move_flags = ZMOVE_ALLOW_BUCKLED)
	sleep(2 * world.tick_lag)
	var/turf/pour_t = locate(liquids_cx - 2, liquids_cy + 2, liquids_z_top)
	rd_liquid_add(pour_t, "water", 18000)
	rd_liquid_set_source(pour_t, "water", 900, 1200)
	sleep(3 SECONDS)
	rd_liquid_set_source(pour_t, null, 0)
	sleep(1 SECONDS)
	liquids_picture(player, "pad_top_poured")
	var/list/poured_events = rd_liquid_drain_events(256)
	var/item_tile_hit = FALSE
	var/turf/watch_t = get_turf(liquids_watch_item)
	for(var/list/ev as anything in poured_events)
		if(ev[1] == RD_LIQUID_EVENT_BAND && ev[2] == watch_t)
			item_tile_hit = TRUE
	stages["top_poured"] = list(
		"top_info" = rd_liquid_get(sample_top),
		"bot_info" = rd_liquid_get(sample_bot),
		"top_dm_overlays_unchanged" = (length(sample_top.overlays) == top_dm_overlays_before),
		"bot_dm_overlays_unchanged" = (length(sample_bot.overlays) == bot_dm_overlays_before),
		"events_count" = length(poured_events),
		"watched_item_event" = item_tile_hit,
		"stats" = rd_liquid_stats(),
	)

	// Stage 4: drop to z_bot to view wet cave floor directly
	body.zMove(target = locate(liquids_cx + 2, liquids_cy - 2, liquids_z_bot), z_move_flags = ZMOVE_ALLOW_BUCKLED)
	sleep(4 * world.tick_lag)
	liquids_picture(player, "pad_bot_cave_wet")

	// Stage 5: high tide fills eastern sea chamber and floods westward into the cave
	rd_liquid_set_sea(liquids_z_bot, "water", 1050)
	sleep(3 SECONDS)
	liquids_picture(player, "pad_bot_high_tide")
	var/turf/cave_east = locate(liquids_cx + 4, liquids_cy, liquids_z_bot)
	stages["high_tide"] = list(
		"sea_info" = rd_liquid_get(sample_sea),
		"cave_east_info" = rd_liquid_get(cave_east),
		"stats" = rd_liquid_stats(),
	)

	// Stage 6: low tide drains cave back into sea
	rd_liquid_set_sea(liquids_z_bot, "water", 0)
	sleep(5 SECONDS)
	liquids_picture(player, "pad_bot_low_tide")
	stages["low_tide"] = list(
		"sea_info" = rd_liquid_get(sample_sea),
		"cave_east_info" = rd_liquid_get(cave_east),
		"stats" = rd_liquid_stats(),
	)

	// Stage 7: off-thread run-to-settle test on a sealed 5x5 basin on z_top
	var/sx = liquids_cx - 15
	var/sy = liquids_cy - 15
	for(var/dx in 0 to 6)
		rd_liquid_set_tile(locate(sx + dx, sy, liquids_z_top), RD_LIQUID_TILE_SOLID, 0)
		rd_liquid_set_tile(locate(sx + dx, sy + 6, liquids_z_top), RD_LIQUID_TILE_SOLID, 0)
	for(var/dy in 0 to 6)
		rd_liquid_set_tile(locate(sx, sy + dy, liquids_z_top), RD_LIQUID_TILE_SOLID, 0)
		rd_liquid_set_tile(locate(sx + 6, sy + dy, liquids_z_top), RD_LIQUID_TILE_SOLID, 0)
	for(var/dy in 1 to 5)
		for(var/dx in 1 to 5)
			rd_liquid_set_tile(locate(sx + dx, sy + dy, liquids_z_top), 0, 0)
	var/job = rd_liquid_settle_begin(liquids_z_top, 600, list(
		"rect" = list(sx, sy, 7, 7),
		"pours" = list(list(sx + 3, sy + 3, liquids_z_top, "water", 25000)),
	))
	var/wait_st = rd_job_wait(job)
	var/list/settle_res = (wait_st == RD_JOB_DONE) ? rd_liquid_settle_commit(job) : null
	RD_CALL("rd_job_free")(job)
	var/settled_sum = 0
	for(var/dy in 1 to 5)
		for(var/dx in 1 to 5)
			var/list/ci = rd_liquid_get(locate(sx + dx, sy + dy, liquids_z_top))
			if(islist(ci) && length(ci) >= 2)
				settled_sum += ci[2]
	stages["settle"] = list(
		"job_status" = wait_st,
		"commit" = settle_res,
		"conserved_volume" = settled_sum,
		"expected_volume" = 25000,
	)

	// Stage 8: move player back to ship, unload planet, verify automatic liquid cleanup
	var/turf/ship_t = locate(phalanx.shuttle.x, phalanx.shuttle.y, phalanx.shuttle.z)
	body.forceMove(ship_t)
	sleep(2 * world.tick_lag)
	site.preserve_level = FALSE
	site.unload_level()
	sleep(4 * world.tick_lag)
	stages["after_unload"] = list(
		"old_top_get" = rd_liquid_get(sample_top),
		"old_bot_get" = rd_liquid_get(sample_bot),
		"old_sea_get" = rd_liquid_get(sample_sea),
		"stats" = rd_liquid_stats(),
	)

	report["complete"] = TRUE
	report["runtimes"] = GLOB.total_runtimes - report["boot_runtimes"]
	liquids_finish(report)

/datum/controller/subsystem/rustdream_bench/proc/run_liquids_beach_scale(list/report, obj/structure/overmap/ship/phalanx)
	var/obj/structure/overmap/planet/site = busy_contact("ice_deep", base_seed)
	if(!site || site.loaded)
		report["error"] = "Could not spawn ice_deep for beach_scale"
		liquids_finish(report)
		return
	site.preserve_level = TRUE
	rand_seed(base_seed)
	var/load_err = site.load_level()
	if(load_err || !site.loaded || !site.footprint)
		report["error"] = "Failed to load ice_deep for beach_scale: [load_err]"
		liquids_finish(report)
		return
	site.cancel_despawn_timer()

	var/list/datum/map_footprint/layers = site.footprint.get_stack_footprints()
	if(length(layers) < 3)
		report["error"] = "Expected 3 stacked layers for beach_scale"
		liquids_finish(report)
		return
	var/datum/map_footprint/f1 = layers[1]
	var/datum/map_footprint/f2 = layers[2]
	var/datum/map_footprint/f3 = layers[3]
	var/z1 = f1.z_value
	var/z2 = f2.z_value
	var/z3 = f3.z_value
	var/low_x = f1.low_x
	var/low_y = f1.low_y
	var/w = f1.high_x - f1.low_x + 1
	var/h = f1.high_y - f1.low_y + 1
	var/sea_w = min(40, round(w / 3))
	var/sea_x = f1.high_x - sea_w + 1

	// Carve 4 waterfall drops from z1 -> z2 -> z3 in both arms so geometry is identical.
	var/list/drop_xs = list(low_x + 25, low_x + 40, low_x + 55, low_x + 70)
	var/list/drop_ys = list(low_y + 25, low_y + 50, low_y + 75, low_y + 95)
	for(var/i in 1 to 4)
		var/dx = clamp(drop_xs[i], low_x + 4, sea_x - 8)
		var/dy = clamp(drop_ys[i], low_y + 4, f1.high_y - 4)
		for(var/ox in -1 to 1)
			var/turf/t1 = locate(dx + ox, dy, z1)
			t1?.ChangeTurf(/turf/open/openspace)
			var/turf/t2 = locate(dx + ox, dy, z2)
			t2?.ChangeTurf(/turf/open/floor/plating)
			var/turf/t2h = locate(dx + ox, dy + 2, z2)
			t2h?.ChangeTurf(/turf/open/openspace)
			var/turf/t3 = locate(dx + ox, dy + 2, z3)
			t3?.ChangeTurf(/turf/open/floor/plating)

	// Open eastern coastal strip on z1 and z2 for tides (identical in both arms).
	for(var/y in low_y to f1.high_y)
		for(var/x in (sea_x - 6) to (sea_x + 2))
			var/turf/t1 = locate(x, y, z1)
			if(t1 && !isopenturf(t1))
				t1.ChangeTurf(/turf/open/floor/plating)
			var/turf/t2 = locate(x, y, z2)
			if(t2 && !isopenturf(t2))
				t2.ChangeTurf(/turf/open/floor/plating)

	var/sea_tiles = 0
	if(liquids_enabled)
		liquids_register_water()
		rd_liquid_set_stack(z1, z2, 0, GET_Z_PLANE_OFFSET(z1))
		rd_liquid_set_stack(z2, z3, z1, GET_Z_PLANE_OFFSET(z2))
		rd_liquid_set_stack(z3, 0, z2, GET_Z_PLANE_OFFSET(z3))

		// Seal the 1-tile outer perimeter of the 123x123 footprint on all 3 z-levels so the
		// ocean and waterfalls stay inside the planet slot instead of pouring into surrounding space.
		for(var/zl in list(z1, z2, z3))
			if(low_x > 1)
				rd_liquid_set_region(zl, low_x - 1, max(1, low_y - 1), 1, min(world.maxy, h + 2), RD_LIQUID_TILE_SOLID, 0)
			if(f1.high_x < world.maxx)
				rd_liquid_set_region(zl, f1.high_x + 1, max(1, low_y - 1), 1, min(world.maxy, h + 2), RD_LIQUID_TILE_SOLID, 0)
			if(low_y > 1)
				rd_liquid_set_region(zl, low_x, low_y - 1, w, 1, RD_LIQUID_TILE_SOLID, 0)
			if(f1.high_y < world.maxy)
				rd_liquid_set_region(zl, low_x, f1.high_y + 1, w, 1, RD_LIQUID_TILE_SOLID, 0)

		// Inland plateau (elev 1200, above high tide 1100) + sloping beach bands + ocean on z1 and z2.
		var/inland_w = max(1, sea_x - 6 - low_x)
		for(var/zl in list(z1, z2))
			rd_liquid_set_region(zl, low_x, low_y, inland_w, h, 0, 1200)
			rd_liquid_set_region(zl, sea_x - 6, low_y, 2, h, 0, 800)
			rd_liquid_set_region(zl, sea_x - 4, low_y, 2, h, 0, 450)
			rd_liquid_set_region(zl, sea_x - 2, low_y, 2, h, 0, 150)
			rd_liquid_set_region(zl, sea_x, low_y, sea_w, h, RD_LIQUID_TILE_SEA, 0)
			sea_tiles += sea_w * h

		// Carve 4 waterfall gorges on z1 -> sea-cave channels on z2 draining out to sea, plus bounded catch basins on z3.
		rd_liquid_set_region(z3, low_x, low_y, w, h, 0, 1200)
		for(var/i in 1 to 4)
			var/dx = clamp(drop_xs[i], low_x + 4, sea_x - 8)
			var/dy = clamp(drop_ys[i], low_y + 4, f1.high_y - 4)
			// z1 gorge channel from spring to openspace drop
			rd_liquid_set_region(z1, dx - 3, dy - 1, 6, 3, 0, 400)
			// z2 sea cave channel from under waterfall east to sea
			rd_liquid_set_region(z2, dx - 2, dy - 1, max(4, sea_x - (dx - 2)), 4, 0, 250)
			// z3 underground catch pool directly under z2 drop
			rd_liquid_set_region(z3, dx - 3, dy, 7, 5, 0, 0)
			var/turf/src_t = locate(dx - 2, dy, z1)
			if(src_t)
				if(!isopenturf(src_t))
					src_t.ChangeTurf(/turf/open/floor/plating)
				rd_liquid_set_source(src_t, "water", 650, 1100)
		rd_liquid_set_sea(z1, "water", 400)
		rd_liquid_set_sea(z2, "water", 400)

	var/list/seated = liquids_seat_players(list(phalanx), load_players, report)
	if(!seated)
		liquids_finish(report)
		return
	// Place half the players along the z1 beach/waterfalls and half in z2 sea caves.
	var/idx = 0
	for(var/slot_key in seated)
		var/mob/living/carbon/human/h_mob = seated[slot_key]
		if(!istype(h_mob))
			continue
		h_mob.add_traits(list(TRAIT_NOFIRE), "connected_round")
		var/target_z = (idx % 2 == 0) ? z1 : z2
		var/ty = low_y + 8 + ((idx * 5) % max(1, h - 16))
		var/tx = sea_x - 3
		h_mob.forceMove(locate(tx, ty, target_z))
		idx++

	sleep(2 SECONDS)
	request_memory_sample("liquids_pre_window", "beach_scale", 0)
	liquids_tick_rows = list()
	liquids_tick_sampling = TRUE
	begin_measurement("beach_scale")
	var/start_rt = GLOB.total_runtimes
	var/steps = max(1, round(load_seconds))
	for(var/sec in 1 to steps)
		if(liquids_enabled)
			// Smooth triangle wave tide between 100 and 1100 every 16 seconds.
			var/phase = (sec % 16)
			var/tide_h = (phase <= 8) ? (100 + phase * 125) : (100 + (16 - phase) * 125)
			rd_liquid_set_sea(z1, "water", tide_h)
			rd_liquid_set_sea(z2, "water", tide_h)
		sleep(1 SECONDS)
	liquids_tick_sampling = FALSE
	end_measurement()
	request_memory_sample("liquids_post_window", "beach_scale", 0)

	report["sea_tiles"] = sea_tiles
	report["levels"] = list(z1, z2, z3)
	report["dimensions"] = list(w, h, 3)
	report["window_runtimes"] = GLOB.total_runtimes - start_rt
	report["tick_summary"] = summarize_ticks(tick_samples)
	report["liquid_metrics"] = list(
		"step_worker_ms" = liquids_summarize_metric(liquids_tick_rows, "step_worker_ms"),
		"step_game_ms" = liquids_summarize_metric(liquids_tick_rows, "step_game_ms"),
		"drain_ms" = liquids_summarize_metric(liquids_tick_rows, "drain_ms"),
		"total_game_ms" = liquids_summarize_metric(liquids_tick_rows, "total_game_ms"),
		"events" = liquids_summarize_metric(liquids_tick_rows, "events"),
		"wet_tiles" = liquids_summarize_metric(liquids_tick_rows, "wet_tiles"),
		"active_tiles" = liquids_summarize_metric(liquids_tick_rows, "active_tiles"),
		"visual_updates" = liquids_summarize_metric(liquids_tick_rows, "visual_updates"),
	)
	report["final_stats"] = liquids_enabled ? rd_liquid_stats() : null
	report["complete"] = TRUE
	report["runtimes"] = GLOB.total_runtimes - report["boot_runtimes"]
	liquids_finish(report)

/datum/controller/subsystem/rustdream_bench/proc/run_liquids_sea_510(list/report, obj/structure/overmap/ship/phalanx)
	if(world.maxx < 510 || world.maxy < 510)
		report["error"] = "sea_510 requires boot_world_size = 510 (got [world.maxx]x[world.maxy])"
		liquids_finish(report)
		return
	var/datum/space_level/level = SSmapping.add_new_zlevel("Liquids 510 Sea", list(ZTRAIT_LINKAGE = UNAFFECTED), mint_reason = "wp257 sea 510 bench")
	var/z = level.z_value
	var/w = world.maxx
	var/h = world.maxy
	var/sea_rows = 180
	var/sea_tiles = w * sea_rows

	// Build a walkable shore strip at y = 181..192 so 20 players stand directly on the coast.
	for(var/y in 181 to 192)
		for(var/x in 20 to 490)
			var/turf/t = locate(x, y, z)
			if(t && !isopenturf(t))
				t.ChangeTurf(/turf/open/floor/plating)

	if(liquids_enabled)
		liquids_register_water()
		// 510 x 180 = 91,800 sea tiles at y = 1..180.
		rd_liquid_set_region(z, 1, 1, w, sea_rows, RD_LIQUID_TILE_SEA, 0)
		// Gently sloping shore strips above the sea line.
		rd_liquid_set_region(z, 1, sea_rows + 1, w, 2, 0, 150)
		rd_liquid_set_region(z, 1, sea_rows + 3, w, 2, 0, 450)
		rd_liquid_set_region(z, 1, sea_rows + 5, w, 2, 0, 800)
		rd_liquid_set_region(z, 1, sea_rows + 7, w, 2, 0, 1150)
		// Block inland spread beyond y = 190 so shore stays bounded and measurable.
		rd_liquid_set_region(z, 1, 191, w, 1, RD_LIQUID_TILE_SOLID, 0)
		rd_liquid_set_sea(z, "water", 400)

	var/list/seated = liquids_seat_players(list(phalanx), load_players, report)
	if(!seated)
		liquids_finish(report)
		return
	var/idx = 0
	for(var/slot_key in seated)
		var/mob/living/carbon/human/h_mob = seated[slot_key]
		if(!istype(h_mob))
			continue
		h_mob.add_traits(list(TRAIT_NOFIRE), "connected_round")
		var/tx = 40 + ((idx * 21) % 420)
		var/ty = 184 + (idx % 4)
		h_mob.forceMove(locate(tx, ty, z))
		idx++

	sleep(2 SECONDS)
	request_memory_sample("liquids_pre_window", "sea_510", 0)
	liquids_tick_rows = list()
	liquids_tick_sampling = TRUE
	begin_measurement("sea_510")
	var/start_rt = GLOB.total_runtimes
	var/steps = max(1, round(load_seconds))
	for(var/sec in 1 to steps)
		if(liquids_enabled)
			var/phase = (sec % 16)
			var/tide_h = (phase <= 8) ? (100 + phase * 125) : (100 + (16 - phase) * 125)
			rd_liquid_set_sea(z, "water", tide_h)
		sleep(1 SECONDS)
	liquids_tick_sampling = FALSE
	end_measurement()
	request_memory_sample("liquids_post_window", "sea_510", 0)

	report["sea_tiles"] = sea_tiles
	report["z"] = z
	report["dimensions"] = list(w, h, 1)
	report["window_runtimes"] = GLOB.total_runtimes - start_rt
	report["tick_summary"] = summarize_ticks(tick_samples)
	report["liquid_metrics"] = list(
		"step_worker_ms" = liquids_summarize_metric(liquids_tick_rows, "step_worker_ms"),
		"step_game_ms" = liquids_summarize_metric(liquids_tick_rows, "step_game_ms"),
		"drain_ms" = liquids_summarize_metric(liquids_tick_rows, "drain_ms"),
		"total_game_ms" = liquids_summarize_metric(liquids_tick_rows, "total_game_ms"),
		"events" = liquids_summarize_metric(liquids_tick_rows, "events"),
		"wet_tiles" = liquids_summarize_metric(liquids_tick_rows, "wet_tiles"),
		"active_tiles" = liquids_summarize_metric(liquids_tick_rows, "active_tiles"),
		"visual_updates" = liquids_summarize_metric(liquids_tick_rows, "visual_updates"),
	)
	report["final_stats"] = liquids_enabled ? rd_liquid_stats() : null
	report["complete"] = TRUE
	report["runtimes"] = GLOB.total_runtimes - report["boot_runtimes"]
	liquids_finish(report)

/datum/controller/subsystem/rustdream_bench/proc/run_liquids_bench()
	var/list/ss_init = collect_subsystem_init_times()
	var/list/report = list(
		"mode" = mode,
		"liquids_scenario" = liquids_scenario,
		"liquids_enabled" = liquids_enabled,
		"liquids_cap" = rd_has("liquids", 1),
		"complete" = FALSE,
		"seed" = base_seed,
		"load_players" = load_players,
		"load_seconds" = load_seconds,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init),
		"native_lighting" = !!SSlighting.rd_native,
		"tick_lag" = world.tick_lag,
		"world_dims" = list(world.maxx, world.maxy, world.maxz),
		"log_directory" = GLOB.log_directory,
		"boot_runtimes" = GLOB.total_runtimes,
	)
	busy_marks = list()
	busy_seeds = list()
	load_actions = list()
	load_movers = list()
	load_camps = list()
	load_seats = list()
	rustg_time_reset("busy_round")

	var/obj/structure/overmap/ship/phalanx = SSovermap.initial_ship
	if(!findtext(phalanx?.name, "Phalanx"))
		phalanx = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/phalanx)
	if(!phalanx)
		report["error"] = "Missing Phalanx ship"
		liquids_finish(report)
		return
	schedule_ships = list(phalanx)

	switch(liquids_scenario)
		if("pad")
			run_liquids_pad(report, phalanx)
		if("beach_scale")
			run_liquids_beach_scale(report, phalanx)
		if("sea_510")
			run_liquids_sea_510(report, phalanx)
		else
			report["error"] = "Unknown liquids_scenario '[liquids_scenario]'"
			liquids_finish(report)
#endif
