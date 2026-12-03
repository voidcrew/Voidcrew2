// =============================================================================
// THE MYCELIAL SOVEREIGN — 64x64 TWO-PHASE APEX BOSS (/mob/living/basic)
// Deliberately NOT /mob/living/basic/boss and NOT megafauna, matching the
// scaled-down planet apex tier alongside the Hoarfrost Matriarch.
// =============================================================================

#define SOVEREIGN_BLOOM_FILTER "sovereign_full_bloom"

/mob/living/basic/mycelial_sovereign
	name = "mycelial sovereign"
	desc = "A towering fungal matriarch crowned in glowing crystal spires, wrapped in heavy coral folds with blazing golden gills beneath her cap."
	icon = 'voidcrew/icons/mob/mycelial_abyss/sovereign.dmi'
	icon_state = "mycelial_sovereign"
	icon_living = "mycelial_sovereign"
	icon_dead = "mycelial_sovereign_dead"
	pixel_x = -16
	base_pixel_x = -16
	mouse_opacity = MOUSE_OPACITY_ICON

	maxHealth = 850
	health = 850
	melee_damage_lower = 24
	melee_damage_upper = 29
	armour_penetration = 20
	obj_damage = 60
	damage_coeff = list(BRUTE = 1, BURN = 1.15, TOX = 0.25, STAMINA = 0, OXY = 1)

	speed = 3
	combat_mode = TRUE
	status_flags = NONE
	mob_size = MOB_SIZE_LARGE
	sentience_type = SENTIENCE_BOSS
	mob_biotypes = MOB_ORGANIC | MOB_BEAST | MOB_MINING
	faction = list(FACTION_MINING)
	environment_smash = ENVIRONMENT_SMASH_WALLS
	move_force = MOVE_FORCE_VERY_STRONG
	move_resist = MOVE_FORCE_VERY_STRONG
	pull_force = MOVE_FORCE_VERY_STRONG

	unsuitable_atmos_damage = 0
	minimum_survivable_temperature = 0
	maximum_survivable_temperature = INFINITY
	light_range = 4
	light_power = 0.85
	light_color = "#7CECE0"

	speak_emote = list("resonates")
	attack_verb_continuous = "cleaves"
	attack_verb_simple = "cleave"
	attack_sound = 'sound/items/weapons/punch1.ogg'
	attack_vis_effect = ATTACK_EFFECT_CLAW
	death_message = "collapses in a shower of dimming golden spores."
	death_sound = 'voidcrew/sound/mycelial_abyss/sovereign_death.ogg'

	butcher_results = list(
		/obj/item/stack/sheet/bone = 6,
		/obj/item/stack/sheet/sinew = 4,
	)

	ai_controller = /datum/ai_controller/basic_controller/mycelial_sovereign

	var/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/spore_surge
	var/datum/action/cooldown/mob_cooldown/sovereign_bloom_nova/bloom_nova
	var/datum/action/cooldown/mob_cooldown/sovereign_root_ring/root_ring

	/// TRUE once Phase 2 (Full Bloom) triggers at <= 50% HP. One-way.
	var/bloomed = FALSE
	var/bloom_threshold = 0.5
	var/bloom_cooldown_scale = 0.75

	/// TRUE while planted for Sovereign Bloom Nova: no movement, melee, or casts.
	var/inert = FALSE

	/// Blocks Bloom Nova immediately after Spore Surge so slow never chains into lethal field.
	COOLDOWN_DECLARE(spore_surge_lockout)

	/// Anti-cheese disengagement timer & regen.
	COOLDOWN_DECLARE(disengage_timer)
	var/disengage_grace = 10 SECONDS
	var/disengage_range = 14
	var/disengage_regen = 0.04

	/// Optional Sanctum home turf for wild Red-zone guardians (keeps her anchored to her arena).
	var/turf/home_turf
	var/home_leash_range = 18

	/// Chance a landed melee swipe triggers a knockback tendril slam.
	var/slam_chance = 20
	var/slam_throw_distance = 2
	var/slam_knockdown = 1.2 SECONDS

	/// Guaranteed drops on death (fires strictly once so revival never duplicates boss loot).
	var/loot_dropped = FALSE
	var/mantle_dropped = 6
	var/heart_mycelium_dropped = 2
	var/static/list/jackpot_pool = list(
		/obj/item/sovereign_censer,
		/obj/item/sovereign_spore_horn,
	)

/mob/living/basic/mycelial_sovereign/Initialize(mapload)
	. = ..()
	add_traits(list(
		TRAIT_LAVA_IMMUNE,
		TRAIT_ASHSTORM_IMMUNE,
		TRAIT_SNOWSTORM_IMMUNE,
		TRAIT_SPORE_SQUALL_IMMUNE,
		TRAIT_SOVEREIGN_BLOOM_IMMUNE,
	), INNATE_TRAIT)

	AddElement(/datum/element/wall_smasher, ENVIRONMENT_SMASH_WALLS)
	AddElement(/datum/element/footstep, FOOTSTEP_MOB_HEAVY)
	AddElement(/datum/element/relay_attackers)
	AddElement(/datum/element/ai_retaliate)
	AddElement(/datum/element/mob_killed_tally, "mobs_killed_mining")
	AddElement(\
		/datum/element/change_force_on_death,\
		move_force = MOVE_FORCE_DEFAULT,\
		move_resist = MOVE_RESIST_DEFAULT,\
		pull_force = PULL_FORCE_DEFAULT,\
	)
	AddElement(\
		/datum/element/crusher_loot,\
		trophy_type = /obj/item/crusher_trophy/mycelial_crest,\
		drop_mod = 100,\
		drop_immediately = TRUE,\
	)

	spore_surge = new(src)
	bloom_nova = new(src)
	root_ring = new(src)
	spore_surge.Grant(src)
	bloom_nova.Grant(src)
	root_ring.Grant(src)

	var/datum/ai_controller/basic_controller/mycelial_sovereign/brain = ai_controller
	if(istype(brain))
		brain.register_kit(spore_surge, bloom_nova, root_ring)

	RegisterSignal(src, COMSIG_HOSTILE_POST_ATTACKINGTARGET, PROC_REF(on_swipe_landed))
	COOLDOWN_START(src, disengage_timer, disengage_grace)
	update_appearance(UPDATE_OVERLAYS)

/mob/living/basic/mycelial_sovereign/Destroy()
	spore_surge = null
	bloom_nova = null
	root_ring = null
	home_turf = null
	return ..()

/mob/living/basic/mycelial_sovereign/update_overlays()
	. = ..()
	if(stat == DEAD)
		return
	var/alpha_val = bloomed ? 155 : 100
	. += emissive_appearance(icon, icon_state, offset_spokesman = src, alpha = alpha_val, effect_type = EMISSIVE_NO_BLOOM)

// =============================================================================
// PHASE TWO — FULL BLOOM
// =============================================================================

/mob/living/basic/mycelial_sovereign/adjust_health(amount, updating_health = TRUE, forced = FALSE)
	. = ..()
	if(bloomed || stat == DEAD)
		return
	if(bruteloss < maxHealth * (1 - bloom_threshold))
		return
	begin_full_bloom()

/mob/living/basic/mycelial_sovereign/proc/begin_full_bloom()
	if(bloomed)
		return
	bloomed = TRUE
	icon_living = "mycelial_sovereign_bloom"
	if(!inert && stat != DEAD)
		icon_state = icon_living
	set_light(5, 1.15, "#F6CC68")
	add_filter(SOVEREIGN_BLOOM_FILTER, 2, list("type" = "outline", "color" = "#78F4E2", "size" = 1))
	update_appearance(UPDATE_OVERLAYS)

	visible_message(span_boldwarning("[src] flares [p_their()] crown into FULL BLOOM! Golden spores pour from beneath [p_their()] cap!"))
	playsound(src, 'voidcrew/sound/mycelial_abyss/sovereign_roar.ogg', 110, TRUE)
	new /obj/effect/temp_visual/circle_wave/sovereign(get_turf(src))
	for(var/mob/living/witness in view(7, src))
		shake_camera(witness, 4, 2)

	for(var/datum/action/cooldown/ability as anything in list(spore_surge, bloom_nova, root_ring))
		if(isnull(ability))
			continue
		ability.cooldown_time = round(ability.cooldown_time * bloom_cooldown_scale, 0.1)

/mob/living/basic/mycelial_sovereign/proc/on_root_ring_landed()
	if(!bloomed || inert || stat != CONSCIOUS)
		return
	if(!bloom_nova?.IsAvailable())
		return
	bloom_nova.Trigger()

// =============================================================================
// PLANTED STATE (SOVEREIGN BLOOM NOVA)
// =============================================================================

/mob/living/basic/mycelial_sovereign/proc/set_inert(planted)
	if(inert == planted)
		return
	inert = planted
	if(planted)
		ADD_TRAIT(src, TRAIT_IMMOBILIZED, MEGAFAUNA_TRAIT)
		if(stat != DEAD)
			icon_state = "mycelial_sovereign_cast"
			update_appearance(UPDATE_OVERLAYS)
		ai_controller?.CancelActions()
		return
	REMOVE_TRAIT(src, TRAIT_IMMOBILIZED, MEGAFAUNA_TRAIT)
	if(stat != DEAD)
		icon_state = icon_living
		update_appearance(UPDATE_OVERLAYS)

/mob/living/basic/mycelial_sovereign/early_melee_attack(atom/target, list/modifiers, ignore_cooldown = FALSE)
	if(inert)
		return FALSE
	return ..()

// =============================================================================
// MELEE TENDRIL SLAM
// =============================================================================

/mob/living/basic/mycelial_sovereign/proc/on_swipe_landed(mob/living/attacker, atom/target, success)
	SIGNAL_HANDLER
	if(!success || !isliving(target))
		return
	if(!prob(slam_chance))
		return
	INVOKE_ASYNC(src, PROC_REF(tendril_slam), target)

/mob/living/basic/mycelial_sovereign/proc/tendril_slam(mob/living/victim)
	if(QDELETED(victim) || victim.stat == DEAD)
		return
	victim.visible_message(
		span_boldwarning("[src] sweeps [victim] aside with a heavy clawed strike!"),
		span_userdanger("[src] hammers you backward off your feet!"),
	)
	playsound(src, 'sound/effects/gravhit.ogg', 75, TRUE)
	victim.Knockdown(slam_knockdown)
	var/throw_dir = get_dir(src, victim)
	if(!throw_dir)
		throw_dir = pick(GLOB.cardinals)
	var/atom/landing = get_edge_target_turf(victim, throw_dir)
	victim.safe_throw_at(landing, slam_throw_distance, 1, src)

// =============================================================================
// ANTI-CHEESE DISENGAGEMENT REGEN, SANCTUM LEASH & OUTPOST CONTAINMENT
// =============================================================================

/mob/living/basic/mycelial_sovereign/Life(seconds_per_tick = SSMOBS_DT, times_fired)
	. = ..()
	if(stat == DEAD)
		return
	// Refuse lingering in warded outposts if dragged off-planet
	var/area/here_area = get_area(src)
	if(here_area?.repels_megafauna)
		if(home_turf && !QDELETED(home_turf))
			forceMove(home_turf)
			return
		qdel(src)
		return
	// Gentle Sanctum arena tether for wild Red-zone guardians
	if(home_turf && !QDELETED(home_turf) && (z != home_turf.z || get_dist(src, home_turf) > home_leash_range))
		ai_controller?.clear_blackboard_key(BB_BASIC_MOB_CURRENT_TARGET)
		forceMove(home_turf)
		visible_message(span_warning("[src] sinks into the mycelium and resurfaces back inside the sanctum."))
		return
	handle_disengagement(seconds_per_tick)

/mob/living/basic/mycelial_sovereign/proc/handle_disengagement(seconds_per_tick)
	var/atom/quarry
	if(ai_controller)
		quarry = ai_controller.blackboard[BB_BASIC_MOB_CURRENT_TARGET]
	if(is_engaged(quarry))
		COOLDOWN_START(src, disengage_timer, disengage_grace)
		return
	if(!COOLDOWN_FINISHED(src, disengage_timer) || bruteloss <= 0)
		return
	adjust_health(-(maxHealth * disengage_regen * seconds_per_tick))
	if(SPT_PROB(20, seconds_per_tick))
		visible_message(span_boldwarning("Luminous threads knit [src]'s torn mantle back together."))

/mob/living/basic/mycelial_sovereign/proc/is_engaged(atom/quarry)
	if(QDELETED(quarry))
		return FALSE
	if(quarry.z != z)
		return FALSE
	if(isliving(quarry))
		var/mob/living/living_quarry = quarry
		if(living_quarry.stat == DEAD)
			return FALSE
	if(get_dist(src, quarry) > disengage_range)
		return FALSE
	return can_see(src, quarry, disengage_range)

// =============================================================================
// DEATH & JACKPOT DROPS
// =============================================================================

/mob/living/basic/mycelial_sovereign/death(gibbed)
	remove_filter(SOVEREIGN_BLOOM_FILTER)
	set_light(0)
	if(inert)
		inert = FALSE
		REMOVE_TRAIT(src, TRAIT_IMMOBILIZED, MEGAFAUNA_TRAIT)
	. = ..()
	update_appearance(UPDATE_OVERLAYS)
	if(gibbed)
		return
	drop_sovereign_spoils()

/mob/living/basic/mycelial_sovereign/proc/drop_sovereign_spoils()
	if(loot_dropped)
		return
	loot_dropped = TRUE
	var/atom/spot = drop_location()
	if(isnull(spot))
		return
	new /obj/item/stack/sovereign_mantle(spot, mantle_dropped)
	new /obj/item/stack/heart_mycelium(spot, heart_mycelium_dropped)
	var/jackpot_type = pick(jackpot_pool)
	new jackpot_type(spot)
	visible_message(span_boldnotice("A glowing relic cracks free from [src]'s crown as the cap settles."))

#undef SOVEREIGN_BLOOM_FILTER
