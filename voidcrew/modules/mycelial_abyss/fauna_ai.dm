// =============================================================================
// MYCELIAL ABYSS FAUNA — BESPOKE AI CONTROLLERS, PROJECTILES & TELEGRAPH ABILITIES
// =============================================================================

/// Acidic bioluminescent spore glob spat by airborne Blight-Spitters (parriable).
/obj/projectile/mycelial_blight_glob
	name = "blight spore glob"
	icon = 'voidcrew/icons/effects/mycelial_abyss/fauna_fx.dmi'
	icon_state = "blight_glob"
	damage = 12
	damage_type = BURN
	armor_flag = ACID
	speed = 1.15
	range = 8
	light_range = 2
	light_power = 0.7
	light_color = "#8CF472"

/obj/projectile/mycelial_blight_glob/Initialize(mapload)
	. = ..()
	AddComponent(/datum/component/parriable_projectile)

/obj/projectile/mycelial_blight_glob/on_hit(atom/target, blocked = 0, pierce_hit)
	. = ..()
	if(!isliving(target) || blocked >= 100)
		return
	var/mob/living/victim = target
	if(iscarbon(victim))
		var/mob/living/carbon/carbon_victim = victim
		carbon_victim.reagents?.add_reagent(/datum/reagent/mycelial_digestive_ichor, 3)

/// Telegraph warning rune on the target turf of a Root-Stalker's pounce lunge.
/obj/effect/temp_visual/mycelial_lunge_mark
	name = "lunge warning"
	icon = 'voidcrew/icons/effects/mycelial_abyss/fauna_fx.dmi'
	icon_state = "lunge_mark"
	plane = FLOOR_PLANE
	layer = ABOVE_OPEN_TURF_LAYER
	duration = 0.7 SECONDS
	light_range = 2
	light_power = 0.75
	light_color = "#FF9E58"

/// Telegraph warning rune on the destination turf of an Abyssal Weaver's phase-blink ambush.
/obj/effect/temp_visual/mycelial_weaver_mark
	name = "phase-blink distortion"
	icon = 'voidcrew/icons/effects/mycelial_abyss/fauna_fx.dmi'
	icon_state = "weaver_blink_mark"
	plane = FLOOR_PLANE
	layer = ABOVE_OPEN_TURF_LAYER
	duration = 0.95 SECONDS
	light_range = 3
	light_power = 1.0
	light_color = "#E47CFF"

// -----------------------------------------------------------------------------
// ROOT-STALKER TELEGRAPHED AMBUSH POUNCE LUNGE
// -----------------------------------------------------------------------------

/datum/action/cooldown/mob_cooldown/root_stalker_lunge
	name = "Root Pounce"
	desc = "Coil back and lunge at nearby prey."
	button_icon = 'voidcrew/icons/mob/mycelial_abyss/fauna.dmi'
	button_icon_state = "root_stalker_lunge"
	click_to_activate = TRUE
	cooldown_time = 9 SECONDS
	melee_cooldown_time = 0
	shared_cooldown = NONE
	var/min_range = 2
	var/max_range = 4
	var/windup_time = 0.7 SECONDS

/datum/action/cooldown/mob_cooldown/root_stalker_lunge/PreActivate(atom/target)
	if(!owner || owner.stat != CONSCIOUS)
		return FALSE
	var/turf/target_turf = get_turf(target)
	if(!target_turf || target_turf.z != owner.z)
		return FALSE
	var/dist = get_dist(owner, target_turf)
	if(dist < min_range || dist > max_range)
		return FALSE
	if(!can_see(owner, target_turf, max_range))
		return FALSE
	return ..()

/datum/action/cooldown/mob_cooldown/root_stalker_lunge/Activate(atom/target)
	var/turf/target_turf = get_turf(target)
	if(!target_turf)
		return FALSE
	var/mob/living/basic/mycelial/root_stalker/stalker = owner
	if(istype(stalker))
		stalker.unburrow()
		stalker.icon_state = "root_stalker_lunge"
		stalker.update_appearance(UPDATE_OVERLAYS)
	owner.face_atom(target_turf)
	owner.visible_message(span_danger("[owner] coils low in the roots, ready to pounce!"))
	playsound(owner, 'voidcrew/sound/mycelial_abyss/stalker_lunge.ogg', 75, TRUE)
	new /obj/effect/temp_visual/mycelial_lunge_mark(target_turf)
	StartCooldown()
	addtimer(CALLBACK(src, PROC_REF(execute_lunge), target_turf), windup_time)
	return TRUE

/datum/action/cooldown/mob_cooldown/root_stalker_lunge/proc/execute_lunge(turf/dest_turf)
	if(QDELETED(owner) || owner.stat != CONSCIOUS || !dest_turf || dest_turf.z != owner.z)
		return
	var/mob/living/basic/mycelial/root_stalker/stalker = owner
	if(istype(stalker))
		stalker.icon_state = stalker.icon_living
		stalker.update_appearance(UPDATE_OVERLAYS)
	// Step rapidly along unobstructed ground toward dest_turf (never crosses walls or openspace chasms!)
	for(var/step_i in 1 to 3)
		if(get_turf(owner) == dest_turf)
			break
		var/turf/next_t = get_step_towards(owner, dest_turf)
		if(!next_t || next_t.density || isopenspaceturf(next_t) || istype(next_t, /turf/open/water))
			break
		if(!owner.Move(next_t))
			break
	// Strike hostiles still standing on or adjacent to the impact point
	var/turf/landed = get_turf(owner)
	if(!landed)
		return
	for(var/mob/living/prey in range(1, landed))
		if(prey == owner || prey.stat == DEAD || owner.faction_check_atom(prey))
			continue
		if(get_dist(prey, dest_turf) <= 1)
			prey.apply_damage(18, BRUTE)
			prey.Knockdown(1 SECONDS)
			prey.visible_message(
				span_danger("[owner] slams into [prey] with a heavy root lunge!"),
				span_userdanger("[owner] slams into you, knocking you off balance!"),
			)
			break

// -----------------------------------------------------------------------------
// ABYSSAL WEAVER TELEGRAPHED PHASE-BLINK AMBUSH (strict same-z LOS guard)
// -----------------------------------------------------------------------------

/datum/action/cooldown/mob_cooldown/weaver_blink_strike
	name = "Phase-Blink Ambush"
	desc = "Warp across clear cavern ground to ambush distant prey."
	button_icon = 'voidcrew/icons/mob/mycelial_abyss/fauna.dmi'
	button_icon_state = "abyssal_weaver_telegraph"
	click_to_activate = TRUE
	cooldown_time = 11 SECONDS
	melee_cooldown_time = 0
	shared_cooldown = NONE
	var/min_range = 2
	var/max_range = 6
	var/telegraph_time = 0.95 SECONDS

/datum/action/cooldown/mob_cooldown/weaver_blink_strike/proc/pick_blink_turf(atom/target)
	if(!owner || !target)
		return null
	var/turf/target_turf = get_turf(target)
	if(!target_turf || target_turf.z != owner.z)
		return null
	if(!can_see(owner, target_turf, max_range))
		return null
	var/list/candidates = list()
	for(var/dir in GLOB.cardinals)
		var/turf/cand = get_step(target_turf, dir)
		if(!cand || cand.density || !isopenturf(cand) || isopenspaceturf(cand) || istype(cand, /turf/open/water))
			continue
		// Never blink into a docked ship hull or through walls lacking line of sight!
		if(istype(get_area(cand), /area/shuttle))
			continue
		if(!can_see(owner, cand, max_range + 1))
			continue
		var/blocked = FALSE
		for(var/atom/movable/obstacle in cand)
			if(obstacle.density && obstacle != owner)
				blocked = TRUE
				break
		if(!blocked)
			candidates += cand
	return length(candidates) ? pick(candidates) : null

/datum/action/cooldown/mob_cooldown/weaver_blink_strike/PreActivate(atom/target)
	if(!owner || owner.stat != CONSCIOUS)
		return FALSE
	var/dist = get_dist(owner, target)
	if(dist < min_range || dist > max_range)
		return FALSE
	return !isnull(pick_blink_turf(target)) && ..()

/datum/action/cooldown/mob_cooldown/weaver_blink_strike/Activate(atom/target)
	var/turf/dest = pick_blink_turf(target)
	if(!dest)
		return FALSE
	owner.face_atom(dest)
	owner.icon_state = "abyssal_weaver_telegraph"
	owner.update_appearance(UPDATE_OVERLAYS)
	owner.visible_message(span_danger("[owner] rears back as violet static crackles across the cavern floor!"))
	playsound(owner, 'voidcrew/sound/mycelial_abyss/weaver_blink_telegraph.ogg', 80, TRUE)
	new /obj/effect/temp_visual/mycelial_weaver_mark(dest)
	StartCooldown()
	addtimer(CALLBACK(src, PROC_REF(complete_blink), dest), telegraph_time)
	return TRUE

/datum/action/cooldown/mob_cooldown/weaver_blink_strike/proc/complete_blink(turf/dest)
	if(QDELETED(owner) || owner.stat != CONSCIOUS)
		return
	var/mob/living/basic/mycelial/weaver = owner
	weaver.icon_state = weaver.icon_living
	weaver.update_appearance(UPDATE_OVERLAYS)
	if(!dest || dest.z != owner.z || dest.density || !isopenturf(dest) || isopenspaceturf(dest) || istype(get_area(dest), /area/shuttle))
		return
	owner.forceMove(dest)
	playsound(dest, 'sound/effects/magic/blink.ogg', 65, TRUE)
	for(var/mob/living/prey in range(1, dest))
		if(prey == owner || prey.stat == DEAD || owner.faction_check_atom(prey))
			continue
		prey.apply_damage(22, BRUTE)
		if(iscarbon(prey))
			var/mob/living/carbon/carbon_prey = prey
			carbon_prey.reagents?.add_reagent(/datum/reagent/mycelial_spore_haze, 4)
		prey.visible_message(
			span_danger("[owner] snaps out of the air and slashes [prey]!"),
			span_userdanger("[owner] blinks beside you and rakes you with glowing fangs!"),
		)
		break

// -----------------------------------------------------------------------------
// AI CONTROLLERS (5 ecological niches)
// -----------------------------------------------------------------------------

/datum/ai_controller/basic_controller/mycelial_moth
	blackboard = list(
		BB_TARGETING_STRATEGY = /datum/targeting_strategy/basic,
	)
	ai_movement = /datum/ai_movement/basic_avoidance
	idle_behavior = /datum/idle_behavior/idle_random_walk
	ai_traits = PASSIVE_AI_FLAGS
	planning_subtrees = list(
		/datum/ai_planning_subtree/target_retaliate,
		/datum/ai_planning_subtree/flee_target,
	)

/datum/ai_controller/basic_controller/mycelial_beetle
	blackboard = list(
		BB_TARGETING_STRATEGY = /datum/targeting_strategy/basic,
	)
	ai_movement = /datum/ai_movement/basic_avoidance
	idle_behavior = /datum/idle_behavior/idle_random_walk
	ai_traits = PASSIVE_AI_FLAGS
	planning_subtrees = list(
		/datum/ai_planning_subtree/target_retaliate,
		/datum/ai_planning_subtree/flee_target,
	)

/datum/ai_controller/basic_controller/mycelial_stalker
	blackboard = list(
		BB_TARGETING_STRATEGY = /datum/targeting_strategy/basic,
		BB_AGGRO_RANGE = 5,
	)
	ai_movement = /datum/ai_movement/basic_avoidance
	idle_behavior = /datum/idle_behavior/idle_random_walk
	planning_subtrees = list(
		/datum/ai_planning_subtree/escape_captivity,
		/datum/ai_planning_subtree/target_retaliate/check_faction,
		/datum/ai_planning_subtree/simple_find_target,
		/datum/ai_planning_subtree/targeted_mob_ability,
		/datum/ai_planning_subtree/attack_obstacle_in_path,
		/datum/ai_planning_subtree/basic_melee_attack_subtree,
	)

/datum/ai_controller/basic_controller/mycelial_spitter
	blackboard = list(
		BB_TARGETING_STRATEGY = /datum/targeting_strategy/basic,
		BB_AGGRO_RANGE = 7,
	)
	ai_movement = /datum/ai_movement/basic_avoidance
	idle_behavior = /datum/idle_behavior/idle_random_walk
	planning_subtrees = list(
		/datum/ai_planning_subtree/escape_captivity,
		/datum/ai_planning_subtree/target_retaliate/check_faction,
		/datum/ai_planning_subtree/simple_find_target,
		/datum/ai_planning_subtree/maintain_distance,
		/datum/ai_planning_subtree/ranged_skirmish,
	)

/datum/ai_controller/basic_controller/mycelial_weaver
	blackboard = list(
		BB_TARGETING_STRATEGY = /datum/targeting_strategy/basic,
		BB_AGGRO_RANGE = 7,
	)
	ai_movement = /datum/ai_movement/basic_avoidance
	idle_behavior = /datum/idle_behavior/idle_random_walk
	planning_subtrees = list(
		/datum/ai_planning_subtree/escape_captivity,
		/datum/ai_planning_subtree/target_retaliate/check_faction,
		/datum/ai_planning_subtree/simple_find_target,
		/datum/ai_planning_subtree/targeted_mob_ability,
		/datum/ai_planning_subtree/attack_obstacle_in_path,
		/datum/ai_planning_subtree/basic_melee_attack_subtree,
	)
