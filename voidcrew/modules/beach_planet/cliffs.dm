// Cliffs, gorges and caves on the beach planet. None of it can be dug away or built over.

/// Rock walls around a hole, rubble slopes and waterfalls: scenery with nothing to bump into.
/obj/effect/overlay/tidal_scenery
	name = "rock"
	icon = 'voidcrew/icons/beach_planet/cliffs.dmi'
	anchored = TRUE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT

/// The face of a plateau.
/obj/structure/tidal_cliff
	name = "cliff"
	desc = "A wall of weathered rock."
	icon = 'voidcrew/icons/beach_planet/cliffs.dmi'
	anchored = TRUE
	density = TRUE
	resistance_flags = INDESTRUCTIBLE
	layer = BELOW_OPEN_DOOR_LAYER

/// Way into the caves at the foot of a cliff. Walking into it comes out on the cave side.
/obj/structure/tidal_cave_mouth
	name = "cave mouth"
	desc = "Cold air blows out of the dark."
	icon = 'icons/effects/alphacolors.dmi'
	icon_state = "white"
	alpha = 1
	anchored = TRUE
	density = TRUE
	resistance_flags = INDESTRUCTIBLE

/obj/structure/tidal_cave_mouth/Bumped(atom/movable/bumped_atom)
	. = ..()
	if(!isliving(bumped_atom) && !ismecha(bumped_atom))
		return
	var/turf/here = get_turf(src)
	var/turf/below = GET_TURF_BELOW(here)
	var/turf/inside = below && get_step(below, NORTH)
	if(isopenturf(inside))
		bumped_atom.zMove(target = inside, z_move_flags = ZMOVE_STAIRS_FLAGS)

/// The daylit end of a cave. Walking onto it comes out at the foot of the cliff above.
/obj/effect/tidal_cave_exit
	name = "daylight"
	icon = 'icons/effects/alphacolors.dmi'
	icon_state = "white"
	alpha = 1
	anchored = TRUE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	light_range = 4
	light_power = 1.2
	light_color = "#FFF1D0"
	var/area/overmap_encounter/planetoid/tidal_isles/sky

/obj/effect/tidal_cave_exit/Initialize(mapload)
	. = ..()
	var/turf/here = get_turf(src)
	var/turf/above = GET_TURF_ABOVE(here)
	var/area/overmap_encounter/planetoid/tidal_isles/beach = above?.loc
	if(istype(beach))
		sky = beach
		sky.sun_exits += src
		RegisterSignal(above, COMSIG_TURF_AREA_CHANGED, PROC_REF(cover_changed))
	var/static/list/loc_connections = list(
		COMSIG_ATOM_ENTERED = PROC_REF(on_entered),
	)
	AddElement(/datum/element/connect_loc, loc_connections)

/// The exit itself is nearly transparent. Its scenery takes the cave's light at full alpha.
/obj/effect/tidal_cave_exit/proc/draw_arch(side)
	var/sheet = 'voidcrew/icons/beach_planet/cave_arch.dmi'
	var/list/pieces = list(
		mutable_appearance(sheet, "floor_[side]", ABOVE_OPEN_TURF_LAYER, src, FLOOR_PLANE, appearance_flags = RESET_ALPHA),
		mutable_appearance(sheet, "shoulder_[side]", BELOW_MOB_LAYER, src, GAME_PLANE, appearance_flags = RESET_ALPHA),
		mutable_appearance(sheet, "crown_[side]", ABOVE_MOB_LAYER, src, GAME_PLANE, appearance_flags = RESET_ALPHA),
	)
	for(var/mutable_appearance/piece as anything in pieces)
		// Centre the 64px slice without changing its sorting row.
		piece.pixel_w = -16
		piece.pixel_z = -9
		piece.mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	add_overlay(pieces)

/obj/effect/tidal_cave_exit/Destroy()
	if(sky)
		sky.sun_exits -= src
		sky = null
	return ..()

/obj/effect/tidal_cave_exit/proc/cover_changed(turf/above)
	SIGNAL_HANDLER
	update_daylight(above)

/obj/effect/tidal_cave_exit/proc/update_daylight(turf/above, list/sources)
	if(!sky || QDELETED(sky))
		return
	var/tint = sky.base_lighting_color
	set_light(l_on = (above?.loc == sky), l_color = tint == initial(sky.base_lighting_color) ? initial(light_color) : tint, rd_source_rows = sources)

/obj/effect/tidal_cave_exit/proc/on_entered(datum/source, atom/movable/arrived, atom/old_loc)
	SIGNAL_HANDLER
	// Only someone walking out, not someone being dragged or thrown about.
	if((!isliving(arrived) && !ismecha(arrived)) || !isturf(old_loc) || old_loc.z != z || arrived.currently_z_moving)
		return
	INVOKE_ASYNC(src, PROC_REF(leave_cave), arrived)

/obj/effect/tidal_cave_exit/proc/leave_cave(atom/movable/leaving)
	var/turf/here = get_turf(src)
	var/turf/above = GET_TURF_ABOVE(here)
	var/turf/outside = above && get_step(above, SOUTH)
	if(isopenturf(outside))
		leaving.zMove(target = outside, z_move_flags = ZMOVE_STAIRS_FLAGS)

/// Daylight on the floor under a hole in the cave roof.
/obj/effect/abstract/tidal_daylight
	light_range = 6
	light_power = 1.3
	light_color = "#FFF6E0"

/// Daylight that has come a long way through the sea.
/obj/effect/abstract/tidal_daylight/sea
	light_range = 7
	light_power = 0.9
	light_color = "#7FD6E6"

/// The glow of a grotto.
/obj/effect/abstract/tidal_daylight/grotto
	light_range = 7
	light_power = 1.1
	light_color = "#5CF2C2"
