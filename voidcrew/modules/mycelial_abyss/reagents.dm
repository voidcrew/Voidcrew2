// =============================================================================
// MYCELIAL ABYSS REAGENTS (Bioluminescent Flora Chemistry)
// =============================================================================

/// Warm golden-cyan restorative sap pruned from Lantern Tendrils.
/// Soothes minor wounds and eye irritation while lending a faint bioluminescent glow.
/datum/reagent/mycelial_spore_sap
	name = "Luminous Spore-Sap"
	description = "Warm golden-cyan sap drawn from glowing mycelial lantern tendrils."
	color = "#86F0D4"
	taste_description = "warm honey and damp moss"
	metabolization_rate = 0.4 * REAGENTS_METABOLISM
	overdose_threshold = 25

/datum/reagent/mycelial_spore_sap/on_mob_life(mob/living/carbon/affected_mob, seconds_per_tick, times_fired)
	. = ..()
	var/need_update = FALSE
	if(affected_mob.getBruteLoss() > 0)
		affected_mob.adjustBruteLoss(-0.65 * seconds_per_tick, updating_health = FALSE)
		need_update = TRUE
	if(affected_mob.getFireLoss() > 0)
		affected_mob.adjustFireLoss(-0.65 * seconds_per_tick, updating_health = FALSE)
		need_update = TRUE
	if(affected_mob.reagents?.has_reagent(/datum/reagent/mycelial_spore_haze))
		affected_mob.reagents.remove_reagent(/datum/reagent/mycelial_spore_haze, 2 * seconds_per_tick)
	affected_mob.adjust_eye_blur(-2 SECONDS * seconds_per_tick)
	if(need_update)
		. = UPDATE_MOB_HEALTH

/datum/reagent/mycelial_spore_sap/overdose_process(mob/living/carbon/affected_mob, seconds_per_tick, times_fired)
	. = ..()
	affected_mob.set_jitter_if_lower(4 SECONDS)
	if(SPT_PROB(6, seconds_per_tick))
		to_chat(affected_mob, span_notice("Your veins tingle with faint cold light."))

/// Caustic emerald bio-solvent extracted from Snap-Pitcher traps.
/datum/reagent/mycelial_digestive_ichor
	name = "Digestive Ichor"
	description = "A thick emerald enzyme secreted inside carnivorous mycelial pitchers."
	color = "#54E07A"
	taste_description = "sharp vinegar and crushed fern"
	ph = 2.4
	metabolization_rate = 0.5 * REAGENTS_METABOLISM

/datum/reagent/mycelial_digestive_ichor/on_mob_life(mob/living/carbon/affected_mob, seconds_per_tick, times_fired)
	. = ..()
	affected_mob.adjustFireLoss(1.2 * seconds_per_tick, updating_health = FALSE)
	affected_mob.adjustToxLoss(0.6 * seconds_per_tick, updating_health = FALSE)
	return UPDATE_MOB_HEALTH

/datum/reagent/mycelial_digestive_ichor/expose_mob(mob/living/exposed_mob, methods = TOUCH, reac_volume, show_message = TRUE, touch_protection = 0)
	. = ..()
	if(!(methods & (TOUCH | VAPOR)) || !reac_volume)
		return
	var/burn_amt = min(reac_volume * 0.45, 10) * (1 - clamp(touch_protection, 0, 1))
	if(burn_amt > 0.5)
		exposed_mob.adjustFireLoss(burn_amt)
		if(show_message)
			to_chat(exposed_mob, span_warning("The emerald ichor stings sharply against your skin!"))

/// Mild airborne fungal irritant released by Blister-Pods and Spore Squalls.
/datum/reagent/mycelial_spore_haze
	name = "Mycelial Spore Haze"
	description = "Fine bioluminescent spores that irritate airways and cloud vision."
	color = "#9CEAD8"
	taste_description = "chalky dust and ozone"
	metabolization_rate = 0.6 * REAGENTS_METABOLISM

/datum/reagent/mycelial_spore_haze/on_mob_life(mob/living/carbon/affected_mob, seconds_per_tick, times_fired)
	. = ..()
	if(HAS_TRAIT(affected_mob, TRAIT_SPORE_SQUALL_IMMUNE))
		holder?.remove_reagent(type, volume)
		return
	affected_mob.adjustToxLoss(0.45 * seconds_per_tick, updating_health = FALSE)
	affected_mob.set_eye_blur_if_lower(2.5 SECONDS)
	if(SPT_PROB(8, seconds_per_tick))
		affected_mob.emote("cough")
	return UPDATE_MOB_HEALTH
