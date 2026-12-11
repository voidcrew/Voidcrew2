#ifdef RUSTDREAM_BENCH
/**
 * WP-256: Stage 1 full planet-ruin hand-over verification bench.
 *
 * Two bench modes (both builder-thread -> live world):
 * - `wp256_catalog`: enumerates every concrete planet ruin template from SSmapping's planet
 *   ruin lists, builds each in the builder world on theme-accurate ground, captures with
 *   noop_turfs + singletons + fail-closed rules, installs into the live world, dumps both pads
 *   for exact object-by-object comparison, and times normal DM build vs install.
 * - `wp256_soak`: installs representative ruins covering every major system alongside normal
 *   control builds, runs all 8 required behavioral checks on both sides, and lets the world
 *   live for 10 minutes of game time checking for zero extra runtimes.
 */

/datum/controller/master/OnConfigLoad()
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job) && findtext("[job["mode"]]", "wp256_") == 1)
			CONFIG_SET(number/rustdream_native_lighting, 1)
			CONFIG_SET(flag/rustdream_checked_unload, TRUE)
			CONFIG_SET(flag/rustdream_recipe_planets, TRUE)
			CONFIG_SET(flag/enable_stacked_planets, TRUE)
			CONFIG_SET(string/tts_http_url, "")
	return ..()

/// Return all concrete planet ruin templates from SSmapping's planet ruin lists in deterministic order.
/// Each entry: list("id", "theme", "name", "suffix", "type", "ruin").
/datum/controller/subsystem/rustdream_bench/proc/wp256_all_planet_ruins()
	var/list/sources = list(
		list("lava", SSmapping.lava_ruins_templates),
		list("ice", SSmapping.ice_ruins_templates),
		list("jungle", SSmapping.jungle_ruins_templates),
		list("beach", SSmapping.beach_ruins_templates),
		list("wasteland", SSmapping.wasteland_ruins_templates),
		list("reebe", SSmapping.yellow_ruins_templates),
	)
	var/list/seen = list()
	var/list/rows = list()
	for(var/list/src_pair as anything in sources)
		var/base_theme = src_pair[1]
		var/list/tbl = src_pair[2]
		if(!islist(tbl))
			continue
		for(var/rname in tbl)
			var/datum/map_template/ruin/ruin = tbl[rname]
			if(!istype(ruin) || seen[ruin.type])
				continue
			seen[ruin.type] = TRUE
			var/theme = base_theme
			if(ruin.ruin_type == ZTRAIT_ICE_RUINS_UNDERGROUND)
				theme = "ice_underground"
			else if(ruin.ruin_type == ZTRAIT_ICE_RUINS)
				theme = "ice_surface"
			var/safe_id = replacetext(replacetext("[theme]_[ruin.suffix]", ".dmm", ""), "/", "_")
			rows += list(list(
				"id" = safe_id,
				"theme" = theme,
				"name" = ruin.name,
				"suffix" = ruin.suffix,
				"type" = "[ruin.type]",
				"ruin" = ruin,
			))
	// Catch any non-space planet ruin registered only in themed_ruins.
	if(islist(SSmapping.themed_ruins))
		for(var/trait in SSmapping.themed_ruins)
			if(trait == ZTRAIT_SPACE_RUINS)
				continue
			var/list/tbl = SSmapping.themed_ruins[trait]
			for(var/rname in tbl)
				var/datum/map_template/ruin/ruin = tbl[rname]
				if(!istype(ruin) || seen[ruin.type])
					continue
				seen[ruin.type] = TRUE
				var/theme = "[trait || "other"]"
				var/safe_id = replacetext(replacetext("[theme]_[ruin.suffix]", ".dmm", ""), "/", "_")
				rows += list(list(
					"id" = safe_id,
					"theme" = theme,
					"name" = ruin.name,
					"suffix" = ruin.suffix,
					"type" = "[ruin.type]",
					"ruin" = ruin,
				))
	// Disambiguate any templates sharing theme+suffix (e.g. blood_drunk_miner/hunter vs /random).
	var/list/id_counts = list()
	for(var/list/r as anything in rows)
		id_counts[r["id"]] = (id_counts[r["id"]] || 0) + 1
	for(var/list/r as anything in rows)
		if(id_counts[r["id"]] > 1)
			var/list/parts = splittext(r["type"], "/")
			var/tail = parts[length(parts)]
			r["id"] = "[r["id"]]_[tail]"
	// Insertion sort by id for deterministic order across builder and live worlds.
	for(var/i in 2 to length(rows))
		var/list/cur = rows[i]
		var/j = i - 1
		while(j >= 1 && sorttext(rows[j]["id"], cur["id"]) < 0)
			rows[j + 1] = rows[j]
			j--
		rows[j + 1] = cur
	return rows

/datum/controller/subsystem/rustdream_bench/proc/wp256_theme_ground(theme)
	switch(theme)
		if("ice_surface")
			return list("turf" = /turf/open/misc/asteroid/snow/icemoon/breathable, "area" = /area/overmap_encounter/planetoid/ice)
		if("ice_underground")
			return list("turf" = /turf/open/misc/asteroid/snow/icemoon/breathable, "area" = /area/overmap_encounter/planetoid/cave)
		if("beach")
			return list("turf" = /turf/open/misc/asteroid/sand/beach, "area" = /area/overmap_encounter/planetoid/beach)
		if("jungle")
			return list("turf" = /turf/open/misc/dirt/jungle, "area" = /area/overmap_encounter/planetoid/jungle)
		if("wasteland")
			return list("turf" = /turf/open/misc/wasteland, "area" = /area/overmap_encounter/planetoid/wasteland)
		else
			return list("turf" = /turf/open/misc/asteroid/basalt/lava_land_surface, "area" = /area/overmap_encounter/planetoid/lava)

/// Bench-only scratch z-levels so ruins build on clean never-used turfs (never recycled ship-init
/// reservations) and resolve SSovermap_zones synchronously, matching real planet levels.
GLOBAL_LIST_EMPTY(wp256_scratch_zs)

/datum/controller/subsystem/rustdream_bench
	var/wp256_scratch_z = 0
	var/wp256_cursor_x = 4
	var/wp256_cursor_y = 4
	var/wp256_row_h = 0
	var/wp256_scratch_count = 0

/// Allocate a never-before-used ground pad with a 12-tile border ring on a clean dedicated z-level
/// (matches border_radius = 12 for connect_range components and prevents cross-pad light bleed).
/datum/controller/subsystem/rustdream_bench/proc/wp256_alloc_pad(datum/map_template/ruin/ruin, theme, seed = 0)
	var/margin = 12
	var/full_w = ruin.width + margin * 2
	var/full_h = ruin.height + margin * 2
	if(full_w > world.maxx - 8 || full_h > world.maxy - 8)
		return null
	if(!wp256_scratch_z)
		var/datum/space_level/lvl = SSmapping.add_new_zlevel("WP256 Scratch [++wp256_scratch_count]", list())
		if(!lvl)
			return null
		wp256_scratch_z = lvl.z_value
		GLOB.wp256_scratch_zs["[wp256_scratch_z]"] = TRUE
		GLOB.rd_builder_pad_zone["[wp256_scratch_z]"] = ZONE_YELLOW
		wp256_cursor_x = 4
		wp256_cursor_y = 4
		wp256_row_h = 0
	if(wp256_cursor_x + full_w - 1 > world.maxx - 4)
		wp256_cursor_x = 4
		wp256_cursor_y += wp256_row_h + 4
		wp256_row_h = 0
	if(wp256_cursor_y + full_h - 1 > world.maxy - 4)
		var/datum/space_level/lvl = SSmapping.add_new_zlevel("WP256 Scratch [++wp256_scratch_count]", list())
		if(!lvl)
			return null
		wp256_scratch_z = lvl.z_value
		GLOB.wp256_scratch_zs["[wp256_scratch_z]"] = TRUE
		GLOB.rd_builder_pad_zone["[wp256_scratch_z]"] = ZONE_YELLOW
		wp256_cursor_x = 4
		wp256_cursor_y = 4
		wp256_row_h = 0
	var/bx = wp256_cursor_x
	var/by = wp256_cursor_y
	var/bz = wp256_scratch_z
	wp256_cursor_x += full_w + 4
	wp256_row_h = max(wp256_row_h, full_h)
	var/turf/bl = locate(bx, by, bz)
	var/turf/tr = locate(bx + full_w - 1, by + full_h - 1, bz)
	var/list/theme_info = wp256_theme_ground(theme)
	var/area_type = theme_info["area"]
	var/turf_type = theme_info["turf"]
	if(seed)
		rand_seed(seed + 100000)
	var/area/ground_area = new_planet_ruin_area(area_type)
	for(var/turf/tile as anything in block(bl, tr))
		tile.change_area(tile.loc, ground_area)
		tile.ChangeTurf(turf_type, flags = CHANGETURF_IGNORE_AIR)
	wp245_settle()
	var/turf/corner = locate(bl.x + margin, bl.y + margin, bl.z)
	return list(
		"ground_area" = ground_area,
		"corner" = corner,
		"rect" = list(corner.x, corner.y, corner.z, ruin.width, ruin.height),
		"full_rect" = list(bl.x, bl.y, bl.z, full_w, full_h),
	)

/// Delete all atoms on a pad and reset its turfs to space so finished ruins stop ticking CPU/air.
/datum/controller/subsystem/rustdream_bench/proc/wp256_cleanup_pad(list/pad_info)
	if(!islist(pad_info))
		return
	var/list/fr = pad_info["full_rect"]
	var/turf/bl = locate(fr[1], fr[2], fr[3])
	var/turf/tr = locate(fr[1] + fr[4] - 1, fr[2] + fr[5] - 1, fr[3])
	var/list/to_del = list()
	for(var/turf/tile as anything in block(bl, tr))
		for(var/atom/movable/thing as anything in tile.contents)
			if(!QDELETED(thing))
				to_del += thing
	for(var/atom/movable/thing as anything in to_del)
		if(!QDELETED(thing))
			// Prevent in-flight transit_tube/station launch_pod() sleeps from matching null == null after qdel.
			if(istype(thing, /obj/structure/transit_tube/station))
				var/obj/structure/transit_tube/station/st = thing
				st.open_status = -1
			else if(istype(thing, /obj/structure/transit_tube_pod))
				var/obj/structure/transit_tube_pod/pod = thing
				pod.moving = TRUE
			qdel(thing)
	for(var/turf/tile as anything in block(bl, tr))
		tile.ChangeTurf(/turf/open/space/basic, flags = CHANGETURF_IGNORE_AIR)
	wp245_settle()

/// Flush border smoothing and native lighting synchronously at t=0 (zero simulation ticks elapsed)
/// so strict dumps see rendered light/smoothing before live mobs move or passive vents pump.
/datum/controller/subsystem/rustdream_bench/proc/wp256_flush_render_sync(list/full_rect)
	if(SSicon_smooth && length(SSicon_smooth.smooth_queue))
		var/list/sq = SSicon_smooth.smooth_queue
		while(length(sq))
			var/atom/a = sq[length(sq)]
			sq.len--
			if(QDELETED(a) || !(a.smoothing_flags & SMOOTH_QUEUED))
				continue
			if(a.flags_1 & INITIALIZED_1)
				a.smooth_icon()
			else
				SSicon_smooth.deferred += a
	if(SSlighting?.rd_native && islist(full_rect))
		var/list/lrect = list(
			full_rect[3],
			full_rect[1],
			full_rect[2],
			full_rect[1] + full_rect[4] - 1,
			full_rect[2] + full_rect[5] - 1,
		)
		for(var/lpass in 1 to 2)
			var/list/rows = RD_CALL("rd_light_publish_rects")(lrect, lrect)
			if(length(rows))
				SSlighting.rd_apply_rows(rows)
			for(var/opass in 1 to 32)
				if(!length(SSlighting.rd_dirty_overlay_cells) && !length(SSlighting.rd_overlay_queue))
					break
				SSlighting.rd_refresh_overlays()
			if(!length(rows))
				break

/// Run map_generator on any ruin areas containing genturfs inside rect (mirrors planet.dm generate_ruin_terrain).
/datum/controller/subsystem/rustdream_bench/proc/wp256_generate_ruin_genturfs(list/rect)
	var/turf/bl = locate(rect[1], rect[2], rect[3])
	var/turf/tr = locate(rect[1] + rect[4] - 1, rect[2] + rect[5] - 1, rect[3])
	var/list/ruin_area_turfs = list()
	var/list/rejected = list()
	for(var/turf/tile as anything in block(bl, tr))
		var/area/a = tile.loc
		if(isnull(a) || rejected[a])
			continue
		if(!ruin_area_turfs[a])
			if(istype(a, /area/overmap_encounter/planetoid) || !a.map_generator)
				rejected[a] = TRUE
				continue
			ruin_area_turfs[a] = list()
		ruin_area_turfs[a] += tile
	var/generated = 0
	for(var/area/ruin_area as anything in ruin_area_turfs)
		var/list/gen_turfs = ruin_area_turfs[ruin_area]
		for(var/turf/tile as anything in gen_turfs)
			tile.lighting_clear_overlay()
		var/datum/map_generator/gen = ruin_area.map_generator
		if(ispath(gen))
			gen = new gen()
			ruin_area.map_generator = gen
		if(istype(gen))
			gen.generate_terrain(gen_turfs, ruin_area)
			generated++
		if(ruin_area.static_lighting)
			for(var/turf/tile as anything in gen_turfs)
				if(!tile.space_lit && !tile.lighting_object && !tile.skips_lighting_object())
					tile.lighting_build_overlay()
	return generated

/// Build one ruin normally on an already-prepared ground pad (used by builder and live DM baseline).
/datum/controller/subsystem/rustdream_bench/proc/wp256_build_ruin(datum/map_template/ruin/ruin, list/pad_info, seed)
	var/turf/corner = pad_info["corner"]
	var/list/rect = pad_info["rect"]
	var/runtimes = GLOB.total_runtimes
	rand_seed(seed)
	rustg_time_reset("wp256b")
	GLOB.rd_force_ruin_area_instancing = TRUE
	planet_ruin_area_instancing_begin(corner.z)
	var/list/bounds = ruin.load(corner)
	planet_ruin_area_instancing_end(corner.z)
	GLOB.rd_force_ruin_area_instancing = FALSE
	var/load_ms = rustg_time_milliseconds("wp256b")
	var/genturf_areas = wp256_generate_ruin_genturfs(rect)
	var/genturf_ms = rustg_time_milliseconds("wp256b") - load_ms
	// Drain any queued SShuman_npcs spawn orders targeting turfs inside this ruin so NPCs finish spawning before capture.
	if(SShuman_npcs && length(SShuman_npcs.queue))
		for(var/tries in 1 to 20)
			var/pending_here = FALSE
			for(var/datum/human_npc_order/ord as anything in SShuman_npcs.queue)
				var/turf/ow = ord?.where
				if(ow && ow.z == rect[3] && ow.x >= rect[1] && ow.x < rect[1] + rect[4] && ow.y >= rect[2] && ow.y < rect[2] + rect[5])
					pending_here = TRUE
					break
			if(!pending_here)
				break
			SShuman_npcs.process_spawns(25, FALSE)
			sleep(world.tick_lag)
	var/settle_ds = wp245_settle()
	var/settle_wall_ms = rustg_time_milliseconds("wp256b") - load_ms - genturf_ms
	return list(
		"ok" = !!length(bounds),
		"load_ms" = load_ms,
		"genturf_ms" = genturf_ms,
		"genturf_areas" = genturf_areas,
		"build_active_ms" = load_ms + genturf_ms,
		"settle_ds" = settle_ds,
		"settle_wall_ms" = settle_wall_ms,
		"runtimes" = GLOB.total_runtimes - runtimes,
	)

/// Filter the full catalog according to job config ("wp256_ruins" list of suffixes/ids, or "wp256_slice" [start, end]).
/datum/controller/subsystem/rustdream_bench/proc/wp256_select_ruins(list/job)
	var/list/all_rows = wp256_all_planet_ruins()
	var/list/selected = list()
	var/list/wanted = job["wp256_ruins"]
	if(islist(wanted) && length(wanted))
		for(var/w in wanted)
			for(var/list/row as anything in all_rows)
				if(row["suffix"] == w || row["id"] == w || row["name"] == w)
					selected += list(row)
					break
		return selected
	var/start_i = 1
	var/end_i = length(all_rows)
	var/list/sl = job["wp256_slice"]
	if(islist(sl) && length(sl) >= 2)
		start_i = max(1, text2num("[sl[1]]") || 1)
		end_i = min(length(all_rows), text2num("[sl[2]]") || length(all_rows))
	for(var/i in start_i to end_i)
		selected += list(all_rows[i])
	return selected

/datum/controller/subsystem/rustdream_bench/proc/run_wp256_catalog()
	var/list/job = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
	var/role = rd_has("handover", 3) ? RD_CALL("rd_ho_role")() : "none"
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/list/all_rows = wp256_all_planet_ruins()
	var/list/selected = wp256_select_ruins(job)
	var/do_dump = isnull(job["wp256_dump"]) ? TRUE : !!job["wp256_dump"]
	var/do_dm_time = isnull(job["wp256_measure_dm"]) ? TRUE : !!job["wp256_measure_dm"]
	var/do_cleanup = isnull(job["wp256_cleanup"]) ? TRUE : !!job["wp256_cleanup"]
	var/list/summary = list(
		"mode" = mode,
		"run_id" = run_id,
		"role" = role,
		"total_catalog" = length(all_rows),
		"selected_count" = length(selected),
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init_ms),
		"boot_runtimes" = GLOB.total_runtimes,
		"native_lighting" = !!SSlighting.rd_native,
		"world_time_start" = world.time,
		"log_directory" = GLOB.log_directory,
	)
	var/list/records = list()
	if(role == "none")
		summary["error"] = "engine has no handover system at version 3"
	else if(role == "builder")
		var/counter_txt = rd_ho_prepare_builder(500000)
		summary["counters_offset"] = istext(counter_txt) ? json_decode(counter_txt) : counter_txt
		var/snap = RD_CALL("rd_ho_globals_snapshot")()
		var/list/cap_defaults = rd_ho_capture_defaults()
		for(var/idx in 1 to length(selected))
			var/list/row = selected[idx]
			var/datum/map_template/ruin/ruin = row["ruin"]
			var/id = row["id"]
			var/theme = row["theme"]
			var/seed = base_seed + idx
			var/list/rec = list(
				"idx" = idx,
				"id" = id,
				"theme" = theme,
				"name" = ruin.name,
				"suffix" = ruin.suffix,
				"type" = "[ruin.type]",
				"width" = ruin.width,
				"height" = ruin.height,
				"has_ceiling" = !!ruin.has_ceiling,
			)
			var/list/pad_info = wp256_alloc_pad(ruin, theme, seed)
			if(!pad_info)
				rec["error"] = "no reservation in builder"
				records += list(rec)
				rustg_file_write("error", "[out_dir]/[id].ready")
				continue
			var/list/noop_offsets = rd_ho_template_noop_offsets(ruin)
			rec["noop_count"] = length(noop_offsets)
			RD_CALL("rd_ho_mark")(list("rects" = list(pad_info["rect"])))
			rec["build"] = wp256_build_ruin(ruin, pad_info, seed)
			var/list/cap_spec = list(
				"rects" = list(pad_info["rect"]),
				"file" = "[out_dir]/[id].capture",
				"label" = id,
				"time" = world.time,
				"noop_turfs" = noop_offsets,
				"anchors" = list("ground_area" = pad_info["ground_area"]),
			)
			for(var/ck in cap_defaults)
				cap_spec[ck] = cap_defaults[ck]
			var/cap_txt = RD_CALL("rd_ho_capture")(cap_spec)
			var/list/cap_rep = istext(cap_txt) ? json_decode(cap_txt) : null
			// If a short startup sleep() animation (e.g. porta_turret/popUp, firedoor/close) is still
			// mid-flight on the builder thread, let it finish before re-capturing (zero live-thread cost).
			for(var/retry in 1 to 2)
				if(!islist(cap_rep) || !cap_rep["registrations"]?["sleeping_tasks"])
					break
				sleep(1.5 SECONDS)
				wp245_settle()
				cap_spec["time"] = world.time
				cap_txt = RD_CALL("rd_ho_capture")(cap_spec)
				cap_rep = istext(cap_txt) ? json_decode(cap_txt) : null
			rec["capture"] = cap_rep || cap_txt
			if(do_dump)
				rec["dump_cells"] = wp245_dump_pad(pad_info["rect"], "[out_dir]/[id].builder.dump.json")
			records += list(rec)
			rustg_file_append("[json_encode(rec)]\n", "[out_dir]/builder.ndjson")
			rustg_file_write("ok", "[out_dir]/[id].ready")
			if(do_cleanup)
				wp256_cleanup_pad(pad_info)
			// Pace slightly so builder doesn't sprint way ahead of live when dumping large files.
			var/wait_done = 0
			while(!rustg_file_exists("[out_dir]/[id].live_done") && wait_done < 5 MINUTES)
				sleep(world.tick_lag * 2)
				wait_done += world.tick_lag * 2
		var/gdiff = RD_CALL("rd_ho_globals_diff")(snap)
		summary["globals_diff"] = istext(gdiff) ? json_decode(gdiff) : gdiff
		summary["records"] = records
		summary["total_runtimes_end"] = GLOB.total_runtimes
		summary["world_time_end"] = world.time
		rustg_file_write(json_encode(summary), "[out_dir]/builder_summary.json")
		log_world("wp256: builder finished [length(records)] ruins")
		shutdown()
		return
	else
		sleep(3 SECONDS)
		summary["quiet_sec"] = wait_for_post_init_quiet(25)
		var/bticks = text2num("[job["wp256_builder_ticks"] || 200000]")
		summary["builder_start"] = RD_CALL("rd_ho_builder_start")(bticks)
		for(var/idx in 1 to length(selected))
			var/list/row = selected[idx]
			var/datum/map_template/ruin/ruin = row["ruin"]
			var/id = row["id"]
			var/theme = row["theme"]
			var/seed = base_seed + idx
			var/list/rec = list(
				"idx" = idx,
				"id" = id,
				"theme" = theme,
				"name" = ruin.name,
				"suffix" = ruin.suffix,
				"type" = "[ruin.type]",
				"width" = ruin.width,
				"height" = ruin.height,
			)
			var/waited = 0
			while(!rustg_file_exists("[out_dir]/[id].ready") && waited < 10 MINUTES)
				sleep(world.tick_lag * 4)
				waited += world.tick_lag * 4
			rec["wait_ds"] = waited
			if(!rustg_file_exists("[out_dir]/[id].ready") || !rustg_file_exists("[out_dir]/[id].capture"))
				rec["error"] = "no capture arrived"
				records += list(rec)
				rustg_file_append("[json_encode(rec)]\n", "[out_dir]/catalog.ndjson")
				rustg_file_write("done", "[out_dir]/[id].live_done")
				continue

			var/list/pad_info = wp256_alloc_pad(ruin, theme, seed)
			if(!pad_info)
				rec["error"] = "no reservation in live"
				records += list(rec)
				rustg_file_append("[json_encode(rec)]\n", "[out_dir]/catalog.ndjson")
				rustg_file_write("done", "[out_dir]/[id].live_done")
				continue

			var/rt0 = GLOB.total_runtimes
			rustg_time_reset("wp256i")
			var/list/ires = rd_ho_install_ruin(
				"[out_dir]/[id].capture",
				pad_info["corner"],
				ruin,
				list("ground_area" = pad_info["ground_area"]),
			)
			rec["install_wall_ms"] = rustg_time_milliseconds("wp256i")
			rec["ok"] = !!ires["ok"]
			rec["refused"] = !!ires["refused"]
			rec["stage"] = ires["stage"]
			rec["prepare"] = ires["prepare"]
			rec["install"] = ires["install"]
			rec["joins"] = ires["joins"]
			if(ires["ok"])
				if(do_dump)
					wp256_flush_render_sync(pad_info["full_rect"])
					rec["dump_installed_cells"] = wp245_dump_pad(pad_info["rect"], "[out_dir]/[id].installed.dump.json", TRUE)
				rustg_time_reset("wp256s")
				rec["install_settle_ds"] = wp245_settle()
				rec["install_settle_wall_ms"] = rustg_time_milliseconds("wp256s")
				rec["install_runtimes"] = GLOB.total_runtimes - rt0
				sleep(1 SECONDS)
				rec["runtimes_after_1s"] = GLOB.total_runtimes - rt0
			else
				rec["install_runtimes"] = GLOB.total_runtimes - rt0
			if(do_cleanup)
				wp256_cleanup_pad(pad_info)

			if(do_dm_time)
				var/list/dm_pad = wp256_alloc_pad(ruin, theme, seed)
				if(dm_pad)
					rec["dm_build"] = wp256_build_ruin(ruin, dm_pad, seed)
					if(do_cleanup)
						wp256_cleanup_pad(dm_pad)

			records += list(rec)
			rustg_file_append("[json_encode(rec)]\n", "[out_dir]/catalog.ndjson")
			rustg_file_write("done", "[out_dir]/[id].live_done")
			log_world("wp256: [idx]/[length(selected)] [id] ok=[rec["ok"]] refused=[rec["refused"]] inst=[rec["install_wall_ms"]]ms dm=[rec["dm_build"]?["build_active_ms"]]ms rt=[rec["install_runtimes"]]")

	summary["records"] = records
	summary["total_runtimes_end"] = GLOB.total_runtimes
	summary["world_time_end"] = world.time
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp256: catalog COMPLETE")
	sleep(2)
	shutdown()

// ============================================================================
// Mode 2: wp256_soak (10-minute live ruin soak + all 8 behavioral checks)
// ============================================================================

/datum/controller/subsystem/rustdream_bench/proc/wp256_open_turf_near(turf/origin, min_dist = 2, max_dist = 3)
	for(var/turf/open/T in oview(max_dist, origin))
		var/d = get_dist(T, origin)
		if(d < min_dist)
			continue
		if(T.density)
			continue
		var/blocked = FALSE
		for(var/atom/movable/M as anything in T.contents)
			if(M.density)
				blocked = TRUE
				break
		if(!blocked && d >= 2)
			var/turf/mid = get_step_towards(origin, T)
			if(!mid || mid.density)
				blocked = TRUE
			else
				for(var/atom/movable/M2 as anything in mid.contents)
					if(M2.density)
						blocked = TRUE
						break
		if(!blocked)
			return T
	return null

/datum/controller/subsystem/rustdream_bench/proc/wp256_run_behavior_checks(list/pad_entries, side_label)
	var/list/results = list()
	var/rt0 = GLOB.total_runtimes

	// Collect all atoms across the active pads for this side (installed vs normal).
	var/list/all_buttons = list()
	var/list/all_doors = list()
	var/list/all_apcs = list()
	var/list/all_alarms = list()
	var/list/all_switches = list()
	var/list/all_turrets = list()
	var/list/all_corpses = list()
	var/list/all_human_npcs = list()
	var/list/all_ai_mobs = list()

	for(var/list/entry as anything in pad_entries)
		var/list/r = entry["pad"]["rect"]
		var/turf/bl = locate(r[1], r[2], r[3])
		var/turf/tr = locate(r[1] + r[4] - 1, r[2] + r[5] - 1, r[3])
		for(var/turf/T as anything in block(bl, tr))
			for(var/atom/movable/M as anything in T.contents)
				if(istype(M, /obj/machinery/button))
					all_buttons += M
				else if(istype(M, /obj/machinery/door/poddoor))
					all_doors += M
				else if(istype(M, /obj/machinery/power/apc))
					all_apcs += M
				else if(istype(M, /obj/machinery/airalarm))
					all_alarms += M
				else if(istype(M, /obj/machinery/light_switch))
					all_switches += M
				else if(istype(M, /obj/machinery/porta_turret))
					all_turrets += M
				else if(istype(M, /mob/living/carbon/human/npc))
					all_human_npcs += M
				else if(istype(M, /mob/living/carbon/human))
					var/mob/living/carbon/human/H = M
					if(H.stat == DEAD)
						all_corpses += H
				else if(isliving(M))
					var/mob/living/L = M
					if(L.stat != DEAD && L.ai_controller && !istype(L, /mob/living/basic/bot))
						all_ai_mobs += L

	// 1. Door answers its button
	var/list/c_door = list("found" = FALSE, "passed" = FALSE)
	for(var/obj/machinery/button/door/B as anything in all_buttons)
		if(!istype(B) || !B.id)
			continue
		var/obj/machinery/door/poddoor/match_door
		for(var/obj/machinery/door/poddoor/D as anything in all_doors)
			if(D.id == B.id)
				match_door = D
				break
		if(!match_door)
			continue
		c_door["found"] = TRUE
		c_door["button"] = "[B.type]"
		c_door["door"] = "[match_door.type]"
		c_door["id"] = B.id
		var/before_dens = match_door.density
		var/mob/living/carbon/human/actor = new(get_turf(B))
		B.req_access = list()
		B.req_one_access = list()
		B.interact(actor)
		sleep(2 SECONDS)
		var/after_dens = match_door.density
		qdel(actor)
		c_door["before_density"] = before_dens
		c_door["after_density"] = after_dens
		c_door["passed"] = (before_dens != after_dens)
		break
	results["door_button"] = c_door

	// 2. Machine draws power (APC cell & area load)
	var/list/c_power = list("found" = FALSE, "passed" = FALSE)
	for(var/obj/machinery/power/apc/A as anything in all_apcs)
		if(!A.area || !A.cell || A.cell.charge <= 0)
			continue
		c_power["found"] = TRUE
		c_power["area"] = "[A.area.type]"
		var/charge_before = A.cell.charge
		sleep(4 SECONDS)
		var/charge_after = A.cell.charge
		c_power["charge_before"] = charge_before
		c_power["charge_after"] = charge_after
		c_power["lastused_total"] = A.lastused_total
		c_power["operating"] = A.operating
		c_power["passed"] = (A.lastused_total > 0 || charge_after < charge_before)
		break
	results["machine_draws_power"] = c_power

	// 3. Air alarm reads its vents
	var/list/c_alarm = list("found" = FALSE, "passed" = FALSE)
	for(var/obj/machinery/airalarm/AA as anything in all_alarms)
		if(!AA.my_area)
			continue
		var/n_vents = length(AA.my_area.air_vents)
		var/n_scrub = length(AA.my_area.air_scrubbers)
		if(!n_vents && !n_scrub)
			continue
		c_alarm["found"] = TRUE
		c_alarm["area"] = "[AA.my_area.type]"
		c_alarm["vents"] = n_vents
		c_alarm["scrubbers"] = n_scrub
		var/was_locked = AA.locked
		AA.locked = FALSE
		var/mob/living/carbon/human/viewer = new(get_turf(AA))
		var/list/data = AA.ui_data(viewer)
		qdel(viewer)
		AA.locked = was_locked
		c_alarm["ui_has_env"] = islist(data["envData"]) && length(data["envData"]) > 0
		c_alarm["ui_vents"] = islist(data["vents"]) ? length(data["vents"]) : 0
		c_alarm["ui_scrubbers"] = islist(data["scrubbers"]) ? length(data["scrubbers"]) : 0
		c_alarm["passed"] = (c_alarm["ui_has_env"] && (c_alarm["ui_vents"] > 0 || c_alarm["ui_scrubbers"] > 0))
		break
	results["air_alarm_reads_vents"] = c_alarm

	// 4. Light switch works
	var/list/c_light = list("found" = FALSE, "passed" = FALSE)
	for(var/obj/machinery/light_switch/LS as anything in all_switches)
		if(!LS.area)
			continue
		c_light["found"] = TRUE
		c_light["area"] = "[LS.area.type]"
		var/before_ls = LS.area.lightswitch
		LS.set_lights(!before_ls)
		sleep(0.5 SECONDS)
		var/after_ls = LS.area.lightswitch
		LS.set_lights(before_ls)
		c_light["before"] = before_ls
		c_light["after"] = after_ls
		c_light["passed"] = (before_ls != after_ls)
		break
	results["light_switch"] = c_light

	// 5. Corpse can be looted
	var/list/c_corpse = list("found" = FALSE, "passed" = FALSE)
	for(var/mob/living/carbon/human/H as anything in all_corpses)
		var/obj/item/worn = H.w_uniform || H.shoes || H.wear_suit || H.head || H.back || H.wear_id
		if(!worn)
			continue
		c_corpse["found"] = TRUE
		c_corpse["corpse"] = H.real_name
		c_corpse["item"] = "[worn.type]"
		var/turf/T = get_turf(H)
		var/dropped = H.dropItemToGround(worn, force = TRUE)
		c_corpse["dropped"] = !!dropped
		c_corpse["on_turf"] = (worn.loc == T)
		c_corpse["passed"] = (dropped && worn.loc == T)
		break
	results["corpse_loot"] = c_corpse

	// 6. Mob with AI moves and attacks a dummy (try up to 6 AI mobs in case a passive mob like a beach turtle appears first)
	var/list/c_ai = list("found" = FALSE, "passed" = FALSE)
	var/ai_attempts = 0
	for(var/mob/living/M as anything in all_ai_mobs)
		var/turf/start_t = get_turf(M)
		var/turf/spawn_t = wp256_open_turf_near(start_t, 2, 2) || wp256_open_turf_near(start_t, 2, 3)
		if(!spawn_t)
			continue
		ai_attempts++
		c_ai["found"] = TRUE
		c_ai["mob"] = "[M.type]"
		var/mob/living/carbon/human/dummy = new(spawn_t)
		dummy.faction = list("wp256_target_dummy")
		var/hp0 = dummy.health
		M.ai_controller.set_ai_status(AI_STATUS_ON)
		var/moved = FALSE
		var/damaged = FALSE
		for(var/step in 1 to 24)
			sleep(0.5 SECONDS)
			if(get_turf(M) != start_t)
				moved = TRUE
			if(dummy.health < hp0 || dummy.stat == DEAD)
				damaged = TRUE
			if(moved && damaged)
				break
		c_ai["moved"] = moved
		c_ai["damaged"] = damaged
		c_ai["hp_before"] = hp0
		c_ai["hp_after"] = dummy.health
		c_ai["passed"] = (moved && damaged)
		qdel(dummy)
		if(c_ai["passed"] || ai_attempts >= 6)
			break
	results["ai_mob_attacks_dummy"] = c_ai

	// 7. Human NPC routine runs
	var/list/c_npc = list("found" = FALSE, "passed" = FALSE)
	for(var/mob/living/carbon/human/npc/N as anything in all_human_npcs)
		if(N.stat == DEAD)
			continue
		var/turf/start_t = get_turf(N)
		var/turf/spawn_t = wp256_open_turf_near(start_t, 2, 4)
		if(!spawn_t)
			continue
		c_npc["found"] = TRUE
		c_npc["npc"] = "[N.type]"
		c_npc["has_ai"] = !!N.ai_controller
		var/mob/living/carbon/human/dummy = new(spawn_t)
		dummy.faction = list("wp256_target_dummy")
		var/hp0 = dummy.health
		if(N.ai_controller)
			N.ai_controller.set_ai_status(AI_STATUS_ON)
		var/acted = FALSE
		for(var/step in 1 to 24)
			sleep(0.5 SECONDS)
			if(get_turf(N) != start_t || dummy.health < hp0 || dummy.stat == DEAD)
				acted = TRUE
				break
		c_npc["moved"] = (get_turf(N) != start_t)
		c_npc["hp_before"] = hp0
		c_npc["hp_after"] = dummy.health
		c_npc["passed"] = acted
		qdel(dummy)
		break
	results["human_npc_routine"] = c_npc

	// 8. Turret tracks
	var/list/c_turret = list("found" = FALSE, "passed" = FALSE)
	for(var/obj/machinery/porta_turret/PT as anything in all_turrets)
		if(PT.machine_stat & (NOPOWER|BROKEN))
			continue
		var/turf/tloc = get_turf(PT)
		var/turf/spawn_t = wp256_open_turf_near(tloc, 2, 4)
		if(!spawn_t)
			continue
		c_turret["found"] = TRUE
		c_turret["turret"] = "[PT.type]"
		PT.on = TRUE
		PT.check_should_process()
		var/mob/living/carbon/human/dummy = new(spawn_t)
		dummy.faction = list("wp256_target_dummy")
		var/hp0 = dummy.health
		var/saw_raised = FALSE
		var/saw_hit = FALSE
		for(var/step in 1 to 20)
			sleep(0.5 SECONDS)
			if(PT.raised)
				saw_raised = TRUE
			if(dummy.health < hp0 || dummy.stat == DEAD)
				saw_hit = TRUE
				break
		c_turret["raised"] = saw_raised
		c_turret["damaged"] = saw_hit
		c_turret["hp_before"] = hp0
		c_turret["hp_after"] = dummy.health
		c_turret["passed"] = (saw_raised || saw_hit)
		qdel(dummy)
		break
	results["turret_tracks"] = c_turret

	results["side"] = side_label
	results["check_runtimes"] = GLOB.total_runtimes - rt0
	return results

/datum/controller/subsystem/rustdream_bench/proc/run_wp256_soak()
	var/list/job = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
	var/role = rd_has("handover", 3) ? RD_CALL("rd_ho_role")() : "none"
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/soak_seconds = text2num("[job["wp256_soak_seconds"] || 600]")
	var/list/soak_ruins = job["wp256_ruins"]
	if(!islist(soak_ruins) || !length(soak_ruins))
		soak_ruins = list(
			"lavaland_surface_syndicate_base1.dmm",
			"icemoon_underground_syndielab.dmm",
			"push_it.dmm",
			"lavaland_surface_xeno_nest.dmm",
		)
	var/list/selected = wp256_select_ruins(list("wp256_ruins" = soak_ruins))
	var/list/summary = list(
		"mode" = mode,
		"run_id" = run_id,
		"role" = role,
		"soak_seconds" = soak_seconds,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init_ms),
		"boot_runtimes" = GLOB.total_runtimes,
		"log_directory" = GLOB.log_directory,
	)

	if(role == "none")
		summary["error"] = "engine has no handover system at version 3"
	else if(role == "builder")
		rd_ho_prepare_builder(500000)
		var/list/cap_defaults = rd_ho_capture_defaults()
		for(var/idx in 1 to length(selected))
			var/list/row = selected[idx]
			var/datum/map_template/ruin/ruin = row["ruin"]
			var/id = row["id"]
			var/list/pad_info = wp256_alloc_pad(ruin, row["theme"], base_seed + idx)
			if(!pad_info)
				rustg_file_write("error", "[out_dir]/[id].ready")
				continue
			var/list/noop_offsets = rd_ho_template_noop_offsets(ruin)
			RD_CALL("rd_ho_mark")(list("rects" = list(pad_info["rect"])))
			wp256_build_ruin(ruin, pad_info, base_seed + idx)
			var/list/cap_spec = list(
				"rects" = list(pad_info["rect"]),
				"file" = "[out_dir]/[id].capture",
				"label" = id,
				"time" = world.time,
				"noop_turfs" = noop_offsets,
				"anchors" = list("ground_area" = pad_info["ground_area"]),
			)
			for(var/ck in cap_defaults)
				cap_spec[ck] = cap_defaults[ck]
			var/soak_cap_txt = RD_CALL("rd_ho_capture")(cap_spec)
			var/list/soak_cap = istext(soak_cap_txt) ? json_decode(soak_cap_txt) : null
			for(var/retry in 1 to 2)
				if(!islist(soak_cap) || !soak_cap["registrations"]?["sleeping_tasks"])
					break
				sleep(1.5 SECONDS)
				wp245_settle()
				cap_spec["time"] = world.time
				soak_cap_txt = RD_CALL("rd_ho_capture")(cap_spec)
				soak_cap = istext(soak_cap_txt) ? json_decode(soak_cap_txt) : null
			rustg_file_write("ok", "[out_dir]/[id].ready")
			wp256_cleanup_pad(pad_info)
		summary["total_runtimes_end"] = GLOB.total_runtimes
		rustg_file_write(json_encode(summary), "[out_dir]/builder_summary.json")
		shutdown()
		return
	else
		sleep(3 SECONDS)
		summary["quiet_sec"] = wait_for_post_init_quiet(25)
		summary["builder_start"] = RD_CALL("rd_ho_builder_start")(120000)

		var/list/installed_entries = list()
		var/list/normal_entries = list()
		var/list/setup_records = list()

		for(var/idx in 1 to length(selected))
			var/list/row = selected[idx]
			var/datum/map_template/ruin/ruin = row["ruin"]
			var/id = row["id"]
			var/waited = 0
			while(!rustg_file_exists("[out_dir]/[id].ready") && waited < 10 MINUTES)
				sleep(world.tick_lag * 4)
				waited += world.tick_lag * 4

			// Install builder capture on Installed Pad
			var/list/inst_pad = wp256_alloc_pad(ruin, row["theme"], base_seed + idx)
			var/rt_i0 = GLOB.total_runtimes
			var/list/ires = rd_ho_install_ruin("[out_dir]/[id].capture", inst_pad["corner"], ruin, list("ground_area" = inst_pad["ground_area"]))
			wp245_settle()
			var/inst_rt = GLOB.total_runtimes - rt_i0
			if(ires["ok"])
				installed_entries += list(list("id" = id, "ruin" = ruin, "pad" = inst_pad))

			// Build normal control ruin on Control Pad
			var/list/ctrl_pad = wp256_alloc_pad(ruin, row["theme"], base_seed + idx)
			var/rt_n0 = GLOB.total_runtimes
			var/list/nres = wp256_build_ruin(ruin, ctrl_pad, base_seed + idx)
			var/ctrl_rt = GLOB.total_runtimes - rt_n0
			normal_entries += list(list("id" = id, "ruin" = ruin, "pad" = ctrl_pad))

			setup_records += list(list(
				"id" = id,
				"install_ok" = !!ires["ok"],
				"install_refused" = !!ires["refused"],
				"install_stage" = ires["stage"],
				"install_refusals" = ires["prepare"]?["refusals"] || ires["install"]?["refusals"],
				"install_runtimes" = inst_rt,
				"normal_runtimes" = ctrl_rt,
				"install_rect" = inst_pad["rect"],
				"normal_rect" = ctrl_pad["rect"],
				"install_joins" = ires["joins"],
				"normal_build" = nres,
			))

		summary["setup"] = setup_records

		// Keep AI controllers and human NPC Life() awake on both installed and control z-levels
		// (matches having a player present on the planet level during checks and the 10-min soak).
		var/list/soak_sentinels = list()
		var/list/wake_zs = list()
		for(var/list/entry as anything in (installed_entries + normal_entries))
			var/wz = entry["pad"]["rect"][3]
			if(!wake_zs["[wz]"])
				wake_zs["[wz]"] = wz
				var/mob/dead/observer/sent = new(locate(1, 1, wz))
				LISTASSERTLEN(SSmobs.clients_by_zlevel, wz, list())
				SSmobs.clients_by_zlevel[wz] |= sent
				soak_sentinels["[wz]"] = sent
				for(var/datum/ai_controller/aic as anything in GLOB.ai_controllers_by_zlevel[wz])
					if(!QDELETED(aic))
						aic.set_ai_status(aic.get_expected_ai_status())

		summary["behavior_installed"] = wp256_run_behavior_checks(installed_entries, "installed")
		summary["behavior_normal"] = wp256_run_behavior_checks(normal_entries, "normal")

		// 10-minute live soak with both installed and control ruins alive!
		var/soak_rt0 = GLOB.total_runtimes
		var/soak_start_wt = world.time
		var/list/samples = list()
		var/step_sec = 30
		var/steps = max(1, round(soak_seconds / step_sec))
		for(var/s in 1 to steps)
			sleep(step_sec SECONDS)
			samples += list(list(
				"elapsed_ds" = world.time - soak_start_wt,
				"world_time" = world.time,
				"total_runtimes" = GLOB.total_runtimes,
				"soak_runtimes" = GLOB.total_runtimes - soak_rt0,
				"cpu" = world.cpu,
				"map_cpu" = world.map_cpu,
			))
			log_world("wp256_soak: [s]/[steps] elapsed=[(world.time - soak_start_wt) / 10]s soak_runtimes=[GLOB.total_runtimes - soak_rt0] cpu=[world.cpu]")
		summary["soak_elapsed_ds"] = world.time - soak_start_wt
		summary["soak_runtimes"] = GLOB.total_runtimes - soak_rt0
		summary["soak_samples"] = samples

		for(var/zk in soak_sentinels)
			var/wz = text2num(zk)
			var/mob/sent = soak_sentinels[zk]
			if(wz >= 1 && wz <= length(SSmobs.clients_by_zlevel))
				SSmobs.clients_by_zlevel[wz] -= sent
			qdel(sent)

	summary["total_runtimes_end"] = GLOB.total_runtimes
	summary["world_time_end"] = world.time
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp256: soak COMPLETE")
	sleep(2)
	shutdown()
#endif
