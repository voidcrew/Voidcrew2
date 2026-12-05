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
		suffix = length(rule.suffixes) == 1 ? rule.suffixes[1] : pick(rule.suffixes)
	else
		suffix = rand(rule.first, rule.last)
	icon_state = "[rule.base_state(src)][suffix]"

/turf/open
	planet_icon_initializer = /turf/open

/turf/open/floor
	planet_icon_initializer = /turf/open/floor

/turf/open/floor/plating/rust
	planet_icon_initializer = /turf/open/floor/plating/rust

/turf/open/floor/plating/rubble
	planet_icon_initializer = /turf/open/floor/plating/rubble
	planet_icon_rule = /datum/planet_icon_rule/rubble

/turf/open/floor/plating/tunnel
	planet_icon_initializer = /turf/open/floor/plating/tunnel
	planet_icon_rule = /datum/planet_icon_rule/tunnel

/turf/open/lava
	planet_icon_initializer = /turf/open/lava

/turf/open/water
	planet_icon_initializer = /turf/open/water

/turf/open/water/beach
	planet_icon_initializer = /turf/open/water/beach

/turf/open/misc/grass
	planet_icon_initializer = /turf/open/misc/grass

/turf/open/misc/ice
	planet_icon_initializer = /turf/open/misc/ice

/turf/open/misc/dirt/jungle/wasteland
	planet_icon_initializer = /turf/open/misc/dirt/jungle/wasteland
	planet_icon_rule = /datum/planet_icon_rule/cracked_earth

/turf/open/misc/wasteland
	planet_icon_initializer = /turf/open/misc/wasteland
	planet_icon_rule = /datum/planet_icon_rule/wasteland

/turf/open/misc/dust
	planet_icon_initializer = /turf/open/misc/dust
	planet_icon_rule = /datum/planet_icon_rule/dust

/turf/open/misc/asteroid
	planet_icon_initializer = /turf/open/misc/asteroid
	planet_icon_rule = /datum/planet_icon_rule/asteroid

/turf/open/misc/asteroid/basalt
	planet_icon_initializer = /turf/open/misc/asteroid/basalt

/turf/open/misc/asteroid/sand
	planet_icon_initializer = /turf/open/misc/asteroid/sand
	planet_icon_rule = /datum/planet_icon_rule/sand

/turf/open/misc/asteroid/sand/dark
	planet_icon_initializer = /turf/open/misc/asteroid/sand/dark
	planet_icon_rule = /datum/planet_icon_rule/dark_sand

/turf/open/misc/asteroid/sand/beach
	planet_icon_initializer = /turf/open/misc/asteroid/sand/beach
	planet_icon_rule = /datum/planet_icon_rule/beach

/turf/closed/mineral
	planet_icon_initializer = /turf/closed/mineral

/turf/closed/mineral/gibtonite
	planet_icon_initializer = /turf/closed/mineral/gibtonite

/turf/closed/mineral/random
	planet_icon_initializer = /turf/closed/mineral/random

/turf/closed/wall/rust
	planet_icon_initializer = /turf/closed/wall/rust

/turf/closed/wall/r_wall/rust
	planet_icon_initializer = /turf/closed/wall/r_wall/rust
