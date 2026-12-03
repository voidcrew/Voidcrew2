// =============================================================================
// MYCELIAL ABYSS — MULTI-Z PLANET DEFINITION (definition_version = 2)
// =============================================================================

/datum/planet_layer/mycelial_abyss
	layer_name = "Mycelial Abyss"
	area_type = /area/overmap_encounter/planetoid/mycelial_abyss
	baseturf = /turf/open/misc/mycelial/abyss_basalt
	atmosphere = MYCELIAL_ABYSS_ATMOS
	light_color = "#3A2C54"
	light_alpha = 60
	static_lighting = TRUE
	ambient_lighting = FALSE

/datum/planet_layer/mycelial_terraces
	layer_name = "Root Terraces"
	area_type = /area/overmap_encounter/planetoid/mycelial_terraces
	baseturf = /turf/open/openspace/mycelial
	atmosphere = MYCELIAL_ABYSS_ATMOS
	light_color = "#426270"
	light_alpha = 96
	static_lighting = TRUE
	ambient_lighting = FALSE

/datum/planet_layer/mycelial_canopy
	layer_name = "Canopy Shelf"
	area_type = /area/overmap_encounter/planetoid/mycelial_canopy
	baseturf = /turf/open/openspace/mycelial
	atmosphere = MYCELIAL_ABYSS_ATMOS
	light_color = "#6E98A8"
	light_alpha = 185
	static_lighting = FALSE
	ambient_lighting = TRUE

/datum/planet_environment/mycelial_abyss
	area_type = /area/overmap_encounter/planetoid/mycelial_canopy
	baseturf = /turf/open/openspace/mycelial
	atmosphere = MYCELIAL_ABYSS_ATMOS
	weather_type = /datum/weather/spore_squall
	weather_trait = ZTRAIT_SPORE_SQUALL
	light_color = "#6E98A8"
	light_alpha = 185
	gravity = 1

/datum/planet/multiz/mycelial_abyss
	definition_version = 2
	planet_size = 123
	environment = /datum/planet_environment/mycelial_abyss
	ruin_settings = null
	river_settings = null
	worldgen_type = /datum/worldgen_v2/mycelial_abyss
	layer_types = list(
		/datum/planet_layer/mycelial_abyss,
		/datum/planet_layer/mycelial_terraces,
		/datum/planet_layer/mycelial_canopy,
	)

/datum/overmap/planet/mycelial_abyss
	name = "Mycelial Planet"
	desc = "A layered fungal world cut by deep bioluminescent chasms."
	color = "#54D8C4"
	planet_template = /datum/planet/multiz/mycelial_abyss
	parallax_theme = PARALLAX_THEME_PLANET
	chart_variant = "jungle"

/obj/structure/overmap/planet/mycelial_abyss
	planet = /datum/overmap/planet/mycelial_abyss
