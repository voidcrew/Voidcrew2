/// Planet ruin receipts own their marker until create() returns. Only detached
/// anatomy can survive a budget wait. The human, its death and its kit are
/// published together, using the same create/special/equip overrides as a map load.
/obj/effect/mob_spawn/corpse/human
	var/datum/human_spawn_anatomy/prepared_anatomy

/obj/effect/mob_spawn/corpse/human/Destroy()
	QDEL_NULL(prepared_anatomy)
	rd_spawn_budget = null
	return ..()

/obj/effect/mob_spawn/corpse/human/create(mob/mob_possessor, newname)
	if(QDELETED(src) || prepared_anatomy)
		return
	if(!rd_spawn_budget || mob_type != /mob/living/carbon/human)
		return ..()

	prepared_anatomy = new
	try
		if(prepare_corpse(rd_spawn_budget))
			return ..()
	catch(var/exception/error)
		QDEL_NULL(prepared_anatomy)
		throw error
	// The marker was removed or its tile was recycled while the receipt waited.
	if(!QDELETED(src))
		qdel(src)
	return null

/obj/effect/mob_spawn/corpse/human/proc/prepare_corpse(datum/rd_planet_plan/plan)
	var/datum/map_footprint/site = plan.site
	var/obj/structure/overmap/planet/planet = site?.owner
	var/turf/origin = get_turf(src)
	var/atom/marker_loc = loc
	var/area/origin_area = origin?.loc
	var/ready = FALSE
	while(TRUE)
		// Construction, species setup, death and equipping publish together after anatomy is ready.
		plan.check_budget((ready && (plan.recipe_headroom || plan.use_playing_budget())) ? plan.mob_reserve_ms : 0)
		if(QDELETED(src) || QDELETED(plan) || rd_spawn_budget != plan || QDELETED(site) || site != plan.site)
			return FALSE
		if(!istype(planet) || QDELETED(planet) || site.owner != planet || planet.footprint != site || planet.rd_ruin_budget != plan)
			return FALSE
		if(loc != marker_loc || get_turf(src) != origin || origin?.loc != origin_area || !site.contains_turf(origin))
			return FALSE
		if(ready)
			return TRUE
		ready = prepared_anatomy.prepare_step()

/obj/effect/mob_spawn/corpse/human/create_spawn_body()
	if(prepared_anatomy)
		return prepared_anatomy.construct(mob_type, get_turf(src))
	return ..()
