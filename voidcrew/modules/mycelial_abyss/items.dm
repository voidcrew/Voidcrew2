// =============================================================================
// MYCELIAL ABYSS HARVESTED ITEMS, POULTICES & WILD TRADE GOOD
// =============================================================================

/// Squeezable translucent botanical sac pruned from a Lantern Tendril.
/obj/item/reagent_containers/cup/mycelial_sap_sac
	name = "luminous spore-sap sac"
	desc = "A plump glowing sac snipped from a lantern tendril, warm against the palm."
	icon = 'voidcrew/icons/obj/mycelial_abyss/items.dmi'
	icon_state = "spore_sap_vial"
	w_class = WEIGHT_CLASS_TINY
	volume = 15
	amount_per_transfer_from_this = 5
	possible_transfer_amounts = list(5, 10, 15)
	list_reagents = list(/datum/reagent/mycelial_spore_sap = 15)
	light_range = 2
	light_power = 0.55
	light_color = "#86F0D4"

/// Translucent enzyme gland sliced from a Snap-Pitcher.
/obj/item/reagent_containers/cup/mycelial_ichor_gland
	name = "digestive ichor gland"
	desc = "A tough green sac sloshing with sharp digestive fluid from a snap-pitcher."
	icon = 'voidcrew/icons/obj/mycelial_abyss/items.dmi'
	icon_state = "digestive_ichor_sac"
	w_class = WEIGHT_CLASS_TINY
	volume = 15
	amount_per_transfer_from_this = 5
	possible_transfer_amounts = list(5, 10, 15)
	list_reagents = list(/datum/reagent/mycelial_digestive_ichor = 15)

/// Velvety dark-emerald filtering fronds sheared from Gloom-Lichen.
/obj/item/stack/gloom_lichen_fronds
	name = "gloom-lichen fronds"
	singular_name = "gloom-lichen frond"
	desc = "A damp bundle of dense mossy fronds that catch fine dust in their fibers."
	icon = 'voidcrew/icons/obj/mycelial_abyss/items.dmi'
	icon_state = "gloom_fronds"
	w_class = WEIGHT_CLASS_TINY
	amount = 2
	max_amount = 20
	merge_type = /obj/item/stack/gloom_lichen_fronds

/obj/item/stack/gloom_lichen_fronds/Initialize(mapload, new_amount, merge, list/mat_override, mat_amt)
	. = ..()
	var/static/list/slapcraft_recipe_list = list(/datum/crafting_recipe/spore_filter_poultice)
	AddElement(/datum/element/slapcrafting, slapcraft_recipes = slapcraft_recipe_list)

/// Temporary field protection granted by a Spore-Filter Poultice.
/datum/status_effect/spore_filter_poultice
	id = "spore_filter_poultice"
	duration = 4 MINUTES
	status_type = STATUS_EFFECT_REFRESH
	alert_type = null

/datum/status_effect/spore_filter_poultice/on_apply()
	ADD_TRAIT(owner, TRAIT_SPORE_SQUALL_IMMUNE, MYCELIAL_POULTICE_TRAIT)
	to_chat(owner, span_notice("The cool herbal scent clears your airways."))
	return TRUE

/datum/status_effect/spore_filter_poultice/on_remove()
	REMOVE_TRAIT(owner, TRAIT_SPORE_SQUALL_IMMUNE, MYCELIAL_POULTICE_TRAIT)
	to_chat(owner, span_notice("The scent of the spore-filter poultice fades."))

/// Field-crafted herbal poultice that soothes spore toxins and shields against spore squalls.
/obj/item/stack/spore_filter_poultice
	name = "spore-filter poultice"
	singular_name = "spore-filter poultice"
	desc = "Damp gloom-lichen fronds bound around a warm core of luminous spore-sap."
	icon = 'voidcrew/icons/obj/mycelial_abyss/items.dmi'
	icon_state = "spore_filter_poultice"
	w_class = WEIGHT_CLASS_TINY
	amount = 1
	max_amount = 6
	merge_type = /obj/item/stack/spore_filter_poultice

/obj/item/stack/spore_filter_poultice/attack_self(mob/user)
	. = ..()
	if(.)
		return
	if(iscarbon(user))
		apply_poultice(user, user)

/obj/item/stack/spore_filter_poultice/interact_with_atom(atom/interacting_with, mob/living/user, list/modifiers)
	if(!iscarbon(interacting_with))
		return NONE
	apply_poultice(interacting_with, user)
	return ITEM_INTERACT_SUCCESS

/obj/item/stack/spore_filter_poultice/proc/apply_poultice(mob/living/carbon/patient, mob/living/user)
	if(patient.stat == DEAD)
		patient.balloon_alert(user, "they're dead!")
		return FALSE
	var/delay = (patient == user) ? 2 SECONDS : 1.5 SECONDS
	user.visible_message(
		span_notice("[user] starts pressing [src] to [patient == user ? "[user.p_their()] throat" : "[patient]"]..."),
		span_notice("You start applying [src]..."),
	)
	if(!do_after(user, delay, target = patient))
		return FALSE
	if(!use(1))
		return FALSE
	patient.adjustToxLoss(-12)
	patient.reagents?.remove_reagent(/datum/reagent/mycelial_spore_haze, 30)
	patient.adjust_eye_blur(-6 SECONDS)
	patient.apply_status_effect(/datum/status_effect/spore_filter_poultice)
	playsound(patient, SFX_BANDAGE_END, 40, TRUE)
	user.visible_message(
		span_notice("[user] applies [src] to [patient == user ? "[user.p_them()]self" : "[patient]"]."),
		span_notice("You apply [src]."),
	)
	return TRUE

/datum/crafting_recipe/spore_filter_poultice
	name = "Spore-Filter Poultice"
	result = /obj/item/stack/spore_filter_poultice
	time = 3 SECONDS
	reqs = list(
		/obj/item/stack/gloom_lichen_fronds = 2,
		/obj/item/reagent_containers/cup/mycelial_sap_sac = 1,
	)
	category = CAT_CHEMISTRY

/// Pure wild-only trade good cut from finite Z1 Abyss Tap-Roots (cannot be grown or refined).
/obj/item/stack/heart_mycelium
	name = "heart-mycelium"
	singular_name = "heart-mycelium cluster"
	desc = "A dense knot of obsidian root cradling a warm glowing crystal core, cut deep in the abyss. Nothing grows it off-world."
	icon = 'voidcrew/icons/obj/mycelial_abyss/items.dmi'
	icon_state = "heart_mycelium"
	w_class = WEIGHT_CLASS_SMALL
	amount = 1
	max_amount = 15
	merge_type = /obj/item/stack/heart_mycelium
	light_range = 2
	light_power = 0.65
	light_color = "#FFB86C"

/// Wanted-ledger buyback for Heart-Mycelium (credits only, mirroring spice_pods & pearl_clam).
/datum/shop_buyback/general/heart_mycelium
	name = "heart-mycelium"
	desc = "A glowing root core cut out of a deep mycelial cavern. Barnaby locks them in the cold drawer out back and pays cash for every clean cluster."
	category = "Forage"
	item_path = /obj/item/stack/heart_mycelium
	amount = 1
	pay_credits = 420
	demand_min = 2
	demand_max = 4
