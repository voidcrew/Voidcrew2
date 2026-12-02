/// Use the verified WP-41 native stamps for planned placements when explicitly enabled.
/datum/config_entry/flag/rustdream_native_ruins

/// Mutually exclusive with Master.map_loading, without broadcasting subsystem map hooks.
/datum/controller/master/var/datum/parsed_map/rd_ruin_reader

/obj/structure/overmap/planet/var/datum/rd_planet_plan/rd_ruin_budget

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
		rd_fallback_reason = rd_check_ruin_snapshot()
	else
		rd_fallback_reason = result || "template unavailable"

/// Only a map revision with a matching post-InitializeAtoms comparison can use the live adapter.
/datum/map_template/ruin/proc/rd_check_ruin_snapshot()
	var/static/list/verified = list(
		"icemoon_micro_cairn.dmm" = "e68737c77094bdffa545e9603214d9a4",
		"icemoon_surface_lust.dmm" = "d32ada1f22f92daf14e8e94f060aace8",
		"icemoon_surface_ore_vent.dmm" = "b0c3b1656e5f521c909152dee874ffa9",
		"jungle_micro_digsite.dmm" = "98b260e04ef65689bc9dd8ff13ce0f38",
		"jungle_surface_abandonedsolgov.dmm" = "35e25cf6431cc4ac6c7fc499d96ee83f",
		"jungle_surface_roommates.dmm" = "42d4e4097186790f99a8aece2aee0be0",
		"lavaland_micro_meteor.dmm" = "bdc3cec3589e8eb2bd0ee33da7074979",
		"lavaland_strong_rock.dmm" = "daebd932358d3685364222e6dcb3c333",
		"lavaland_surface_elite_tumor.dmm" = "ed7f48f7c3ccf151ea453f90155a77a6",
		"lavaland_surface_ore_vent.dmm" = "b4ec681bfa31fe5ab6b766b6ef36be1f",
		"lavaland_surface_puzzle.dmm" = "8983208a83604b88be329b4ff5507afa",
		"lavaland_surface_random_ripley.dmm" = "8a63effe0e5fb935b810bf3a89188592",
		"wasteland_micro_graves.dmm" = "b862923d964686ed04100d1db1310db5",
		"wasteland_micro_wreck.dmm" = "563a01423ebdb992175086fd81298169")
	switch(suffix)
		if("lavaland_micro_camp.dmm", "lavaland_surface_watcher_grave.dmm")
			return "generated corpse traits or death times differ between live loads"
		if("lavaland_surface_gluttony.dmm")
			return "generated appearances and object vars differ after initialization"
		if("lavaland_surface_dead_ratvar.dmm")
			return "generated object pixel offsets differ after initialization"
		if("icemoon_surface_mining_site.dmm")
			return "generated appearance, fuel and corpse vars differ after initialization"
	var/expected = verified[suffix]
	if(!expected)
		return "no matching post-initialization comparison"
	if(rustg_hash_file(RUSTG_HASH_MD5, mappath) != expected)
		return "map changed since post-initialization comparison"
	return null

/// Resolve type families and variant IDs before handing the single-level recipe to workers.
/datum/planet_ruins/proc/rd_pool()
	var/list/rows = list()
	var/list/selected = selected_templates()
	var/list/available = list()
	var/list/pool = list()
	for(var/key in selected)
		var/datum/map_template/ruin/ruin = selected[key]
		available[ruin.type] = TRUE
		pool |= ruin
	// A linked ruin may come from another theme or from outside an explicit selection.
	for(var/i = 1, i <= length(pool), i++)
		var/datum/map_template/ruin/ruin = pool[i]
		if(ruin.rd_needs_lower_level())
			continue
		var/list/exclude = list()
		var/list/linked = list()
		for(var/link_type in ruin.always_spawn_with)
			if(!(ruin.always_spawn_with[link_type] in list(PLACE_DEFAULT, PLACE_SAME_Z)))
				return null
			for(var/other_key in SSmapping.ruins_templates)
				var/datum/map_template/ruin/other = SSmapping.ruins_templates[other_key]
				if(istype(other, link_type) && !other.rd_needs_lower_level())
					linked |= other.type
					pool |= other
		for(var/excluded_type in ruin.never_spawn_with)
			for(var/other_key in selected)
				var/datum/map_template/ruin/other = selected[other_key]
				if(istype(other, excluded_type))
					exclude |= other.type
		rows += list(list("type" = ruin.type, "id" = ruin.id, "width" = ruin.width, "height" = ruin.height,
			"cost" = ruin.cost, "mineral_cost" = ruin.mineral_cost, "weight" = ruin.placement_weight,
			"duplicates" = !!ruin.allow_duplicates, "forced" = !!available[ruin.type] && !!ruin.always_place,
			"unpickable" = !available[ruin.type] || !!ruin.unpickable,
			"exclude" = exclude, "linked" = linked))
	return list("templates" = rows, "budget" = CONFIG_GET(number/lavaland_budget) * budget_multiplier, "mineral_budget" = mineral_budget)

/// seedRuins cannot place this template on a single-level planet.
/datum/map_template/ruin/proc/rd_needs_lower_level()
	for(var/link_type in always_spawn_with)
		if(always_spawn_with[link_type] == PLACE_BELOW)
			return TRUE
	return FALSE

/// A previous ruin's inhabitants can wander into a later reserved rectangle.
/// Only clear ground after its placement has been accepted.
/datum/map_template/ruin/proc/clear_ruin_footprint(list/affected_turfs, datum/rd_planet_plan/rd_budget)
	var/static/list/clear_below_typecache = typecacheof(list(
		/obj/structure/spawner,
		/mob/living/simple_animal,
		/obj/structure/flora
	))
	for(var/turf/T as anything in affected_turfs)
		rd_budget?.check_budget() // VOIDCREW EDIT: budget the clear before stamping.
		for(var/atom/thing as anything in T)
			if(clear_below_typecache[thing.type])
				qdel(thing)

/// Worker rows contain the lower-left offset, level and template type. Only check the
/// envelope here. The worker has already checked occupancy and reserved the rectangle.
/datum/rd_planet_plan/proc/stamp_ruins(obj/structure/overmap/planet/owner)
	var/count = info["ruins"]
	var/placed = 0
	var/list/templates = list()
	for(var/name in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[name]
		templates[ruin.type] = ruin
	var/turf/origin = locate(site.low_x, site.low_y, site.z_value)
	var/strip_top = owner.get_dock_strip_top_y(site.level)
	// Planet settings use the lavaland ore preset in seedRuins as well.
	SSore_generation.ore_vent_minerals = expand_weights(GLOB.ore_vent_minerals_lavaland)
	while(placed < count)
		var/list/rows = RD_CALL("rd_planet_take")(job, "ruins", min(count - placed, 8))
		if(!length(rows) || length(rows) > count - placed)
			log_mapping("Invalid worker ruin count after [placed]/[count] on [owner].")
			return FALSE
		for(var/list/row as anything in rows)
			check_budget()
			var/datum/map_template/ruin/ruin = length(row) == 4 ? templates[row[4]] : null
			if(!ruin || !ruin.rd_corner_fits(row, site, strip_top))
				log_mapping("Invalid worker ruin [placed + 1] on [owner]: [json_encode(row)]")
				return FALSE
			var/turf/corner = locate(origin.x + row[1], origin.y + row[2], origin.z)
			var/list/affected_turfs = ruin.get_affected_turfs(corner)
			ruin.clear_ruin_footprint(affected_turfs, src)
			var/list/bounds
			if(CONFIG_GET(flag/rustdream_native_ruins) && rd_has("ruin"))
				bounds = ruin.rd_load_planned(job, placed + 1, origin, row)
			else
				bounds = ruin.load(corner)
			if(!bounds)
				log_mapping("Failed planned ruin [ruin.mappath] at ([corner.x],[corner.y],[corner.z]).")
				return FALSE
			ruin.loaded++
			for(var/turf/tile as anything in affected_turfs)
				tile.turf_flags |= NO_RUINS
				check_budget()
			var/turf/center = locate(corner.x + round(ruin.width / 2), corner.y + round(ruin.height / 2), corner.z)
			new /obj/effect/landmark/ruin(center, ruin)
			placed++
	log_mapping("Placed [placed] worker-planned ruins on [owner].")
	return TRUE

/datum/map_template/ruin/proc/rd_corner_fits(list/row, datum/map_footprint/site, strip_top)
	if(row[3] != 1 || !isnum(row[1]) || !isnum(row[2]) || row[1] != round(row[1]) || row[2] != round(row[2]))
		return FALSE
	var/pad = TRANSITIONEDGE + SPACERUIN_MAP_EDGE_PAD
	return row[1] >= pad && row[2] >= pad && site.low_y + row[2] > strip_top && \
		row[1] + width + pad <= site.get_width() && row[2] + height + pad <= site.get_height()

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
	if(isnull(rd_area_paths) || rd_fallback_reason)
		return load(corner)
	var/list/bounds = list(corner.x, corner.y, corner.z, corner.x + width - 1, corner.y + height - 1, corner.z)
	var/datum/rd_planet_plan/budget = rd_template_budget(corner)
	// Mirror map_template/load's air detachment before any live turf replacement.
	var/list/to_rebuild = SSair.adjacent_rebuild
	for(var/turf/border as anything in CORNER_BLOCK_OFFSET(corner, width + 2, height + 2, -1, -1))
		budget?.check_budget()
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
		budget?.check_budget()
		tile.AfterChange(CHANGETURF_IGNORE_AIR)
	require_area_resort()
	// Includes pre-existing movables, areas, turfs, late loaders, power, pipes and border air.
	initTemplateBounds(bounds, budget)
	if(has_ceiling)
		generate_ceiling(get_affected_turfs(corner), budget)
#ifdef RUSTDREAM_BENCH
	rd_native_loads++
#endif
	return bounds

/// The native region index iterates the same row-major coordinates and each turf's contents
/// in insertion order. Existing pipes and cables still participate in network setup.
/datum/rd_planet_plan/proc/collect_template_atoms(list/bounds, list/turfs, list/areas, list/cables, list/atmos_machines)
	var/list/pending = list()
	var/scanned = 0
	for(var/turf/tile as anything in turfs)
		if(!(scanned++ % 16))
			check_budget()
		areas |= tile.loc
		if(!(tile.flags_1 & INITIALIZED_1))
			pending += tile
	var/list/fixtures = RD_CALL("rd_region_contents")(bounds[MAP_MINZ], bounds[MAP_MINX], bounds[MAP_MINY], bounds[MAP_MAXX] - bounds[MAP_MINX] + 1, bounds[MAP_MAXY] - bounds[MAP_MINY] + 1)
	for(var/atom/movable/member in fixtures)
		if(!(scanned++ % 16))
			check_budget()
		if(QDELETED(member) || istype(member, /obj/docking_port/mobile))
			continue
		if(!(member.flags_1 & INITIALIZED_1))
			pending += member
		if(istype(member, /obj/structure/cable))
			cables += member
		else if(istype(member, /obj/machinery/atmospherics))
			atmos_machines += member
			var/obj/machinery/atmospherics/machine = member
			machine.rd_template_atmos_pending++
	return areas + pending

/// Mirror the two neighbouring-source wakeups from lighting_object/New for reused overlays.
/// Only the template and its one-tile border can contain such a source.
/turf/proc/rd_wake_ruin_edge_light(list/reused_lights)
	for(var/turf/neighbor as anything in RANGE_TURFS(1, src))
		if(!reused_lights[neighbor])
			continue
		if(isspaceturf(src))
			var/turf/open/space/space_tile = src
			space_tile.enable_starlight()
			return
		var/area/dark_area = neighbor.loc
		if(!dark_area.ambient_lighting && !istype(neighbor, /turf/cordon))
			enable_ambient_bleed(loc)
			return
