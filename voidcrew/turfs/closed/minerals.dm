/turf/closed/mineral/random/high_chance/wasteland
	baseturfs = /turf/open/misc/dust

/turf/closed/mineral/random/high_chance/mineral_chances()
	return list(
		/obj/item/stack/ore/uranium = 35,
		/obj/item/stack/ore/diamond = 30,
		/obj/item/stack/ore/gold = 45,
		/obj/item/stack/ore/titanium = 45,
		/obj/item/stack/ore/iron = 55,
		/obj/item/stack/ore/silver = 50,
		/obj/item/stack/ore/plasma = 50,
		/obj/item/stack/ore/bluespace_crystal = 20,
		/turf/closed/mineral/gibtonite/wasteland = 4,
		/turf/closed/mineral/telecrystal/wasteland = 6,
	)

/turf/closed/mineral/gibtonite/wasteland
	baseturfs = /turf/open/misc/dust

/turf/closed/mineral/random/beach
	baseturfs = /turf/open/misc/asteroid/sand/beach/dense

/turf/closed/wall/mineral/titanium/interior/blue
	color = "#9CE9F6"
	smoothing_flags = SMOOTH_BITMASK

/turf/closed/wall/mineral/titanium/interior/blue/Initialize()
	. = ..()
	add_atom_colour("#9CE9F6", FIXED_COLOUR_PRIORITY) // fuck you

/turf/closed/mineral/random
	/// A global proc returning this wall's no-src mineral_chances() proc reference.
	/// Leave null when ore selection depends on the actual turf or its surroundings.
	var/planet_ore_recipe

/turf/closed/mineral/random/beach
	planet_ore_recipe = /proc/planet_ore_recipe_beach

/proc/planet_ore_recipe_beach()
	return /turf/closed/mineral/random/beach::mineral_chances()

/turf/closed/mineral/random/jungle
	planet_ore_recipe = /proc/planet_ore_recipe_jungle

/proc/planet_ore_recipe_jungle()
	return /turf/closed/mineral/random/jungle::mineral_chances()

/turf/closed/mineral/random/volcanic
	planet_ore_recipe = /proc/planet_ore_recipe_volcanic

/proc/planet_ore_recipe_volcanic()
	return /turf/closed/mineral/random/volcanic::mineral_chances()

/turf/closed/mineral/random/snow
	planet_ore_recipe = /proc/planet_ore_recipe_snow

/proc/planet_ore_recipe_snow()
	return /turf/closed/mineral/random/snow::mineral_chances()

/turf/closed/mineral/random/high_chance/wasteland
	planet_ore_recipe = /proc/planet_ore_recipe_high_chance_wasteland

/proc/planet_ore_recipe_high_chance_wasteland()
	return /turf/closed/mineral/random/high_chance/wasteland::mineral_chances()

/turf/closed/mineral/random/volcanic/voidcrew
	planet_ore_recipe = /proc/planet_ore_recipe_volcanic_voidcrew

/proc/planet_ore_recipe_volcanic_voidcrew()
	return /turf/closed/mineral/random/volcanic/voidcrew::mineral_chances()

/turf/closed/mineral/random/high_chance/volcanic/voidcrew
	planet_ore_recipe = /proc/planet_ore_recipe_high_chance_volcanic_voidcrew

/proc/planet_ore_recipe_high_chance_volcanic_voidcrew()
	return /turf/closed/mineral/random/high_chance/volcanic/voidcrew::mineral_chances()
