/// Probed certification for native population of simple `/obj` movables during
/// planet build. Each candidate class is double-probed once per round through the
/// write barrier before native spawning is enabled.
GLOBAL_LIST_EMPTY(rd_movable_spawn_checked)

/proc/rd_is_probable_spawn_movable(path)
	if(!ispath(path, /obj))
		return FALSE
	var/atom/atom_path = path
	if(initial(atom_path.opacity) || (initial(atom_path.smoothing_flags) & USES_SMOOTHING))
		return FALSE
	if(initial(atom_path.light_range) && initial(atom_path.light_power))
		return FALSE
	if(ispath(path, /obj/structure/flora))
		if(ispath(path, /obj/structure/flora/tree))
			var/obj/structure/flora/tree/tree_path = path
			return !!initial(tree_path.rd_lazy_seethrough)
		if(ispath(path, /obj/structure/flora/ash/cacti))
			return FALSE
		return TRUE
	if(ispath(path, /obj/structure/fluff))
		return TRUE
	return FALSE

/// Uniform icon_state domain for flora classes that randomize icon_state in Initialize().
/// Returns null for classes with a static icon_state.
/proc/rd_flora_icon_state_domain(path)
	switch(path)
		if(/obj/structure/flora/ausbushes)
			return rd_numbered_icon_states("firstbush_", 1, 4)
		if(/obj/structure/flora/ausbushes/reedbush)
			return rd_numbered_icon_states("reedbush_", 1, 4)
		if(/obj/structure/flora/ausbushes/leafybush)
			return rd_numbered_icon_states("leafybush_", 1, 3)
		if(/obj/structure/flora/ausbushes/palebush)
			return rd_numbered_icon_states("palebush_", 1, 4)
		if(/obj/structure/flora/ausbushes/stalkybush)
			return rd_numbered_icon_states("stalkybush_", 1, 3)
		if(/obj/structure/flora/ausbushes/grassybush)
			return rd_numbered_icon_states("grassybush_", 1, 4)
		if(/obj/structure/flora/ausbushes/fernybush)
			return rd_numbered_icon_states("fernybush_", 1, 3)
		if(/obj/structure/flora/ausbushes/sunnybush)
			return rd_numbered_icon_states("sunnybush_", 1, 3)
		if(/obj/structure/flora/ausbushes/genericbush)
			return rd_numbered_icon_states("genericbush_", 1, 4)
		if(/obj/structure/flora/ausbushes/pointybush)
			return rd_numbered_icon_states("pointybush_", 1, 4)
		if(/obj/structure/flora/ausbushes/lavendergrass)
			return rd_numbered_icon_states("lavendergrass_", 1, 4)
		if(/obj/structure/flora/ausbushes/ywflowers)
			return rd_numbered_icon_states("ywflowers_", 1, 3)
		if(/obj/structure/flora/ausbushes/brflowers)
			return rd_numbered_icon_states("brflowers_", 1, 3)
		if(/obj/structure/flora/ausbushes/ppflowers)
			return rd_numbered_icon_states("ppflowers_", 1, 3)
		if(/obj/structure/flora/ausbushes/sparsegrass)
			return rd_numbered_icon_states("sparsegrass_", 1, 3)
		if(/obj/structure/flora/ausbushes/fullgrass)
			return rd_numbered_icon_states("fullgrass_", 1, 3)
		if(/obj/structure/flora/rock/asteroid)
			return rd_numbered_icon_states("asteroid", 0, 9)
		if(/obj/structure/flora/rock/jungle)
			return rd_numbered_icon_states("rock", 1, 5)
		if(/obj/structure/flora/rock/pile/largejungle)
			return rd_numbered_icon_states("rocks", 1, 3)
		if(/obj/structure/flora/deadgrass)
			return rd_numbered_icon_states("", 1, 30)
		if(/obj/structure/flora/deadgrass/tall)
			return list("tall_grass_6", "tall_grass_7")
		if(/obj/structure/flora/deadgrass/tall/dense)
			return list("tall_grass_8", "tall_grass_9")
		if(/obj/structure/flora/branches)
			return rd_numbered_icon_states("stick", 1, 5)
		if(/obj/structure/flora/tree/dead/tall)
			return rd_numbered_icon_states("tree_", 1, 3)
		if(/obj/structure/flora/tree/dead/tall/grey)
			return rd_numbered_icon_states("tree_", 1, 3)
	if(ispath(path, /obj/structure/flora/junglebush))
		var/atom/bush_path = path
		return rd_numbered_icon_states(initial(bush_path.icon_state), 1, 3)
	if(ispath(path, /obj/structure/flora/ash))
		var/obj/structure/flora/ash/ash_path = path
		var/variants = initial(ash_path.number_of_variants)
		if(isnum(variants) && variants > 1)
			return rd_numbered_icon_states(initial(ash_path.base_icon_state), 1, variants)
	return null

/proc/rd_certify_populate_objects(list/raw_types, datum/rd_planet_plan/budget)
	if(!rd_has("planet_populate_native") || !rd_has("probe"))
		return 0
	if(SSatoms.initialized != INITIALIZATION_INNEW_REGULAR || !islist(raw_types) || !length(raw_types))
		return 0
	var/list/to_probe = list()
	for(var/path in raw_types)
		if(GLOB.rd_movable_spawn_checked[path])
			continue
		GLOB.rd_movable_spawn_checked[path] = TRUE
		if(rd_is_probable_spawn_movable(path))
			to_probe += path
	if(!length(to_probe))
		return 0
	var/datum/turf_reservation/pad = SSmapping.request_turf_block_reservation(2, 1, turf_type_override = /turf/open/space/basic, requester = "RustDream movable spawn probe")
	if(!pad || length(pad.reserved_turfs) < 2)
		for(var/path in to_probe)
			GLOB.rd_movable_spawn_checked -= path
		if(pad)
			pad.Release()
		return 0
	var/turf/scratch1 = pad.reserved_turfs[1]
	var/turf/scratch2 = pad.reserved_turfs[2]
	if(GET_Z_PLANE_OFFSET(scratch1.z) != 0 || GET_Z_PLANE_OFFSET(scratch2.z) != 0)
		for(var/path in to_probe)
			GLOB.rd_movable_spawn_checked -= path
		pad.Release()
		return 0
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
		var/list/domain = rd_flora_icon_state_domain(path)
		var/token1 = RD_CALL("rd_probe_begin")(path)
		var/atom/movable/inst1 = new path(scratch1)
		var/list/report1 = RD_CALL("rd_probe_end")(token1)

		var/atom/movable/inst2
		var/list/report2
		var/max_tries = length(domain) > 1 ? 16 : 1
		for(var/attempt in 1 to max_tries)
			var/token2 = RD_CALL("rd_probe_begin")(path)
			inst2 = new path(scratch2)
			report2 = RD_CALL("rd_probe_end")(token2)
			if(length(domain) <= 1 || !inst1 || !inst2 || inst2.icon_state != inst1.icon_state)
				break
			if(attempt < max_tries)
				qdel(inst2, force = TRUE)
				inst2 = null

		var/result
		if(inst1 && inst2 && !QDELETED(inst1) && !QDELETED(inst2) && inst1.type == path && inst2.type == path)
			var/list/claim = list(
				"evidence" = "probe",
				"probe1" = report1,
				"inst1" = inst1,
				"probe2" = report2,
				"inst2" = inst2,
			)
			if(length(domain))
				claim["icon_states"] = domain
			result = RD_CALL("rd_movable_spawn_certify")(path, claim)
		else
			result = "constructor did not leave two live instances on scratch turfs"

		if(inst1 && !QDELETED(inst1))
			qdel(inst1, force = TRUE)
		if(inst2 && !QDELETED(inst2))
			qdel(inst2, force = TRUE)
		for(var/turf/slot as anything in list(scratch1, scratch2))
			for(var/atom/movable/leftover in slot.contents.Copy())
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
			WRITE_LOG(GLOB.worldgen_log, "RD_SPAWN_CERT_REFUSED path=[path] reason=[result]")
#endif
	pad.Release()
	return certified

/obj/structure/flora/tree/palm
	rd_lazy_seethrough = TRUE

/obj/structure/flora/tree/jungle
	rd_lazy_seethrough = TRUE

/obj/structure/flora/tree/pine
	rd_lazy_seethrough = TRUE

/obj/structure/flora/tree/dead_pine
	rd_lazy_seethrough = TRUE

/obj/structure/flora/tree/dead
	rd_lazy_seethrough = TRUE

/obj/structure/flora/tree/stonepine
	rd_lazy_seethrough = TRUE

/obj/structure/flora/tree/dead_african
	rd_lazy_seethrough = TRUE

/obj/structure/flora/tree/proc/rd_ensure_seethrough(turf/trigger_turf, mob/trigger_mob)
	if(!rd_lazy_seethrough)
		return
	rd_lazy_seethrough = FALSE
	var/datum/component/seethrough/st = AddComponent(/datum/component/seethrough, get_seethrough_map())
	if(st && trigger_mob && trigger_turf && (trigger_turf in st.watched_turfs))
		st.on_entered(trigger_turf, trigger_mob)

/proc/rd_wake_lazy_tree_seethrough(mob/viewer)
	if(!viewer?.client || !isturf(viewer.loc))
		return
	var/turf/spot = viewer.loc
	var/min_x = max(1, spot.x - 1)
	var/max_x = min(world.maxx, spot.x + 1)
	var/min_y = max(1, spot.y - 3)
	var/max_y = spot.y
	var/z = spot.z
	for(var/ty in min_y to max_y)
		for(var/tx in min_x to max_x)
			var/turf/cand = locate(tx, ty, z)
			if(!cand || !length(cand.contents))
				continue
			for(var/obj/structure/flora/tree/tree in cand.contents)
				if(tree.rd_lazy_seethrough)
					tree.rd_ensure_seethrough(spot, viewer)

/mob/Moved(atom/old_loc, movement_dir, forced, list/old_locs, momentum_change = TRUE)
	. = ..()
	if(client && isturf(loc))
		rd_wake_lazy_tree_seethrough(src)
