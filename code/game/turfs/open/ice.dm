/turf/open/misc/ice
	name = "ice sheet"
	desc = "A sheet of solid ice. Looks slippery."
	icon = 'icons/turf/floors/ice_turf.dmi'
	icon_state = "ice_turf-0"
	base_icon_state = "ice_turf-0"
	initial_gas_mix = FROZEN_ATMOS
	temperature = ICEBOX_MIN_TEMPERATURE
	planetary_atmos = TRUE
	baseturfs = /turf/open/misc/ice
	slowdown = 1
	bullet_sizzle = TRUE
	footstep = FOOTSTEP_FLOOR
	barefootstep = FOOTSTEP_HARD_BAREFOOT
	clawfootstep = FOOTSTEP_HARD_CLAW
	heavyfootstep = FOOTSTEP_GENERIC_HEAVY
	rust_resistance = RUST_RESISTANCE_ORGANIC
	var/can_make_hole = TRUE
	/// VOIDCREW EDIT: Defer eager slippery components and screentips on planet ice turfs until interaction.
	var/lazy_ice_init = FALSE
	/// VOIDCREW EDIT: Tracks whether permanent permafrost slipperiness has been attached to this ice turf.
	var/ice_slippery_ready = FALSE
	var/static/list/tool_screentips = list(
		TOOL_SHOVEL = list(
			SCREENTIP_CONTEXT_LMB = "Dig fishing hole",
		),
		TOOL_MINING = list(
			SCREENTIP_CONTEXT_LMB = "Dig fishing hole",
		),
	)

/turf/open/misc/ice/Initialize(mapload)
	. = ..()
	// VOIDCREW EDIT START: defer slippery components and screentips on planet ice turfs until interaction.
	if(!lazy_ice_init)
		ice_slippery_ready = TRUE
		MakeSlippery(TURF_WET_PERMAFROST, INFINITY, 0, INFINITY, TRUE, FALSE)
		if(can_make_hole)
			AddElement(/datum/element/contextual_screentip_tools, tool_screentips)
	// VOIDCREW EDIT END

// VOIDCREW EDIT START: lazy-init hooks for planet ice turfs.
/turf/open/misc/ice/proc/ensure_ice_slippery()
	if(ice_slippery_ready)
		return
	ice_slippery_ready = TRUE
	if(lazy_ice_init)
		MakeSlippery(TURF_WET_PERMAFROST, INFINITY, 0, INFINITY, TRUE, FALSE)

/turf/open/misc/ice/Entered(atom/movable/arrived, atom/old_loc, list/atom/old_locs)
	if(lazy_ice_init && !ice_slippery_ready && isliving(arrived))
		ensure_ice_slippery()
	return ..()

/turf/open/misc/ice/on_mouse_enter(client/client)
	if(lazy_ice_init && can_make_hole && !(flags_1 & HAS_CONTEXTUAL_SCREENTIPS_1))
		AddElement(/datum/element/contextual_screentip_tools, tool_screentips)
	return ..()

/turf/open/misc/ice/MakeSlippery(wet_setting = TURF_WET_WATER, min_wet_time = 0, wet_time_to_add = 0, max_wet_time = MAXIMUM_WET_TIME, permanent = FALSE, should_display_overlay = TRUE)
	if(lazy_ice_init && !ice_slippery_ready)
		ensure_ice_slippery()
	return ..()

/turf/open/misc/ice/MakeDry(wet_setting = TURF_WET_WATER, immediate = FALSE, amount = INFINITY)
	if(lazy_ice_init && !ice_slippery_ready)
		ensure_ice_slippery()
	return ..()

/turf/open/misc/ice/ClearWet()
	if(lazy_ice_init && !ice_slippery_ready)
		ice_slippery_ready = TRUE
		return
	return ..()
// VOIDCREW EDIT END

/turf/open/misc/ice/break_tile()
	return

/turf/open/misc/ice/burn_tile()
	return

/turf/open/misc/ice/examine(mob/user)
	. = ..()
	if(can_make_hole)
		. += span_info("You could use a [EXAMINE_HINT("shovel")] or a [EXAMINE_HINT("pick")] to dig a fishing hole here.")

/turf/open/misc/ice/attack_animal(mob/living/animal, list/modifiers)
	. = ..()
	if(HAS_TRAIT(animal, TRAIT_MOB_CAN_DIG))
		dig_hole(animal)

/turf/open/misc/ice/item_interaction(mob/living/user, obj/item/tool, list/modifiers)
	if(tool.tool_behaviour != TOOL_SHOVEL && tool.tool_behaviour != TOOL_MINING)
		return NONE
	return dig_hole(user) ? ITEM_INTERACT_SUCCESS : NONE

/turf/open/misc/ice/proc/dig_hole(mob/living/user)
	if(!can_make_hole)
		return FALSE
	balloon_alert(user, "digging...")
	playsound(src, 'sound/effects/shovel_dig.ogg', 50, TRUE)
	if(!do_after(user, 5 SECONDS, src))
		return FALSE
	balloon_alert(user, "dug hole")
	spawn_hole()
	return TRUE

/turf/open/misc/ice/proc/spawn_hole()
	AddComponent(/datum/component/fishing_spot, GLOB.preset_fish_sources[/datum/fish_source/ice_fishing])
	ADD_TRAIT(src, TRAIT_CATCH_AND_RELEASE, INNATE_TRAIT)
	add_overlay(mutable_appearance('icons/turf/overlays.dmi', "ice_hole"))
	can_make_hole = FALSE
	if(!lazy_ice_init || (flags_1 & HAS_CONTEXTUAL_SCREENTIPS_1)) // VOIDCREW EDIT: lazy-init planet ice may not have attached screentips yet.
		RemoveElement(/datum/element/contextual_screentip_tools, tool_screentips)
	flags_1 &= ~HAS_CONTEXTUAL_SCREENTIPS_1

/turf/open/misc/ice/smooth
	icon_state = "ice_turf-255"
	base_icon_state = "ice_turf"
	smoothing_flags = SMOOTH_BITMASK | SMOOTH_BORDER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_FLOOR_ICE
	canSmoothWith = SMOOTH_GROUP_FLOOR_ICE

/turf/open/misc/ice/icemoon
	baseturfs = /turf/open/openspace/icemoon
	initial_gas_mix = ICEMOON_DEFAULT_ATMOS
	slowdown = 0

/turf/open/misc/ice/icemoon/no_planet_atmos
	planetary_atmos = FALSE

///Ice turf with a fishing spot already dug
/turf/open/misc/ice/icemoon/no_planet_atmos/holed

/turf/open/misc/ice/icemoon/no_planet_atmos/holed/Initialize(mapload)
	. = ..()
	spawn_hole()

/turf/open/misc/ice/temperate
	baseturfs = /turf/open/misc/ice/temperate
	desc = "Somehow, it is not melting under these conditions. Must be some very thick ice. Just as slippery too."
	initial_gas_mix = COLD_ATMOS //it works with /turf/open/misc/asteroid/snow/temperatre

//For when you want real, genuine ice in your kitchen's cold room.
/turf/open/misc/ice/coldroom
	desc = "Somehow, it is not melting under these conditions. Must be some very thick ice. Just as slippery too."
	baseturfs = /turf/open/misc/ice/coldroom
	initial_gas_mix = KITCHEN_COLDROOM_ATMOS
	planetary_atmos = FALSE
	temperature = COLD_ROOM_TEMP
