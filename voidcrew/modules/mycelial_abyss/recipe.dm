/datum/planet/multiz/mycelial_abyss
	recipe_type = /datum/planet_recipe/mycelial_abyss

/datum/planet_recipe/mycelial_abyss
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
		var/list/indices = list()
		for(var/i in 1 to length(kinds))
			var/path = palette[document["palette"][id][kinds[i]]["turf"]]
			if(!ispath(path, /turf) || (path in indices))
				throw EXCEPTION("Ambiguous or missing input class at [id].[kinds[i]]")
			indices[path] = i - 1
		var/list/grid = new /list(plan.size * plan.size)
		var/index = 0
		for(var/y in 1 to plan.size)
			for(var/x in 1 to plan.size)
				index++
				var/path = generator.planned_turf_type(depth, index, x, y)
				var/class_index = indices[path]
				if(isnull(class_index))
					throw EXCEPTION("Missing [id] recipe class for [path]")
				grid[index] = class_index
			plan.check_budget()
		var/list/row = list("kind" = grid)
		if(length(sites_by_depth[depth]))
			row["sites"] = sites_by_depth[depth]
		inputs[id] = row
	return inputs
