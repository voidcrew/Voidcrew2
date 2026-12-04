/// A turf the engine installs through the level commit equals, var by var, the same class placed by the DM
/// generator's place_biome_turf on an identical patch, lighting corners included. The terrain half of the
/// retired rustdream_planet_build test, on the install path that remains.
/datum/unit_test/rustdream_commit_parity
	priority = TEST_LONGER
	/// Each class is compared on this many fresh patch pairs, to catch an intermittent mismatch.
	var/repeats = 4

/datum/unit_test/rustdream_commit_parity/Run()
	if(!rd_has("planet", 2) || !rd_has("job") || !rd_can_commit_planet())
		if(world.GetConfig("env", "RUSTDREAM_TEST_PLANET") == "1")
			TEST_FAIL("The commit parity run requires native planet level commit.")
		return
	// A level of our own, in no zone, so no planet is ever dealt onto the patches.
	var/datum/space_level/level = SSmapping.add_new_zlevel("RustDream commit parity", list(), mint_reason = "unit test rustdream_commit_parity")
	var/list/rect = map_slot_rect(MAP_TENANT_CLASS_PLANET, 1)
	var/low_y = rect[2] + 4
	for(var/turf_type in list(/turf/open/misc/asteroid/sand/beach, /turf/closed/mineral, /turf/open/misc/asteroid/sand/beach/lit))
		for(var/attempt in 1 to repeats)
			compare_class(turf_type, level, rect[1] + 4, rect[1] + 14, low_y, attempt)
			low_y += 7

/// Install a 3x3 of one class with the level commit and place its twin with the DM generator, then compare.
/datum/unit_test/rustdream_commit_parity/proc/compare_class(turf/turf_type, datum/space_level/level, engine_x, twin_x, low_y, attempt)
	var/z = level.z_value
	var/is_cave = ispath(turf_type, /turf/closed)
	// Each patch sits in a cordon ring, the way a planet slot does.
	for(var/origin_x in list(engine_x, twin_x))
		for(var/turf/edge as anything in block(origin_x - 1, low_y - 1, z, origin_x + 3, low_y + 3, z))
			if(edge.x == origin_x - 1 || edge.x == origin_x + 3 || edge.y == low_y - 1 || edge.y == low_y + 3)
				level.place_cordon_turf(edge)

	var/area/overmap_encounter/planetoid/beach/surface = new
	surface.prepare_planet_definition()
	var/datum/planet/definition = surface.planet_type
	var/list/spec = definition.rd_spec(2)
	if(!spec)
		return TEST_FAIL("Beach export failed: [GLOB.rd_export_reason]")
	var/list/matrix_rows = spec[is_cave ? "caves" : "overworld"]
	var/biome_key = matrix_rows[1][1]
	var/list/entry
	for(var/list/candidate as anything in spec["biomes"])
		if(candidate["key"] == biome_key)
			entry = candidate
	var/list/weights = list()
	weights[turf_type] = 1
	entry["open"] = weights
	entry["closed"] = is_cave ? weights.Copy() : list()
	entry["flora_chance"] = 0
	entry["feature_chance"] = 0
	entry["mob_chance"] = 0
	spec["biomes"] = list(entry)
	for(var/list/band_row as anything in matrix_rows)
		for(var/i in 1 to length(band_row))
			band_row[i] = biome_key
	spec[is_cave ? "overworld" : "caves"] = list()
	spec -= "rivers"
	spec -= "ruins"
	// The DM route reserves the landing strip after terrain; leave it out of both sides.
	spec["dock_strip_rows"] = 0
	spec["ore"] = rd_planet_ore(list(turf_type))
	var/list/classes = list()
	classes[turf_type] = rd_tile_class_spec(turf_type, surface.planet_environment.atmosphere)
	spec["tile_classes"] = classes
	if(ispath(turf_type, /turf/open) && (turf_type in rd_reviewed_turfs()))
		rd_register_image_context(turf_type, classes[turf_type])
	var/handle = RD_CALL("rd_planet_define")(spec)

	var/datum/map_zone/zone = allocate(/datum/map_zone)
	zone.tenant_class = MAP_TENANT_CLASS_PLANET
	zone.slots = list(null, null, null, null)
	var/datum/map_footprint/site = allocate(/datum/map_footprint)
	site.tenant_class = MAP_TENANT_CLASS_PLANET
	site.slot_index = 1
	site.zone = zone
	site.level = level
	site.owner = src
	site.z_value = z
	site.low_x = engine_x
	site.low_y = low_y
	site.high_x = engine_x + 2
	site.high_y = low_y + 2
	zone.slots[1] = site

	var/datum/rd_planet_plan/plan = allocate(/datum/rd_planet_plan)
	plan.size = 3
	plan.band = 0
	plan.seed = 313
	plan.use_level_commit = TRUE
	plan.recipe_handle = handle
	plan.job = RD_CALL("rd_planet_submit")(handle, list("seed" = 313, "width" = 3, "height" = 3, "band" = 0, "deadline" = null))
	if(!plan.job || rd_job_wait(plan.job) != RD_JOB_DONE)
		return TEST_FAIL("Could not generate the single-class [turf_type] job.")
	plan.info = RD_CALL("rd_planet_info")(plan.job)
	var/installed = plan.install(surface, site)
	site.owner = null
	zone.slots[1] = null
	if(!installed)
		return TEST_FAIL("[turf_type] level commit refused: [plan.refused_reason] [plan.refused_detail]")
	if(!plan.committed_areas)
		return TEST_FAIL("[turf_type] installed without the level commit.")
	var/area/destination = is_cave ? plan.cave : surface
	if(!destination)
		return TEST_FAIL("[turf_type] commit has no [is_cave ? "cave" : "surface"] area.")

	var/datum/map_generator/planet_generator/generator = surface.map_generator
	for(var/turf/tile as anything in block(twin_x, low_y, z, twin_x + 2, low_y + 2, z))
		tile.change_area(tile.loc, surface)
		var/turf/placed = generator.place_biome_turf(tile, turf_type, is_cave)
		if(is_cave)
			placed.change_area(surface, destination)
		placed.generating_biome = SSmapping.biomes[biome_key]

	var/list/engine_tiles = block(engine_x, low_y, z, engine_x + 2, low_y + 2, z)
	var/list/twin_tiles = block(twin_x, low_y, z, twin_x + 2, low_y + 2, z)
	settle_lighting(engine_tiles + twin_tiles)
	wait_for_settle(engine_tiles + twin_tiles)
	var/list/mismatches = list()
	var/list/known_seen = list()
	var/fields = 0
	for(var/index in 1 to length(engine_tiles))
		var/turf/native = engine_tiles[index]
		var/turf/twin = twin_tiles[index]
		if(native.type != turf_type || twin.type != turf_type)
			mismatches += "([index]) type [native.type] / [twin.type]"
			continue
		for(var/key in twin.vars)
			// vars is the view being enumerated. A turf's pixloc is its position, like x and y.
			if(key == "x" || key == "y" || key == "pixloc" || key == "vars")
				continue
			fields++
			if(!(key in native.vars))
				mismatches += "([index]) [key] only on the DM tile"
			else if(key == "atmos_adjacent_turfs" ? !same_neighbours(twin, native) : !equal_value(twin.vars[key], native.vars[key], twin, native))
				var/known = known_difference(key, twin, native)
				if(known)
					known_seen[known] = TRUE
				else
					mismatches += "([index]) [key] ([twin.vars[key]] / [native.vars[key]])"
		for(var/key in native.vars)
			if(!(key in twin.vars))
				mismatches += "([index]) [key] only on the native tile"
	for(var/known in known_seen)
		TEST_NOTICE(src, "[turf_type] pair [attempt]: known difference: [known]")
	if(length(mismatches))
		TEST_FAIL("[turf_type] parity, pair [attempt]: [jointext(mismatches, ", ")]")
	else
		TEST_NOTICE(src, "[turf_type] pair [attempt]: compared [fields] fields over 9 tiles.")

/// Differences between the two routes that were measured and explained (wp209). Each is a finding,
/// reported as a notice; any other difference fails the test.
/datum/unit_test/rustdream_commit_parity/proc/known_difference(key, turf/twin, turf/native)
	// The commit writes 0 to a junction the DM route never touches on a type that does not smooth.
	if(key == "smoothing_junction" && isnull(twin.smoothing_junction) && native.smoothing_junction == 0 && !twin.smoothing_flags)
		return "smoothing_junction null on the DM tile, 0 on the native tile (non-smoothing type)"
	// place_biome_turf queues adjacency on SSair; the commit links it at once.
	if(key == "atmos_adjacent_turfs" && (SSair.adjacent_rebuild[twin] || SSair.adjacent_rebuild[native]))
		return "air adjacency still queued on SSair for one side"
	// A cave tile laid in the surface area next to a cave neighbour takes ambient bleed light
	// settings, switched off when it moves into the cave. Neither tile emits light.
	if((key in list("light_range", "light_power", "light_color", "light_on")) && !twin.light_on && !native.light_range)
		return "switched-off ambient bleed light settings left on DM cave tiles"
	return null

/// Air adjacency is a set: gas flows along each pair whatever its position in the list. The commit
/// publishes edges in turf order and SSair in the order its rebuild queue ran (wp210).
/datum/unit_test/rustdream_commit_parity/proc/same_neighbours(turf/twin, turf/native)
	return relative_neighbours(twin) ~= relative_neighbours(native)

/datum/unit_test/rustdream_commit_parity/proc/relative_neighbours(turf/tile)
	var/list/out = list()
	for(var/turf/other as anything in tile.atmos_adjacent_turfs)
		out += "[other.x - tile.x],[other.y - tile.y],[other.z - tile.z]=[tile.atmos_adjacent_turfs[other]]"
	return sortTim(out, GLOBAL_PROC_REF(cmp_text_asc))

/// A fresh test world's SSlighting is still on its first fire through the roundstart backlog
/// (wp210 measured about 98,000 queued sources and 22,000 queued holders here), so a holder queued
/// by place_biome_turf can sit on its fullbright placeholder for a minute. Run the subsystem's own
/// three steps (SSlighting fire(): sources, corners, holders) now for the patches' own entries, and
/// take them out of its queues as a deleted source does, so nothing is processed twice.
/datum/unit_test/rustdream_commit_parity/proc/settle_lighting(list/tiles)
	if(SSlighting.rd_native)
		return
	for(var/turf/tile as anything in tiles)
		var/datum/light_source/source = tile.light
		if(source?.needs_update)
			SSlighting.sources_queue -= source
			SSlighting.current_sources -= source
			source.update_corners()
			if(!QDELETED(source))
				source.needs_update = LIGHTING_NO_UPDATE
	for(var/turf/tile as anything in tiles)
		for(var/datum/lighting_corner/corner as anything in list(tile.lighting_corner_NE, tile.lighting_corner_SE, tile.lighting_corner_SW, tile.lighting_corner_NW))
			if(corner?.needs_update)
				SSlighting.corners_queue -= corner
				corner.needs_update = FALSE
				corner.update_objects()
	for(var/turf/tile as anything in tiles)
		var/datum/lighting_object/holder = tile.lighting_object
		if(holder?.needs_update)
			SSlighting.objects_queue -= holder
			holder.update()
			holder.needs_update = FALSE

/// Smoothing and air adjacency run on their subsystems, which can also be behind on a fresh world.
/// Compare the settled state of both patches.
/datum/unit_test/rustdream_commit_parity/proc/wait_for_settle(list/tiles)
	var/reason
	for(var/tick in 1 to 2400)
		reason = busy_reason(tiles)
		if(!reason)
			return
		sleep(world.tick_lag)
	TEST_NOTICE(src, "Still unsettled after 2400 ticks: [reason]")

/datum/unit_test/rustdream_commit_parity/proc/busy_reason(list/tiles)
	for(var/turf/tile as anything in tiles)
		var/where = "([tile.x],[tile.y])"
		if(tile.smoothing_flags & SMOOTH_QUEUED)
			return "smoothing queued at [where]"
		if(SSair.adjacent_rebuild[tile])
			return "air adjacency queued at [where]"
		if(tile.light?.needs_update)
			return "light source queued at [where]"
		if(tile.lighting_object?.needs_update)
			return "lighting object queued at [where]"
		for(var/datum/lighting_corner/corner as anything in list(tile.lighting_corner_NE, tile.lighting_corner_SE, tile.lighting_corner_SW, tile.lighting_corner_NW))
			if(corner?.needs_update)
				return "lighting corner queued at [where]"
	return null

/// Each tile owns distinct light datums and neighbours. Compare them in tile-relative coordinates.
/// Unrecognised reference differences fail the test.
/datum/unit_test/rustdream_commit_parity/proc/equal_value(left, right, turf/a, turf/b)
	if(left == right)
		return TRUE
	if(islist(left) && islist(right))
		var/list/lhs = left
		var/list/rhs = right
		if(length(lhs) != length(rhs))
			return FALSE
		for(var/i in 1 to length(lhs))
			var/lkey = lhs[i]
			var/rkey = rhs[i]
			if(!equal_value(lkey, rkey, a, b))
				return FALSE
			if(!isnum(lkey) && !isnull(lkey) && !equal_value(lhs[lkey], rhs[rkey], a, b))
				return FALSE
		return TRUE
	if(isturf(left) && isturf(right))
		var/turf/lhs = left
		var/turf/rhs = right
		return lhs.x - a.x == rhs.x - b.x && lhs.y - a.y == rhs.y - b.y && lhs.z == rhs.z
	if(istype(left, /datum/lighting_corner) && istype(right, /datum/lighting_corner))
		var/datum/lighting_corner/lhs = left
		var/datum/lighting_corner/rhs = right
		return lhs.x - a.x == rhs.x - b.x && lhs.y - a.y == rhs.y - b.y && lhs.z == rhs.z && lhs.cache_r == rhs.cache_r && lhs.cache_g == rhs.cache_g && lhs.cache_b == rhs.cache_b
	if(istype(left, /datum/lighting_object) && istype(right, /datum/lighting_object))
		var/datum/lighting_object/lhs = left
		var/datum/lighting_object/rhs = right
		if(lhs.affected_turf == a && rhs.affected_turf == b && lhs.needs_update == rhs.needs_update && lhs.current_underlay.appearance == rhs.current_underlay.appearance)
			return TRUE
		var/mutable_appearance/lu = lhs.current_underlay
		var/mutable_appearance/ru = rhs.current_underlay
		TEST_NOTICE(src, "lighting object at ([a.x],[a.y]) / ([b.x],[b.y]): needs_update [lhs.needs_update]/[rhs.needs_update], underlay [lu?.icon_state] alpha [lu?.alpha] color [json_encode(lu?.color)] / [ru?.icon_state] alpha [ru?.alpha] color [json_encode(ru?.color)]")
		return FALSE
	if(istype(left, /datum/light_source) && istype(right, /datum/light_source))
		var/datum/light_source/lhs = left
		var/datum/light_source/rhs = right
		return lhs.source_atom == a && rhs.source_atom == b && lhs.light_range == rhs.light_range && lhs.light_color == rhs.light_color && lhs.light_power == rhs.light_power
	if(istype(left, /matrix) && istype(right, /matrix))
		var/matrix/lhs = left
		var/matrix/rhs = right
		return lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c && lhs.d == rhs.d && lhs.e == rhs.e && lhs.f == rhs.f
	return FALSE
