// =============================================================================
// MYCELIAL SOVEREIGN — NON-REPEATING 3-MOVE ROTATION AI CONTROLLER
// =============================================================================

#define BB_SOVEREIGN_SPORE_SURGE "BB_sovereign_spore_surge"
#define BB_SOVEREIGN_BLOOM_NOVA "BB_sovereign_bloom_nova"
#define BB_SOVEREIGN_ROOT_RING "BB_sovereign_root_ring"
#define BB_SOVEREIGN_LAST_ABILITY "BB_sovereign_last_ability"

/datum/ai_controller/basic_controller/mycelial_sovereign
	blackboard = list(
		BB_TARGETING_STRATEGY = /datum/targeting_strategy/basic,
		BB_TARGET_MINIMUM_STAT = HARD_CRIT,
		BB_AGGRO_RANGE = 9,
		BB_SOVEREIGN_LAST_ABILITY = null,
	)
	ai_movement = /datum/ai_movement/basic_avoidance
	idle_behavior = /datum/idle_behavior/idle_random_walk
	planning_subtrees = list(
		/datum/ai_planning_subtree/escape_captivity,
		/datum/ai_planning_subtree/target_retaliate,
		/datum/ai_planning_subtree/simple_find_target,
		/datum/ai_planning_subtree/sovereign_rotation,
		/datum/ai_planning_subtree/attack_obstacle_in_path,
		/datum/ai_planning_subtree/basic_melee_attack_subtree/sovereign,
	)

/datum/ai_controller/basic_controller/mycelial_sovereign/proc/register_kit(
	datum/action/cooldown/spore_surge,
	datum/action/cooldown/bloom_nova,
	datum/action/cooldown/root_ring,
)
	set_blackboard_key(BB_SOVEREIGN_SPORE_SURGE, spore_surge)
	set_blackboard_key(BB_SOVEREIGN_BLOOM_NOVA, bloom_nova)
	set_blackboard_key(BB_SOVEREIGN_ROOT_RING, root_ring)

/datum/ai_planning_subtree/sovereign_rotation
	var/engagement_range = 8

/datum/ai_planning_subtree/sovereign_rotation/SelectBehaviors(datum/ai_controller/controller, seconds_per_tick)
	var/mob/living/basic/mycelial_sovereign/sovereign = controller.pawn
	if(!istype(sovereign))
		return
	if(sovereign.inert)
		return SUBTREE_RETURN_FINISH_PLANNING
	if(sovereign.stat != CONSCIOUS)
		return

	var/atom/quarry = controller.blackboard[BB_BASIC_MOB_CURRENT_TARGET]
	if(QDELETED(quarry))
		return
	if(isliving(quarry))
		var/mob/living/living_quarry = quarry
		if(living_quarry.stat == DEAD)
			return
	if(quarry.z != sovereign.z || get_dist(sovereign, quarry) > engagement_range)
		return

	var/static/list/kit = list(BB_SOVEREIGN_SPORE_SURGE, BB_SOVEREIGN_BLOOM_NOVA, BB_SOVEREIGN_ROOT_RING)
	var/last_used = controller.blackboard[BB_SOVEREIGN_LAST_ABILITY]
	var/list/options = list()
	for(var/ability_key as anything in kit)
		if(ability_key == last_used)
			continue
		var/datum/action/cooldown/ability = controller.blackboard[ability_key]
		if(!ability?.IsAvailable())
			continue
		options += ability_key
	if(!length(options))
		return

	var/chosen_key = pick(options)
	controller.set_blackboard_key(BB_SOVEREIGN_LAST_ABILITY, chosen_key)
	controller.queue_behavior(/datum/ai_behavior/targeted_mob_ability, chosen_key, BB_BASIC_MOB_CURRENT_TARGET)
	return SUBTREE_RETURN_FINISH_PLANNING

/datum/ai_planning_subtree/basic_melee_attack_subtree/sovereign

/datum/ai_planning_subtree/basic_melee_attack_subtree/sovereign/SelectBehaviors(datum/ai_controller/controller, seconds_per_tick)
	var/mob/living/basic/mycelial_sovereign/sovereign = controller.pawn
	if(istype(sovereign) && sovereign.inert)
		return
	return ..()

#undef BB_SOVEREIGN_SPORE_SURGE
#undef BB_SOVEREIGN_BLOOM_NOVA
#undef BB_SOVEREIGN_ROOT_RING
#undef BB_SOVEREIGN_LAST_ABILITY
