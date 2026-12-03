/datum/planet/multiz/mycelial_abyss
	recipe_type = /datum/planet_recipe/mycelial_abyss

/datum/planet_recipe/mycelial_abyss
	queues_terrain_air = TRUE
	file = "_maps/voidcrew/planets/recipes/mycelial_abyss.recipe.json"
	levels = list(
		"canopy" = /datum/planet_layer/mycelial_canopy,
		"terraces" = /datum/planet_layer/mycelial_terraces,
		"abyss" = /datum/planet_layer/mycelial_abyss,
	)
	palette = list(
		"canopy_loam" = /turf/open/misc/mycelial/canopy_loam,
		"canopy_moss" = /turf/open/misc/mycelial/canopy_moss,
		"canopy_stone" = /turf/open/misc/mycelial/canopy_stone,
		"amber_meadow" = /turf/open/misc/mycelial/amber_meadow,
		"water" = /turf/open/water/mycelial,
		"shaft" = /turf/open/openspace/mycelial,
		"humus_loam" = /turf/open/misc/mycelial/humus_loam,
		"gloom_lichen" = /turf/open/misc/mycelial/gloom_lichen,
		"crystal_terrace" = /turf/open/misc/mycelial/crystal_terrace,
		"terrace_wall" = /turf/closed/mineral/mycelial/terrace,
		"river_bridge" = /turf/open/misc/mycelial/root_bridge/water,
		"chasm_bridge" = /turf/open/misc/mycelial/root_bridge/chasm,
		"abyss_basalt" = /turf/open/misc/mycelial/abyss_basalt,
		"spore_carpet" = /turf/open/misc/mycelial/spore_carpet,
		"sanctum_floor" = /turf/open/misc/mycelial/sanctum_floor,
		"abyss_wall" = /turf/closed/mineral/mycelial/abyss,
		"amethyst_wall" = /turf/closed/mineral/mycelial/abyss/amethyst,
		"amber_wall" = /turf/closed/mineral/mycelial/abyss/amber,
		"fungi_wall" = /turf/closed/mineral/mycelial/abyss/fungi,
		"sanctum_area" = /area/overmap_encounter/planetoid/mycelial_sanctum,
	)

/datum/planet_recipe/mycelial_abyss/export_inputs(datum/worldgen_v2/mycelial_abyss/generator, list/document, datum/rd_planet_plan/plan)
	// Use the document's order for the transmitted indices. These are the IDs
	// in the three authored grids, including zero for an open shaft.
	var/static/list/source_codes = list(
		list("loam" = WG2_Z3_LOAM, "moss" = WG2_Z3_MOSS, "stone" = WG2_Z3_STONE, "amber" = WG2_Z3_AMBER, "water" = WG2_Z3_WATER, "shaft" = WG2_OPEN),
		list("humus" = WG2_Z2_HUMUS, "lichen" = WG2_Z2_LICHEN, "crystal" = WG2_Z2_CRYSTAL, "wall" = WG2_Z2_WALL, "water" = WG2_Z2_WATER,
			"shaft" = WG2_OPEN, "river_bridge" = WG2_Z2_BRIDGE_WATER, "chasm_bridge" = WG2_Z2_BRIDGE_OPEN),
		list("basalt" = WG2_Z1_BASALT, "carpet" = WG2_Z1_CARPET, "sanctum" = WG2_Z1_SANCTUM, "water" = WG2_Z1_WATER, "wall" = WG2_Z1_WALL),
	)
	var/list/source_grids = list(generator.z3_grid, generator.z2_grid, generator.z1_grid)
	var/list/sites_by_depth = list(
		null,
		list("ramps_32" = generator.ramps_32, "cushions_z2" = generator.cushions_z2, "updrafts_z2" = generator.updrafts_z2),
		list("ramps_21" = generator.ramps_21, "updrafts_z1" = generator.updrafts_z1, "tap_roots_z1" = generator.tap_roots_z1,
			"wf_z1_shores" = generator.wf_z1_shores, "sanctum_center" = list((generator.sanctum_cy - 1) * plan.size + generator.sanctum_cx)),
	)
	var/list/inputs = list()
	for(var/depth in 1 to length(levels))
		var/id = levels[depth]
		var/list/kinds = document["kinds"][id]
		var/list/codes = source_codes[depth]
		var/list/indices = list()
		for(var/kind in codes)
			var/code_slot = codes[kind] + 1
			if(length(indices) < code_slot)
				indices.len = code_slot
			var/i = kinds.Find(kind)
			if(!i)
				throw EXCEPTION("Missing [id] recipe kind [kind]")
			indices[code_slot] = i - 1
		var/list/ore_indices
		if(depth == 3)
			ore_indices = list()
			for(var/ore in list("amethyst", "amber", "fungi"))
				var/i = kinds.Find(ore)
				if(!i)
					throw EXCEPTION("Missing abyss wall kind [ore]")
				ore_indices += i - 1
		var/list/source_grid = source_grids[depth]
		var/list/grid = new /list(plan.size * plan.size)
		var/index = 0
		for(var/y in 1 to plan.size)
			for(var/x in 1 to plan.size)
				index++
				var/code = source_grid[index]
				var/class_index = isnum(code) && code >= 0 && code < length(indices) ? indices[code + 1] : null
				if(isnull(class_index))
					throw EXCEPTION("Unknown [id] plan cell [code]")
				if(code == WG2_Z1_WALL)
					var/variant = (x * 17 + y * 31 + generator.plan_seed) % 29
					if(variant >= 0 && variant < 3)
						class_index = ore_indices[variant + 1]
				grid[index] = class_index
			plan.check_budget()
		var/list/row = list("kind" = grid)
		if(length(sites_by_depth[depth]))
			row["sites"] = sites_by_depth[depth]
		inputs[id] = row
	return inputs
