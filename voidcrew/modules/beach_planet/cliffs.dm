// Cliffs, gorges and caves on the beach planet. None of it can be dug away or built over.

/// Ground that has been worn, broken or stained, drawn over a turf.
/proc/tidal_ground_overlay(turf/open/ground, icon, icon_state, layer, pixel_x, pixel_y, color, alpha = 255)
	var/mutable_appearance/look = mutable_appearance(icon, icon_state, layer, ground, FLOOR_PLANE, alpha, RESET_COLOR|RESET_ALPHA|RESET_TRANSFORM)
	look.pixel_x = pixel_x
	look.pixel_y = pixel_y
	look.color = color
	ground.add_overlay(look)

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

/// The lip of a plateau. Too steep to climb from below or walk off.
/obj/structure/tidal_ledge
	name = "ledge"
	desc = "Broken rock, with a drop behind it."
	icon = 'voidcrew/icons/beach_planet/edges.dmi'
	anchored = TRUE
	density = TRUE
	flags_1 = ON_BORDER_1
	obj_flags = CAN_BE_HIT | IGNORE_DENSITY
	pass_flags_self = PASSTABLE | LETPASSTHROW
	resistance_flags = INDESTRUCTIBLE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	plane = FLOOR_PLANE
	layer = HIGH_TURF_LAYER

/obj/structure/tidal_ledge/Initialize(mapload)
	. = ..()
	var/static/list/loc_connections = list(
		COMSIG_ATOM_EXIT = PROC_REF(on_exit),
	)
	AddElement(/datum/element/connect_loc, loc_connections)

/obj/structure/tidal_ledge/CanPass(atom/movable/mover, border_dir)
	. = ..()
	if(border_dir & dir)
		return . || mover.throwing || (mover.movement_type & MOVETYPES_NOT_TOUCHING_GROUND)
	return TRUE

/obj/structure/tidal_ledge/CanAStarPass(to_dir, datum/can_pass_info/pass_info)
	if(!(to_dir & dir))
		return TRUE
	return ..()

/obj/structure/tidal_ledge/proc/on_exit(datum/source, atom/movable/leaving, direction)
	SIGNAL_HANDLER

	if(!(direction & dir) || leaving.throwing)
		return
	if(leaving.movement_type & (PHASING|MOVETYPES_NOT_TOUCHING_GROUND))
		return
	leaving.Bump(src)
	return COMPONENT_ATOM_BLOCK_EXIT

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

/obj/effect/tidal_cave_exit/Initialize(mapload)
	. = ..()
	var/static/list/loc_connections = list(
		COMSIG_ATOM_ENTERED = PROC_REF(on_entered),
	)
	AddElement(/datum/element/connect_loc, loc_connections)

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
