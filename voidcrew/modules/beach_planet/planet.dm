// The beach planet: islands on the surface, sea caves under the islands, a reef under the sea.
// The three levels share one land/sea map, so the caves sit under the land and the reef under the water.

/datum/planet_environment/tidal
	area_type = /area/overmap_encounter/planetoid/tidal_isles
	baseturf = /turf/open/misc/asteroid/sand/beach
	weather_type = /datum/weather/rain_storm
	weather_trait = ZTRAIT_RAINSTORM
	light_color = "#FFF9EE"

/datum/planet_layer/tidal_reef
	layer_name = "Reef"
	area_type = /area/overmap_encounter/planetoid/tidal_reef
	baseturf = /turf/open/misc/tidal_reef
	light_color = "#2C5E7A"
	light_alpha = 70

/datum/planet_layer/tidal_grotto
	layer_name = "Sea Caves"
	area_type = /area/overmap_encounter/planetoid/tidal_grotto
	baseturf = /turf/open/misc/asteroid/sand/beach/dense
	light_color = "#7FA3B0"
	light_alpha = 70

/datum/planet_layer/tidal_isles
	layer_name = "Islands"
	area_type = /area/overmap_encounter/planetoid/tidal_isles
	baseturf = /turf/open/misc/asteroid/sand/beach
	light_color = "#FFF9EE"
	light_alpha = 255
	static_lighting = FALSE
	ambient_lighting = TRUE

/datum/planet/multiz/beach
#if defined(PLANET_TEST) && defined(PLANET_TEST_LARGE)
	whole_level = TRUE
	planet_size = PLANET_LARGE_SIZE
#else
	planet_size = PLANET_MIN_SIZE
#endif
	environment = /datum/planet_environment/tidal
	ruin_settings = null
	river_settings = null
	worldgen_type = /datum/worldgen_v2/tidal
	layer_types = list(
		/datum/planet_layer/tidal_reef,
		/datum/planet_layer/tidal_grotto,
		/datum/planet_layer/tidal_isles,
	)

// --- Areas ---

/area/overmap_encounter/planetoid/tidal_isles
	name = "\improper Beach Planetoid"
	sound_environment = SOUND_ENVIRONMENT_FOREST
	ambientsounds = PLANET_BEACH_AMBIENCE
	planet_type = /datum/planet/multiz/beach
	outdoors = TRUE
	static_lighting = FALSE
	ambient_lighting = TRUE
	base_lighting_color = "#FFF9EE"
	base_lighting_alpha = 255

/area/overmap_encounter/planetoid/tidal_grotto
	name = "\improper Sea Caves"
	sound_environment = SOUND_ENVIRONMENT_CAVE
	ambientsounds = SPOOKY
	planet_type = /datum/planet/multiz/beach
	outdoors = FALSE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#7FA3B0"
	base_lighting_alpha = 70

/// The water under the sea on the cave level. Dim, but lamps and flares light it.
/area/overmap_encounter/planetoid/tidal_sea
	name = "\improper Open Water"
	sound_environment = SOUND_ENVIRONMENT_UNDERWATER
	planet_type = /datum/planet/multiz/beach
	outdoors = FALSE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#3C7FA6"
	base_lighting_alpha = 110

/area/overmap_encounter/planetoid/tidal_reef
	name = "\improper Reef"
	sound_environment = SOUND_ENVIRONMENT_UNDERWATER
	planet_type = /datum/planet/multiz/beach
	outdoors = FALSE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#2C5E7A"
	base_lighting_alpha = 70

// Keep each level's own lighting; the surface environment would otherwise overwrite it.
/area/overmap_encounter/planetoid/tidal_isles/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/tidal_grotto/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/tidal_sea/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/tidal_reef/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null
