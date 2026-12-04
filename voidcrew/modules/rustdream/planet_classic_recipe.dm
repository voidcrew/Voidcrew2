/// Opt in to generating proved classic planets through the recipe pipeline instead of rd_planet_define.
/datum/config_entry/flag/rustdream_classic_recipes

/// Classic planet types proved byte-equal to rd_planet_define through the recipe route.
/proc/rd_planet_classic_recipe_supported(planet_type)
	return ispath(planet_type, /datum/planet/lava) \
		|| ispath(planet_type, /datum/planet/snow) \
		|| ispath(planet_type, /datum/planet/beach) \
		|| ispath(planet_type, /datum/planet/jungle) \
		|| ispath(planet_type, /datum/planet/wasteland)

/datum/planet/proc/rd_classic_recipe_supported()
	return rd_planet_classic_recipe_supported(type)

/proc/rd_classic_biome_id(biome_path, list/used_ids)
	var/raw = "[biome_path]"
	var/prefix = "/datum/biome/"
	if(findtextEx(raw, prefix) == 1)
		raw = copytext(raw, length(prefix) + 1)
	raw = replacetext(raw, "/", "_")
	if(!length(raw))
		raw = "biome"
	var/candidate = raw
	var/suffix = 2
	while(candidate in used_ids)
		candidate = "[raw]_[suffix]"
		suffix++
	used_ids[candidate] = TRUE
	return candidate

/proc/rd_classic_ruin_theme_id(raw_theme)
	switch(raw_theme)
		if(ZTRAIT_LAVA_RUINS)
			return "lava"
		if(ZTRAIT_ICE_RUINS)
			return "ice"
		if(ZTRAIT_BEACH_RUINS)
			return "beach"
		if(ZTRAIT_JUNGLE_RUINS)
			return "jungle"
		if(ZTRAIT_WASTELAND_RUINS)
			return "wasteland"
	var/clean = lowertext(replacetext(replacetext("[raw_theme || "classic"]", " ", "_"), "-", "_"))
	return length(clean) ? clean : "classic"

/proc/rd_classic_weight_pairs(list/source, list/palette, allows_boss = FALSE)
	var/list/pairs = list()
	for(var/entry in source)
		var/key
		if(allows_boss && entry == "megafauna")
			key = "megafauna"
		else
			key = "[entry]"
			palette[key] = entry
		pairs += list(list(key, source[entry]))
	return pairs

/proc/rd_classic_biome_matrix(list/matrix, list/biome_ids)
	var/list/out = list()
	for(var/list/row as anything in matrix)
		var/list/mapped = list()
		for(var/biome_type in row)
			mapped += biome_ids[biome_type]
		out += list(mapped)
	return out

/// Build the four positional arguments for rd_recipe_check / rd_recipe_define from a classic planet datum.
/datum/planet/proc/rd_classic_recipe_spec(offline = FALSE, use_images = FALSE)
	var/list/spec = rd_spec(2, offline)
	if(isnull(spec))
		return null
	if(!ispath(environment, /datum/planet_environment))
		return null

	var/datum/planet_environment/env = new environment
	var/area/surface_area = env.area_type
	var/env_air = env.atmosphere
	var/turf/env_baseturf = env.baseturf || /turf/open/space/basic
	qdel(env)

	var/list/palette = list()
	var/list/level_ids = list("surface")
	if(planet_levels == 2)
		level_ids = list("surface", "caverns")
	else if(planet_levels >= 3)
		level_ids = list("surface", "caverns", "deep")

	var/list/kinds = list()
	for(var/lv in level_ids)
		kinds[lv] = "turfs"

	var/list/bands = spec["bands"]
	var/list/params = list(
		"mountain_height" = spec["mountain_height"],
		"mob_chance_mult" = list(bands[1]["mob_chance_mult"], bands[2]["mob_chance_mult"], bands[3]["mob_chance_mult"]),
		"mob_upgrade" = list(bands[1]["mob_upgrade_prob"], bands[2]["mob_upgrade_prob"], bands[3]["mob_upgrade_prob"]),
	)
	if(spec["ruins"])
		params["ruin_budget"] = spec["ruins"]["budget"]

	var/list/areas = list(
		"surface" = "[surface_area]",
		"cave" = "[/area/overmap_encounter/planetoid/cave]",
	)
	palette["[surface_area]"] = surface_area
	palette["[/area/overmap_encounter/planetoid/cave]"] = /area/overmap_encounter/planetoid/cave

	var/list/biome_ids = list()
	var/list/used_ids = list()
	var/list/biomes_doc = list()
	for(var/list/entry as anything in spec["biomes"])
		var/biome_path = entry["key"]
		var/bid = rd_classic_biome_id(biome_path, used_ids)
		biome_ids[biome_path] = bid
		var/key_text = "[biome_path]"
		palette[key_text] = biome_path
		var/list/row = list(
			"key" = key_text,
			"open" = rd_classic_weight_pairs(entry["open"], palette),
		)
		if(length(entry["closed"]))
			row["closed"] = rd_classic_weight_pairs(entry["closed"], palette)
		if(length(entry["flora"]))
			row["flora"] = list("chance" = entry["flora_chance"], "list" = rd_classic_weight_pairs(entry["flora"], palette))
		if(length(entry["features"]))
			row["features"] = list("chance" = entry["feature_chance"], "list" = rd_classic_weight_pairs(entry["features"], palette))
		if(length(entry["mobs"]))
			row["mobs"] = list("chance" = entry["mob_chance"], "list" = rd_classic_weight_pairs(entry["mobs"], palette, TRUE))
		if(length(entry["dangerous"]))
			row["dangerous"] = rd_classic_weight_pairs(entry["dangerous"], palette)
		if(length(entry["megafauna"]))
			row["megafauna"] = rd_classic_weight_pairs(entry["megafauna"], palette)
		biomes_doc[bid] = row

	var/list/overworld_table = length(spec["overworld"]) ? rd_classic_biome_matrix(spec["overworld"], biome_ids) : null
	var/list/cave_table = length(spec["caves"]) ? rd_classic_biome_matrix(spec["caves"], biome_ids) : null

	var/list/ca = spec["ca"]
	var/list/custom_level_specs = spec["level_specs"]
	var/list/resolved_depths = list()
	for(var/d in 1 to length(level_ids))
		var/list/depth_cfg = list(
			"level" = level_ids[d],
			"cave_only" = (d > 1),
			"initial_closed_chance" = min(100, ca[1] + 5 * (d - 1)),
			"rivers" = (d == 1),
			"dock_strip_rows" = (d == 1) ? spec["dock_strip_rows"] : 0,
			"landing_turf" = null,
			"links_down" = 2,
			"link_spacing" = 12,
			"link_type" = null,
		)
		if(islist(custom_level_specs) && d <= length(custom_level_specs))
			var/list/override = custom_level_specs[d]
			for(var/k in override)
				if(k == "dock_strip_rows" && isnull(override[k]))
					depth_cfg[k] = spec["dock_strip_rows"]
				else
					depth_cfg[k] = override[k]
		resolved_depths += list(depth_cfg)

	var/list/ore_stage_base
	var/list/ore_spec = spec["ore"]
	if(islist(ore_spec) && length(ore_spec["walls"]))
		var/list/walls_in = ore_spec["walls"]
		var/list/minerals_in = ore_spec["minerals"]
		var/list/chances = list(8, 12, 16)
		var/list/profile = list()
		var/list/spread = list()
		var/list/scan_state = list()
		var/list/walls_out = list()
		var/list/ordinary_g = ordinary_ore_weights(ZONE_GREEN)
		var/list/ordinary_y = ordinary_ore_weights(ZONE_YELLOW)
		var/list/ordinary_r = ordinary_ore_weights(ZONE_RED)
		for(var/ore_path in minerals_in)
			var/ore_key = "[ore_path]"
			palette[ore_key] = ore_path
			var/list/mdata = minerals_in[ore_path]
			if(mdata["spread_chance"])
				spread[ore_key] = mdata["spread_chance"]
			if(istext(mdata["scan_state"]))
				scan_state[ore_key] = mdata["scan_state"]
			if(ore_path in ordinary_g)
				profile[ore_key] = list(ordinary_g[ore_path], ordinary_y[ore_path], ordinary_r[ore_path])
		var/first_wall = TRUE
		for(var/wall_path in walls_in)
			var/wall_key = "[wall_path]"
			palette[wall_key] = wall_path
			var/list/profiles = walls_in[wall_path]
			if(first_wall)
				chances = list(profiles[1]["chance"], profiles[2]["chance"], profiles[3]["chance"])
				first_wall = FALSE
			var/list/specials = list()
			var/list/order = list()
			var/matches_profile = TRUE
			var/list/p1 = profiles[1]["choices"]
			var/list/p2 = profiles[2]["choices"]
			var/list/p3 = profiles[3]["choices"]
			if(length(p1) != length(p2) || length(p1) != length(p3))
				matches_profile = FALSE
			else
				for(var/idx in 1 to length(p1))
					var/item = p1[idx]
					if(p2[idx] != item || p3[idx] != item)
						matches_profile = FALSE
						break
					var/ikey = "[item]"
					palette[ikey] = item
					order += ikey
					if(ispath(item, /turf))
						var/w1 = p1[item]
						if(p2[item] != w1 || p3[item] != w1)
							matches_profile = FALSE
							break
						specials += list(list(ikey, w1))
					else
						if(!(ikey in profile))
							profile[ikey] = list(p1[item], p2[item], p3[item])
						var/list/pw = profile[ikey]
						if(pw[1] != p1[item] || pw[2] != p2[item] || pw[3] != p3[item])
							matches_profile = FALSE
							break
			if(matches_profile)
				walls_out[wall_key] = list("specials" = specials, "order" = order)
			else
				var/list/band_choices = list()
				for(var/b in 1 to 3)
					var/list/pairs = list()
					var/list/bchoices = profiles[b]["choices"]
					for(var/item in bchoices)
						var/ikey = "[item]"
						palette[ikey] = item
						pairs += list(list(ikey, bchoices[item]))
					band_choices += list(pairs)
				walls_out[wall_key] = list("specials" = specials, "choices" = band_choices)
		ore_stage_base = list(
			"stage" = "ore",
			"chance" = chances,
			"profile" = profile,
			"spread" = spread,
			"scan_state" = scan_state,
			"amount" = list(1, 3),
			"walls" = walls_out,
		)

	var/list/ruin_templates_doc
	var/ruin_theme_id = "classic"
	var/ruin_mineral_budget = 15
	if(spec["ruins"])
		var/list/rpool = spec["ruins"]
		ruin_mineral_budget = rpool["mineral_budget"]
		if(ispath(ruin_settings, /datum/planet_ruins))
			var/datum/planet_ruins/rs = new ruin_settings
			ruin_theme_id = rd_classic_ruin_theme_id(rs.theme)
			qdel(rs)
		ruin_templates_doc = list()
		for(var/list/tpl as anything in rpool["templates"])
			var/tkey = "[tpl["type"]]"
			palette[tkey] = tpl["type"]
			var/list/excl = list()
			for(var/ep in tpl["exclude"])
				var/ek = "[ep]"
				palette[ek] = ep
				excl += ek
			var/list/lnkd = list()
			for(var/lp in tpl["linked"])
				var/lk = "[lp]"
				palette[lk] = lp
				lnkd += lk
			ruin_templates_doc += list(list(
				"type" = tkey,
				"id" = tpl["id"],
				"width" = tpl["width"],
				"height" = tpl["height"],
				"cost" = tpl["cost"],
				"mineral_cost" = tpl["mineral_cost"],
				"weight" = tpl["weight"],
				"duplicates" = tpl["duplicates"],
				"forced" = tpl["forced"],
				"unpickable" = tpl["unpickable"],
				"exclude" = excl,
				"linked" = lnkd,
			))

	var/list/rivers_stage_base
	if(spec["rivers"])
		var/list/riv = spec["rivers"]
		var/rtkey = "[riv["turf_type"]]"
		palette[rtkey] = riv["turf_type"]
		rivers_stage_base = list(
			"stage" = "rivers",
			"turf" = rtkey,
			"nodes" = riv["node_count"],
			"spread" = riv["spread_chance"],
			"loss" = riv["spread_loss"],
			"detour" = riv["detour_chance"],
		)
		if(islist(riv["biomes"]))
			var/list/rbiomes = list()
			for(var/bp in riv["biomes"])
				if(bp in biome_ids)
					rbiomes += biome_ids[bp]
				else
					var/bpk = "[bp]"
					palette[bpk] = bp
					rbiomes += bpk
			rivers_stage_base["biomes"] = rbiomes

	var/list/stages = list()
	for(var/d in 1 to length(level_ids))
		var/list/dcfg = resolved_depths[d]
		var/lv = level_ids[d]
		var/cave_only = !!dcfg["cave_only"]

		stages += list(list(
			"stage" = "classic_climate",
			"level" = lv,
			"zoom" = spec["perlin_zoom"],
			"out" = list("heat" = "heat", "humidity" = "humidity", "height" = "height"),
		))
		if(cave_table)
			stages += list(list(
				"stage" = "automaton",
				"level" = lv,
				"out" = "closed",
				"fill" = dcfg["initial_closed_chance"],
				"iterations" = ca[2],
				"birth" = ca[3],
				"death" = ca[4],
			))
		var/cave_expr = cave_only ? 1 : (cave_table ? "height > mountain_height" : 0)
		stages += list(list(
			"stage" = "fields",
			"level" = lv,
			"set" = list(list("cave", cave_expr)),
		))
		stages += list(list("stage" = "bands", "level" = lv, "out" = "heat_band", "field" = "heat", "shares" = spec["heat_shares"].Copy()))
		stages += list(list("stage" = "bands", "level" = lv, "out" = "cave_band", "field" = "heat", "shares" = spec["cave_heat_shares"].Copy()))
		stages += list(list("stage" = "bands", "level" = lv, "out" = "humid_band", "field" = "humidity", "shares" = spec["humidity_shares"].Copy()))

		var/list/biome_rules = list()
		if(cave_table)
			if(cave_only || !overworld_table)
				biome_rules += list(list("rows" = "cave_band", "cols" = "humid_band", "table" = cave_table))
			else
				biome_rules += list(list("when" = "cave", "rows" = "cave_band", "cols" = "humid_band", "table" = cave_table))
		if(!cave_only && overworld_table)
			biome_rules += list(list("rows" = "heat_band", "cols" = "humid_band", "table" = overworld_table))
		stages += list(list("stage" = "biome", "level" = lv, "out" = "biome", "rules" = biome_rules))

		stages += list(list(
			"stage" = "terrain",
			"level" = lv,
			"biome" = "biome",
			"closed" = "closed",
			"cave" = "cave",
			"areas" = list("surface" = "surface", "cave" = "cave"),
		))
		if(ore_stage_base)
			var/list/ore_stage = ore_stage_base.Copy()
			ore_stage["level"] = lv
			stages += list(ore_stage)

		var/list/dock_stage = list("stage" = "dock_strip", "level" = lv, "rows" = dcfg["dock_strip_rows"])
		if(d == 1 && length(spec["wide_docks"]))
			dock_stage["berths"] = spec["wide_docks"]
		stages += list(dock_stage)

		if(d == 1 && ruin_templates_doc)
			var/list/ruins_stage = list(
				"stage" = "ruins",
				"level" = lv,
				"theme" = ruin_theme_id,
				"budget" = "ruin_budget",
				"mineral_budget" = ruin_mineral_budget,
				"tries" = 100,
				"margin" = 22,
				"templates" = ruin_templates_doc,
			)
			if(length(level_ids) > 1)
				ruins_stage["repair"] = TRUE
			stages += list(ruins_stage)

		if(dcfg["rivers"] && rivers_stage_base)
			var/list/riv_stage = rivers_stage_base.Copy()
			riv_stage["level"] = lv
			stages += list(riv_stage)

	if(length(level_ids) > 1)
		var/list/link_rows = list()
		for(var/d in 1 to length(level_ids))
			var/list/dcfg = resolved_depths[d]
			var/list/lrow = list(
				"level" = level_ids[d],
				"links_down" = dcfg["links_down"],
				"link_spacing" = dcfg["link_spacing"],
			)
			if(dcfg["link_type"])
				var/lk = "[dcfg["link_type"]]"
				palette[lk] = dcfg["link_type"]
				lrow["link_type"] = lk
			if(dcfg["landing_turf"])
				var/ltk = "[dcfg["landing_turf"]]"
				palette[ltk] = dcfg["landing_turf"]
				lrow["landing_turf"] = ltk
			link_rows += list(lrow)
		stages += list(list("stage" = "level_links", "levels" = link_rows))

	palette["[/obj/structure/ladder]"] = /obj/structure/ladder
	palette["[/obj/structure/spawner]"] = /obj/structure/spawner
	var/list/anomalies_pairs = rd_classic_weight_pairs(bands[1]["anomalies"], palette)
	var/list/mega_bands = list()
	for(var/b in 1 to 3)
		if(bands[b]["megafauna_allowed"])
			mega_bands += b - 1

	for(var/lv in level_ids)
		stages += list(list(
			"stage" = "scatter",
			"level" = lv,
			"order" = "scan",
			"where" = "not river and kind in biome.open",
			"rolls" = list(
				list("chance" = "biome.flora.chance", "pick" = "biome.flora.list", "as" = "object"),
				list(
					"chance" = "biome.features.chance",
					"pick" = "biome.features.list",
					"as" = "object",
					"unique_within" = 7,
					"never" = list("[/obj/structure/ladder]"),
					"hand_over" = list("parent" = "[/obj/structure/spawner]", "to" = "spawners"),
				),
			),
		))
		stages += list(list(
			"stage" = "fauna",
			"level" = lv,
			"mode" = "classic",
			"where" = "not river and kind in biome.open and not placed",
			"chance" = "biome.mobs.chance * mob_chance_mult",
			"pick" = "biome.mobs.list",
			"upgrade" = list("chance" = "mob_upgrade", "pick" = "biome.dangerous"),
			"megafauna" = list("marker" = "megafauna", "bands" = mega_bands.Copy(), "rerolls" = 10, "pick" = "biome.megafauna", "max" = 1),
			"spawners" = list(
				"parent" = "[/obj/structure/spawner]",
				"budget" = list(bands[1]["spawner_budget"], bands[2]["spawner_budget"], bands[3]["spawner_budget"]),
				"spacing" = 24,
			),
			"anomalies" = list(
				"budget" = list(bands[1]["anomaly_budget"], bands[2]["anomaly_budget"], bands[3]["anomaly_budget"]),
				"spacing" = 20,
				"tries" = 400,
				"list" = anomalies_pairs,
			),
			"avoid" = "no_ruin",
		))

	var/list/doc = list(
		"recipe" = 1,
		"name" = spec["name"],
		"sizes" = list("min" = min(MAP_SLOT_SIDE, planet_size), "max" = max(PLANET_FULL_SIZE, planet_size)),
		"levels" = level_ids,
		"params" = params,
		"kinds" = kinds,
		"layers" = list(
			"fields" = list("heat", "humidity", "height"),
			"masks" = list("cave", "closed"),
			"tags" = list(
				"heat_band" = list("levels" = level_ids.Copy(), "values" = list("coldest", "cold", "warm", "temperate", "hot", "hottest")),
				"cave_band" = list("levels" = level_ids.Copy(), "values" = list("coldest_cave", "cold_cave", "warm_cave", "hot_cave")),
				"humid_band" = list("levels" = level_ids.Copy(), "values" = list("lowest", "low", "medium", "high", "highest")),
				"biome" = list("levels" = level_ids.Copy(), "values" = "biomes"),
			),
		),
		"areas" = areas,
		"biomes" = biomes_doc,
		"stages" = stages,
	)

	var/list/classes = spec["tile_classes"]
	for(var/list/dcfg as anything in resolved_depths)
		var/turf/lt = dcfg["landing_turf"]
		if(lt && !classes[lt])
			classes[lt] = rd_tile_class_spec(lt, env_air)
	if(use_images)
		for(var/turf/open/path as anything in rd_reviewed_turfs())
			if(classes[path])
				rd_register_image_context(path, classes[path])

	var/list/level_tables = list()
	for(var/lv in level_ids)
		level_tables[lv] = list("air" = env_air, "baseturf" = env_baseturf, "classes" = classes)
	return list(doc, palette, level_tables, null)

/datum/planet/proc/rd_classic_recipe_handle()
	if(!rd_has("recipe"))
		return 0
	var/static/list/handles = list()
	var/static/list/image_handles = list()
	var/use_images = rd_can_commit_planet()
	var/list/cache = use_images ? image_handles : handles
	if(cache[type])
		return cache[type]
	var/list/spec_args = rd_classic_recipe_spec(FALSE, use_images)
	if(isnull(spec_args))
		rd_route_decline("planet [type] classic recipe cannot be exported: [GLOB.rd_export_reason || "recipe tables incomplete"]")
		return 0
	var/result = RD_CALL("rd_recipe_define")(spec_args[1], spec_args[2], spec_args[3], spec_args[4])
	if(isnum(result) && result > 0)
		cache[type] = result
		return result
	log_mapping("Classic recipe rejected for [type]: [result]")
	rd_route_decline("planet [type] classic recipe refused by the engine: [result]")
	return 0
