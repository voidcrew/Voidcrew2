/// Snapshot the odds pickweight() would use, without rewriting the biome singleton.
/proc/rd_turf_weights(list/source)
	if(!islist(source) || !length(source))
		return null
	return rd_pick_weights(source, /turf)

/proc/rd_pick_weights(list/source, base_type, allows_boss = FALSE)
	var/list/weights = list()
	for(var/entry in source)
		var/key = entry
		if(allows_boss && entry == SPAWN_MEGAFAUNA)
			key = "megafauna"
		else if(!ispath(entry, base_type))
			return rd_export_fail("[entry] is not a [base_type]")
		var/weight = source[entry]
		if(isnull(weight) || weight == 0)
			weight = 1
		// WP-04 reads weights as unsigned 32-bit integers.
		if(!isnum(weight) || weight <= 0 || weight >= 2 ** 32 || round(weight) != weight)
			return rd_export_fail("weight [weight] for [entry] is not a whole number from 1 to 2^32-1")
		weights[key] = weight
	return weights

/proc/rd_biome_spec(datum/biome/biome)
	if(!istype(biome))
		return rd_export_fail("[biome || "a missing biome"] is not a loaded biome")
	var/list/open = rd_turf_weights(biome.open_turf_types)
	if(isnull(open))
		return null
	var/list/closed = list()
	if(istype(biome, /datum/biome/cave))
		var/datum/biome/cave/cave = biome
		closed = rd_turf_weights(cave.closed_turf_types)
		if(isnull(closed))
			return null
	return list("key" = biome.type, "open" = open, "closed" = closed)

/// Collect each referenced biome once, in order of first appearance across both matrices.
/proc/rd_biome_rows(list/source, list/heat_bands, list/biomes_by_type, cave)
	var/list/rows = list()
	if(isnull(source))
		return rows
	if(!islist(source))
		return rd_export_fail("biome matrix is not a list")
	if(!length(source))
		return rows
	if(length(source) != length(heat_bands))
		return rd_export_fail("biome matrix has [length(source)] heat rows, not [length(heat_bands)]")
	for(var/heat in heat_bands)
		var/list/band = source[heat]
		if(!islist(band) || length(band) != length(GLOB.planet_humidity_bands))
			return rd_export_fail("biome matrix row [heat] does not have [length(GLOB.planet_humidity_bands)] humidity cells")
		var/list/row = list()
		for(var/humidity in GLOB.planet_humidity_bands)
			var/biome_type = band[humidity]
			if(!ispath(biome_type, cave ? /datum/biome/cave : /datum/biome))
				return rd_export_fail("[biome_type || "an empty cell"] is not a [cave ? "cave " : ""]biome")
			if(!(biome_type in biomes_by_type))
				var/list/entry = rd_biome_spec(SSmapping.biomes[biome_type])
				if(isnull(entry) || entry["key"] != biome_type)
					return rd_export_fail("biome [biome_type]: [GLOB.rd_export_reason || "not exportable"]")
				biomes_by_type[biome_type] = entry
			row += biome_type
		rows += list(row)
	return rows

/proc/rd_valid_shares(list/shares, count)
	if(!islist(shares) || length(shares) != count)
		return FALSE
	var/total = 0
	for(var/share in shares)
		if(!isnum(share) || share < 0)
			return FALSE
		total += share
	return total > 0

/datum/planet/proc/rd_spec(version = 1, offline = FALSE)
	GLOB.rd_export_reason = null
	if(!(version in list(1, 2)) || definition_version != 1 || !ispath(terrain_generator, /datum/map_generator/planet_generator) || !length(SSmapping?.biomes))
		return rd_export_fail("not a version 1 biome planet with a planet generator")
	var/list/biomes_by_type = list()
	var/list/overworld = rd_biome_rows(overworld_biomes, GLOB.planet_heat_bands, biomes_by_type, FALSE)
	if(isnull(overworld))
		return rd_export_fail("surface biomes: [GLOB.rd_export_reason]")
	var/list/caves = rd_biome_rows(cave_biomes, GLOB.planet_cave_heat_bands, biomes_by_type, TRUE)
	if(isnull(caves))
		return rd_export_fail("cave biomes: [GLOB.rd_export_reason]")
	if(!length(biomes_by_type))
		return rd_export_fail("no biomes")
	var/list/biomes = list()
	for(var/biome_type in biomes_by_type)
		biomes += list(biomes_by_type[biome_type])

	var/datum/map_generator/planet_generator/gen = new terrain_generator
	var/list/ca = list(gen.initial_closed_chance, gen.smoothing_iterations, gen.birth_limit, gen.death_limit)
	for(var/value in ca)
		if(!isnum(value) || round(value) != value || value < 0 || value > 255)
			qdel(gen)
			return rd_export_fail("cave automaton setting [value] is not a whole number from 0 to 255")
	var/list/spec
	if(isnum(gen.mountain_height) && isnum(gen.perlin_zoom) && gen.perlin_zoom > 0 && \
		rd_valid_shares(gen.heat_shares, 6) && rd_valid_shares(gen.cave_heat_shares, 4) && rd_valid_shares(gen.humidity_shares, 5))
		spec = list(
			"v" = version, "name" = "[type]",
			"mountain_height" = gen.mountain_height, "perlin_zoom" = gen.perlin_zoom,
			"heat_shares" = gen.heat_shares.Copy(), "cave_heat_shares" = gen.cave_heat_shares.Copy(),
			"humidity_shares" = gen.humidity_shares.Copy(), "ca" = ca,
			"biomes" = biomes, "overworld" = overworld, "caves" = caves,
		)
	qdel(gen)
	if(!spec)
		return rd_export_fail("generator height, zoom or band shares are not usable")
	if(version == 2)
		if(!rd_add_stage_two(spec, offline))
			return rd_export_fail("[GLOB.rd_export_reason || "stage two export failed"]")
		if(planet_levels > 1)
			spec["level_specs"] = rd_level_specs()
	GLOB.rd_export_reason = null
	return spec

/datum/planet/proc/rd_type_handle(version = 1)
	if(!(version in list(1, 2)) || !rd_has("planet", version))
		return 0
	var/static/list/handles_by_version = list(list(), list())
	var/static/list/image_handles = list()
	var/use_images = version == 2 && rd_can_commit_planet()
	var/list/handles = use_images ? image_handles : handles_by_version[version]
	if(handles[type])
		return handles[type]
	var/list/spec = rd_spec(version)
	if(isnull(spec))
		rd_route_decline("planet [type] cannot be exported to the engine: [GLOB.rd_export_reason || "unknown reason"]")
		return 0
	if(use_images)
		var/list/classes = spec["tile_classes"]
		for(var/turf/open/path as anything in rd_reviewed_turfs())
			if(classes[path])
				rd_register_image_context(path, classes[path])
	var/handle = RD_CALL("rd_planet_define")(spec)
	if(handle)
		handles[type] = handle
		return handle
	rd_route_decline("planet [type] was refused by the engine: [handle || "no handle"]")
	return 0

/// Expand only the classes reachable from this planet, including river banks and ore replacements.
/datum/planet/proc/rd_add_stage_two(list/spec, offline = FALSE)
	var/list/class_types = list()
	for(var/list/entry as anything in spec["biomes"])
		var/datum/biome/biome = SSmapping.biomes[entry["key"]]
		entry["flora"] = rd_pick_weights(biome.flora_spawn_list, /atom/movable)
		entry["features"] = rd_pick_weights(biome.feature_spawn_list, /atom/movable)
		entry["mobs"] = rd_pick_weights(biome.mob_spawn_list, /atom/movable, TRUE)
		entry["dangerous"] = rd_pick_weights(biome.dangerous_mob_spawn_list, /atom/movable)
		entry["megafauna"] = rd_pick_weights(biome.megafauna_spawn_list, /mob/living)
		if(isnull(entry["flora"]) || isnull(entry["features"]) || isnull(entry["mobs"]) || isnull(entry["dangerous"]) || isnull(entry["megafauna"]))
			rd_export_fail("biome [biome.type] spawn lists: [GLOB.rd_export_reason || "not exportable"]")
			return FALSE
		entry["flora_chance"] = biome.flora_spawn_chance
		entry["feature_chance"] = biome.feature_spawn_chance
		entry["mob_chance"] = biome.mob_spawn_chance
		for(var/field in list("open", "closed"))
			for(var/turf_type in entry[field])
				class_types |= turf_type

	if(river_settings)
		if(!ispath(river_settings, /datum/planet_rivers))
			rd_export_fail("river settings [river_settings] are not a /datum/planet_rivers")
			return FALSE
		var/datum/planet_rivers/rivers = new river_settings
		var/river_error = rivers.validation_error()
		if(river_error)
			qdel(rivers)
			rd_export_fail("river settings: [river_error]")
			return FALSE
		if(rivers.enabled)
			class_types |= rivers.turf_type
			spec["rivers"] = list("turf_type" = rivers.turf_type, "node_count" = rivers.node_count,
				"spread_chance" = rivers.spread_chance, "spread_loss" = rivers.spread_loss,
				"detour_chance" = rivers.detour_chance, "biomes" = rivers.biomes?.Copy())
		qdel(rivers)

	var/list/ore = rd_planet_ore(class_types)
	if(isnull(ore))
		rd_export_fail("ore: [GLOB.rd_export_reason || "not exportable"]")
		return FALSE
	spec["ore"] = ore

	if(!ispath(environment, /datum/planet_environment))
		rd_export_fail("environment [environment] is not a /datum/planet_environment")
		return FALSE
	var/datum/planet_environment/env = new environment
	var/list/classes = list()
	for(var/turf/turf_path as anything in class_types)
		classes[turf_path] = rd_tile_class_spec(turf_path, env.atmosphere)
	spec["tile_classes"] = classes
	var/list/areas = list(env.area_type, /area/overmap_encounter/planetoid/cave)
	qdel(env)
	var/list/smooth_areas = list(null, null)
	for(var/index in 1 to length(areas))
		var/area/home = areas[index]
		var/area/filter = initial(home.area_limited_icon_smoothing)
		if(filter)
			var/list/matches = list()
			for(var/neighbor in 1 to length(areas))
				if(ispath(areas[neighbor], filter))
					matches += neighbor - 1
			smooth_areas[index] = matches
	spec["smooth_areas"] = smooth_areas

	var/list/anomalies = rd_pick_weights(GLOB.voidcrew_planet_anomalies, /obj/effect/anomaly)
	if(isnull(anomalies))
		rd_export_fail("anomaly list: [GLOB.rd_export_reason || "not exportable"]")
		return FALSE
	spec["bands"] = list(
		rd_population_band(1, 0, ZONE_PLANET_SPAWNER_BUDGET_GREEN, ZONE_PLANET_ANOMALY_BUDGET_GREEN, FALSE, anomalies),
		rd_population_band(ZONE_PLANET_MOB_CHANCE_MULT_YELLOW, ZONE_PLANET_MOB_UPGRADE_PROB_YELLOW, ZONE_PLANET_SPAWNER_BUDGET_YELLOW, ZONE_PLANET_ANOMALY_BUDGET_YELLOW, TRUE, anomalies),
		rd_population_band(ZONE_PLANET_MOB_CHANCE_MULT_RED, ZONE_PLANET_MOB_UPGRADE_PROB_RED, ZONE_PLANET_SPAWNER_BUDGET_RED, ZONE_PLANET_ANOMALY_BUDGET_RED, TRUE, anomalies))
	// get_dock_strip_top_y() is inclusive of both the anchor row and the top row.
	spec["dock_strip_rows"] = 1 + RESERVE_DOCK_DEFAULT_PADDING + RESERVE_DOCK_MAX_SIZE_SHORT + PLANET_DOCK_HOSTILE_CLEARANCE
	if(planet_size > PLANET_FULL_SIZE)
		spec["wide_docks"] = rd_planet_berth_rectangles()
	if((offline || rd_has("ruin")) && ispath(ruin_settings, /datum/planet_ruins))
		var/datum/planet_ruins/settings = new ruin_settings
		if(settings.enabled && !settings.validation_error())
			var/list/pool = settings.rd_pool()
			if(!isnull(pool))
				spec["ruins"] = pool
		qdel(settings)
	return TRUE

/// Worker coordinates are zero-based offsets from the survey footprint's southwest tile.
/proc/rd_planet_berth_rectangles()
	var/padding = RESERVE_DOCK_DEFAULT_PADDING
	var/first = padding + 1
	return list(
		list("name" = "primary", "x" = first, "y" = first, "width" = RESERVE_DOCK_MAX_SIZE_LONG, "height" = RESERVE_DOCK_MAX_SIZE_SHORT),
		list("name" = "secondary", "x" = first + RESERVE_DOCK_MAX_SIZE_LONG + padding, "y" = first, "width" = RESERVE_DOCK_MAX_SIZE_LONG, "height" = RESERVE_DOCK_MAX_SIZE_SHORT))

/proc/rd_population_band(multiplier, upgrade, spawners, anomalies, bosses_allowed, list/anomaly_types)
	return list("mob_chance_mult" = multiplier, "mob_upgrade_prob" = upgrade,
		"spawner_budget" = spawners, "anomaly_budget" = anomalies,
		"megafauna_allowed" = bosses_allowed, "anomalies" = anomaly_types)

/// These authored list procs can be called without placing a live rock. A new wall must
/// register its recipe explicitly because an override may read the world or change its odds.
/proc/rd_planet_ore(list/class_types)
	var/static/list/recipes = list(
		/turf/closed/mineral/random/volcanic = /turf/closed/mineral/random/volcanic::mineral_chances(),
		/turf/closed/mineral/random/beach = /turf/closed/mineral/random/beach::mineral_chances(),
		/turf/closed/mineral/random/jungle = /turf/closed/mineral/random/jungle::mineral_chances(),
		/turf/closed/mineral/random/snow = /turf/closed/mineral/random/snow::mineral_chances(),
		/turf/closed/mineral/random/volcanic/voidcrew = /turf/closed/mineral/random/volcanic/voidcrew::mineral_chances(),
		/turf/closed/mineral/random/high_chance/volcanic/voidcrew = /turf/closed/mineral/random/high_chance/volcanic/voidcrew::mineral_chances(),
		/turf/closed/mineral/random/high_chance/wasteland = /turf/closed/mineral/random/high_chance/wasteland::mineral_chances())
	var/list/walls = list()
	var/list/minerals = list()
	for(var/wall_type in class_types.Copy())
		if(!ispath(wall_type, /turf/closed/mineral/random))
			continue
		var/recipe = recipes[wall_type]
		if(!recipe)
			return rd_export_fail("mineral wall [wall_type] is not listed in rd_planet_ore()")
		var/list/authored = call(recipe)()
		if(!islist(authored))
			return rd_export_fail("mineral wall [wall_type] has no mineral_chances() list")
		var/list/profiles = list()
		for(var/band in list(ZONE_GREEN, ZONE_YELLOW, ZONE_RED))
			var/list/choices = authored.Copy()
			apply_planet_ore_profile(choices, band)
			for(var/ore_path in choices.Copy())
				if(!choices[ore_path]) // expand_weights skips zero entries.
					choices -= ore_path
				else if(ispath(ore_path, /turf))
					class_types |= ore_path
				else if(ispath(ore_path, /obj/item/stack/ore))
					var/obj/item/stack/ore/mineral = ore_path
					minerals[ore_path] = list("spread_chance" = initial(mineral.spreadChance), "scan_state" = initial(mineral.scan_state))
				else
					return rd_export_fail("mineral wall [wall_type] lists [ore_path], which is neither a turf nor an ore")
			profiles += list(list("chance" = planet_ore_roll_chance(band), "choices" = choices))
		walls[wall_type] = profiles
	for(var/rock_path in class_types.Copy())
		if(ispath(rock_path, /turf/closed/mineral))
			var/turf/closed/mineral/rock = rock_path
			var/floor_type = initial(rock.turf_type)
			if(floor_type)
				class_types |= floor_type
	return list("walls" = walls, "minerals" = minerals)

/proc/rd_tile_class_spec(turf/turf_path, atmosphere)
	var/flags = initial(turf_path.smoothing_flags)
	var/can_smooth = initial(turf_path.canSmoothWith)
	if(can_smooth && can_smooth[1] == "-")
		flags |= SMOOTH_OBJ
	var/list/record = list("dense" = initial(turf_path.density), "opaque" = initial(turf_path.opacity),
		"gas" = ispath(turf_path, /turf/open) ? (isnull(atmosphere) ? initial(turf_path.initial_gas_mix) : atmosphere) : null,
		"turf_flags" = initial(turf_path.turf_flags), "indestructible_floor" = ispath(turf_path, /turf/open/indestructible),
		"smoothing_flags" = flags, "smoothing_groups" = rd_smoothing_groups(initial(turf_path.smoothing_groups)),
		"can_smooth_with" = rd_smoothing_groups(can_smooth),
		"base_icon_state" = initial(turf_path.base_icon_state) || initial(turf_path.icon_state) || "",
		"image" = 0, "icon_variants" = rd_icon_variants(turf_path))
	if(ispath(turf_path, /turf/closed/mineral))
		var/turf/closed/mineral/rock = turf_path
		record["mineral_floor"] = initial(rock.turf_type)
		record["mineral_amount"] = initial(rock.mineralAmt)
		record["scan_state"] = initial(rock.scan_state)
	return record

/proc/rd_smoothing_groups(groups)
	if(!groups)
		return list()
	var/list/ids = UNWRAP_SMOOTHING_GROUPS(groups, ids)
	return ids

/// A zero image handle schedules Initialize until engine images have been certified.
/// The worker draws uniformly from these rows, so weighted base/variant rolls must
/// retain their multiplicity. expand_weights reduces the multiplicities by their GCD.
/proc/rd_icon_variants(turf/turf_path)
	var/base = initial(turf_path.base_icon_state)
	var/default_state = initial(turf_path.icon_state)
	var/list/suffixes = list()
	var/variance = 100
	if(ispath(turf_path, /turf/open/misc/asteroid/sand/beach))
		suffixes += ""
	else if(ispath(turf_path, /turf/open/misc/asteroid/sand/dark))
		for(var/i in 6 to 8)
			suffixes += i
	else if(ispath(turf_path, /turf/open/misc/asteroid/sand))
		for(var/i in 0 to 5)
			suffixes += i
	else if(ispath(turf_path, /turf/open/misc/asteroid))
		var/turf/open/misc/asteroid/asteroid = turf_path
		if(initial(asteroid.has_floor_variance))
			variance = initial(asteroid.floor_variance)
			for(var/i in 0 to 12)
				suffixes += i
	else if(ispath(turf_path, /turf/open/misc/dirt/jungle/wasteland))
		var/turf/open/misc/dirt/jungle/wasteland/ground = turf_path
		variance = initial(ground.floor_variance)
		base = default_state
		for(var/i in 0 to 12)
			suffixes += i
	else if(ispath(turf_path, /turf/open/misc/wasteland))
		for(var/i in 1 to 33)
			suffixes += i
	else if(ispath(turf_path, /turf/open/floor/plating/rubble))
		suffixes = list("full", "slab", "plate", "pillar")
	else if(ispath(turf_path, /turf/open/floor/plating/tunnel))
		suffixes = list("intact", "dirty", "rusty", "chess", "chess2", "hole", "wastelandfull", "wastelandfullvar", "wasteland")
	else if(ispath(turf_path, /turf/open/misc/dust))
		suffixes = list("1", "2")

	var/list/variants = list()
	if(!length(suffixes) || !variance)
		if(!(initial(turf_path.smoothing_flags) & USES_SMOOTHING) && base && base != default_state)
			variants += list(list(0, default_state))
		return variants
	var/list/weights = list()
	if(variance < 100)
		weights[default_state] = (100 - variance) * length(suffixes)
	for(var/suffix in suffixes)
		var/state = "[base][suffix]"
		weights[state] += variance
	for(var/state in expand_weights(weights))
		variants += list(list(0, state))
	return variants
