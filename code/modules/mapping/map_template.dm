/datum/map_template
	var/name = "Default Template Name"
	var/width = 0
	var/height = 0
	var/mappath = null
	var/loaded = 0 // Times loaded this round
	var/datum/parsed_map/cached_map
	var/keep_cached_map = FALSE
	var/station_id = null // used to override the root id when generating

	///Default area associated with the map template
	var/default_area

	///if true, turfs loaded from this template are placed on top of the turfs already there, defaults to TRUE
	var/should_place_on_top = TRUE

	///if true, creates a list of all atoms created by this template loading, defaults to FALSE
	var/returns_created_atoms = FALSE

	///the list of atoms created by this template being loaded, only populated if returns_created_atoms is TRUE
	var/list/created_atoms = list()
	//make sure this list is accounted for/cleared if you request it from ssatoms!

	///If true, any openspace turfs above the template will be replaced with ceiling_turf when loading. Should probably be FALSE for lower levels of multi-z ruins.
	var/has_ceiling = FALSE
	///What turf to replace openspace with when has_ceiling is true
	var/turf/ceiling_turf = /turf/open/floor/plating
	///What baseturfs to set when replacing openspace when has_ceiling is true
	var/list/ceiling_baseturfs = list()

/datum/map_template/New(path = null, rename = null, cache = FALSE)
	SHOULD_CALL_PARENT(TRUE)
	. = ..()
	if(path)
		mappath = path
	if(mappath)
		preload_size(mappath, cache)
	if(rename)
		name = rename
	ceiling_baseturfs.Insert(1, /turf/baseturf_bottom)

/datum/map_template/proc/preload_size(path, cache = FALSE)
	var/datum/parsed_map/parsed = new(file(path))
	var/bounds = parsed?.bounds
	if(bounds)
		width = bounds[MAP_MAXX] // Assumes all templates are rectangular, have a single Z level, and begin at 1,1,1
		height = bounds[MAP_MAXY]
		if(cache)
			cached_map = parsed
	return bounds

/datum/map_template/proc/initTemplateBounds(list/bounds, datum/rd_planet_plan/rd_budget, datum/rd_template_load/rd_receipt) // VOIDCREW EDIT: per-load initialization.
	if (!bounds) //something went wrong
		stack_trace("[name] template failed to initialize correctly!")
		return

	var/list/obj/machinery/atmospherics/atmos_machines = list()
	// VOIDCREW EDIT ADDITION START: each live stamp releases its own pipe holds even if an initializer fails.
	if(!rd_budget || !SSatoms.initialized)
		return initialize_template_contents(bounds, rd_budget, rd_receipt, atmos_machines)
	initialize_template_contents(bounds, rd_budget, rd_receipt, atmos_machines)
	for(var/obj/machinery/atmospherics/machine as anything in atmos_machines)
		if(!QDELETED(machine))
			machine.rd_template_atmos_pending--
		CHECK_TICK

/datum/map_template/proc/initialize_template_contents(list/bounds, datum/rd_planet_plan/rd_budget, datum/rd_template_load/rd_receipt, list/atmos_machines)
	// VOIDCREW EDIT ADDITION END
	var/list/obj/structure/cable/cables = list()
	var/list/atom/movable/movables = list()
	var/list/obj/docking_port/stationary/ports = list()
	var/list/area/areas = list()

	var/list/turfs = block(
		bounds[MAP_MINX], bounds[MAP_MINY], bounds[MAP_MINZ],
		bounds[MAP_MAXX], bounds[MAP_MAXY], bounds[MAP_MAXZ]
	)
	// VOIDCREW EDIT ADDITION START: the native direct-contents index covers row-installed ground too.
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("collect_atoms")
#endif
	var/list/rd_init_atoms
	var/list/turfs_to_scan = turfs
	if(rd_budget?.job && rd_has("level", 2) && SSatoms.initialized && bounds[MAP_MINZ] == bounds[MAP_MAXZ])
		rd_init_atoms = rd_budget.collect_template_atoms(bounds, turfs, areas, cables, atmos_machines)
		if(islist(rd_init_atoms))
			turfs_to_scan = null
		else if(!rd_budget.build_owner_valid())
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_ruin_step_end("collect_atoms")
#endif
			// VOIDCREW EDIT START - initialize already constructed atoms before releasing this footprint.
			rd_finish_cancelled_stamp_init(bounds, rd_budget, rd_receipt)
			return
			// VOIDCREW EDIT END
	// VOIDCREW EDIT ADDITION END
	var/rd_collect_stride = 0
	for(var/turf/current_turf as anything in turfs_to_scan) // VOIDCREW EDIT: legacy discovery.
		if(rd_budget && !(++rd_collect_stride & 15) && !RD_CHECK_BUDGET(rd_budget)) // VOIDCREW EDIT: planet ruin eager phase.
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_ruin_step_end("collect_atoms")
#endif
			// VOIDCREW EDIT START - initialize already constructed atoms before releasing this footprint.
			rd_finish_cancelled_stamp_init(bounds, rd_budget, rd_receipt)
			return
			// VOIDCREW EDIT END
		var/area/current_turfs_area = current_turf.loc
		areas |= current_turfs_area
		if(!SSatoms.initialized)
			continue

		for(var/movable_in_turf in current_turf)
			if(istype(movable_in_turf, /obj/docking_port/mobile))
				continue // mobile docking ports need to be initialized after their template has finished loading, to ensure that their bounds are setup
			movables += movable_in_turf
			if(istype(movable_in_turf, /obj/structure/cable))
				cables += movable_in_turf
				continue
			if(istype(movable_in_turf, /obj/machinery/atmospherics))
				atmos_machines += movable_in_turf
				if(rd_budget && SSatoms.initialized) // VOIDCREW EDIT: publish working pipes after the complete template has connected.
					var/obj/machinery/atmospherics/pipe_machine = movable_in_turf
					pipe_machine.rd_template_atmos_pending++
			if(istype(movable_in_turf, /obj/docking_port/stationary))
				ports += movable_in_turf

	// Not sure if there is some importance here to make sure the area is in z
	// first or not.  Its defined In Initialize yet its run first in templates
	// BEFORE so... hummm
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("collect_atoms")
	SSrustdream_bench?.wp244_ruin_step_begin("reg_areas")
#endif
	SSmapping.reg_in_areas_in_z(areas)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("reg_areas")
#endif
	if(!SSatoms.initialized)
		return

	rd_initialize_bounds_atoms(rd_init_atoms || (areas + turfs + movables), bounds, rd_budget, rd_receipt) // VOIDCREW EDIT: rustdream/ruins.dm; pending atoms in map order.
	if(rd_budget && !rd_budget.build_owner_valid()) // VOIDCREW EDIT: CreateAtoms aborts on planet teardown; do not run post-init on uninitialized atoms.
		return

#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("ruin_lighting")
#endif
	var/list/reused_lights = rd_init_atoms ? list() : null // VOIDCREW EDIT: wake edge lights once per source turf.
	var/rd_light_stride = 0
	for(var/turf/unlit as anything in turfs)
		if(rd_budget && !(++rd_light_stride & 15) && !RD_CHECK_BUDGET(rd_budget)) // VOIDCREW EDIT: planet ruin eager phase.
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_ruin_step_end("ruin_lighting")
#endif
			return
		if(unlit.space_lit)
			continue
		var/area/loc_area = unlit.loc
		if(!loc_area.static_lighting)
			// VOIDCREW EDIT START: ambient-lit ground (a planet surface) carries no lighting objects
			// at all, with one exception - a turf that lights itself, e.g. a ruin dropping a
			// /lit tile straight onto surface ground rather than into its own area. Its light
			// needs somewhere to render. See /turf/proc/skips_lighting_object().
			if(!loc_area.ambient_lighting || unlit.skips_lighting_object())
				continue
			// END VOIDCREW EDIT (was: continue)
		// VOIDCREW EDIT ADDITION START: ChangeTurf already preserved or built this overlay.
		var/datum/lighting_object/light = unlit.lighting_object
		if(reused_lights && !QDELETED(light) && light.affected_turf == unlit)
			reused_lights[unlit] = TRUE
			if(!light.needs_update)
				light.update()
			continue
		// VOIDCREW EDIT ADDITION END
		unlit.lighting_build_overlay()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("ruin_lighting")
	SSrustdream_bench?.wp244_ruin_step_begin("powernets")
#endif

	// NOTE, now that Initialize and LateInitialize run correctly, do we really
	// need these two below?
	SSmachines.setup_template_powernets(cables, rd_budget) // VOIDCREW EDIT: planet ruin eager phase.
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("powernets")
#endif
	if(rd_budget && !rd_budget.build_owner_valid()) // VOIDCREW EDIT: stop cancelled template setup before atmos machinery.
		return
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("atmos_machinery")
#endif
	SSair.setup_template_machinery(atmos_machines, rd_budget) // VOIDCREW EDIT: budget and release this template's pipes.
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("atmos_machinery")
#endif
	if(rd_budget && !rd_budget.build_owner_valid()) // VOIDCREW EDIT: stop cancelled template setup before border finish.
		return
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("border_finish")
#endif

	//calculate all turfs inside the border
	var/list/template_and_bordering_turfs = block(
		bounds[MAP_MINX]-1, bounds[MAP_MINY]-1, bounds[MAP_MINZ],
		bounds[MAP_MAXX]+1, bounds[MAP_MAXY]+1, bounds[MAP_MAXZ]
	)
	var/rd_border_stride = 0
	for(var/turf/affected_turf as anything in template_and_bordering_turfs)
		if(rd_budget && !(++rd_border_stride & 7) && !RD_CHECK_BUDGET(rd_budget)) // VOIDCREW EDIT: planet ruin eager phase.
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_ruin_step_end("border_finish")
#endif
			return
		// VOIDCREW EDIT ADDITION START: settle the normal queued update now; preserve activation requests.
		if(rd_init_atoms)
			if(SSair.initialized && SSair.adjacent_rebuild[affected_turf] == NORMAL_TURF)
				SSair.adjacent_rebuild -= affected_turf
			if(length(reused_lights))
				if(isspaceturf(affected_turf) || affected_turf.ambient_bleed_area())
					affected_turf.rd_wake_ruin_edge_light(reused_lights)
		// VOIDCREW EDIT ADDITION END
		// VOIDCREW EDIT ADDITION START: a template can replace rock or change a fullbright sky boundary,
		// and template_noop holes inside bounds can leave pre-baked smoothed turfs bordering stamped tiles.
		if(rd_init_atoms)
			QUEUE_SMOOTH(affected_turf)
		if(SSlighting.rd_native && isspaceturf(affected_turf))
			var/turf/open/space/sky = affected_turf
			sky.update_starlight()
		// VOIDCREW EDIT ADDITION END
		affected_turf.air_update_turf(TRUE, TRUE)
		affected_turf.levelupdate()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("border_finish")
#endif

// VOIDCREW EDIT START - PR #406: Stop minting unused roundstart space levels and log every z-level mint.
/datum/map_template/proc/load_new_z(secret = FALSE)
	var/x = round((world.maxx - width) * 0.5) + 1
	var/y = round((world.maxy - height) * 0.5) + 1

	var/datum/space_level/level = SSmapping.add_new_zlevel(name, secret ? ZTRAITS_AWAY_SECRET : ZTRAITS_AWAY, contain_turfs = FALSE, mint_reason = "map template '[name]' ([width]x[height]) loaded onto a level of its own (load_new_z)")
	var/datum/parsed_map/parsed = load_map(
		file(mappath),
		x,
		y,
		level.z_value,
		no_changeturf = (SSatoms.initialized == INITIALIZATION_INSSATOMS),
		place_on_top = should_place_on_top,
		new_z = TRUE,
	)
	var/list/bounds = parsed.bounds
	if(!bounds)
		return FALSE

	require_area_resort()
	//initialize things that are normally initialized after map load
	initTemplateBounds(bounds)
	smooth_zlevel(world.maxz)
	log_game("Z-level [name] loaded at [x],[y],[world.maxz]")

	return level

// VOIDCREW EDIT END
// VOIDCREW EDIT START - PR #123: ship systems and overmap integration.
/datum/map_template/proc/load(turf/T, centered = FALSE)
	if(centered)
		T = locate(T.x - round(width/2) , T.y - round(height/2) , T.z)
	if(!T)
		return
	if((T.x+width) - 1 > world.maxx)
		return
	if((T.y+height) - 1 > world.maxy)
		return

	// VOIDCREW EDIT START - keep the footprint until every yielding phase has returned.
	var/datum/rd_planet_plan/rd_budget = rd_template_budget(T)
	if(rd_budget && !rd_budget.build_owner_valid())
		return
	rd_budget?.begin_stamp()
	. = rd_load_at_corner(T, rd_budget)
	rd_budget?.end_stamp()

/datum/map_template/proc/rd_load_at_corner(turf/T, datum/rd_planet_plan/rd_budget)
	// VOIDCREW EDIT END
	// VOIDCREW EDIT: Retain self-lit planetary tiles and instrument live template loading (voidcrew/modules/worldgen_logging/worldgen.dm).
	var/datum/worldgen_probe/probe = worldgen_begin("template", "[name] [width]x[height] @ [T.x],[T.y],[T.z]")

	// Cache for sonic speed
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("border_air_detach")
#endif
	var/list/to_rebuild = SSair.adjacent_rebuild
	// iterate over turfs in the border and clear them from active atmos processing
	var/rd_detach_stride = 0
	for(var/turf/border_turf as anything in CORNER_BLOCK_OFFSET(T, width + 2, height + 2, -1, -1))
		if(rd_budget && !(++rd_detach_stride & 15) && !RD_CHECK_BUDGET(rd_budget)) // VOIDCREW EDIT: planet ruin eager phase.
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_ruin_step_end("border_air_detach")
#endif
			worldgen_end(probe, "cancelled")
			return
		SSair.remove_from_active(border_turf)
		to_rebuild -= border_turf
		for(var/turf/sub_turf as anything in border_turf.atmos_adjacent_turfs)
			sub_turf.atmos_adjacent_turfs?.Remove(border_turf)
		border_turf.atmos_adjacent_turfs?.Cut()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("border_air_detach")
#endif

	// Accept cached maps, but don't save them automatically - we don't want
	// ruins clogging up memory for the whole round.
	var/datum/parsed_map/parsed = rd_reader_for_load(rd_budget) // VOIDCREW EDIT: each stamp owns its mutable reader state.
	// VOIDCREW EDIT ADDITION START: carry immediate late callbacks across the reader/initializer boundary.
	var/datum/rd_template_load/receipt
	if(rd_budget || SSatoms.initialized == INITIALIZATION_INNEW_REGULAR)
		receipt = new(returns_created_atoms ? list() : null)
		parsed.rd_receipt = receipt
	// VOIDCREW EDIT ADDITION END

	var/list/turf_blacklist = list()
	update_blacklist(T, turf_blacklist)

	UNSETEMPTY(turf_blacklist)
	parsed.turf_blacklist = turf_blacklist
	rd_budget?.hold_stamp_smoothing(receipt, T, width, height) // VOIDCREW EDIT: own the rectangle before replacing turfs.
	var/list/rd_stamp_bounds = rd_budget ? list(T.x, T.y, T.z, min(world.maxx, T.x + width - 1), min(world.maxy, T.y + height - 1), T.z) : null // VOIDCREW EDIT
	if(!parsed.load(
		T.x,
		T.y,
		T.z,
		crop_map = TRUE,
		no_changeturf = (SSatoms.initialized == INITIALIZATION_INSSATOMS),
		place_on_top = should_place_on_top,
	))
		// VOIDCREW EDIT: Retain self-lit planetary tiles and instrument live template loading (voidcrew/modules/worldgen_logging/worldgen.dm).
		worldgen_end(probe, "parse-failed")
		// VOIDCREW EDIT START - drain the partial rectangle before releasing its smoothers.
		if(rd_budget)
			rd_finish_cancelled_stamp_init(rd_stamp_bounds, rd_budget, receipt)
		rd_budget?.release_stamp_smoothing(receipt)
		// VOIDCREW EDIT END
		return

	var/list/bounds = parsed.bounds
	if(!bounds)
		// VOIDCREW EDIT: Retain self-lit planetary tiles and instrument live template loading (voidcrew/modules/worldgen_logging/worldgen.dm).
		worldgen_end(probe, "no-bounds")
		// VOIDCREW EDIT START - drain the partial rectangle before releasing its smoothers.
		if(rd_budget)
			rd_finish_cancelled_stamp_init(rd_stamp_bounds, rd_budget, receipt)
		rd_budget?.release_stamp_smoothing(receipt)
		// VOIDCREW EDIT END
		return

	// VOIDCREW EDIT START: retain completed model dictionaries for later stamps from the same definition.
	if(parsed.rd_cache_source)
		parsed.rd_cache_source.modelCache = parsed.modelCache
	// VOIDCREW EDIT END
	require_area_resort()

	//initialize things that are normally initialized after map load
	// VOIDCREW EDIT ADDITION START - limit planet post-processing to stamped cells.
	if(!isnull(rd_budget?.ruin_turfs))
		rd_budget.record_ruin_bounds(bounds)
	// VOIDCREW EDIT ADDITION END
	initTemplateBounds(bounds, rd_budget, receipt) // VOIDCREW EDIT: one receipt for this invocation.
	rd_budget?.release_stamp_smoothing(receipt) // VOIDCREW EDIT
	if(rd_budget && !rd_budget.build_owner_valid()) // VOIDCREW EDIT: the owner cancelled while an initializer slept.
		worldgen_end(probe, "cancelled")
		return

	if(has_ceiling)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_ruin_step_begin("ceiling")
#endif
		var/affected_turfs = get_affected_turfs(T, FALSE)
		generate_ceiling(affected_turfs, rd_budget)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_ruin_step_end("ceiling")
#endif

	log_game("[name] loaded at [T.x],[T.y],[T.z]")
	// VOIDCREW EDIT: Retain self-lit planetary tiles and instrument live template loading (voidcrew/modules/worldgen_logging/worldgen.dm).
	worldgen_end(probe)
	if(receipt?.created) // VOIDCREW EDIT: publish the caller's receipt after the final yield.
		created_atoms = receipt.created
	return bounds

// VOIDCREW EDIT END
/datum/map_template/proc/generate_ceiling(affected_turfs, datum/rd_planet_plan/rd_budget)
	for (var/turf/turf in affected_turfs)
		if(rd_budget && !rd_budget.check_budget()) // VOIDCREW EDIT: slice ceiling replacement on live planet ruins.
			return
		var/turf/ceiling = get_step_multiz(turf, UP)
		if (ceiling)
			if (istype(ceiling, /turf/open/openspace) || istype(ceiling, /turf/open/space/openspace))
				ceiling.ChangeTurf(ceiling_turf, ceiling_baseturfs, CHANGETURF_INHERIT_AIR)

/datum/map_template/proc/post_load()
	return

/datum/map_template/proc/update_blacklist(turf/T, list/input_blacklist)
	return

/datum/map_template/proc/get_affected_turfs(turf/T, centered = FALSE)
	var/turf/placement = T
	if(centered)
		var/turf/corner = locate(placement.x - round(width/2), placement.y - round(height/2), placement.z)
		if(corner)
			placement = corner
	return block(placement.x, placement.y, placement.z, placement.x+width-1, placement.y+height-1, placement.z)

/// Takes in a type path, locates an instance of that type in the cached map, and calculates its offset from the origin of the map, returns this offset in the form list(x, y).
/datum/map_template/proc/discover_offset(obj/marker)
	var/key
	var/list/models = cached_map.grid_models
	for(key in models)
		if(findtext(models[key], "[marker]")) // Yay compile time checks
			break // This works by assuming there will ever only be one mobile dock in a template at most

	for(var/datum/grid_set/gset as anything in cached_map.gridSets)
		var/ycrd = gset.ycrd
		for(var/line in gset.gridLines)
			var/xcrd = gset.xcrd
			for(var/j in 1 to length(line) step cached_map.key_len)
				if(key == copytext(line, j, j + cached_map.key_len))
					return list(xcrd, ycrd)
				++xcrd
			--ycrd


//for your ever biggening badminnery kevinz000
//❤ - Cyberboss
/proc/load_new_z_level(file, name, secret)
	var/datum/map_template/template = new(file, name, TRUE)
	if(!template.cached_map || template.cached_map.check_for_errors())
		return FALSE
	template.load_new_z(secret)
	return TRUE
