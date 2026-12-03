/// Initial appearances can be read from type paths without creating any live atom.
/proc/rd_preview_appearance(list/appearances, atom/path)
	if(!ispath(path, /atom) || appearances["[path]"])
		return
	var/list/ancestors = list()
	var/datum/parent = path
	while(parent && !("[parent]" in ancestors))
		ancestors += "[parent]"
		parent = initial(parent.parent_type)
	var/list/row = list("icon" = "[initial(path.icon)]", "state" = initial(path.icon_state) || "",
		"color" = initial(path.color), "ancestors" = ancestors)
	if(ispath(path, /area))
		var/area/region = path
		row["light_color"] = initial(region.base_lighting_color)
		row["light_alpha"] = initial(region.base_lighting_alpha)
	if(ispath(path, /turf/closed/mineral))
		var/turf/closed/mineral/rock = path
		row["mineral"] = initial(rock.mineralType)
	appearances["[path]"] = row

/// The ordinary JSON encoder prints floats with six significant digits, which
/// can change a generation threshold or a bitfield. Nine round-trip a DM float.
/// The spec contains records (text or path keys) and ordered numeric/weight lists.
/proc/rd_preview_json(value)
	if(isnum(value))
		return num2text(value, 9)
	if(!islist(value))
		return json_encode(value)
	var/list/items = value
	var/record = FALSE
	for(var/key in items)
		if((ispath(key) || istext(key)) && !isnull(items[key]))
			record = TRUE
			break
	var/list/parts = list()
	for(var/key in items)
		if(record)
			parts += "[json_encode("[key]")]:[rd_preview_json(items[key])]"
		else
			parts += rd_preview_json(key)
	var/body = jointext(parts, ",")
	return record ? "{[body]}" : "\[[body]]"

/proc/rd_preview_planet(datum/planet/definition, list/appearances)
	var/list/spec = definition.rd_spec(2, offline = TRUE)
	if(!spec)
		throw EXCEPTION("Cannot export generator [definition.type]")
	var/datum/planet_environment/env = definition.environment
	var/list/areas = list(initial(env.area_type), /area/overmap_encounter/planetoid/cave)
	var/list/stack_areas = list()
	for(var/depth in 1 to definition.planet_levels)
		var/cave_type = areas[2]
		if(depth > 1)
			cave_type = depth == definition.planet_levels ? /area/overmap_encounter/planetoid/cave/stack_deep : /area/overmap_encounter/planetoid/cave/stack_mid
		stack_areas += list(list(areas[1], cave_type))
		rd_preview_appearance(appearances, cave_type)
	rd_preview_appearance(appearances, areas[1])
	for(var/path in spec["tile_classes"])
		rd_preview_appearance(appearances, path)
	for(var/list/entry as anything in spec["biomes"])
		for(var/field in list("flora", "features", "mobs", "dangerous", "megafauna"))
			for(var/path in entry[field])
				rd_preview_appearance(appearances, path)
	for(var/list/band as anything in spec["bands"])
		for(var/path in band["anomalies"])
			rd_preview_appearance(appearances, path)
	var/list/ore = spec["ore"]
	for(var/path in ore["minerals"])
		rd_preview_appearance(appearances, path)
	if(definition.planet_levels > 1)
		for(var/path in list(/turf/open/openspace/planet_stack, /obj/structure/stairs/stone, /obj/structure/ladder))
			rd_preview_appearance(appearances, path)
		for(var/list/layer as anything in spec["level_specs"])
			rd_preview_appearance(appearances, layer["link_type"])
			rd_preview_appearance(appearances, layer["landing_turf"])
	var/padding = RESERVE_DOCK_DEFAULT_PADDING
	var/first = padding + 1
	var/list/docks = list(
		list("name" = "primary", "x" = first, "y" = first, "width" = RESERVE_DOCK_MAX_SIZE_LONG, "height" = RESERVE_DOCK_MAX_SIZE_SHORT),
		list("name" = "secondary", "x" = first + RESERVE_DOCK_MAX_SIZE_LONG + padding, "y" = first, "width" = RESERVE_DOCK_MAX_SIZE_LONG, "height" = RESERVE_DOCK_MAX_SIZE_SHORT))
	return list("spec" = spec, "levels" = definition.planet_levels, "size" = definition.planet_size,
		"areas" = areas, "stack_areas" = stack_areas, "docks" = docks)

/proc/rd_write_planet_preview(destination)
	var/list/planets = list()
	var/list/appearances = list()
	var/list/unsupported = list()
	for(var/datum/overmap/planet/contact as anything in subtypesof(/datum/overmap/planet))
		var/recipe = initial(contact.planet_template)
		if(!recipe)
			continue
		var/key = replacetext(copytext("[contact]", length("/datum/overmap/planet/") + 1), "/", "_")
		if(ispath(recipe, /datum/planet/multiz))
			unsupported[key] = "DM-authored generation"
			continue
		var/datum/planet/definition = new recipe
		planets[key] = rd_preview_planet(definition, appearances)
		qdel(definition)
	if(!length(planets))
		throw EXCEPTION("No planet definitions found")
	var/document = rd_preview_json(list("version" = 1, "planets" = planets, "appearances" = appearances, "unsupported" = unsupported))
	rustg_file_write(document, destination)
	if(rustg_file_read(destination) != document)
		throw EXCEPTION("Could not write [destination]")
	return length(planets)

ADMIN_VERB(export_planet_preview, R_DEBUG, "Export Planet Preview Settings", "Write the active planet settings and DMI paths to data/planet-settings.json.", ADMIN_CATEGORY_DEBUG)
	var/count = rd_write_planet_preview("data/planet-settings.json")
	to_chat(user, span_notice("Exported [count] planet definitions to data/planet-settings.json."), confidential = TRUE)
