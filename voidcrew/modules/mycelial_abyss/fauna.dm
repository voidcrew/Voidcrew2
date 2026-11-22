// =============================================================================
// MYCELIAL ABYSS FAUNA — 5 ECOLOGICAL SPECIES ON /mob/living/basic
// =============================================================================

/mob/living/basic/mycelial
	name = "mycelial creature"
	desc = "A bioluminescent organism adapted to layered fungal chasms."
	icon = 'voidcrew/icons/mob/mycelial_abyss/fauna.dmi'
	faction = list(FACTION_MINING)
	mob_biotypes = MOB_ORGANIC | MOB_BEAST
	unsuitable_atmos_damage = 0
	minimum_survivable_temperature = 0
	maximum_survivable_temperature = INFINITY
	/// Soft no-bloom emissive glow alpha while alive.
	var/emissive_alpha = 90

/mob/living/basic/mycelial/Initialize(mapload)
	. = ..()
	add_traits(list(TRAIT_SPORE_SQUALL_IMMUNE), INNATE_TRAIT)
	AddElement(/datum/element/mob_killed_tally, "mobs_killed_mining")
	update_appearance(UPDATE_OVERLAYS)

/mob/living/basic/mycelial/update_overlays()
	. = ..()
	if(stat == DEAD || emissive_alpha <= 0)
		return
	. += emissive_appearance(icon, icon_state, offset_spokesman = src, alpha = emissive_alpha, effect_type = EMISSIVE_NO_BLOOM)

/mob/living/basic/mycelial/death(gibbed)
	. = ..()
	set_light(0)
	update_appearance(UPDATE_OVERLAYS)

// -----------------------------------------------------------------------------
// 1. SPORE-MOTH (Z3 Canopy Shelf — Flying Peaceful Pollinator)
// -----------------------------------------------------------------------------

/mob/living/basic/mycelial/spore_moth
	name = "spore-moth"
	desc = "A broad-winged moth dusted with glowing teal and amber scales."
	icon_state = "spore_moth"
	icon_living = "spore_moth"
	icon_dead = "spore_moth_dead"
	maxHealth = 45
	health = 45
	speed = 1.6
	melee_damage_lower = 2
	melee_damage_upper = 4
	combat_mode = FALSE
	speak_emote = list("flutters softly")
	death_message = "flutters down in a soft scatter of glowing dust."
	light_range = 2
	light_power = 0.6
	light_color = "#7EECE0"
	emissive_alpha = 115
	ai_controller = /datum/ai_controller/basic_controller/mycelial_moth
	butcher_results = list(
		/obj/item/stack/mycelial_moth_dust = 2,
	)

/mob/living/basic/mycelial/spore_moth/Initialize(mapload)
	. = ..()
	AddElement(/datum/element/simple_flying)
	AddElement(/datum/element/ai_retaliate)

/mob/living/basic/mycelial/spore_moth/Life(seconds_per_tick = SSMOBS_DT, times_fired)
	. = ..()
	if(stat != CONSCIOUS || !SPT_PROB(6, seconds_per_tick))
		return
	var/turf/here = get_turf(src)
	if(!here)
		return
	for(var/obj/structure/flora/mycelial/plant in range(1, here))
		if(plant.harvested && plant.regrowth_time_high > 0)
			plant.regrow()
			playsound(src, 'voidcrew/sound/mycelial_abyss/moth_flutter.ogg', 35, TRUE)
			visible_message(span_notice("[src] shakes glowing dust over [plant], coaxing fresh growth."))
			break

// -----------------------------------------------------------------------------
// 2. LANTERN-BEETLE (Z2 Root Terraces — Armored Defensive Shell Forager)
// -----------------------------------------------------------------------------

/mob/living/basic/mycelial/lantern_beetle
	name = "lantern-beetle"
	desc = "A heavy bronze-shelled beetle carrying a glowing emerald dome along its back."
	icon_state = "lantern_beetle"
	icon_living = "lantern_beetle"
	icon_dead = "lantern_beetle_dead"
	maxHealth = 110
	health = 110
	speed = 2.6
	melee_damage_lower = 6
	melee_damage_upper = 9
	combat_mode = FALSE
	damage_coeff = list(BRUTE = 0.85, BURN = 1.15, TOX = 0.5, STAMINA = 0, OXY = 1)
	speak_emote = list("clicks softly")
	death_message = "tips onto its armored back with a hollow clack."
	light_range = 3
	light_power = 0.85
	light_color = "#7CE8B4"
	emissive_alpha = 120
	ai_controller = /datum/ai_controller/basic_controller/mycelial_beetle
	butcher_results = list(
		/obj/item/stack/mycelial_beetle_carapace = 2,
	)
	var/curled = FALSE
	COOLDOWN_DECLARE(curl_cooldown)

/mob/living/basic/mycelial/lantern_beetle/Initialize(mapload)
	. = ..()
	AddElement(/datum/element/ai_retaliate)

/mob/living/basic/mycelial/lantern_beetle/adjust_health(amount, updating_health = TRUE, forced = FALSE)
	. = ..()
	if(amount > 0 && stat == CONSCIOUS && !curled && COOLDOWN_FINISHED(src, curl_cooldown))
		curl_up()

/mob/living/basic/mycelial/lantern_beetle/proc/curl_up()
	if(curled || stat != CONSCIOUS)
		return FALSE
	curled = TRUE
	COOLDOWN_START(src, curl_cooldown, 14 SECONDS)
	icon_state = "lantern_beetle_curled"
	damage_coeff[BRUTE] = 0.35
	damage_coeff[BURN] = 1.25
	ADD_TRAIT(src, TRAIT_IMMOBILIZED, "lantern_beetle_curl")
	update_appearance(UPDATE_OVERLAYS)
	playsound(src, 'voidcrew/sound/mycelial_abyss/beetle_curl.ogg', 65, TRUE)
	visible_message(span_notice("[src] tucks tightly beneath its heavy dome!"))
	addtimer(CALLBACK(src, PROC_REF(uncurl)), 6 SECONDS, TIMER_UNIQUE | TIMER_OVERRIDE)
	return TRUE

/mob/living/basic/mycelial/lantern_beetle/proc/uncurl()
	if(QDELETED(src) || !curled)
		return
	curled = FALSE
	damage_coeff[BRUTE] = 0.85
	damage_coeff[BURN] = 1.15
	REMOVE_TRAIT(src, TRAIT_IMMOBILIZED, "lantern_beetle_curl")
	if(stat == CONSCIOUS)
		icon_state = icon_living
		update_appearance(UPDATE_OVERLAYS)

/mob/living/basic/mycelial/lantern_beetle/death(gibbed)
	if(curled)
		curled = FALSE
		REMOVE_TRAIT(src, TRAIT_IMMOBILIZED, "lantern_beetle_curl")
	return ..()

// -----------------------------------------------------------------------------
// 3. ROOT-STALKER (Z3 Outer & Z2 Root Terraces — Camouflaged Ambush Lunger)
// -----------------------------------------------------------------------------

/mob/living/basic/mycelial/root_stalker
	name = "root-stalker"
	desc = "A low-slung knotted predator draped in damp moss with glowing amber eyes."
	icon_state = "root_stalker"
	icon_living = "root_stalker"
	icon_dead = "root_stalker_dead"
	maxHealth = 125
	health = 125
	speed = 2.1
	melee_damage_lower = 14
	melee_damage_upper = 18
	obj_damage = 30
	damage_coeff = list(BRUTE = 1, BURN = 1.25, TOX = 0.7, STAMINA = 0, OXY = 1)
	speak_emote = list("rasps")
	attack_verb_continuous = "mauls"
	attack_verb_simple = "maul"
	attack_sound = 'sound/items/weapons/bladeslice.ogg'
	attack_vis_effect = ATTACK_EFFECT_CLAW
	death_message = "collapses into a motionless tangle of split roots."
	emissive_alpha = 65
	ai_controller = /datum/ai_controller/basic_controller/mycelial_stalker
	butcher_results = list(
		/obj/item/stack/sheet/sinew = 2,
		/obj/item/stack/sheet/bone = 2,
		/obj/item/reagent_containers/cup/mycelial_sap_sac = 1,
	)
	var/burrowed = FALSE
	var/datum/action/cooldown/mob_cooldown/root_stalker_lunge/lunge_ability

/mob/living/basic/mycelial/root_stalker/Initialize(mapload)
	. = ..()
	AddElement(/datum/element/ai_retaliate)
	lunge_ability = new(src)
	lunge_ability.Grant(src)
	ai_controller?.set_blackboard_key(BB_TARGETED_ACTION, lunge_ability)
	burrow()

/mob/living/basic/mycelial/root_stalker/Destroy()
	lunge_ability = null
	return ..()

/mob/living/basic/mycelial/root_stalker/proc/burrow()
	if(burrowed || stat != CONSCIOUS)
		return
	burrowed = TRUE
	icon_state = "root_stalker_burrowed"
	update_appearance(UPDATE_OVERLAYS)

/mob/living/basic/mycelial/root_stalker/proc/unburrow()
	if(!burrowed)
		return
	burrowed = FALSE
	if(stat == CONSCIOUS)
		icon_state = icon_living
		update_appearance(UPDATE_OVERLAYS)

/mob/living/basic/mycelial/root_stalker/adjust_health(amount, updating_health = TRUE, forced = FALSE)
	. = ..()
	if(amount > 0 && burrowed)
		unburrow()

/mob/living/basic/mycelial/root_stalker/Life(seconds_per_tick = SSMOBS_DT, times_fired)
	. = ..()
	if(stat != CONSCIOUS)
		return
	var/has_target = !QDELETED(ai_controller?.blackboard[BB_BASIC_MOB_CURRENT_TARGET])
	if(has_target && burrowed)
		unburrow()
		visible_message(span_warning("[src] erupts out of the moss!"))
	else if(!has_target && !burrowed && SPT_PROB(12, seconds_per_tick))
		burrow()

// -----------------------------------------------------------------------------
// 4. BLIGHT-SPITTER (Z2 Terraces & Z1 Abyss — Airborne Acid Skirmisher)
// -----------------------------------------------------------------------------

/mob/living/basic/mycelial/blight_spitter
	name = "blight-spitter"
	desc = "A buzzing translucent hornet with a bloated chartreuse venom sac."
	icon_state = "blight_spitter"
	icon_living = "blight_spitter"
	icon_dead = "blight_spitter_dead"
	maxHealth = 85
	health = 85
	speed = 2.0
	melee_damage_lower = 8
	melee_damage_upper = 11
	speak_emote = list("buzzes sharply")
	attack_verb_continuous = "stings"
	attack_verb_simple = "sting"
	death_message = "drops out of the air with a wet pop."
	light_range = 2
	light_power = 0.6
	light_color = "#94F478"
	emissive_alpha = 125
	ai_controller = /datum/ai_controller/basic_controller/mycelial_spitter
	butcher_results = list(
		/obj/item/reagent_containers/cup/mycelial_ichor_gland = 1,
	)

/mob/living/basic/mycelial/blight_spitter/Initialize(mapload)
	. = ..()
	AddElement(/datum/element/simple_flying)
	AddElement(/datum/element/ai_retaliate)
	AddComponent(\
		/datum/component/ranged_attacks,\
		cooldown_time = 3.2 SECONDS,\
		projectile_type = /obj/projectile/mycelial_blight_glob,\
		projectile_sound = 'voidcrew/sound/mycelial_abyss/spitter_spit.ogg',\
	)

// -----------------------------------------------------------------------------
// 5. ABYSSAL WEAVER (Z1 Mycelial Abyss — Deep Cavern Phase-Blink Hunter)
// -----------------------------------------------------------------------------

/mob/living/basic/mycelial/abyssal_weaver
	name = "abyssal weaver"
	desc = "A tall, spindly obsidian hunter whose violet mandibles crackle with static."
	icon_state = "abyssal_weaver"
	icon_living = "abyssal_weaver"
	icon_dead = "abyssal_weaver_dead"
	maxHealth = 165
	health = 165
	speed = 1.85
	melee_damage_lower = 18
	melee_damage_upper = 22
	armour_penetration = 10
	obj_damage = 40
	damage_coeff = list(BRUTE = 1, BURN = 1.15, TOX = 0.4, STAMINA = 0, OXY = 1)
	speak_emote = list("chitters")
	attack_verb_continuous = "slashes"
	attack_verb_simple = "slash"
	attack_sound = 'sound/items/weapons/bladeslice.ogg'
	attack_vis_effect = ATTACK_EFFECT_SLASH
	death_message = "curls its long dark legs inward as its glow flickers out."
	light_range = 2
	light_power = 0.75
	light_color = "#CE7CFF"
	emissive_alpha = 140
	ai_controller = /datum/ai_controller/basic_controller/mycelial_weaver
	butcher_results = list(
		/obj/item/mycelial_weaver_silk = 1,
		/obj/item/stack/sheet/sinew = 2,
	)
	var/datum/action/cooldown/mob_cooldown/weaver_blink_strike/blink_ability

/mob/living/basic/mycelial/abyssal_weaver/Initialize(mapload)
	. = ..()
	AddElement(/datum/element/ai_retaliate)
	blink_ability = new(src)
	blink_ability.Grant(src)
	ai_controller?.set_blackboard_key(BB_TARGETED_ACTION, blink_ability)

/mob/living/basic/mycelial/abyssal_weaver/Destroy()
	blink_ability = null
	return ..()
