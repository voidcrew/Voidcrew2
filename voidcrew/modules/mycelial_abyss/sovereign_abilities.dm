// =============================================================================
// MYCELIAL SOVEREIGN — 3-MOVE TELEGRAPHED BOSS KIT & STATUS EFFECTS
// =============================================================================

// -----------------------------------------------------------------------------
// 1. SPORE SURGE CONE (5-tile 3-ray cone; doubles at 45° offset in Phase 2)
// -----------------------------------------------------------------------------

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge
	name = "Spore Surge"
	desc = "Release a five-tile cone of searing spores. Deals 18 burn and slows anything caught in it for 3.5 seconds."
	button_icon = 'voidcrew/icons/mob/actions/mycelial_abyss.dmi'
	button_icon_state = "spore_surge"
	fire_sound = 'voidcrew/sound/mycelial_abyss/blister_pop.ogg'
	cooldown_time = 12 SECONDS
	fire_range = 5
	fire_damage = 18
	fire_delay = 0.8 DECISECONDS
	forecast_delay = 1.2 SECONDS
	var/list/cone_angles = list(-30, 0, 30)
	var/snare_duration = 3.5 SECONDS
	var/bloom_nova_lockout = 6 SECONDS
	var/second_cone_offset = 45
	var/second_cone_delay = 0.8 SECONDS
	var/list/cone_hit_list

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/Activate(atom/target_atom)
	var/mob/living/basic/mycelial_sovereign/sovereign = owner
	if(istype(sovereign) && sovereign.inert)
		return FALSE
	return ..()

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/attack_sequence(atom/target)
	. = ..()
	var/mob/living/basic/mycelial_sovereign/sovereign = owner
	if(istype(sovereign))
		COOLDOWN_START(sovereign, spore_surge_lockout, bloom_nova_lockout)
	announce_windup()
	telegraph_cone(target_turf)

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/proc/announce_windup()
	owner.visible_message(span_danger("[owner] flares [owner.p_their()] glowing gills as caustic spores gather!"))

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/proc/telegraph_cone(turf/aim_at)
	if(isnull(aim_at) || QDELETED(owner))
		return
	var/turf/mouth = get_turf(owner)
	var/list/painted = list()
	for(var/offset in cone_angles)
		var/turf/edge = get_ranged_target_turf_direct(owner, aim_at, fire_range, offset)
		if(isnull(edge))
			continue
		for(var/turf/step_turf as anything in get_line(owner, edge))
			if(step_turf == mouth)
				continue
			if(step_turf.is_blocked_turf(exclude_mobs = TRUE))
				break
			painted |= step_turf
	for(var/turf/marked as anything in painted)
		new /obj/effect/temp_visual/sovereign_cone_telegraph(marked, forecast_delay)

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/breath_attack()
	var/turf/aim_at = target_turf
	target_turf = null
	if(isnull(aim_at))
		return
	breathe_cone(aim_at, 0)
	var/mob/living/basic/mycelial_sovereign/sovereign = owner
	if(istype(sovereign) && sovereign.bloomed)
		addtimer(CALLBACK(src, PROC_REF(breathe_cone), aim_at, second_cone_offset), second_cone_delay)

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/proc/breathe_cone(turf/aim_at, extra_offset = 0)
	if(QDELETED(owner) || owner.stat == DEAD || isnull(aim_at))
		return
	cone_hit_list = list(owner)
	owner.face_atom(aim_at)
	playsound(owner.loc, fire_sound, 150, TRUE)
	for(var/offset in cone_angles)
		fire_line(aim_at, offset + extra_offset)

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/progressive_fire_line(list/burn_turfs)
	if(QDELETED(owner) || owner.stat == DEAD)
		return
	var/list/hit_list = cone_hit_list || list(owner)
	for(var/turf/burning as anything in burn_turfs)
		if(burning.is_blocked_turf(exclude_mobs = TRUE))
			return
		burn_turf(burning, hit_list, owner)
		sleep(fire_delay)

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/burn_turf(turf/fire_turf, list/hit_list, mob/living/source)
	for(var/mob/living/victim in fire_turf.contents)
		if(victim in hit_list)
			continue
		hit_list |= victim
		on_burn_mob(victim, source)

	for(var/obj/vehicle/sealed/mecha/robotron in fire_turf.contents)
		if(robotron in hit_list)
			continue
		hit_list |= robotron
		robotron.take_damage(mech_damage, BURN, ACID)

	if(isopenturf(fire_turf) && !isopenspaceturf(fire_turf))
		new /obj/effect/sovereign_spore_patch(fire_turf)
	return null

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/on_burn_mob(mob/living/victim, mob/living/source)
	if(sovereign_shrugs_off_bloom(victim, spared_factions()))
		return
	victim.apply_damage(fire_damage, BURN, spread_damage = TRUE)
	victim.apply_status_effect(/datum/status_effect/sovereign_spore_snare, snare_duration)
	if(iscarbon(victim) && !is_spore_protected_mob(victim))
		var/mob/living/carbon/carbon_victim = victim
		carbon_victim.reagents?.add_reagent(/datum/reagent/mycelial_spore_haze, 3)
	to_chat(victim, span_userdanger("[source]'s spore surge sears across you and gums up your stride!"))

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/proc/spared_factions()
	var/mob/living/caster = owner
	if(!isliving(caster) || !length(caster.faction))
		return null
	return caster.faction - FACTION_NEUTRAL

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/Destroy()
	cone_hit_list = null
	return ..()

// -----------------------------------------------------------------------------
// 2. SOVEREIGN BLOOM NOVA (Inverted safe eye: safe within 2 tiles, lethal outside)
// -----------------------------------------------------------------------------

/datum/action/cooldown/mob_cooldown/sovereign_bloom_nova
	name = "Sovereign Bloom"
	desc = "Root in place and flood everything more than two tiles away in searing spores for 4.5 seconds. You cannot move, attack, or cast while it runs."
	button_icon = 'voidcrew/icons/mob/actions/mycelial_abyss.dmi'
	button_icon_state = "bloom_nova"
	cooldown_time = 34 SECONDS
	click_to_activate = FALSE
	shared_cooldown = NONE
	var/telegraph_time = 2.4 SECONDS
	var/recovery_time = 1.5 SECONDS

/datum/action/cooldown/mob_cooldown/sovereign_bloom_nova/IsAvailable(feedback = FALSE)
	. = ..()
	if(!.)
		return FALSE
	var/mob/living/basic/mycelial_sovereign/sovereign = owner
	if(!istype(sovereign))
		return TRUE
	if(sovereign.inert)
		return FALSE
	return COOLDOWN_FINISHED(sovereign, spore_surge_lockout)

/datum/action/cooldown/mob_cooldown/sovereign_bloom_nova/Activate(atom/target)
	if(!isliving(owner))
		return FALSE
	StartCooldown()
	var/mob/living/caster = owner
	caster.visible_message(
		span_boldwarning("[caster] roots deep and ROARS — searing spores boil outward everywhere beyond [caster.p_their()] crown!"),
		span_boldwarning("You root yourself and unleash the bloom."),
	)
	playsound(caster, 'voidcrew/sound/mycelial_abyss/sovereign_roar.ogg', 100, TRUE)
	caster.Shake(pixelshiftx = 1, pixelshifty = 1, duration = telegraph_time)
	sovereign_paint_zone(caster, telegraph_time)
	set_caster_inert(TRUE)
	addtimer(CALLBACK(src, PROC_REF(bloom)), telegraph_time)
	return TRUE

/datum/action/cooldown/mob_cooldown/sovereign_bloom_nova/proc/bloom()
	var/mob/living/caster = owner
	if(QDELETED(caster) || caster.stat == DEAD)
		set_caster_inert(FALSE)
		return
	var/obj/effect/sovereign_bloom_zone/field = new(get_turf(caster), caster)
	addtimer(CALLBACK(src, PROC_REF(recover)), field.zone_duration)

/datum/action/cooldown/mob_cooldown/sovereign_bloom_nova/proc/recover()
	var/mob/living/caster = owner
	if(!QDELETED(caster) && caster.stat != DEAD)
		caster.visible_message(span_boldwarning("[caster]'s gills droop, spent and wide open!"))
		caster.Shake(pixelshiftx = 2, pixelshifty = 0, duration = recovery_time)
	addtimer(CALLBACK(src, PROC_REF(release)), recovery_time)

/datum/action/cooldown/mob_cooldown/sovereign_bloom_nova/proc/release()
	set_caster_inert(FALSE)

/datum/action/cooldown/mob_cooldown/sovereign_bloom_nova/proc/set_caster_inert(planted)
	var/mob/living/basic/mycelial_sovereign/sovereign = owner
	if(!istype(sovereign))
		return
	sovereign.set_inert(planted)

// -----------------------------------------------------------------------------
// 3. MYCELIAL ROOT RING (Gapped destructible ring at radius 3..4; chains in Phase 2)
// -----------------------------------------------------------------------------

/datum/action/cooldown/mob_cooldown/sovereign_root_ring
	name = "Root Ring"
	desc = "Erupt a gapped ring of obsidian root pillars three to four tiles out. They block movement and sight for 18 seconds."
	button_icon = 'voidcrew/icons/mob/actions/mycelial_abyss.dmi'
	button_icon_state = "root_ring"
	cooldown_time = 20 SECONDS
	click_to_activate = FALSE
	shared_cooldown = NONE
	var/telegraph_time = 1.4 SECONDS
	var/inner_radius = 3
	var/outer_radius = 4
	var/min_pillars = 6
	var/max_pillars = 9

/datum/action/cooldown/mob_cooldown/sovereign_root_ring/IsAvailable(feedback = FALSE)
	. = ..()
	if(!.)
		return FALSE
	var/mob/living/basic/mycelial_sovereign/sovereign = owner
	return !istype(sovereign) || !sovereign.inert

/datum/action/cooldown/mob_cooldown/sovereign_root_ring/Activate(atom/target)
	if(!isliving(owner))
		return FALSE
	var/list/landing_zone = pick_landing_turfs()
	if(!length(landing_zone))
		return FALSE
	StartCooldown()
	owner.visible_message(span_boldwarning("The floor groans as massive roots buckle toward the surface!"))
	playsound(owner, 'voidcrew/sound/mycelial_abyss/sovereign_roots.ogg', 85, TRUE)
	for(var/turf/marked as anything in landing_zone)
		new /obj/effect/temp_visual/shadow_telegraph/sovereign(marked, telegraph_time)
	addtimer(CALLBACK(src, PROC_REF(erupt), landing_zone), telegraph_time)
	return TRUE

/datum/action/cooldown/mob_cooldown/sovereign_root_ring/proc/pick_landing_turfs()
	var/turf/centre = get_turf(owner)
	if(isnull(centre))
		return list()
	var/list/candidates = list()
	for(var/turf/open/candidate in RANGE_TURFS(outer_radius, centre))
		var/distance = get_dist(centre, candidate)
		if(distance < inner_radius || distance > outer_radius)
			continue
		if(isopenspaceturf(candidate) || istype(candidate, /turf/open/water))
			continue
		if(candidate.is_blocked_turf(exclude_mobs = TRUE))
			continue
		candidates += candidate
	if(!length(candidates))
		return list()
	candidates = shuffle(candidates)
	var/wanted = min(rand(min_pillars, max_pillars), length(candidates))
	return candidates.Copy(1, wanted + 1)

/datum/action/cooldown/mob_cooldown/sovereign_root_ring/proc/erupt(list/landing_zone)
	if(QDELETED(owner))
		return
	playsound(owner, 'voidcrew/sound/mycelial_abyss/sovereign_roots.ogg', 95, TRUE)
	for(var/turf/landing as anything in landing_zone)
		if(QDELETED(landing) || isopenspaceturf(landing) || landing.is_blocked_turf(exclude_mobs = TRUE))
			continue
		new /obj/structure/sovereign_root_pillar(landing)
	var/mob/living/basic/mycelial_sovereign/sovereign = owner
	if(istype(sovereign))
		sovereign.on_root_ring_landed()

// -----------------------------------------------------------------------------
// SPORE SNARE STATUS EFFECT
// -----------------------------------------------------------------------------

/datum/status_effect/sovereign_spore_snare
	id = "sovereign_spore_snare"
	duration = 3.5 SECONDS
	tick_interval = STATUS_EFFECT_NO_TICK
	status_type = STATUS_EFFECT_REFRESH
	alert_type = /atom/movable/screen/alert/status_effect/sovereign_spore_snare
	var/slowdown_type = /datum/movespeed_modifier/sovereign_spore_snare

/datum/status_effect/sovereign_spore_snare/on_creation(mob/living/new_owner, set_duration)
	if(isnum(set_duration))
		duration = set_duration
	return ..()

/datum/status_effect/sovereign_spore_snare/on_apply()
	owner.add_movespeed_modifier(slowdown_type)
	return TRUE

/datum/status_effect/sovereign_spore_snare/on_remove()
	owner.remove_movespeed_modifier(slowdown_type)
	return ..()

/datum/status_effect/sovereign_spore_snare/mild
	id = "sovereign_spore_snare_mild"
	duration = 2.5 SECONDS
	alert_type = /atom/movable/screen/alert/status_effect/sovereign_spore_snare/mild
	slowdown_type = /datum/movespeed_modifier/sovereign_spore_snare/mild

/atom/movable/screen/alert/status_effect/sovereign_spore_snare
	name = "Spore-Snared"
	desc = "Thick glowing fungal filaments cling to your legs, dragging your stride."
	icon_state = "tox"

/atom/movable/screen/alert/status_effect/sovereign_spore_snare/mild
	name = "Spore-Clogged"
	desc = "Sticky mycelial residue slows your footing."
	icon_state = "tox"

/datum/movespeed_modifier/sovereign_spore_snare
	multiplicative_slowdown = 2.2

/datum/movespeed_modifier/sovereign_spore_snare/mild
	multiplicative_slowdown = 0.65
