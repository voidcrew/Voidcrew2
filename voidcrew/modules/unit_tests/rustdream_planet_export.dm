/datum/unit_test/rustdream_planet_export/Run()
	var/has_planet = rd_has("planet")
	if(world.GetConfig("env", "RUSTDREAM_TEST_PLANET") == "1" && !has_planet)
		return TEST_FAIL("The engine integration run requires planet API 1.")
	var/list/handles = list()
	for(var/planet_type in list(/datum/planet/beach, /datum/planet/jungle, /datum/planet/lava, /datum/planet/snow, /datum/planet/wasteland))
		var/datum/planet/planet = allocate(planet_type)
		var/list/spec = planet.rd_spec()
		if(!islist(spec) || spec["v"] != 1 || spec["name"] != "[planet_type]")
			return TEST_FAIL("Missing or invalid spec for [planet_type].")
		var/datum/map_generator/planet_generator/gen = allocate(planet.terrain_generator)
		var/list/ca = list(gen.initial_closed_chance, gen.smoothing_iterations, gen.birth_limit, gen.death_limit)
		if(spec["mountain_height"] != gen.mountain_height || spec["perlin_zoom"] != gen.perlin_zoom || !compare_list(spec["ca"], ca) || \
			!compare_list(spec["heat_shares"], gen.heat_shares) || !compare_list(spec["cave_heat_shares"], gen.cave_heat_shares) || !compare_list(spec["humidity_shares"], gen.humidity_shares))
			return TEST_FAIL("Wrong generator settings for [planet_type].")
		var/list/keys = list()
		for(var/entry in spec["biomes"])
			if(!islist(entry) || !ispath(entry["key"], /datum/biome) || (entry["key"] in keys))
				return TEST_FAIL("[planet_type] has an invalid or duplicate biome entry.")
			var/datum/biome/biome = SSmapping.biomes[entry["key"]]
			if(!biome || !weights_match(entry["open"], biome.open_turf_types))
				return TEST_FAIL("[planet_type] has incorrect open turf weights for [entry["key"]].")
			var/datum/biome/cave/cave = biome
			if(!weights_match(entry["closed"], istype(cave) ? cave.closed_turf_types : list()))
				return TEST_FAIL("[planet_type] has incorrect closed turf weights for [entry["key"]].")
			keys += biome.type
		if(!matrix_matches(spec["overworld"], planet.overworld_biomes, keys, GLOB.planet_heat_bands, 6) || \
			!matrix_matches(spec["caves"], planet.cave_biomes, keys, GLOB.planet_cave_heat_bands, 4))
			return TEST_FAIL("[planet_type] has an incomplete or misordered heat/humidity matrix.")
		var/handle = planet.rd_type_handle()
		if(has_planet)
			var/datum/planet/another = allocate(planet_type)
			if(!isnum(handle) || handle < 1 || round(handle) != handle || (handle in handles) || another.rd_type_handle() != handle)
				return TEST_FAIL("[planet_type] needs a distinct, cached engine type handle (received [handle]).")
			handles += handle
		else if(handle != 0)
			return TEST_FAIL("[planet_type] exposed a handle while the planet system was disabled.")
		TEST_NOTICE(src, "[planet_type]: [length(keys)] live biomes, 6x5 surface and 4x5 cave cells, handle [handle].")

	// Exercise implicit weights without changing a shared biome used by another test.
	var/datum/biome/sample = allocate(/datum/biome)
	sample.open_turf_types = list(/turf/open/space, /turf/closed/wall = 0)
	var/list/entry = rd_biome_spec(sample)
	if(!weights_match(entry?["open"], sample.open_turf_types) || !isnull(sample.open_turf_types[/turf/open/space]) || sample.open_turf_types[/turf/closed/wall] != 0)
		return TEST_FAIL("Export must snapshot implicit weights without changing its source.")
	sample.open_turf_types[/turf/open/space] = 2 ** 32
	if(!isnull(rd_biome_spec(sample)))
		return TEST_FAIL("An unrepresentable turf weight must decline export.")
	var/datum/planet/incomplete = allocate(/datum/planet/beach)
	incomplete.overworld_biomes = list()
	var/list/caves_only = incomplete.rd_spec()
	if(!islist(caves_only?["overworld"]) || length(caves_only["overworld"]) || length(caves_only["caves"]) != 4)
		return TEST_FAIL("A caves-only planet must export an empty surface matrix.")
	incomplete.cave_biomes = list("missing bands")
	if(!isnull(incomplete.rd_spec()))
		TEST_FAIL("An incomplete climate table must decline export.")

/datum/unit_test/rustdream_planet_export/proc/matrix_matches(list/matrix, list/source, list/keys, list/heat_bands, row_count)
	if(!islist(matrix) || length(matrix) != row_count)
		return FALSE
	for(var/y in 1 to row_count)
		var/list/row = matrix[y]
		if(!islist(row) || length(row) != 5)
			return FALSE
		for(var/x in 1 to 5)
			if(!(row[x] in keys) || row[x] != source[heat_bands[y]][GLOB.planet_humidity_bands[x]])
				return FALSE
	return TRUE

/datum/unit_test/rustdream_planet_export/proc/weights_match(list/weights, list/source)
	if(!islist(weights) || length(weights) != length(source))
		return FALSE
	for(var/i in 1 to length(source))
		var/turf_type = weights[i]
		if(!ispath(turf_type, /turf) || source[i] != turf_type)
			return FALSE
		var/weight = weights[turf_type]
		if(!isnum(weight) || weight <= 0 || round(weight) != weight || weight != (source[turf_type] || 1))
			return FALSE
	return TRUE
