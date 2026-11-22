// =============================================================================
// MYCELIAL SOVEREIGN — FIELD OBJECTS, INVERTED BLOOM ZONE & ROOT PILLARS
// =============================================================================

#define SOVEREIGN_SAFE_RADIUS 2
#define SOVEREIGN_LETHAL_RADIUS 14
#define SOVEREIGN_ZONE_DAMAGE 15
#define SOVEREIGN_ZONE_DURATION (4.5 SECONDS)

/// Inverted luminous spore-bloom field: safe within 2 tiles of the epicentre,
/// scorching outside it out to 14 tiles on the same z-level. Shared by both the
/// Sovereign's Bloom Nova ability and the Sovereign's Censer deployable.
/obj/effect/sovereign_bloom_zone
	name = "sovereign bloom"
	desc = "Thick, searing golden-violet spores swirl outward from a calm central eye."
	icon = 'icons/effects/effects.dmi'
	icon_state = "nothing"
	anchored = TRUE
	invisibility = INVISIBILITY_ABSTRACT
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	var/safe_radius = SOVEREIGN_SAFE_RADIUS
	var/lethal_radius = SOVEREIGN_LETHAL_RADIUS
	var/damage_per_second = SOVEREIGN_ZONE_DAMAGE
	var/zone_duration = SOVEREIGN_ZONE_DURATION
	var/datum/weakref/creator_ref
	var/list/allied_factions
	COOLDOWN_DECLARE(warn_cooldown)

/obj/effect/sovereign_bloom_zone/Initialize(mapload, mob/living/creator)
	. = ..()
	if(!isnull(creator))
		creator_ref = WEAKREF(creator)
		if(length(creator.faction))
			allied_factions = creator.faction.Copy() - FACTION_NEUTRAL
	sovereign_paint_zone(src, zone_duration)
	new /obj/effect/temp_visual/circle_wave/sovereign(get_turf(src))
	playsound(src, 'voidcrew/sound/mycelial_abyss/sovereign_bloom.ogg', 80, TRUE)
	START_PROCESSING(SSfastprocess, src)
	QDEL_IN(src, zone_duration)

/obj/effect/sovereign_bloom_zone/Destroy()
	STOP_PROCESSING(SSfastprocess, src)
	creator_ref = null
	allied_factions = null
	return ..()

/obj/effect/sovereign_bloom_zone/process(seconds_per_tick)
	var/turf/epicentre = get_turf(src)
	if(isnull(epicentre))
		return PROCESS_KILL
	var/mob/living/exempt = creator_ref?.resolve()
	for(var/mob/living/victim in range(lethal_radius, epicentre))
		if(victim.z != epicentre.z)
			continue
		if(get_dist(epicentre, victim) <= safe_radius)
			continue
		if(victim == exempt)
			continue
		if(sovereign_shrugs_off_bloom(victim, allied_factions))
			continue
		scorch(victim, seconds_per_tick)

/obj/effect/sovereign_bloom_zone/proc/scorch(mob/living/victim, seconds_per_tick)
	victim.apply_damage(damage_per_second * seconds_per_tick, BURN)
	victim.apply_status_effect(/datum/status_effect/sovereign_spore_snare/mild, 2 SECONDS)
	if(iscarbon(victim) && !is_spore_protected_mob(victim))
		var/mob/living/carbon/carbon_victim = victim
		carbon_victim.reagents?.add_reagent(/datum/reagent/mycelial_spore_haze, 1.5 * seconds_per_tick)
	if(!COOLDOWN_FINISHED(src, warn_cooldown))
		return
	COOLDOWN_START(src, warn_cooldown, 1 SECONDS)
	to_chat(victim, span_userdanger("The boiling spores sear your skin — the air is CLEAR IN THE EYE!"))
	victim.playsound_local(get_turf(victim), 'voidcrew/sound/mycelial_abyss/blister_pop.ogg', 35, TRUE)

/// Paints the Bloom Nova safe inner disc and outer warning ring identically for
/// the boss telegraph, the Censer arming window, and the live field.
/proc/sovereign_paint_zone(atom/epicentre, duration)
	var/turf/centre = get_turf(epicentre)
	if(isnull(centre) || duration <= 0)
		return
	for(var/turf/marked as anything in RANGE_TURFS(SOVEREIGN_SAFE_RADIUS + 1, centre))
		if(get_dist(centre, marked) <= SOVEREIGN_SAFE_RADIUS)
			new /obj/effect/temp_visual/sovereign_zone/safe(marked, duration)
		else
			new /obj/effect/temp_visual/sovereign_zone/lethal(marked, duration)

/// Shared immunity rule for Bloom Nova and Spore Surge: native mycelial boss/cloak
/// bearers (TRAIT_SOVEREIGN_BLOOM_IMMUNE) and non-neutral allied factions shrug it off.
/proc/sovereign_shrugs_off_bloom(mob/living/victim, list/allied_factions)
	if(QDELETED(victim) || victim.stat == DEAD)
		return TRUE
	if(HAS_TRAIT(victim, TRAIT_SOVEREIGN_BLOOM_IMMUNE))
		return TRUE
	if(length(allied_factions) && length(victim.faction) && length(victim.faction & allied_factions))
		return TRUE
	return FALSE

// -----------------------------------------------------------------------------
// MYCELIAL ROOT PILLAR (destructible, self-withering arena obstacle)
// -----------------------------------------------------------------------------

/obj/structure/sovereign_root_pillar
	name = "obsidian root pillar"
	desc = "A thick gnarled spire of violet-veined root forced up through the floor."
	icon = 'voidcrew/icons/obj/mycelial_abyss/sovereign.dmi'
	icon_state = "root_pillar"
	density = TRUE
	opacity = TRUE
	anchored = TRUE
	max_integrity = 75
	can_atmos_pass = ATMOS_PASS_DENSITY
	var/wither_time = 18 SECONDS
	var/impact_damage = 14

/obj/structure/sovereign_root_pillar/Initialize(mapload)
	. = ..()
	playsound(src, 'voidcrew/sound/mycelial_abyss/sovereign_roots.ogg', 50, TRUE)
	for(var/mob/living/caught in loc)
		crush(caught)
	QDEL_IN(src, wither_time)

/obj/structure/sovereign_root_pillar/Destroy()
	var/turf/here = get_turf(src)
	if(here)
		playsound(here, 'sound/effects/woodhit.ogg', 55, TRUE)
		new /obj/effect/temp_visual/sovereign_shatter(here)
	return ..()

/obj/structure/sovereign_root_pillar/proc/crush(mob/living/caught)
	if(istype(caught, /mob/living/basic/mycelial_sovereign))
		return
	caught.apply_damage(impact_damage, BRUTE, spread_damage = TRUE)
	to_chat(caught, span_userdanger("[src] erupts straight up beneath your feet!"))
	var/list/escape_turfs = list()
	for(var/turf/open/candidate in orange(1, src))
		if(!isopenspaceturf(candidate) && !candidate.is_blocked_turf(exclude_mobs = TRUE))
			escape_turfs += candidate
	if(!length(escape_turfs))
		return
	caught.safe_throw_at(pick(escape_turfs), 1, 1, force = MOVE_FORCE_STRONG)

/obj/structure/sovereign_root_pillar/CanAllowThrough(atom/movable/mover, border_dir)
	. = ..()
	if(istype(mover, /mob/living/basic/mycelial_sovereign))
		return TRUE

/obj/structure/sovereign_root_pillar/CanAStarPass(to_dir, datum/can_pass_info/pass_info)
	if(istype(pass_info?.requester_ref?.resolve(), /mob/living/basic/mycelial_sovereign))
		return TRUE
	return ..()

// -----------------------------------------------------------------------------
// SPORE SURGE RESIDUE PATCH
// -----------------------------------------------------------------------------

/obj/effect/sovereign_spore_patch
	name = "luminous spore mat"
	desc = "Sticky glowing fungal filaments clinging across the floor."
	icon = 'voidcrew/icons/obj/mycelial_abyss/sovereign.dmi'
	icon_state = "spore_patch"
	alpha = 210
	layer = BELOW_MOB_LAYER
	plane = GAME_PLANE
	anchored = TRUE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	var/residue_duration = 7 SECONDS
	var/decay_timer

/obj/effect/sovereign_spore_patch/Initialize(mapload)
	. = ..()
	for(var/obj/effect/sovereign_spore_patch/existing in loc)
		if(existing == src)
			continue
		existing.reset_decay()
		return INITIALIZE_HINT_QDEL

	var/static/list/loc_connections = list(
		COMSIG_ATOM_ENTERED = PROC_REF(on_entered),
	)
	AddElement(/datum/element/connect_loc, loc_connections)
	reset_decay()
	for(var/mob/living/standing in loc)
		snare(standing)

/obj/effect/sovereign_spore_patch/Destroy()
	decay_timer = null
	return ..()

/obj/effect/sovereign_spore_patch/proc/reset_decay()
	if(decay_timer)
		deltimer(decay_timer)
	decay_timer = QDEL_IN_STOPPABLE(src, residue_duration)

/obj/effect/sovereign_spore_patch/proc/on_entered(datum/source, atom/movable/arrived)
	SIGNAL_HANDLER
	if(isliving(arrived))
		snare(arrived)

/obj/effect/sovereign_spore_patch/proc/snare(mob/living/walker)
	if(sovereign_shrugs_off_bloom(walker))
		return
	walker.apply_status_effect(/datum/status_effect/sovereign_spore_snare/mild)

// -----------------------------------------------------------------------------
// TELEGRAPHS & VISUAL FLOURISHES
// -----------------------------------------------------------------------------

/obj/effect/temp_visual/sovereign_zone
	icon = 'icons/mob/telegraphing/telegraph.dmi'
	icon_state = "blank_semi_transparent"
	layer = BELOW_MOB_LAYER
	plane = GAME_PLANE
	randomdir = FALSE
	duration = 2.4 SECONDS

/obj/effect/temp_visual/sovereign_zone/Initialize(mapload, new_duration)
	if(new_duration)
		duration = new_duration
	return ..()

/obj/effect/temp_visual/sovereign_zone/safe
	color = "#78F4E2"

/obj/effect/temp_visual/sovereign_zone/lethal
	color = "#E4528A"

/obj/effect/temp_visual/sovereign_cone_telegraph
	icon = 'icons/mob/telegraphing/telegraph_holographic.dmi'
	icon_state = "target_box"
	color = "#D682FF"
	layer = BELOW_MOB_LAYER
	plane = GAME_PLANE
	randomdir = FALSE
	duration = 1.2 SECONDS

/obj/effect/temp_visual/sovereign_cone_telegraph/Initialize(mapload, new_duration)
	if(new_duration)
		duration = new_duration
	return ..()

/obj/effect/temp_visual/circle_wave/sovereign
	color = "#78F4E2"
	duration = 1 SECONDS
	amount_to_scale = 6

/obj/effect/temp_visual/shadow_telegraph/sovereign
	color = "#C878FF"

/obj/effect/temp_visual/shadow_telegraph/sovereign/Initialize(mapload, new_duration)
	if(new_duration)
		duration = new_duration
	return ..()

/obj/effect/temp_visual/sovereign_shatter
	icon = 'icons/effects/effects.dmi'
	icon_state = "blueshatter"
	color = "#C878FF"
	randomdir = FALSE
	duration = 0.55 SECONDS

#undef SOVEREIGN_SAFE_RADIUS
#undef SOVEREIGN_LETHAL_RADIUS
#undef SOVEREIGN_ZONE_DAMAGE
#undef SOVEREIGN_ZONE_DURATION
