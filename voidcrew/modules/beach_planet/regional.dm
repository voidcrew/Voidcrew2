// Ground underneath the regional paintings. Reuse the island's own digging,
// wading, fishing and surfacing rules, including the shared water masks.
/turf/open/misc/asteroid/sand/beach/dense/slip
	name = "loose sand"
	desc = "Fine sand sliding down the steep side of a dune."
	baseturfs = /turf/open/misc/asteroid/sand/beach/dense
	slowdown = 1

/turf/open/misc/tidal_mud
	parent_type = /turf/open/misc/asteroid/sand/beach
	name = "tidal mud"
	desc = "Fine silt threaded with roots."
	footstep = FOOTSTEP_WATER
	barefootstep = FOOTSTEP_WATER
	clawfootstep = FOOTSTEP_WATER
	color = "#8E7F6E"
	baseturfs = /turf/open/misc/asteroid/sand/beach
	slowdown = 0.5

/turf/open/water/beach/tidal_channel
	parent_type = /turf/open/water/beach/tidal_shallows
	name = "tidal channel"
	desc = "A narrow current runs between the mud banks."
	baseturfs = /turf/open/water/beach/tidal_channel
	color = "#5F8F7F"
	tidal_wading_look = "white"
	immerse_overlay_color = "#405F50"

/turf/open/water/beach/tidal_flat
	parent_type = /turf/open/water/beach/tidal_shallows
	name = "tidal flat"
	desc = "Ankle-deep water over fine silt."
	baseturfs = /turf/open/water/beach/tidal_flat
	tidal_wading_look = "white"
	immerse_overlay_color = "#747C5B"

/turf/open/misc/saltpan
	parent_type = /turf/open/misc/asteroid/sand/beach
	name = "salt pan"
	desc = "White salt over sand."
	baseturfs = /turf/open/misc/asteroid/sand/beach

/turf/open/misc/saltpan/crust
	name = "salt crust"
	desc = "A brittle sheet of white salt."
	footstep = FOOTSTEP_LAVA
	barefootstep = FOOTSTEP_LAVA
	clawfootstep = FOOTSTEP_LAVA

/turf/open/misc/saltpan/mud
	name = "salty mud"
	desc = "Damp clay flecked with salt."
	footstep = FOOTSTEP_WATER
	barefootstep = FOOTSTEP_WATER
	clawfootstep = FOOTSTEP_WATER
	slowdown = 0.5

/turf/open/water/beach/saltpan_brine
	parent_type = /turf/open/water/beach/tidal_pond
	name = "brine"
	desc = "Pink water laps at the salt."
	baseturfs = /turf/open/water/beach/saltpan_brine
	// The painted water has a translucent fringe over sand.
	icon = 'voidcrew/icons/misc/beach.dmi'
	icon_state = "sand"
	base_icon_state = "sand"
	color = null
	tidal_wading_look = "white"
	immerse_overlay_color = "#EE9A95"

/turf/closed/massif
	parent_type = /turf/closed/indestructible/rock
	name = "mountainside"
	desc = "A sheer face of solid rock."
	baseturfs = /turf/closed/massif
	// The opaque fallback belongs under the painted slabs. On WALL_PLANE
	// it covers the irregular foot of the cliff with a rectangular shadow.
	plane = FLOOR_PLANE
	layer = LOW_FLOOR_LAYER
	icon = 'voidcrew/icons/misc/beach.dmi'
	icon_state = "sand"
	color = "#433D39"

// A closed turf takes the bump before its contents. Forward it to the same
// two cave entrance objects that a walkable cliff approach would hit.
/turf/closed/massif/Bumped(atom/movable/arrived)
	. = ..()
	var/obj/structure/tidal_cave_mouth/entrance = locate() in src
	entrance?.Bumped(arrived)

/obj/structure/flora/tree/jungle/mangrove
	name = "mangrove"
	desc = "A tangle of stilt roots holds the trunk above the tide."
	/// The reflection belongs to the original shore, even if the tree moves.
	var/reflection

/obj/structure/flora/tree/jungle/mangrove/proc/lose_reflection(datum/source, atom/old_loc)
	SIGNAL_HANDLER
	UnregisterSignal(src, list(COMSIG_MOVABLE_MOVED, COMSIG_QDELETING))
	var/turf/shore = isturf(old_loc) ? old_loc : get_turf(src)
	if(!shore?.z || shore.z > length(GLOB.ground_paintings))
		return
	shore.cut_overlay(reflection)
	for(var/datum/ground_painting/painting as anything in GLOB.ground_paintings[shore.z])
		var/place = painting.place_of(shore)
		if(place)
			LAZYREMOVE(painting.fixed[place], reflection)
			LAZYREMOVE(painting.worn[place], reflection)
	reflection = null

/obj/structure/flora/tree/jungle/tree_fern
	name = "tree fern"
	desc = "Broad fronds curl out from a hairy trunk."

/obj/structure/flora/tree/jungle/lichen
	name = "lichen tree"
	desc = "Pale lichen hangs from the branches."

/obj/structure/flora/tidal_roots
	name = "mangrove roots"
	desc = "Thick roots knotted together."
	density = TRUE
	can_uproot = FALSE
	flora_flags = FLORA_WOODEN
	harvest_verb = "cut"
	harvest_message_med = "You cut through the roots."
	product_types = list(/obj/item/grown/log/tree = 1)
	delete_on_harvest = TRUE

/// One two-tile trunk with one harvest and no invisible second half left behind.
/obj/structure/flora/tidal_roots/log
	name = "fallen trunk"
	desc = "A fallen tree, soft with rot."
	bound_width = 64
	harvest_message_med = "You cut up the trunk."

/// Secondary sprites that go away when the rock is mined.
/obj/effect/overlay/tidal_scenery/attached/proc/attach_to_rock(obj/rock)
	if(rock)
		RegisterSignal(rock, COMSIG_QDELETING, PROC_REF(lose_rock))

/obj/effect/overlay/tidal_scenery/attached/proc/lose_rock()
	SIGNAL_HANDLER
	qdel(src)

/// The object record holds the art. Choose collision and harvesting from the
/// sheet and state before the common drawing code applies that art.
/datum/worldgen_v2/tidal/proc/regional_object(list/entry, turf/spot, zone_band)
	var/sheet = entry[3]
	var/state = entry[4]
	var/obj/structure/flora/rock/tidal_boulder/rock
	switch(sheet)
		if("hero_mangrove", "mangroves")
			var/obj/structure/flora/tree/jungle/mangrove/tree = new(spot)
			if(findtext(state, "snag") == 1)
				tree.name = "snag"
				tree.desc = "The tide has stripped the bark away."
			return tree
		if("mangrove_bits")
			if(findtext(state, "tangle") == 1)
				return new /obj/structure/flora/tidal_roots(spot)
		if("hero_tree", "cloudforest_tree")
			return new /obj/structure/flora/tree/jungle/lichen(spot)
		if("hero_fern", "cloudforest_fern_low")
			if(findtext(state, "sapling") != 1)
				return new /obj/structure/flora/tree/jungle/tree_fern(spot)
		if("cloudforest_log")
			return new /obj/structure/flora/tidal_roots/log(spot)
		if("cloudforest_rock", "cloudforest_rock_small")
			rock = new(spot)
			rock.name = "mossy boulder"
			rock.desc = "A cushion of moss covers the stone."
		if("blacksand_rocks", "hero_obsidian")
			rock = new(spot)
			if(findtext(state, "obsidian") == 1)
				rock.name = "obsidian"
				rock.desc = "Black glass with sharp, curved edges."
			else
				rock.name = "basalt hummock"
				rock.desc = "A lump of basalt shot through with ore."
		if("saltpan_nodes")
			rock = new(spot)
			rock.name = "salt crystals"
			rock.desc = "A cluster of thick salt crystals."
		if("saltpan_fx")
			// The waterline immediately precedes its tower or knob in the row.
			if(findtext(state, "lap") == 1)
				return new /obj/effect/overlay/tidal_scenery/attached(spot)
		if("saltpan_tufa", "saltpan_bits")
			if(sheet == "saltpan_tufa" || findtext(state, "knob") == 1)
				rock = new /obj/structure/flora/rock/tidal_boulder/standing(spot)
				rock.name = sheet == "saltpan_tufa" ? "tufa tower" : "tufa knob"
				rock.desc = "Pale, porous stone rises from the brine."
				var/obj/effect/overlay/tidal_scenery/attached/lap = locate() in spot
				lap?.attach_to_rock(rock)
		if("saltpan_tufa_tops", "coral")
			// Each head has one solid centre and up to two smaller branches.
			if(sheet == "coral" && entry[7] > 3.09)
				rock = new /obj/structure/flora/rock/tidal_boulder/standing(spot)
				rock.name = "coral head"
				rock.desc = "A knobbly head of coral breaks the surface."
			else
				var/obj/effect/overlay/tidal_scenery/attached/piece = new(spot)
				piece.attach_to_rock(locate(/obj/structure/flora/rock/tidal_boulder/standing) in spot)
				return piece
	if(!rock)
		return new /obj/effect/overlay/tidal_scenery(spot)
	rock.ore_zone = zone_band
	return rock

/// Rock shown on the floor as part of the tube opening. The walk-in remains
/// open on the south side and has no connection to the cave level.
/obj/structure/tidal_cliff/lava_tube
	name = "basalt rim"
	desc = "A broken lip of basalt."
	icon = null
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT

/datum/worldgen_v2/tidal/proc/regional_ground(list/look, turf/spot, appearance, datum/ground_painting/painting)
	switch(look[1])
		if("mangrove_mud")
			// The southwest quarter ends at this tile's centre. Its northeast
			// sample (fourth digit) distinguishes soft mud from firm ground.
			if(!look[3] && !look[4] && istype(spot, /turf/open/misc/tidal_mud) && copytext(look[2], 4, 5) == "2")
				var/turf/open/mud = spot
				mud.slowdown = 1
		if("mangrove_reflect")
			var/obj/structure/flora/tree/jungle/mangrove/tree = locate() in spot
			if(tree)
				tree.reflection = appearance
				tree.RegisterSignals(tree, list(COMSIG_MOVABLE_MOVED, COMSIG_QDELETING), TYPE_PROC_REF(/obj/structure/flora/tree/jungle/mangrove, lose_reflection))
		if("blacksand_tube", "blacksand_pits")
			var/mouth = look[1] == "blacksand_tube"
			var/radius = mouth ? 2 : 1
			for(var/dy in -radius to radius)
				for(var/dx in -radius to radius)
					if(mouth && dy <= 0 && abs(dx) <= 1)
						continue
					var/turf/rim = locate(spot.x + dx, spot.y + dy, spot.z)
					if(isopenturf(rim) && painting.place_of(rim))
						new /obj/structure/tidal_cliff/lava_tube(rim)
