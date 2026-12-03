// =============================================================================
// MYCELIAL ABYSS FAUNA DROPS & WANTED-LEDGER ENTRIES
// =============================================================================

/// Iridescent wing scales shed by Z3 Spore-Moths.
/obj/item/stack/mycelial_moth_dust
	name = "luminous moth scales"
	singular_name = "pinch of luminous moth scales"
	desc = "A small pouch of iridescent teal-and-gold scales dusted off a canopy spore-moth."
	icon = 'voidcrew/icons/obj/mycelial_abyss/fauna_loot.dmi'
	icon_state = "moth_wing_dust"
	w_class = WEIGHT_CLASS_TINY
	amount = 1
	max_amount = 20
	merge_type = /obj/item/stack/mycelial_moth_dust
	grind_results = list(/datum/reagent/mycelial_spore_sap = 5)
	light_range = 2
	light_power = 0.45
	light_color = "#7CECE2"

/// Thick iridescent fungal-chitin plate butchered from Z2 Lantern-Beetles.
/obj/item/stack/mycelial_beetle_carapace
	name = "lantern-beetle carapace"
	singular_name = "lantern-beetle carapace plate"
	desc = "A curved, heavy plate of bronze-teal chitin veined with faint amber light."
	icon = 'voidcrew/icons/obj/mycelial_abyss/fauna_loot.dmi'
	icon_state = "beetle_carapace"
	w_class = WEIGHT_CLASS_SMALL
	amount = 1
	max_amount = 15
	merge_type = /obj/item/stack/mycelial_beetle_carapace

/// Tensile bioluminescent silk gland harvested from Z1 Abyssal Weavers.
/obj/item/mycelial_weaver_silk
	name = "abyssal silk gland"
	desc = "A heavy violet gland spun tight with shimmering thread from an abyssal weaver."
	icon = 'voidcrew/icons/obj/mycelial_abyss/fauna_loot.dmi'
	icon_state = "weaver_silk_gland"
	w_class = WEIGHT_CLASS_SMALL
	light_range = 2
	light_power = 0.55
	light_color = "#D88CFF"

/datum/shop_buyback/general/beetle_carapace
	name = "lantern-beetle carapace"
	desc = "Thick fungal-shell plating off the terraced caverns. Hull patchers and cobblers fight over it."
	category = "Trapper & Angler"
	item_path = /obj/item/stack/mycelial_beetle_carapace
	amount = 1
	pay_credits = 180
	demand_min = 2
	demand_max = 4

/datum/shop_buyback/general/weaver_silk_gland
	name = "abyssal silk gland"
	desc = "Spun silk from a deep-cavern weaver. Finer than cable wire and twice as stubborn."
	category = "Trapper & Angler"
	item_path = /obj/item/mycelial_weaver_silk
	amount = 1
	pay_credits = 320
	demand_min = 1
	demand_max = 3
