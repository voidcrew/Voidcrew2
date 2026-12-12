#ifdef RUSTDREAM_BENCH
/**
 * # Target-goal unified benchmark (`mode = "target_goal"`)
 *
 * Measures the full target sentence in one scripted run:
 *   "A 500x500x3 planet ready in about 30 seconds, several at once,
 *    with 60 people playing and nobody noticing."
 *
 * Strictly compiled under -DRUSTDREAM_BENCH. Makes no changes to gameplay
 * outside the bench define. Never wraps atom/turf initialization or map
 * loading in try/catch.
 */

/datum/controller/subsystem/rustdream_bench
	/// Target planet key (from planet_key_to_type / tg_extra_planet_types) or typepath string.
	var/tg_target_planet = "ice_deep_full"
	/// Optional expected width metadata/check (0 = accept template's own planet_size).
	var/tg_target_size = 0
	/// Number of scripted players placed on ships/outpost (<=0 -> 20 for 60 players, else round(load_players/3)).
	var/tg_ship_players = 0
	/// Ordinary resident planets loaded before measuring starts.
	var/list/tg_resident_planets = list("lava", "ice", "jungle", "wasteland")
	/// Wave sizes requested in the same tick (default: 1 alone, 2 at once, 3 at once).
	var/list/tg_waves = list(1, 2, 3)
	/// Optional flat list of explicit seeds consumed in planet-request order.
	var/list/tg_wave_seeds
	/// Reference quiet stretch at start (seconds).
	var/tg_quiet_start_sec = 180
	/// Quiet stretch at end (seconds).
	var/tg_quiet_end_sec = 120
	/// How long landed players walk on a newly ready target planet (seconds).
	var/tg_visit_sec = 45
	/// Pause between waves / unloads (seconds).
	var/tg_wave_gap_sec = 15
	/// Scripted players landed on each newly ready target planet.
	var/tg_land_players = 5
	/// Per-wave wait ceiling for charting or unloading (seconds).
	var/tg_planet_timeout_sec = 360
	/// Whether to run an explicit load+unload overlap wave after the main waves.
	var/tg_include_overlap = TRUE
	/// Optional early exit from remaining waves if wave 1 (solo) fails/times out.
	var/tg_stop_on_solo_failure = FALSE
	/// Real DreamSeeker client joins as player (load_players + 1) aboard Phalanx.
	var/tg_real_client = FALSE
	/// Record lightweight WP-244 phase timestamps (no per-proc profiling) during solo build/unload.
	var/tg_record_wp244 = TRUE
	/// Extra planet key -> /obj/structure/overmap/planet typepath map populated by branch-specific bench files.
	var/list/tg_extra_planet_types

	/// Active target_goal run state.
	var/tg_active = FALSE
	var/tg_phase = "setup"
	var/tg_subphase = ""
	var/tg_stage = ""
	var/list/tg_tick_buffer
	var/tg_last_tick_flush_ms = 0
	/// site -> wave planet record while a survey signal is pending.
	var/list/tg_pending_surveys
	/// slot string -> home turf (disjoint 3x3 center) on ship/outpost/resident planet.
	var/list/tg_home_turf
	/// slot string -> home cohort ("ship" or "resident").
	var/list/tg_home_group
	/// slot string -> current cohort ("ship", "resident", or "new_planet").
	var/list/tg_cur_group
	/// slot strings of resident players currently available to land on a new planet.
	var/list/tg_resident_slots
	/// slot string -> currently visited target planet (or null).
	var/list/tg_landed_site_by_slot
	/// Ship hulls reserved for issuing concurrent ship_act / request_site_load arrivals.
	var/list/tg_survey_ships
	/// Seed cursor for auto-generated seeds.
	var/tg_seed_index = 0
	/// Real-client coordination state (player load_players + 1).
	var/client/tg_real_seen
	var/tg_real_ended = FALSE
	var/tg_real_busy
	var/tg_real_busy_since = 0
	var/tg_real_error
	var/obj/structure/overmap/ship/tg_real_ship
	var/list/tg_real_hallway_reserved
	var/list/tg_real_wave_sites
	/// Records collected for dm_summary.json.
	var/list/tg_wave_records
	var/list/tg_unload_records
	var/list/tg_overlap_record
	var/list/tg_solo_dock_phases
	var/list/tg_solo_full_phases
	var/list/tg_solo_unload_phases
	var/tg_dropped_players_max = 0
	var/tg_planet_seq = 0

/datum/controller/subsystem/rustdream_bench/proc/target_goal_load_config(list/cfg)
	if(!islist(cfg) || cfg["mode"] != "target_goal")
		return
	if(isnull(cfg["load_players"]))
		load_players = 60
	if(isnull(cfg["load_seconds"]))
		load_seconds = 2400
	if(isnull(cfg["load_join_timeout"]))
		load_join_timeout = 300
	if(cfg["target_planet"])
		tg_target_planet = "[cfg["target_planet"]]"
	if(!isnull(cfg["target_planet_size"]))
		tg_target_size = round(text2num("[cfg["target_planet_size"]]"))
	if(!isnull(cfg["ship_players"]))
		tg_ship_players = max(0, round(text2num("[cfg["ship_players"]]")))
	if(islist(cfg["resident_planets"]))
		tg_resident_planets = cfg["resident_planets"]
	if(islist(cfg["waves"]))
		tg_waves = cfg["waves"]
	if(islist(cfg["wave_seeds"]))
		tg_wave_seeds = cfg["wave_seeds"]
	if(!isnull(cfg["quiet_start_sec"]))
		tg_quiet_start_sec = max(0, round(text2num("[cfg["quiet_start_sec"]]")))
	if(!isnull(cfg["quiet_end_sec"]))
		tg_quiet_end_sec = max(0, round(text2num("[cfg["quiet_end_sec"]]")))
	if(!isnull(cfg["visit_sec"]))
		tg_visit_sec = max(5, round(text2num("[cfg["visit_sec"]]")))
	if(!isnull(cfg["wave_gap_sec"]))
		tg_wave_gap_sec = max(0, round(text2num("[cfg["wave_gap_sec"]]")))
	if(!isnull(cfg["land_players_per_planet"]))
		tg_land_players = clamp(round(text2num("[cfg["land_players_per_planet"]]")), 0, 20)
	if(!isnull(cfg["planet_timeout_sec"]))
		tg_planet_timeout_sec = clamp(round(text2num("[cfg["planet_timeout_sec"]]")), 30, 1800)
	if(!isnull(cfg["include_overlap_wave"]))
		tg_include_overlap = !!cfg["include_overlap_wave"]
	if(!isnull(cfg["stop_waves_on_solo_failure"]))
		tg_stop_on_solo_failure = !!cfg["stop_waves_on_solo_failure"]
	if(!isnull(cfg["real_client"]))
		tg_real_client = !!cfg["real_client"]
	if(!isnull(cfg["record_wp244"]))
		tg_record_wp244 = !!cfg["record_wp244"]

/// Branch-specific bench files may override this to register extra planet keys.
/datum/controller/subsystem/rustdream_bench/proc/tg_register_extra_planets()
	if(!islist(tg_extra_planet_types))
		tg_extra_planet_types = list()
	tg_extra_planet_types["ice_big"] = /obj/structure/overmap/planet/ice/big
	tg_extra_planet_types["lava_big"] = /obj/structure/overmap/planet/lava/big

/datum/controller/subsystem/rustdream_bench/proc/tg_resolve_planet_type(key)
	var/wanted = planet_key_to_type[key]
	if(wanted)
		return wanted
	if(islist(tg_extra_planet_types) && tg_extra_planet_types[key])
		return tg_extra_planet_types[key]
	if(istext(key) && copytext(key, 1, 2) == "/")
		var/parsed = text2path(key)
		if(ispath(parsed, /obj/structure/overmap/planet))
			return parsed
	return null

/datum/controller/subsystem/rustdream_bench/proc/tg_next_seed()
	tg_seed_index++
	if(islist(tg_wave_seeds) && tg_seed_index <= length(tg_wave_seeds))
		return round(text2num("[tg_wave_seeds[tg_seed_index]]"))
	return base_seed + tg_seed_index * 101

/datum/controller/subsystem/rustdream_bench/proc/tg_flush_ticks()
	if(!length(tg_tick_buffer))
		return
	var/text = jointext(tg_tick_buffer, "\n") + "\n"
	tg_tick_buffer.Cut()
	rustg_file_append(text, "[out_dir]/ticks.ndjson")
	tg_last_tick_flush_ms = rustg_time_milliseconds("load_window")

/datum/controller/subsystem/rustdream_bench/proc/tg_mark_phase(phase, subphase = "", list/extra = null)
	tg_flush_ticks()
	tg_phase = phase
	tg_subphase = subphase
	var/list/detail = list(
		"phase" = phase,
		"sub" = subphase,
		"unix_ms" = rustg_formatted_timestamp("%s%3f"),
		"maxz" = world.maxz,
		"maxx" = world.maxx,
		"maxy" = world.maxy,
		"runtimes" = GLOB.total_runtimes,
	)
	if(islist(extra))
		for(var/k in extra)
			detail[k] = extra[k]
	busy_mark("tg_phase", detail)

/datum/controller/subsystem/rustdream_bench/proc/tg_mark_slot_group(slot, group, planet_id = "", z_val = 0)
	tg_cur_group["[slot]"] = group
	busy_mark("slot_group", list(
		"slot" = slot,
		"group" = group,
		"planet_id" = planet_id,
		"z" = z_val,
		"unix_ms" = rustg_formatted_timestamp("%s%3f"),
	))

/datum/controller/subsystem/rustdream_bench/proc/target_goal_tick(wall_ms)
	if(!tg_active)
		return
	var/list/row = list(
		"wt" = world.time,
		"unix_ms" = rustg_formatted_timestamp("%s%3f"),
		"phase" = tg_phase,
		"sub" = tg_subphase,
		"stage" = tg_stage || current_stage,
		"wall_ms" = round(wall_ms, 0.01),
		"tu" = round(world.tick_usage, 0.01),
		"cpu" = round(world.cpu, 0.01),
		"map_cpu" = round(world.map_cpu * world.tick_lag, 0.01),
		"planet_ms" = round(cur_tick_build_ms, 0.01),
	)
	if(wall_ms >= 80)
		row["subsystem_ms"] = landing_subsystem_ms
		if(length(landing_long_dispatches))
			row["dispatches_over_60_ms"] = landing_long_dispatches
		if(landing_last_subsystem)
			row["last_subsystem"] = landing_last_subsystem
		if(length(response_plan_ms))
			row["plan_ms"] = response_plan_ms
		if(length(response_heavy_slices))
			row["heavy_slices"] = response_heavy_slices
		if(length(response_indivisible))
			row["indivisible"] = response_indivisible
	tg_tick_buffer += json_encode(row)
	cur_tick_build_ms = 0
	landing_meter_owner = null
	landing_subsystem_ms = list()
	landing_long_dispatches = null
	landing_last_subsystem = null
	landing_last_subsystem_end_ms = null
	landing_last_build_ms = null
	landing_tick_first_ms = null
	response_plan_ms = null
	response_heavy_slices = null
	response_indivisible = null
	if(length(tg_tick_buffer) >= 200 || rustg_time_milliseconds("load_window") - tg_last_tick_flush_ms >= 10000)
		tg_flush_ticks()

/datum/controller/subsystem/rustdream_bench/proc/tg_clear_ship_tile(turf/tile, obj/docking_port/mobile/port, list/reserved)
	if(!tile || !port.shuttle_areas[tile.loc])
		return FALSE
	if(!isfloorturf(tile) || tile.is_blocked_turf(TRUE))
		return FALSE
	if(tile.return_air()?.return_pressure() < 60)
		return FALSE
	if(reserved && reserved[tile])
		return FALSE
	if((locate(/obj/machinery/door) in tile) || (locate(/obj/structure/window) in tile) || (locate(/obj/structure/railing) in tile))
		return FALSE
	return TRUE

/// Find up to `max_count` disjoint 3x3 open floor patches on a ship hull.
/datum/controller/subsystem/rustdream_bench/proc/tg_find_ship_spots(obj/structure/overmap/ship/hull, max_count, list/reserved)
	var/list/spots = list()
	var/obj/docking_port/mobile/port = hull?.shuttle
	if(!port || max_count <= 0)
		return spots
	var/list/claimed = islist(reserved) ? reserved.Copy() : list()
	for(var/turf/tile as anything in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(length(spots) >= max_count)
			break
		if(!tg_clear_ship_tile(tile, port, claimed))
			continue
		var/clear = TRUE
		var/list/box = RANGE_TURFS(1, tile)
		if(length(box) != 9)
			continue
		for(var/turf/beside as anything in box)
			if(!tg_clear_ship_tile(beside, port, claimed))
				clear = FALSE
				break
		if(!clear)
			continue
		for(var/turf/beside as anything in box)
			claimed[beside] = TRUE
		spots += tile
	return spots

/// Build a spacious breathable walking courtyard with a walled-off sparring/leak wing
/// so walking players never collide with walls, NPCs, or each other.
/datum/controller/subsystem/rustdream_bench/proc/tg_build_courtyard(label, turf/origin, is_planet = FALSE)
	var/area/misc/testroom/camp_area = new
	var/datum/gas_mixture/room_air = SSair.parse_gas_string(OPENTURF_DEFAULT_ATMOS, /datum/gas_mixture/turf)
	// 25x14 footprint: dx 1..15, dy 1..9 = 15 disjoint 3x3 walking pads; dx 17..23, dy 1..9 = AI/sparring; dy 11..12 = air leak.
	for(var/dy in 0 to 13)
		for(var/dx in 0 to 24)
			var/turf/tile = locate(origin.x + dx, origin.y + dy, origin.z)
			if(!tile)
				continue
			var/edge = (dx == 0 || dx == 24 || dy == 0 || dy == 13 || dy == 10 || (dx == 16 && dy <= 10))
			tile = tile.ChangeTurf(edge ? /turf/closed/indestructible : /turf/open/floor/iron)
			tile.change_area(tile.loc, camp_area)
			if(!edge)
				var/turf/open/floor = tile
				floor.copy_air(room_air)
		CHECK_TICK
	// Create an rd_loaded_site shifted into the sparring/leak half (origin + 8 in x) so its leak/AI helpers work cleanly.
	var/turf/ai_origin = locate(origin.x + 8, origin.y, origin.z)
	var/obj/effect/abstract/rd_loaded_site/site = new(ai_origin)
	site.site_name = label
	var/turf/end_wall = site.at(16, 12)
	site.leak = end_wall.ChangeTurf(/turf/open/space)
	site.leak.immediate_calculate_adjacent_turfs()
	for(var/turf/open/neighbor in site.leak.atmos_adjacent_turfs)
		SSair.add_to_active(neighbor)
	site.supply = new(site.at(1, 11))
	site.supply.release_pressure = 3 * ONE_ATMOSPHERE
	site.sparring_target = site.training_target(site.at(13, 3))
	site.adopt(site.sparring_target)
	site.assailant = new /mob/living/basic/trooper/pirate/melee(site.at(12, 3))
	site.adopt(site.assailant)
	site.RegisterSignal(site.assailant, COMSIG_HOSTILE_PRE_ATTACKINGTARGET, TYPE_PROC_REF(/obj/effect/abstract/rd_loaded_site, count_attack))
	for(var/i in 1 to 6)
		var/mob/living/basic/mouse/worker = new(site.at(9 + (i % 5), 5 + round(i / 5)))
		ADD_TRAIT(worker, TRAIT_GODMODE, "loaded_round")
		site.adopt(worker)
	for(var/i in 1 to 2)
		var/mob/living/carbon/human/npc/ambient_npc/outpost/worker/janitor/worker = new(site.at(10 + i, 7))
		ADD_TRAIT(worker, TRAIT_GODMODE, "loaded_round")
		site.adopt(worker)
		new /obj/effect/decal/cleanable/dirt(site.at(10 + i, 8))
	load_camps += site
	var/list/pads = list()
	for(var/row in 0 to 2)
		for(var/col in 0 to 4)
			pads += locate(origin.x + 2 + col * 3, origin.y + 2 + row * 3, origin.z)
	return list("site" = site, "pads" = pads)

/datum/controller/subsystem/rustdream_bench/proc/tg_clear_ground_tile(turf/tile, datum/map_footprint/fp, list/held, list/claimed)
	if(!tile || !fp.contains_turf(tile))
		return FALSE
	if(claimed && claimed[tile])
		return FALSE
	if(!isopenturf(tile) || islava(tile) || ischasm(tile) || isopenspaceturf(tile))
		return FALSE
	if(istype(tile, /turf/open/water/beach/deep))
		return FALSE
	if(tile.is_blocked_turf(TRUE))
		return FALSE
	if(held && rd_held_ruin_at(tile, held))
		return FALSE
	return TRUE

/// Find `count` disjoint 3x3 clear walkable patches on a newly ready planet near its berth.
/datum/controller/subsystem/rustdream_bench/proc/tg_find_planet_spots(obj/structure/overmap/planet/site, count)
	var/list/spots = list()
	var/datum/map_footprint/fp = site?.footprint
	if(!fp || count <= 0)
		return spots
	var/z_val = fp.z_value
	var/list/held = GLOB.rd_ruin_holds_by_z["[z_val]"]
	var/list/claimed = list()
	var/list/anchors = list()
	if(site.reserve_dock)
		anchors += get_turf(site.reserve_dock)
	if(site.reserve_dock_secondary)
		anchors += get_turf(site.reserve_dock_secondary)
	anchors += fp.get_center_turf()
	for(var/turf/anchor as anything in anchors)
		if(!anchor || length(spots) >= count)
			continue
		for(var/radius in 0 to 36 step 3)
			if(length(spots) >= count)
				break
			var/min_x = max(fp.low_x + 2, anchor.x - radius)
			var/max_x = min(fp.high_x - 2, anchor.x + radius)
			var/min_y = max(fp.low_y + 2, anchor.y - radius)
			var/max_y = min(fp.high_y - 2, anchor.y + radius)
			for(var/tx in min_x to max_x step 3)
				if(length(spots) >= count)
					break
				for(var/ty in min_y to max_y step 3)
					if(length(spots) >= count)
						break
					if(radius > 0 && tx > min_x && tx < max_x && ty > min_y && ty < max_y)
						continue
					var/turf/center = locate(tx, ty, z_val)
					if(!tg_clear_ground_tile(center, fp, held, claimed))
						continue
					var/list/box = RANGE_TURFS(1, center)
					if(length(box) != 9)
						continue
					var/clear = TRUE
					for(var/turf/beside as anything in box)
						if(!tg_clear_ground_tile(beside, fp, held, claimed))
							clear = FALSE
							break
					if(!clear)
						continue
					for(var/turf/beside as anything in box)
						claimed[beside] = TRUE
					spots += center
			CHECK_TICK
	return spots

/datum/controller/subsystem/rustdream_bench/proc/tg_spawn_target_contact(wanted_type, seed, list/exclude)
	var/obj/structure/overmap/planet/site
	for(var/obj/structure/overmap/planet/candidate as anything in GLOB.overmap_planets)
		if(QDELETED(candidate) || (exclude && (candidate in exclude)))
			continue
		if(candidate.type == wanted_type && !candidate.loaded && !candidate.loading && !candidate.unloading && !candidate.mapzone && !candidate.rd_prewarm)
			site = candidate
			break
	if(!site)
		var/turf/spot = SSovermap.get_unused_overmap_square()
		if(!spot)
			return null
		site = new wanted_type(spot)
		site.apply_planet_identity()
	site.zone_band = zone_band
	site.preserve_level = FALSE
	site.worldgen_seed = seed
	busy_seeds[site] = seed
	return site

/datum/controller/subsystem/rustdream_bench/proc/tg_on_planet_finished(obj/structure/overmap/planet/site, success)
	SIGNAL_HANDLER
	UnregisterSignal(site, COMSIG_VOIDCREW_SITE_LOAD_FINISHED)
	var/list/entry = tg_pending_surveys?[site]
	if(!entry)
		return
	var/now_ms = rustg_time_milliseconds("load_window")
	entry["signal_ms"] = now_ms
	entry["signal_wt"] = world.time
	entry["signal_unix_ms"] = rustg_formatted_timestamp("%s%3f")
	entry["ready_ms"] = round(now_ms - entry["request_ms"], 0.1)
	entry["ready_s"] = round((now_ms - entry["request_ms"]) / 1000, 0.01)
	entry["success"] = !!success
	entry["loaded"] = !!site.loaded
	entry["worker_built"] = !!site.rd_built
	entry["native_ground"] = !!site.rd_native_ground
	entry["deferred_ruins"] = site.rd_deferred_at_ready
	entry["planned_ruins"] = site.rd_planned_ruins
	entry["stamped_at_ready"] = site.rd_stamped_ruins
	entry["route_reason"] = site.rd_plan_route_reason
	entry["refusal_detail"] = site.rd_last_refusal_detail
	var/datum/map_footprint/fp = site.footprint
	entry["width"] = fp?.get_width()
	entry["height"] = fp?.get_height()
	entry["levels"] = length(fp?.get_stack_z_values())
	entry["z_levels"] = fp?.get_stack_z_values()
	entry["status"] = (success && site.loaded && fp) ? "ready" : "refused"
	entry["done"] = TRUE
	busy_mark("tg_planet_ready", list(
		"id" = entry["id"],
		"wave" = entry["wave"],
		"status" = entry["status"],
		"ready_s" = entry["ready_s"],
		"seed" = entry["seed"],
		"deferred_ruins" = entry["deferred_ruins"],
		"route_reason" = entry["route_reason"],
		"unix_ms" = entry["signal_unix_ms"],
	))

/datum/controller/subsystem/rustdream_bench/proc/tg_land_players_on(obj/structure/overmap/planet/site, list/entry)
	var/list/landed = list()
	entry["landed_slots"] = landed
	if(!site?.loaded || !site.footprint || tg_land_players <= 0)
		return landed
	var/list/spots = tg_find_planet_spots(site, tg_land_players)
	if(!length(spots))
		busy_mark("tg_land_failed", list("id" = entry["id"], "reason" = "no clear 3x3 ground spots"))
		return landed
	var/spot_i = 0
	for(var/slot_key in tg_resident_slots)
		if(spot_i >= length(spots))
			break
		if(tg_landed_site_by_slot[slot_key])
			continue
		var/mob/living/carbon/human/body = load_seats[slot_key]
		if(QDELETED(body) || !body.client)
			continue
		spot_i++
		var/turf/dest = spots[spot_i]
		body.forceMove(dest)
		body.setDir(EAST)
		tg_landed_site_by_slot[slot_key] = site
		var/slot_num = text2num(slot_key)
		landed += slot_num
		tg_mark_slot_group(slot_num, "new_planet", entry["id"], dest.z)
	if(length(landed))
		site.visited = TRUE
		busy_mark("tg_landed", list("id" = entry["id"], "slots" = landed, "z" = site.footprint.z_value, "unix_ms" = rustg_formatted_timestamp("%s%3f")))
	return landed

/datum/controller/subsystem/rustdream_bench/proc/tg_recall_players_from(obj/structure/overmap/planet/site, list/entry)
	var/list/recalled = list()
	// One file write for the whole group. A write per player was 13-25 ms of the tick this bench times.
	busy_held_marks = list()
	for(var/slot_key in tg_landed_site_by_slot)
		if(tg_landed_site_by_slot[slot_key] != site)
			continue
		tg_landed_site_by_slot[slot_key] = null
		var/mob/living/carbon/human/body = load_seats[slot_key]
		var/turf/home = tg_home_turf[slot_key]
		if(!QDELETED(body) && home)
			body.forceMove(home)
			body.setDir(EAST)
		var/slot_num = text2num(slot_key)
		recalled += slot_num
		tg_mark_slot_group(slot_num, tg_home_group[slot_key], "", home?.z || 0)
	if(length(recalled))
		busy_mark("tg_recalled", list("id" = entry["id"], "slots" = recalled, "unix_ms" = rustg_formatted_timestamp("%s%3f")))
	busy_write_held_marks()
	return recalled

/datum/controller/subsystem/rustdream_bench/proc/tg_snapshot_wp244()
	var/list/out = list()
	for(var/name in wp244_phases)
		var/list/rec = wp244_phases[name]
		out[name] = list(
			"calls" = rec["calls"],
			"wall_ms" = round(rec["wall_ms"], 0.1),
			"active_ms" = round(rec["active_ms"], 0.1),
			"sleep_ms" = round(rec["sleep_ms"], 0.1),
		)
	return out

/// Unload a planet through the exact production abandonment path (despawn timer -> attempt_despawn -> unload_level).
/datum/controller/subsystem/rustdream_bench/proc/tg_unload_planet(obj/structure/overmap/planet/site, planet_id, label, record_phases = FALSE, blocking = TRUE)
	var/list/urec = list(
		"id" = planet_id,
		"label" = label,
		"type" = "[site.type]",
		"start_ms" = rustg_time_milliseconds("load_window"),
		"start_unix_ms" = rustg_formatted_timestamp("%s%3f"),
		"ok" = FALSE,
	)
	if(record_phases && tg_record_wp244)
		wp244_reset_window()
		wp244_active = TRUE
	site.preserve_level = FALSE
	site.rd_approach_release_at = world.time
	site.cancel_despawn_timer()
	site.despawn_timer_id = addtimer(CALLBACK(site, TYPE_PROC_REF(/obj/structure/overmap/planet, attempt_despawn)), world.tick_lag, TIMER_STOPPABLE)
	busy_mark("tg_unload_begin", list("id" = planet_id, "label" = label, "unix_ms" = urec["start_unix_ms"]))
	if(!blocking)
		return urec
	var/deadline = rustg_time_milliseconds("load_window") + tg_planet_timeout_sec * 1000
	// Wait until the timer has fired and teardown has finished (loaded == FALSE && !footprint && !unloading).
	while((site.loaded || site.footprint || site.unloading || site.despawn_timer_id) && rustg_time_milliseconds("load_window") < deadline)
		sleep(world.tick_lag)
		tg_periodic_census()
	if(record_phases && tg_record_wp244)
		wp244_active = FALSE
		tg_solo_unload_phases = tg_snapshot_wp244()
	var/end_ms = rustg_time_milliseconds("load_window")
	urec["end_ms"] = end_ms
	urec["end_unix_ms"] = rustg_formatted_timestamp("%s%3f")
	urec["unload_ms"] = round(end_ms - urec["start_ms"], 0.1)
	urec["unload_s"] = round((end_ms - urec["start_ms"]) / 1000, 0.01)
	urec["ok"] = !!(site && !site.loaded && !site.footprint && !site.unloading)
	if(!urec["ok"])
		urec["blocker"] = site.get_interior_release_blocker()
	tg_unload_records += list(urec)
	busy_mark("tg_unload_end", list("id" = planet_id, "label" = label, "ok" = urec["ok"], "unload_s" = urec["unload_s"], "unix_ms" = urec["end_unix_ms"]))
	return urec

/datum/controller/subsystem/rustdream_bench/var/tg_next_sample_ms = 30000

/datum/controller/subsystem/rustdream_bench/proc/tg_periodic_census()
	var/elapsed = rustg_time_milliseconds("load_window")
	if(elapsed < tg_next_sample_ms)
		return
	var/list/row = connected_sample()
	var/expected_scripted = load_players
	// Count scripted seated slots 1..load_players (exclude real client slot load_players+1).
	var/scripted_living = 0
	var/list/distinct = unique_list(GLOB.clients)
	for(var/client/player as anything in distinct)
		if(player.rd_load_slot >= 1 && player.rd_load_slot <= load_players && player.rd_load_seated && ishuman(player.mob) && player.mob.stat != DEAD)
			scripted_living++
	var/dropped = max(0, expected_scripted - scripted_living)
	if(dropped > tg_dropped_players_max)
		tg_dropped_players_max = dropped
	row["scripted_living"] = scripted_living
	row["scripted_dropped"] = dropped
	row["phase"] = tg_phase
	row["sub"] = tg_subphase
	tg_next_sample_ms = (round(elapsed / 30000) + 1) * 30000

/datum/controller/subsystem/rustdream_bench/proc/tg_sleep_phase(seconds)
	if(seconds <= 0)
		return
	var/end_ms = rustg_time_milliseconds("load_window") + seconds * 1000
	while(rustg_time_milliseconds("load_window") < end_ms && !tg_real_ended)
		sleep(world.tick_lag)
		tg_periodic_census()

/// Chart `count` target planets in the exact same tick through ship arrival (`site.ship_act`),
/// land 5 scripted players on each as soon as it becomes ready, walk, then return the ready sites.
/datum/controller/subsystem/rustdream_bench/proc/tg_execute_wave(wave_idx, count, wanted_type, is_solo_wp244 = FALSE)
	var/list/sites = list()
	var/list/entries = list()
	for(var/i in 1 to count)
		var/seed = tg_next_seed()
		var/obj/structure/overmap/planet/site = tg_spawn_target_contact(wanted_type, seed, sites)
		if(!site)
			break
		tg_planet_seq++
		var/pid = "w[wave_idx]_p[i]_[tg_planet_seq]"
		var/list/entry = list(
			"id" = pid,
			"wave" = wave_idx,
			"wave_size" = count,
			"index" = i,
			"type" = "[site.type]",
			"seed" = seed,
			"done" = FALSE,
			"status" = "pending",
		)
		sites += site
		entries += list(entry)
		tg_pending_surveys[site] = entry
		RegisterSignal(site, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(tg_on_planet_finished))

	var/wave_start_ms = rustg_time_milliseconds("load_window")
	var/hits0 = SSrd_ruin_builder?.live_hits || 0
	var/misses0 = SSrd_ruin_builder?.live_misses || 0
	var/ref0 = SSrd_ruin_builder?.live_refusals || 0
	var/aborts0 = SSrd_ruin_builder?.live_aborts || 0
	if(is_solo_wp244 && tg_record_wp244)
		wp244_reset_window()
		wp244_active = TRUE
	tg_mark_phase("loading", "wave_[wave_idx]", list("wave" = wave_idx, "count" = length(sites)))
	request_memory_sample("wave_[wave_idx]_start", tg_target_planet, wave_idx)

	// Fire all `count` ship-arrival charting requests in the EXACT SAME TICK (no sleep in loop).
	for(var/i in 1 to length(sites))
		var/obj/structure/overmap/planet/site = sites[i]
		var/list/entry = entries[i]
		var/obj/structure/overmap/ship/hull = tg_survey_ships[((i - 1) % length(tg_survey_ships)) + 1]
		if(get_turf(hull) == get_turf(site))
			var/turf/away = SSovermap.get_unused_overmap_square()
			if(away)
				hull.forceMove(away)
		hull.full_stop()
		entry["request_ms"] = rustg_time_milliseconds("load_window")
		entry["request_wt"] = world.time
		entry["request_unix_ms"] = rustg_formatted_timestamp("%s%3f")
		// Production ship-arrival entry point (planet.dm:1550 -> acting.request_site_load -> start_level_load).
		site.ship_act(null, hull)

	var/list/landed_done = list()
	var/wave_timeout_ms = tg_planet_timeout_sec * 1000 * max(1, count)
	var/deadline = wave_start_ms + wave_timeout_ms
	var/solo_dock_snapped = FALSE
	while(rustg_time_milliseconds("load_window") < deadline)
		var/all_done = TRUE
		for(var/i in 1 to length(sites))
			var/obj/structure/overmap/planet/site = sites[i]
			var/list/entry = entries[i]
			if(!entry["done"])
				all_done = FALSE
			else if(entry["status"] == "ready" && !landed_done[site])
				landed_done[site] = TRUE
				if(is_solo_wp244 && tg_record_wp244 && !solo_dock_snapped)
					solo_dock_snapped = TRUE
					tg_solo_dock_phases = tg_snapshot_wp244()
				tg_land_players_on(site, entry)
		if(all_done)
			break
		sleep(world.tick_lag)
		tg_periodic_census()

	// Finalize any timed-out entries.
	var/list/ready_sites = list()
	var/list/ready_entries = list()
	for(var/i in 1 to length(sites))
		var/obj/structure/overmap/planet/site = sites[i]
		var/list/entry = entries[i]
		UnregisterSignal(site, COMSIG_VOIDCREW_SITE_LOAD_FINISHED)
		tg_pending_surveys -= site
		if(!entry["done"])
			entry["status"] = "timeout"
			entry["ready_ms"] = null
			entry["ready_s"] = null
			entry["timeout_after_s"] = round((rustg_time_milliseconds("load_window") - entry["request_ms"]) / 1000, 0.01)
		else if(entry["status"] == "ready")
			if(!landed_done[site])
				landed_done[site] = TRUE
				if(is_solo_wp244 && tg_record_wp244 && !solo_dock_snapped)
					solo_dock_snapped = TRUE
					tg_solo_dock_phases = tg_snapshot_wp244()
				tg_land_players_on(site, entry)
			ready_sites += site
			ready_entries += list(entry)

	var/wave_done_ms = rustg_time_milliseconds("load_window")
	request_memory_sample("wave_[wave_idx]_ready", tg_target_planet, wave_idx)

	// Visiting window: landed players walk on the new planet(s) while deferred ruins finish.
	if(length(ready_sites))
		tg_mark_phase("visiting", "wave_[wave_idx]", list("ready_count" = length(ready_sites)))
		var/visit_end_ms = rustg_time_milliseconds("load_window") + tg_visit_sec * 1000
		var/drain_cap_ms = rustg_time_milliseconds("load_window") + max(tg_visit_sec, 180) * 1000
		while(rustg_time_milliseconds("load_window") < drain_cap_ms)
			var/any_deferred = FALSE
			for(var/i in 1 to length(ready_sites))
				var/obj/structure/overmap/planet/site = ready_sites[i]
				var/list/entry = ready_entries[i]
				if(site.rd_build)
					any_deferred = TRUE
				else if(isnull(entry["full_ready_s"]))
					var/fms = rustg_time_milliseconds("load_window") - entry["request_ms"]
					entry["full_ready_ms"] = round(fms, 0.1)
					entry["full_ready_s"] = round(fms / 1000, 0.01)
					entry["stamped_at_full"] = site.rd_stamped_ruins
			if(rustg_time_milliseconds("load_window") >= visit_end_ms && !any_deferred)
				break
			sleep(world.tick_lag)
			tg_periodic_census()
		// Stamp final full_ready_s for any that finished right at the boundary.
		for(var/i in 1 to length(ready_sites))
			var/obj/structure/overmap/planet/site = ready_sites[i]
			var/list/entry = ready_entries[i]
			if(!site.rd_build && isnull(entry["full_ready_s"]))
				var/fms = rustg_time_milliseconds("load_window") - entry["request_ms"]
				entry["full_ready_ms"] = round(fms, 0.1)
				entry["full_ready_s"] = round(fms / 1000, 0.01)
				entry["stamped_at_full"] = site.rd_stamped_ruins
	if(is_solo_wp244 && tg_record_wp244)
		tg_solo_full_phases = tg_snapshot_wp244()
		wp244_active = FALSE

	var/list/wrec = list(
		"wave" = wave_idx,
		"requested" = count,
		"ready_count" = length(ready_sites),
		"all_ready_s" = (length(ready_sites) == count) ? round((wave_done_ms - wave_start_ms) / 1000, 0.01) : null,
		"builder_delta" = list(
			"hits" = (SSrd_ruin_builder?.live_hits || 0) - hits0,
			"misses" = (SSrd_ruin_builder?.live_misses || 0) - misses0,
			"refusals" = (SSrd_ruin_builder?.live_refusals || 0) - ref0,
			"aborts" = (SSrd_ruin_builder?.live_aborts || 0) - aborts0,
		),
		"planets" = entries,
	)
	tg_wave_records += list(wrec)
	return list("record" = wrec, "ready_sites" = ready_sites, "ready_entries" = ready_entries)

/// Recall players from `old_site` and start its abandonment unload IN THE SAME TICK
/// as charting 1 fresh target planet `new_site`, measuring overlapped load + unload cost.
/datum/controller/subsystem/rustdream_bench/proc/tg_run_overlap_wave(obj/structure/overmap/planet/old_site, list/old_entry, wanted_type)
	tg_recall_players_from(old_site, old_entry)
	var/seed = tg_next_seed()
	var/obj/structure/overmap/planet/new_site = tg_spawn_target_contact(wanted_type, seed, list(old_site))
	if(!new_site)
		return null
	tg_planet_seq++
	var/pid = "overlap_p1_[tg_planet_seq]"
	var/list/new_entry = list(
		"id" = pid,
		"wave" = "overlap",
		"wave_size" = 1,
		"index" = 1,
		"type" = "[new_site.type]",
		"seed" = seed,
		"done" = FALSE,
		"status" = "pending",
	)
	tg_pending_surveys[new_site] = new_entry
	RegisterSignal(new_site, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(tg_on_planet_finished))

	var/obj/structure/overmap/ship/hull = tg_survey_ships[1]
	if(get_turf(hull) == get_turf(new_site))
		var/turf/away = SSovermap.get_unused_overmap_square()
		if(away)
			hull.forceMove(away)
	hull.full_stop()

	tg_mark_phase("overlap", "load_plus_unload", list("unloading_id" = old_entry["id"], "loading_id" = pid))
	// Trigger BOTH in the same tick: old_site abandonment unload + new_site ship-arrival chart!
	var/list/urec = tg_unload_planet(old_site, old_entry["id"], "overlap_unload", FALSE, FALSE)
	new_entry["request_ms"] = rustg_time_milliseconds("load_window")
	new_entry["request_wt"] = world.time
	new_entry["request_unix_ms"] = rustg_formatted_timestamp("%s%3f")
	new_site.ship_act(null, hull)

	var/deadline = rustg_time_milliseconds("load_window") + tg_planet_timeout_sec * 2000
	var/unload_finished = FALSE
	var/landed_new = FALSE
	while(rustg_time_milliseconds("load_window") < deadline)
		if(!unload_finished && !old_site.loaded && !old_site.footprint && !old_site.unloading && !old_site.despawn_timer_id)
			unload_finished = TRUE
			var/u_end = rustg_time_milliseconds("load_window")
			urec["end_ms"] = u_end
			urec["end_unix_ms"] = rustg_formatted_timestamp("%s%3f")
			urec["unload_ms"] = round(u_end - urec["start_ms"], 0.1)
			urec["unload_s"] = round((u_end - urec["start_ms"]) / 1000, 0.01)
			urec["ok"] = TRUE
			tg_unload_records += list(urec)
			busy_mark("tg_unload_end", list("id" = old_entry["id"], "label" = "overlap_unload", "ok" = TRUE, "unload_s" = urec["unload_s"], "unix_ms" = urec["end_unix_ms"]))
		if(new_entry["done"] && new_entry["status"] == "ready" && !landed_new)
			landed_new = TRUE
			tg_land_players_on(new_site, new_entry)
		if(unload_finished && new_entry["done"])
			break
		sleep(world.tick_lag)
		tg_periodic_census()

	UnregisterSignal(new_site, COMSIG_VOIDCREW_SITE_LOAD_FINISHED)
	tg_pending_surveys -= new_site
	if(!unload_finished)
		urec["ok"] = FALSE
		urec["unload_s"] = round((rustg_time_milliseconds("load_window") - urec["start_ms"]) / 1000, 0.01)
		urec["blocker"] = old_site.get_interior_release_blocker()
		tg_unload_records += list(urec)
	if(!new_entry["done"])
		new_entry["status"] = "timeout"

	tg_overlap_record = list("load" = new_entry, "unload" = urec)

	// Brief visit on new_site then clean final unload so quiet_end has no active planet.
	if(new_entry["status"] == "ready")
		tg_mark_phase("visiting", "overlap")
		var/wait_end = rustg_time_milliseconds("load_window") + min(tg_visit_sec, 30) * 1000
		var/drain_cap = rustg_time_milliseconds("load_window") + 150000
		while(rustg_time_milliseconds("load_window") < drain_cap)
			if(!new_site.rd_build && isnull(new_entry["full_ready_s"]))
				var/fms = rustg_time_milliseconds("load_window") - new_entry["request_ms"]
				new_entry["full_ready_ms"] = round(fms, 0.1)
				new_entry["full_ready_s"] = round(fms / 1000, 0.01)
				new_entry["stamped_at_full"] = new_site.rd_stamped_ruins
			if(rustg_time_milliseconds("load_window") >= wait_end && !new_site.rd_build)
				break
			sleep(world.tick_lag)
			tg_periodic_census()
		if(!new_site.rd_build && isnull(new_entry["full_ready_s"]))
			var/fms = rustg_time_milliseconds("load_window") - new_entry["request_ms"]
			new_entry["full_ready_ms"] = round(fms, 0.1)
			new_entry["full_ready_s"] = round(fms / 1000, 0.01)
			new_entry["stamped_at_full"] = new_site.rd_stamped_ruins
		tg_recall_players_from(new_site, new_entry)
		tg_mark_phase("unloading", "unload_overlap_final")
		tg_unload_planet(new_site, new_entry["id"], "unload_overlap_final", FALSE, TRUE)
	return tg_overlap_record

// ---------------------------------------------------------------------------
// Real DreamSeeker client (player load_players + 1) hooks for the second run
// ---------------------------------------------------------------------------
/datum/controller/subsystem/rustdream_bench/proc/tg_real_player()
	var/real_slot = load_players + 1
	for(var/client/player as anything in GLOB.clients)
		if(player?.rd_load_slot == real_slot)
			return player
	return null

/datum/controller/subsystem/rustdream_bench/proc/tg_real_mark(label, list/detail)
	busy_mark("session_[label]", detail)
	var/client/player = tg_real_player()
	if(player)
		player << output("RD_MARK [label] [world.time]", "rdmark")

/datum/controller/subsystem/rustdream_bench/proc/tg_real_step(client/player, step)
	set waitfor = FALSE
	if(tg_real_ended)
		return
	if(tg_real_busy)
		tg_real_mark("[step]_failed", list("reason" = "step [tg_real_busy] still running"))
		return
	tg_real_busy = step
	tg_real_busy_since = rustg_time_milliseconds("load_window")
	var/res = tg_real_do(player, step)
	tg_real_busy = null
	if(res == TRUE)
		tg_real_mark(step)
	else
		tg_real_error = "Real client step [step] failed: [res]"
		tg_real_mark("[step]_failed", list("reason" = "[res]"))

/datum/controller/subsystem/rustdream_bench/proc/tg_real_do(client/player, step)
	var/mob/living/carbon/human/body = player.mob
	if(step == "join")
		var/mob/dead/new_player/lobby = player.mob
		if(!istype(lobby))
			return "not in lobby"
		var/datum/job/job = SSjob.get_job_type(/datum/job/assistant)
		tg_real_ship.job_slots[job]++
		if(!lobby.AttemptSpawnOnShip(job, tg_real_ship))
			return "failed latejoin on Phalanx"
		body = player.mob
		if(!istype(body))
			return "no human body"
		body.add_traits(list(TRAIT_GODMODE, TRAIT_NODEATH), "connected_round")
		var/obj/machinery/cryopod/pod = body.loc
		if(istype(pod))
			pod.open_machine()
			player.rd_load_home = pod
		player.rd_load_seated = TRUE
		return TRUE
	if(!istype(body) || !player.rd_load_seated)
		return "player 61 not seated"
	switch(step)
		if("close_popups")
			GLOB.tutorial_checklist_hidden |= player.ckey
			var/datum/tgui/ui = SStgui.get_open_ui(body, GLOB.tutorial_checklist)
			ui?.close()
			return TRUE
		if("hallway")
			session_ship = tg_real_ship
			var/turf/lane = session_walk_lane()
			if(!lane)
				return "no clear hallway in Phalanx"
			body.forceMove(lane)
			body.setDir(EAST)
			return TRUE
		if("world_info")
			busy_mark("session_world_info", list("maxx" = world.maxx, "maxy" = world.maxy, "maxz" = world.maxz, "x" = body.x, "y" = body.y, "z" = body.z))
			return TRUE
		if("start_wave_1")
			INVOKE_ASYNC(src, PROC_REF(tg_real_run_wave), 1, 1)
			return TRUE
		if("start_wave_2")
			INVOKE_ASYNC(src, PROC_REF(tg_real_run_wave), 2, 2)
			return TRUE
		if("end")
			tg_real_ended = TRUE
			return TRUE
	return "unknown step [step]"

/datum/controller/subsystem/rustdream_bench/proc/tg_real_run_wave(wave_idx, count)
	var/wanted_type = tg_resolve_planet_type(tg_target_planet)
	var/list/res = tg_execute_wave(wave_idx, count, wanted_type, wave_idx == 1)
	var/list/ready_sites = res["ready_sites"]
	var/list/ready_entries = res["ready_entries"]
	tg_real_mark("wave_[wave_idx]_ready", list("ready_count" = length(ready_sites)))
	for(var/i in 1 to length(ready_sites))
		tg_recall_players_from(ready_sites[i], ready_entries[i])
	if(length(ready_sites))
		tg_mark_phase("unloading", "unload_[wave_idx]")
		for(var/i in 1 to length(ready_sites))
			tg_unload_planet(ready_sites[i], ready_entries[i]["id"], "unload_w[wave_idx]_[i]", wave_idx == 1 && i == 1, TRUE)
	tg_mark_phase("quiet", "between_waves")
	tg_real_mark("wave_[wave_idx]_done", list("ready_count" = length(ready_sites)))

// ---------------------------------------------------------------------------
// Main target_goal entrypoint (zero try/catch!)
// ---------------------------------------------------------------------------
/datum/controller/subsystem/rustdream_bench/proc/run_target_goal()
	tg_register_extra_planets()
	var/list/init_times = collect_subsystem_init_times()
	var/list/report = list(
		"mode" = "target_goal",
		"run_id" = run_id,
		"seed" = base_seed,
		"target_planet" = tg_target_planet,
		"subsystem_init_total_ms" = subsystem_init_total_ms(init_times),
		"native_lighting" = !!SSlighting.rd_native,
		"tick_lag" = world.tick_lag,
		"log_directory" = GLOB.log_directory,
		"boot_runtimes" = GLOB.total_runtimes,
		"expected_players" = load_players,
		"real_client" = tg_real_client,
		"complete" = FALSE,
	)
	busy_marks = list()
	busy_seeds = list()
	load_actions = list()
	load_movers = list()
	load_camps = list()
	loaded_awake = list()
	load_seats = list()
	load_homes = list()
	load_tick_wall = list()
	tg_tick_buffer = list()
	tg_pending_surveys = list()
	tg_home_turf = list()
	tg_home_group = list()
	tg_cur_group = list()
	tg_resident_slots = list()
	tg_landed_site_by_slot = list()
	tg_wave_records = list()
	tg_unload_records = list()
	tg_overlap_record = null
	tg_solo_dock_phases = null
	tg_solo_full_phases = null
	tg_solo_unload_phases = null
	tg_dropped_players_max = 0
	tg_seed_index = 0
	tg_planet_seq = 0

	rustg_time_reset("bench_build")
	rustg_time_reset("busy_round")
	rustg_time_reset("load_window")
	fdel("[out_dir]/ticks.ndjson")
	fdel("[out_dir]/marks.ndjson")

	var/wanted_type = tg_resolve_planet_type(tg_target_planet)
	if(!wanted_type)
		report["error"] = "Unknown target_planet '[tg_target_planet]'"
		tg_finish_report(report)
		return

	var/obj/structure/overmap/planet/p_path = wanted_type
	var/datum/overmap/planet/om_type = initial(p_path.planet)
	var/datum/planet/tmpl_type = initial(om_type.planet_template)
	var/tmpl_size = initial(tmpl_type.planet_size)
	var/tmpl_levels = max(1, initial(tmpl_type.planet_levels) || 1)
	report["target_planet_type"] = "[wanted_type]"
	report["target_template_type"] = "[tmpl_type]"
	report["target_planet_size"] = tmpl_size
	report["target_planet_levels"] = tmpl_levels
	if(tg_target_size > 0 && tmpl_size != tg_target_size)
		report["error"] = "Target planet [tg_target_planet] size [tmpl_size] != configured target_planet_size [tg_target_size]"
		tg_finish_report(report)
		return
	if(tmpl_size == PLANET_LARGE_SIZE && !SSmapping.rd_original_maxx)
		if(!SSmapping.rd_enable_large_planet())
			report["error"] = "Could not enable large planet support for [tg_target_planet]"
			tg_finish_report(report)
			return

	// 1. Prepare crew ships (Phalanx + Goon + 3rd survey hull) and player outpost.
	rand_seed(base_seed)
	var/obj/structure/overmap/ship/phalanx = SSovermap.initial_ship
	if(!findtext(phalanx?.name, "Phalanx"))
		phalanx = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/phalanx)
	var/obj/structure/overmap/ship/goon = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/goon)
	var/obj/structure/overmap/ship/survey3 = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/goon)
	if(!phalanx?.shuttle || !goon?.shuttle || !survey3?.shuttle)
		report["error"] = "Failed to create required crew/survey ships"
		tg_finish_report(report)
		return
	tg_real_ship = phalanx
	session_ship = phalanx
	tg_survey_ships = list(phalanx, goon, survey3)
	schedule_ships = list(phalanx, goon, survey3)
	report["ships"] = list(busy_ship(phalanx), busy_ship(goon))

	// Reserve Phalanx's east-west walk hallway if a real DreamSeeker will walk there.
	tg_real_hallway_reserved = list()
	if(tg_real_client)
		var/turf/lane = session_walk_lane()
		if(lane)
			var/turf/cur = lane
			for(var/step_i in 1 to 20)
				if(!cur)
					break
				for(var/turf/t as anything in RANGE_TURFS(1, cur))
					tg_real_hallway_reserved[t] = TRUE
				cur = get_step(cur, EAST)

	var/want_ship_players = tg_ship_players > 0 ? tg_ship_players : (load_players == 60 ? 20 : max(1, round(load_players / 3)))
	want_ship_players = min(want_ship_players, load_players)
	var/list/ship_pads = list()
	var/list/phalanx_spots = tg_find_ship_spots(phalanx, 8, tg_real_hallway_reserved)
	for(var/turf/t as anything in phalanx_spots)
		ship_pads += list(list("turf" = t, "ship" = phalanx, "name" = phalanx.name))
	var/list/goon_spots = tg_find_ship_spots(goon, 8, null)
	for(var/turf/t as anything in goon_spots)
		ship_pads += list(list("turf" = t, "ship" = goon, "name" = goon.name))

	// Build a player outpost courtyard for the remaining ship/outpost players (and real outpost load).
	var/outpost_ok = FALSE
	var/turf/outpost_marker = SSovermap.get_unused_overmap_square()
	if(outpost_marker)
		var/obj/structure/overmap/dynamic/player_outpost/home = new(outpost_marker)
		home.shell_template = new /datum/map_template/player_outpost/clean
		home.founder_ckey = "benchmark"
		if(home.load_level())
			var/turf/op_origin = locate(home.build_bounds[1] + 2, home.build_bounds[2] + 2, home.upgrade_level_z())
			if(op_origin && op_origin.x + 24 <= world.maxx && op_origin.y + 13 <= world.maxy)
				var/list/cy = tg_build_courtyard("outpost", op_origin, FALSE)
				for(var/turf/t as anything in cy["pads"])
					ship_pads += list(list("turf" = t, "ship" = phalanx, "name" = "Outpost"))
				outpost_ok = TRUE
	report["outpost_loaded"] = outpost_ok
	if(length(ship_pads) < want_ship_players)
		var/list/extra_spots = tg_find_ship_spots(survey3, want_ship_players - length(ship_pads), null)
		for(var/turf/t as anything in extra_spots)
			ship_pads += list(list("turf" = t, "ship" = survey3, "name" = survey3.name))

	// 2. Load ordinary resident planets (default: lava, ice, jungle, wasteland) before measuring starts.
	var/list/residents = list()
	var/list/resident_pad_pools = list()
	report["residents"] = list()
	for(var/key in tg_resident_planets)
		var/rseed = base_seed + 1 + length(residents)
		var/obj/structure/overmap/planet/site = busy_contact(key, rseed)
		if(!site)
			report["error"] = "Missing resident contact [key]"
			tg_finish_report(report)
			return
		site.preserve_level = TRUE
		rand_seed(rseed)
		var/lerr = site.load_level()
		if(lerr || !site.loaded || !site.footprint)
			report["error"] = "Resident [key] failed to load: [lerr]"
			tg_finish_report(report)
			return
		var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[site.planet_key]
		if(tracker && !tracker.populated)
			SSplanet_mobs.spawn_planet_mobs(tracker)
		var/awake = live_resident_mobs(site, TRUE)
		var/datum/map_footprint/deck = site.footprint
		var/turf/camp_origin = locate(deck.low_x + 5, deck.low_y + 5, deck.z_value)
		var/list/cy = tg_build_courtyard("resident_[key]", camp_origin, TRUE)
		residents += site
		resident_pad_pools += list(list("key" = key, "site" = site, "pads" = cy["pads"], "next" = 1))
		var/list/rrec = list("key" = key, "seed" = rseed, "slot" = deck.slot_index, "z" = deck.z_value, "managed" = tracker?.spawned_count, "awake" = awake)
		report["residents"] += list(rrec)
		busy_mark("resident", rrec)

	// 3. Signal load-client to join `load_players` scripted clients, and seat each on a disjoint 3x3 walking square.
	rustg_file_write("ready", "[out_dir]/load_ready.txt")
	busy_mark("load_ready")
	rustg_time_reset("load_join")
	var/list/seated = list()
	var/next_join_status = 15000
	var/ship_pad_idx = 0
	var/res_pool_idx = 0
	while(length(seated) < load_players)
		for(var/client/player as anything in GLOB.clients.Copy())
			var/slot = player.rd_load_slot
			if(!slot || slot > load_players || !player.fully_created || !isnewplayer(player.mob) || player.rd_load_seated)
				continue
			if(seated["[slot]"])
				continue
			var/is_ship_slot = slot <= want_ship_players && ship_pad_idx < length(ship_pads)
			var/obj/structure/overmap/ship/spawn_hull = phalanx
			var/turf/dest_turf
			var/group_name = "resident"
			var/loc_label = ""
			if(is_ship_slot)
				ship_pad_idx++
				var/list/pad_info = ship_pads[ship_pad_idx]
				spawn_hull = pad_info["ship"]
				dest_turf = pad_info["turf"]
				group_name = "ship"
				loc_label = pad_info["name"]
			else
				var/tries = 0
				while(tries < length(resident_pad_pools))
					res_pool_idx = (res_pool_idx % length(resident_pad_pools)) + 1
					var/list/pool = resident_pad_pools[res_pool_idx]
					var/pidx = pool["next"]
					if(pidx <= length(pool["pads"]))
						dest_turf = pool["pads"][pidx]
						pool["next"] = pidx + 1
						loc_label = "resident_[pool["key"]]"
						break
					tries++
				spawn_hull = (slot % 2) ? phalanx : goon
			if(!dest_turf)
				report["error"] = "Ran out of disjoint walking pads at slot [slot]"
				tg_finish_report(report)
				return
			var/mob/dead/new_player/lobby = player.mob
			var/datum/job/job = SSjob.get_job_type(/datum/job/assistant)
			spawn_hull.job_slots[job]++
			if(!lobby.AttemptSpawnOnShip(job, spawn_hull))
				report["error"] = "Crew slot [slot] failed latejoin on [spawn_hull]"
				tg_finish_report(report)
				return
			var/mob/living/carbon/human/body = player.mob
			if(!istype(body) || body.client != player || !body.hud_used)
				report["error"] = "Crew slot [slot] lacks human or HUD after latejoin"
				tg_finish_report(report)
				return
			body.add_traits(list(TRAIT_GODMODE, TRAIT_NODEATH), "connected_round")
			RegisterSignal(body, COMSIG_LIVING_DEATH, PROC_REF(connected_crew_death))
			var/obj/machinery/cryopod/pod = body.loc
			if(istype(pod))
				pod.open_machine()
				player.rd_load_home = pod
			body.forceMove(dest_turf)
			body.setDir(EAST)
			load_seats["[slot]"] = body
			load_homes["[slot]"] = player.rd_load_home
			tg_home_turf["[slot]"] = dest_turf
			tg_home_group["[slot]"] = group_name
			if(group_name == "resident")
				tg_resident_slots += "[slot]"
			player.rd_load_seated = TRUE
			RegisterSignal(body, COMSIG_MOB_CLIENT_MOVED, PROC_REF(connected_moved))
			seated["[slot]"] = TRUE
			tg_mark_slot_group(slot, group_name, loc_label, dest_turf.z)
			busy_mark("crew", list("slot" = slot, "group" = group_name, "site" = loc_label, "z" = dest_turf.z))
		var/join_ms = rustg_time_milliseconds("load_join")
		if(join_ms >= next_join_status)
			busy_mark("join_status", list("seated" = length(seated), "target" = load_players, "clients" = length(GLOB.clients)))
			next_join_status = join_ms + 15000
		if(join_ms >= load_join_timeout * 1000)
			report["error"] = "Only [length(seated)]/[load_players] scripted players seated within [load_join_timeout]s"
			tg_finish_report(report)
			return
		if(length(seated) < load_players)
			sleep(world.tick_lag)

	for(var/obj/effect/abstract/rd_loaded_site/camp as anything in load_camps)
		camp.start_load()

	// Brief settle after seating all players before clock starts so latejoin cryo/spawn settle finishes.
	sleep(8 SECONDS)

	var/run_runtimes_start = GLOB.total_runtimes
	report["setup_runtimes"] = run_runtimes_start - report["boot_runtimes"]
	report["players_seated"] = length(seated)
	report["ship_players"] = ship_pad_idx
	report["resident_players"] = length(tg_resident_slots)

	meter_all_plans = TRUE
	landing_subsystem_ms = list()
	connected_active = TRUE
	tg_active = TRUE
	tick_monitor_active = TRUE
	rustg_time_reset("bench_tick_wall")
	rustg_time_reset("load_window")
	tg_last_tick_flush_ms = 0
	tg_next_sample_ms = 30000
	rustg_file_write("started", "[out_dir]/load_started.txt")
	busy_mark("load_started", list("seated" = length(seated), "unix_ms" = rustg_formatted_timestamp("%s%3f")))
	request_memory_sample("load_started", tg_target_planet, 0)

	spawn(0)
		connected_site_work()

	// 4A. Real-client driven path (second, separate run: player 61 drives waves 1 and 2 via rdsession).
	if(tg_real_client)
		tg_mark_phase("quiet", "real_client_wait")
		var/limit_ms = load_seconds * 1000
		while(!tg_real_ended)
			sleep(world.tick_lag)
			tg_periodic_census()
			var/client/rplayer = tg_real_player()
			if(rplayer && rplayer != tg_real_seen && rplayer.fully_created)
				tg_real_seen = rplayer
				tg_real_mark("lobby", list("mob" = "[rplayer.mob?.type]"))
			if(tg_real_error)
				report["error"] = tg_real_error
				break
			if(rustg_time_milliseconds("load_window") >= limit_ms)
				report["error"] = "Real-client session reached load_seconds limit ([load_seconds]s)"
				break
	else
		// 4B. Standard fully scripted run.
		// Phase 1: Quiet reference stretch.
		tg_mark_phase("quiet", "quiet_start")
		tg_sleep_phase(tg_quiet_start_sec)

		// Phase 2..4: Waves (default: 1 alone, 2 in same tick, 3 in same tick).
		var/obj/structure/overmap/planet/kept_for_overlap
		var/list/kept_entry
		var/solo_failed = FALSE
		for(var/w_idx in 1 to length(tg_waves))
			if(solo_failed && tg_stop_on_solo_failure)
				break
			var/w_count = round(text2num("[tg_waves[w_idx]]"))
			if(w_count <= 0)
				continue
			var/list/wres = tg_execute_wave(w_idx, w_count, wanted_type, w_idx == 1 && w_count == 1)
			var/list/ready_sites = wres["ready_sites"]
			var/list/ready_entries = wres["ready_entries"]
			if(w_idx == 1 && length(ready_sites) == 0)
				solo_failed = TRUE
			var/is_last_wave = (w_idx == length(tg_waves)) || (solo_failed && tg_stop_on_solo_failure)
			var/keep_one = is_last_wave && tg_include_overlap && length(ready_sites) >= 1
			for(var/i in 1 to length(ready_sites))
				if(keep_one && i == length(ready_sites))
					kept_for_overlap = ready_sites[i]
					kept_entry = ready_entries[i]
					continue
				tg_recall_players_from(ready_sites[i], ready_entries[i])
			var/to_unload = length(ready_sites) - (keep_one ? 1 : 0)
			if(to_unload > 0)
				tg_mark_phase("unloading", "unload_wave_[w_idx]", list("count" = to_unload))
				for(var/i in 1 to to_unload)
					var/is_solo_unload = (w_idx == 1 && i == 1)
					tg_unload_planet(ready_sites[i], ready_entries[i]["id"], "unload_w[w_idx]_[i]", is_solo_unload, TRUE)
				request_memory_sample("unload_wave_[w_idx]_done", tg_target_planet, w_idx)
			if(!is_last_wave && tg_wave_gap_sec > 0)
				tg_mark_phase("quiet", "gap_after_wave_[w_idx]")
				tg_sleep_phase(tg_wave_gap_sec)

		// Overlap wave: unload kept planet via abandonment while charting 1 fresh planet in the same tick.
		if(kept_for_overlap && tg_include_overlap)
			tg_run_overlap_wave(kept_for_overlap, kept_entry, wanted_type)
			request_memory_sample("overlap_done", tg_target_planet, 99)
		else if(kept_for_overlap)
			tg_recall_players_from(kept_for_overlap, kept_entry)
			tg_mark_phase("unloading", "unload_kept")
			tg_unload_planet(kept_for_overlap, kept_entry["id"], "unload_kept", FALSE, TRUE)

		// Final quiet stretch.
		tg_mark_phase("quiet", "quiet_end")
		tg_sleep_phase(tg_quiet_end_sec)

	tg_mark_phase("done", "complete")
	tg_flush_ticks()
	tg_active = FALSE
	connected_active = FALSE
	tick_monitor_active = FALSE
	meter_all_plans = FALSE
	landing_subsystem_ms = null

	report["complete"] = !report["error"]
	report["elapsed_ms"] = round(rustg_time_milliseconds("load_window"), 0.1)
	report["runtimes"] = GLOB.total_runtimes - run_runtimes_start
	report["runtimes_total"] = GLOB.total_runtimes
	report["players_dropped_max"] = tg_dropped_players_max
	report["actions"] = load_actions
	report["moves_by_slot"] = load_movers
	report["waves"] = tg_wave_records
	report["unloads"] = tg_unload_records
	report["overlap"] = tg_overlap_record
	report["solo_dock_phases"] = tg_solo_dock_phases
	report["solo_full_phases"] = tg_solo_full_phases
	report["solo_unload_phases"] = tg_solo_unload_phases
	report["ruin_builder"] = !!rd_ruin_builder_enabled()
	if(SSrd_ruin_builder)
		report["builder_live"] = list(
			"hits" = SSrd_ruin_builder.live_hits,
			"misses" = SSrd_ruin_builder.live_misses,
			"refusals" = SSrd_ruin_builder.live_refusals,
			"aborts" = SSrd_ruin_builder.live_aborts,
			"max_slice_ms" = round(SSrd_ruin_builder.live_max_slice_ms, 0.01),
			"total_install_ms" = round(SSrd_ruin_builder.live_total_install_ms, 0.01),
			"last_refusals" = SSrd_ruin_builder.last_refusals,
		)
	report["builder_pool_end"] = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null
	tg_finish_report(report)

/datum/controller/subsystem/rustdream_bench/proc/tg_finish_report(list/report)
	tg_flush_ticks()
	rustg_file_write(json_encode(report), "[out_dir]/dm_summary.json")
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("finished", "[out_dir]/load_finished.txt")
	rustg_time_reset("load_drain")
	while(load_players && rustg_time_milliseconds("load_drain") < 8000 && !rustg_file_exists("[out_dir]/load_drained.txt"))
		sleep(world.tick_lag)
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()
#endif
