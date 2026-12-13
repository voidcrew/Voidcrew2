// Beach planet turfs. Open water is a place to swim, and the ordinary Move Up / Move Down keys
// dive and surface in it (see swimming.dm). Under the sea there is no air.

/// Under the sea: water pressure, no air to breathe.
#define TIDAL_UNDERWATER_ATMOS GAS_N2 + "=103;TEMP=287"

/// Water a living thing swims in rather than stands in.
/turf/open/var/tidal_swim = FALSE

/// Share one immerse element per water look. Painted pools use a neutral mask
/// with their own palette. Sea and river tints use the same blue base as the ground.
/turf/open/water/beach/var/tidal_wading_look

/turf/open/water/beach/proc/wading_icon()
	return tidal_wading_look == "white" ? 'icons/effects/alphacolors.dmi' : 'voidcrew/icons/beach_planet/sea.dmi'

/// A bank can be painted after scenery has already triggered immersion.
/turf/open/water/beach/proc/set_wading_tint(tint, state = "1-00")
	if(islist(tint))
		// Bespoke elements key lists by reference. Share equal cloud forest matrices.
		var/static/list/matrices = list()
		var/key = json_encode(tint)
		matrices[key] ||= tint
		tint = matrices[key]
	if(tidal_wading_look == state && immerse_overlay_color == tint)
		return
	if(immerse_added)
		RemoveElement(/datum/element/immerse, wading_icon(), tidal_wading_look, immerse_overlay, immerse_overlay_color, alpha = immerse_overlay_alpha)
	tidal_wading_look = state
	immerse_overlay_color = tint
	if(immerse_added)
		AddElement(/datum/element/immerse, wading_icon(), tidal_wading_look, immerse_overlay, immerse_overlay_color, alpha = immerse_overlay_alpha)

/turf/open/water/beach/make_immersed(atom/movable/triggering_atom)
	if(!tidal_wading_look)
		return ..()
	if(immerse_added || is_type_in_typecache(triggering_atom, GLOB.immerse_ignored_movable))
		return FALSE
	if(lazy_water_init)
		AddElement(/datum/element/watery_tile)
	AddElement(/datum/element/immerse, wading_icon(), tidal_wading_look, immerse_overlay, immerse_overlay_color, alpha = immerse_overlay_alpha)
	immerse_added = TRUE
	if(is_swimming_tile)
		AddElement(/datum/element/swimming_tile, stamina_entry_cost, ticking_stamina_cost, ticking_oxy_damage, exhaust_swimmer_prob)
	return TRUE

/// Keeps the cave air out of the sea where a cave opens onto the water.
/obj/effect/abstract/tidal_seal
	can_atmos_pass = ATMOS_PASS_NO

/obj/effect/abstract/tidal_seal/Initialize(mapload)
	. = ..()
	air_update_turf(TRUE, TRUE)

/obj/effect/abstract/tidal_seal/Destroy(force)
	air_update_turf(TRUE, FALSE)
	return ..()

// --- Surface ---

/// Wading water at the shore. Divers can surface into it from below.
/turf/open/water/beach/tidal_shallows
	name = "shallow water"
	baseturfs = /turf/open/water/beach/tidal_shallows
	light_range = 0
	light_power = 0
	tidal_wading_look = "1-00"
	immerse_overlay_color = "#A9CFE6"
	immerse_overlay_alpha = 215

/turf/open/water/beach/tidal_shallows/zPassIn(direction)
	if(direction == UP)
		return TRUE
	return ..()

/// Fresh water running down to the sea.
/turf/open/water/beach/tidal_stream
	name = "stream"
	desc = "Clear fresh water running over pebbles."
	color = "#48F0F6"
	baseturfs = /turf/open/water/beach/tidal_stream
	light_range = 0
	light_power = 0
	tidal_wading_look = "1-00"
	immerse_overlay_color = "#FFFFFF"
	immerse_overlay_alpha = 215

/// The pool at the bottom of a gorge. Deep enough to break a fall.
/turf/open/water/beach/tidal_stream/pool
	name = "gorge pool"
	desc = "Deep, still water at the foot of the rock."
	baseturfs = /turf/open/water/beach/tidal_stream/pool

/turf/open/water/beach/tidal_stream/pool/zImpact(atom/movable/falling, levels = 1, turf/prev_turf, flags = NONE)
	playsound(src, 'sound/effects/splash.ogg', 60, TRUE)
	return ..(falling, levels, prev_turf, flags | FALL_INTERCEPTED | FALL_NO_MESSAGE)

/// Still fresh water in a hollow.
/turf/open/water/beach/tidal_pond
	name = "pond"
	desc = "Still, clear fresh water."
	color = "#48F0F6"
	baseturfs = /turf/open/water/beach/tidal_pond
	light_range = 0
	light_power = 0
	tidal_wading_look = "1-00"
	immerse_overlay_color = "#FFFFFF"
	immerse_overlay_alpha = 215

/// The lake in an old crater.
/turf/open/water/beach/tidal_pond/crater
	name = "crater lake"
	baseturfs = /turf/open/water/beach/tidal_pond/crater
	tidal_wading_look = "white"
	immerse_overlay_color = "#137F98"

/// Match the painted pools.dmi centres. The turf colour only shows through at the rim.
/turf/open/water/beach/tidal_pond/spring
	name = "hot spring"
	desc = "Steaming water, stained by whatever is dissolved in it."
	color = "#37C8E8"
	baseturfs = /turf/open/water/beach/tidal_pond/spring
	tidal_wading_look = "white"
	immerse_overlay_color = "#2678A8"

/turf/open/water/beach/tidal_pond/spring/teal
	color = "#4FE0C4"
	baseturfs = /turf/open/water/beach/tidal_pond/spring/teal
	immerse_overlay_color = "#1A8076"

/turf/open/water/beach/tidal_pond/spring/amber
	color = "#F2B24A"
	baseturfs = /turf/open/water/beach/tidal_pond/spring/amber
	immerse_overlay_color = "#965C14"

/// Open sea. Deep enough to swim and to dive down to the reef.
/turf/open/water/beach/deep/tidal_open_sea
	name = "open sea"
	desc = "Deep water. The bottom is a long way down."
	baseturfs = /turf/open/water/beach/deep/tidal_open_sea
	light_range = 0
	light_power = 0
	tidal_swim = TRUE
	is_swimming_tile = TRUE
	immerse_overlay = "immerse_deep"
	tidal_wading_look = "1-00"
	immerse_overlay_color = "#426EA3"
	immerse_overlay_alpha = 225

/// The water is clear enough to make out the depths below.
/turf/open/water/beach/deep/tidal_open_sea/Initialize(mapload)
	. = ..()
	alpha = 165
	ADD_TURF_TRANSPARENCY(src, INNATE_TRAIT)

/turf/open/water/beach/deep/tidal_open_sea/Entered(atom/movable/arrived, atom/old_loc, list/atom/old_locs)
	tidal_splash(arrived, old_loc)
	return ..()

/turf/open/water/beach/deep/tidal_open_sea/zPassIn(direction)
	if(direction == UP)
		return TRUE
	return ..()

/turf/open/water/beach/deep/tidal_open_sea/zPassOut(direction)
	if(direction == DOWN)
		return TRUE
	return ..()

/// A round shaft in the sea floor, far deeper than the sea around it.
/turf/open/water/beach/deep/tidal_open_sea/blue_hole
	name = "blue hole"
	desc = "The bottom drops away. There is no seeing how far."
	color = "#003A8C"
	baseturfs = /turf/open/water/beach/deep/tidal_open_sea/blue_hole

/turf/open/water/beach/deep/tidal_open_sea/blue_hole/Initialize(mapload)
	. = ..()
	alpha = 235

/// A gorge in the island. It looks down into the caves.
/turf/open/openspace/tidal_canyon
	name = "gorge"
	baseturfs = /turf/open/openspace/tidal_canyon
	initial_gas_mix = OPENTURF_DEFAULT_ATMOS
	planetary_atmos = TRUE

// --- Under the sea ---

/// The sea between the surface and the reef. Swimmers hang in it while they keep swimming; anything else sinks.
/turf/open/openspace/tidal_water
	name = "open water"
	desc = "Cold, dark water."
	baseturfs = /turf/open/openspace/tidal_water
	initial_gas_mix = TIDAL_UNDERWATER_ATMOS
	planetary_atmos = TRUE
	tidal_swim = TRUE
	footstep = FOOTSTEP_WATER
	barefootstep = FOOTSTEP_WATER
	clawfootstep = FOOTSTEP_WATER
	heavyfootstep = FOOTSTEP_WATER

/turf/open/openspace/tidal_water/Initialize(mapload)
	. = ..()
	add_overlay(mutable_appearance('icons/turf/beach.dmi', "water", alpha = 110))

/turf/open/openspace/tidal_water/Entered(atom/movable/arrived, atom/old_loc, list/atom/old_locs)
	var/mob/living/swimmer = arrived
	if(isliving(swimmer))
		swimmer.apply_status_effect(/datum/status_effect/tidal_underwater)
		tidal_splash(swimmer, old_loc)
	. = ..()
	// Anything that isn't swimming has gone on down by now.
	if(arrived.loc == src)
		tidal_flood(arrived, tiring = TRUE)

/// The sea floor.
/turf/open/misc/tidal_reef
	name = "reef"
	desc = "Pale sand on the sea floor."
	icon = 'voidcrew/icons/misc/beach.dmi'
	icon_state = "sand"
	base_icon_state = "sand"
	color = "#86B9C8"
	baseturfs = /turf/open/misc/tidal_reef
	initial_gas_mix = TIDAL_UNDERWATER_ATMOS
	planetary_atmos = TRUE
	tidal_swim = TRUE
	footstep = FOOTSTEP_SAND
	barefootstep = FOOTSTEP_SAND
	clawfootstep = FOOTSTEP_SAND
	heavyfootstep = FOOTSTEP_GENERIC_HEAVY

/turf/open/misc/tidal_reef/Entered(atom/movable/arrived, atom/old_loc, list/atom/old_locs)
	. = ..()
	tidal_flood(arrived)
	// On the bottom there is ground to stand on.
	var/mob/living/walker = arrived
	if(isliving(walker))
		walker.remove_status_effect(/datum/status_effect/swimming)

/// Whatever comes down through the water settles on the bottom unhurt.
/turf/open/misc/tidal_reef/zImpact(atom/movable/falling, levels = 1, turf/prev_turf, flags = NONE)
	return ..(falling, levels, prev_turf, flags | FALL_INTERCEPTED | FALL_NO_MESSAGE)

/turf/open/misc/tidal_reef/rubble
	name = "coral rubble"
	desc = "Broken coral on the sea floor."
	icon_state = "light_sand"
	base_icon_state = "light_sand"
	color = "#6F8FA6"
	baseturfs = /turf/open/misc/tidal_reef/rubble

/turf/open/misc/tidal_reef/flats
	name = "sand flats"
	color = "#B9CDBE"
	baseturfs = /turf/open/misc/tidal_reef/flats

/turf/open/misc/tidal_reef/trench
	name = "trench"
	desc = "Black silt, a long way from the light."
	color = "#3A5570"
	baseturfs = /turf/open/misc/tidal_reef/trench

/// Rock at the bottom of the sea. Tunnels dug into it flood.
/turf/closed/mineral/tidal_seabed
	name = "seabed rock"
	desc = "Dark, waterlogged stone."
	color = "#A9BAC6"
	baseturfs = /turf/open/misc/tidal_reef
	turf_type = /turf/open/misc/tidal_reef

#undef TIDAL_UNDERWATER_ATMOS

// --- Caves ---

#define ALL_ROCK_ABOVE (NORTH_JUNCTION|EAST_JUNCTION|WEST_JUNCTION|NORTHEAST_JUNCTION|NORTHWEST_JUNCTION)

/// Cave rock, with faces that match the cliffs outside.
/turf/closed/mineral/random/beach/tidal
	icon = 'voidcrew/icons/beach_planet/caverock0.dmi'
	icon_state = "caverock-255"
	base_icon_state = "caverock"
	baseturfs = /turf/open/misc/asteroid/sand/beach
	canSmoothWith = SMOOTH_GROUP_WALLS + SMOOTH_GROUP_CLOSED_TURFS
	// It leans out further than most rock, and mustn't cover anyone standing beside it.
	layer = LOW_OBJ_LAYER
	transform = MAP_SWITCH(TRANSLATE_MATRIX(-8, -8), matrix())

/turf/closed/mineral/random/beach/tidal/Initialize(mapload)
	var/turf/here = src
	. = ..()
	// Some ore comes as a turf of its own, which would stand out.
	var/turf/closed/mineral/rock = locate(here.x, here.y, here.z)
	if(istype(rock))
		rock.match_cave_rock()

/turf/closed/mineral/proc/match_cave_rock()
	var/static/list/sheets = list('voidcrew/icons/beach_planet/caverock0.dmi', 'voidcrew/icons/beach_planet/caverock1.dmi', 'voidcrew/icons/beach_planet/caverock2.dmi')
	icon = sheets[x % 3 + 1]
	base_icon_state = "caverock"
	layer = LOW_OBJ_LAYER
	transform = TRANSLATE_MATRIX(-8, -8)
	// Walls are as tall as the rock, so it stops flush against them.
	if(!istype(src, /turf/closed/mineral/random/beach/tidal))
		set_can_smooth_with(SMOOTH_GROUP_WALLS + SMOOTH_GROUP_CLOSED_TURFS)
	draw_rock_lip()

/// The part of cave rock that leans over the turfs round it, in front of whatever is on them.
/turf/closed/mineral/var/rock_lip

/turf/closed/mineral/set_smoothed_icon_state(new_junction)
	. = ..()
	if(base_icon_state == "caverock")
		draw_rock_lip()

/turf/closed/mineral/proc/draw_rock_lip()
	var/static/list/lips = list()
	var/lip
	// Rock on every side but the south has nothing to lean over.
	if((smoothing_junction & ALL_ROCK_ABOVE) != ALL_ROCK_ABOVE)
		var/key = "[icon] [smoothing_junction]"
		lip = lips[key]
		if(!lip)
			var/mutable_appearance/made = mutable_appearance(icon, "lip-[smoothing_junction]", HIGH_OBJ_LAYER + 0.05)
			lip = lips[key] = made.appearance
	if(lip == rock_lip)
		return
	if(rock_lip)
		cut_overlay(rock_lip)
	if(lip)
		add_overlay(lip)
	rock_lip = lip

#undef ALL_ROCK_ABOVE
