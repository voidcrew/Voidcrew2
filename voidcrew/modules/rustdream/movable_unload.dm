/// Probed certification and native bulk deletion of unmodified simple movables
/// during checked planet unload. Classes are probed once per round (constructor
/// and destructor write-barrier captures) before native deletion is enabled.
GLOBAL_LIST_EMPTY(rd_movable_unload_checked)

/proc/rd_is_probable_simple_movable(path)
	var/expanded = rd_feature_enabled("movable_bulk_expand")
	if(ispath(path, /obj/structure/flora))
		if(ispath(path, /obj/structure/flora/tree))
			if(!expanded)
				return FALSE
			var/obj/structure/flora/tree/tree_path = path
			return !!initial(tree_path.rd_lazy_seethrough)
		return TRUE
	if(ispath(path, /obj/structure/fluff))
		return TRUE
	if(ispath(path, /obj/structure/grille) || ispath(path, /obj/structure/fake_stairs))
		return TRUE
	if(ispath(path, /obj/item/stack/ore) || ispath(path, /obj/item/toy/seashell))
		return TRUE
	if(ispath(path, /obj/effect/decal))
		if(ispath(path, /obj/effect/turf_decal))
			return FALSE
		if(ispath(path, /obj/effect/decal/cleanable))
			if(!expanded)
				return FALSE
			var/obj/effect/decal/cleanable/clean_path = path
			return !initial(clean_path.decal_reagent)
		return TRUE
	if(expanded)
		if(ispath(path, /obj/structure/fence) || ispath(path, /obj/structure/sign) || ispath(path, /obj/structure/rack) || ispath(path, /obj/structure/stone_tile) || ispath(path, /obj/structure/chair) || ispath(path, /obj/structure/broken_flooring) || ispath(path, /obj/structure/railing) || ispath(path, /obj/structure/platform) || ispath(path, /obj/effect/invisible_wall) || ispath(path, /obj/structure/bed) || ispath(path, /obj/structure/girder) || ispath(path, /obj/structure/window))
			return TRUE
		if(ispath(path, /obj/item/stack) || ispath(path, /obj/item/toy) || ispath(path, /obj/item/clothing) || ispath(path, /obj/item/trash) || ispath(path, /obj/item/cigarette))
			return TRUE
	return FALSE

/proc/rd_movable_only_safe_signals(datum/inst, turf/scratch = null)
	if(!rd_feature_enabled("movable_bulk_expand"))
		return 0
	var/has_self_sigprocs = FALSE
	var/has_tile_sigprocs = FALSE
	if(length(inst._signal_procs))
		for(var/target in inst._signal_procs)
			if(target == inst)
				has_self_sigprocs = TRUE
			else if(scratch && target == scratch)
				has_tile_sigprocs = TRUE
			else
				return 0
	var/list/lookup = inst._listen_lookup
	if(!length(lookup))
		return 0
	var/static/list/safe_types = list(
		/datum/element/floor_placeable = TRUE,
		/datum/element/contextual_screentip_tools = TRUE,
		/datum/element/contextual_screentip_bare_hands = TRUE,
		/datum/element/contextual_screentip_item_typechecks = TRUE,
		/datum/element/contextual_screentip_mob_typechecks = TRUE,
		/datum/element/contextual_screentip_sharpness = TRUE,
		/datum/element/weapon_description = TRUE,
		/datum/element/decal = TRUE,
		/datum/element/rust = TRUE,
		/datum/element/openspace_item_click_handler = TRUE,
		/datum/element/update_icon_blocker = TRUE,
		/datum/element/update_icon_updates_onmob = TRUE,
		/datum/element/slapcrafting = TRUE,
		/datum/element/can_barricade = TRUE,
		/datum/element/climbable = TRUE,
		/datum/element/watery_tile = TRUE,
		/datum/element/swabable = TRUE,
	)
	var/has_self_listen = FALSE
	var/has_beauty = FALSE
	var/has_connect_loc = FALSE
	for(var/sig in lookup)
		if(sig == COMSIG_TURF_DECAL_DETACHED)
			return 0
		var/is_elem_detach = (sig == COMSIG_ELEMENT_DETACH)
		var/entry = lookup[sig]
		if(isdatum(entry))
			var/datum/listener = entry
			if(listener == inst)
				if(is_elem_detach)
					return 0
				has_self_listen = TRUE
			else if(listener.type == /datum/element/beauty)
				has_beauty = TRUE
			else if(listener.type == /datum/element/connect_loc)
				if(is_elem_detach)
					return 0
				has_connect_loc = TRUE
			else if(is_elem_detach || !safe_types[listener.type])
				return 0
		else if(islist(entry))
			for(var/datum/listener as anything in entry)
				if(!isdatum(listener))
					return 0
				if(listener == inst)
					if(is_elem_detach)
						return 0
					has_self_listen = TRUE
				else if(listener.type == /datum/element/beauty)
					has_beauty = TRUE
				else if(listener.type == /datum/element/connect_loc)
					if(is_elem_detach)
						return 0
					has_connect_loc = TRUE
				else if(is_elem_detach || !safe_types[listener.type])
					return 0
		else
			return 0
	if(has_self_sigprocs != has_self_listen)
		return 0
	if(has_tile_sigprocs && !has_connect_loc)
		return 0
	return 1 | (has_beauty ? 2 : 0) | (has_connect_loc ? 4 : 0)

/proc/rd_certify_region_movables(z_value, list/rect, datum/rd_planet_plan/budget)
	if(!rd_has("level_cleanup_movables") || !rd_has("probe"))
		return 0
	if(SSatoms.initialized != INITIALIZATION_INNEW_REGULAR)
		return 0
	var/width = rect[3] - rect[1] + 1
	var/height = rect[4] - rect[2] + 1
	var/list/raw_candidates = RD_CALL("rd_region_movable_candidates")(z_value, rect[1], rect[2], width, height)
	if(!islist(raw_candidates) || !length(raw_candidates))
		return 0
	var/list/to_probe = list()
	var/needs_floor_pad = FALSE
	var/expand_decals = rd_feature_enabled("movable_bulk_expand")
	for(var/path in raw_candidates)
		if(GLOB.rd_movable_unload_checked[path])
			continue
		GLOB.rd_movable_unload_checked[path] = TRUE
		if(rd_is_probable_simple_movable(path))
			to_probe += path
			if(expand_decals && ispath(path, /obj/effect/decal))
				needs_floor_pad = TRUE
	if(!length(to_probe))
		return 0
	var/datum/turf_reservation/pad = SSmapping.request_turf_block_reservation(1, 1, turf_type_override = /turf/open/space/basic, requester = "RustDream movable unload probe")
	if(!pad || !length(pad.reserved_turfs))
		for(var/path in to_probe)
			GLOB.rd_movable_unload_checked -= path
		return 0
	var/turf/scratch = pad.reserved_turfs[1]
	var/datum/turf_reservation/floor_pad
	var/turf/floor_scratch
	if(needs_floor_pad)
		floor_pad = SSmapping.request_turf_block_reservation(1, 1, turf_type_override = /turf/open/floor/iron, requester = "RustDream decal unload probe")
		if(floor_pad && length(floor_pad.reserved_turfs))
			floor_scratch = floor_pad.reserved_turfs[1]
			floor_scratch.tiled_dirt = FALSE
	var/certified = 0
	for(var/path in to_probe)
		budget?.check_budget(4)
#ifdef RUSTDREAM_BENCH
		var/saved_detail = SSrustdream_bench?.wp244_detail_timers
		var/saved_counting = GLOB.rustdream_bench_counting
		var/saved_active = SSrustdream_bench?.wp244_active
		GLOB.rustdream_bench_counting = FALSE
		if(SSrustdream_bench)
			SSrustdream_bench.wp244_detail_timers = FALSE
			SSrustdream_bench.wp244_active = FALSE
#endif
		var/turf/probe_turf = (floor_scratch && ispath(path, /obj/effect/decal)) ? floor_scratch : scratch
		var/had_station_cache = FALSE
		var/saved_station_level
		if(expand_decals && ispath(path, /obj/effect/decal/cleanable) && probe_turf)
			var/pz = probe_turf.z
			if(length(GLOB.station_levels_cache) < pz)
				GLOB.station_levels_cache.len = pz
			saved_station_level = GLOB.station_levels_cache[pz]
			GLOB.station_levels_cache[pz] = FALSE
			GLOB.station_level_z_scratch = pz
			had_station_cache = TRUE
		var/token = RD_CALL("rd_probe_begin")(path)
		var/atom/movable/inst = new path(probe_turf)
		var/list/ctor_report = RD_CALL("rd_probe_end")(token)
		var/result
		if(inst && !QDELETED(inst) && inst.type == path && (inst.flags_1 & INITIALIZED_1) && inst.loc == probe_turf && !length(inst.contents) && !length(inst.light_sources))
			var/safe_sig_flags = rd_movable_only_safe_signals(inst, probe_turf)
			var/allow_safe_signals = !!(safe_sig_flags & 1)
			var/allow_beauty = !!(safe_sig_flags & 2)
			var/allow_connect_loc = !!(safe_sig_flags & 4)
			// Match qdel()'s pre-Destroy state so on_changed_z_level sees QDELETED(src).
			inst.gc_destroyed = world.time
			if(had_station_cache)
				GLOB.station_level_z_scratch = probe_turf.z
			var/dtoken = RD_CALL("rd_probe_begin")(inst)
			if(allow_beauty)
				SEND_SIGNAL(inst, COMSIG_QDELETING, FALSE)
			inst.Destroy()
			var/list/dtor_report = RD_CALL("rd_probe_end")(dtoken)
			result = RD_CALL("rd_movable_unload_certify")(path, list(
				"evidence" = "probe",
				"ctor_probe" = ctor_report,
				"dtor_probe" = dtor_report,
				"allow_safe_signals" = allow_safe_signals,
				"allow_beauty" = allow_beauty,
				"allow_connect_loc" = allow_connect_loc,
			))
		else
			result = "constructor did not leave a clean initialized instance on scratch turf"
		if(had_station_cache)
			GLOB.station_levels_cache[probe_turf.z] = saved_station_level
		if(inst)
			if(inst.loc || !QDELETED(inst))
				inst.gc_destroyed = null
				qdel(inst, force = TRUE)
		for(var/atom/movable/leftover in probe_turf.contents.Copy())
			if(!QDELETED(leftover))
				qdel(leftover, force = TRUE)
#ifdef RUSTDREAM_BENCH
		GLOB.rustdream_bench_counting = saved_counting
		if(SSrustdream_bench)
			SSrustdream_bench.wp244_detail_timers = saved_detail
			SSrustdream_bench.wp244_active = saved_active
#endif
		if(result == TRUE)
			certified++
#ifdef RUSTDREAM_BENCH
		else
			WRITE_LOG(GLOB.worldgen_log, "RD_MOVABLE_CERT_REFUSED path=[path] reason=[result]")
#endif
	floor_pad?.Release()
	pad.Release()
	return certified
