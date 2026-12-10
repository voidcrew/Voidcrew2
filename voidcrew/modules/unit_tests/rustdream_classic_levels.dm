// A contact available only in unit-test builds. Each depth has its own climate
// table, recognizable floor, background loop, and one-shot sound.
/datum/planet/beach/level_fixture
	planet_levels = 3
	// Beach planets are large whole levels; the fixture keeps the ordinary stack slot.
	whole_level = FALSE
	planet_size = 123
	ruin_settings = null
	river_settings = null

/datum/planet/beach/level_fixture/proc/uniform_table(list/bands, biome)
	var/list/table = list()
	for(var/heat in bands)
		var/list/row = list()
		for(var/humidity in GLOB.planet_humidity_bands)
			row[humidity] = biome
		table[heat] = row
	return table

/datum/planet/beach/level_fixture/rd_level_specs()
	return list(
		list("area_type" = /area/overmap_encounter/planetoid/beach/level_fixture,
			"overworld_biomes" = uniform_table(GLOB.planet_heat_bands, /datum/biome/level_fixture),
			"mountain_height" = 1, "perlin_zoom" = 23, "rivers" = FALSE,
			"links_down" = 1, "link_type" = /obj/structure/ladder),
		list("area_type" = /area/overmap_encounter/planetoid/cave/level_fixture,
			"cave_only" = TRUE, "cave_biomes" = uniform_table(GLOB.planet_cave_heat_bands, /datum/biome/cave/level_fixture),
			"landing_turf" = /turf/open/misc/asteroid/sand/beach/level_fixture,
			"initial_closed_chance" = 0, "smoothing_iterations" = 0, "rivers" = FALSE,
			"links_down" = 1, "link_type" = /obj/structure/ladder),
		list("area_type" = /area/overmap_encounter/planetoid/cave/level_fixture/deep,
			"cave_only" = TRUE, "cave_biomes" = uniform_table(GLOB.planet_cave_heat_bands, /datum/biome/cave/level_fixture/deep),
			"landing_turf" = /turf/open/misc/asteroid/sand/beach/level_fixture/deep,
			"initial_closed_chance" = 100, "smoothing_iterations" = 0, "rivers" = FALSE),
	)

/datum/overmap/planet/beach/level_fixture
	spawn_rate = -1
	planet_template = /datum/planet/beach/level_fixture

/obj/structure/overmap/planet/beach/level_fixture
	planet = /datum/overmap/planet/beach/level_fixture

// Reserve the test floors so a wandering planetary anomaly cannot change the
// layout between completion and inspection. Beach sand has a fixed icon state.
/turf/open/misc/asteroid/sand/beach/level_fixture
	turf_flags = NO_RUINS

/turf/open/misc/asteroid/sand/beach/level_fixture/mid

/turf/open/misc/asteroid/sand/beach/level_fixture/deep

/turf/open/misc/asteroid/sand/beach/level_fixture/deep/bedrock
	density = TRUE

/datum/biome/level_fixture
	open_turf_types = list(/turf/open/misc/asteroid/sand/beach/level_fixture = 1)

/datum/biome/cave/level_fixture
	open_turf_types = list(/turf/open/misc/asteroid/sand/beach/level_fixture/mid = 1)
	closed_turf_types = list(/turf/open/misc/asteroid/sand/beach/level_fixture/deep/bedrock = 1)

/datum/biome/cave/level_fixture/deep
	open_turf_types = list(/turf/open/misc/asteroid/sand/beach/level_fixture/mid = 1)
	closed_turf_types = list(/turf/open/misc/asteroid/sand/beach/level_fixture/deep/bedrock = 1)

/area/overmap_encounter/planetoid/beach/level_fixture
	use_environment_daylight = FALSE
	static_lighting = FALSE
	ambient_lighting = TRUE
	base_lighting_alpha = 92
	base_lighting_color = "#7297AA"
	ambient_buzz = 'sound/ambience/beach/shore.ogg'
	ambientsounds = list('sound/ambience/beach/seag1.ogg')

/area/overmap_encounter/planetoid/cave/level_fixture
	ambient_buzz = 'sound/ambience/lavaland/magma.ogg'
	ambientsounds = list('sound/ambience/lavaland/ambicave.ogg')

/area/overmap_encounter/planetoid/cave/level_fixture/deep
	ambient_buzz = 'sound/ambience/icemoon/ambiicetheme.ogg'
	ambientsounds = list('sound/ambience/icemoon/ambiicesting1.ogg')

/datum/unit_test/rustdream_classic_levels
	priority = TEST_LONGER
	var/obj/structure/overmap/planet/beach/level_fixture/contact

/datum/unit_test/rustdream_classic_levels/Destroy()
	if(!QDELETED(contact) && contact.loaded)
		contact.cancel_despawn_timer()
		contact.unload_level()
	contact = null
	return ..()

/datum/unit_test/rustdream_classic_levels/Run()
	var/list/floors = list(/turf/open/misc/asteroid/sand/beach/level_fixture, /turf/open/misc/asteroid/sand/beach/level_fixture/mid, /turf/open/misc/asteroid/sand/beach/level_fixture/deep)
	var/list/biomes = list(/datum/biome/level_fixture, /datum/biome/cave/level_fixture, /datum/biome/cave/level_fixture/deep)
	var/list/areas = list(/area/overmap_encounter/planetoid/beach/level_fixture, /area/overmap_encounter/planetoid/cave/level_fixture, /area/overmap_encounter/planetoid/cave/level_fixture/deep)
	var/list/loops = list('sound/ambience/beach/shore.ogg', 'sound/ambience/lavaland/magma.ogg', 'sound/ambience/icemoon/ambiicetheme.ogg')
	var/list/shots = list('sound/ambience/beach/seag1.ogg', 'sound/ambience/lavaland/ambicave.ogg', 'sound/ambience/icemoon/ambiicesting1.ogg')
	var/list/first_hashes = list()
	var/engine = !!rd_has("planet", 2)
	if(engine)
		var/datum/planet/beach/level_fixture/definition = allocate(/datum/planet/beach/level_fixture)
		var/list/recipe_args = definition.rd_classic_recipe_spec(FALSE, TRUE)
		if(!islist(recipe_args))
			return TEST_FAIL("Fixture export failed: [GLOB.rd_export_reason]")
		for(var/turf/floor_type as anything in floors)
			var/list/record = recipe_args[3]["surface"]["classes"][floor_type]
			var/list/variants = record["icon_variants"]
			if(!(SSrd_planet_tiles.certified_classes[floor_type]))
				return TEST_FAIL("Expected automatic image certification for [floor_type]: [SSrd_planet_tiles.discovered_classes[floor_type] || "discovery never ran"]; ready=[SSrd_planet_tiles.ready] parent=[initial(floor_type.parent_type)]")
			if(!(record["image"] || variants?[1]?[1]))
				return TEST_FAIL("Expected a real image handle for [floor_type]")
	contact = allocate(/obj/structure/overmap/planet/beach/level_fixture, SSovermap.get_unused_overmap_square())
	contact.preserve_level = FALSE
	for(var/cycle in 1 to 2)
		contact.zone_band = 1
		contact.worldgen_seed = 43719
		rand_seed(contact.worldgen_seed)
		if(engine)
			var/datum/rd_planet_plan/prepared = contact.rd_prepare_plan(contact.worldgen_seed)
			if(!(prepared?.use_classic_recipe))
				return TEST_FAIL("The fixture must submit a classic recipe")
		var/failure = contact.load_level()
		if(failure || !contact.loaded || !contact.footprint)
			return TEST_FAIL("Cycle [cycle] failed to load the level fixture: [failure]")
		contact.cancel_despawn_timer()
		if(!!contact.rd_built != engine)
			return TEST_FAIL("The terrain path did not match the running server")
		if(engine)
			if(!(contact.rd_native_ground))
				return TEST_FAIL("The test planet must land through the classic recipe")
		var/datum/map_zone/claimed_zone = contact.mapzone
		var/slot = contact.footprint.slot_index
		var/tracker_key = contact.planet_key
		if(!(SSplanet_mobs.tracked_planets[tracker_key]))
			return TEST_FAIL("The loaded planet must have a live fauna tracker")
		var/list/layers = contact.footprint.get_stack_footprints()
		if(length(layers) != 3)
			return TEST_FAIL("Fixture must claim all three depths")
		var/list/rectangles = list()
		for(var/depth in 1 to length(layers))
			var/datum/map_footprint/level = layers[depth]
			var/expected_offset = depth - 1
			if(GET_Z_PLANE_OFFSET(level.z_value) != expected_offset)
				return TEST_FAIL("Cycle [cycle], depth [depth]: z [level.z_value] has plane offset [GET_Z_PLANE_OFFSET(level.z_value)], expected [expected_offset]")
			rectangles += list(list(level.low_x, level.low_y, level.high_x, level.high_y, level.z_value))
			var/list/rows = list()
			var/ladder_count = 0
			for(var/y in level.low_y to level.high_y)
				var/list/cells = list()
				for(var/x in level.low_x to level.high_x)
					var/turf/tile = locate(x, y, level.z_value)
					var/area/home = tile.loc
					var/ladder_here = !!(locate(/obj/structure/ladder) in tile)
					var/turf/expected_floor = floors[depth]
					if(depth == 2 && ladder_here)
						expected_floor = floors[1]
					if(depth == 3 && !ladder_here)
						expected_floor = /turf/open/misc/asteroid/sand/beach/level_fixture/deep/bedrock
					var/expected_plane = GET_NEW_PLANE(initial(expected_floor.plane), expected_offset)
					var/expected_layer = initial(expected_floor.layer)
					if(tile.type != expected_floor || tile.generating_biome?.type != biomes[depth] || home.type != areas[depth])
						return TEST_FAIL("Cycle [cycle], depth [depth], ([x],[y]): got [tile.type], [tile.generating_biome?.type], [home.type]")
					if(tile.plane != expected_plane || tile.layer != expected_layer)
						return TEST_FAIL("Cycle [cycle], depth [depth], ([x],[y]) [tile.type]: plane [tile.plane] (expected [expected_plane]), layer [tile.layer] (expected [expected_layer])")
					if(depth == 1 && (home.base_lighting_alpha != 92 || home.base_lighting_color != "#7297AA"))
						return TEST_FAIL("The surface lost its authored lighting")
					if(home.ambient_buzz != loops[depth] || length(home.ambientsounds) != 1 || home.ambientsounds[1] != shots[depth])
						return TEST_FAIL("Depth [depth] did not retain its declared loop and one-shot")
					ladder_count += ladder_here
					cells += "[tile.type]|[tile.generating_biome.type]|[home.type]|[tile.icon_state]|[tile.plane]|[tile.layer]|[ladder_here]"
				rows += md5(jointext(cells, "\n"))
				CHECK_TICK
			if(ladder_count != (depth == 2 ? 2 : 1))
				return TEST_FAIL("Depth [depth] has [ladder_count] ladder endpoints")
			var/layout_hash = md5(jointext(rows, "\n"))
			if(cycle == 1)
				first_hashes += layout_hash
			else
				if(layout_hash != first_hashes[depth])
					return TEST_FAIL("Depth [depth] changed after rebuilding with the same seed")
		if(!(contact.unload_level()))
			return TEST_FAIL("Cycle [cycle] failed to unload")
		if(contact.loaded || contact.unloading || contact.mapzone || contact.footprint)
			return TEST_FAIL("The unloaded contact still owns ground")
		if(SSplanet_mobs.tracked_planets[tracker_key] || (claimed_zone?.taken && claimed_zone.slots[slot]))
			return TEST_FAIL("The unloaded contact retained its tracker or slot")
		for(var/list/rect as anything in rectangles)
			for(var/y in rect[2] to rect[4])
				for(var/x in rect[1] to rect[3])
					var/turf/tile = locate(x, y, rect[5])
					if(tile.type != /turf/open/space/basic || tile.loc.type != /area/space || length(tile.contents))
						return TEST_FAIL("Released cell ([x],[y],[rect[5]]) held [tile.type] in [tile.loc.type] with [length(tile.contents)] movables")
				CHECK_TICK
	TEST_NOTICE(src, "Classic fixture complete: [engine ? "recipe" : "DM"], [jointext(first_hashes, ", ")]")
