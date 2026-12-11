/turf/open/water/beach
	color = COLOR_CYAN
	light_range = 2
	light_power = 0.80
	light_color = LIGHT_COLOR_BLUE

/turf/open/water/beach/deep
	color = "#0099ff"
	light_color = LIGHT_COLOR_DARK_BLUE
	// Deeper water, better catch: the open-ocean table (swordfish, stingray, mystery box) at higher difficulty.
	fishing_datum = /datum/fish_source/ocean

/// Planet sea water: shares the beach planet's atmosphere so shorelines stay calm and
/// mapgen does not allocate a private gas mixture per ocean tile, and drops the per-tile
/// glow so planet oceans do not create ~83k turf light emitters and lighting objects under
/// the beach area's ambient lighting. Shared /turf/open/water/beach keeps planetary_atmos = FALSE
/// and its glow for ruins, shuttles and station maps.
/turf/open/water/beach/planet
	planetary_atmos = TRUE
	baseturfs = /turf/open/water/beach/planet
	light_range = 0
	light_power = 0
	light_color = null
	lazy_water_init = TRUE
	fish_source = /datum/fish_source/ocean/beach

/turf/open/water/beach/deep/planet
	planetary_atmos = TRUE
	baseturfs = /turf/open/water/beach/deep/planet
	light_range = 0
	light_power = 0
	light_color = null
	lazy_water_init = TRUE
	fish_source = /datum/fish_source/ocean

/turf/open/water/jungle/planet
	baseturfs = /turf/open/water/jungle/planet
	lazy_water_init = TRUE
	fish_source = /datum/fish_source/river



