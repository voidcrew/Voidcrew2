/// One declaration covers exact turf paths with the same constructor contract.
/datum/rd_certified_class
	var/vertical = "solid"
	var/list/paths
	var/list/icon_states
	var/list/emitting
	var/evidence = "probe"
	/// Old engines only know these historical v2/v3 classes. New declarations leave this zero.
	var/legacy_version = 0

/datum/rd_certified_class/New(list/types, list/states, list/sources, kind = "probe", version = 0, vertical = "solid")
	paths = types
	icon_states = states
	emitting = sources
	evidence = kind
	legacy_version = version
	src.vertical = vertical

/datum/rd_certified_class/proc/certify(turf/path)
	var/list/claim = list("icon_states" = icon_states, "emitting" = emitting, "evidence" = evidence)
	if(evidence == "probe")
		claim["probe"] = rd_probe_class(path, 2, src)
	return RD_CALL("rd_class_certify")(path, claim)

/proc/rd_numbered_icon_states(prefix, first, last, include_base = FALSE)
	var/list/states = list()
	if(include_base)
		states += prefix
	for(var/index in first to last)
		states += "[prefix][index]"
	return states

/// Preserve historical image handle order across engine versions. Banks and
/// mineral walls have worker obligations (light, ore, border and smoothing)
/// beyond the constructor row measured by the original floor probes.
/proc/rd_class_declarations()
	var/static/list/by_path
	if(!by_path)
		var/list/basalt = rd_numbered_icon_states("basalt", 0, 12, TRUE)
		var/list/snow = rd_numbered_icon_states("snow", 0, 12, TRUE)
		var/list/groups = list(
			new /datum/rd_certified_class(list(/turf/open/misc/asteroid/basalt, /turf/open/misc/asteroid/basalt/lava_land_surface), basalt, list("basalt1", "basalt2", "basalt3", "basalt5", "basalt9"), "reviewed", 3),
			new /datum/rd_certified_class(list(/turf/open/misc/asteroid/snow/icemoon/breathable), snow, null, "reviewed", 3),
			new /datum/rd_certified_class(list(/turf/closed/mineral/random/volcanic/voidcrew, /turf/closed/mineral/random/high_chance/volcanic/voidcrew, /turf/closed/mineral/random/snow), null, null, "reviewed", 3),
			new /datum/rd_certified_class(list(/turf/open/floor/plating/mossy_stone), null, null, "reviewed", 2),
			new /datum/rd_certified_class(list(/turf/open/floor/plating/rubble), list("rubblefull", "rubbleslab", "rubbleplate", "rubblepillar"), null, "reviewed", 2),
			new /datum/rd_certified_class(list(/turf/open/floor/plating/tunnel), list("tunnelintact", "tunneldirty", "tunnelrusty", "tunnelchess", "tunnelchess2", "tunnelhole", "tunnelwastelandfull", "tunnelwastelandfullvar", "tunnelwasteland"), null, "reviewed", 2),
			new /datum/rd_certified_class(list(/turf/open/misc/asteroid/planetary_basalt/lava_land_surface), basalt, null, "reviewed", 2),
			new /datum/rd_certified_class(list(/turf/open/misc/asteroid/snow/breathable), snow, null, "reviewed", 2),
			new /datum/rd_certified_class(list(/turf/open/misc/asteroid/sand/beach, /turf/open/misc/asteroid/sand/beach/dense), null, null, "reviewed", 2),
			new /datum/rd_certified_class(list(/turf/open/misc/dirt/dry), null, null, "probe", 2),
			new /datum/rd_certified_class(list(/turf/open/misc/dirt/jungle, /turf/open/misc/dirt/jungle/dark), null, null, "reviewed", 2),
			new /datum/rd_certified_class(list(/turf/open/misc/dirt/jungle/wasteland), rd_numbered_icon_states("wasteland", 0, 12, TRUE), null, "reviewed", 2),
			new /datum/rd_certified_class(list(/turf/open/misc/dirt/snow), null, null, "reviewed", 2),
			new /datum/rd_certified_class(list(/turf/open/misc/dust), rd_numbered_icon_states("dust", 1, 2), null, "reviewed", 2),
			new /datum/rd_certified_class(list(/turf/open/misc/wasteland), rd_numbered_icon_states("wasteland", 1, 33), null, "reviewed", 2),
		)
		by_path = list()
		for(var/datum/rd_certified_class/group as anything in groups)
			for(var/path in group.paths)
				if(by_path[path])
					throw EXCEPTION("Duplicate RustDream image declaration for [path]")
				by_path[path] = group
	return by_path

/proc/rd_v2_image_classes()
	var/static/list/paths
	if(!paths)
		paths = list()
		var/list/groups = rd_class_declarations()
		for(var/path in groups)
			var/datum/rd_certified_class/group = groups[path]
			if(group.legacy_version == 2)
				paths += path
	return paths

/proc/rd_local_image_classes()
	var/static/list/legacy
	if(rd_has("level_certify"))
		return SSrd_planet_tiles.certified_classes
	if(!legacy)
		legacy = list()
		var/list/groups = rd_class_declarations()
		for(var/path in groups)
			var/datum/rd_certified_class/group = groups[path]
			if(group.legacy_version)
				legacy[path] = TRUE
	return legacy

/proc/rd_probe_icon_domain(atom/path)
	var/datum/rd_certified_class/group = rd_class_declarations()[path]
	return group?.icon_states
