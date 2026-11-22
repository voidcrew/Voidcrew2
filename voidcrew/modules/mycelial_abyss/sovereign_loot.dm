// =============================================================================
// MYCELIAL SOVEREIGN — BOSS LOOT, SPOREWARD CLOAK, RELICS & CRUSHER TROPHY
// =============================================================================

// -----------------------------------------------------------------------------
// SOVEREIGN MANTLE -> SPOREWARD CLOAK
// -----------------------------------------------------------------------------

/obj/item/stack/sovereign_mantle
	name = "sovereign mantle"
	desc = "Heavy violet-and-coral fungal hide stripped from a mycelial sovereign."
	icon = 'voidcrew/icons/obj/mycelial_abyss/sovereign.dmi'
	icon_state = "sovereign_mantle"
	singular_name = "sovereign mantle slab"
	max_amount = 12
	novariants = FALSE
	item_flags = NOBLUDGEON
	w_class = WEIGHT_CLASS_NORMAL
	layer = MOB_LAYER
	merge_type = /obj/item/stack/sovereign_mantle

/obj/item/stack/sovereign_mantle/Initialize(mapload, new_amount, merge, list/mat_override, mat_amt)
	. = ..()
	var/static/list/slapcraft_recipe_list = list(/datum/crafting_recipe/sporeward_cloak)
	AddElement(/datum/element/slapcrafting, slapcraft_recipes = slapcraft_recipe_list)

/datum/crafting_recipe/sporeward_cloak
	name = "Sporeward Cloak"
	result = /obj/item/clothing/suit/hooded/cloak/sporeward
	time = 5 SECONDS
	reqs = list(
		/obj/item/stack/sheet/sinew = 2,
		/obj/item/stack/sovereign_mantle = 5,
	)
	category = CAT_CLOTHING

/obj/item/clothing/suit/hooded/cloak/sporeward
	name = "sporeward cloak"
	desc = "A heavy hooded mantle stitched from sovereign hide. Spores slide right off the waxed fibers."
	icon = 'voidcrew/icons/obj/mycelial_abyss/sovereign.dmi'
	icon_state = "sporeward_cloak"
	worn_icon = 'voidcrew/icons/mob/clothing/suits/mycelial_abyss.dmi'
	worn_icon_state = "sporeward_cloak"
	alternate_worn_layer = NECK_LAYER
	body_parts_covered = CHEST | GROIN | LEGS | ARMS
	supports_variations_flags = CLOTHING_DIGITIGRADE_VARIATION_NO_NEW_ICON
	armor_type = /datum/armor/cloak_sporeward
	hoodtype = /obj/item/clothing/head/hooded/cloakhood/sporeward
	clothing_traits = list(TRAIT_SPORE_SQUALL_IMMUNE, TRAIT_SOVEREIGN_BLOOM_IMMUNE)

/obj/item/clothing/suit/hooded/cloak/sporeward/Initialize(mapload)
	. = ..()
	allowed = GLOB.mining_suit_allowed

/// Matches the lighter armor profile of the rimeward cloak so its value stays in
/// spore/bloom mastery rather than quietly eclipsing combat armor.
/datum/armor/cloak_sporeward
	melee = 45
	bullet = 10
	laser = 10
	energy = 20
	bomb = 35
	fire = 25
	acid = 55
	wound = 10

/obj/item/clothing/head/hooded/cloakhood/sporeward
	name = "sporeward hood"
	desc = "A deep hooded cowl of sovereign hide trimmed in waxed coral pleats."
	icon = 'voidcrew/icons/obj/mycelial_abyss/sovereign.dmi'
	worn_icon = 'voidcrew/icons/mob/clothing/head/mycelial_abyss.dmi'
	icon_state = "sporeward_hood"
	worn_icon_state = "sporeward_hood"
	armor_type = /datum/armor/cloak_sporeward
	body_parts_covered = HEAD
	clothing_flags = SNUG_FIT
	flags_inv = HIDEEARS | HIDEEYES | HIDEHAIR | HIDEFACIALHAIR
	transparent_protection = HIDEMASK

// -----------------------------------------------------------------------------
// JACKPOT #1: SOVEREIGN'S CENSER (Impartial Bloom Nova field in your hand)
// -----------------------------------------------------------------------------

/obj/item/sovereign_censer
	name = "Sovereign's Censer"
	desc = "A heavy gilt-and-chitin censer cradling a glowing spore heart. Warm golden vapor drifts from its vents."
	icon = 'voidcrew/icons/obj/mycelial_abyss/sovereign.dmi'
	icon_state = "sovereign_censer"
	w_class = WEIGHT_CLASS_SMALL
	throwforce = 5
	light_range = 2
	light_power = 0.65
	light_color = "#7CECE0"
	var/arm_time = 1.5 SECONDS
	var/deploy_cooldown_time = 35 SECONDS
	COOLDOWN_DECLARE(deploy_cooldown)

/obj/item/sovereign_censer/examine(mob/user)
	. = ..()
	if(!COOLDOWN_FINISHED(src, deploy_cooldown))
		. += span_warning("Its vents are still cool and quiet.")

/obj/item/sovereign_censer/attack_self(mob/user, modifiers)
	. = ..()
	if(.)
		return
	deploy(user)
	return TRUE

/obj/item/sovereign_censer/proc/deploy(mob/user)
	if(!COOLDOWN_FINISHED(src, deploy_cooldown))
		balloon_alert(user, "still recharging!")
		return
	var/turf/anchor = get_turf(src)
	if(isnull(anchor))
		return
	var/area/anchor_area = get_area(anchor)
	if(anchor_area?.repels_megafauna)
		balloon_alert(user, "not inside the outpost!")
		return
	COOLDOWN_START(src, deploy_cooldown, deploy_cooldown_time)
	user.visible_message(
		span_boldwarning("[user] swings [src] open and glowing golden spores begin boiling outward!"),
		span_boldwarning("You open [src]. The air stays clear right beside it."),
	)
	playsound(src, 'voidcrew/sound/mycelial_abyss/sovereign_bloom.ogg', 70, TRUE)
	sovereign_paint_zone(anchor, arm_time)
	addtimer(CALLBACK(src, PROC_REF(bloom), anchor), arm_time)

/obj/item/sovereign_censer/proc/bloom(turf/anchor)
	if(QDELETED(anchor))
		return
	// Impartial field (no creator passed): the user holds the inner eye or wears the Sporeward Cloak.
	new /obj/effect/sovereign_bloom_zone(anchor)

// -----------------------------------------------------------------------------
// JACKPOT #2: SOVEREIGN GILL-HORN (Scaled player Spore Surge Cone)
// -----------------------------------------------------------------------------

/obj/item/sovereign_spore_horn
	name = "sovereign gill-horn"
	desc = "A curved hollow horn carved from the Sovereign's crown, lined inside with dry luminous gills."
	icon = 'voidcrew/icons/obj/mycelial_abyss/sovereign.dmi'
	icon_state = "sovereign_spore_horn"
	w_class = WEIGHT_CLASS_NORMAL
	force = 12
	throwforce = 10
	attack_verb_continuous = list("clubs", "bludgeons", "gores")
	attack_verb_simple = list("club", "bludgeon", "gore")
	actions_types = list(/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/horn)
	action_slots = ITEM_SLOT_HANDS

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/horn
	name = "Spore Surge"
	desc = "Release a four-tile cone of searing spores at a target. Deals 15 burn and slows anything caught in it for 3 seconds."
	cooldown_time = 18 SECONDS
	fire_range = 4
	fire_damage = 15
	forecast_delay = 0.8 SECONDS
	snare_duration = 3 SECONDS
	cone_angles = list(-25, 0, 25)

/datum/action/cooldown/mob_cooldown/fire_breath/ice/sovereign_spore_surge/horn/announce_windup()
	owner.visible_message(span_danger("[owner] raises the gill-horn and draws a sharp breath."))

// -----------------------------------------------------------------------------
// CRUSHER TROPHY: MYCELIAL CREST
// -----------------------------------------------------------------------------

/obj/item/crusher_trophy/mycelial_crest
	name = "mycelial crest"
	desc = "A razor-edged crystal spine broken from the Sovereign's cap. Still faintly humming."
	icon = 'voidcrew/icons/obj/mycelial_abyss/sovereign.dmi'
	icon_state = "mycelial_crest"
	denied_type = /obj/item/crusher_trophy/mycelial_crest
	var/snare_duration = 2 SECONDS

/obj/item/crusher_trophy/mycelial_crest/effect_desc()
	return "waveform collapse to burst spores across the target, briefly slowing them"

/obj/item/crusher_trophy/mycelial_crest/on_mark_detonation(mob/living/target, mob/living/user)
	. = ..()
	if(!isliving(target) || HAS_TRAIT(target, TRAIT_SOVEREIGN_BLOOM_IMMUNE))
		return
	target.apply_status_effect(/datum/status_effect/sovereign_spore_snare/mild, snare_duration)
