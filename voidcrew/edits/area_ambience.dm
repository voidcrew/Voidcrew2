/// Voidcrew tracks added to tg's open space ambience.
GLOBAL_LIST_INIT(voidcrew_space_ambience, list(
	'voidcrew/sound/ambience/space.ogg',
))

/// Voidcrew tracks added to tg's ruin ambience, for space ruins only.
GLOBAL_LIST_INIT(voidcrew_space_ruin_ambience, list(
	'voidcrew/sound/ambience/space_ruins.ogg',
	'voidcrew/sound/ambience/space_ruins_2.ogg',
))

/area/space/Initialize(mapload)
	if(isnull(ambientsounds) && ambience_index == AMBIENCE_SPACE)
		ambientsounds = GLOB.space_ambience + GLOB.voidcrew_space_ambience
	return ..()

/area/ruin/space/Initialize(mapload)
	if(isnull(ambientsounds) && ambience_index == AMBIENCE_RUINS)
		ambientsounds = GLOB.ruins_ambience + GLOB.voidcrew_space_ruin_ambience
	return ..()

// Chains onto the upstream Destroy: drop SSambience and mob ambience references
// to a reaped dynamic area (planet surface, cave, ruin) so a visitor's ambience
// cooldown or a stationary observer cannot pin the destroyed area out of GC.
/area/Destroy()
	if(!isnull(SSambience?.client_old_areas))
		var/list/stale_listeners
		for(var/client/listener as anything in SSambience.client_old_areas)
			if(SSambience.client_old_areas[listener] == src)
				LAZYADD(stale_listeners, listener)
		if(stale_listeners)
			SSambience.client_old_areas -= stale_listeners
	if(!isnull(GLOB.player_list))
		for(var/mob/listener_mob as anything in GLOB.player_list)
			if(listener_mob?.ambience_tracked_area == src)
				var/area/current = get_area(listener_mob)
				listener_mob.update_ambience_area(current == src ? null : current)
	return ..()
