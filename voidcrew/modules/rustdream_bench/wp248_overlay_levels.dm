#ifdef RUSTDREAM_BENCH
/**
 * WP-248: Connected-player multi-z overlay stability check (job config "overlay_levels": true
 * under mode "connected_round").
 *
 * Connects two scripted loopback clients via ConnectedRound (tools/rustdream_bench/connected.py),
 * seats both as humans through ordinary Voidcrew latejoin (slot 1 in ordinary clothes, slot 2
 * equipped with a fully deployed and sealed Syndicate MOD suit), loads a three-level stacked
 * planet, moves both humans down and up between the three levels 20 times using zMove() (the
 * same call ladder travel and Move Up/Down make), and records length(overlays) and runtime
 * counts after every move.
 *
 * No try/catch around atom/turf initialization or map loading.
 */

/datum/controller/master/OnConfigLoad()
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job) && job["mode"] == "connected_round" && job["overlay_levels"])
			CONFIG_SET(flag/enable_stacked_planets, TRUE)
			CONFIG_SET(string/tts_http_url, "")
	return ..()

/datum/controller/subsystem/rustdream_bench
	var/overlay_levels = FALSE
	var/overlay_levels_moves = 20

/datum/controller/subsystem/rustdream_bench/proc/wp248_pick_level_turfs(datum/map_footprint/layer, count = 2)
	var/list/turf/preferred = list()
	var/list/turf/fallback = list()
	for(var/turf/tile as anything in layer.get_block())
		if(!isopenturf(tile) || isopenspaceturf(tile) || tile.is_blocked_turf(TRUE))
			continue
		if(istype(tile.loc, /area/shuttle))
			continue
		var/has_mob = FALSE
		for(var/mob/living/creature in range(5, tile))
			has_mob = TRUE
			break
		if(!has_mob)
			preferred += tile
			if(length(preferred) >= count)
				return preferred
		else if(length(fallback) < count)
			fallback += tile
	for(var/turf/tile as anything in fallback)
		if(length(preferred) >= count)
			break
		preferred += tile
	return preferred

/datum/controller/subsystem/rustdream_bench/proc/wp248_equip_modsuit(mob/living/carbon/human/body)
	for(var/obj/item/old_item in list(body.back, body.head, body.wear_suit, body.gloves, body.shoes))
		if(old_item)
			body.temporarilyRemoveItemFromInventory(old_item, force = TRUE)
			qdel(old_item)
	var/obj/item/mod/control/pre_equipped/nuclear/unrestricted/suit = new(get_turf(body))
	if(!body.equip_to_slot_or_del(suit, ITEM_SLOT_BACK))
		return list("ok" = FALSE, "reason" = "failed to equip MOD control to back")
	suit.quick_activation()
	var/sealed_parts = 0
	var/total_parts = 0
	for(var/obj/item/part as anything in suit.get_parts())
		total_parts++
		var/datum/mod_part/part_datum = suit.get_part_datum(part)
		if(part.loc == body && part_datum?.sealed)
			sealed_parts++
	return list(
		"ok" = (suit.active && total_parts > 0 && sealed_parts == total_parts),
		"suit_type" = "[suit.type]",
		"active" = !!suit.active,
		"sealed_parts" = sealed_parts,
		"total_parts" = total_parts,
	)

/datum/controller/subsystem/rustdream_bench/proc/wp248_snapshot_human(mob/living/carbon/human/body)
	var/turf/loc_turf = get_turf(body)
	var/standing_groups = 0
	var/standing_items = 0
	for(var/entry in body.overlays_standing)
		if(!entry)
			continue
		standing_groups++
		if(islist(entry))
			standing_items += length(entry)
		else
			standing_items++
	var/first_icon = ""
	var/first_state = ""
	if(length(body.overlays))
		var/mutable_appearance/first = body.overlays[1]
		first_icon = "[first?.icon]"
		first_state = "[first?.icon_state]"
	return list(
		"z" = body.z,
		"plane_offset" = loc_turf ? GET_TURF_PLANE_OFFSET(loc_turf) : null,
		"overlays_len" = length(body.overlays),
		"underlays_len" = length(body.underlays),
		"standing_groups" = standing_groups,
		"standing_items" = standing_items,
		"first_icon" = first_icon,
		"first_state" = first_state,
		"client_connected" = !!body.client,
		"stat" = body.stat,
	)

/datum/controller/subsystem/rustdream_bench/proc/wp248_finish(list/report)
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("finished", "[out_dir]/load_finished.txt")
	rustg_time_reset("load_drain")
	while(load_players && rustg_time_milliseconds("load_drain") < 5000 && !rustg_file_exists("[out_dir]/load_drained.txt"))
		sleep(world.tick_lag)
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/run_wp248_overlay_levels()
	var/list/ss_init = collect_subsystem_init_times()
	var/list/report = list(
		"mode" = mode,
		"overlay_levels" = TRUE,
		"complete" = FALSE,
		"seed" = base_seed,
		"planet" = load_planet,
		"requested_moves" = overlay_levels_moves,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init),
		"native_lighting" = !!SSlighting.rd_native,
		"tick_lag" = world.tick_lag,
		"log_directory" = GLOB.log_directory,
	)
	busy_marks = list()
	busy_seeds = list()
	load_actions = list()
	load_movers = list()
	load_camps = list()
	rustg_time_reset("busy_round")
	var/boot_runtimes = GLOB.total_runtimes
	report["boot_runtimes"] = boot_runtimes

	if(load_players != 2)
		report["error"] = "overlay_levels requires load_players == 2 (got [load_players])"
		wp248_finish(report)
		return

	var/obj/structure/overmap/ship/phalanx = SSovermap.initial_ship
	if(!findtext(phalanx?.name, "Phalanx"))
		phalanx = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/phalanx)
	if(!phalanx)
		report["error"] = "Missing Phalanx ship"
		wp248_finish(report)
		return
	schedule_ships = list(phalanx)

	// Load the three-level stacked planet before seating or moving players (no try/catch around map load).
	var/planet_key = (load_planet in list("ice_deep", "mycelial", "ice_deep_full")) ? load_planet : "ice_deep"
	report["planet"] = planet_key
	var/obj/structure/overmap/planet/site
	if(planet_key == "mycelial")
		site = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/mycelial_abyss, 1, ZONE_RED, strict_band = TRUE)
		if(site)
			site.worldgen_seed = base_seed
			busy_seeds[site] = base_seed
	else
		site = busy_contact(planet_key, base_seed)
	if(!site || site.loaded)
		report["error"] = "Could not spawn fresh stacked planet [planet_key]"
		wp248_finish(report)
		return
	site.preserve_level = TRUE
	rand_seed(base_seed)
	rustg_time_reset("wp248_planet_load")
	var/load_problem = site.load_level()
	report["planet_load_ms"] = round(rustg_time_milliseconds("wp248_planet_load"), 0.1)
	if(load_problem || !site.loaded || !site.footprint)
		report["error"] = "Stacked planet [planet_key] failed to load: [load_problem]"
		wp248_finish(report)
		return
	site.cancel_despawn_timer()

	var/list/datum/map_footprint/layers = site.footprint.get_stack_footprints()
	var/list/layer_info = list()
	var/list/level_turfs_ordinary = list()
	var/list/level_turfs_modsuit = list()
	var/list/seen_offsets = list()
	for(var/datum/map_footprint/layer as anything in layers)
		var/offset = GET_Z_PLANE_OFFSET(layer.z_value)
		seen_offsets["[offset]"] = TRUE
		var/list/turf/picked = wp248_pick_level_turfs(layer, 2)
		layer_info += list(list(
			"z" = layer.z_value,
			"plane_offset" = offset,
			"picked" = length(picked),
			"ordinary_xy" = length(picked) >= 1 ? list(picked[1].x, picked[1].y) : null,
			"modsuit_xy" = length(picked) >= 2 ? list(picked[2].x, picked[2].y) : null,
		))
		if(length(picked) >= 2)
			level_turfs_ordinary += picked[1]
			level_turfs_modsuit += picked[2]
	report["layers"] = layer_info
	if(length(layers) != 3 || length(seen_offsets) != 3 || length(level_turfs_ordinary) != 3 || length(level_turfs_modsuit) != 3)
		report["error"] = "Expected 3 stacked planet levels with distinct plane offsets and 2 safe turfs each (layers=[length(layers)], offsets=[length(seen_offsets)])"
		wp248_finish(report)
		return

	// Start the two scripted loopback clients via ConnectedRound.
	rustg_file_write("ready", "[out_dir]/load_ready.txt")
	busy_mark("load_ready")
	rustg_time_reset("load_join")
	var/list/ships = list(phalanx)
	var/list/seated = list()
	while(length(seated) < load_players)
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
				wp248_finish(report)
				return
			seated["[slot]"] = TRUE
		if(rustg_time_milliseconds("load_join") >= load_join_timeout * 1000)
			report["error"] = "Timed out waiting for scripted clients ([length(seated)]/[load_players] seated)"
			wp248_finish(report)
			return
		if(length(seated) < load_players)
			sleep(world.tick_lag)

	var/mob/living/carbon/human/ordinary = load_seats["1"]
	var/mob/living/carbon/human/modsuit = load_seats["2"]
	if(!istype(ordinary) || !istype(modsuit) || !ordinary.client || !modsuit.client)
		report["error"] = "Missing seated connected humans for slots 1 and 2"
		wp248_finish(report)
		return

	ordinary.add_traits(list(TRAIT_NOFIRE), "connected_round")
	modsuit.add_traits(list(TRAIT_NOFIRE), "connected_round")

	var/list/mod_setup = wp248_equip_modsuit(modsuit)
	report["modsuit_setup"] = mod_setup
	if(!mod_setup["ok"])
		report["error"] = "MOD suit activation incomplete: [json_encode(mod_setup)]"
		wp248_finish(report)
		return

	// Place both connected humans on level 1 (top level) and settle overlays before move 1.
	ordinary.forceMove(level_turfs_ordinary[1])
	modsuit.forceMove(level_turfs_modsuit[1])
	sleep(4 * world.tick_lag)

	var/move_start_runtimes = GLOB.total_runtimes
	report["pre_move_runtimes"] = move_start_runtimes - boot_runtimes
	var/list/baseline = list(
		"move" = 0,
		"direction" = "start",
		"level" = 1,
		"ordinary" = wp248_snapshot_human(ordinary),
		"modsuit" = wp248_snapshot_human(modsuit),
		"runtimes_delta" = 0,
		"total_runtimes_since_start" = 0,
	)
	report["baseline"] = baseline
	var/list/moves = list()
	report["moves"] = moves
	rustg_file_append("[json_encode(baseline)]\n", "[out_dir]/moves.ndjson")
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")

	// Move both humans down and up across the three levels 20 times (1->2->3->2->1 repeated 5x).
	var/list/cycle_levels = list(2, 3, 2, 1)
	var/list/cycle_dirs = list("down", "down", "up", "up")
	var/ordinary_base_len = baseline["ordinary"]["overlays_len"]
	var/modsuit_base_len = baseline["modsuit"]["overlays_len"]
	var/ordinary_constant = TRUE
	var/modsuit_constant = TRUE

	for(var/step_num in 1 to overlay_levels_moves)
		var/cycle_idx = ((step_num - 1) % 4) + 1
		var/target_level = cycle_levels[cycle_idx]
		var/direction = cycle_dirs[cycle_idx]
		var/rt_before = GLOB.total_runtimes

		ordinary.zMove(target = level_turfs_ordinary[target_level], z_move_flags = ZMOVE_CHECK_PULLEDBY|ZMOVE_ALLOW_BUCKLED|ZMOVE_INCLUDE_PULLED)
		modsuit.zMove(target = level_turfs_modsuit[target_level], z_move_flags = ZMOVE_CHECK_PULLEDBY|ZMOVE_ALLOW_BUCKLED|ZMOVE_INCLUDE_PULLED)
		sleep(2 * world.tick_lag)

		var/list/ord_snap = wp248_snapshot_human(ordinary)
		var/list/mod_snap = wp248_snapshot_human(modsuit)
		var/rt_after = GLOB.total_runtimes
		if(ord_snap["overlays_len"] != ordinary_base_len)
			ordinary_constant = FALSE
		if(mod_snap["overlays_len"] != modsuit_base_len)
			modsuit_constant = FALSE

		var/list/row = list(
			"move" = step_num,
			"direction" = direction,
			"level" = target_level,
			"ordinary" = ord_snap,
			"modsuit" = mod_snap,
			"runtimes_delta" = rt_after - rt_before,
			"total_runtimes_since_start" = rt_after - move_start_runtimes,
		)
		moves += list(row)
		rustg_file_append("[json_encode(row)]\n", "[out_dir]/moves.ndjson")
		report["ordinary_constant"] = ordinary_constant
		report["modsuit_constant"] = modsuit_constant
		report["move_runtimes"] = rt_after - move_start_runtimes
		report["runtimes"] = rt_after - boot_runtimes
		rustg_file_write(json_encode(report), "[out_dir]/summary.json")

	report["complete"] = TRUE
	report["elapsed_ms"] = round(rustg_time_milliseconds("busy_round"), 0.1)
	wp248_finish(report)
#endif
