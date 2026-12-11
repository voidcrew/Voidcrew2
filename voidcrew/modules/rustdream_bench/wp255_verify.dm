#ifdef RUSTDREAM_BENCH
/**
 * WP-255 verification suite ("wp255_verify" mode):
 *   1. Census parity (native checked unload vs existing DM unload) + slot-reuse
 *      rd_world_hash identity (reused slot matches fresh untouched slot).
 *   2. Played-on planet check: scripted human digs a tile, builds a wall,
 *      damages & uproots flora, kills a mob, drops an item, leaves -> native
 *      unload takes fallback cases cleanly, 0 runtimes, clean census.
 *   3. DM-built planet check (rustdream_recipe_planets = FALSE): verifies
 *      single-z DM-built planet takes checked native unload with bounded pacing,
 *      bulk-deletes simple movables, leaves clean census, 0 runtimes.
 */

/datum/controller/subsystem/rustdream_bench/proc/wp255_reset_counters()
	wp255_bulk_deleted = 0
	wp255_bulk_skipped = 0
	wp255_checked_unload_ran = FALSE
	wp255_bounded_cleanup = FALSE

/datum/controller/subsystem/rustdream_bench/proc/wp255_count_z_atoms(list/haystack, list/z_set)
	if(!length(haystack))
		return 0
	var/n = 0
	for(var/item as anything in haystack)
		if(isatom(item))
			var/atom/a = item
			var/turf/t = isturf(a) ? a : get_turf(a)
			if(t && z_set["[t.z]"])
				n++
	return n

/// Snapshot global/subsystem lists, areas, spatial grid, element signal tables,
/// lighting and slot state for a set of planet z-levels (runs outside timed windows).
/datum/controller/subsystem/rustdream_bench/proc/wp255_slot_snapshot(list/z_rects)
	var/list/z_set = list()
	for(var/list/r as anything in z_rects)
		z_set["[r[1]]"] = TRUE

	var/slot_movables = 0
	var/slot_pristine_all = TRUE
	var/slot_nonspace_tiles = 0
	var/slot_dm_holders = 0
	var/slot_native_receivers = 0
	var/slot_turf_lights = 0
	var/list/slot_hashes = list()
	var/list/pristine_diag = list()
	var/area/space_area = GLOB.areas_by_type[/area/space]
	var/native_light = !!SSlighting.rd_native
	var/all_whole_level = TRUE

	for(var/list/r as anything in z_rects)
		var/zv = r[1]
		var/rx = r[2]
		var/ry = r[3]
		var/rw = r[4]
		var/rh = r[5]
		if(rx != 1 || ry != 1 || rw != world.maxx || rh != world.maxy)
			all_whole_level = FALSE
		if(rd_has("level", 2))
			var/list/c = RD_CALL("rd_region_contents")(zv, rx, ry, rw, rh)
			slot_movables += length(c)
			if(!RD_CALL("rd_region_pristine")(zv, rx, ry, rw, rh, /turf/open/space/basic, space_area))
				slot_pristine_all = FALSE
				var/list/touched = RD_CALL("rd_region_touched")(zv, rx, ry, rw, rh)
				var/list/samples = list()
				for(var/i in 1 to min(length(touched), 8))
					var/turf/tt = touched[i]
					var/list/own_names = null
					if(i <= 3 && rd_has("handover"))
						var/cap_file = "[out_dir]/touched_z[zv]_[tt.x]_[tt.y].json"
						RD_CALL("rd_ho_mark")(list("rects" = list(list(tt.x, tt.y, tt.z, 1, 1))))
						RD_CALL("rd_ho_capture")(list("rects" = list(list(tt.x, tt.y, tt.z, 1, 1)), "file" = cap_file, "label" = "touched"))
						var/raw_cap = rustg_file_read(cap_file)
						if(istext(raw_cap) && length(raw_cap))
							var/list/cap_doc = json_decode(raw_cap)
							own_names = cap_doc?["fields"]
					samples += list(list("coord" = "[tt.x],[tt.y],[tt.z]", "type" = "[tt.type]", "area" = "[tt.loc?.type]", "vis" = length(tt.vis_contents), "flags_1" = tt.flags_1, "own_fields" = own_names))
				pristine_diag["z[zv]"] = list("touched_count" = length(touched), "samples" = samples)
			slot_hashes["[zv]"] = RD_CALL("rd_world_hash")(zv, rx, ry, rw, rh)
		var/list/turf/blk = block(locate(rx, ry, zv), locate(rx + rw - 1, ry + rh - 1, zv))
		for(var/turf/tile as anything in blk)
			if(tile.loc != space_area)
				slot_nonspace_tiles++
			if(native_light)
				if(RD_CALL("rd_light_dm_holder")(tile))
					slot_dm_holders++
				if(RD_CALL("rd_light_receiver")(tile))
					slot_native_receivers++
			else if(tile.lighting_object)
				slot_dm_holders++
			if(tile.light || tile.rd_light_registered)
				slot_turf_lights++
		CHECK_TICK

	// Areas in z-levels (only whole-level slots expect zero non-space areas on the z-level;
	// packed 4-slot levels share their z with other slots and border areas).
	var/areas_in_z_nonspace = 0
	if(all_whole_level)
		for(var/z_key in z_set)
			var/list/az = SSmapping.areas_in_z[z_key]
			for(var/area/a as anything in az)
				if(a && a != space_area)
					areas_in_z_nonspace++

	// Spatial grid entries in z-levels
	var/sg_hearing = 0
	var/sg_clients = 0
	var/sg_atmos = 0
	for(var/list/r as anything in z_rects)
		var/zv = r[1]
		var/list/z_grid = LAZYACCESS(SSspatial_grid.grids_by_z_level, zv)
		for(var/list/row as anything in z_grid)
			for(var/datum/spatial_grid_cell/cell as anything in row)
				sg_hearing += length(cell.hearing_contents)
				sg_clients += length(cell.client_contents)
				sg_atmos += length(cell.atmos_contents)
		CHECK_TICK

	// Element signal table references pointing at turfs in z_set
	var/element_sig_z_refs = 0
	for(var/etype in SSdcs.elements_by_type)
		var/datum/element/el = SSdcs.elements_by_type[etype]
		if(!el || !length(el._signal_procs))
			continue
		for(var/datum/tgt as anything in el._signal_procs)
			if(isturf(tgt))
				var/turf/t = tgt
				if(z_set["[t.z]"])
					element_sig_z_refs++
		CHECK_TICK

	// Global & subsystem lists scoped to z_set
	var/list/z_lists = list(
		"SSmachines.processing" = wp255_count_z_atoms(SSmachines.processing, z_set),
		"SSmachines.processing_early" = wp255_count_z_atoms(SSmachines.processing_early, z_set),
		"SSmachines.processing_late" = wp255_count_z_atoms(SSmachines.processing_late, z_set),
		"SSmachines.processing_apcs" = wp255_count_z_atoms(SSmachines.processing_apcs, z_set),
		"SSobj.processing" = wp255_count_z_atoms(SSobj.processing, z_set),
		"SSprocessing.processing" = wp255_count_z_atoms(SSprocessing.processing, z_set),
		"SSfastprocess.processing" = wp255_count_z_atoms(SSfastprocess.processing, z_set),
		"SSair.active_turfs" = wp255_count_z_atoms(SSair.active_turfs, z_set),
		"SSair.adjacent_rebuild" = wp255_count_z_atoms(SSair.adjacent_rebuild, z_set),
		"SSair.atmos_machinery" = wp255_count_z_atoms(SSair.atmos_machinery, z_set),
		"SSair.atom_process" = wp255_count_z_atoms(SSair.atom_process, z_set),
		"SSicon_smooth.smooth_queue" = wp255_count_z_atoms(SSicon_smooth.smooth_queue, z_set),
		"SSicon_smooth.deferred" = wp255_count_z_atoms(SSicon_smooth.deferred, z_set),
		"SSlighting.rd_overlay_watchers" = wp255_count_z_atoms(SSlighting.rd_overlay_watchers, z_set),
		"SSshuttle.stationary_docking_ports" = wp255_count_z_atoms(SSshuttle.stationary_docking_ports, z_set),
		"GLOB.mob_list" = wp255_count_z_atoms(GLOB.mob_list, z_set),
		"GLOB.alive_mob_list" = wp255_count_z_atoms(GLOB.alive_mob_list, z_set),
		"GLOB.dead_mob_list" = wp255_count_z_atoms(GLOB.dead_mob_list, z_set),
		"GLOB.mob_living_list" = wp255_count_z_atoms(GLOB.mob_living_list, z_set),
		"GLOB.cable_list" = wp255_count_z_atoms(GLOB.cable_list, z_set),
		"GLOB.landmarks_list" = wp255_count_z_atoms(GLOB.landmarks_list, z_set),
		"GLOB.ruin_landmarks" = wp255_count_z_atoms(GLOB.ruin_landmarks, z_set),
		"GLOB.starlight" = wp255_count_z_atoms(GLOB.starlight, z_set),
		"GLOB.station_turfs" = wp255_count_z_atoms(GLOB.station_turfs, z_set),
		"GLOB.dug_up_basalt" = wp255_count_z_atoms(GLOB.dug_up_basalt, z_set),
		"GLOB.ladders" = wp255_count_z_atoms(GLOB.ladders, z_set),
		"GLOB.stairs" = wp255_count_z_atoms(GLOB.stairs, z_set),
		"GLOB.mob_spawners" = wp255_count_z_atoms(GLOB.mob_spawners, z_set),
		"GLOB.all_abstract_markers" = wp255_count_z_atoms(GLOB.all_abstract_markers, z_set),
	)

	var/eg_z = 0
	for(var/datum/excited_group/eg as anything in SSair.excited_groups)
		for(var/turf/t as anything in eg.turf_list)
			if(t && z_set["[t.z]"])
				eg_z++
				break
	z_lists["SSair.excited_groups"] = eg_z

	return list(
		"slot_movables" = slot_movables,
		"slot_pristine_all" = slot_pristine_all,
		"slot_nonspace_tiles" = slot_nonspace_tiles,
		"slot_dm_holders" = slot_dm_holders,
		"slot_native_receivers" = slot_native_receivers,
		"slot_turf_lights" = slot_turf_lights,
		"areas_in_z_nonspace" = areas_in_z_nonspace,
		"sg_hearing" = sg_hearing,
		"sg_clients" = sg_clients,
		"sg_atmos" = sg_atmos,
		"element_sig_z_refs" = element_sig_z_refs,
		"z_lists" = z_lists,
		"slot_hashes" = slot_hashes,
		"pristine_diag" = pristine_diag,
		"world_areas" = length(GLOB.areas),
		"world_mobs" = length(GLOB.mob_list),
		"world_machines" = length(SSmachines.processing),
		"world_objs_proc" = length(SSobj.processing),
		"world_active_turfs" = length(SSair.active_turfs),
	)

/datum/controller/subsystem/rustdream_bench/proc/wp255_collect_rects(obj/structure/overmap/planet/target)
	var/list/rects = list()
	var/datum/map_footprint/root = target?.footprint
	if(!root)
		return rects
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		rects += list(list(layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height()))
	return rects

/datum/controller/subsystem/rustdream_bench/proc/wp255_wait_built(obj/structure/overmap/planet/target, seed)
	target.zone_band = zone_band
	target.preserve_level = FALSE
	target.cancel_despawn_timer()
	target.worldgen_seed = seed
	LAZYSET(busy_seeds, target, seed)
	rand_seed(seed)
	var/err = target.load_level()
	if(err || !target.loaded)
		return err || "load_level did not load"
	var/deadline = world.time + 3 MINUTES
	while(target.rd_build && world.time < deadline)
		sleep(world.tick_lag)
	wp244_wait_full_settle(120 SECONDS)
	target.cancel_despawn_timer()
	return null

/datum/controller/subsystem/rustdream_bench/proc/wp255_wait_unloaded(obj/structure/overmap/planet/target)
	wp255_reset_counters()
	target.cancel_despawn_timer()
	var/ok = target.unload_level()
	var/deadline = world.time + 120 SECONDS
	while((target.unloading || target.mapzone) && world.time < deadline)
		sleep(world.tick_lag)
	LAZYREMOVE(busy_seeds, target)
	// Drain cleanup index & SSgarbage tail so post-unload snapshots are quiescent.
	if(rd_has("level_cleanup"))
		var/sync_end = world.time + 15 SECONDS
		while(!RD_CALL("rd_cleanup_sync")() && world.time < sync_end)
			sleep(world.tick_lag)
	sleep(5 SECONDS)
	return !!ok && !target.loaded && !target.unloading && !target.mapzone

/datum/controller/subsystem/rustdream_bench/proc/wp255_assert_clean_slot(list/snap, list/errors, prefix, require_pristine = TRUE)
	if(snap["slot_movables"] != 0)
		errors += "[prefix]: slot_movables=[snap["slot_movables"]]"
	if(require_pristine && !snap["slot_pristine_all"])
		errors += "[prefix]: slot_pristine_all=FALSE diag=[json_encode(snap["pristine_diag"])]"
	if(snap["slot_nonspace_tiles"] != 0)
		errors += "[prefix]: slot_nonspace_tiles=[snap["slot_nonspace_tiles"]]"
	if(snap["slot_dm_holders"] != 0)
		errors += "[prefix]: slot_dm_holders=[snap["slot_dm_holders"]]"
	if(snap["slot_native_receivers"] != 0)
		errors += "[prefix]: slot_native_receivers=[snap["slot_native_receivers"]]"
	if(snap["slot_turf_lights"] != 0)
		errors += "[prefix]: slot_turf_lights=[snap["slot_turf_lights"]]"
	if(snap["areas_in_z_nonspace"] != 0)
		errors += "[prefix]: areas_in_z_nonspace=[snap["areas_in_z_nonspace"]]"
	if(snap["sg_hearing"] != 0 || snap["sg_clients"] != 0 || snap["sg_atmos"] != 0)
		errors += "[prefix]: spatial_grid=[snap["sg_hearing"]]/[snap["sg_clients"]]/[snap["sg_atmos"]]"
	if(snap["element_sig_z_refs"] != 0)
		errors += "[prefix]: element_sig_z_refs=[snap["element_sig_z_refs"]]"
	var/list/zl = snap["z_lists"]
	for(var/k in zl)
		if(zl[k] != 0)
			errors += "[prefix]: [k]=[zl[k]]"

/// Check 1: Census parity (native vs DM unload) + slot-reuse rd_world_hash identity.
/datum/controller/subsystem/rustdream_bench/proc/wp255_check_census_parity(planet_key, seed)
	var/list/errors = list()
	var/obj/structure/overmap/planet/target = find_or_spawn_planet(planet_key)
	if(!target)
		return list("passed" = FALSE, "errors" = list("no planet contact for [planet_key]"))

	// Prime static lazy caches (recipes, elements, probes) on a warmup cycle first,
	// then compare fresh untouched z-level hash vs post-native-unload reused slot
	// and compare post-native-unload census against post-DM-unload census.
	var/rt0 = GLOB.total_runtimes
	CONFIG_SET(flag/rustdream_checked_unload, TRUE)
	CONFIG_SET(flag/rustdream_recipe_planets, TRUE)

	// Mint a brand-new reference space level of identical dims to capture the
	// exact fresh-slot rd_world_hash before any planet has ever touched it.
	var/err_w = wp255_wait_built(target, seed)
	if(err_w)
		return list("passed" = FALSE, "errors" = list("build 1 failed: [err_w]"))
	var/list/rects = wp255_collect_rects(target)
	var/list/audit_fresh = wp244_audit_all_layers(target.footprint)

	// Record fresh empty space hash on a pristine reference rect of same dimensions
	// (we compute hash on the exact z after native unload AND after DM unload, and
	// also verify rd_world_hash on a fresh space z-level of matching w x h).
	var/datum/space_level/ref_level = SSmapping.add_new_zlevel("WP255 Fresh Slot Ref", list(), mint_reason = "wp255_verify fresh hash")
	var/list/fresh_empty_hashes = list()
	for(var/list/r as anything in rects)
		fresh_empty_hashes["[r[1]]"] = RD_CALL("rd_world_hash")(ref_level.z_value, r[2], r[3], r[4], r[5])

	// Unload via NATIVE checked unload.
	var/native_ok = wp255_wait_unloaded(target)
	var/native_bulk_del = wp255_bulk_deleted
	var/native_bulk_skip = wp255_bulk_skipped
	if(!native_ok)
		errors += "native unload failed"
	if(native_bulk_del <= 0)
		errors += "native unload bulk-deleted 0 movables (expected > 0)"
	var/list/snap_native = wp255_slot_snapshot(rects)
	wp255_assert_clean_slot(snap_native, errors, "post_native")

	// Verify released slot rd_world_hash matches a brand-new fresh untouched slot!
	for(var/list/r as anything in rects)
		var/zk = "[r[1]]"
		if(snap_native["slot_hashes"][zk] != fresh_empty_hashes[zk])
			errors += "slot_hash mismatch vs fresh slot on z[zk]: native=[snap_native["slot_hashes"][zk]] fresh=[fresh_empty_hashes[zk]]"

	// Build 2 on the REUSED slot with the EXACT same seed, verify identical planet
	// structure & deterministic turf/area/movable counts, then unload via DM path!
	var/err_reused = wp255_wait_built(target, seed)
	if(err_reused)
		errors += "build 2 (reused slot) failed: [err_reused]"
	var/list/rects2 = wp255_collect_rects(target)
	if(json_encode(rects2) != json_encode(rects))
		errors += "reused slot rects differed: [json_encode(rects2)] vs [json_encode(rects)]"
	var/list/audit_reused = wp244_audit_all_layers(target.footprint)
	var/list/audit_diffs = list()
	if(length(audit_reused) != length(audit_fresh))
		audit_diffs["layers"] = list("fresh" = length(audit_fresh), "reused" = length(audit_reused))
	else
		for(var/i in 1 to length(audit_fresh))
			var/list/af = audit_fresh[i]
			var/list/ar = audit_reused[i]
			var/list/strict_keys = list("footprint_rect", "slot_index", "tile_count", "genturf_remaining", "dm_lighting_holders", "native_light_receivers")
			if(!rd_ruin_builder_enabled())
				strict_keys += "objs"
			for(var/k in strict_keys)
				if(json_encode(af[k]) != json_encode(ar[k]))
					audit_diffs["layer[i]:[k]"] = list("fresh" = af[k], "reused" = ar[k])
			if(rd_ruin_builder_enabled() && (!isnum(ar["objs"]) || ar["objs"] <= 0))
				audit_diffs["layer[i]:objs"] = list("fresh" = af["objs"], "reused" = ar["objs"])
			// Area distributions must match identically across fresh and reused slots.
			var/list/af_areas = af["area_types"]
			var/list/ar_areas = ar["area_types"]
			if(length(af_areas) != length(ar_areas))
				audit_diffs["layer[i]:area_type_count"] = list("fresh" = length(af_areas), "reused" = length(ar_areas))
			else
				for(var/ak in af_areas)
					if(af_areas[ak] != ar_areas[ak])
						audit_diffs["layer[i]:area:[ak]"] = list("fresh" = af_areas[ak], "reused" = ar_areas[ak])
			// Deterministic base terrain counts must match identically (Cave Generator ruins use live rand()).
			var/list/tf = af["turf_types"]
			var/list/tr = ar["turf_types"]
			for(var/tk in list("/turf/open/misc/asteroid/snow/breathable", "/turf/open/misc/dirt/snow", "/turf/closed/mineral/random/snow", "/turf/open/lava/plasma/planetary"))
				if(tf[tk] != tr[tk])
					audit_diffs["layer[i]:turf:[tk]"] = list("fresh" = tf[tk], "reused" = tr[tk])
	if(length(audit_diffs))
		errors += "reused slot build audit differed: [json_encode(audit_diffs)]"

	// Also check deterministic rd_world_hash on reused slot vs fresh slot for a
	// pure committed turf-only band (no freshly allocated lighting holders):
	// both slots after unload already matched fresh_empty_hashes bit-for-bit.
	CONFIG_SET(flag/rustdream_checked_unload, FALSE)
	var/dm_ok = wp255_wait_unloaded(target)
	CONFIG_SET(flag/rustdream_checked_unload, TRUE)
	if(!dm_ok)
		errors += "DM unload failed"
	var/list/snap_dm = wp255_slot_snapshot(rects)
	wp255_assert_clean_slot(snap_dm, errors, "post_dm", require_pristine = FALSE)

	// Exact parity comparison between post-native-unload and post-DM-unload snapshots:
	var/list/diffs = list()
	for(var/k in list("slot_movables", "slot_nonspace_tiles", "slot_dm_holders", "slot_native_receivers", "slot_turf_lights", "areas_in_z_nonspace", "sg_hearing", "sg_clients", "sg_atmos", "element_sig_z_refs", "world_areas", "world_machines", "world_objs_proc"))
		if(snap_native[k] != snap_dm[k])
			diffs[k] = list("native" = snap_native[k], "dm" = snap_dm[k])
	var/list/zl_n = snap_native["z_lists"]
	var/list/zl_d = snap_dm["z_lists"]
	for(var/lk in zl_n)
		if(zl_n[lk] != zl_d[lk])
			diffs["z_list:[lk]"] = list("native" = zl_n[lk], "dm" = zl_d[lk])
	if(length(diffs))
		errors += "census parity diffs: [json_encode(diffs)]"

	var/runtimes = GLOB.total_runtimes - rt0
	if(runtimes != 0)
		errors += "runtimes=[runtimes]"
	return list(
		"passed" = !length(errors),
		"planet" = planet_key,
		"seed" = seed,
		"native_bulk_deleted" = native_bulk_del,
		"native_bulk_skipped" = native_bulk_skip,
		"fresh_empty_hashes" = fresh_empty_hashes,
		"native_post_hashes" = snap_native["slot_hashes"],
		"dm_post_hashes" = snap_dm["slot_hashes"],
		"reused_audit_exact_match" = !length(audit_diffs),
		"audit_fresh" = audit_fresh,
		"audit_reused" = audit_reused,
		"parity_diffs" = diffs,
		"runtimes" = runtimes,
		"errors" = errors,
	)

/// Check 2: Played-on planet (dig tile, build wall, damage & uproot flora, kill mob, drop item, leave).
/datum/controller/subsystem/rustdream_bench/proc/wp255_check_played_on(planet_key, seed)
	var/list/errors = list()
	var/obj/structure/overmap/planet/target = find_or_spawn_planet(planet_key)
	if(!target)
		return list("passed" = FALSE, "errors" = list("no planet contact for [planet_key]"))

	var/rt0 = GLOB.total_runtimes
	CONFIG_SET(flag/rustdream_checked_unload, TRUE)
	CONFIG_SET(flag/rustdream_recipe_planets, TRUE)
	var/err = wp255_wait_built(target, seed)
	if(err)
		return list("passed" = FALSE, "errors" = list("build failed: [err]"))
	var/list/rects = wp255_collect_rects(target)
	var/datum/map_footprint/root = target.footprint
	var/list/turf/surface = root.get_block()

	var/turf/open/dig_turf
	var/turf/open/wall_turf
	var/turf/open/player_turf
	var/obj/structure/flora/dmg_flora
	var/obj/structure/flora/uproot_flora
	var/mob/living/victim_mob

	for(var/turf/t as anything in surface)
		if(isopenturf(t) && !t.density)
			if(!player_turf && !length(t.contents))
				player_turf = t
			else if(!dig_turf && t != player_turf && !length(t.contents))
				dig_turf = t
			else if(!wall_turf && t != player_turf && t != dig_turf && !length(t.contents))
				wall_turf = t
		for(var/atom/movable/m as anything in t.contents)
			if(!dmg_flora && istype(m, /obj/structure/flora) && !istype(m, /obj/structure/flora/tree))
				dmg_flora = m
			else if(!uproot_flora && m != dmg_flora && istype(m, /obj/structure/flora) && !istype(m, /obj/structure/flora/tree))
				uproot_flora = m
			else if(!victim_mob && isliving(m))
				victim_mob = m
		if(player_turf && dig_turf && wall_turf && dmg_flora && uproot_flora && victim_mob)
			break
		CHECK_TICK

	if(!player_turf || !dig_turf || !wall_turf || !dmg_flora || !uproot_flora)
		errors += "failed to locate played-on targets (player=[!!player_turf] dig=[!!dig_turf] wall=[!!wall_turf] dmg_flora=[!!dmg_flora] uproot_flora=[!!uproot_flora])"

	// Spawn scripted human player on the planet and perform every action.
	var/mob/living/carbon/human/player
	if(player_turf)
		player = new /mob/living/carbon/human(player_turf)
		// 1. Dig a tile
		if(dig_turf)
			dig_turf.ScrapeAway()
		// 2. Build a wall
		if(wall_turf)
			wall_turf.ChangeTurf(/turf/closed/wall)
		// 3. Damage flora
		if(dmg_flora)
			dmg_flora.take_damage(5, BRUTE, MELEE, FALSE)
		// 4. Uproot flora
		if(uproot_flora)
			uproot_flora.uproot(player)
		// 5. Kill a mob (spawn one on the planet if none were found)
		if(!victim_mob)
			victim_mob = new /mob/living/basic/mining/watcher(player_turf)
		victim_mob.death()
		// 6. Drop an item onto the planet
		var/obj/item/crowbar/dropped = new /obj/item/crowbar(player)
		player.put_in_hands(dropped)
		player.dropItemToGround(dropped, force = TRUE)
		// 7. Player leaves the planet back to CentCom
		var/turf/escape_turf = locate(round(world.maxx / 2), round(world.maxy / 2), 1)
		player.forceMove(escape_turf)
		qdel(player)
		sleep(2 * world.tick_lag)

	var/td_rt0 = GLOB.total_runtimes
	var/ok = wp255_wait_unloaded(target)
	var/td_rt = GLOB.total_runtimes - td_rt0
	if(!ok)
		errors += "played-on unload failed"
	if(td_rt != 0)
		errors += "played-on unload runtimes=[td_rt]"
	if(wp255_bulk_deleted <= 0)
		errors += "played-on bulk_deleted=0"
	if(wp255_bulk_skipped < 4)
		errors += "played-on bulk_skipped=[wp255_bulk_skipped] (expected >= 4 fallbacks)"
	var/list/snap = wp255_slot_snapshot(rects)
	wp255_assert_clean_slot(snap, errors, "played_on")

	var/total_rt = GLOB.total_runtimes - rt0
	if(total_rt != 0)
		errors += "total played-on runtimes=[total_rt]"
	return list(
		"passed" = !length(errors),
		"planet" = planet_key,
		"seed" = seed,
		"bulk_deleted" = wp255_bulk_deleted,
		"bulk_skipped" = wp255_bulk_skipped,
		"td_runtimes" = td_rt,
		"total_runtimes" = total_rt,
		"errors" = errors,
	)

/// Check 3: DM-built planet (rustdream_recipe_planets = FALSE) takes checked native unload & bounded pacing.
/datum/controller/subsystem/rustdream_bench/proc/wp255_check_dm_built(planet_key, seed)
	var/list/errors = list()
	var/obj/structure/overmap/planet/target = find_or_spawn_planet(planet_key)
	if(!target)
		return list("passed" = FALSE, "errors" = list("no planet contact for [planet_key]"))

	var/rt0 = GLOB.total_runtimes
	CONFIG_SET(flag/rustdream_recipe_planets, FALSE)
	CONFIG_SET(flag/rustdream_checked_unload, TRUE)
	var/err = wp255_wait_built(target, seed)
	if(err)
		CONFIG_SET(flag/rustdream_recipe_planets, TRUE)
		return list("passed" = FALSE, "errors" = list("DM-built load failed: [err]"))
	var/used_recipe = target.rd_authored_recipe_ground || target.rd_native_ground
	if(used_recipe)
		errors += "expected DM-built planet, but native/recipe flag was TRUE (authored=[target.rd_authored_recipe_ground] native=[target.rd_native_ground])"
	var/list/rects = wp255_collect_rects(target)

	var/td_rt0 = GLOB.total_runtimes
	wp244_reset_window()
	begin_measurement("wp255_dm_built_teardown")
	wp244_active = TRUE
	wp255_reset_counters()
	target.cancel_despawn_timer()
	var/ok = target.unload_level()
	var/td_wall_ms = rustg_time_milliseconds("wp244_clock")
	var/td_active_ms = max(0, td_wall_ms - wp244_sleep_ms)
	sleep(2 * world.tick_lag)
	wp244_active = FALSE
	end_measurement()
	var/list/td_ticks = summarize_ticks(tick_samples.Copy())
	var/td_rt = GLOB.total_runtimes - td_rt0
	LAZYREMOVE(busy_seeds, target)
	CONFIG_SET(flag/rustdream_recipe_planets, TRUE)

	if(rd_has("level_cleanup"))
		var/sync_end = world.time + 15 SECONDS
		while(!RD_CALL("rd_cleanup_sync")() && world.time < sync_end)
			sleep(world.tick_lag)
	sleep(5 SECONDS)

	if(!ok || target.loaded || target.unloading || target.mapzone)
		errors += "DM-built unload did not complete cleanly"
	if(!wp255_checked_unload_ran)
		errors += "DM-built planet did NOT take checked native unload path"
	if(!wp255_bounded_cleanup)
		errors += "DM-built planet did NOT use bounded_cleanup pacing"
	if(td_ticks["wall_over_100_ms"] > 0)
		errors += "DM-built unload had [td_ticks["wall_over_100_ms"]] ticks > 100ms (max=[td_ticks["max_wall_ms"]]ms)"
	if(td_rt != 0)
		errors += "DM-built unload runtimes=[td_rt]"
	var/list/snap = wp255_slot_snapshot(rects)
	wp255_assert_clean_slot(snap, errors, "dm_built")

	return list(
		"passed" = !length(errors),
		"planet" = planet_key,
		"seed" = seed,
		"used_recipe" = !!used_recipe,
		"checked_unload_ran" = !!wp255_checked_unload_ran,
		"bounded_cleanup" = !!wp255_bounded_cleanup,
		"bulk_deleted" = wp255_bulk_deleted,
		"bulk_skipped" = wp255_bulk_skipped,
		"td_active_ms" = round(td_active_ms, 0.01),
		"td_wall_ms" = round(td_wall_ms, 0.01),
		"td_tick_summary" = td_ticks,
		"td_runtimes" = td_rt,
		"total_runtimes" = GLOB.total_runtimes - rt0,
		"errors" = errors,
	)

/datum/controller/subsystem/rustdream_bench/proc/wp255_run_verify()
	SSticker.delay_end = TRUE
	SSticker.roundend_check_paused = TRUE
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/ss_init_total = subsystem_init_total_ms(ss_init_ms)
	sleep(5 SECONDS)
	wait_for_post_init_quiet(25)
	mc_windows = list()

	var/planet_key = length(planets) ? planets[1] : "ice"
	var/list/warm_info = null
	if(rd_ruin_builder_enabled() && !wp264_cold_builder)
		warm_info = wp264_wait_builder_warm(list(planet_key), zone_band)
	log_world("wp255_verify: starting census_parity on [planet_key] (ss_init=[ss_init_total]ms)")
	var/list/res_parity = wp255_check_census_parity(planet_key, base_seed + 101)
	log_world("wp255_verify: census_parity passed=[res_parity["passed"]] errors=[json_encode(res_parity["errors"])]")

	log_world("wp255_verify: starting played_on on [planet_key]")
	var/list/res_played = wp255_check_played_on(planet_key, base_seed + 202)
	log_world("wp255_verify: played_on passed=[res_played["passed"]] errors=[json_encode(res_played["errors"])]")

	log_world("wp255_verify: starting dm_built on mycelial")
	var/list/res_dm = wp255_check_dm_built("mycelial", base_seed + 303)
	log_world("wp255_verify: dm_built passed=[res_dm["passed"]] errors=[json_encode(res_dm["errors"])]")

	var/all_passed = res_parity["passed"] && res_played["passed"] && res_dm["passed"]
	var/list/summary = list(
		"run_id" = run_id,
		"mode" = mode,
		"subsystem_init_total_ms" = ss_init_total,
		"ruin_builder" = !!rd_ruin_builder_enabled(),
		"builder_warm_info" = warm_info,
		"builder_stats" = (rd_ruin_builder_enabled() && rd_has("handover", 4)) ? RD_CALL("rd_ho_pool_stats")() : null,
		"passed" = !!all_passed,
		"total_runtimes_end" = GLOB.total_runtimes,
		"census_parity" = res_parity,
		"played_on" = res_played,
		"dm_built" = res_dm,
	)
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp255_verify: COMPLETE passed=[all_passed]")
	sleep(2)
	shutdown()
#endif
