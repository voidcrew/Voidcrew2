/// Icon rolls shared by the turf constructor and the classic planet worker. A roll is
/// uniform over suffixes, or over the inclusive numeric range when suffixes is null.
/datum/planet_icon_rule
	var/list/suffixes
	var/first = 0
	var/last = 0
	var/use_initial_state = FALSE
	var/chance = 100
	var/always_roll_chance = FALSE

/datum/planet_icon_rule/proc/percent(turf/path)
	return chance

/datum/planet_icon_rule/proc/base_state(turf/path)
	if(use_initial_state)
		return initial(path.icon_state)
	return ispath(path) ? initial(path.base_icon_state) : path.base_icon_state

/datum/planet_icon_rule/asteroid
	always_roll_chance = TRUE
	last = 12

/datum/planet_icon_rule/asteroid/percent(turf/open/misc/asteroid/path)
	if(ispath(path))
		return initial(path.has_floor_variance) ? initial(path.floor_variance) : -1
	return path.has_floor_variance ? path.floor_variance : -1

/datum/planet_icon_rule/cracked_earth
	always_roll_chance = TRUE
	last = 12
	use_initial_state = TRUE

/datum/planet_icon_rule/cracked_earth/percent(turf/open/misc/dirt/jungle/wasteland/path)
	return ispath(path) ? initial(path.floor_variance) : path.floor_variance

/datum/planet_icon_rule/sand
	last = 5

/datum/planet_icon_rule/dark_sand
	first = 6
	last = 8

/datum/planet_icon_rule/beach
	suffixes = list("")

/datum/planet_icon_rule/wasteland
	first = 1
	last = 33

/datum/planet_icon_rule/rubble
	suffixes = list("full", "slab", "plate", "pillar")

/datum/planet_icon_rule/tunnel
	suffixes = list("intact", "dirty", "rusty", "chess", "chess2", "hole", "wastelandfull", "wastelandfullvar", "wasteland")

/datum/planet_icon_rule/dust
	suffixes = list("1", "2")

/proc/planet_icon_rule_for(rule_type)
	if(!ispath(rule_type, /datum/planet_icon_rule))
		return null
	var/static/list/rules = list()
	if(!rules[rule_type])
		rules[rule_type] = new rule_type
	return rules[rule_type]

/turf
	/// A /datum/planet_icon_rule type. Rule instances are shared read-only across all tiles.
	var/datum/planet_icon_rule/planet_icon_rule
	/// The Initialize implementation whose final icon selection this declaration describes.
	var/turf/planet_icon_initializer = /turf
	/// Embedded file and normalized body digest of the Initialize that declares this contract.
	var/planet_icon_source = 'code/game/turfs/turf.dm'
	var/planet_icon_digest = "8bc8dc32f25c507cde95a108ed5cf71c"

/// Each parent constructor still spends its original RNG draws before the more specific
/// one rolls. A subtype of a rule customizes that constructor without replacing Initialize.
/turf/proc/roll_planet_icon(constructor_rule)
	var/use_rule = planet_icon_rule
	if(constructor_rule && !ispath(use_rule, constructor_rule))
		use_rule = constructor_rule
	var/datum/planet_icon_rule/rule = planet_icon_rule_for(use_rule)
	if(!rule)
		return
	var/percent = rule.percent(src)
	if(percent < 0 || ((rule.always_roll_chance || percent < 100) && !prob(percent)))
		return
	var/suffix
	if(rule.suffixes)
		var/list/states = rule.suffixes
		// BYOND's variadic pick and list pick produce different results from the
		// same seed. Keep the original variadic draws for the existing palettes.
		switch(length(states))
			if(1)
				suffix = states[1]
			if(2)
				suffix = pick(states[1], states[2])
			if(4)
				suffix = pick(states[1], states[2], states[3], states[4])
			if(9)
				suffix = pick(states[1], states[2], states[3], states[4], states[5], states[6], states[7], states[8], states[9])
			else
				suffix = pick(states)
	else
		suffix = rand(rule.first, rule.last)
	icon_state = "[rule.base_state(src)][suffix]"

/turf/open
	planet_icon_initializer = /turf/open
	planet_icon_source = 'code/modules/atmospherics/environmental/LINDA_turf_tile.dm'
	planet_icon_digest = "27b1b30286f07281eb2a28e8f472c407"

/turf/open/floor
	planet_icon_initializer = /turf/open/floor
	planet_icon_source = 'code/game/turfs/open/floor.dm'
	planet_icon_digest = "c34ae04ae0f4f775390ecca6d7a8ebc4"

/turf/open/floor/plating/rust
	planet_icon_initializer = /turf/open/floor/plating/rust
	planet_icon_source = 'code/game/turfs/open/floor/misc_floor.dm'
	planet_icon_digest = "c451fe0e7f3aaf1c5ff838cd187997b7"

/turf/open/floor/plating/rubble
	planet_icon_initializer = /turf/open/floor/plating/rubble
	planet_icon_source = 'voidcrew/turfs/open/floor/plating/planet.dm'
	planet_icon_digest = "9f39d19970b8d37e89823e96e06f5cc3"
	planet_icon_rule = /datum/planet_icon_rule/rubble

/turf/open/floor/plating/tunnel
	planet_icon_initializer = /turf/open/floor/plating/tunnel
	planet_icon_source = 'voidcrew/turfs/open/floor/plating/planet.dm'
	planet_icon_digest = "e5cc3d22e468f54e5c76d1e0569846f8"
	planet_icon_rule = /datum/planet_icon_rule/tunnel

/turf/open/lava
	planet_icon_initializer = /turf/open/lava
	planet_icon_source = 'code/game/turfs/open/lava.dm'
	planet_icon_digest = "09efce391f59cc5058983e558747b91b"

/turf/open/water
	planet_icon_initializer = /turf/open/water
	planet_icon_source = 'code/game/turfs/open/water.dm'
	planet_icon_digest = "a259ef3b4067e4bc73a8c7c3435b4598"

/turf/open/water/beach
	planet_icon_initializer = /turf/open/water/beach
	planet_icon_source = 'code/game/turfs/open/water.dm'
	planet_icon_digest = "ea16a0b381f737ea8430560f5309685b"

/turf/open/misc/grass
	planet_icon_initializer = /turf/open/misc/grass
	planet_icon_source = 'code/game/turfs/open/grass.dm'
	planet_icon_digest = "d024ab696d3fb972ae2e1c01e0d255d9"

/turf/open/misc/grass/planet
	planet_icon_initializer = /turf/open/misc/grass/planet
	planet_icon_source = 'voidcrew/turfs/open/floor/plating/misc_plating.dm'
	planet_icon_digest = "57939856dd87f4ad6184532f4c02486a"

/turf/open/misc/grass/jungle
	planet_icon_initializer = /turf/open/misc/grass/jungle
	planet_icon_source = 'voidcrew/turfs/open/floor/plating/misc_plating.dm'
	planet_icon_digest = "7dfd13d9077de5e8e24c570779e35589"

/turf/open/misc/ice
	planet_icon_initializer = /turf/open/misc/ice
	planet_icon_source = 'code/game/turfs/open/ice.dm'
	planet_icon_digest = "c6f8c90bb4f4856d597941f1b6440fbe"

/turf/open/misc/dirt/jungle/wasteland
	planet_icon_initializer = /turf/open/misc/dirt/jungle/wasteland
	planet_icon_source = 'code/game/turfs/open/planet.dm'
	planet_icon_digest = "282c0443d7e810508231b99ec5de1705"
	planet_icon_rule = /datum/planet_icon_rule/cracked_earth

/turf/open/misc/wasteland
	planet_icon_initializer = /turf/open/misc/wasteland
	planet_icon_source = 'voidcrew/turfs/open/floor/plating/planet.dm'
	planet_icon_digest = "964b08ec667446d6372d684743a9d96a"
	planet_icon_rule = /datum/planet_icon_rule/wasteland

/turf/open/misc/dust
	planet_icon_initializer = /turf/open/misc/dust
	planet_icon_source = 'voidcrew/turfs/open/floor/plating/planet.dm'
	planet_icon_digest = "609a9bc9077415fdb17b4c9ce38ff3a7"
	planet_icon_rule = /datum/planet_icon_rule/dust

/turf/open/misc/asteroid
	planet_icon_initializer = /turf/open/misc/asteroid
	planet_icon_source = 'code/game/turfs/open/asteroid.dm'
	planet_icon_digest = "c6e4224f4429a82052234a89bdd8e62b"
	planet_icon_rule = /datum/planet_icon_rule/asteroid

/turf/open/misc/asteroid/basalt
	planet_icon_initializer = /turf/open/misc/asteroid/basalt
	planet_icon_source = 'code/game/turfs/open/asteroid.dm'
	planet_icon_digest = "aac88f90e2f2ba7027f929858197abf5"

/turf/open/misc/asteroid/sand
	planet_icon_initializer = /turf/open/misc/asteroid/sand
	planet_icon_source = 'voidcrew/turfs/open/floor/plating/asteroid.dm'
	planet_icon_digest = "0e10becfcc7758e6a97e182c998ffbe6"
	planet_icon_rule = /datum/planet_icon_rule/sand

/turf/open/misc/asteroid/sand/dark
	planet_icon_initializer = /turf/open/misc/asteroid/sand/dark
	planet_icon_source = 'voidcrew/turfs/open/floor/plating/asteroid.dm'
	planet_icon_digest = "92cbb83a892e151a5c38639c5a3f00d4"
	planet_icon_rule = /datum/planet_icon_rule/dark_sand

/turf/open/misc/asteroid/sand/beach
	planet_icon_initializer = /turf/open/misc/asteroid/sand/beach
	planet_icon_source = 'voidcrew/turfs/open/floor/plating/asteroid.dm'
	planet_icon_digest = "8f1afe4bc60481c719e7224677ecd346"
	planet_icon_rule = /datum/planet_icon_rule/beach

/turf/closed/mineral
	planet_icon_initializer = /turf/closed/mineral
	planet_icon_source = 'code/game/turfs/closed/minerals.dm'
	planet_icon_digest = "e00bb35821a2e6b2d4b22d522087e41f"

/turf/closed/mineral/gibtonite
	planet_icon_initializer = /turf/closed/mineral/gibtonite
	planet_icon_source = 'code/game/turfs/closed/minerals.dm'
	planet_icon_digest = "92e59ebdd49362e429f82719b9fa429d"

/turf/closed/mineral/random
	planet_icon_initializer = /turf/closed/mineral/random
	planet_icon_source = 'code/game/turfs/closed/minerals.dm'
	planet_icon_digest = "1baaa6273369513660bd1cc96e09fef9"

/turf/closed/wall/rust
	planet_icon_initializer = /turf/closed/wall/rust
	planet_icon_source = 'code/game/turfs/closed/wall/misc_walls.dm'
	planet_icon_digest = "cad4391e7529f0a5b45933644f4b56ed"

/turf/closed/wall/r_wall/rust
	planet_icon_initializer = /turf/closed/wall/r_wall/rust
	planet_icon_source = 'code/game/turfs/closed/wall/misc_walls.dm'
	planet_icon_digest = "771b858f91ed618abd3e3789ff1b1f8b"

/turf/closed/wall
	planet_icon_initializer = /turf/closed/wall
	planet_icon_source = 'code/game/turfs/closed/walls.dm'
	planet_icon_digest = "569c1dfa73a452d17140bae450e5111c"
