/// Snapshot the odds pickweight() would use, without rewriting the biome singleton.
/proc/rd_turf_weights(list/source)
	if(!islist(source) || !length(source))
		return null
	var/list/weights = source.Copy()
	for(var/turf_type in source)
		if(!ispath(turf_type, /turf))
			return null
		var/weight = source[turf_type]
		if(isnull(weight) || weight == 0)
			weight = 1
		// WP-04 reads weights as unsigned 32-bit integers.
		if(!isnum(weight) || weight <= 0 || weight >= 2 ** 32 || round(weight) != weight)
			return null
		weights[turf_type] = weight
	return weights

/proc/rd_biome_spec(datum/biome/biome)
	if(!istype(biome))
		return null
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
		return null
	if(!length(source))
		return rows
	if(length(source) != length(heat_bands))
		return null
	for(var/heat in heat_bands)
		var/list/band = source[heat]
		if(!islist(band) || length(band) != length(GLOB.planet_humidity_bands))
			return null
		var/list/row = list()
		for(var/humidity in GLOB.planet_humidity_bands)
			var/biome_type = band[humidity]
			if(!ispath(biome_type, cave ? /datum/biome/cave : /datum/biome))
				return null
			if(!(biome_type in biomes_by_type))
				var/list/entry = rd_biome_spec(SSmapping.biomes[biome_type])
				if(isnull(entry) || entry["key"] != biome_type)
					return null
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

/datum/planet/proc/rd_spec()
	if(definition_version != 1 || !ispath(terrain_generator, /datum/map_generator/planet_generator) || !length(SSmapping?.biomes))
		return null
	var/list/biomes_by_type = list()
	var/list/overworld = rd_biome_rows(overworld_biomes, GLOB.planet_heat_bands, biomes_by_type, FALSE)
	var/list/caves = rd_biome_rows(cave_biomes, GLOB.planet_cave_heat_bands, biomes_by_type, TRUE)
	if(isnull(overworld) || isnull(caves) || !length(biomes_by_type))
		return null
	var/list/biomes = list()
	for(var/biome_type in biomes_by_type)
		biomes += list(biomes_by_type[biome_type])

	var/datum/map_generator/planet_generator/gen = new terrain_generator
	var/list/ca = list(gen.initial_closed_chance, gen.smoothing_iterations, gen.birth_limit, gen.death_limit)
	for(var/value in ca)
		if(!isnum(value) || round(value) != value || value < 0 || value > 255)
			qdel(gen)
			return null
	var/list/spec
	if(isnum(gen.mountain_height) && isnum(gen.perlin_zoom) && gen.perlin_zoom > 0 && \
		rd_valid_shares(gen.heat_shares, 6) && rd_valid_shares(gen.cave_heat_shares, 4) && rd_valid_shares(gen.humidity_shares, 5))
		spec = list(
			"v" = 1, "name" = "[type]",
			"mountain_height" = gen.mountain_height, "perlin_zoom" = gen.perlin_zoom,
			"heat_shares" = gen.heat_shares.Copy(), "cave_heat_shares" = gen.cave_heat_shares.Copy(),
			"humidity_shares" = gen.humidity_shares.Copy(), "ca" = ca,
			"biomes" = biomes, "overworld" = overworld, "caves" = caves,
		)
	qdel(gen)
	return spec

/datum/planet/proc/rd_type_handle()
	if(!rd_has("planet"))
		return 0
	var/static/list/handles = list()
	if(handles[type])
		return handles[type]
	var/list/spec = rd_spec()
	if(isnull(spec))
		return 0
	var/handle = RD_CALL("rd_planet_define")(spec)
	if(handle)
		handles[type] = handle
		return handle
	return 0
