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
		// pickweight() uses an integer rand(1,total), then subtracts each original weight.
		// Scaling fractions would change the probabilities (1.5,1.5 has one vs two tickets).
		if(!isnum(weight) || weight <= 0 || weight >= 2 ** 32 || round(weight) != weight)
			return rd_export_fail("weight [weight] for [entry] is not a whole number from 1 to 2^32-1")
		weights[key] = weight
	return weights

/proc/rd_biome_spec(datum/biome/biome)
	if(!istype(biome))
		return rd_export_fail("[biome || "a missing biome"] is not a loaded biome")
	if(rd_has("proc_owner", 2))
		for(var/method in list("generate_features", "generate_overworld"))
			if(RD_CALL("rd_proc_owner")(biome.type, method, 1) != /datum/biome)
				return rd_export_fail("[biome.type] overrides [method], which the classic engine cannot run")
		if(istype(biome, /datum/biome/cave) && RD_CALL("rd_proc_owner")(biome.type, "generate_caves", 1) != /datum/biome/cave)
			return rd_export_fail("[biome.type] overrides generate_caves, which the classic engine cannot run")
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

/// The worker implements PlanetGenerator's algorithm, not arbitrary new DM control flow.
/// Check the resource embedded by this build, independently of the server's working tree.
/// Update the digest after comparing the changed algorithm with both classic generators.
/proc/rd_classic_generator_error(generator_type)
	var/static/matches_source
	if(isnull(matches_source))
		var/source = file2text('voidcrew/datums/mapgen/PlanetGenerator.dm')
		matches_source = istext(source) && md5(replacetext(source, ascii2text(13), "")) == "2fe51f6b0177aa72e5745fcc3c03efaa"
	if(!matches_source)
		return "PlanetGenerator.dm changed since classic engine parity was verified"
	var/static/checked_shared_procs = FALSE
	var/static/shared_proc_error
	if(!checked_shared_procs)
		var/list/contracts = list(
			list('voidcrew/turfs/planet_icons.dm', /datum/planet_icon_rule, "base_state", "501e4180d9be72cc78a6ee2009fef24d"),
			list('voidcrew/turfs/planet_icons.dm', /datum/planet_icon_rule, "percent", "1cedc3f2ef70dcff91b35e7701936cdd"),
			list('voidcrew/turfs/planet_icons.dm', /datum/planet_icon_rule/asteroid, "percent", "5986c3e16817153a7c3ab8a2626d89a5"),
			list('voidcrew/turfs/planet_icons.dm', /datum/planet_icon_rule/cracked_earth, "percent", "8672a3b9fb4eaaafd2cb163e69878033"),
			list('voidcrew/datums/mapgen/biomes/_biome.dm', null, "pickweight", "d75d578989a1ad53e7ad12563fbb7361"),
			list('voidcrew/datums/mapgen/biomes/_biome.dm', /datum/biome, "generate_features", "b0038abc50c301b9a405037c57bfe2fe"),
			list('voidcrew/datums/mapgen/biomes/_biome.dm', /datum/biome, "generate_overworld", "d145790bb1d9a40d97fea39b56161219"),
			list('voidcrew/datums/mapgen/biomes/_biome.dm', /datum/biome/cave, "generate_caves", "cbfae0ff8132e41dda1c4171062137d2"),
			list('voidcrew/turfs/planet_icons.dm', /turf, "roll_planet_icon", "213a0a6ddc56a469e97a3726653b1da0"),
		)
		for(var/list/contract as anything in contracts)
			if(rd_planet_method_digest(contract[1], contract[2], contract[3]) != contract[4])
				shared_proc_error = "[contract[2]]/[contract[3]] changed since classic engine parity was verified"
				break
		checked_shared_procs = TRUE
	if(shared_proc_error)
		return shared_proc_error
	if(!rd_api())
		return null // Stock BYOND can export data offline and always generates in DM.
	if(!rd_has("proc_owner", 2))
		return "engine cannot check classic generator overrides (proc_owner v2 unavailable)"
	var/static/list/checked = list()
	if(generator_type in checked)
		return checked[generator_type]
	for(var/method in list("build_noise_field", "generate_terrain", "generate_overworld", "place_biome_turf", "generate_cave", "populate_terrain", "place_budgeted_spawners", "place_budgeted_anomalies", "pick_anomaly_turf", "place_planet_megafauna"))
		if(RD_CALL("rd_proc_owner")(generator_type, method, 1) != /datum/map_generator/planet_generator)
			checked[generator_type] = "[generator_type] overrides [method], which the classic engine cannot run"
			return checked[generator_type]
	checked[generator_type] = null
	return null

/datum/planet/proc/rd_spec(version = 2, offline = FALSE)
	GLOB.rd_export_reason = null
	if(version != 2)
		return rd_export_fail("unsupported planet spec version [version]")
	if(definition_version != 1 || !ispath(terrain_generator, /datum/map_generator/planet_generator) || !length(SSmapping?.biomes))
		return rd_export_fail("not a version 1 biome planet with a planet generator")
	var/generator_error = rd_classic_generator_error(terrain_generator)
	if(generator_error)
		return rd_export_fail(generator_error)
	var/list/biomes_by_type = list()
	var/list/overworld = rd_biome_rows(overworld_biomes, GLOB.planet_heat_bands, biomes_by_type, FALSE)
	if(isnull(overworld))
		return rd_export_fail("surface biomes: [GLOB.rd_export_reason]")
	var/list/caves = rd_biome_rows(cave_biomes, GLOB.planet_cave_heat_bands, biomes_by_type, TRUE)
	if(isnull(caves))
		return rd_export_fail("cave biomes: [GLOB.rd_export_reason]")
	var/list/level_rows = rd_level_specs()
	var/level_error = classic_levels_error(level_rows)
	if(level_error)
		return rd_export_fail(level_error)
	var/list/level_specs = list()
	var/needs_level_recipe = FALSE
	for(var/depth in 1 to length(level_rows))
		var/list/row = level_rows[depth]
		var/list/exported = row.Copy()
		if(row["landing_turf"])
			var/icon_error = rd_planet_icon_error(row["landing_turf"])
			if(icon_error)
				return rd_export_fail("level [depth] landing turf: [icon_error]")
		for(var/key in row)
			if(!(key in list("cave_only", "rivers", "initial_closed_chance", "links_down", "link_spacing", "link_type", "landing_turf", "dock_strip_rows")))
				needs_level_recipe = TRUE
		for(var/key in list("overworld_biomes", "cave_biomes"))
			if(!(key in row))
				continue
			var/is_cave = key == "cave_biomes"
			var/list/matrix = rd_biome_rows(row[key], is_cave ? GLOB.planet_cave_heat_bands : GLOB.planet_heat_bands, biomes_by_type, is_cave)
			if(isnull(matrix))
				return rd_export_fail("level [depth] [key]: [GLOB.rd_export_reason]")
			exported[key] = matrix
		level_specs += list(exported)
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
	if(!rd_add_stage_two(spec, offline, level_rows))
		return rd_export_fail("[GLOB.rd_export_reason || "stage two export failed"]")
	if(planet_levels > 1 || length(level_specs))
		spec["level_specs"] = length(level_rows) ? level_specs : null
	if(needs_level_recipe)
		spec["requires_level_recipe"] = TRUE
	GLOB.rd_export_reason = null
	return spec

/datum/planet/proc/rd_type_handle(version = 2)
	if(version != 2 || !rd_has("planet", 2))
		return 0
	var/static/list/handles_by_type = list()
	var/static/list/image_handles = list()
	var/use_images = rd_can_commit_planet()
	var/list/handles = use_images ? image_handles : handles_by_type
	if(handles[type])
		return handles[type]
	var/list/spec = rd_spec(2)
	if(isnull(spec))
		rd_route_decline("planet [type] cannot be exported to the engine: [GLOB.rd_export_reason || "unknown reason"]")
		return 0
	if(spec["requires_level_recipe"])
		rd_export_fail("per-level terrain settings require a classic recipe")
		rd_route_decline("planet [type]: [GLOB.rd_export_reason]")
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
/datum/planet/proc/rd_add_stage_two(list/spec, offline, list/rows)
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
	for(var/list/row as anything in rows)
		if(row["landing_turf"])
			class_types |= row["landing_turf"]

	if(!ispath(environment, /datum/planet_environment))
		rd_export_fail("environment [environment] is not a /datum/planet_environment")
		return FALSE
	var/datum/planet_environment/env = new environment
	var/list/classes = list()
	for(var/turf/turf_path as anything in class_types)
		var/icon_error = rd_planet_icon_error(turf_path)
		if(icon_error)
			qdel(env)
			rd_export_fail(icon_error)
			return FALSE
		classes[turf_path] = rd_tile_class_spec(turf_path, env.atmosphere)
	spec["tile_classes"] = classes
	if(!offline && SSrd_planet_tiles?.ready && rd_has("proc_owner") && rd_has("level_certify"))
		for(var/turf/turf_path as anything in class_types)
			SSrd_planet_tiles.discover_image_class(turf_path, classes[turf_path])
	var/list/area_pair = classic_level_areas(1, LAZYACCESS(rows, 1), env.area_type)
	var/list/smooth_areas = rd_classic_smoothing_mask(area_pair)
	spec["smooth_areas"] = smooth_areas
	for(var/depth in 2 to planet_levels)
		var/list/pair = classic_level_areas(depth, LAZYACCESS(rows, depth), env.area_type)
		var/list/mask = rd_classic_smoothing_mask(pair)
		if(json_encode(mask) != json_encode(smooth_areas))
			qdel(env)
			rd_export_fail("level [depth] area smoothing filters require a different neighbor mask from the surface")
			return FALSE
	qdel(env)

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

/// Classic workers store one surface/cave neighbor mask for the whole job.
/proc/rd_classic_smoothing_mask(list/areas)
	var/list/mask = list(null, null)
	for(var/index in 1 to length(areas))
		var/area/home = areas[index]
		var/area/filter = initial(home.area_limited_icon_smoothing)
		if(filter)
			var/list/matches = list()
			for(var/neighbor in 1 to length(areas))
				if(ispath(areas[neighbor], filter))
					matches += neighbor - 1
			mask[index] = matches
	return mask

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

/// Only call mineral_chances implementations explicitly declared safe without a turf.
/proc/rd_planet_ore(list/class_types)
	var/list/walls = list()
	var/list/minerals = list()
	for(var/turf/closed/mineral/random/wall_type as anything in class_types.Copy())
		if(!ispath(wall_type, /turf/closed/mineral/random))
			continue
		var/provider = initial(wall_type.planet_ore_recipe)
		if(!provider)
			return rd_export_fail("mineral wall [wall_type] needs a turf-independent planet_ore_recipe")
		// Resolve the scoped method from a proc body: putting Self::mineral_chances()
		// directly in a type initializer is a circular type reference in Dream Maker.
		var/recipe = call(provider)()
		if(!recipe)
			return rd_export_fail("mineral wall [wall_type] has an empty planet_ore_recipe")
		if(rd_has("proc_owner", 2))
			var/actual_owner = RD_CALL("rd_proc_owner")(wall_type, "mineral_chances")
			if("[recipe]" != "[actual_owner]/mineral_chances" && "[recipe]" != "[actual_owner]/proc/mineral_chances")
				return rd_export_fail("mineral wall [wall_type] overrides mineral_chances without a matching planet_ore_recipe")
			for(var/method in list("ore_roll_chance", "ore_initial_roll", "ore_spawn_choices"))
				if(RD_CALL("rd_proc_owner")(wall_type, method, 1) != /turf/closed/mineral/random)
					return rd_export_fail("mineral wall [wall_type] overrides [method]")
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

/// Fingerprint a single proc. Other code and data in its file can change independently. Preserve indentation, which is executable syntax in DM.
/proc/rd_planet_method_digest(source_file, owner, proc_name)
	var/static/list/file_lines = list()
	if(!file_lines[source_file])
		var/source = file2text(source_file)
		if(!istext(source))
			return null
		file_lines[source_file] = splittext(replacetext(source, ascii2text(13), ""), "\n")
	var/list/body = list()
	var/active = FALSE
	var/method = "[owner]/[proc_name]("
	var/declared_method = "[owner]/proc/[proc_name]("
	for(var/line in file_lines[source_file])
		if(findtextEx(line, method) == 1 || findtextEx(line, declared_method) == 1)
			active = TRUE
		else if(copytext(line, 1, 2) == "/" && !(copytext(line, 1, 3) in list("//", "/*")))
			active = FALSE
		if(!active)
			continue
		var/trimmed = trimtext(line)
		if(length(trimmed) && !(copytext(trimmed, 1, 3) in list("//", "/*")) && copytext(trimmed, 1, 2) != "*")
			body += line
	if(length(body))
		return md5(jointext(body, "\n"))

/// Follow inherited implementations, since a child can get its final icon from ..().
/proc/rd_icon_constructor_error(turf/owner)
	var/static/list/checked = list()
	if(owner in checked)
		return checked[owner]
	var/error
	var/source_file = initial(owner.planet_icon_source)
	if(owner != initial(owner.planet_icon_initializer) || !source_file || !initial(owner.planet_icon_digest))
		error = "[owner]/Initialize has no reviewed planet icon constructor"
	else
		var/hash = rd_planet_method_digest(source_file, owner, "Initialize")
		if(hash != initial(owner.planet_icon_digest))
			error = "[owner]/Initialize changed since its planet icon rule was verified (digest [hash || "missing"])"
	if(!error)
		var/turf/parent = initial(owner.parent_type)
		if(ispath(parent, /turf))
			var/turf/parent_owner = RD_CALL("rd_proc_owner")(parent, "Initialize", 1)
			if(!parent_owner)
				error = "[parent]/Initialize has missing or duplicate implementations"
			else if(ispath(parent_owner, /turf))
				error = rd_icon_constructor_error(parent_owner)
	checked[owner] = error
	return error

/// New Initialize implementations must describe the icon roll they perform. Data-only
/// turf subtypes inherit a parent's contract unchanged. Enforce it for engine routes.
/proc/rd_planet_icon_error(turf/path)
	if(rd_has("proc_owner", 2))
		var/owner = RD_CALL("rd_proc_owner")(path, "Initialize", 1)
		if(!owner)
			return "[path]/Initialize has missing or duplicate implementations"
		if(owner != initial(path.planet_icon_initializer))
			return "[path] uses [owner]/Initialize without a matching planet_icon_initializer and icon rule"
		if(RD_CALL("rd_proc_owner")(path, "roll_planet_icon", 1) != /turf)
			return "[path] overrides the shared roll_planet_icon implementation"
		var/constructor_error = rd_icon_constructor_error(owner)
		if(constructor_error)
			return "[path]: [constructor_error]"
	var/turf/declared_owner = initial(path.planet_icon_initializer)
	var/rule_type = initial(path.planet_icon_rule)
	if(ispath(declared_owner, /turf) && path != declared_owner)
		var/constructor_rule = initial(declared_owner.planet_icon_rule)
		if(rule_type != constructor_rule && (!constructor_rule || !ispath(rule_type, constructor_rule)))
			return "[path] declares [rule_type] but the inherited [declared_owner]/Initialize rolls [constructor_rule || "no icon rule"]"
	var/datum/planet_icon_rule/rule = planet_icon_rule_for(rule_type)
	if(!rule)
		return rule_type ? "[path] has an invalid planet_icon_rule" : null
	if(rd_has("proc_owner", 2))
		// Export calls these on the typepath; stock passes a live turf. Only
		// the reviewed implementations agree on the initial state of that turf.
		if(RD_CALL("rd_proc_owner")(rule_type, "base_state", 1) != /datum/planet_icon_rule)
			return "[path] icon rule [rule_type] overrides base_state, which the classic engine cannot run"
		var/static/list/percent_owners = list(/datum/planet_icon_rule, /datum/planet_icon_rule/asteroid, /datum/planet_icon_rule/cracked_earth)
		if(!(RD_CALL("rd_proc_owner")(rule_type, "percent", 1) in percent_owners))
			return "[path] icon rule [rule_type] overrides percent, which the classic engine cannot run"
	var/chance = rule.percent(path)
	if(!isnum(chance) || round(chance) != chance || chance < -1 || chance > 100)
		return "[path] has an invalid icon variance [chance]"
	if(isnull(rule.suffixes))
		if(!isnum(rule.first) || !isnum(rule.last) || round(rule.first) != rule.first || round(rule.last) != rule.last || rule.last < rule.first || rule.last - rule.first >= 65535)
			return "[path] has an invalid icon suffix range"
	else if(!islist(rule.suffixes) || !length(rule.suffixes) || length(rule.suffixes) > 65535)
		return "[path] needs 1 to 65535 icon suffixes"
	return null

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
	var/datum/planet_icon_rule/rule = planet_icon_rule_for(initial(turf_path.planet_icon_rule))
	var/list/suffixes
	var/variance = 0
	if(rule)
		variance = rule.percent(turf_path)
		base = rule.base_state(turf_path)
		suffixes = rule.suffixes
		if(isnull(suffixes) && variance > 0)
			suffixes = list()
			for(var/index in rule.first to rule.last)
				suffixes += index

	var/list/variants = list()
	if(!length(suffixes) || variance <= 0)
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
