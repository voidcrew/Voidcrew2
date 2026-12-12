/// The green wasteland worker plan from the failed landing, with a standing co-tenant.
/datum/unit_test/rd_lost_engine_landing
	priority = TEST_LONGER
	var/obj/structure/overmap/planet/resident
	var/obj/structure/overmap/planet/wasteland/target

/datum/unit_test/rd_lost_engine_landing/Destroy()
	for(var/obj/structure/overmap/planet/contact in list(target, resident))
		contact.preserve_level = FALSE
		contact.cancel_despawn_timer()
		if(contact.mapzone)
			contact.unload_level()
	return ..()

/datum/unit_test/rd_lost_engine_landing/Run()
	if(!rd_has("planet", 2))
		return
	resident = allocate(/obj/structure/overmap/planet/jungle, SSovermap.get_unused_overmap_square())
	if(resident.load_level() || !resident.loaded)
		return TEST_FAIL("The resident jungle must stand before placing the wasteland.")
	resident.cancel_despawn_timer()
	target = allocate(/obj/structure/overmap/planet/wasteland, SSovermap.get_unused_overmap_square())
	target.zone_band = 1
	TEST_ASSERT_NOTNULL(target.rd_prepare_plan(411096), "Could not submit the wasteland worker plan.")
	if(target.load_level() || !target.rd_built)
		return TEST_FAIL("The Lost Engine landing failed.")
	var/datum/map_footprint/site = target.footprint
	if(site.z_value != resident.footprint.z_value || site.slot_index != 2)
		return TEST_FAIL("Expected the wasteland in slot 2 alongside the resident jungle.")
	if(!site.contains_turf(target.reserve_dock?.loc) || !resident.footprint.contains_turf(resident.reserve_dock?.loc))
		return TEST_FAIL("Both planets must remain dockable.")
	var/list/placements = list(
		list(/datum/map_template/ruin/wasteland/abductor_crash, 48, 80),
		list(/datum/map_template/ruin/wasteland/seed_vault, 49, 59),
		list(/datum/map_template/ruin/wasteland/heirophant, 24, 57),
		list(/datum/map_template/ruin/wasteland/youreinsane, 87, 84),
	)
	for(var/list/placement as anything in placements)
		var/found = FALSE
		for(var/obj/effect/landmark/ruin/mark as anything in GLOB.ruin_landmarks)
			var/datum/map_template/ruin/ruin = mark.ruin_template
			if(ruin?.type == placement[1] && site.contains_turf(get_turf(mark)) && mark.x == site.low_x + placement[2] + round(ruin.width / 2) && mark.y == site.low_y + placement[3] + round(ruin.height / 2))
				found = TRUE
				break
		if(!found)
			return TEST_FAIL("Missing or misplaced [placement[1]].")
	var/turf/scrubber_tile = locate(site.low_x + 92, site.low_y + 87, site.z_value)
	var/obj/machinery/atmospherics/components/unary/vent_scrubber/scrubber = locate() in scrubber_tile
	TEST_ASSERT_NOTNULL(scrubber, "Lost Engine is missing its south-facing scrubber.")
	var/obj/machinery/atmospherics/pipe/connected = scrubber.nodes[1]
	if(!connected?.parent?.air || connected.parent != scrubber.parents[1] || !(scrubber in connected.parent.other_atmos_machines))
		return TEST_FAIL("The reciprocal scrubber port must own a working pipeline.")
	if(scrubber.rd_template_atmos_pending)
		return TEST_FAIL("Scrubber still held after the stamp.")

/// Structural invariants that every generated planet must hold on both the
/// RustDream engine terrain path and the original DM PlanetGenerator path.
/datum/unit_test/rustdream_planet_invariants
	abstract_type = /datum/unit_test/rustdream_planet_invariants
	priority = TEST_LONGER
	var/planet_key
	var/contact_type
	var/default_seed = 43001
	var/obj/structure/overmap/planet/test_planet

/datum/unit_test/rustdream_planet_invariants/lava
	planet_key = "lava"
	contact_type = /obj/structure/overmap/planet/lava
	default_seed = 43001

/datum/unit_test/rustdream_planet_invariants/ice
	planet_key = "ice"
	contact_type = /obj/structure/overmap/planet/ice
	default_seed = 43002

/datum/unit_test/rustdream_planet_invariants/beach
	planet_key = "beach"
	contact_type = /obj/structure/overmap/planet/beach
	default_seed = 43003

/datum/unit_test/rustdream_planet_invariants/jungle
	planet_key = "jungle"
	contact_type = /obj/structure/overmap/planet/jungle
	default_seed = 43004

/datum/unit_test/rustdream_planet_invariants/wasteland
	planet_key = "wasteland"
	contact_type = /obj/structure/overmap/planet/wasteland
	default_seed = 43005

/datum/unit_test/rustdream_planet_invariants/Destroy()
	if(!QDELETED(test_planet))
		test_planet.preserve_level = FALSE
		test_planet.cancel_despawn_timer()
		if(world.GetConfig("env", "RUSTDREAM_INVARIANT_SKIP_UNLOAD") != "1" && (test_planet.mapzone || test_planet.loaded))
			test_planet.unload_level()
	test_planet = null
	return ..()

/datum/unit_test/rustdream_planet_invariants/Run()
	var/filter = world.GetConfig("env", "RUSTDREAM_INVARIANT_PLANETS")
	if(filter && !(planet_key in splittext(filter, ",")))
		TEST_NOTICE(src, "Skipped [planet_key] (RUSTDREAM_INVARIANT_PLANETS=[filter]).")
		return

	var/using_engine = rd_has("planet", 2) && rd_has("job")
	var/path_label = using_engine ? "engine" : "dm"
	var/expected_path = world.GetConfig("env", "RUSTDREAM_INVARIANT_EXPECT_PATH")
	if(expected_path && expected_path != path_label)
		return TEST_FAIL("Expected terrain path '[expected_path]', but active path is '[path_label]'.")

	var/turf/overmap_spot = SSovermap.get_unused_overmap_square()
	TEST_ASSERT_NOTNULL(overmap_spot, "No unused overmap square available for [planet_key].")

	test_planet = allocate(contact_type, overmap_spot)
	// Match the benchmark suite's yellow zone band (numeric literal 2 = ZONE_YELLOW).
	test_planet.zone_band = 2
	test_planet.apply_planet_identity()
	test_planet.preserve_level = FALSE
	test_planet.cancel_despawn_timer()

	var/seed = text2num(world.GetConfig("env", "RUSTDREAM_INVARIANT_SEED")) || default_seed
	rand_seed(seed)
	var/load_error = test_planet.load_level()
	if(load_error)
		return TEST_FAIL("load_level() failed for [planet_key] ([path_label]): [load_error]")
	if(!test_planet.loaded)
		return TEST_FAIL("[planet_key] ([path_label]) was not marked loaded.")
	if(rd_has("planet", 2))
		if(!(test_planet.rd_built))
			return TEST_FAIL("The v2 landing silently used fallback generation.")
	TEST_ASSERT_NOTNULL(test_planet.footprint, "[planet_key] ([path_label]) has no footprint.")
	TEST_ASSERT_NOTNULL(test_planet.mapzone, "[planet_key] ([path_label]) has no mapzone.")

	var/datum/map_footprint/fp = test_planet.footprint
	var/datum/space_level/surface_level = test_planet.mapzone.z_levels[1]
	TEST_ASSERT_NOTNULL(surface_level, "[planet_key] ([path_label]) has no surface space_level.")
	if(test_planet.rd_native_ground && !surface_level.cordon_breached)
		for(var/list/strip as anything in surface_level.cordon_strips)
			var/turf/boundary = locate(strip[1], strip[2], fp.z_value)
			if(boundary.type != /turf/cordon)
				return TEST_FAIL("Missing planet boundary at ([boundary.x],[boundary.y]).")
			if(!(boundary.flags_1 & INITIALIZED_1))
				return TEST_FAIL("Uninitialized planet boundary.")
			if(!(boundary.turf_flags & NO_RUINS))
				return TEST_FAIL("Planet boundary lost its ruin exclusion.")
			if(boundary.baseturfs != /turf/cordon)
				return TEST_FAIL("Planet boundary has the wrong baseturf.")
			if(boundary.directional_opacity != ALL_CARDINALS)
				return TEST_FAIL("Planet boundary does not block light.")

	var/list/turf/block_turfs = fp.get_block()
	if(!length(block_turfs))
		return TEST_FAIL("[planet_key] ([path_label]) footprint block is empty.")

	// Wait for SSair's queued adjacency rebuilds on this footprint to finish before checking symmetry.
	var/air_wait_ticks = 0
	var/pending_rebuild = TRUE
	while(pending_rebuild && air_wait_ticks < 200)
		pending_rebuild = FALSE
		if(length(SSair.adjacent_rebuild))
			for(var/turf/tile as anything in block_turfs)
				if(SSair.adjacent_rebuild[tile])
					pending_rebuild = TRUE
					break
		if(pending_rebuild)
			sleep(world.tick_lag)
			air_wait_ticks++

	// Build the planet's authoritative surface, cave, mineral-bank and river palettes from its live definition.
	var/datum/overmap/planet/overmap_def = new test_planet.planet
	var/surface_area_type = overmap_def.surface_area
	var/datum/planet/planet_def = new overmap_def.planet_template
	// Authored islands have their own streams and surface palette.
	var/tidal = istype(planet_def, /datum/planet/multiz/beach)
	var/datum/planet_rivers/river_def
	if(planet_def.river_settings)
		river_def = new planet_def.river_settings
	var/river_enabled = river_def?.enabled
	var/river_turf_type = river_def?.turf_type
	qdel(river_def)
	qdel(overmap_def)

	var/list/surface_biomes = list()
	var/list/surface_turfs = list()
	for(var/heat_band in planet_def.overworld_biomes)
		var/list/row = planet_def.overworld_biomes[heat_band]
		for(var/hum_band in row)
			var/btype = row[hum_band]
			surface_biomes[btype] = TRUE
			var/datum/biome/biome = SSmapping.biomes[btype]
			if(biome)
				for(var/ttype in biome.open_turf_types)
					surface_turfs[ttype] = TRUE

	var/list/cave_biomes = list()
	var/list/cave_open_turfs = list()
	var/list/cave_closed_turfs = list()
	var/list/mineral_bank_turfs = list()
	var/has_random_mineral = FALSE
	for(var/heat_band in planet_def.cave_biomes)
		var/list/row = planet_def.cave_biomes[heat_band]
		for(var/hum_band in row)
			var/btype = row[hum_band]
			cave_biomes[btype] = TRUE
			var/datum/biome/cave/cave_biome = SSmapping.biomes[btype]
			if(cave_biome)
				for(var/ttype in cave_biome.open_turf_types)
					cave_open_turfs[ttype] = TRUE
				if(istype(cave_biome))
					for(var/ttype in cave_biome.closed_turf_types)
						cave_closed_turfs[ttype] = TRUE
						if(ispath(ttype, /turf/closed/mineral/random))
							has_random_mineral = TRUE
						if(ispath(ttype, /turf/closed/mineral))
							var/turf/closed/mineral/mpath = ttype
							var/bank_type = initial(mpath.turf_type)
							if(bank_type)
								mineral_bank_turfs[bank_type] = TRUE
							var/base_type = initial(mpath.baseturfs)
							if(ispath(base_type))
								mineral_bank_turfs[base_type] = TRUE
	qdel(planet_def)

	var/palette_violations = 0
	var/list/palette_samples = list()
	var/cave_pick_violations = 0
	var/list/cave_pick_samples = list()
	var/filler_violations = 0
	var/list/filler_samples = list()
	var/biome_open_violations = 0
	var/list/biome_open_samples = list()
	var/river_ruin_violations = 0

	var/surface_count = 0
	var/cave_count = 0
	var/ruin_count = 0
	var/river_count = 0
	var/ore_variant_count = 0
	var/generated_open_count = 0
	var/planetary_open_count = 0
	var/shared_air_count = 0
	var/active_air_count = 0

	var/list/active_air_lookup = list()
	for(var/turf/active_tile as anything in SSair.active_turfs)
		active_air_lookup[active_tile] = TRUE

	// Exact ruin bounding rectangles (including /area/template_noop micro-ruins) from placed ruin landmarks.
	var/list/ruin_rect_turfs = list()
	for(var/obj/effect/landmark/ruin/ruin_mark as anything in GLOB.ruin_landmarks)
		var/turf/mark_turf = get_turf(ruin_mark)
		if(!mark_turf || !fp.contains_turf(mark_turf) || !ruin_mark.ruin_template)
			continue
		for(var/turf/rt as anything in ruin_mark.ruin_template.get_affected_turfs(mark_turf, centered = TRUE))
			ruin_rect_turfs[rt] = TRUE

	// Populate-stage spawners scrape surrounding mineral walls to baseturf on Initialize:
	// - /obj/structure/spawner/ice_moon/demonic_portal: RANGE_TURFS(3), Manhattan <= 5
	// - /obj/structure/spawner/ice_moon (non-polarbear): RANGE_TURFS(2), Manhattan <= 3
	// - /obj/structure/spawner/ice_moon/polarbear & necropolis_tendril: RANGE_TURFS(1)
	var/list/spawner_scraped_turfs = list()
	for(var/turf/tile as anything in block_turfs)
		for(var/obj/structure/spawner/spawner in tile)
			var/clear_r = 1
			var/max_manhattan = 2
			if(istype(spawner, /obj/structure/spawner/ice_moon/demonic_portal))
				clear_r = 3
				max_manhattan = 5
			else if(istype(spawner, /obj/structure/spawner/ice_moon) && !istype(spawner, /obj/structure/spawner/ice_moon/polarbear))
				clear_r = 2
				max_manhattan = 3
			for(var/turf/near as anything in RANGE_TURFS(clear_r, tile))
				if(abs(tile.x - near.x) + abs(tile.y - near.y) > max_manhattan)
					continue
				if(fp.contains_turf(near) && isnull(near.generating_biome) && !near.planet_river && (mineral_bank_turfs[near.type] || near.type == fp.baseturf))
					spawner_scraped_turfs[near] = TRUE

	var/list/anomaly_rewritten_turfs = list()
	for(var/turf/tile as anything in block_turfs)
		for(var/obj/effect/anomaly/dimensional/anom in tile)
			var/datum/dimension_theme/anom_theme = anom.theme
			if(!anom_theme)
				continue
			for(var/turf/near as anything in RANGE_TURFS(anom.range, tile))
				if(!fp.contains_turf(near) || !isnull(near.generating_biome) || near.planet_river)
					continue
				if(near.type == anom_theme.replace_walls || (islist(anom_theme.replace_floors) && (near.type in anom_theme.replace_floors)))
					anomaly_rewritten_turfs[near] = TRUE

	var/micro_ruin_count = 0
	var/spawner_scraped_count = 0
	var/anomaly_rewritten_count = 0

	for(var/turf/tile as anything in block_turfs)
		var/area/tile_area = tile.loc
		var/is_gen_surface = istype(tile_area, surface_area_type) && istype(tile_area.map_generator, /datum/map_generator/planet_generator)
		var/is_gen_cave = istype(tile_area, /area/overmap_encounter/planetoid/cave) && istype(tile_area.map_generator, /datum/map_generator/planet_generator)
		var/in_ruin_rect = !!ruin_rect_turfs[tile]
		var/is_spawner_scraped = !!spawner_scraped_turfs[tile]
		var/is_anomaly_rewritten = !!anomaly_rewritten_turfs[tile]

		if(test_planet.rd_native_ground && is_gen_cave && tile_area.static_lighting && !tile.space_lit && !in_ruin_rect)
			var/datum/lighting_object/light = tile.lighting_object
			if(!(light && light.affected_turf == tile))
				return TEST_FAIL("Missing cave lighting object at ([tile.x],[tile.y]).")
			var/no_contribution = !tile.lighting_corner_NE && !tile.lighting_corner_SE && !tile.lighting_corner_SW && !tile.lighting_corner_NW
			if(SSlighting.rd_native)
				var/list/published = tile.rd_light_colors()
				if(!published || !no_contribution)
					return TEST_FAIL("Native cave receiver missing or legacy corners allocated.")
				no_contribution = !published[1]
			if(light && !light.needs_update && no_contribution)
				if(light.current_underlay.icon_state != "lighting_dark")
					return TEST_FAIL("Unlit cave has a stale underlay.")
				if(tile.luminosity != !!tile_area.area_has_base_lighting)
					return TEST_FAIL("Unlit cave has incorrect visibility.")

		if(tidal)
			surface_count++
			if(!istype(tile_area, /area/overmap_encounter/planetoid/tidal_isles))
				return TEST_FAIL("Unexpected island area [tile_area.type] at ([tile.x],[tile.y]).")
			if(istype(tile, /turf/closed/massif))
				if(!tile.density || !tile.opacity || !tile.blocks_air || !length(tile.overlays))
					return TEST_FAIL("Incomplete mountain at ([tile.x],[tile.y]).")
			else if(!istype(tile, /turf/open/water/beach) && !istype(tile, /turf/open/openspace/tidal_canyon) && !istype(tile, /turf/open/misc/asteroid/sand/beach) && !istype(tile, /turf/open/misc/grass) && !istype(tile, /turf/open/misc/dirt))
				return TEST_FAIL("Unexpected island surface [tile.type] at ([tile.x],[tile.y]).")
		else if(is_gen_surface)
			surface_count++
		else if(is_gen_cave)
			cave_count++
		else
			ruin_count++

		if(active_air_lookup[tile])
			active_air_count++

		// Invariant: no pre-build filler left (space or genturf).
		if(isspaceturf(tile) || istype(tile, /turf/open/genturf))
			filler_violations++
			if(length(filler_samples) < 5)
				filler_samples += "[tile.type]@([tile.x],[tile.y]) in [tile_area?.type]"

		// Invariant: rivers stay out of ruin areas.
		if(tile.planet_river)
			river_count++
			if(!is_gen_surface && !is_gen_cave)
				river_ruin_violations++

		// Micro-ruin tiles (/area/template_noop inside a ruin rect) and spawner-scraped walls
		// were overwritten after terrain generation; track them explicitly rather than flagging
		// them as terrain palette errors.
		if((is_gen_surface || is_gen_cave) && in_ruin_rect && isnull(tile.generating_biome))
			micro_ruin_count++
			continue
		if((is_gen_surface || is_gen_cave) && is_spawner_scraped)
			spawner_scraped_count++
			continue
		if((is_gen_surface || is_gen_cave) && is_anomaly_rewritten)
			anomaly_rewritten_count++
			continue

		if(test_planet.rd_native_ground && !in_ruin_rect && (is_gen_surface || is_gen_cave) && tile.generating_biome && rd_local_image_classes()[tile.type])
			if(!(tile.flags_1 & INITIALIZED_1))
				return TEST_FAIL("Missing terrain initialization at ([tile.x],[tile.y])")
			if(tile.baseturfs != rd_image_baseturfs(tile.type))
				return TEST_FAIL("Terrain baseturf stack differs on [tile.type].")
			if(ismineralturf(tile) && !(tile.smoothing_flags & SMOOTH_QUEUED))
				if(tile.directional_opacity != ALL_CARDINALS)
					return TEST_FAIL("Mineral [tile.type] has incomplete directional opacity.")
				if(tile.icon_state != "[tile.base_icon_state]-[tile.smoothing_junction]")
					return TEST_FAIL("Mineral [tile.type] has a stale smoothed appearance.")

		if(test_planet.rd_native_ground && tile.type == /turf/open/lava/smooth/lava_land_surface/planetary && tile.planet_river && !(tile.smoothing_flags & SMOOTH_QUEUED))
			var/turf/open/lava/river_tile = tile
			if(river_tile.mask_state != river_tile.icon_state)
				return TEST_FAIL("Lava mask differs from its rendered junction.")
			if(river_tile.icon_state != "[river_tile.base_icon_state]-[river_tile.smoothing_junction]")
				return TEST_FAIL("Lava image differs from its worker junction.")

		// Invariant: palette check on generated surface and cave areas.
		if(is_gen_surface)
			if(tile.planet_river)
				if(!river_enabled || (tile.type != river_turf_type && !mineral_bank_turfs[tile.type]))
					palette_violations++
					if(length(palette_samples) < 5)
						palette_samples += "river:[tile.type]@([tile.x],[tile.y])"
			else if(!surface_turfs[tile.type])
				palette_violations++
				if(length(palette_samples) < 5)
					palette_samples += "surface:[tile.type]@([tile.x],[tile.y])"

			// Surface area must never hold a cave biome pick.
			if(istype(tile.generating_biome, /datum/biome/cave))
				cave_pick_violations++
				if(length(cave_pick_samples) < 5)
					cave_pick_samples += "cave-biome-on-surface:[tile.generating_biome.type]@([tile.x],[tile.y])"

		else if(is_gen_cave)
			var/datum/biome/cave/picked_cave = tile.generating_biome
			var/valid_cave_biome = istype(picked_cave) && cave_biomes[picked_cave.type]
			if(!valid_cave_biome)
				cave_pick_violations++
				if(length(cave_pick_samples) < 5)
					cave_pick_samples += "bad-cave-biome:[tile.generating_biome?.type]@([tile.x],[tile.y])"

			if(tile.planet_river)
				if(!river_enabled || (tile.type != river_turf_type && !mineral_bank_turfs[tile.type]))
					palette_violations++
					if(length(palette_samples) < 5)
						palette_samples += "cave-river:[tile.type]@([tile.x],[tile.y])"
			else
				var/in_cave_palette = cave_open_turfs[tile.type] || cave_closed_turfs[tile.type]
				var/is_ore_variant = !in_cave_palette && has_random_mineral && ismineralturf(tile)
				if(is_ore_variant)
					ore_variant_count++
				if(!in_cave_palette && !is_ore_variant)
					palette_violations++
					if(length(palette_samples) < 5)
						palette_samples += "cave:[tile.type]@([tile.x],[tile.y])"
				if(valid_cave_biome && !is_ore_variant && !(tile.type in picked_cave.open_turf_types) && !(tile.type in picked_cave.closed_turf_types))
					cave_pick_violations++
					if(length(cave_pick_samples) < 5)
						cave_pick_samples += "turf-not-in-cave-biome:[tile.type]/[picked_cave.type]@([tile.x],[tile.y])"

		// Invariant: generating_biome is set on every generated open tile.
		if((is_gen_surface || is_gen_cave) && isopenturf(tile))
			generated_open_count++
			if(!istype(tile.generating_biome, /datum/biome))
				biome_open_violations++
				if(length(biome_open_samples) < 5)
					biome_open_samples += "[tile.type]@([tile.x],[tile.y])"
			else if(is_gen_surface && !surface_biomes[tile.generating_biome.type])
				biome_open_violations++
				if(length(biome_open_samples) < 5)
					biome_open_samples += "wrong-surface-biome:[tile.generating_biome.type]@([tile.x],[tile.y])"
			else if(is_gen_cave && !cave_biomes[tile.generating_biome.type])
				biome_open_violations++
				if(length(biome_open_samples) < 5)
					biome_open_samples += "wrong-cave-biome:[tile.generating_biome.type]@([tile.x],[tile.y])"

			var/turf/open/open_tile = tile
			if(open_tile.planetary_atmos && !open_tile.blocks_air && !open_tile.planet_river)
				planetary_open_count++
				if(open_tile.has_shared_planet_air())
					shared_air_count++

	// Invariant: atmos adjacency is symmetric on a deterministic grid sample across the footprint.
	var/adj_sampled_tiles = 0
	var/adj_checked_edges = 0
	var/adj_open_edges = 0
	var/adj_violations = 0
	var/list/adj_samples = list()
	for(var/sy = fp.low_y + 1; sy <= fp.high_y - 1; sy += 4)
		for(var/sx = fp.low_x + 1; sx <= fp.high_x - 1; sx += 4)
			var/turf/sample_tile = locate(sx, sy, fp.z_value)
			if(!sample_tile)
				continue
			adj_sampled_tiles++
			for(var/dir in GLOB.cardinals)
				var/turf/neighbor = get_step(sample_tile, dir)
				if(!neighbor || !fp.contains_turf(neighbor))
					continue
				adj_checked_edges++
				var/forward = !!LAZYACCESS(sample_tile.atmos_adjacent_turfs, neighbor)
				var/reverse = !!LAZYACCESS(neighbor.atmos_adjacent_turfs, sample_tile)
				if(forward && reverse)
					adj_open_edges++
				else if(forward != reverse || (test_planet.rd_built && isopenturf(sample_tile) && isopenturf(neighbor) && !length(sample_tile.contents) && !length(neighbor.contents) && sample_tile.generating_biome && neighbor.generating_biome && rd_simple_air_classes()[sample_tile.type] && rd_simple_air_classes()[neighbor.type] && !sample_tile.blocks_air && !neighbor.blocks_air))
					adj_violations++
					if(length(adj_samples) < 5)
						adj_samples += "([sx],[sy])->([neighbor.x],[neighbor.y]) fwd=[forward] rev=[reverse] types=[sample_tile.type]/[neighbor.type]"

	// Invariant: the dock strip carries NO_RUINS and holds no ruin areas or ruin rectangles.
	var/strip_top_y = min(test_planet.get_dock_strip_top_y(surface_level), fp.high_y)
	var/dock_strip_tiles = 0
	var/dock_flag_violations = 0
	var/dock_ruin_violations = 0
	var/dock_river_cleared_flag = 0
	var/dock_spawner_cleared_flag = 0
	var/list/dock_flag_samples = list()
	for(var/turf/strip_tile as anything in block(locate(fp.low_x, fp.low_y, fp.z_value), locate(fp.high_x, strip_top_y, fp.z_value)))
		dock_strip_tiles++
		var/area/strip_area = strip_tile.loc
		var/in_planetoid = istype(strip_area, /area/overmap_encounter/planetoid) && istype(strip_area.map_generator, /datum/map_generator/planet_generator)
		if(tidal)
			in_planetoid = istype(strip_area, /area/overmap_encounter/planetoid/tidal_isles)
		if(!in_planetoid || ruin_rect_turfs[strip_tile])
			dock_ruin_violations++
		if(!(strip_tile.turf_flags & NO_RUINS))
			// Rivers and adjacent-to-strip spawners run after reserve_dock_strip(), and ChangeTurf
			// does not carry NO_RUINS across swaps.
			if(strip_tile.planet_river)
				dock_river_cleared_flag++
			else if(spawner_scraped_turfs[strip_tile] || anomaly_rewritten_turfs[strip_tile])
				dock_spawner_cleared_flag++
			else
				dock_flag_violations++
				if(length(dock_flag_samples) < 5)
					dock_flag_samples += "[strip_tile.type]@([strip_tile.x],[strip_tile.y])"

	var/shared_air_pct = planetary_open_count ? round(100 * shared_air_count / planetary_open_count, 0.01) : 100
	var/shared_air_ok = !planetary_atmos_shared_mix_enabled() || !planetary_open_count || (shared_air_count / planetary_open_count) >= 0.90

	var/list/receipt = list(
		"planet" = planet_key,
		"path" = path_label,
		"seed" = seed,
		"tiles" = length(block_turfs),
		"surface_tiles" = surface_count,
		"cave_tiles" = cave_count,
		"ruin_tiles" = ruin_count,
		"micro_ruin_tiles" = micro_ruin_count,
		"spawner_scraped_tiles" = spawner_scraped_count,
		"anomaly_rewritten_tiles" = anomaly_rewritten_count,
		"river_tiles" = river_count,
		"ore_variant_tiles" = ore_variant_count,
		"generated_open_tiles" = generated_open_count,
		"air_wait_ticks" = air_wait_ticks,
		"air_pending_after_wait" = pending_rebuild,
		"adj_sampled_tiles" = adj_sampled_tiles,
		"adj_checked_edges" = adj_checked_edges,
		"adj_open_edges" = adj_open_edges,
		"dock_strip_tiles" = dock_strip_tiles,
		"dock_river_cleared_flag" = dock_river_cleared_flag,
		"dock_spawner_cleared_flag" = dock_spawner_cleared_flag,
		"planetary_open_tiles" = planetary_open_count,
		"shared_air_tiles" = shared_air_count,
		"shared_air_pct" = shared_air_pct,
		"active_air_tiles" = active_air_count,
		"invariants" = list(
			"palette" = (palette_violations == 0),
			"cave_area_picks" = (cave_pick_violations == 0),
			"no_filler" = (filler_violations == 0),
			"generating_biome_open" = (biome_open_violations == 0),
			"adjacency_symmetric" = (!pending_rebuild && adj_violations == 0 && adj_open_edges > 0),
			"dock_strip_flag" = (dock_flag_violations == 0 && dock_ruin_violations == 0),
			"rivers_out_of_ruins" = (river_ruin_violations == 0),
			"shared_air" = shared_air_ok,
		),
		"violations" = list(
			"palette" = palette_violations,
			"cave_area_picks" = cave_pick_violations,
			"no_filler" = filler_violations,
			"generating_biome_open" = biome_open_violations,
			"adjacency_symmetric" = adj_violations,
			"dock_strip_flag" = dock_flag_violations,
			"dock_strip_ruins" = dock_ruin_violations,
			"rivers_out_of_ruins" = river_ruin_violations,
		),
		"samples" = list(
			"palette" = palette_samples,
			"cave_area_picks" = cave_pick_samples,
			"no_filler" = filler_samples,
			"generating_biome_open" = biome_open_samples,
			"adjacency_symmetric" = adj_samples,
			"dock_strip_flag" = dock_flag_samples,
		),
	)

	var/out_path = world.GetConfig("env", "RUSTDREAM_INVARIANT_OUT")
	if(out_path)
		rustg_file_append("[json_encode(receipt)]\n", out_path)

	TEST_NOTICE(src, "[planet_key] ([path_label]): tiles=[length(block_turfs)] surface=[surface_count] cave=[cave_count] ruins=[ruin_count] rivers=[river_count] ore_var=[ore_variant_count] adj_edges=[adj_checked_edges](open=[adj_open_edges],wait=[air_wait_ticks]) dock_strip=[dock_strip_tiles](river_no_flag=[dock_river_cleared_flag]) shared_air=[shared_air_pct]% active_air=[active_air_count]")

	if(palette_violations)
		TEST_FAIL("[planet_key] ([path_label]) palette invariant: [palette_violations] violations ([jointext(palette_samples, ", ")])")
	if(cave_pick_violations)
		TEST_FAIL("[planet_key] ([path_label]) cave_area_picks invariant: [cave_pick_violations] violations ([jointext(cave_pick_samples, ", ")])")
	if(filler_violations)
		TEST_FAIL("[planet_key] ([path_label]) no_filler invariant: [filler_violations] violations ([jointext(filler_samples, ", ")])")
	if(biome_open_violations)
		TEST_FAIL("[planet_key] ([path_label]) generating_biome_open invariant: [biome_open_violations] violations ([jointext(biome_open_samples, ", ")])")
	if(pending_rebuild)
		TEST_FAIL("[planet_key] ([path_label]) adjacency_symmetric invariant: SSair.adjacent_rebuild did not drain within 200 ticks.")
	if(adj_violations || adj_open_edges == 0)
		TEST_FAIL("[planet_key] ([path_label]) adjacency_symmetric invariant: [adj_violations] asymmetric edges, open_edges=[adj_open_edges] ([jointext(adj_samples, ", ")])")
	if(dock_flag_violations || dock_ruin_violations)
		TEST_FAIL("[planet_key] ([path_label]) dock_strip_flag invariant: missing_flag=[dock_flag_violations], ruins_in_strip=[dock_ruin_violations] ([jointext(dock_flag_samples, ", ")])")
	if(river_ruin_violations)
		TEST_FAIL("[planet_key] ([path_label]) rivers_out_of_ruins invariant: [river_ruin_violations] river tiles in ruin areas.")
	if(!shared_air_ok)
		TEST_FAIL("[planet_key] ([path_label]) shared_air invariant: only [shared_air_pct]% ([shared_air_count]/[planetary_open_count]) planetary open tiles hold shared air.")

	// Unload immediately so running multiple subtypes in one process releases the map slot cleanly.
	// Single-planet RustDream UNIT_TESTS processes can set RUSTDREAM_INVARIANT_SKIP_UNLOAD=1 so
	// the 15k-turf teardown sweep does not push 70-hull UNIT_TESTS boot memory over the 6 GiB cap.
	test_planet.cancel_despawn_timer()
	if(world.GetConfig("env", "RUSTDREAM_INVARIANT_SKIP_UNLOAD") != "1")
		var/unloaded = test_planet.unload_level()
		if(!unloaded)
			TEST_FAIL("[planet_key] ([path_label]) failed to unload after invariant check.")
