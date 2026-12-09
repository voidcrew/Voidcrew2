// Beach planet turfs. Open water is a place to swim: a living thing in it floats, so the
// ordinary Move Up / Move Down keys dive and surface. Under the sea there is no air.

#define TIDAL_SWIM_TRAIT "tidal_swim"
/// Under the sea: water pressure, no air to breathe.
#define TIDAL_UNDERWATER_ATMOS GAS_N2 + "=103;TEMP=287"

/// Water a living thing swims in rather than stands in.
/turf/open/var/tidal_swim = FALSE

/// Keeps the cave air out of the sea where a cave opens onto the water.
/obj/effect/abstract/tidal_seal
	can_atmos_pass = ATMOS_PASS_NO

/obj/effect/abstract/tidal_seal/Initialize(mapload)
	. = ..()
	air_update_turf(TRUE, TRUE)

/obj/effect/abstract/tidal_seal/Destroy(force)
	air_update_turf(TRUE, FALSE)
	return ..()

/proc/tidal_start_swimming(atom/movable/arrived)
	if(isliving(arrived))
		ADD_TRAIT(arrived, TRAIT_MOVE_FLOATING, TIDAL_SWIM_TRAIT)

/// Exited runs after the mover's loc changed, so its new turf decides.
/proc/tidal_stop_swimming(atom/movable/gone)
	if(!isliving(gone))
		return
	var/turf/open/now = gone.loc
	if(istype(now) && now.tidal_swim)
		return
	REMOVE_TRAIT(gone, TRAIT_MOVE_FLOATING, TIDAL_SWIM_TRAIT)

// --- Surface ---

/// Wading water at the shore. Divers can surface into it from below.
/turf/open/water/beach/tidal_shallows
	name = "shallow water"
	baseturfs = /turf/open/water/beach/tidal_shallows
	light_range = 0
	light_power = 0

/turf/open/water/beach/tidal_shallows/zPassIn(direction)
	if(direction == UP)
		return TRUE
	return ..()

/// Fresh water running down to the sea.
/turf/open/water/beach/tidal_stream
	name = "stream"
	desc = "Clear fresh water running over pebbles."
	color = "#7FD3E0"
	baseturfs = /turf/open/water/beach/tidal_stream
	light_range = 0
	light_power = 0

/// Still fresh water in a hollow.
/turf/open/water/beach/tidal_pond
	name = "pond"
	desc = "Still, clear fresh water."
	color = "#5FB8D0"
	baseturfs = /turf/open/water/beach/tidal_pond
	light_range = 0
	light_power = 0

/// Open sea. Deep enough to swim and to dive down to the reef.
/turf/open/water/beach/deep/tidal_open_sea
	name = "open sea"
	desc = "Deep water. The bottom is a long way down."
	baseturfs = /turf/open/water/beach/deep/tidal_open_sea
	light_range = 0
	light_power = 0
	tidal_swim = TRUE

/// The water is clear enough to make out the depths below.
/turf/open/water/beach/deep/tidal_open_sea/Initialize(mapload)
	. = ..()
	alpha = 165
	ADD_TURF_TRANSPARENCY(src, INNATE_TRAIT)

/turf/open/water/beach/deep/tidal_open_sea/Entered(atom/movable/arrived, atom/old_loc, list/atom/old_locs)
	tidal_start_swimming(arrived)
	return ..()

/turf/open/water/beach/deep/tidal_open_sea/Exited(atom/movable/gone, direction)
	. = ..()
	tidal_stop_swimming(gone)

/turf/open/water/beach/deep/tidal_open_sea/zPassIn(direction)
	if(direction == UP)
		return TRUE
	return ..()

/turf/open/water/beach/deep/tidal_open_sea/zPassOut(direction)
	if(direction == DOWN)
		return TRUE
	return ..()

/// A gorge in the island. It looks down into the caves.
/turf/open/openspace/tidal_canyon
	name = "gorge"
	baseturfs = /turf/open/openspace/tidal_canyon
	initial_gas_mix = OPENTURF_DEFAULT_ATMOS
	planetary_atmos = TRUE

// --- Under the sea ---

/// The sea between the surface and the reef. Swimmers float in it; dropped things sink.
/turf/open/openspace/tidal_water
	name = "open water"
	desc = "Cold, dark water."
	baseturfs = /turf/open/openspace/tidal_water
	initial_gas_mix = TIDAL_UNDERWATER_ATMOS
	planetary_atmos = TRUE
	tidal_swim = TRUE

/turf/open/openspace/tidal_water/Initialize(mapload)
	. = ..()
	add_overlay(mutable_appearance('icons/turf/beach.dmi', "water", alpha = 110))

/turf/open/openspace/tidal_water/Entered(atom/movable/arrived, atom/old_loc, list/atom/old_locs)
	tidal_start_swimming(arrived)
	return ..()

/turf/open/openspace/tidal_water/Exited(atom/movable/gone, direction)
	. = ..()
	tidal_stop_swimming(gone)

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
	tidal_start_swimming(arrived)
	return ..()

/turf/open/misc/tidal_reef/Exited(atom/movable/gone, direction)
	. = ..()
	tidal_stop_swimming(gone)

/turf/open/misc/tidal_reef/rubble
	name = "coral rubble"
	desc = "Broken coral on the sea floor."
	icon_state = "light_sand"
	base_icon_state = "light_sand"
	color = "#6F8FA6"
	baseturfs = /turf/open/misc/tidal_reef/rubble

/// Rock at the bottom of the sea. Tunnels dug into it flood.
/turf/closed/mineral/tidal_seabed
	name = "seabed rock"
	desc = "Dark, waterlogged stone."
	color = "#A9BAC6"
	baseturfs = /turf/open/misc/tidal_reef
	turf_type = /turf/open/misc/tidal_reef

#undef TIDAL_SWIM_TRAIT
#undef TIDAL_UNDERWATER_ATMOS
