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
/// mapgen does not allocate a private gas mixture per ocean tile. Shared /turf/open/water/beach
/// keeps planetary_atmos = FALSE for ruins, shuttles and station maps.
/turf/open/water/beach/planet
	planetary_atmos = TRUE
	baseturfs = /turf/open/water/beach/planet

/turf/open/water/beach/deep/planet
	planetary_atmos = TRUE
	baseturfs = /turf/open/water/beach/deep/planet



