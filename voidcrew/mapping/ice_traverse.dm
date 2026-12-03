// Authored terrain. Ordinary planetoid areas would regenerate these tiles on boot.
/area/icemoon/surface/outdoors/ice_traverse
	name = "Ice Traverse"
	area_flags = HIDDEN_AREA
	static_lighting = FALSE
	ambient_lighting = TRUE
	base_lighting_alpha = 235
	base_lighting_color = "#DFEFFF"

/area/ruin/unpowered/ice_traverse
	name = "Meltwater Cave"
	area_flags = HIDDEN_AREA
	base_lighting_alpha = 48
	base_lighting_color = "#84B9CF"

/turf/open/openspace/ice_traverse
	initial_gas_mix = FROZEN_ATMOS
	planetary_atmos = TRUE
	baseturfs = /turf/open/openspace/ice_traverse

/turf/open/water/ice_traverse
	name = "meltwater"
	icon = 'icons/turf/beach.dmi'
	icon_state = "water"
	initial_gas_mix = FROZEN_ATMOS
	baseturfs = /turf/open/water/ice_traverse
	color = "#ABDFFF"
	immerse_overlay_color = "#74BCD9"

/// Mapped on the open lip above a plunge pool. The opening itself stays passable.
/obj/effect/ice_traverse_waterfall
	name = "falling meltwater"
	icon = 'icons/obj/watercloset.dmi'
	icon_state = "water"
	color = "#9CDAFF"
	anchored = TRUE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
