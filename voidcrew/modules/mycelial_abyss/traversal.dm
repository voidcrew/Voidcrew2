// =============================================================================
// MULTI-Z TRAVERSAL STRUCTURES (Root Ramps, Cushion-Caps, Updraft Chimneys)
// =============================================================================

/// Natural woven fungal-root stairway connecting consecutive z-levels cleanly.
/// Inherits full two-way ascension, pulled-cargo carry, and safe step-down from /obj/structure/stairs.
/obj/structure/stairs/mycelial_root_ramp
	name = "root ramp"
	desc = "Thick fungal roots braided into a steep natural stairway lit by amber spore-buds."
	icon = 'voidcrew/icons/obj/mycelial_abyss/traversal.dmi'
	icon_state = "root_ramp"
	dir = NORTH
	force_open_above = FALSE
	light_range = 3
	light_power = 0.75
	light_color = "#FFB864"
	resistance_flags = INDESTRUCTIBLE | LAVA_PROOF | FIRE_PROOF | UNACIDABLE | ACID_PROOF

/obj/structure/stairs/mycelial_root_ramp/Initialize(mapload)
	. = ..()
	add_overlay(emissive_appearance(icon, icon_state, offset_spokesman = src, alpha = 95, effect_type = EMISSIVE_NO_BLOOM))

/// Giant springy mint-emerald fungal cap positioned beneath cliff drops.
/// Absorbs single-layer z-falls cleanly without injury or stun.
/obj/structure/mycelial_cushion_cap
	name = "cushion-cap"
	desc = "A broad, spongy mushroom cap with a taut rubbery dome."
	icon = 'voidcrew/icons/obj/mycelial_abyss/traversal.dmi'
	icon_state = "cushion_cap"
	anchored = TRUE
	density = FALSE
	move_resist = INFINITY
	layer = LOW_OBJ_LAYER
	max_integrity = 200

/obj/structure/mycelial_cushion_cap/intercept_zImpact(list/falling_movables, levels = 1)
	. = ..()
	if(levels > 1)
		return
	flick("cushion_cap_bounce", src)
	playsound(src, 'voidcrew/sound/mycelial_abyss/cushion_bounce.ogg', 65, TRUE)
	for(var/atom/movable/fallen as anything in falling_movables)
		if(isliving(fallen))
			var/mob/living/bouncer = fallen
			bouncer.balloon_alert(bouncer, "boing!")
	. |= FALL_INTERCEPTED | FALL_NO_MESSAGE | FALL_RETAIN_PULL

/// Thermal spore vent under an open chasm shaft that lifts living mobs up onto an adjacent upper rim.
/obj/structure/mycelial_updraft_chimney
	name = "updraft chimney"
	desc = "A warm fungal vent pouring a steady column of emerald spores straight upward."
	icon = 'voidcrew/icons/obj/mycelial_abyss/traversal.dmi'
	icon_state = "updraft_chimney"
	anchored = TRUE
	density = FALSE
	move_resist = INFINITY
	layer = LOW_OBJ_LAYER
	light_range = 3
	light_power = 0.85
	light_color = "#64F4B8"
	resistance_flags = INDESTRUCTIBLE | LAVA_PROOF | FIRE_PROOF | UNACIDABLE | ACID_PROOF
	COOLDOWN_DECLARE(launch_cooldown)

/obj/structure/mycelial_updraft_chimney/Initialize(mapload)
	. = ..()
	var/static/list/loc_connections = list(
		COMSIG_ATOM_ENTERED = PROC_REF(on_entered),
	)
	AddElement(/datum/element/connect_loc, loc_connections)

/obj/structure/mycelial_updraft_chimney/proc/on_entered(datum/source, atom/movable/arrived)
	SIGNAL_HANDLER
	if(!isliving(arrived) || arrived == src)
		return
	try_lift(arrived)

/obj/structure/mycelial_updraft_chimney/attack_hand(mob/living/user, list/modifiers)
	. = ..()
	if(.)
		return
	try_lift(user)

/obj/structure/mycelial_updraft_chimney/proc/try_lift(mob/living/rider)
	if(QDELETED(rider) || rider.stat != CONSCIOUS || rider.anchored)
		return FALSE
	// Keep apex bosses and oversized mobs off natural vertical vents
	if(rider.mob_size >= MOB_SIZE_LARGE)
		return FALSE
	if(!COOLDOWN_FINISHED(src, launch_cooldown))
		return FALSE
	var/turf/our_turf = get_turf(src)
	if(!our_turf)
		return FALSE
	var/turf/above = GET_TURF_ABOVE(our_turf)
	if(!istype(above, /turf/open/openspace))
		return FALSE
	var/turf/landing = find_upper_landing(above, rider)
	if(!landing)
		return FALSE
	COOLDOWN_START(src, launch_cooldown, 2 SECONDS)
	playsound(src, 'voidcrew/sound/mycelial_abyss/updraft_lift.ogg', 60, TRUE)
	rider.forceMove(landing)
	rider.balloon_alert(rider, "lifted by updraft")
	return TRUE

/obj/structure/mycelial_updraft_chimney/proc/find_upper_landing(turf/above_shaft, mob/living/rider)
	for(var/check_dir in GLOB.cardinals)
		var/turf/candidate = get_step(above_shaft, check_dir)
		if(!isopenturf(candidate) || isopenspaceturf(candidate) || istype(candidate, /turf/open/water))
			continue
		if(istype(get_area(candidate), /area/shuttle))
			continue
		if(candidate.density)
			continue
		var/blocked = FALSE
		for(var/atom/movable/obstacle in candidate)
			if(obstacle.density && !obstacle.CanPass(rider, get_dir(above_shaft, candidate)))
				blocked = TRUE
				break
		if(!blocked)
			return candidate
	return null

/// Warm amber-gold floor brazier illuminating the Z1 Sovereign Sanctum.
/obj/structure/mycelial_sanctum_lantern
	name = "sanctum brazier"
	desc = "A gilded obsidian bowl burning with a steady amber spore-flame."
	icon = 'voidcrew/icons/obj/mycelial_abyss/traversal.dmi'
	icon_state = "sanctum_lantern"
	anchored = TRUE
	density = TRUE
	light_range = 6
	light_power = 1.25
	light_color = "#FFB86C"
	max_integrity = 250
