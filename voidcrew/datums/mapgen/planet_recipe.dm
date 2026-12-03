/// Compile-checked types and game settings for a JSON planet recipe.
/datum/planet_recipe
	/// Path relative to the game directory.
	var/file
	/// Level ID -> /datum/planet_layer type, surface first.
	var/list/levels
	/// Document short name -> type path.
	var/list/palette
	/// Optional numeric inputs from the game.
	var/list/game_params

/datum/planet/var/datum/planet_recipe/recipe_type
/// Whether the planet's weather reaches this level.
/datum/planet_layer/var/weather = FALSE

/// Built by the game on a pad reserved by the recipe.
/datum/planet_prefab/proc/build(turf/center, zone_band, datum/overmap/planet/owner)
	return

/datum/planet_recipe/test_three_level
	file = "_maps/voidcrew/planets/recipes/_test_three_level.recipe.json"
	game_params = list("stair_x" = 6)
	levels = list(
		"surface" = /datum/planet_layer/recipe_fixture,
		"shelf" = /datum/planet_layer/recipe_fixture/basalt,
		"deep" = /datum/planet_layer/recipe_fixture/basalt,
	)
	palette = list(
		"sand" = /turf/open/misc/asteroid/sand/beach,
		"basalt" = /turf/open/misc/asteroid/basalt/lava_land_surface,
		"shaft" = /turf/open/openspace,
		"stairs" = /obj/structure/stairs,
		"survey_pad" = /datum/planet_prefab/recipe_survey_pad,
	)

/datum/planet_layer/recipe_fixture
	area_type = /area/overmap_encounter/planetoid/beach
	baseturf = /turf/open/misc/asteroid/sand/beach
	weather = TRUE

/datum/planet_layer/recipe_fixture/basalt
	baseturf = /turf/open/misc/asteroid/basalt/lava_land_surface
	atmosphere = OPENTURF_DEFAULT_ATMOS
	weather = FALSE

/datum/planet_prefab/recipe_survey_pad/build(turf/center, zone_band, datum/overmap/planet/owner)
	new /obj/structure/table(center)
