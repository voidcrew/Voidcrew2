// =============================================================================
// MYCELIAL ABYSS — BESPOKE MULTI-Z MICRO-POI LANDMARKS & SANCTUM GUARDIAN
//
// Five curated environmental-storytelling setpieces stamped deterministically
// across Z3, Z2, and Z1 by Worldgen v2, strictly clear of the docking berth,
// waterfalls, root bridges, and vertical traversal tiles:
//   1. Z3 Overgrown Survey Lookout  (expedition cache + Root-Stalker guard)
//   2. Z3 Mycologist's Drying Camp  (drying rack + spore-sap worktable)
//   3. Z2 Rope-Bridge Waystation    (terrace field supplies + lantern)
//   4. Z2 Pitcher-Tamer's Blind     (medical cache + Blight-Spitter guard)
//   5. Z1 Abandoned Abyssal Drill   (broken drill + Tap-Root + research cache + Abyssal Weaver)
// Plus Sanctum guardian setup: Red Zone hosts a wild Mycelial Sovereign on the
// Z1 Sovereign Sanctum throne; Green/Yellow place Abyssal Weaver sentries and
// a wild Heart-Mycelium shrine reliquary so every zone rewards deep descent.
// =============================================================================

/obj/structure/mycelial_landmark
	name = "mycelial landmark"
	icon = 'voidcrew/icons/obj/mycelial_abyss/sovereign.dmi'
	anchored = TRUE
	density = TRUE
	max_integrity = 120

/obj/structure/mycelial_landmark/sanctum_reliquary
	name = "sanctum reliquary"
	desc = "A gilded stone basin cradling a pulsing knot of bioluminescent crystal."
	icon_state = "sanctum_reliquary"
	light_range = 4
	light_power = 0.9
	light_color = "#7CECE0"

/obj/structure/mycelial_landmark/survey_lantern
	name = "field tripod lantern"
	desc = "A weathered survey floodlamp left running on a trickle cell."
	icon_state = "survey_lantern"
	density = FALSE
	light_range = 4
	light_power = 0.85
	light_color = "#FFD884"

/obj/structure/mycelial_landmark/drying_rack
	name = "lichen drying rack"
	desc = "A timber frame hung with neat bundles of dark gloom-lichen fronds."
	icon_state = "drying_rack"
	var/looted = FALSE

/obj/structure/mycelial_landmark/drying_rack/attack_hand(mob/living/user, list/modifiers)
	. = ..()
	if(.)
		return
	if(looted)
		balloon_alert(user, "already stripped!")
		return TRUE
	looted = TRUE
	new /obj/item/stack/gloom_lichen_fronds(get_turf(src), 4)
	balloon_alert(user, "gathered dried fronds")
	playsound(src, SFX_BANDAGE_END, 45, TRUE)
	return TRUE

/obj/structure/mycelial_landmark/broken_drill
	name = "cracked abyssal bore"
	desc = "A heavy prospecting drill seized solid by thick violet roots curling straight through its casing."
	icon_state = "broken_drill"
	max_integrity = 200
	light_range = 2
	light_power = 0.55
	light_color = "#C87CFF"

/// Stamps all 5 multi-z micro-POIs and populates the Z1 Sovereign Sanctum.
/datum/worldgen_v2/mycelial_abyss/proc/populate_landmarks_stack(
	ox,
	oy,
	z1_val,
	z2_val,
	z3_val,
	size,
	zone_band,
	list/reserved_z1,
	list/reserved_z2,
	list/reserved_z3,
)
	var/list/placed_landmarks = list()
	var/datum/rd_planet_plan/budget = rd_terrain_installed ? SSovermap.worldgen_recipe_budget : null

	budget?.check_budget(4)
	// 1) Z3 Overgrown Survey Lookout (north of dock strip, overlooking chasm)
	var/turf/z3_lookout = find_clean_landmark_pad(z3_grid, reserved_z3, wf_z3_kind, null, ox, oy, z3_val, size, dock_top_y + 8, size - 10, list(WG2_Z3_MOSS, WG2_Z3_LOAM, WG2_Z3_STONE, WG2_Z3_AMBER), list())
	if(z3_lookout)
		stamp_survey_lookout(z3_lookout, zone_band)
		placed_landmarks += "z3_survey_lookout"

	budget?.check_budget(4)
	// 2) Z3 Mycologist's Drying Camp (spaced >= 20 tiles from Lookout)
	var/turf/z3_camp = find_clean_landmark_pad(z3_grid, reserved_z3, wf_z3_kind, null, ox, oy, z3_val, size, dock_top_y + 10, size - 10, list(WG2_Z3_MOSS, WG2_Z3_LOAM, WG2_Z3_AMBER), z3_lookout ? list(z3_lookout) : list())
	if(z3_camp)
		stamp_drying_camp(z3_camp)
		placed_landmarks += "z3_drying_camp"

	budget?.check_budget(4)
	// 3) Z2 Rope-Bridge Waystation
	var/turf/z2_station = find_clean_landmark_pad(z2_grid, reserved_z2, wf_z2_kind, no_bridge_z2, ox, oy, z2_val, size, 12, size - 12, list(WG2_Z2_HUMUS, WG2_Z2_LICHEN, WG2_Z2_CRYSTAL), list())
	if(z2_station)
		stamp_bridge_waystation(z2_station)
		placed_landmarks += "z2_bridge_waystation"

	budget?.check_budget(4)
	// 4) Z2 Pitcher-Tamer's Blind (spaced >= 20 tiles from Waystation)
	var/turf/z2_blind = find_clean_landmark_pad(z2_grid, reserved_z2, wf_z2_kind, no_bridge_z2, ox, oy, z2_val, size, 12, size - 12, list(WG2_Z2_LICHEN, WG2_Z2_HUMUS, WG2_Z2_CRYSTAL), z2_station ? list(z2_station) : list())
	if(z2_blind)
		stamp_pitcher_blind(z2_blind, zone_band)
		placed_landmarks += "z2_pitcher_blind"

	budget?.check_budget(4)
	// 5) Z1 Abandoned Abyssal Drill (deep Z1 cavern outside the Sanctum)
	var/turf/z1_drill = find_clean_landmark_pad(z1_grid, reserved_z1, wf_z1_kind, null, ox, oy, z1_val, size, 12, size - 12, list(WG2_Z1_BASALT, WG2_Z1_CARPET), list())
	if(z1_drill)
		stamp_abyssal_drill(z1_drill, zone_band)
		placed_landmarks += "z1_abyssal_drill"

	budget?.check_budget(4)
	// 6) Z1 Sovereign Sanctum setpiece & zone-scaled guardian
	var/turf/sanctum_center = locate(ox + sanctum_cx - 1, oy + sanctum_cy - 1, z1_val)
	if(sanctum_center && isopenturf(sanctum_center))
		stamp_sanctum_throne(sanctum_center, zone_band)
		placed_landmarks += "z1_sovereign_sanctum"

	return placed_landmarks

/// Finds a deterministic 3x3 solid walkable pad clear of reserved traversal, waterfalls, and prior POIs.
/datum/worldgen_v2/mycelial_abyss/proc/find_clean_landmark_pad(
	list/grid,
	list/reserved,
	list/wf_kind,
	list/extra_block,
	ox,
	oy,
	z_val,
	size,
	y_min,
	y_max,
	list/valid_cells,
	list/avoid_turfs,
)
	var/datum/rd_planet_plan/budget = rd_terrain_installed ? SSovermap.worldgen_recipe_budget : null
	for(var/ly in y_min to y_max step 3)
		budget?.check_budget(2)
		for(var/lx in 12 to (size - 12) step 3)
			var/clear_3x3 = TRUE
			for(var/dy in -1 to 1)
				var/row = (ly + dy - 1) * size
				for(var/dx in -1 to 1)
					var/idx = row + lx + dx
					if(!(grid[idx] in valid_cells))
						clear_3x3 = FALSE
						break
					if((reserved && reserved[idx]) || (wf_kind && wf_kind[idx]) || (extra_block && extra_block[idx]))
						clear_3x3 = FALSE
						break
				if(!clear_3x3)
					break
			if(!clear_3x3)
				continue
			var/turf/cand = locate(ox + lx - 1, oy + ly - 1, z_val)
			if(!cand || !isopenturf(cand))
				continue
			var/too_close = FALSE
			for(var/turf/other as anything in avoid_turfs)
				if(get_dist(cand, other) < 22)
					too_close = TRUE
					break
			if(too_close)
				continue
			var/crowded = FALSE
			for(var/turf/check_t in RANGE_TURFS(1, cand))
				if(locate(/obj/structure) in check_t)
					crowded = TRUE
					break
			if(crowded)
				continue
			// Mark 3x3 reserved so later flora/POI checks stay off it
			if(reserved)
				for(var/dy in -1 to 1)
					var/row = (ly + dy - 1) * size
					for(var/dx in -1 to 1)
						reserved[row + lx + dx] = TRUE
			return cand
	return null

/datum/worldgen_v2/mycelial_abyss/proc/stamp_survey_lookout(turf/center, zone_band)
	new /obj/structure/mycelial_landmark/survey_lantern(locate(center.x - 1, center.y + 1, center.z))
	var/turf/table_t = locate(center.x + 1, center.y + 1, center.z)
	if(table_t)
		new /obj/structure/table/wood(table_t)
		var/obj/item/paper/note = new(table_t)
		note.name = "survey log"
		note.add_raw_text("Drop-line held past the second terrace. Keep off the pale pods if you're running.")
		note.update_appearance()
	var/turf/crate_t = locate(center.x, center.y, center.z)
	var/obj/structure/closet/crate/zone_loot/expedition/cache = new(crate_t)
	cache.loot_zone = zone_band
	var/turf/guard_t = locate(center.x, center.y - 1, center.z)
	if(guard_t && isopenturf(guard_t))
		var/datum/npc_spawn_context/ctx = new(src, zone_band)
		spawn_npc_in_zone(/mob/living/basic/mycelial/root_stalker, guard_t, ctx)

/datum/worldgen_v2/mycelial_abyss/proc/stamp_drying_camp(turf/center)
	new /obj/structure/mycelial_landmark/drying_rack(locate(center.x - 1, center.y, center.z))
	new /obj/structure/mycelial_landmark/survey_lantern(locate(center.x + 1, center.y + 1, center.z))
	var/turf/table_t = locate(center.x + 1, center.y, center.z)
	if(table_t)
		new /obj/structure/table/wood(table_t)
		new /obj/item/reagent_containers/cup/mycelial_sap_sac(table_t)
		new /obj/item/stack/spore_filter_poultice(table_t, 2)
	new /obj/structure/chair/stool/bamboo(locate(center.x, center.y - 1, center.z))

/datum/worldgen_v2/mycelial_abyss/proc/stamp_bridge_waystation(turf/center)
	new /obj/structure/mycelial_landmark/survey_lantern(locate(center.x - 1, center.y + 1, center.z))
	var/turf/table_t = locate(center.x, center.y + 1, center.z)
	if(table_t)
		new /obj/structure/table/wood(table_t)
		new /obj/item/pickaxe(table_t)
		new /obj/item/stack/cable_coil(table_t, 15)
	new /obj/item/tank/internals/emergency_oxygen(locate(center.x + 1, center.y, center.z))
	new /obj/structure/chair/wood(locate(center.x - 1, center.y - 1, center.z))

/datum/worldgen_v2/mycelial_abyss/proc/stamp_pitcher_blind(turf/center, zone_band)
	new /obj/structure/mycelial_landmark/survey_lantern(locate(center.x - 1, center.y - 1, center.z))
	var/turf/cache_t = locate(center.x, center.y, center.z)
	var/obj/structure/closet/crate/zone_loot/medical/cache = new(cache_t)
	cache.loot_zone = zone_band
	var/turf/pitcher_t = locate(center.x + 1, center.y + 1, center.z)
	if(pitcher_t && isopenturf(pitcher_t) && !(locate(/obj/structure) in pitcher_t))
		new /obj/structure/flora/mycelial/snap_pitcher(pitcher_t)
	var/turf/guard_t = locate(center.x - 1, center.y + 1, center.z)
	if(guard_t && isopenturf(guard_t))
		var/datum/npc_spawn_context/ctx = new(src, zone_band)
		spawn_npc_in_zone(/mob/living/basic/mycelial/blight_spitter, guard_t, ctx)

/datum/worldgen_v2/mycelial_abyss/proc/stamp_abyssal_drill(turf/center, zone_band)
	new /obj/structure/mycelial_landmark/broken_drill(locate(center.x - 1, center.y, center.z))
	new /obj/structure/mycelial_landmark/survey_lantern(locate(center.x + 1, center.y + 1, center.z))
	var/turf/cache_t = locate(center.x + 1, center.y, center.z)
	var/obj/structure/closet/crate/zone_loot/research/cache = new(cache_t)
	cache.loot_zone = zone_band
	var/turf/guard_t = locate(center.x, center.y - 1, center.z)
	if(guard_t && isopenturf(guard_t))
		var/datum/npc_spawn_context/ctx = new(src, zone_band)
		spawn_npc_in_zone(/mob/living/basic/mycelial/abyssal_weaver, guard_t, ctx)

/datum/worldgen_v2/mycelial_abyss/proc/stamp_sanctum_throne(turf/center, zone_band)
	// Twin gilded reliquaries framing the northern sanctum dais
	var/turf/left_rel = locate(center.x - 3, center.y + 2, center.z)
	var/turf/right_rel = locate(center.x + 3, center.y + 2, center.z)
	if(left_rel && isopenturf(left_rel))
		new /obj/structure/mycelial_landmark/sanctum_reliquary(left_rel)
	if(right_rel && isopenturf(right_rel))
		new /obj/structure/mycelial_landmark/sanctum_reliquary(right_rel)

	if(zone_band == ZONE_RED)
		// Wild apex boss guarding the Red-zone Sanctum throne!
		var/datum/npc_spawn_context/boss_ctx = new(src, zone_band)
		var/mob/living/basic/mycelial_sovereign/sovereign = spawn_npc_in_zone(/mob/living/basic/mycelial_sovereign, center, boss_ctx)
		if(istype(sovereign))
			sovereign.home_turf = center
	else
		// Green/Yellow Sanctum holds a rare wild Heart-Mycelium shrine guarded by Abyssal Weavers
		new /obj/item/stack/heart_mycelium(center, (zone_band == ZONE_YELLOW) ? 2 : 1)
		var/guard_count = (zone_band == ZONE_YELLOW) ? 2 : 1
		var/list/offsets = list(list(-2, -1), list(2, -1))
		for(var/i in 1 to guard_count)
			var/list/off = offsets[i]
			var/turf/gt = locate(center.x + off[1], center.y + off[2], center.z)
			if(gt && isopenturf(gt))
				var/datum/npc_spawn_context/ctx = new(src, zone_band)
				spawn_npc_in_zone(/mob/living/basic/mycelial/abyssal_weaver, gt, ctx)
