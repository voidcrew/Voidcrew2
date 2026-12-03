/// Diagnostics include the source file and the document key. No engine is required.
/datum/planet_recipe/proc/problems(source_text)
	var/list/issues = list()
	prepare(issues, source_text)
	return issues

/// Read a container before indexing it so bad JSON shapes produce a diagnostic instead of a runtime.
/datum/planet_recipe/proc/entries(value, key, list/issues)
	if(islist(value))
		return value
	issues += "[file]: [key] must be a list or object"
	return list()

/datum/planet_recipe/proc/resolve_name(name, expected_type, key, list/used, list/issues)
	if(!istext(name) || !length(name) || !(name in palette))
		issues += "[file]: [key] has unknown palette name '[name]'"
		return null
	used[name] = TRUE
	var/path = palette[name]
	if(!ispath(path, expected_type))
		issues += "[file]: [key] expects [expected_type] for '[name]', got [path]"
		return null
	return path

/datum/planet_recipe/proc/validate_document(list/doc, list/issues, list/level_specs)
	if(doc["recipe"] != 1)
		issues += "[file]: recipe must be 1"
	var/list/ids = doc["levels"]
	if(!islist(ids) || !length(ids) || length(ids) != length(levels))
		issues += "[file]: levels must match the datum's levels in surface-first order"
	else
		for(var/i in 1 to length(ids))
			if(ids[i] != levels[i])
				issues += "[file]: levels position [i] expects '[levels[i]]', got '[ids[i]]'"
	var/list/used = list()
	var/list/kinds = entries(doc["kinds"], "kinds", issues)
	var/list/tile_palette = doc["palette"]
	if(!isnull(tile_palette))
		tile_palette = entries(tile_palette, "palette", issues)
	var/list/areas = doc["areas"]
	if(!isnull(areas))
		areas = entries(areas, "areas", issues)
	for(var/id in levels)
		var/datum/planet_layer/layer = levels[id]
		if(!ispath(layer, /datum/planet_layer))
			issues += "[file]: levels.[id] needs a /datum/planet_layer"
			continue
		var/list/classes = list()
		var/gas = initial(layer.atmosphere)
		level_specs[id] = list("air" = gas, "baseturf" = initial(layer.baseturf), "classes" = classes)
		var/list/rows = tile_palette?[id]
		if(kinds[id] == "turfs" && isnull(rows))
			continue // Classic adapter documents derive kinds from the biomes.
		rows = entries(rows, "palette.[id]", issues)
		var/list/level_kinds = entries(kinds[id], "kinds.[id]", issues)
		for(var/kind in level_kinds)
			if(!istext(kind) || !(kind in rows))
				issues += "[file]: kinds.[id].[kind] is missing a palette row"
		for(var/kind in rows)
			if(kind == "note")
				continue
			var/key = "palette.[id].[kind]"
			var/list/row = entries(rows[kind], key, issues)
			if(("area" in row) && (!(row["area"] in areas) || row["area"] == "note"))
				issues += "[file]: [key].area has unknown area key '[row["area"]]'"
			var/choice = row["turf"]
			if(!islist(choice))
				add_class(choice, "[key].turf", used, issues, classes, gas)
				continue
			if(!length(choice))
				issues += "[file]: [key].turf needs at least one turf"
			var/index = 0
			for(var/pair in choice)
				index++
				if(!islist(pair) || length(pair) != 2 || !isnum(pair[2]) || pair[2] <= 0)
					issues += "[file]: [key].turf entry [index] must be a name and positive weight pair"
					continue
				add_class(pair[1], "[key].turf entry [index]", used, issues, classes, gas)
	for(var/id in tile_palette)
		if(id != "note" && !(id in levels))
			issues += "[file]: palette.[id] is not a declared level"
	for(var/id in kinds)
		if(id != "note" && !(id in levels))
			issues += "[file]: kinds.[id] is not a declared level"
	for(var/id in areas)
		if(id != "note")
			resolve_name(areas[id], /area, "areas.[id]", used, issues)
	var/list/connectors = doc["connectors"]
	if(!isnull(connectors))
		connectors = entries(connectors, "connectors", issues)
	for(var/id in connectors)
		if(id == "note")
			continue
		var/list/connector = entries(connectors[id], "connectors.[id]", issues)
		resolve_name(connector["object"], /obj, "connectors.[id].object", used, issues)
	var/index = 0
	for(var/stage in entries(doc["stages"], "stages", issues))
		index++
		validate_stage(entries(stage, "stages.[index]", issues), "stages.[index]", used, issues, connectors)
	for(var/name in palette)
		if(!(name in used))
			issues += "[file]: datum palette.[name] is unused"

/datum/planet_recipe/proc/add_class(name, key, list/used, list/issues, list/classes, gas)
	var/path = resolve_name(name, /turf, key, used, issues)
	if(path && !(path in classes))
		classes[path] = rd_tile_class_spec(path, gas)

/datum/planet_recipe/proc/validate_stage(list/stage, key, list/used, list/issues, list/connectors)
	var/connector = stage["connector"]
	if(!isnull(connector) && !(connector in connectors))
		issues += "[file]: [key].connector has unknown connector '[connector]'"
	switch(stage["stage"])
		if("rivers")
			resolve_name(stage["turf"], /turf, "[key].turf", used, issues)
		if("ore")
			for(var/field in list("profile", "spread"))
				for(var/ore_name in entries(stage[field], "[key].[field]", issues))
					if(ore_name != "note")
						resolve_name(ore_name, /obj/item/stack/ore, "[key].[field].[ore_name]", used, issues)
			var/list/walls = entries(stage["walls"], "[key].walls", issues)
			for(var/wall_name in walls)
				if(wall_name == "note")
					continue
				var/wall_key = "[key].walls.[wall_name]"
				resolve_name(wall_name, /turf, wall_key, used, issues)
				var/list/wall = entries(walls[wall_name], wall_key, issues)
				for(var/choice in entries(wall["specials"], "[wall_key].specials", issues))
					var/turf_name = islist(choice) && length(choice) ? choice[1] : null
					resolve_name(turf_name, /turf, "[wall_key].specials", used, issues)
		if("place")
			if(isnull(connector) || ("object" in stage))
				resolve_name(stage["object"], /obj, "[key].object", used, issues)
		if("decorate")
			if("object" in stage)
				resolve_name(stage["object"], /obj, "[key].object", used, issues)
			if("objects" in stage)
				var/list/objects = entries(stage["objects"], "[key].objects", issues)
				for(var/tag in objects)
					if(tag != "note")
						resolve_name(objects[tag], /obj, "[key].objects.[tag]", used, issues)
		if("landmarks")
			var/index = 0
			for(var/entry in entries(stage["pads"], "[key].pads", issues))
				index++
				var/list/pad = entries(entry, "[key].pads.[index]", issues)
				resolve_name(pad["prefab"], /datum/planet_prefab, "[key].pads.[index].prefab", used, issues)
		if("scatter", "fauna")
			validate_population(stage, key, used, issues)

/datum/planet_recipe/proc/validate_population(list/stage, key, list/used, list/issues)
	if("rolls" in stage)
		var/index = 0
		for(var/entry in entries(stage["rolls"], "[key].rolls", issues))
			index++
			var/roll_key = "[key].rolls.[index]"
			var/list/roll = entries(entry, roll_key, issues)
			if("never" in roll)
				for(var/object_name in entries(roll["never"], "[roll_key].never", issues))
					resolve_name(object_name, /obj, "[roll_key].never", used, issues)
			if("hand_over" in roll)
				var/list/hand_over = entries(roll["hand_over"], "[roll_key].hand_over", issues)
				resolve_name(hand_over["parent"], /obj, "[roll_key].hand_over.parent", used, issues)
	if(stage["mode"] == "classic")
		var/list/spawners = entries(stage["spawners"], "[key].spawners", issues)
		resolve_name(spawners["parent"], /obj, "[key].spawners.parent", used, issues)
		var/list/anomalies = entries(stage["anomalies"], "[key].anomalies", issues)
		for(var/choice in entries(anomalies["list"], "[key].anomalies.list", issues))
			var/object_name = islist(choice) && length(choice) ? choice[1] : null
			resolve_name(object_name, /obj, "[key].anomalies.list", used, issues)
	if(!("tables" in stage))
		return
	var/is_fauna = stage["stage"] == "fauna"
	var/field = is_fauna ? "mob" : "place"
	var/table_index = 0
	for(var/entry in entries(stage["tables"], "[key].tables", issues))
		table_index++
		var/table_key = "[key].tables.[table_index]"
		var/list/table = entries(entry, table_key, issues)
		if(is_fauna)
			resolve_name(table["default"], /mob, "[table_key].default", used, issues)
		var/row_index = 0
		for(var/row_entry in entries(table["rows"], "[table_key].rows", issues))
			row_index++
			var/row_key = "[table_key].rows.[row_index]"
			var/list/row = entries(row_entry, row_key, issues)
			resolve_name(row[field], is_fauna ? /mob : /obj, "[row_key].[field]", used, issues)
