// Swimming in the beach planet's sea. It is three levels deep: the surface, the open water under
// it, and the reef. People swim at the surface, dive and come up with the ordinary Move Down and
// Move Up, and go to the bottom when they stop swimming under water. Wading, wetness, tiring and
// drowning are the stock immerse, watery_tile and swimming_tile elements.

/// How long someone under water can hang still before they go down.
#define TIDAL_SINK_AFTER (3 SECONDS)

/// Swimmers need no wings to go up and down through the sea, and only drop through it when they sink.
/mob/living/can_z_move(direction, turf/start, turf/destination, z_move_flags = ZMOVE_FLIGHT_FLAGS, mob/living/rider)
	var/turf/open/water = start || get_turf(src)
	if(!istype(water) || !water.tidal_swim || (movement_type & (FLYING|FLOATING)))
		return ..()
	var/datum/status_effect/tidal_underwater/under = has_status_effect(/datum/status_effect/tidal_underwater)
	if(z_move_flags & ZMOVE_FALL_CHECKS)
		if(!under?.sinking)
			return FALSE
	else if(under && (z_move_flags & ZMOVE_CAN_FLY_CHECKS))
		// Setting off up or down is a stroke like any other.
		under.last_stroke = world.time
	return ..(direction, start, destination, z_move_flags & ~ZMOVE_CAN_FLY_CHECKS, rider)

/// Someone in the open water under the surface. They go to the bottom when they stop swimming.
/datum/status_effect/tidal_underwater
	id = "tidal_underwater"
	alert_type = null
	duration = STATUS_EFFECT_PERMANENT
	status_type = STATUS_EFFECT_UNIQUE
	tick_interval = 1 SECONDS
	/// When they last swam a stroke.
	var/last_stroke = 0
	/// Set while they go down, so the water lets them through.
	var/sinking = FALSE

/datum/status_effect/tidal_underwater/on_apply()
	last_stroke = world.time
	RegisterSignal(owner, COMSIG_MOVABLE_MOVED, PROC_REF(on_moved))
	return TRUE

/datum/status_effect/tidal_underwater/on_remove()
	UnregisterSignal(owner, COMSIG_MOVABLE_MOVED)

/datum/status_effect/tidal_underwater/proc/on_moved(atom/movable/source)
	SIGNAL_HANDLER
	if(!istype(source.loc, /turf/open/openspace/tidal_water))
		qdel(src)
		return
	last_stroke = world.time

/datum/status_effect/tidal_underwater/tick(seconds_between_ticks)
	// The water can be built over or drained from under them.
	if(!istype(owner.loc, /turf/open/openspace/tidal_water))
		qdel(src)
		return
	// Whoever carries or tows them does the swimming.
	if(owner.buckled || (owner.movement_type & (FLYING|FLOATING)) || owner.currently_z_moving || tidal_can_swim(owner.pulledby))
		last_stroke = world.time
		return
	if(tidal_can_swim(owner) && world.time - last_stroke < TIDAL_SINK_AFTER)
		return
	sink()

/datum/status_effect/tidal_underwater/proc/sink()
	var/mob/living/sinker = owner
	var/turf/here = sinker.loc
	last_stroke = world.time
	sinking = TRUE
	// Reaching the bottom ends this effect.
	var/sank = here.zFall(sinker)
	sinking = FALSE
	if(!sank)
		return
	playsound(here, 'sound/effects/bubbles/bubbles.ogg', 40, TRUE)
	if(sinker.stat == CONSCIOUS)
		sinker.balloon_alert(sinker, "you sink!")

/// Whether this is someone awake and able to move their limbs.
/proc/tidal_can_swim(mob/living/swimmer)
	return isliving(swimmer) && swimmer.stat == CONSCIOUS && !HAS_TRAIT(swimmer, TRAIT_INCAPACITATED) && (swimmer.mobility_flags & MOBILITY_MOVE)

/// Under the surface the water covers all of whatever is in it, not only the legs.
/datum/element/immerse/tidal_under

/datum/element/immerse/tidal_under/generate_vis_overlay(width, height, is_below_water)
	var/atom/movable/immerse_overlay/covering = generated_visual_overlays["underwater-[width]x[height]"] || ..(width, height, "underwater-")
	// The stock element looks the overlay up by how deep the thing would stand in shallow water.
	generated_visual_overlays["[is_below_water][width]x[height]"] = covering
	return covering

/// Water under the surface is made wet for the first thing to come along, like the water above.
/turf/open/var/tidal_flooded = FALSE

/turf/open/proc/tidal_flood(atom/movable/arrived, tiring = FALSE)
	if(tidal_flooded || is_type_in_typecache(arrived, GLOB.immerse_ignored_movable))
		return
	tidal_flooded = TRUE
	AddElement(/datum/element/watery_tile)
	AddElement(/datum/element/immerse/tidal_under, 'voidcrew/icons/beach_planet/sea.dmi', "1-00", "immerse_deep", "#426EA3", alpha = 120)
	if(tiring)
		AddElement(/datum/element/swimming_tile)

/// The splash of someone going into deep water, or through the top of it.
/proc/tidal_splash(mob/living/arrived, atom/old_loc)
	if(!isliving(arrived) || (arrived.movement_type & (FLYING|FLOATING)))
		return
	var/turf/open/from = old_loc
	// Along the surface and around the bottom is quiet.
	if(istype(from) && from.tidal_swim && (from.z == arrived.z || !(istype(from, /turf/open/water) || istype(arrived.loc, /turf/open/water))))
		return
	playsound(arrived, 'sound/effects/splash.ogg', 50, TRUE)

#undef TIDAL_SINK_AFTER
