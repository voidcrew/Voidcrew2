/// The native cache returns area paths on success and a per-template fallback reason otherwise.
/datum/map_template/ruin
	var/list/rd_area_paths
	var/rd_fallback_reason
#ifdef RUSTDREAM_BENCH
	var/rd_native_loads = 0
#endif

/datum/map_template/ruin/proc/rd_register()
	if(!isnull(rd_area_paths) || rd_fallback_reason)
		return
	if(!should_place_on_top)
		rd_fallback_reason = "custom template load options"
		return
	var/result = RD_CALL("rd_template_define")(type, mappath)
	if(islist(result))
		rd_area_paths = result
	else
		rd_fallback_reason = result || "template unavailable"

/// Resolve type families and variant IDs before handing the single-level recipe to workers.
/datum/planet_ruins/proc/rd_pool()
	var/list/rows = list()
	var/list/pool = selected_templates()
	for(var/key in pool)
		var/datum/map_template/ruin/ruin = pool[key]
		var/list/exclude = list()
		var/list/linked = list()
		var/needs_lower_level = FALSE
		for(var/link_type in ruin.always_spawn_with)
			if(ruin.always_spawn_with[link_type] == PLACE_BELOW)
				needs_lower_level = TRUE
				break
			if(!(ruin.always_spawn_with[link_type] in list(PLACE_DEFAULT, PLACE_SAME_Z)))
				return null
			for(var/other_key in pool)
				var/datum/map_template/ruin/other = pool[other_key]
				if(istype(other, link_type))
					linked |= other.type
		if(needs_lower_level)
			continue // seedRuins rejects this candidate on single-level planets.
		for(var/excluded_type in ruin.never_spawn_with)
			for(var/other_key in pool)
				var/datum/map_template/ruin/other = pool[other_key]
				if(istype(other, excluded_type))
					exclude |= other.type
		rows += list(list("type" = ruin.type, "id" = ruin.id, "width" = ruin.width, "height" = ruin.height,
			"cost" = ruin.cost, "mineral_cost" = ruin.mineral_cost, "weight" = ruin.placement_weight,
			"duplicates" = !!ruin.allow_duplicates, "forced" = !!ruin.always_place, "unpickable" = !!ruin.unpickable,
			"exclude" = exclude, "linked" = linked))
	return list("templates" = rows, "budget" = CONFIG_GET(number/lavaland_budget) * budget_multiplier, "mineral_budget" = mineral_budget)

/// set_loc has already moved the turf's native contents membership. Publish its DM area indexes.
/// Existing live lighting corners, signals and baseturf layers need the game's transfer hooks.
/proc/rd_ruin_live_ground(turf/tile, area/assigned, area/old_area, turf_type)
	if(assigned)
		LISTASSERTLEN(old_area.turfs_to_uncontain_by_zlevel, tile.z, list())
		LISTASSERTLEN(assigned.turfs_by_zlevel, tile.z, list())
		old_area.turfs_to_uncontain_by_zlevel[tile.z] += tile
		assigned.turfs_by_zlevel[tile.z] += tile
	if(turf_type)
		tile.load_on_top(turf_type, CHANGETURF_DEFER_CHANGE)
	else if(assigned)
		tile.on_change_area(old_area, assigned)

/// The caller passes the same job's row from rd_planet_take("ruins"), and its one-based index.
/// A declined template is loaded once at the planned position using the ordinary loader.
/datum/map_template/ruin/proc/rd_load_planned(job, index, turf/origin, list/row)
	if(row[4] != type || row[3] != 1 || !origin)
		return null
	var/turf/corner = locate(origin.x + row[1], origin.y + row[2], origin.z)
	if(!corner || corner.x + width - 1 > world.maxx || corner.y + height - 1 > world.maxy)
		return null
	if(isnull(rd_area_paths))
		return load(corner)
	var/list/bounds = list(corner.x, corner.y, corner.z, corner.x + width - 1, corner.y + height - 1, corner.z)
	// Mirror map_template/load's air detachment before any live turf replacement.
	var/list/to_rebuild = SSair.adjacent_rebuild
	for(var/turf/border as anything in CORNER_BLOCK_OFFSET(corner, width + 2, height + 2, -1, -1))
		SSair.remove_from_active(border)
		to_rebuild -= border
		for(var/turf/neighbor as anything in border.atmos_adjacent_turfs)
			neighbor.atmos_adjacent_turfs?.Remove(border)
		border.atmos_adjacent_turfs?.Cut()
	var/list/bindings = list("origin" = origin)
	var/source = "ruin [job]/[index]"
	var/result
	SSatoms.map_loader_begin(source)
	try
		for(var/area_type in rd_area_paths)
			var/area/instance = GLOB.areas_by_type[area_type]
			if(ispath(area_type, /area/ruin) && planet_ruin_area_instancing_on_z(corner.z) && instance?.has_contained_turfs())
				instance = new_planet_ruin_area(area_type)
			if(!instance)
				instance = new area_type(null)
			bindings[area_type] = instance
		result = RD_CALL("rd_ruin_spawn")(job, index, bindings)
	catch(var/exception/error)
		SSatoms.map_loader_stop(source)
		throw error
	SSatoms.map_loader_stop(source)
	if(istext(result))
		return load(corner)
	if(!islist(result))
		CRASH("Invalid spawn result for [mappath]")
	for(var/turf/tile as anything in block(corner, locate(bounds[MAP_MAXX], bounds[MAP_MAXY], corner.z)))
		tile.AfterChange(CHANGETURF_IGNORE_AIR)
	require_area_resort()
	// Includes pre-existing movables, areas, turfs, late loaders, power, pipes and border air.
	initTemplateBounds(bounds)
	if(has_ceiling)
		generate_ceiling(get_affected_turfs(corner))
#ifdef RUSTDREAM_BENCH
	rd_native_loads++
#endif
	return bounds
