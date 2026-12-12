/**
 * Background planet ruin builder service and live planet hand-over integration.
 *
 * Behind the default-OFF `rustdream_ruin_builder` config switch:
 * - The builder world builds eligible planet ruin templates on a clean 2-slot reusable
 *   scratch z-level and publishes each single-use capture into the in-memory engine pool.
 * - Live planet builds push their exact worker-planned ruin demand as soon as the terrain
 *   worker finishes, then install ruins from the pool in tick-respecting detached slices
 *   followed by an atomic turf swap and semantic joins.
 * - Any empty pool entry, refusal, skipped template, micro-ruin, or non-surface z-level
 *   falls back cleanly to normal DM ruin loading in the same place and tick budget.
 */

/// Default-OFF switch for building planet ruins in a background builder world.
/datum/config_entry/flag/rustdream_ruin_builder

/// Minimum template area (width * height) eligible for builder hand-over.
/// Skips tiny micro-ruins (3x3, 4x4, 5x5) that load in ~10-17 ms in DM while still
/// offloading 7x5 (35 tiles) and all medium/large ruins.
#define RD_RUIN_BUILDER_MIN_TILES 30

/// Default in-memory pool ceiling in bytes (256 MiB).
#define RD_RUIN_BUILDER_POOL_MAX_BYTES 268435456

/// Target wall budget (ms) for each detached install step slice on the live thread.
#define RD_RUIN_BUILDER_STEP_MS 6

/// Builder scratch z-level -> active zone band override for SSovermap_zones.
GLOBAL_LIST_EMPTY(rd_builder_pad_zone)

/// Ruin template suffixes excluded from builder hand-over (always use normal DM load).
GLOBAL_LIST_INIT(rd_ruin_builder_skip_suffixes, list(
	"icemoon_underground_abandoned_plasma_facility.dmm" = TRUE,
	"icemoon_underground_frozen_comms.dmm" = TRUE,
	"wasteland_surface_camp_saloon.dmm" = TRUE,
))

/// TRUE only inside the background builder world process thread.
/// Safe to call before logger/config initialization (e.g. from /world/proc/SetupLogs).
/proc/rd_ho_is_builder()
	if(!rd_api())
		return FALSE
	var/static/cached = -1
	if(cached == -1)
		var/list/caps = RD_CALL("rd_caps")()
		cached = (islist(caps) && isnum(caps["handover"]) && caps["handover"] >= 3 && RD_CALL("rd_ho_role")() == "builder") ? 1 : 0
	return cached == 1

/// Scrub an existing live turf's elements, components, signals, timers, air, and lighting
/// right before a handover commit raw-replaces the turf in place. Without this, replacing
/// a live terrain turf (e.g. a beach water turf carrying /datum/element/immerse) wipes the
/// turf's _listen_lookup while leaving the coordinate orphaned in the element's tables.
/proc/rd_ho_scrub_replaced_turf(turf/tile, native_light, renderer_owned)
	if((tile.datum_flags & DF_ISPROCESSING) && SSobj)
		STOP_PROCESSING(SSobj, tile)
	tile.scrub_datum_state_for_raw_swap()
	if(tile._listen_lookup || length(tile._signal_procs))
		tile._clear_signal_refs(releasing_coordinate = TRUE)
	if(tile._active_timers)
		var/list/old_timers = tile._active_timers
		tile._active_timers = null
		for(var/datum/timedevent/timer as anything in old_timers)
			if(timer.spent && !(timer.flags & TIMER_DELETE_ME))
				continue
			qdel(timer)
	if(isopenturf(tile))
		var/turf/open/open_tile = tile
		if(open_tile.excited || open_tile.excited_group)
			SSair.remove_from_active(open_tile)
	SSair.adjacent_rebuild -= tile
	if(length(tile.atmos_adjacent_turfs))
		for(var/turf/sub_turf as anything in tile.atmos_adjacent_turfs)
			sub_turf.atmos_adjacent_turfs?.Remove(tile)
		tile.atmos_adjacent_turfs.Cut()
	if(isspaceturf(tile))
		GLOB.starlight -= tile
	var/datum/lighting_object/old_holder = renderer_owned ? RD_CALL("rd_light_dm_holder")(tile) : tile.lighting_object
	if(old_holder)
		qdel(old_holder, force = TRUE)
	if(!native_light && (tile.light || length(tile.light_sources) || tile.lighting_corner_NE || tile.lighting_corner_NW || tile.lighting_corner_SE || tile.lighting_corner_SW))
		tile.scrub_lighting_for_teardown()
	if(native_light && tile.rd_light_registered)
		tile.rd_remove_light()

/// TRUE when the background builder world should skip heavy overmap/NPC-ship boot work.
/proc/rd_ho_builder_fast_boot()
	if(!rd_ho_is_builder())
		return FALSE
#ifdef RUSTDREAM_BENCH
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job))
			var/m = "[job["mode"]]"
			if(findtext(m, "wp245_") == 1 || findtext(m, "wp256_") == 1)
				return FALSE
#endif
	return TRUE

/// TRUE on the live world when the config switch, native lighting, and v4 engine pool/session API are active.
/proc/rd_ruin_builder_enabled()
	if(!CONFIG_GET(flag/rustdream_ruin_builder) || !rd_has("handover", 4) || rd_ho_is_builder())
		return FALSE
	if(SSlighting?.rd_configured && !SSlighting.rd_native)
		return FALSE
	return TRUE

/// Whether a ruin template is eligible for builder pre-building and hand-over.
/proc/rd_ruin_builder_eligible(datum/map_template/ruin/ruin)
	if(!istype(ruin))
		return FALSE
	if(ruin.ruin_type == ZTRAIT_SPACE_RUINS)
		return FALSE
	if(ruin.width * ruin.height < RD_RUIN_BUILDER_MIN_TILES)
		return FALSE
	if(ruin.width > 80 || ruin.height > 80)
		return FALSE
	if(GLOB.rd_ruin_builder_skip_suffixes[ruin.suffix])
		return FALSE
	if(ruin.rd_needs_lower_level())
		return FALSE
	return TRUE

/// Map a planet ruin template to the builder's theme key.
/proc/rd_ruin_theme_for_template(datum/map_template/ruin/ruin)
	if(!istype(ruin))
		return "lava"
	switch(ruin.ruin_type)
		if(ZTRAIT_ICE_RUINS)
			return "ice_surface"
		if(ZTRAIT_ICE_RUINS_UNDERGROUND)
			return "ice_underground"
		if(ZTRAIT_BEACH_RUINS)
			return "beach"
		if(ZTRAIT_JUNGLE_RUINS)
			return "jungle"
		if(ZTRAIT_WASTELAND_RUINS)
			return "wasteland"
		if(ZTRAIT_LAVA_RUINS)
			return "lava"
	var/tpath = "[ruin.type]"
	if(findtext(tpath, "/icemoon/underground"))
		return "ice_underground"
	if(findtext(tpath, "/icemoon"))
		return "ice_surface"
	if(findtext(tpath, "/beach"))
		return "beach"
	if(findtext(tpath, "/jungle"))
		return "jungle"
	if(findtext(tpath, "/wasteland"))
		return "wasteland"
	return "lava"

/// Theme-accurate ground turf and planet surface area for builder scratch pads.
/proc/rd_ruin_builder_theme_ground(theme)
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

/// Resolve the overmap danger band matching live ruin loot and NPC zone scalers.
/proc/rd_ruin_builder_zone_band(obj/structure/overmap/planet/owner, turf/corner)
	var/band = corner ? SSovermap_zones?.get_zone_type_anywhere(corner) : null
	if(isnull(band) && owner)
		band = SSovermap_zones?.get_zone_type_anywhere(get_turf(owner))
	if(isnull(band) && owner)
		band = owner.get_effective_zone_band()
	return band || ZONE_YELLOW

/// Canonical pool key combining exact template type and overmap zone danger band.
/proc/rd_ruin_builder_pool_key(datum/map_template/ruin/ruin, zone_band)
	return "[ruin.type]|[zone_band || ZONE_YELLOW]"

/// Wait for smoothing, air adjacency/rebuild, and native lighting to settle in the builder world.
/proc/rd_builder_settle(cap = 60 SECONDS)
	var/start = world.time
	var/idle = 0
	while(world.time < start + cap)
		var/busy = length(SSicon_smooth.smooth_queue) || length(SSicon_smooth.deferred)
		busy ||= length(SSair.adjacent_rebuild) || length(SSair.rebuild_queue) || length(SSair.expansion_queue)
		busy ||= SSlighting.rd_native && (SSlighting.rd_render_idle_tick <= start || length(SSlighting.rd_dirty_overlay_cells) || length(SSlighting.rd_overlay_queue))
		if(busy)
			idle = 0
		else if(++idle >= 2)
			return world.time - start
		sleep(world.tick_lag)
	return -1

/// Run map_generator on any ruin areas containing genturfs inside rect (mirrors planet.dm generate_ruin_terrain).
/proc/rd_builder_generate_ruin_genturfs(list/rect)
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
		var/datum/map_generator/prototype = ruin_area.map_generator
		var/gen_type = ispath(prototype) ? prototype : prototype.type
		var/datum/map_generator/gen = new gen_type()
		if(istype(gen))
			gen.generate_terrain(gen_turfs, ruin_area)
			qdel(gen)
			generated++
		if(ruin_area.static_lighting)
			var/renderer_owned = SSlighting.rd_native && SSlighting.rd_renderer_owned
			for(var/turf/tile as anything in gen_turfs)
				var/has_recv = renderer_owned ? tile.rd_light_receiver() : !QDELETED(tile.lighting_object)
				if(!has_recv && tile.rd_wants_light_receiver())
					tile.lighting_build_overlay()
	return generated

SUBSYSTEM_DEF(rd_ruin_builder)
	name = "RustDream Ruin Builder"
	flags = SS_NO_FIRE
	init_stage = INITSTAGE_MAX
	dependencies = list(
		/datum/controller/subsystem/mapping,
		/datum/controller/subsystem/overmap,
		/datum/controller/subsystem/overmap_zones,
		/datum/controller/subsystem/lighting,
	)

	var/rules_ready = FALSE
	var/builder_started = FALSE
	var/builder_z = 0
	var/builder_slot = 0
	var/list/templates_by_type
	var/list/noop_cache
	/// Most recently demanded theme|band pairs (kept warm at higher per-kind floors).
	var/list/hot_themes
	/// When TRUE (explicit bench warmup), refresh_background_targets keeps only those themes.
	var/hot_themes_exclusive = FALSE

	// Live-side runtime telemetry
	var/live_hits = 0
	var/live_misses = 0
	var/live_refusals = 0
	var/live_aborts = 0
	var/live_max_slice_ms = 0
	var/live_total_install_ms = 0
	var/list/last_refusals

/datum/controller/subsystem/rd_ruin_builder/Initialize()
	templates_by_type = list()
	noop_cache = list()
	hot_themes = list()
	for(var/rname in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[rname]
		if(istype(ruin))
			templates_by_type["[ruin.type]"] = ruin

	if(rd_ho_is_builder())
		if(!rd_ho_builder_fast_boot())
			return SS_INIT_NO_NEED
		Master.sleep_offline_after_initializations = FALSE
		CONFIG_SET(flag/toast_notification_on_init, FALSE)
		SSticker.delay_end = TRUE
		SSticker.roundend_check_paused = TRUE
		SSticker.start_immediately = TRUE
		INVOKE_ASYNC(src, PROC_REF(builder_service_loop))
		return SS_INIT_SUCCESS

	if(!rd_ruin_builder_enabled())
		return SS_INIT_NO_NEED

	ensure_live_started()
	return SS_INIT_SUCCESS

/datum/controller/subsystem/rd_ruin_builder/Shutdown()
	if(builder_started && !rd_ho_is_builder() && rd_has("handover", 4))
		RD_CALL("rd_ho_builder_stop")()
		builder_started = FALSE
	return ..()

/// Start the live-side rule cache, pool config, background targets, and builder world (idempotent).
/datum/controller/subsystem/rd_ruin_builder/proc/ensure_live_started()
	if(!rd_ruin_builder_enabled())
		return FALSE
	if(!rules_ready)
		RD_CALL("rd_ho_set_rules")(list(
			"rules" = rd_ho_ruin_rules(),
			"allow_positional" = rd_ho_allow_positional(),
			"time_fields" = rd_ho_time_fields(),
			"strict" = TRUE,
		))
		RD_CALL("rd_ho_pool_configure")(list(
			"max_bytes" = RD_RUIN_BUILDER_POOL_MAX_BYTES,
		))
		rules_ready = TRUE
	refresh_background_targets()
	if(!builder_started)
		var/res = RD_CALL("rd_ho_builder_start")(20000000)
		if(res)
			builder_started = TRUE
			log_mapping("SSrd_ruin_builder: started background planet ruin builder")
		else
			log_mapping("SSrd_ruin_builder: could not start background ruin builder (set RUSTYOND_BUILDER_WORLD=1)")
	return builder_started

/// Silence background subsystems the builder world never needs so idle CPU stays near zero.
/datum/controller/subsystem/rd_ruin_builder/proc/disable_unused_builder_subsystems()
	var/list/to_quiet = list(
		SSovermap,
		SSovermap_zones,
		SSnpc_ships,
		SSweather,
		SSvote,
		SSplanet_mobs,
		SSserver_maint,
		SSshuttle,
		SSblackbox,
		SSevents,
	)
	for(var/datum/controller/subsystem/ss as anything in to_quiet)
		if(istype(ss))
			ss.can_fire = FALSE
			ss.flags |= SS_NO_FIRE

/// Promote a recently charted planet theme|band to the front of background refill targets
/// so back-to-back waves of the same biome stay warm instead of diluting into cold themes.
/datum/controller/subsystem/rd_ruin_builder/proc/mark_theme_hot(ruin_trait, band)
	if(!rd_ruin_builder_enabled() || !ruin_trait)
		return
	var/resolved_band = band || ZONE_YELLOW
	var/tb_key = "[ruin_trait]|[resolved_band]"
	if(!islist(hot_themes))
		hot_themes = list()
	var/already_front = length(hot_themes) && hot_themes[1] == tb_key
	hot_themes -= tb_key
	hot_themes.Insert(1, tb_key)
	if(length(hot_themes) > 4)
		hot_themes.Cut(5)
	if(!already_front && !hot_themes_exclusive)
		refresh_background_targets()

/// Resolve the ruin trait constant for a planet contact.
/proc/rd_ruin_trait_for_planet(obj/structure/overmap/planet/P)
	if(!istype(P) || !P.planet)
		return null
	var/theme = initial(P.planet.ruin_type)
	if(!theme)
		var/datum/planet/pt = initial(P.planet.planet_template)
		if(ispath(pt, /datum/planet))
			var/datum/planet_ruins/rs = initial(pt.ruin_settings)
			if(ispath(rs, /datum/planet_ruins))
				theme = initial(rs.theme)
	return theme

/// Publish background prewarm targets based on hot charted themes first, then overmap planets.
/datum/controller/subsystem/rd_ruin_builder/proc/refresh_background_targets(list/extra_themes_bands, exclusive = FALSE)
	if(!rd_ruin_builder_enabled())
		return 0
	hot_themes_exclusive = !!exclusive
	var/list/ordered_tb = list()
	var/list/hot_set = list()
	if(!exclusive && islist(hot_themes))
		for(var/tb_key in hot_themes)
			var/list/parts = splittext(tb_key, "|")
			if(length(parts) >= 2)
				ordered_tb[tb_key] = list(parts[1], text2num(parts[2]) || ZONE_YELLOW)
				hot_set[tb_key] = TRUE
	if(islist(extra_themes_bands))
		for(var/list/pair as anything in extra_themes_bands)
			if(length(pair) >= 2)
				var/tb_key = "[pair[1]]|[pair[2]]"
				ordered_tb[tb_key] = list(pair[1], pair[2])
				if(exclusive)
					hot_set[tb_key] = TRUE
	if(!exclusive && length(GLOB.overmap_planets))
		for(var/obj/structure/overmap/planet/P as anything in GLOB.overmap_planets)
			if(!P.is_terrain_planet() || !P.planet)
				continue
			var/theme = rd_ruin_trait_for_planet(P)
			if(!theme)
				continue
			var/band = rd_ruin_builder_zone_band(P)
			var/tb_key = "[theme]|[band]"
			if(!ordered_tb[tb_key])
				ordered_tb[tb_key] = list(theme, band)
	// Fallback default warm targets if no planets were on the overmap yet.
	if(!length(ordered_tb))
		ordered_tb["[ZTRAIT_BEACH_RUINS]|[ZONE_YELLOW]"] = list(ZTRAIT_BEACH_RUINS, ZONE_YELLOW)
		ordered_tb["[ZTRAIT_ICE_RUINS]|[ZONE_YELLOW]"] = list(ZTRAIT_ICE_RUINS, ZONE_YELLOW)

	var/list/rows = list()
	var/list/seen_keys = list()
	var/list/cold_buckets = list()
	for(var/tb_key in ordered_tb)
		var/list/pair = ordered_tb[tb_key]
		var/ruin_trait = pair[1]
		var/band = pair[2]
		var/is_hot = !!hot_set[tb_key]
		var/list/tbl = SSmapping.themed_ruins?[ruin_trait]
		if(!islist(tbl))
			continue
		var/small_theme = (length(tbl) <= 10)
		var/list/bucket = list()
		for(var/rname in tbl)
			var/datum/map_template/ruin/ruin = tbl[rname]
			if(!rd_ruin_builder_eligible(ruin))
				continue
			var/pkey = rd_ruin_builder_pool_key(ruin, band)
			if(seen_keys[pkey])
				continue
			seen_keys[pkey] = TRUE
			var/target = 1
			if(small_theme)
				target = (exclusive || is_hot) ? 16 : 2
			else if(ruin.allow_duplicates)
				if(ruin.width * ruin.height <= 100)
					target = exclusive ? 20 : (is_hot ? 6 : 2)
				else
					target = exclusive ? 3 : (is_hot ? 3 : 1)
			else if(is_hot)
				target = 2
			var/list/row = list(pkey, "[ruin.type]", rd_ruin_theme_for_template(ruin), band, target)
			if(is_hot)
				rows += list(row)
			else
				bucket += list(row)
		if(length(bucket))
			cold_buckets += list(bucket)
	// Interleave cold overmap themes round-robin so roundstart idle prewarm covers every
	// theme (beach, ice, lava, jungle, wasteland) instead of filling one theme first.
	var/max_bucket_len = 0
	for(var/list/b as anything in cold_buckets)
		max_bucket_len = max(max_bucket_len, length(b))
	for(var/bi in 1 to max_bucket_len)
		for(var/list/b as anything in cold_buckets)
			if(bi <= length(b))
				rows += list(b[bi])
	return RD_CALL("rd_ho_pool_set_targets")(rows)

/// Builder-side 2-slot reusable scratch pad on a single dedicated z-level (zero z-level growth).
/datum/controller/subsystem/rd_ruin_builder/proc/builder_prepare_pad(datum/map_template/ruin/ruin, theme, band)
	var/margin = 12
	var/full_w = ruin.width + margin * 2
	var/full_h = ruin.height + margin * 2
	if(full_w > 104 || full_h > 104)
		return null
	if(!builder_z)
		var/datum/space_level/lvl = SSmapping.add_new_zlevel("RD Ruin Builder Scratch", list())
		if(!lvl)
			return null
		builder_z = lvl.z_value
	builder_slot = (builder_slot % 2) + 1
	var/bx = (builder_slot == 1) ? 16 : 132
	var/by = 16
	var/bz = builder_z
	GLOB.rd_builder_pad_zone["[bz]"] = band || ZONE_YELLOW
	var/turf/bl = locate(bx, by, bz)
	var/turf/tr = locate(bx + full_w - 1, by + full_h - 1, bz)
	var/list/theme_info = rd_ruin_builder_theme_ground(theme)
	var/area_type = theme_info["area"]
	var/turf_type = theme_info["turf"]
	var/area/ground_area = new_planet_ruin_area(area_type)
	// Belt-and-suspenders: ensure zero stale movables survive on a reused scratch pad slot
	// before ground preparation and `rd_ho_mark`.
	for(var/turf/tile as anything in block(bl, tr))
		if(length(tile.contents))
			for(var/atom/movable/stray as anything in tile.contents.Copy())
				if(!QDELETED(stray))
					qdel(stray, force = TRUE)
				if(!QDELETED(stray) && stray.loc == tile)
					stray.moveToNullspace()
		tile.change_area(tile.loc, ground_area)
		tile.ChangeTurf(turf_type, turf_type, flags = CHANGETURF_IGNORE_AIR)
	rd_builder_settle()
	var/turf/corner = locate(bl.x + margin, bl.y + margin, bz)
	return list(
		"ground_area" = ground_area,
		"corner" = corner,
		"rect" = list(corner.x, corner.y, bz, ruin.width, ruin.height),
		"full_rect" = list(bl.x, bl.y, bz, full_w, full_h),
	)

/datum/controller/subsystem/rd_ruin_builder/proc/builder_cleanup_pad(list/pad_info)
	if(!islist(pad_info))
		return
	var/list/fr = pad_info["full_rect"]
	var/turf/bl = locate(fr[1], fr[2], fr[3])
	var/turf/tr = locate(fr[1] + fr[4] - 1, fr[2] + fr[5] - 1, fr[3])
	var/area/space_area = GLOB.areas_by_type[/area/space]
	var/area/ground_area = pad_info["ground_area"]
	var/list/extra_areas = list()
	for(var/turf/tile as anything in block(bl, tr))
		var/area/ta = tile.loc
		if(istype(ta) && ta != space_area && ta != ground_area && !(ta.area_flags & UNIQUE_AREA))
			extra_areas[ta] = TRUE
	// Multi-pass pad cleanup: handles items dropped during Destroy() and force-deletes
	// `/obj/docking_port` (whose Destroy(force = FALSE) returns QDEL_HINT_LETMELIVE) plus
	// any survivor from pass 2 onwards so a scratch slot never leaks into subsequent ruins.
	for(var/pass in 1 to 4)
		var/list/to_del = list()
		for(var/turf/tile as anything in block(bl, tr))
			for(var/atom/movable/thing as anything in tile.contents)
				if(!QDELETED(thing))
					to_del += thing
		if(!length(to_del))
			break
		for(var/atom/movable/thing as anything in to_del)
			if(QDELETED(thing))
				continue
			if(istype(thing, /obj/structure/transit_tube/station))
				var/obj/structure/transit_tube/station/st = thing
				st.open_status = -1
			else if(istype(thing, /obj/structure/transit_tube_pod))
				var/obj/structure/transit_tube_pod/pod = thing
				pod.moving = TRUE
			else if(istype(thing, /obj/machinery/duct))
				var/obj/machinery/duct/duct = thing
				duct.drop_on_wrench = null
			else if(istype(thing, /obj/structure/ash_walker_eggshell))
				var/obj/structure/ash_walker_eggshell/shell = thing
				if(shell.egg && shell.egg.loc == shell)
					QDEL_NULL(shell.egg)
			var/force_del = (pass >= 2) || istype(thing, /obj/docking_port)
			qdel(thing, force = force_del)
			if(pass == 4 && !QDELETED(thing) && isturf(thing.loc))
				thing.moveToNullspace()
	var/native_light = !!SSlighting.rd_native
	var/renderer_owned = native_light && !!SSlighting.rd_renderer_owned
	for(var/turf/tile as anything in block(bl, tr))
		if(space_area && tile.loc != space_area)
			tile.change_area(tile.loc, space_area)
		rd_ho_scrub_replaced_turf(tile, native_light, renderer_owned)
		tile.rcd_memory = null
		tile.blueprint_data = null
		tile.explosion_throw_details = null
		tile.dynamic_lumcount = 0
		tile.weak_reference = null
		new /turf/open/space/basic(tile)
	if(istype(ground_area) && !QDELETED(ground_area))
		qdel(ground_area)
	for(var/area/ea as anything in extra_areas)
		if(!QDELETED(ea) && !length(ea.contents))
			qdel(ea)
	rd_builder_settle()

/// Cached template noop offsets (immutable per template).
/datum/controller/subsystem/rd_ruin_builder/proc/get_noop_offsets(datum/map_template/ruin/ruin)
	var/key = "[ruin.type]"
	var/list/cached = noop_cache[key]
	if(!isnull(cached))
		return cached
	var/list/offsets = rd_ho_template_noop_offsets(ruin)
	noop_cache[key] = offsets
	return offsets

/// Main service loop running inside the background builder world.
/datum/controller/subsystem/rd_ruin_builder/proc/builder_service_loop()
	UNTIL(Master.init_stage_completed >= INITSTAGE_MAX && SSticker.current_state == GAME_STATE_PLAYING)
	sleep(world.tick_lag * 2)
	disable_unused_builder_subsystems()
	rd_ho_prepare_builder(500000)
	var/list/cap_defaults = rd_ho_capture_defaults()
	while(TRUE)
		GLOB.rd_force_ruin_area_instancing = FALSE
		var/list/work = RD_CALL("rd_ho_pool_next")(250)
		if(!islist(work))
			sleep(world.tick_lag)
			continue
		if(work["stop"])
			log_world("SSrd_ruin_builder: stop requested, shutting down builder world")
			shutdown()
			return
		var/pkey = work["key"]
		var/tpath = work["type"]
		var/theme = work["theme"]
		var/band = work["band"] || ZONE_YELLOW
		var/datum/map_template/ruin/ruin = templates_by_type[tpath]
		if(!istype(ruin))
			RD_CALL("rd_ho_pool_cancel_inflight")(pkey)
			sleep(world.tick_lag)
			continue

		var/list/pad_info = builder_prepare_pad(ruin, theme, band)
		if(!pad_info)
			RD_CALL("rd_ho_pool_cancel_inflight")(pkey)
			sleep(world.tick_lag)
			continue

		var/list/noop_offsets = get_noop_offsets(ruin)
		var/turf/corner = pad_info["corner"]
		var/list/rect = pad_info["rect"]
		RD_CALL("rd_ho_mark")(list("rects" = list(rect)))

		rustg_time_reset("rd_ho_b")
		GLOB.rd_force_ruin_area_instancing = TRUE
		planet_ruin_area_instancing_begin(corner.z)
		var/list/bounds = ruin.load(corner)
		planet_ruin_area_instancing_end(corner.z)
		GLOB.rd_force_ruin_area_instancing = FALSE

		if(!length(bounds))
			RD_CALL("rd_ho_pool_cancel_inflight")(pkey)
			builder_cleanup_pad(pad_info)
			sleep(world.tick_lag)
			continue

		rd_builder_generate_ruin_genturfs(rect)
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
		rd_builder_settle()
		var/build_ms = rustg_time_milliseconds("rd_ho_b")

		var/list/cap_spec = list(
			"rects" = list(rect),
			"pool_key" = pkey,
			"build_ms" = build_ms,
			"label" = pkey,
			"time" = world.time,
			"noop_turfs" = noop_offsets,
			"anchors" = list("ground_area" = pad_info["ground_area"]),
		)
		for(var/ck in cap_defaults)
			cap_spec[ck] = cap_defaults[ck]

		var/list/cap_res = RD_CALL("rd_ho_capture")(cap_spec)
		for(var/retry in 1 to 2)
			if(!islist(cap_res) || !cap_res["sleeping_tasks"])
				break
			sleep(1.5 SECONDS)
			rd_builder_settle()
			cap_spec["time"] = world.time
			cap_res = RD_CALL("rd_ho_capture")(cap_spec)
		if(!islist(cap_res) || !cap_res["stored"])
			RD_CALL("rd_ho_pool_cancel_inflight")(pkey)

		builder_cleanup_pad(pad_info)
		sleep(world.tick_lag)

// ============================================================================
// Live-planet demand push and tick-respecting sliced installation
// ============================================================================

/// Compute Chebyshev distance from either landing berth directly from a worker row offset
/// (low_x and low_y cancel out, so this matches rd_ruin_site/distance_from_berths before minting).
/proc/rd_ruin_row_berth_distance(list/row, datum/map_template/ruin/ruin)
	var/first_x = RESERVE_DOCK_DEFAULT_PADDING + 1
	var/first_y = RESERVE_DOCK_DEFAULT_PADDING + 1
	var/second_x = first_x + RESERVE_DOCK_MAX_SIZE_LONG + RESERVE_DOCK_DEFAULT_PADDING
	var/cx = row[1]
	var/cy = row[2]
	var/right = cx + ruin.width - 1
	var/top = cy + ruin.height - 1
	var/dy = max(0, first_y - top, cy - (first_y + RESERVE_DOCK_MAX_SIZE_SHORT - 1))
	var/first_dx = max(0, first_x - right, cx - (first_x + RESERVE_DOCK_MAX_SIZE_LONG - 1))
	var/second_dx = max(0, second_x - right, cx - (second_x + RESERVE_DOCK_MAX_SIZE_LONG - 1))
	return max(dy, min(first_dx, second_dx))

/// Decrement one planned ruin from this plan's active pool demand (on pool take or DM fallback).
/datum/rd_planet_plan/proc/rd_ho_consume_demand(pkey)
	if(!rd_ho_demand_pushed || !pkey || !rd_has("handover", 6))
		return
	if(!RD_CALL("rd_ho_pool_consume")("[REF(src)]|near", pkey))
		RD_CALL("rd_ho_pool_consume")("[REF(src)]|def", pkey)

/// Cancel all remaining unbuilt demand & eviction pins owned by this planet plan.
/datum/rd_planet_plan/proc/rd_ho_cancel_demand()
	if(!rd_ho_demand_pushed)
		return
	rd_ho_demand_pushed = FALSE
	rd_ho_demand_priority = 99
	if(rd_has("handover", 6))
		RD_CALL("rd_ho_pool_cancel_owner")("[REF(src)]|near")
		RD_CALL("rd_ho_pool_cancel_owner")("[REF(src)]|def")

/// Push this planet's exact worker-planned ruins to the background builder as soon as the
/// terrain worker finishes, giving the builder a full terrain-commit head start.
/// Near ruins (within berth ready radius) are prioritized ahead of deferred ruins.
/datum/rd_planet_plan/proc/rd_request_builder_ruins(obj/structure/overmap/planet/owner, priority_near = 0, priority_deferred = 1)
	if(!rd_ruin_builder_enabled() || !job || !islist(info))
		return 0
	var/count = info["ruins"]
	if(!count || count <= 0)
		return 0
	if(!SSrd_ruin_builder?.ensure_live_started())
		return 0
	if(rd_ho_demand_pushed && priority_near >= rd_ho_demand_priority)
		return 0

	var/list/templates = list()
	for(var/rname in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[rname]
		templates[ruin.type] = ruin

	if(!islist(planned_ruin_rows))
		planned_ruin_rows = list()
		var/consumed = 0
		while(consumed < count)
			var/list/rows = RD_CALL("rd_planet_take")(job, "ruins", min(count - consumed, 32))
			if(!length(rows) || length(rows) > count - consumed)
				planned_ruin_rows = null
				return 0
			for(var/list/row as anything in rows)
				consumed++
				planned_ruin_rows += list(row)

	var/list/near_by_type = list()
	var/list/def_by_type = list()
	var/list/template_for_type = list()
	var/first_trait = null
	for(var/list/row as anything in planned_ruin_rows)
		var/datum/map_template/ruin/ruin = length(row) == 4 ? templates[row[4]] : null
		if(!ruin || !rd_ruin_builder_eligible(ruin))
			continue
		var/tkey = "[ruin.type]"
		template_for_type[tkey] = ruin
		if(!first_trait)
			first_trait = ruin.ruin_type
		var/dist = rd_ruin_row_berth_distance(row, ruin)
		if(dist <= 32)
			near_by_type[tkey] = (near_by_type[tkey] || 0) + 1
		else
			def_by_type[tkey] = (def_by_type[tkey] || 0) + 1

	if(!length(near_by_type) && !length(def_by_type))
		return 0
	var/band = rd_ruin_builder_zone_band(owner)
	var/planet_trait = rd_ruin_trait_for_planet(owner) || first_trait
	if(planet_trait)
		SSrd_ruin_builder.mark_theme_hot(planet_trait, band)

	var/list/near_reqs = list()
	for(var/tkey in near_by_type)
		var/datum/map_template/ruin/ruin = template_for_type[tkey]
		near_reqs += list(list(
			rd_ruin_builder_pool_key(ruin, band),
			tkey,
			rd_ruin_theme_for_template(ruin),
			band,
			near_by_type[tkey],
		))
	var/list/def_reqs = list()
	for(var/tkey in def_by_type)
		var/datum/map_template/ruin/ruin = template_for_type[tkey]
		def_reqs += list(list(
			rd_ruin_builder_pool_key(ruin, band),
			tkey,
			rd_ruin_theme_for_template(ruin),
			band,
			def_by_type[tkey],
		))

	rd_ho_demand_pushed = TRUE
	rd_ho_demand_priority = priority_near
	var/pushed = 0
	if(rd_has("handover", 6))
		if(length(near_reqs))
			pushed += RD_CALL("rd_ho_pool_request")(near_reqs, "[REF(src)]|near", priority_near)
		if(length(def_reqs))
			pushed += RD_CALL("rd_ho_pool_request")(def_reqs, "[REF(src)]|def", priority_deferred)
	else
		var/list/all_reqs = near_reqs + def_reqs
		pushed = RD_CALL("rd_ho_pool_request")(all_reqs)
	return pushed

/// Check whether this ruin template can attempt builder hand-over at `corner`.
/datum/map_template/ruin/proc/rd_can_use_builder(turf/corner)
	if(!rd_ruin_builder_enabled() || !SSrd_ruin_builder?.rules_ready)
		return FALSE
	if(!corner || !rd_ruin_builder_eligible(src))
		return FALSE
	if(corner.x + width - 1 > world.maxx || corner.y + height - 1 > world.maxy)
		return FALSE
	if(GET_Z_PLANE_OFFSET(corner.z) != 0)
		return FALSE
	return TRUE

/// Abort any open pre-commit handover sessions tracked by this plan (returning captures to the pool).
/datum/rd_planet_plan/proc/rd_ho_abort_active_session()
	if(!length(rd_ho_active_sessions) || !rd_has("handover", 4))
		rd_ho_active_sessions = null
		return
	var/list/handles = rd_ho_active_sessions
	rd_ho_active_sessions = null
	for(var/handle in handles)
		if(isnum(handle) && handle > 0)
			RD_CALL("rd_ho_session_abort")(handle, TRUE)
			SSrd_ruin_builder.live_aborts++

/// Register a single handover air-suppression rect on SSair and on this plan (cleaned by Destroy()).
/datum/rd_planet_plan/proc/rd_ho_register_air_box(list/box)
	if(!box || !SSair?.initialized)
		return
	LAZYINITLIST(SSair.rd_releasing_rects)
	SSair.rd_releasing_rects += list(box)
	LAZYINITLIST(air_release_rects)
	air_release_rects += list(box)

/// Unregister a single handover air-suppression rect from SSair and from this plan.
/datum/rd_planet_plan/proc/rd_ho_unregister_air_box(list/box)
	if(!box)
		return
	if(SSair?.rd_releasing_rects)
		var/aidx = SSair.rd_releasing_rects.Find(box)
		if(aidx)
			SSair.rd_releasing_rects.Cut(aidx, aidx + 1)
		UNSETEMPTY(SSair.rd_releasing_rects)
	if(air_release_rects)
		var/pidx = air_release_rects.Find(box)
		if(pidx)
			air_release_rects.Cut(pidx, pidx + 1)
		UNSETEMPTY(air_release_rects)

/// Compute this planet's fair handover slice budget (ms) inside the shared RD_PLANET_BUSY_FLOOR_MS floor.
/datum/rd_planet_plan/proc/rd_ho_step_budget_ms()
	var/floor_ms = Master.rd_busy_floor_ms()
	var/peers = length(Master.rd_playing_queue) - ((src in Master.rd_playing_queue) ? 1 : 0) + length(Master.rd_budget_waiters) - ((src in Master.rd_budget_waiters) ? 1 : 0)
	if(peers > 0)
		return min(RD_RUIN_BUILDER_STEP_MS, max(2, floor_ms / (peers + 1)))
	return min(RD_RUIN_BUILDER_STEP_MS, floor_ms)

/// Return any unused prefetched off-thread parse job back to the ruin pool cleanly.
/datum/rd_planet_plan/proc/rd_ho_clear_prefetch()
	if(rd_ho_prefetch_job && rd_has("handover", 5))
		RD_CALL("rd_ho_pool_return_parsed")(rd_ho_prefetch_job)
	rd_ho_prefetch_job = null
	rd_ho_prefetch_key = null

/// Start off-thread JSON parsing for the next pending ruin while the current ruin installs.
/datum/rd_planet_plan/proc/rd_ho_prefetch_next(obj/structure/overmap/planet/owner)
	if(rd_ho_prefetch_job || cancel_ruins || !build_owner_valid() || !rd_ruin_builder_enabled() || !rd_has("handover", 5) || !rd_has("job"))
		return
	if(late_running && !urgent_ruin && Master.rd_has_foreground_planet_work(src))
		return
	if(!islist(pending_ruins) || length(pending_ruins) < 2)
		return
	var/datum/rd_ruin_site/nxt = pending_ruins[2]
	if(!nxt?.ruin || !nxt.corner || !nxt.ruin.rd_can_use_builder(nxt.corner))
		return
	var/band = rd_ruin_builder_zone_band(owner, nxt.corner)
	var/nxt_pkey = rd_ruin_builder_pool_key(nxt.ruin, band)
	var/pjob = RD_CALL("rd_ho_pool_take_async")(nxt_pkey)
	if(isnum(pjob) && pjob > 0)
		rd_ho_prefetch_key = nxt_pkey
		rd_ho_prefetch_job = pjob

/// Try installing this ruin from the in-memory builder pool in tick-respecting detached slices.
/// Returns `bounds` on success, or `null` on empty pool / refusal / cancellation (never leaving
/// partial state on the live map).
/datum/map_template/ruin/proc/rd_install_from_builder(turf/corner, obj/structure/overmap/planet/owner, datum/rd_planet_plan/budget, list/install_state)
	if(!budget || !budget.build_owner_valid() || owner != budget.site?.owner)
		return null
	if(!install_state)
		install_state = list()
	budget.begin_stamp()
	. = rd_builder_install_inner(corner, owner, budget, install_state)
	rd_finish_builder_session(budget, install_state)
	budget.end_stamp()

/datum/map_template/ruin/proc/rd_finish_builder_session(datum/rd_planet_plan/budget, list/install_state)
	if(budget.rd_ho_in_commit == install_state)
		budget.rd_ho_unregister_air_box(install_state["air_box"])
		budget.rd_ho_in_commit = FALSE
	var/handle = install_state["handle"]
	if(handle && (handle in budget.rd_ho_active_sessions))
		LAZYREMOVE(budget.rd_ho_active_sessions, handle)
		RD_CALL("rd_ho_session_abort")(handle, TRUE)

/datum/map_template/ruin/proc/rd_builder_install_inner(turf/corner, obj/structure/overmap/planet/owner, datum/rd_planet_plan/budget, list/install_state)
	if(!rd_can_use_builder(corner))
		return null
	if(budget && (!budget.build_owner_valid() || budget.cancel_ruins))
		return null
	var/band = rd_ruin_builder_zone_band(owner, corner)
	var/pkey = rd_ruin_builder_pool_key(src, band)
	var/area/ground_anchor = budget?.surface || get_area(corner)
	if(!istype(ground_anchor))
		return null

	// Pay entry/take work out of the planet's share of the shared busy-tick floor first.
	if(budget)
		if(!budget.check_budget(2))
			return null
		if(!budget.build_owner_valid() || budget.cancel_ruins)
			return null

	var/parse_job = null
	var/use_async_parse = rd_has("handover", 5) && rd_has("job")
	if(use_async_parse)
		if(budget?.rd_ho_prefetch_job)
			if(budget.rd_ho_prefetch_key == pkey)
				parse_job = budget.rd_ho_prefetch_job
				budget.rd_ho_prefetch_job = null
				budget.rd_ho_prefetch_key = null
			else
				budget.rd_ho_clear_prefetch()
		if(!parse_job)
			var/pjob = RD_CALL("rd_ho_pool_take_async")(pkey)
			if(isnull(pjob))
				SSrd_ruin_builder.live_misses++
				return null
			if(isnum(pjob) && pjob > 0)
				parse_job = pjob
		if(parse_job)
			if(!rd_job_done(parse_job) && budget && Master.rd_service_owner == budget)
				Master.rd_end_service()
			var/pstat = rd_job_wait(parse_job)
			if(pstat != RD_JOB_DONE)
				RD_CALL("rd_ho_pool_return_parsed")(parse_job)
				return null
			if(budget && (!budget.build_owner_valid() || budget.cancel_ruins))
				RD_CALL("rd_ho_pool_return_parsed")(parse_job)
				return null

	var/step_ms = budget ? budget.rd_ho_step_budget_ms() : RD_RUIN_BUILDER_STEP_MS
	if(budget)
		if(!budget.check_budget(step_ms + 1))
			if(parse_job)
				RD_CALL("rd_ho_pool_return_parsed")(parse_job)
			return null
		if(!budget.build_owner_valid() || budget.cancel_ruins)
			if(parse_job)
				RD_CALL("rd_ho_pool_return_parsed")(parse_job)
			return null
		if(parse_job)
			budget.rd_ho_prefetch_next(owner)

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("builder_session_begin")
#endif
	var/list/rect = list(corner.x, corner.y, corner.z, width, height)
	var/list/begin_spec = list(
		"rects" = list(rect),
		"time" = world.time,
		"anchors" = list("ground_area" = ground_anchor),
		"area_noop_keep_existing" = TRUE,
	)
	if(parse_job)
		begin_spec["parsed_job"] = parse_job
	else
		begin_spec["pool_key"] = pkey
	var/list/bres = RD_CALL("rd_ho_session_begin")(begin_spec)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("builder_session_begin")
#endif
	if(!islist(bres) || !bres["ok"])
		if(islist(bres) && bres["empty"])
			SSrd_ruin_builder.live_misses++
		else if(islist(bres) && bres["refused"])
			SSrd_ruin_builder.live_refusals++
			SSrd_ruin_builder.last_refusals = bres["refusals"]
			log_mapping("SSrd_ruin_builder: refused [suffix] at ([corner.x],[corner.y],[corner.z]): [json_encode(bres["refusals"])]")
		return null

	var/handle = bres["handle"]
	install_state["handle"] = handle
	if(budget)
		LAZYADD(budget.rd_ho_active_sessions, handle)
	var/list/noop_offsets = bres["noop_offsets"] || list()
	var/max_slice_ms = bres["begin_ms"] || 0
	var/max_slice_phase = "begin"

	// 1. Create any missing DM singletons (cold world COA, up to 3 rounds).
	if(bres["needs_dm_singletons"])
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_ruin_step_begin("builder_coa")
#endif
		var/list/missing = bres["missing_singletons"]
		var/coa_pending = TRUE
		for(var/coa_round in 1 to 3)
			if(budget && (!budget.build_owner_valid() || budget.cancel_ruins))
				LAZYREMOVE(budget.rd_ho_active_sessions, handle)
				RD_CALL("rd_ho_session_abort")(handle, TRUE)
				SSrd_ruin_builder.live_aborts++
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_ruin_step_end("builder_coa")
#endif
				return null
			var/list/newly_created = rd_ho_prepare_singletons(missing)
			if(budget && (!budget.check_budget() || !budget.build_owner_valid() || budget.cancel_ruins))
				LAZYREMOVE(budget.rd_ho_active_sessions, handle)
				RD_CALL("rd_ho_session_abort")(handle, TRUE)
				SSrd_ruin_builder.live_aborts++
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_ruin_step_end("builder_coa")
#endif
				return null
			var/list/coa_res = RD_CALL("rd_ho_session_coa_done")(handle, newly_created)
			if(!islist(coa_res) || !coa_res["ok"])
				if(budget)
					LAZYREMOVE(budget.rd_ho_active_sessions, handle)
				SSrd_ruin_builder.live_refusals++
				if(islist(coa_res))
					SSrd_ruin_builder.last_refusals = coa_res["refusals"]
					log_mapping("SSrd_ruin_builder: post-COA refused [suffix]: [json_encode(coa_res["refusals"])]")
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_ruin_step_end("builder_coa")
#endif
				return null
			var/coa_ms = coa_res["slice_ms"] || 0
			if(coa_ms > max_slice_ms)
				max_slice_ms = coa_ms
				max_slice_phase = "coa"
			if(!coa_res["needs_dm_singletons"])
				coa_pending = FALSE
				break
			missing = coa_res["missing_singletons"]
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_ruin_step_end("builder_coa")
#endif
		if(coa_pending)
			if(budget)
				LAZYREMOVE(budget.rd_ho_active_sessions, handle)
			RD_CALL("rd_ho_session_abort")(handle, FALSE)
			SSrd_ruin_builder.live_refusals++
			log_mapping("SSrd_ruin_builder: post-COA still pending singletons for [suffix], aborting cleanly")
			return null

	// 2. Bounded detached allocation & field population (ZERO live map mutations).
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("builder_detached_steps")
#endif
	while(TRUE)
		if(budget && (!budget.build_owner_valid() || budget.cancel_ruins))
			LAZYREMOVE(budget.rd_ho_active_sessions, handle)
			RD_CALL("rd_ho_session_abort")(handle, TRUE)
			SSrd_ruin_builder.live_aborts++
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_ruin_step_end("builder_detached_steps")
#endif
			return null
		step_ms = budget ? budget.rd_ho_step_budget_ms() : RD_RUIN_BUILDER_STEP_MS
		if(budget)
			if(!budget.check_budget(step_ms + 1))
				LAZYREMOVE(budget.rd_ho_active_sessions, handle)
				RD_CALL("rd_ho_session_abort")(handle, TRUE)
				SSrd_ruin_builder.live_aborts++
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_ruin_step_end("builder_detached_steps")
#endif
				return null
		else
			CHECK_TICK
		if(budget && (!budget.build_owner_valid() || budget.cancel_ruins))
			LAZYREMOVE(budget.rd_ho_active_sessions, handle)
			RD_CALL("rd_ho_session_abort")(handle, TRUE)
			SSrd_ruin_builder.live_aborts++
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_ruin_step_end("builder_detached_steps")
#endif
			return null
		var/list/sres = RD_CALL("rd_ho_session_step")(handle, step_ms)
		if(!islist(sres) || !sres["ok"])
			if(budget)
				LAZYREMOVE(budget.rd_ho_active_sessions, handle)
			RD_CALL("rd_ho_session_abort")(handle, FALSE)
			SSrd_ruin_builder.live_aborts++
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_ruin_step_end("builder_detached_steps")
#endif
			return null
		var/step_slice_ms = sres["slice_ms"] || 0
		if(step_slice_ms > max_slice_ms)
			max_slice_ms = step_slice_ms
			max_slice_phase = "step:[sres["phase"]]"
		if(sres["done"])
			break
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("builder_detached_steps")
#endif

	// Wait for any foreground planet work while still 100% detached so we never hold
	// SSair.rd_releasing_rects or half-replaced turfs across a foreground build/unload.
	if(budget && budget.late_running && !budget.urgent_ruin)
		while(Master.rd_has_foreground_planet_work(budget))
			if(!budget.check_budget(step_ms + 1) || !budget.build_owner_valid() || budget.cancel_ruins)
				LAZYREMOVE(budget.rd_ho_active_sessions, handle)
				RD_CALL("rd_ho_session_abort")(handle, TRUE)
				SSrd_ruin_builder.live_aborts++
				return null

	// 3. Pre-commit border air detach (chunked with budget yields).
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("builder_border_detach")
#endif
	var/list/to_rebuild = SSair.adjacent_rebuild
	var/list/border_turfs = CORNER_BLOCK_OFFSET(corner, width + 2, height + 2, -1, -1)
	var/minx = corner.x
	var/miny = corner.y
	var/maxx = corner.x + width - 1
	var/maxy = corner.y + height - 1
	var/list/noop_set = list()
	for(var/list/no as anything in noop_offsets)
		var/turf/nt = locate(minx + no[1], miny + no[2], corner.z)
		if(nt)
			noop_set[nt] = TRUE
	var/list/edge_turfs = list()
	var/detach_stride = 0
	var/aborted_detach = FALSE
	for(var/turf/border_turf as anything in border_turfs)
		if(!(++detach_stride & 31))
			if(budget && (!budget.check_budget() || !budget.build_owner_valid() || budget.cancel_ruins))
				aborted_detach = TRUE
				break
		var/is_edge = (border_turf.x <= minx || border_turf.x >= maxx || border_turf.y <= miny || border_turf.y >= maxy || noop_set[border_turf])
		if(!is_edge && length(noop_set))
			for(var/turf/adj as anything in RANGE_TURFS(1, border_turf))
				if(noop_set[adj])
					is_edge = TRUE
					break
		if(!is_edge)
			continue
		edge_turfs += border_turf
		SSair.remove_from_active(border_turf)
		to_rebuild -= border_turf
		for(var/turf/sub_turf as anything in border_turf.atmos_adjacent_turfs)
			sub_turf.atmos_adjacent_turfs?.Remove(border_turf)
		border_turf.atmos_adjacent_turfs?.Cut()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("builder_border_detach")
#endif

	if(aborted_detach || (budget && (!budget.build_owner_valid() || budget.cancel_ruins)))
		for(var/turf/border_turf as anything in edge_turfs)
			border_turf.air_update_turf(TRUE, TRUE)
		if(budget)
			LAZYREMOVE(budget.rd_ho_active_sessions, handle)
		RD_CALL("rd_ho_session_abort")(handle, TRUE)
		SSrd_ruin_builder.live_aborts++
		return null

	// 4. Suppress SSair over the ruin + border while scrubbing old live turfs and sliced-committing,
	// so SSair cannot re-attach a scrubbed open tile into an excited_group before it becomes a closed turf.
	// Guard with rd_ho_in_commit so urgent_ruin cannot preempt mid-commit and teardown waits for commit end.
	var/list/air_box = null
	if(SSair?.initialized)
		air_box = list(corner.z, max(1, minx - 1), max(1, miny - 1), min(world.maxx, maxx + 1), min(world.maxy, maxy + 1))
		if(budget)
			budget.rd_ho_register_air_box(air_box)
		else
			LAZYINITLIST(SSair.rd_releasing_rects)
			SSair.rd_releasing_rects += list(air_box)

	if(budget)
		install_state["started"] = TRUE
		install_state["air_box"] = air_box
		budget.rd_ho_in_commit = install_state

	var/native_light = !!SSlighting.rd_native
	var/renderer_owned = native_light && !!SSlighting.rd_renderer_owned
	var/scrub_stride = 0
	var/aborted_scrub = FALSE
	for(var/turf/old_tile as anything in block(corner, locate(maxx, maxy, corner.z)))
		if(!(++scrub_stride & 15))
			step_ms = budget ? budget.rd_ho_step_budget_ms() : RD_RUIN_BUILDER_STEP_MS
			if(budget && (!budget.check_budget(step_ms) || !budget.build_owner_valid() || budget.cancel_ruins))
				aborted_scrub = TRUE
				break
		if(!noop_set[old_tile])
			rd_ho_scrub_replaced_turf(old_tile, native_light, renderer_owned)
	step_ms = budget ? budget.rd_ho_step_budget_ms() : RD_RUIN_BUILDER_STEP_MS
	if(!aborted_scrub)
		if(budget)
			if(!budget.check_budget(step_ms + 1) || !budget.build_owner_valid() || budget.cancel_ruins)
				aborted_scrub = TRUE
		else
			CHECK_TICK
	if(aborted_scrub)
		if(budget)
			budget.rd_ho_in_commit = FALSE
			budget.rd_ho_unregister_air_box(air_box)
			LAZYREMOVE(budget.rd_ho_active_sessions, handle)
		else if(air_box && SSair?.rd_releasing_rects)
			var/aidx = SSair.rd_releasing_rects.Find(air_box)
			if(aidx)
				SSair.rd_releasing_rects.Cut(aidx, aidx + 1)
			UNSETEMPTY(SSair.rd_releasing_rects)
		for(var/turf/border_turf as anything in edge_turfs)
			border_turf.air_update_turf(TRUE, TRUE)
		RD_CALL("rd_ho_session_abort")(handle, TRUE)
		SSrd_ruin_builder.live_aborts++
		return null

	// Point of no return: commit mutates live turfs; remove from pre-commit abort list so Destroy/cancel
	// lets this loop drain cleanly while rd_cleanup_failed_build waits on rd_ho_in_commit.
	if(budget)
		LAZYREMOVE(budget.rd_ho_active_sessions, handle)
		budget.rd_ho_consume_demand(pkey)

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("builder_commit")
#endif
	var/list/cres = null
	if(rd_has("handover", 5))
		while(TRUE)
			step_ms = budget ? budget.rd_ho_step_budget_ms() : RD_RUIN_BUILDER_STEP_MS
			if(budget && !budget.cancel_ruins && budget.build_owner_valid())
				budget.check_budget(step_ms + 1)
			else
				// Even if cancelled mid-commit, yield between commit slices so teardown never spikes a tick.
				if(budget && Master.rd_service_owner == budget)
					Master.rd_end_service()
				sleep(world.tick_lag)
				Master.rd_after_master()
			var/list/cstep = RD_CALL("rd_ho_session_commit_step")(handle, step_ms)
			if(!islist(cstep) || !cstep["ok"])
				cres = null
				break
			var/cslice_ms = cstep["slice_ms"] || 0
			if(cslice_ms > max_slice_ms)
				max_slice_ms = cslice_ms
				max_slice_phase = "commit:[cstep["phase"]]"
			if(cstep["done"])
				cres = cstep
				break
	else
		cres = RD_CALL("rd_ho_session_commit")(handle)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("builder_commit")
#endif
	if(budget)
		budget.rd_ho_unregister_air_box(air_box)
		budget.rd_ho_in_commit = FALSE
	else if(air_box && SSair?.rd_releasing_rects)
		var/aidx = SSair.rd_releasing_rects.Find(air_box)
		if(aidx)
			SSair.rd_releasing_rects.Cut(aidx, aidx + 1)
		UNSETEMPTY(SSair.rd_releasing_rects)
	if(!islist(cres) || !cres["ok"])
		for(var/turf/border_turf as anything in edge_turfs)
			border_turf.air_update_turf(TRUE, TRUE)
		return null

	// If cancelled while finishing the commit, skip heavy post-commit joins and let teardown reclaim the level.
	if(budget && (!budget.build_owner_valid() || budget.cancel_ruins))
		return null

	max_slice_ms = max(max_slice_ms, cres["max_slice_ms"] || 0)
	if(max_slice_ms >= 15)
		log_mapping("SSrd_ruin_builder: slow slice [round(max_slice_ms, 0.01)]ms phase=[max_slice_phase] ruin=[suffix] at ([corner.x],[corner.y],[corner.z])")
	SSrd_ruin_builder.live_hits++
	SSrd_ruin_builder.live_max_slice_ms = max(SSrd_ruin_builder.live_max_slice_ms, max_slice_ms)
	SSrd_ruin_builder.live_total_install_ms += (cres["total_step_ms"] || 0)

	var/list/bounds = list(minx, miny, corner.z, maxx, maxy, corner.z)
	if(!isnull(budget?.ruin_turfs))
		budget.record_ruin_bounds(bounds)

	// 5. Chunked post-commit DM semantic joins.
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("builder_semantic_joins")
#endif
	var/list/replaced_set = list()
	var/stride = 0
	for(var/turf/rt as anything in cres["replaced_turfs"])
		replaced_set[rt] = TRUE
		if(!(++stride & 63))
			budget?.check_budget()

	var/list/touched_areas = list()
	for(var/area/A as anything in cres["areas"])
		A.turfs_by_zlevel = list()
		A.turfs_to_uncontain_by_zlevel = list()
		touched_areas |= A
	stride = 0
	for(var/list/ov as anything in cres["area_overrides"])
		if(!(++stride & 63))
			budget?.check_budget()
		var/turf/tile = ov[1]
		var/area/old_area = ov[2]
		var/area/new_area = ov[3]
		if(old_area && new_area && old_area != new_area)
			LISTASSERTLEN(old_area.turfs_to_uncontain_by_zlevel, tile.z, list())
			LISTASSERTLEN(new_area.turfs_by_zlevel, tile.z, list())
			old_area.turfs_to_uncontain_by_zlevel[tile.z] += tile
			new_area.turfs_by_zlevel[tile.z] += tile
			if(!replaced_set[tile])
				tile.on_change_area(old_area, new_area)
			touched_areas |= new_area
			touched_areas |= old_area
	if(length(touched_areas))
		SSmapping.reg_in_areas_in_z(touched_areas)
		require_area_resort()

	// Reconcile lighting_object presence for replaced turfs whose kept live area differs
	// in static_lighting from the builder pad's surface area (e.g. ruin straddling cave & surface).
	// Never read rt.lighting_object directly when renderer_owned is TRUE, as that materializes a DM holder.
	var/list/reused_lights = list()
	stride = 0
	for(var/turf/rt as anything in cres["replaced_turfs"])
		if(!(++stride & 15))
			budget?.check_budget()
		var/area/ta = rt.loc
		var/datum/lighting_object/light = renderer_owned ? RD_CALL("rd_light_dm_holder")(rt) : rt.lighting_object
		if(istype(ta))
			var/wants = rt.rd_wants_light_receiver()
			var/has_receiver = renderer_owned ? (rt.rd_light_receiver() || !QDELETED(light)) : !QDELETED(light)
			if(wants && !has_receiver)
				rt.lighting_build_overlay()
				if(!renderer_owned)
					light = rt.lighting_object
			else if(!wants && has_receiver)
				rt.lighting_clear_overlay()
				light = null
		if(renderer_owned ? rt.rd_light_receiver() : (!QDELETED(light) && light.affected_turf == rt))
			reused_lights[rt] = TRUE
			if(!native_light && !light.needs_update)
				light.update()

	rd_ho_join_timers(cres["timers"], budget)
	budget?.check_budget()
	rd_ho_join_move_loops(cres["move_loops"], budget)
	budget?.check_budget()
	rd_ho_join_spatial(cres["spatial_movables"], cres["ai_controllers"], budget)
	budget?.check_budget()

	for(var/datum/alarm_listener/al as anything in cres["alarm_listeners"])
		if(QDELETED(al))
			continue
		if(islist(al.allowed_z_levels))
			al.allowed_z_levels = list(corner.z)
		else
			al.allowed_areas = GLOB.the_station_areas + typesof(/area/mine)

	for(var/obj/machinery/camera/cam as anything in cres["cameras"])
		if(!QDELETED(cam))
			GLOB.cameranet.addCamera(cam)

	for(var/obj/machinery/telecomms/tc as anything in cres["telecomms"])
		if(!QDELETED(tc))
			if(!islist(tc.links))
				tc.links = list()
			if(length(tc.autolinkers))
				var/list/connected_zs = SSmapping.get_connected_levels(get_turf(tc))
				for(var/obj/machinery/telecomms/other_tc as anything in GLOB.telecomm_machines)
					if(other_tc == tc)
						continue
					var/turf/their_home = get_turf(other_tc)
					if(!their_home)
						continue
					if(!(tc.long_range_link && other_tc.long_range_link) && !(GET_CARDINAL_DIST(tc, other_tc) <= 20 || (their_home.z in connected_zs)))
						continue
					if(!length(other_tc.autolinkers & tc.autolinkers))
						continue
					tc.add_new_link(other_tc)

	var/list/sp_uses = cres["shared_particle_uses"]
	if(islist(sp_uses))
		for(var/key in sp_uses)
			if(GLOB.shared_particles[key])
				GLOB.shared_particles[key][2] += sp_uses[key]

	for(var/datum/material/mat as anything in cres["bespoke_materials"])
		if(!QDELETED(mat))
			SEND_SIGNAL(SSmaterials, COMSIG_MATERIALS_INIT_MAT, mat)

	for(var/datum/component/material_container/mc as anything in cres["material_containers"])
		if(!QDELETED(mc) && islist(mc.materials) && islist(mc.allowed_materials))
			for(var/datum/material/mat as anything in mc.allowed_materials)
				if(istype(mat) && isnull(mc.materials[mat]))
					mc.materials[mat] = 0

	for(var/obj/machinery/air_sensor/sensor as anything in cres["air_sensors"])
		if(!QDELETED(sensor) && sensor.chamber_id && sensor.id_tag && !GLOB.map_loaded_sensors[sensor.chamber_id])
			GLOB.map_loaded_sensors[sensor.chamber_id] = sensor.id_tag

	if(SSlighting.rd_native)
		for(var/datum/component/overlay_lighting/glow as anything in cres["overlay_lights"])
			if(QDELETED(glow))
				continue
			glow.rd_overlay_origin = null
			glow.rd_overlay_reach = null
			if(glow.current_holder?.affected_dynamic_lights?[glow])
				var/turf/glow_origin = get_turf(glow.current_holder)
				if(glow_origin)
					glow.rd_watch_overlay(glow_origin)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("builder_semantic_joins")
#endif

	// 6. Post-commit border air, smoothing, lighting edge wakeups, levelupdate, ceiling.
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("builder_border_finish")
#endif
	stride = 0
	for(var/turf/affected_turf as anything in edge_turfs)
		if(!(++stride & 7))
			step_ms = budget ? budget.rd_ho_step_budget_ms() : RD_RUIN_BUILDER_STEP_MS
			budget?.check_budget(step_ms)
		if(SSair.initialized && SSair.adjacent_rebuild[affected_turf] == NORMAL_TURF)
			SSair.adjacent_rebuild -= affected_turf
		if(length(reused_lights))
			if(isspaceturf(affected_turf) || affected_turf.ambient_bleed_area())
				affected_turf.rd_wake_ruin_edge_light(reused_lights)
		var/on_outer_ring = affected_turf.x < minx || affected_turf.x > maxx || affected_turf.y < miny || affected_turf.y > maxy
		if(on_outer_ring || !replaced_set[affected_turf])
			QUEUE_SMOOTH(affected_turf)
			affected_turf.levelupdate()
			if(!replaced_set[affected_turf] && length(affected_turf.opacity_sources))
				affected_turf.recalculate_directional_opacity()
		else if(!isnull(affected_turf.smoothing_junction) && (affected_turf.x == minx || affected_turf.x == maxx || affected_turf.y == miny || affected_turf.y == maxy))
			QUEUE_SMOOTH(affected_turf)
		if(native_light && isspaceturf(affected_turf))
			var/turf/open/space/sky = affected_turf
			sky.update_starlight()
		affected_turf.immediate_calculate_adjacent_turfs()
		if(isopenturf(affected_turf))
			var/turf/open/ot = affected_turf
			if(ot.excited)
				SSair.active_turfs |= ot
			else if(on_outer_ring)
				SSair.add_to_active(ot)

	if(has_ceiling)
		generate_ceiling(get_affected_turfs(corner, FALSE), budget)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("builder_border_finish")
	if(SSrustdream_bench?.wp244_cur_ruin)
		SSrustdream_bench.wp244_cur_ruin["source"] = "builder"
		SSrustdream_bench.wp244_cur_ruin["builder_slices"] = cres["slices"]
		SSrustdream_bench.wp244_cur_ruin["builder_max_slice_ms"] = round(max_slice_ms, 0.01)
		SSrustdream_bench.wp244_cur_ruin["builder_commit_ms"] = round(cres["commit_ms"] || 0, 0.01)
#endif
	return bounds

/// Stock placement accepts template overrides that return no bounds. A planet writer requires
/// a completed installation and must never start another load after touching the live ground.
/datum/map_template/ruin/proc/rd_load_seeded_ruin(turf/center, datum/rd_planet_plan/budget)
	if(!budget)
		load(center, centered = TRUE)
		return TRUE
	var/list/install_state = list()
	if(!rd_try_builder_place(center, TRUE, budget, install_state))
		if(install_state["started"] || !budget.build_owner_valid() || !load(center, centered = TRUE))
			return FALSE
	return budget.build_owner_valid()

/// Secondary DM placement path hook for seedRuins() -> try_to_place() on DM-seeded planets.
/datum/map_template/ruin/proc/rd_try_builder_place(turf/origin, centered = TRUE, datum/rd_planet_plan/budget, list/install_state)
	if(!budget || !budget.build_owner_valid() || !rd_ruin_builder_enabled())
		return null
	var/datum/map_footprint/site = map_footprint_containing_turf(origin)
	var/obj/structure/overmap/planet/owner = site?.owner
	if(!istype(owner))
		return null
	var/turf/corner = origin
	if(centered)
		corner = locate(origin.x - round(width / 2), origin.y - round(height / 2), origin.z)
	if(!corner)
		return null
	var/list/bounds = rd_install_from_builder(corner, owner, budget, install_state)
	if(bounds && budget)
		LAZYINITLIST(budget.builder_ruin_turfs)
		var/turf/bl = locate(bounds[MAP_MINX], bounds[MAP_MINY], bounds[MAP_MINZ])
		var/turf/tr = locate(bounds[MAP_MAXX], bounds[MAP_MAXY], bounds[MAP_MAXZ])
		for(var/turf/t as anything in block(bl, tr))
			budget.builder_ruin_turfs[t] = TRUE
	return bounds
