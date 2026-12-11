/// One declaration covers exact turf paths with the same constructor contract.
/datum/rd_certified_class
	var/vertical = "solid"
	var/see_through = FALSE
	var/mutable_appearance/static_overlay
	var/list/paths
	var/list/icon_states
	var/list/emitting
	var/evidence = "probe"
	/// Old engines only know these historical v2/v3 classes. New declarations leave this zero.
	var/legacy_version = 0

/datum/rd_certified_class/New(list/types, list/states, list/sources, kind = "probe", version = 0, vertical = "solid", see_through = FALSE, mutable_appearance/static_overlay = null)
	paths = types
	icon_states = states
	emitting = sources
	evidence = kind
	legacy_version = version
	src.vertical = vertical
	src.see_through = see_through
	src.static_overlay = static_overlay

/datum/rd_certified_class/proc/certify(turf/path)
	var/list/claim = list("icon_states" = icon_states, "emitting" = emitting, "evidence" = evidence)
	var/list/smoothed = smoothed_appearance(path)
	if(smoothed)
		claim["smoothed"] = smoothed
	if(static_overlay)
		claim["static_overlay"] = static_overlay
	if(evidence == "probe")
		claim["probe"] = rd_probe_class(path, 2, src)
	return RD_CALL("rd_class_certify")(path, claim)

/datum/rd_certified_class/proc/smoothed_appearance(turf/path)
	return null

/// All fields are class constants. The worker supplies only the junction.
/datum/rd_certified_class/bitmask
	var/matrix/shared_transform
	var/smoothing_icon
	var/no_rock_mask

/datum/rd_certified_class/bitmask/New(list/types, matrix/transform, no_mask = FALSE, icon_override)
	..(types)
	shared_transform = transform
	no_rock_mask = no_mask
	smoothing_icon = icon_override

/datum/rd_certified_class/bitmask/smoothed_appearance(turf/path)
	return list("icon" = smoothing_icon || initial(path.icon), "transform" = shared_transform,
		"no_rock_mask" = no_rock_mask, "smoothing_groups" = initial(path.smoothing_groups),
		"canSmoothWith" = initial(path.canSmoothWith))

/// Optional module hook allowing planet modules to register certified turf classes
/// without editing certified_classes.dm.
/datum/rd_certified_class_provider

/datum/rd_certified_class_provider/proc/declarations()
	return list()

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
			new /datum/rd_certified_class(list(/turf/closed/mineral/random/volcanic/voidcrew, /turf/closed/mineral/random/high_chance/volcanic/voidcrew, /turf/closed/mineral/random/snow, /turf/closed/mineral/random/beach), null, null, "reviewed", 3),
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
		if(rd_has("level_smoothed"))
			groups += new /datum/rd_certified_class/bitmask(list(
				/turf/open/misc/mycelial/canopy_loam, /turf/open/misc/mycelial/canopy_moss,
				/turf/open/misc/mycelial/canopy_stone, /turf/open/misc/mycelial/amber_meadow,
				/turf/open/misc/mycelial/humus_loam, /turf/open/misc/mycelial/gloom_lichen,
				/turf/open/misc/mycelial/crystal_terrace, /turf/open/misc/mycelial/abyss_basalt,
				/turf/open/misc/mycelial/sanctum_floor, /turf/open/misc/mycelial/spore_carpet),
				TRANSLATE_MATRIX(LARGE_TURF_SMOOTHING_X_OFFSET, LARGE_TURF_SMOOTHING_Y_OFFSET))
			groups += new /datum/rd_certified_class/bitmask(list(
				/turf/closed/mineral/mycelial/terrace, /turf/closed/mineral/mycelial/abyss), matrix(), TRUE)
			groups += new /datum/rd_certified_class/bitmask(list(
				/turf/open/misc/grass/planet),
				TRANSLATE_MATRIX(LARGE_TURF_SMOOTHING_X_OFFSET, LARGE_TURF_SMOOTHING_Y_OFFSET),
				FALSE, 'icons/turf/floors/grass.dmi')
		groups += new /datum/rd_certified_class(list(/turf/open/water/beach/planet, /turf/open/water/beach/deep/planet), null, null, "probe", 0)
		if(rd_has("level_eager_certify"))
			groups += new /datum/rd_certified_class(list(
				/turf/closed/mineral/random/jungle,
				/turf/closed/mineral/random/high_chance/wasteland), null, null, "reviewed", 0)
			if(rd_has("level_smoothed"))
				groups += new /datum/rd_certified_class/bitmask(list(
					/turf/open/misc/grass/jungle),
					TRANSLATE_MATRIX(LARGE_TURF_SMOOTHING_X_OFFSET, LARGE_TURF_SMOOTHING_Y_OFFSET),
					FALSE, 'icons/turf/floors/junglegrass.dmi')
			groups += new /datum/rd_certified_class(list(
				/turf/open/floor/wood/yew/planet,
				/turf/open/misc/ice/planet,
				/turf/open/water/jungle/planet), null, null, "probe", 0)
		for(var/provider_type in subtypesof(/datum/rd_certified_class_provider))
			var/datum/rd_certified_class_provider/provider = new provider_type
			var/list/extra = provider.declarations()
			if(islist(extra))
				groups += extra
			qdel(provider)
		by_path = list()
		for(var/datum/rd_certified_class/group as anything in groups)
			for(var/path in group.paths)
				if(by_path[path])
					throw EXCEPTION("Duplicate RustDream image declaration for [path]")
				by_path[path] = group
	return by_path

/// Plain planetary floors may share the image contract of a known base. A
/// data-only descendant must still pass the exact-class constructor probe.
/// Never infer a lighting, mineral, smoothing, air or vertical hook from two
/// random samples. Those contracts have additional worker obligations.
/datum/controller/subsystem/rd_planet_tiles/proc/discover_image_class(turf/open/path, list/recipe)
	var/list/groups = rd_class_declarations()
	if(groups[path] || (path in discovered_classes))
		return
	discovered_classes[path] = "checking"
	if(!ispath(path, /turf/open) || !initial(path.planetary_atmos) || initial(path.blocks_air) || initial(path.density) || initial(path.requires_activation))
		discovered_classes[path] = "requires an inactive, passable open planetary floor"
		return
	if(initial(path.opacity) || initial(path.space_lit) || initial(path.uses_integrity))
		discovered_classes[path] = "has opacity, starlight or integrity"
		return
	if((initial(path.smoothing_flags) & USES_SMOOTHING) || (initial(path.light_range) && initial(path.light_power)) || (vertical_classes?[path] && vertical_classes[path] != "solid"))
		discovered_classes[path] = "needs lighting, smoothing or a vertical handler"
		return
	var/turf/base = initial(path.parent_type)
	while(ispath(base, /turf/open) && !groups[base] && base != /turf/open/misc)
		base = initial(base.parent_type)
	if(!ispath(base, /turf/open))
		discovered_classes[path] = "no compatible open base"
		return
	var/datum/rd_certified_class/parent_group = groups[base]
	if(parent_group && (!certified_classes[base] || length(parent_group.emitting) || parent_group.smoothed_appearance(base) || parent_group.vertical != "solid"))
		discovered_classes[path] = "base [base] lacks an ordinary certified image"
		return
	if(!RD_CALL("rd_image_inherits_code")(path, base))
		discovered_classes[path] = "adds methods or a compiled field initializer below [base]"
		return
	var/list/states = list()
	for(var/list/ticket as anything in recipe["icon_variants"])
		states |= ticket[2]
	var/datum/rd_certified_class/claim = new(list(path), length(states) ? states : null)
	var/result = claim.certify(path)
	if(result != TRUE)
		discovered_classes[path] = result
		rd_route_decline("terrain class [path] not certified, initialised one at a time: [result]")
		qdel(claim)
		return
	if(rd_has("level_vertical") && !vertical_classes[path])
		RD_CALL("rd_class_vertical")(path, "solid")
		vertical_classes[path] = "solid"
	groups[path] = claim
	certified_classes[path] = TRUE
	discovered_classes[path] = "certified"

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
