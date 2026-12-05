/datum/unit_test/rustdream_planet_export/Run()
	var/has_planet = rd_has("planet", 2)
	if(world.GetConfig("env", "RUSTDREAM_TEST_PLANET") == "1" && !has_planet)
		return TEST_FAIL("The engine integration run requires planet API 2.")
	var/list/handles = list()
	for(var/planet_type in list(/datum/planet/beach, /datum/planet/jungle, /datum/planet/lava, /datum/planet/snow, /datum/planet/wasteland))
		var/datum/planet/planet = allocate(planet_type)
		// Retired v1 route must decline both export and handle creation.
		if(!isnull(planet.rd_spec(1)) || !findtext(GLOB.rd_export_reason, "unsupported planet spec version"))
			return TEST_FAIL("[planet_type] must decline retired v1 spec export (reason: [GLOB.rd_export_reason]).")
		if(planet.rd_type_handle(1) != 0)
			return TEST_FAIL("[planet_type] must decline retired v1 handle creation.")
		var/list/v2 = planet.rd_spec(2)
		if(!islist(v2) || v2["v"] != 2 || v2["name"] != "[planet_type]")
			return TEST_FAIL("Missing or invalid v2 spec for [planet_type].")
		var/datum/map_generator/planet_generator/gen = allocate(planet.terrain_generator)
		var/list/ca = list(gen.initial_closed_chance, gen.smoothing_iterations, gen.birth_limit, gen.death_limit)
		if(v2["mountain_height"] != gen.mountain_height || v2["perlin_zoom"] != gen.perlin_zoom || !compare_list(v2["ca"], ca) || \
			!compare_list(v2["heat_shares"], gen.heat_shares) || !compare_list(v2["cave_heat_shares"], gen.cave_heat_shares) || !compare_list(v2["humidity_shares"], gen.humidity_shares))
			return TEST_FAIL("Wrong generator settings for [planet_type].")
		var/list/keys = list()
		for(var/entry in v2["biomes"])
			if(!islist(entry) || !ispath(entry["key"], /datum/biome) || (entry["key"] in keys))
				return TEST_FAIL("[planet_type] has an invalid or duplicate biome entry.")
			var/datum/biome/biome = SSmapping.biomes[entry["key"]]
			if(!biome || !weights_match(entry["open"], biome.open_turf_types))
				return TEST_FAIL("[planet_type] has incorrect open turf weights for [entry["key"]].")
			var/datum/biome/cave/cave = biome
			if(!weights_match(entry["closed"], istype(cave) ? cave.closed_turf_types : list()))
				return TEST_FAIL("[planet_type] has incorrect closed turf weights for [entry["key"]].")
			keys += biome.type
		if(!matrix_matches(v2["overworld"], planet.overworld_biomes, keys, GLOB.planet_heat_bands, 6) || \
			!matrix_matches(v2["caves"], planet.cave_biomes, keys, GLOB.planet_cave_heat_bands, 4))
			return TEST_FAIL("[planet_type] has an incomplete or misordered heat/humidity matrix.")
		var/v2_error = check_stage_two(planet, v2, keys)
		if(v2_error)
			return TEST_FAIL("[planet_type] v2 export: [v2_error]")
		var/v2_handle = planet.rd_type_handle(2)
		if(has_planet)
			var/datum/planet/another = allocate(planet_type)
			if(!isnum(v2_handle) || v2_handle < 1 || round(v2_handle) != v2_handle || (v2_handle in handles) || another.rd_type_handle(2) != v2_handle)
				return TEST_FAIL("[planet_type] needs a distinct, cached v2 engine type handle (received [v2_handle]).")
			handles += v2_handle
		else if(v2_handle != 0)
			return TEST_FAIL("[planet_type] exposed a handle while the planet system was disabled.")
		TEST_NOTICE(src, "[planet_type]: [length(keys)] live biomes, 6x5 surface and 4x5 cave cells, handle [v2_handle].")

	// These two new subtypes inherit defaults while overriding code. The engine must
	// distinguish them from ordinary data-only subtypes, including through inheritance.
	if(rd_has("proc_owner", 2))
		var/datum/biome/override = allocate(/datum/biome/rd_test_override/child)
		if(!isnull(rd_biome_spec(override)) || !findtext(GLOB.rd_export_reason, "generate_features"))
			TEST_FAIL("Inherited generate_features override was not refused: [GLOB.rd_export_reason]")
		var/gen_error = rd_classic_generator_error(/datum/map_generator/planet_generator/rd_test_override)
		if(!findtext(gen_error, "build_noise_field"))
			TEST_FAIL("An unsupported terrain algorithm must decline with the method name: [gen_error]")
		var/appearance_error = rd_planet_icon_error(/turf/open/misc/dust/rd_test_override)
		if(!findtext(appearance_error, "Initialize"))
			TEST_FAIL("Undeclared turf initializer was not refused: [appearance_error]")
		if(!rd_planet_icon_error(/turf/open/misc/dust/rd_test_wrong_rule))
			TEST_FAIL("A data-only subtype cannot switch to an icon rule its inherited constructor never uses.")
		var/percent_error = rd_planet_icon_error(/turf/open/misc/dust/rd_test_percent)
		if(!findtext(percent_error, "overrides percent"))
			TEST_FAIL("A custom probability that branches on a live turf must be refused: [percent_error]")
		var/base_error = rd_planet_icon_error(/turf/open/misc/dust/rd_test_base)
		if(!findtext(base_error, "overrides base_state"))
			TEST_FAIL("A custom base state that branches on a live turf must be refused: [base_error]")
		var/data_error = rd_planet_icon_error(/turf/open/misc/dust/rd_test_data)
		if(data_error)
			TEST_FAIL("A data-only subtype of the constructor's icon rule must export: [data_error]")
		var/drift_error = rd_planet_icon_error(/turf/open/misc/dust/rd_test_drift)
		if(!findtext(drift_error, "Initialize changed"))
			TEST_FAIL("A changed constructor with the original proc owner must decline: [drift_error]")
		if(!isnull(rd_planet_ore(list(/turf/closed/mineral/random/beach/rd_test_override))) || !findtext(GLOB.rd_export_reason, "mineral_chances"))
			TEST_FAIL("An ore recipe cannot silently outlive its mineral_chances override.")
		var/list/inherited_wall = rd_planet_ore(list(/turf/closed/mineral/random/beach/rd_test_inherited))
		if(!inherited_wall?["walls"]?[/turf/closed/mineral/random/beach/rd_test_inherited])
			TEST_FAIL("A new wall inheriting its ore recipe must export without registration.")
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
	var/list/caves_only = incomplete.rd_spec(2)
	if(!islist(caves_only?["overworld"]) || length(caves_only["overworld"]) || length(caves_only["caves"]) != 4)
		return TEST_FAIL("A caves-only planet must export an empty surface matrix.")
	incomplete.cave_biomes = list("missing bands")
	if(!isnull(incomplete.rd_spec(2)))
		return TEST_FAIL("An incomplete climate table must decline export.")

	// A non-commit worker plan missing terrain rows must refuse loudly rather than falling back to v1.
	var/datum/map_zone/fake_zone = allocate(/datum/map_zone)
	fake_zone.tenant_class = MAP_TENANT_CLASS_PLANET
	fake_zone.slots = list(null, null, null, null)
	var/datum/space_level/fake_level = allocate(/datum/space_level, run_loc_floor_bottom_left.z, "rd_export_test", list())
	fake_level.footprints = list()
	fake_level.cordon_strips = list()
	var/list/slot_rect = map_slot_rect(MAP_TENANT_CLASS_PLANET, 1)
	var/datum/map_footprint/fake_site = allocate(/datum/map_footprint)
	fake_site.tenant_class = MAP_TENANT_CLASS_PLANET
	fake_site.slot_index = 1
	fake_site.zone = fake_zone
	fake_site.level = fake_level
	fake_site.owner = src
	fake_site.z_value = run_loc_floor_bottom_left.z
	fake_site.low_x = slot_rect[1]
	fake_site.low_y = slot_rect[2]
	fake_site.high_x = slot_rect[1]
	fake_site.high_y = slot_rect[2]
	fake_zone.slots[1] = fake_site
	var/area/overmap_encounter/planetoid/beach/fake_surface = allocate(/area/overmap_encounter/planetoid/beach)
	fake_surface.map_generator = allocate(/datum/map_generator/planet_generator)
	var/datum/rd_planet_plan/plan = allocate(/datum/rd_planet_plan)
	plan.size = 1
	plan.use_level_commit = FALSE
	plan.info = list("terrain" = 0)
	var/installed = plan.install(fake_surface, fake_site)
	fake_site.level = null
	fake_site.owner = null
	fake_zone.slots[1] = null
	if(installed || plan.refused_reason != "Worker terrain plan has no terrain rows")
		TEST_FAIL("A plan without terrain rows must fail loudly, got installed=[installed] reason=[plan.refused_reason].")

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

/datum/unit_test/rustdream_planet_export/proc/check_stage_two(datum/planet/planet, list/spec, list/keys)
	if(spec?["v"] != 2 || spec["name"] != "[planet.type]" || length(spec["biomes"]) != length(keys))
		return "missing header or biomes"
	var/list/classes = spec["tile_classes"]
	var/list/ore = spec["ore"]
	if(!length(classes) || !length(ore?["walls"]) || !length(ore["minerals"]))
		return "missing class or ore definitions"
	for(var/list/entry as anything in spec["biomes"])
		var/datum/biome/biome = SSmapping.biomes[entry["key"]]
		if(!(entry["key"] in keys) || entry["flora_chance"] != biome.flora_spawn_chance || entry["feature_chance"] != biome.feature_spawn_chance || entry["mob_chance"] != biome.mob_spawn_chance)
			return "incorrect population chances"
		var/list/tables = list("flora" = biome.flora_spawn_list, "features" = biome.feature_spawn_list, "mobs" = biome.mob_spawn_list,
			"dangerous" = biome.dangerous_mob_spawn_list, "megafauna" = biome.megafauna_spawn_list)
		for(var/field in tables)
			var/list/source = tables[field]
			var/list/snapshot = entry[field]
			if(!islist(snapshot) || length(source) != length(snapshot))
				return "missing [biome.type] [field] table"
			for(var/i in 1 to length(source))
				var/pick_type = source[i]
				var/key = pick_type == SPAWN_MEGAFAUNA ? "megafauna" : pick_type
				if(snapshot[i] != key || snapshot[key] != (source[pick_type] || 1))
					return "misordered or incorrect [biome.type] [field] weight"
		for(var/field in list("open", "closed"))
			for(var/turf/turf_path as anything in entry[field])
				var/list/class = classes[turf_path]
				if(!islist(class) || class["dense"] != initial(turf_path.density) || class["opaque"] != initial(turf_path.opacity) || !istext(class["base_icon_state"]) || !islist(class["icon_variants"]))
					return "missing [turf_path] class properties"
				if(!islist(class["smoothing_groups"]) || !islist(class["can_smooth_with"]) || (ispath(turf_path, /turf/open) && !istext(class["gas"])))
					return "missing [turf_path] smoothing or gas data"
				if(ispath(turf_path, /turf/closed/mineral/random) && length(ore["walls"][turf_path]) != 3)
					return "missing [turf_path] ore profiles"
	for(var/wall in ore["walls"])
		for(var/band in 1 to 3)
			var/list/profile = ore["walls"][wall][band]
			var/list/choices = profile["choices"]
			var/list/expected = ordinary_ore_weights(band)
			if(profile["chance"] != planet_ore_roll_chance(band))
				return "incorrect [wall] band [band] chance"
			for(var/mineral_path in expected)
				if(choices[mineral_path] != expected[mineral_path] || !islist(ore["minerals"][mineral_path]))
					return "incorrect [mineral_path] band [band] profile"
			for(var/path in choices)
				if(ispath(path, /turf) && !islist(classes[path]))
					return "missing [path] replacement class"
	var/datum/planet_rivers/rivers = allocate(planet.river_settings)
	var/list/river_spec = spec["rivers"]
	if(rivers.enabled)
		if(river_spec?["turf_type"] != rivers.turf_type || river_spec["node_count"] != rivers.node_count || river_spec["spread_chance"] != rivers.spread_chance || river_spec["spread_loss"] != rivers.spread_loss || river_spec["detour_chance"] != rivers.detour_chance)
			return "incorrect river recipe"
	else if(!isnull(river_spec))
		return "disabled rivers exported as enabled"
	var/list/bands = spec["bands"]
	if(length(bands) != 3 || bands[1]["megafauna_allowed"] || !bands[2]["megafauna_allowed"] || !bands[3]["megafauna_allowed"])
		return "incorrect zone boss rules"
	if(bands[2]["mob_chance_mult"] != 1.3 || bands[3]["mob_upgrade_prob"] != 40 || bands[3]["spawner_budget"] != 3 || bands[2]["anomaly_budget"] != 2)
		return "incorrect zone budgets or multipliers"
	if(length(bands[1]["anomalies"]) != length(GLOB.voidcrew_planet_anomalies))
		return "incorrect anomaly pool"
	if(spec["dock_strip_rows"] != 54)
		return "incorrect dock strip"
	return null

/datum/biome/rd_test_override/generate_features(turf/new_turf)
	return

/datum/biome/rd_test_override/child

/turf/open/misc/dust/rd_test_override/Initialize(mapload)
	. = ..()
	icon_state = pick("dust1", "dust2")

/turf/closed/mineral/random/beach/rd_test_override/mineral_chances()
	return list(/obj/item/stack/ore/gold = 1)

/turf/closed/mineral/random/beach/rd_test_inherited

/turf/open/misc/dust/rd_test_wrong_rule
	planet_icon_rule = /datum/planet_icon_rule/tunnel

// The stored digest describes just the parent call. The new roll must invalidate it.
/turf/open/misc/dust/rd_test_drift
	planet_icon_initializer = /turf/open/misc/dust/rd_test_drift
	planet_icon_source = 'voidcrew/modules/unit_tests/rustdream_planet_export.dm'
	planet_icon_digest = "748300954ae1c8f1703df1bc112a5cbe"

/turf/open/misc/dust/rd_test_drift/Initialize(mapload)
	. = ..()
	icon_state = pick("dust1", "dust2")

/datum/map_generator/planet_generator/rd_test_override/build_noise_field(seed, min_x, min_y, grid_w, grid_h)
	return ..()

/datum/planet_icon_rule/dust/rd_test_percent/percent(turf/path)
	return ispath(path) ? 100 : 0

/datum/planet_icon_rule/dust/rd_test_base/base_state(turf/path)
	return ispath(path) ? "dust" : "other"

/datum/planet_icon_rule/dust/rd_test_data
	suffixes = list("2", "1")

/turf/open/misc/dust/rd_test_percent
	planet_icon_rule = /datum/planet_icon_rule/dust/rd_test_percent

/turf/open/misc/dust/rd_test_base
	planet_icon_rule = /datum/planet_icon_rule/dust/rd_test_base

/turf/open/misc/dust/rd_test_data
	planet_icon_rule = /datum/planet_icon_rule/dust/rd_test_data
