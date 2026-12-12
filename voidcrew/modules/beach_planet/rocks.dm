// Rocks and trees on the beach planet.

/// A boulder on a rocky coast. Mined with a pickaxe for sand and a little ore.
/obj/structure/flora/rock/tidal_boulder
	name = "boulder"
	desc = "A weathered boulder streaked with salt."
	icon_state = "basalt1"
	product_types = null
	harvest_amount_low = 2
	harvest_amount_high = 4
	harvest_message_med = "You break the boulder apart."
	/// Ore odds follow the planet's zone, as the rock walls do.
	var/ore_zone = ZONE_GREEN

/obj/structure/flora/rock/tidal_boulder/style_2
	icon_state = "basalt2"

/obj/structure/flora/rock/tidal_boulder/style_3
	icon_state = "basalt3"

/obj/structure/flora/rock/tidal_boulder/style_4
	icon_state = "basalt4"

/obj/structure/flora/rock/tidal_boulder/get_products_list()
	if(!LAZYLEN(product_types))
		product_types = tidal_boulder_products(ore_zone)
	return ..()

/// A sea stack rises clear of the water, with surf around its foot.
/obj/structure/flora/rock/tidal_boulder/standing

/// Half sand, half ore by the zone's ordinary ore odds. Shared per zone; never mutate it.
/proc/tidal_boulder_products(zone_type)
	var/static/list/by_zone = list()
	var/zone = ordinary_ore_zone(zone_type)
	var/key = "[zone]"
	if(isnull(by_zone[key]))
		var/list/products = ordinary_ore_weights(zone)
		var/total = 0
		for(var/ore in products)
			total += products[ore]
		products[/obj/item/stack/ore/glass] = total
		by_zone[key] = products
	return by_zone[key]

/// Loose rocks around the boulders. They don't block the way.
/obj/structure/flora/rock/pile/tidal_rubble
	name = "loose rocks"
	desc = "Broken rock, worn smooth by the tide."
	icon_state = "lavarocks1"
	product_types = list(/obj/item/stack/ore/glass = 1)
	harvest_amount_low = 1
	harvest_amount_high = 3
	harvest_message_med = "You clear the loose rocks."
	gender = PLURAL

/obj/structure/flora/rock/pile/tidal_rubble/style_2
	icon_state = "lavarocks2"

/obj/structure/flora/tree/palm/tidal
	icon = 'voidcrew/icons/beach_planet/palms.dmi'
	icon_state = "palms"
	pixel_x = -19

/obj/structure/flora/tree/jungle/small/tidal
	icon = 'voidcrew/icons/beach_planet/trees.dmi'
	icon_state = "trees"
	pixel_x = -40
