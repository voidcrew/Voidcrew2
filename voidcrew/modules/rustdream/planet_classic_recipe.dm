/// Proved classic planets generate through the recipe pipeline. Turn off to fall back to rd_planet_define.
/datum/config_entry/flag/rustdream_classic_recipes
	default = TRUE

/// Families opt in on their own planet definitions. All declarations still pass rd_spec().
/proc/rd_planet_classic_recipe_supported(datum/planet/planet_type)
	return ispath(planet_type, /datum/planet) && initial(planet_type.classic_recipe)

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
	var/list/level_rows = spec["level_specs"]
	var/list/surface_pair = classic_level_areas(1, LAZYACCESS(level_rows, 1), env.area_type)
	var/area/surface_area = surface_pair[1]
	var/area/surface_cave = surface_pair[2]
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
		"cave" = "[surface_cave]",
	)
	palette["[surface_area]"] = surface_area
	palette["[surface_cave]"] = surface_cave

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
		if(islist(level_rows) && d <= length(level_rows))
			var/list/override = level_rows[d]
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
				walls_out[wall_key] = list("choices" = band_choices)
		ore_stage_base = list(
			"stage" = "ore",
			"chance" = chances,
			"profile" = profile,
			"spread" = spread,
			"scan_state" = scan_state,
			"walls" = walls_out,
		)

	var/list/ruin_templates_doc
	var/ruin_mineral_budget = 15
	if(spec["ruins"])
		var/list/rpool = spec["ruins"]
		ruin_mineral_budget = rpool["mineral_budget"]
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

		var/list/level_overworld = ("overworld_biomes" in dcfg) ? rd_classic_biome_matrix(dcfg["overworld_biomes"], biome_ids) : overworld_table
		var/list/level_caves = ("cave_biomes" in dcfg) ? rd_classic_biome_matrix(dcfg["cave_biomes"], biome_ids) : cave_table
		var/list/terrain_stage = list(
			"stage" = "terrain",
			"level" = lv,
			"zoom" = dcfg["perlin_zoom"] || spec["perlin_zoom"],
			"mountain_height" = isnull(dcfg["mountain_height"]) ? "mountain_height" : dcfg["mountain_height"],
			"heat_shares" = dcfg["heat_shares"] || spec["heat_shares"].Copy(),
			"cave_heat_shares" = dcfg["cave_heat_shares"] || spec["cave_heat_shares"].Copy(),
			"humidity_shares" = dcfg["humidity_shares"] || spec["humidity_shares"].Copy(),
			"ca" = list(
				"fill" = dcfg["initial_closed_chance"],
				"iterations" = isnull(dcfg["smoothing_iterations"]) ? ca[2] : dcfg["smoothing_iterations"],
				"birth" = isnull(dcfg["birth_limit"]) ? ca[3] : dcfg["birth_limit"],
				"death" = isnull(dcfg["death_limit"]) ? ca[4] : dcfg["death_limit"],
			),
		)
		if(length(level_overworld) && !(cave_only && length(level_caves)))
			terrain_stage["overworld"] = level_overworld
		if(length(level_caves))
			terrain_stage["caves"] = level_caves
		if(cave_only)
			terrain_stage["cave_only"] = TRUE
		stages += list(terrain_stage)
		if(ore_stage_base)
			var/list/ore_stage = ore_stage_base.Copy()
			ore_stage["level"] = lv
			stages += list(ore_stage)

		var/list/dock_stage = list("stage" = "dock_strip", "level" = lv, "rows" = dcfg["dock_strip_rows"])
		if(d == 1 && length(spec["wide_docks"]))
			var/list/berths_out = list()
			for(var/list/berth as anything in spec["wide_docks"])
				berths_out += list(list(
					"x" = berth["x"],
					"y" = berth["y"],
					"width" = berth["width"],
					"height" = berth["height"],
				))
			dock_stage["berths"] = berths_out
		stages += list(dock_stage)

		if(d == 1 && ruin_templates_doc)
			var/list/ruins_stage = list(
				"stage" = "ruins",
				"level" = lv,
				"budget" = "ruin_budget",
				"mineral_budget" = ruin_mineral_budget,
				"templates" = ruin_templates_doc,
			)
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

	var/list/anomalies_pairs = rd_classic_weight_pairs(bands[1]["anomalies"], palette)
	var/list/mega_bands = list()
	for(var/b in 1 to 3)
		if(bands[b]["megafauna_allowed"])
			mega_bands += b - 1

	for(var/lv in level_ids)
		stages += list(list(
			"stage" = "fauna",
			"level" = lv,
			"mode" = "classic",
			"chance" = "mob_chance_mult",
			"upgrade" = list("chance" = "mob_upgrade"),
			"megafauna" = list("bands" = mega_bands.Copy()),
			"spawners" = list(
				"budget" = list(bands[1]["spawner_budget"], bands[2]["spawner_budget"], bands[3]["spawner_budget"]),
			),
			"anomalies" = list(
				"budget" = list(bands[1]["anomaly_budget"], bands[2]["anomaly_budget"], bands[3]["anomaly_budget"]),
				"list" = anomalies_pairs,
			),
		))

	var/list/doc = list(
		"recipe" = 1,
		"name" = spec["name"],
		"sizes" = list("min" = min(MAP_SLOT_SIDE, planet_size), "max" = max(PLANET_LARGE_SIZE, planet_size)),
		"levels" = level_ids,
		"params" = params,
		"kinds" = kinds,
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
	rd_export_fail("classic recipe rejected by the engine: [result]")
	log_mapping("Classic recipe rejected for [type]: [result]")
	rd_route_decline("planet [type] classic recipe refused by the engine: [result]")
	return 0

/proc/rd_path_tag_name(path)
	if(ispath(path, /mob))
		return "mob"
	if(ispath(path, /obj))
		return "obj"
	if(ispath(path, /turf))
		return "turf"
	if(ispath(path, /area))
		return "area"
	return "datum"

/proc/rd_type_ancestors(datum/path)
	var/list/chain = list()
	var/datum/cur = path
	while(cur && !("[cur]" in chain))
		chain += "[cur]"
		cur = initial(cur.parent_type)
	return chain

/proc/rd_spawn_kind(path)
	if(ispath(path, /obj/structure/ladder))
		return "ladder"
	if(ispath(path, /obj/structure/spawner))
		return "spawner"
	if(ispath(path, /obj/structure))
		return "structure"
	return "type"

/// Build the offline sidecar accompanying a classic recipe document: per-level
/// class tables (`levels`), palette type tags, area smoothing filters/results,
/// mineral scan_state defaults, spawn classifications, and compiled type ancestry.
/datum/planet/proc/rd_classic_recipe_sidecar(list/spec_args = null)
	var/list/resolved = islist(spec_args) ? spec_args : rd_classic_recipe_spec(TRUE, FALSE)
	if(isnull(resolved))
		return null
	var/list/doc = resolved[1]
	var/list/palette = resolved[2]
	var/list/level_tables = resolved[3]
	if(!islist(doc) || !islist(palette) || !islist(level_tables))
		return null

	var/list/palette_tags = list()
	var/list/mineral_scans = list()
	var/list/spawn_classes = list()
	var/list/ancestors = list()
	for(var/key in palette)
		var/path = palette[key]
		if(!ispath(path))
			continue
		palette_tags[key] = rd_path_tag_name(path)
		var/list/chain = rd_type_ancestors(path)
		ancestors["[path]"] = chain
		if(ispath(path, /obj) || ispath(path, /mob))
			spawn_classes["[path]"] = list(
				"kind" = rd_spawn_kind(path),
				"ancestors" = chain.Copy(),
			)
		if(ispath(path, /obj/item/stack/ore))
			var/obj/item/stack/ore/mineral = path
			var/scan = initial(mineral.scan_state)
			if(istext(scan))
				mineral_scans["[path]"] = scan

	for(var/lv_name in level_tables)
		var/list/lv = level_tables[lv_name]
		var/turf/base = lv["baseturf"]
		if(ispath(base))
			ancestors["[base]"] = rd_type_ancestors(base)
		var/list/classes = lv["classes"]
		if(islist(classes))
			for(var/turf_path in classes)
				if(ispath(turf_path))
					ancestors["[turf_path]"] = rd_type_ancestors(turf_path)
					var/list/cls = classes[turf_path]
					var/floor_path = cls["mineral_floor"]
					if(ispath(floor_path))
						ancestors["[floor_path]"] = rd_type_ancestors(floor_path)

	var/list/doc_areas = doc["areas"]
	var/area/surface_area = palette[doc_areas["surface"]]
	var/area/cave_area = palette[doc_areas["cave"]]
	var/list/area_list = list(surface_area, cave_area)
	var/list/smooth_areas = list(null, null)
	var/list/area_smooth_filters = list(null, null)
	for(var/index in 1 to length(area_list))
		var/area/home = area_list[index]
		if(!ispath(home, /area))
			continue
		ancestors["[home]"] = rd_type_ancestors(home)
		var/area/filter = initial(home.area_limited_icon_smoothing)
		if(ispath(filter, /area))
			area_smooth_filters[index] = "[filter]"
			ancestors["[filter]"] = rd_type_ancestors(filter)
			var/list/matches = list()
			for(var/neighbor in 1 to length(area_list))
				if(ispath(area_list[neighbor], filter))
					matches += neighbor - 1
			smooth_areas[index] = matches

	return list(
		"sidecar" = 1,
		"name" = doc["name"],
		"palette" = palette_tags,
		"levels" = level_tables,
		"smooth_areas" = smooth_areas,
		"area_smooth_filters" = area_smooth_filters,
		"mineral_scans" = mineral_scans,
		"spawn_classes" = spawn_classes,
		"ancestors" = ancestors,
	)
