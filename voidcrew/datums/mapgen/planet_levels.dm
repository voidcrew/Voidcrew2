/// Classic level rows are ordered from the surface down. Missing keys inherit the planet
/// or its terrain generator. Area roles match the two materials in the classic worker.
/datum/planet/proc/classic_level_areas(depth, list/row, surface_type)
	var/cave_only = isnull(row?["cave_only"]) ? depth > 1 : row["cave_only"]
	var/cave_type = /area/overmap_encounter/planetoid/cave
	if(depth > 1)
		cave_type = depth == planet_levels ? /area/overmap_encounter/planetoid/cave/stack_deep : /area/overmap_encounter/planetoid/cave/stack_mid
	if(cave_only)
		cave_type = row?["area_type"] || cave_type
	else
		surface_type = row?["area_type"] || surface_type
	return list(surface_type, row?["cave_area_type"] || cave_type)

/datum/planet/proc/classic_levels_error(list/rows)
	if(!isnum(planet_levels) || round(planet_levels) != planet_levels || planet_levels < 1 || planet_levels > PLANET_STACK_DEPTH)
		return "Classic planets support 1 to [PLANET_STACK_DEPTH] levels."
	if((!islist(rows) && !isnull(rows)) || length(rows) > planet_levels)
		return "Classic level settings must be an ordered list with at most [planet_levels] rows."
	for(var/depth in 1 to planet_levels)
		if(depth > length(rows))
			if(depth > 1 && !length(cave_biomes))
				return "Level [depth] needs a cave biome table."
			continue
		var/list/row = rows[depth]
		if(!islist(row))
			return "Level [depth] settings must be a list."
		var/cave_only = isnull(row["cave_only"]) ? depth > 1 : row["cave_only"]
		var/area_path = row["area_type"]
		if(area_path && (!ispath(area_path, /area/overmap_encounter/planetoid) || !!ispath(area_path, /area/overmap_encounter/planetoid/cave) != !!cave_only))
			return "Level [depth] area_type must be a [cave_only ? "cave" : "surface"] planetoid area."
		if(row["cave_area_type"] && (!ispath(row["cave_area_type"], /area/overmap_encounter/planetoid/cave) || (cave_only && area_path && area_path != row["cave_area_type"])))
			return "Level [depth] has an incompatible cave_area_type."
		for(var/field in row)
			switch(field)
				if("overworld_biomes", "cave_biomes")
					var/is_cave = field == "cave_biomes"
					var/list/matrix = row[field]
					var/list/bands = is_cave ? GLOB.planet_cave_heat_bands : GLOB.planet_heat_bands
					if(!islist(matrix) || (length(matrix) && length(matrix) != length(bands)))
						return "Level [depth] [field] needs a climate matrix."
					if(!length(matrix))
						continue
					for(var/band in bands)
						var/list/cells = matrix[band]
						if(!islist(cells) || length(cells) != length(GLOB.planet_humidity_bands))
							return "Level [depth] [field] has an invalid [band] row."
						for(var/humidity in GLOB.planet_humidity_bands)
							if(!ispath(cells[humidity], is_cave ? /datum/biome/cave : /datum/biome))
								return "Level [depth] [field] has an invalid [band]/[humidity] biome."
				if("heat_shares", "cave_heat_shares", "humidity_shares")
					if(!rd_valid_shares(row[field], field == "heat_shares" ? 6 : field == "cave_heat_shares" ? 4 : 5))
						return "Level [depth] has invalid [field]."
				if("perlin_zoom", "mountain_height")
					if(!isnum(row[field]) || (field == "perlin_zoom" && row[field] <= 0))
						return "Level [depth] has invalid [field]."
				if("initial_closed_chance", "smoothing_iterations", "birth_limit", "death_limit", "link_spacing", "links_down")
					var/value = row[field]
					var/minimum = (field in list("links_down", "link_spacing")) ? 1 : 0
					var/maximum = 255
					switch(field)
						if("initial_closed_chance")
							maximum = 100
						if("links_down")
							maximum = 64
						if("link_spacing")
							maximum = 65535
					if(!isnum(value) || round(value) != value || value < minimum || value > maximum)
						return "Level [depth] [field] needs an integer from [minimum] to [maximum]."
				if("rivers", "cave_only")
					if(!(row[field] in list(FALSE, TRUE)))
						return "Level [depth] [field] must be TRUE or FALSE."
				if("link_type")
					if(!ispath(row[field], /obj/structure/stairs) && !ispath(row[field], /obj/structure/ladder))
						return "Level [depth] link_type must be stairs or a ladder."
				if("landing_turf")
					var/turf/landing = row[field]
					var/datum/planet_rivers/rivers = river_settings
					if(!ispath(landing, /turf/open) || initial(landing.density) || (rivers && initial(rivers.enabled) && landing == initial(rivers.turf_type)))
						return "Level [depth] landing_turf must be open, non-dense and distinct from the river turf."
				if("dock_strip_rows")
					if(!isnull(row[field]) && (!isnum(row[field]) || row[field] != round(row[field]) || row[field] < 0 || row[field] > 65535))
						return "Level [depth] dock_strip_rows must be an integer from 0 to 65535."
				if("area_type", "cave_area_type")
					continue
				else
					return "Level [depth] has unknown setting [field]."
		var/list/caves = row["cave_biomes"] || cave_biomes
		if(!length(caves) && (cave_only || !length(row["overworld_biomes"] || overworld_biomes)))
			return "Level [depth] has no usable biome table."

/// A separate generator and definition per depth keep the base planet and other levels intact.
/datum/planet/proc/configure_classic_generator(datum/map_generator/planet_generator/generator, depth, list/row, cave_type)
	if("overworld_biomes" in row)
		overworld_biomes = row["overworld_biomes"]
	if("cave_biomes" in row)
		cave_biomes = row["cave_biomes"]
	generator.cave_area_type = cave_type
	generator.initial_closed_chance = min(100, generator.initial_closed_chance + 5 * (depth - 1))
	for(var/key in list("mountain_height", "perlin_zoom", "heat_shares", "cave_heat_shares", "humidity_shares", "initial_closed_chance", "smoothing_iterations", "birth_limit", "death_limit"))
		if(key in row)
			generator.vars[key] = row[key]
