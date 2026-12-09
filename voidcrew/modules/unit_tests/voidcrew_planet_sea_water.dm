/**
 * # Planet beach sea water
 *
 * Verifies that planet beach sea turfs (/turf/open/water/beach/planet and
 * /turf/open/water/beach/deep/planet) share the beach planet's atmosphere,
 * leave the shared ruin/shuttle /turf/open/water/beach types untouched, and
 * behave identically to beach sand on a sealed-room airlock breach.
 */
/datum/unit_test/voidcrew_planet_sea_base
	abstract_type = /datum/unit_test/voidcrew_planet_sea_base
	var/list/room_originals = list()

/datum/unit_test/voidcrew_planet_sea_base/proc/save_room()
	room_originals = list()
	for(var/turf/spot as anything in block(run_loc_floor_bottom_left, run_loc_floor_top_right))
		room_originals += list(list(spot.x, spot.y, spot.z, spot.type, islist(spot.baseturfs) ? spot.baseturfs.Copy() : spot.baseturfs))

/datum/unit_test/voidcrew_planet_sea_base/proc/restore_room()
	for(var/list/record as anything in room_originals)
		var/turf/spot = locate(record[1], record[2], record[3])
		for(var/atom/movable/thing in spot.contents)
			if(!QDELETED(thing) && !istype(thing, /obj/effect/landmark) && !istype(thing, /obj/effect/dummy/lighting_obj))
				qdel(thing, force = TRUE)
		spot.ChangeTurf(record[4], record[5], flags = CHANGETURF_IGNORE_AIR | CHANGETURF_RECALC_ADJACENT)
	for(var/list/record as anything in room_originals)
		var/turf/spot = locate(record[1], record[2], record[3])
		spot.air_update_turf(update = FALSE, remove = FALSE)
	room_originals = list()

/datum/unit_test/voidcrew_planet_sea_base/Destroy()
	restore_room()
	return ..()

/datum/unit_test/voidcrew_planet_sea_base/proc/room_turf(dx, dy)
	return locate(run_loc_floor_bottom_left.x + dx, run_loc_floor_bottom_left.y + dy, run_loc_floor_bottom_left.z)

/datum/unit_test/voidcrew_planet_sea_base/proc/cycle_turfs(list/turfs, steps = 1)
	for(var/i in 1 to steps)
		SSair.times_fired += 1
		for(var/turf/open/spot in turfs)
			spot.process_cell(SSair.times_fired)

/datum/unit_test/voidcrew_planet_sea_base/air

/datum/unit_test/voidcrew_planet_sea_base/air/Run()
	save_room()

	// Shared types used in ruins/shuttles must remain non-planetary.
	var/turf/open/water/beach/shared_shallow = room_turf(0, 0).ChangeTurf(/turf/open/water/beach, flags = CHANGETURF_RECALC_ADJACENT)
	var/turf/open/water/beach/deep/shared_deep = room_turf(1, 0).ChangeTurf(/turf/open/water/beach/deep, flags = CHANGETURF_RECALC_ADJACENT)
	TEST_ASSERT(!shared_shallow.planetary_atmos, "Shared /turf/open/water/beach must keep planetary_atmos = FALSE")
	TEST_ASSERT(!shared_deep.planetary_atmos, "Shared /turf/open/water/beach/deep must keep planetary_atmos = FALSE")
	TEST_ASSERT(!shared_shallow.has_shared_planet_air(), "Shared /turf/open/water/beach must keep private air")
	TEST_ASSERT(!shared_deep.has_shared_planet_air(), "Shared /turf/open/water/beach/deep must keep private air")

	// Planet sea types and neighbouring beach land turfs must match in air and subtype hierarchy.
	var/turf/open/sand = room_turf(1, 2).ChangeTurf(/turf/open/misc/asteroid/sand/beach, flags = CHANGETURF_IGNORE_AIR | CHANGETURF_RECALC_ADJACENT)
	var/turf/open/sand_dense = room_turf(1, 3).ChangeTurf(/turf/open/misc/asteroid/sand/beach/dense, flags = CHANGETURF_IGNORE_AIR | CHANGETURF_RECALC_ADJACENT)
	var/turf/open/grass = room_turf(1, 4).ChangeTurf(/turf/open/misc/grass/planet, flags = CHANGETURF_IGNORE_AIR | CHANGETURF_RECALC_ADJACENT)
	var/turf/open/sea = room_turf(2, 2).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR | CHANGETURF_RECALC_ADJACENT)
	var/turf/open/deep_sea = room_turf(3, 2).ChangeTurf(/turf/open/water/beach/deep/planet, flags = CHANGETURF_IGNORE_AIR | CHANGETURF_RECALC_ADJACENT)

	TEST_ASSERT(istype(sea, /turf/open/water/beach), "Planet shallow sea must be a subtype of /turf/open/water/beach")
	TEST_ASSERT(istype(deep_sea, /turf/open/water/beach/deep), "Planet deep sea must be a subtype of /turf/open/water/beach/deep")
	TEST_ASSERT_EQUAL(initial(sea.baseturfs), /turf/open/water/beach/planet, "Planet shallow sea has wrong initial baseturfs")
	TEST_ASSERT_EQUAL(initial(deep_sea.baseturfs), /turf/open/water/beach/deep/planet, "Planet deep sea has wrong initial baseturfs")
	TEST_ASSERT_EQUAL(rd_image_baseturfs(/turf/open/water/beach/planet), /turf/open/water/beach/planet, "Planet shallow sea has wrong image baseturfs")
	TEST_ASSERT_EQUAL(rd_image_baseturfs(/turf/open/water/beach/deep/planet), /turf/open/water/beach/deep/planet, "Planet deep sea has wrong image baseturfs")

	for(var/turf/open/spot in list(sand, sand_dense, grass, sea, deep_sea))
		TEST_ASSERT(spot.planetary_atmos, "[spot.type] is not planetary_atmos")
		TEST_ASSERT_EQUAL(spot.initial_gas_mix, OPENTURF_DEFAULT_ATMOS, "[spot.type] gas string differs from beach land")
		TEST_ASSERT_EQUAL(spot.air.temperature, sand.air.temperature, "[spot.type] temperature differs from beach sand")
		TEST_ASSERT_EQUAL(spot.air.return_pressure(), sand.air.return_pressure(), "[spot.type] pressure differs from beach sand")
		TEST_ASSERT_EQUAL(spot.air.gases[/datum/gas/oxygen][MOLES], sand.air.gases[/datum/gas/oxygen][MOLES], "[spot.type] O2 differs from beach sand")
		TEST_ASSERT_EQUAL(spot.air.gases[/datum/gas/nitrogen][MOLES], sand.air.gases[/datum/gas/nitrogen][MOLES], "[spot.type] N2 differs from beach sand")

	if(planetary_atmos_shared_mix_enabled())
		var/datum/gas_mixture/shared = GLOB.planetary_shared_turf_air[OPENTURF_DEFAULT_ATMOS]
		TEST_ASSERT_EQUAL(sea.air, shared, "Planet shallow sea did not use shared planetary air")
		TEST_ASSERT_EQUAL(deep_sea.air, shared, "Planet deep sea did not use shared planetary air")
		TEST_ASSERT_EQUAL(sea.air, sand.air, "Planet shallow sea air differs from adjacent sand")

		// Calm shoreline: a LINDA cycle across sand + shallow + deep sea materializes nothing.
		for(var/turf/open/spot in list(sand, sea, deep_sea))
			spot.immediate_calculate_adjacent_turfs()
		SSair.add_to_active(sea)
		cycle_turfs(list(sand, sea, deep_sea), 2)
		TEST_ASSERT(!sea.excited_group && !deep_sea.excited_group && !sand.excited_group, "Calm shoreline formed an excited group")
		TEST_ASSERT_EQUAL(sea.air, shared, "Calm shoreline LINDA cycle materialized shallow sea")
		TEST_ASSERT_EQUAL(deep_sea.air, shared, "Calm shoreline LINDA cycle materialized deep sea")

	// Fishing safe-turf tables must keep planet sea types in ocean tables and out of river tables.
	var/datum/fish_source/beach_src = GLOB.preset_fish_sources[/datum/fish_source/ocean/beach]
	var/datum/fish_source/ocean_src = GLOB.preset_fish_sources[/datum/fish_source/ocean]
	var/datum/fish_source/river_src = GLOB.preset_fish_sources[/datum/fish_source/river]
	TEST_ASSERT(is_type_in_typecache(sea, beach_src.associated_safe_turfs), "Beach fish source lost safe turf for planet sea")
	TEST_ASSERT(is_type_in_typecache(deep_sea, ocean_src.associated_safe_turfs), "Ocean fish source lost safe turf for planet deep sea")
	TEST_ASSERT(!is_type_in_typecache(sea, river_src.associated_safe_turfs), "River fish source mistakenly accepts planet sea")
	TEST_ASSERT(!is_type_in_typecache(deep_sea, river_src.associated_safe_turfs), "River fish source mistakenly accepts planet deep sea")

/datum/unit_test/voidcrew_planet_sea_base/breach

/datum/unit_test/voidcrew_planet_sea_base/breach/proc/run_breach_trial(exterior_type, contaminant_mix)
	// Build a 5x5 layout:
	//   x=0: left wall
	//   x=1, y=1..3: sealed room interior (1x3 plating, capped by walls at y=0, y=4)
	//   x=2, y=0..4: dividing wall with airlock at (2, 2)
	//   x=3..4, y=0..4: exterior planet turf (sand or planet sea)
	var/list/all_open = list()
	for(var/dx in 0 to 4)
		for(var/dy in 0 to 4)
			var/turf/spot = room_turf(dx, dy)
			for(var/atom/movable/thing in spot.contents)
				if(!QDELETED(thing) && !istype(thing, /obj/effect/landmark) && !istype(thing, /obj/effect/dummy/lighting_obj))
					qdel(thing, force = TRUE)
			if(dx == 0 || (dx == 1 && (dy == 0 || dy == 4)) || (dx == 2 && dy != 2))
				spot.ChangeTurf(/turf/closed/wall, flags = CHANGETURF_IGNORE_AIR)
			else if(dx == 1 || (dx == 2 && dy == 2))
				var/turf/open/interior = spot.ChangeTurf(/turf/open/floor/plating/airless, flags = CHANGETURF_IGNORE_AIR)
				if(contaminant_mix)
					interior.atmos_spawn_air(contaminant_mix)
				all_open += interior
			else
				var/turf/open/outside = spot.ChangeTurf(exterior_type, flags = CHANGETURF_IGNORE_AIR)
				all_open += outside

	var/turf/open/door_turf = room_turf(2, 2)
	var/turf/open/cabin = room_turf(1, 2)
	var/turf/open/exterior = room_turf(3, 2)
	var/obj/machinery/door/airlock/instant/door = new(door_turf)
	for(var/turf/spot as anything in block(run_loc_floor_bottom_left, run_loc_floor_top_right))
		spot.immediate_calculate_adjacent_turfs()
	TEST_ASSERT(!LAZYACCESS(cabin.atmos_adjacent_turfs, door_turf), "Closed airlock leaked air before breach")

	// Opening the airlock exposes the sealed interior to the exterior planet atmosphere.
	door.open(forced = TRUE)
	door_turf.immediate_calculate_adjacent_turfs()
	for(var/dir in GLOB.cardinals)
		var/turf/nb = get_step(door_turf, dir)
		nb?.immediate_calculate_adjacent_turfs()
	TEST_ASSERT(LAZYACCESS(cabin.atmos_adjacent_turfs, door_turf), "Opened airlock did not connect cabin to doorway")
	TEST_ASSERT(LAZYACCESS(door_turf.atmos_adjacent_turfs, exterior), "Opened airlock did not connect doorway to [exterior_type]")

	SSair.add_to_active(cabin)
	SSair.add_to_active(door_turf)
	SSair.add_to_active(exterior)
	cycle_turfs(all_open, 30)

	var/list/snapshot = list(
		"pressure" = round(cabin.air.return_pressure(), 0.01),
		"temp" = round(cabin.air.temperature, 0.01),
		"o2" = round(cabin.air.gases[/datum/gas/oxygen]?[MOLES] || 0, 0.01),
		"n2" = round(cabin.air.gases[/datum/gas/nitrogen]?[MOLES] || 0, 0.01),
		"co2" = round(cabin.air.gases[/datum/gas/carbon_dioxide]?[MOLES] || 0, 0.01),
	)
	qdel(door, force = TRUE)
	return snapshot

/datum/unit_test/voidcrew_planet_sea_base/breach/Run()
	save_room()
	var/datum/gas_mixture/shared = planetary_atmos_shared_mix_enabled() ? GLOB.planetary_shared_turf_air[OPENTURF_DEFAULT_ATMOS] : null
	var/shared_moles_before = shared?.total_moles()

	// Case 1: Vacuum hull airlock opened onto beach sand vs planet shallow & deep sea.
	var/list/sand_vac = run_breach_trial(/turf/open/misc/asteroid/sand/beach, null)
	var/list/sea_vac = run_breach_trial(/turf/open/water/beach/planet, null)
	var/list/deep_vac = run_breach_trial(/turf/open/water/beach/deep/planet, null)
	TEST_ASSERT(sand_vac["pressure"] > 50, "Beach sand did not pressurize breached vacuum room (got [sand_vac["pressure"]] kPa)")
	for(var/field in list("pressure", "temp", "o2", "n2"))
		TEST_ASSERT_EQUAL(sea_vac[field], sand_vac[field], "Vacuum breach onto planet sea differed from sand on [field]")
		TEST_ASSERT_EQUAL(deep_vac[field], sand_vac[field], "Vacuum breach onto planet deep sea differed from sand on [field]")

	// Case 2: Pressurized CO2 cabin opened onto beach sand vs planet shallow & deep sea.
	var/list/sand_co2 = run_breach_trial(/turf/open/misc/asteroid/sand/beach, "[GAS_CO2]=80;TEMP=340")
	var/list/sea_co2 = run_breach_trial(/turf/open/water/beach/planet, "[GAS_CO2]=80;TEMP=340")
	var/list/deep_co2 = run_breach_trial(/turf/open/water/beach/deep/planet, "[GAS_CO2]=80;TEMP=340")
	TEST_ASSERT(sand_co2["co2"] < 40, "Beach sand did not purge CO2 out of breached room (got [sand_co2["co2"]] mol)")
	for(var/field in list("pressure", "temp", "o2", "n2", "co2"))
		TEST_ASSERT_EQUAL(sea_co2[field], sand_co2[field], "CO2 breach onto planet sea differed from sand on [field]")
		TEST_ASSERT_EQUAL(deep_co2[field], sand_co2[field], "CO2 breach onto planet deep sea differed from sand on [field]")

	if(shared)
		TEST_ASSERT_EQUAL(shared.total_moles(), shared_moles_before, "Airlock breach mutated the shared planetary air mix")
		TEST_ASSERT_NULL(shared.gases[/datum/gas/carbon_dioxide], "Airlock breach leaked CO2 into the shared planetary air mix")

/datum/unit_test/voidcrew_planet_sea_base/lighting

/datum/unit_test/voidcrew_planet_sea_base/lighting/Run()
	save_room()

	var/turf/open/water/beach/shared_shallow = room_turf(0, 0).ChangeTurf(/turf/open/water/beach, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/deep/shared_deep = room_turf(1, 0).ChangeTurf(/turf/open/water/beach/deep, flags = CHANGETURF_IGNORE_AIR)
	TEST_ASSERT_EQUAL(shared_shallow.light_range, 2, "Shared /turf/open/water/beach lost its light_range")
	TEST_ASSERT_EQUAL(shared_shallow.light_power, 0.80, "Shared /turf/open/water/beach lost its light_power")
	TEST_ASSERT_EQUAL(shared_shallow.light_color, LIGHT_COLOR_BLUE, "Shared /turf/open/water/beach lost its light_color")
	TEST_ASSERT_EQUAL(shared_deep.light_range, 2, "Shared /turf/open/water/beach/deep lost its light_range")
	TEST_ASSERT_EQUAL(shared_deep.light_color, LIGHT_COLOR_DARK_BLUE, "Shared /turf/open/water/beach/deep lost its light_color")

	var/turf/open/water/beach/planet/planet_shallow = room_turf(0, 2).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/deep/planet/planet_deep = room_turf(1, 2).ChangeTurf(/turf/open/water/beach/deep/planet, flags = CHANGETURF_IGNORE_AIR)
	for(var/turf/tile in list(planet_shallow, planet_deep))
		TEST_ASSERT_EQUAL(tile.light_range, 0, "[tile.type] still emits light_range")
		TEST_ASSERT_EQUAL(tile.light_power, 0, "[tile.type] still emits light_power")
		TEST_ASSERT_NULL(tile.light_color, "[tile.type] still has light_color")
		TEST_ASSERT_NULL(tile.light, "[tile.type] created a DM light source")
		TEST_ASSERT(!tile.rd_light_registered, "[tile.type] registered a native light source")

	// Under an ambient-lit beach planet surface area, planet sea skips lighting objects while shared beach water demands one.
	var/area/orig_area = planet_shallow.loc
	var/area/overmap_encounter/planetoid/beach/beach_area = allocate(/area/overmap_encounter/planetoid/beach)
	beach_area.ambient_lighting = TRUE
	beach_area.static_lighting = FALSE
	beach_area.base_lighting_alpha = 255
	beach_area.base_lighting_color = LIGHT_COLOR_TUNGSTEN
	for(var/turf/tile in list(shared_shallow, shared_deep, planet_shallow, planet_deep))
		tile.change_area(orig_area, beach_area)
	TEST_ASSERT(planet_shallow.skips_lighting_object(), "Planet shallow sea did not skip lighting_object in beach ambient area")
	TEST_ASSERT(planet_deep.skips_lighting_object(), "Planet deep sea did not skip lighting_object in beach ambient area")
	TEST_ASSERT(!shared_shallow.skips_lighting_object(), "Shared shallow beach water unexpectedly skipped lighting_object")
	TEST_ASSERT(!shared_deep.skips_lighting_object(), "Shared deep beach water unexpectedly skipped lighting_object")
	for(var/turf/tile in list(shared_shallow, shared_deep, planet_shallow, planet_deep))
		tile.change_area(beach_area, orig_area)

/turf/open/water/beach/deep/planet/swimming_test
	is_swimming_tile = TRUE
	exhaust_swimmer_prob = 100
	baseturfs = /turf/open/water/beach/deep/planet/swimming_test

/datum/unit_test/voidcrew_planet_sea_base/proc/has_immerse_overlay(atom/movable/target)
	for(var/atom/movable/child in target.vis_contents)
		if(istype(child, /atom/movable/immerse_overlay))
			return TRUE
	return FALSE

/datum/unit_test/voidcrew_planet_sea_base/lazy_water

/datum/unit_test/voidcrew_planet_sea_base/lazy_water/Run()
	save_room()

	// 1. Fresh untouched planet sea tiles have zero eager signals, traits, or components,
	//    while keeping water footsteps and their compile-time fish_source.
	var/turf/open/water/beach/shared = room_turf(0, 0).ChangeTurf(/turf/open/water/beach, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/planet/shallow = room_turf(3, 0).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/deep/planet/deep = room_turf(4, 0).ChangeTurf(/turf/open/water/beach/deep/planet, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/dry_sand = room_turf(0, 1).ChangeTurf(/turf/open/misc/asteroid/sand/beach, flags = CHANGETURF_IGNORE_AIR)

	TEST_ASSERT(HAS_TRAIT(shared, TRAIT_FISHING_SPOT), "Shared /turf/open/water/beach lost eager TRAIT_FISHING_SPOT")
	TEST_ASSERT(HAS_TRAIT(shared, TRAIT_CATCH_AND_RELEASE), "Shared /turf/open/water/beach lost eager TRAIT_CATCH_AND_RELEASE")
	TEST_ASSERT(HAS_TRAIT(shared, TRAIT_MESSAGE_IN_A_BOTTLE_LOCATION), "Shared /turf/open/water/beach lost eager TRAIT_MESSAGE_IN_A_BOTTLE_LOCATION")

	for(var/turf/open/water/sea in list(shallow, deep))
		TEST_ASSERT(sea.lazy_water_init, "[sea.type] missing lazy_water_init")
		TEST_ASSERT(!sea.immerse_added, "[sea.type] attached immerse eagerly")
		TEST_ASSERT(!length(sea._listen_lookup), "[sea.type] registered eager signals: [jointext(sea._listen_lookup, ", ")]")
		TEST_ASSERT(!length(sea._signal_procs), "[sea.type] has eager signal_procs")
		TEST_ASSERT(!length(sea._status_traits), "[sea.type] registered eager traits")
		TEST_ASSERT(!length(sea._datum_components), "[sea.type] attached eager components")
		TEST_ASSERT_EQUAL(sea.footstep, FOOTSTEP_WATER, "[sea.type] lost water footstep")
		TEST_ASSERT_EQUAL(sea.barefootstep, FOOTSTEP_WATER, "[sea.type] lost water barefootstep")
		TEST_ASSERT_EQUAL(sea.clawfootstep, FOOTSTEP_WATER, "[sea.type] lost water clawfootstep")
		TEST_ASSERT_EQUAL(sea.heavyfootstep, FOOTSTEP_WATER, "[sea.type] lost water heavyfootstep")
	TEST_ASSERT_EQUAL(shallow.fish_source, /datum/fish_source/ocean/beach, "Planet shallow sea wrong fish_source")
	TEST_ASSERT_EQUAL(deep.fish_source, /datum/fish_source/ocean, "Planet deep sea wrong fish_source")

	// 2. Walk-in wetting, extinguishing, and immerse overlay (plus clean exit removal).
	var/mob/living/carbon/human/consistent/walker = new(dry_sand)
	walker.adjust_fire_stacks(5)
	walker.ignite_mob(silent = TRUE)
	TEST_ASSERT(walker.on_fire, "Test human failed to ignite before entering planet sea")
	TEST_ASSERT(!HAS_TRAIT(walker, TRAIT_IMMERSED), "Human had TRAIT_IMMERSED on dry sand")

	walker.forceMove(shallow)
	TEST_ASSERT(shallow.immerse_added, "Walking into planet sea did not trigger lazy immerse")
	TEST_ASSERT(!walker.on_fire, "Walking into planet sea did not extinguish burning human")
	TEST_ASSERT(walker.fire_stacks < 5, "Walking into planet sea did not reduce fire stacks (got [walker.fire_stacks])")
	TEST_ASSERT(walker.has_status_effect(/datum/status_effect/watery_tile_wetness), "Walking into planet sea did not apply watery_tile_wetness")
	TEST_ASSERT(HAS_TRAIT(walker, TRAIT_IMMERSED), "Walking into planet sea did not add TRAIT_IMMERSED")
	TEST_ASSERT(has_immerse_overlay(walker), "Walking into planet sea did not add immerse overlay to vis_contents")

	// Clear remaining fire stacks and step onto untouched deep planet sea to verify wet_stacks application.
	walker.set_fire_stacks(0)
	walker.forceMove(deep)
	TEST_ASSERT(deep.immerse_added, "Walking into planet deep sea did not trigger lazy immerse")
	TEST_ASSERT(HAS_TRAIT(walker, TRAIT_IMMERSED), "Human lost TRAIT_IMMERSED on planet deep sea")
	TEST_ASSERT(has_immerse_overlay(walker), "Human lost immerse overlay on planet deep sea")
	TEST_ASSERT(walker.has_status_effect(/datum/status_effect/watery_tile_wetness), "Human lost watery_tile_wetness on planet deep sea")
	TEST_ASSERT(walker.has_status_effect(/datum/status_effect/fire_handler/wet_stacks), "Dry human walking into planet sea did not receive wet_stacks")

	// Exiting onto dry sand cleans up both immersion and wetness.
	walker.forceMove(dry_sand)
	TEST_ASSERT(!HAS_TRAIT(walker, TRAIT_IMMERSED), "Exiting planet sea did not remove TRAIT_IMMERSED")
	TEST_ASSERT(!has_immerse_overlay(walker), "Exiting planet sea did not remove immerse overlay")
	TEST_ASSERT(!walker.has_status_effect(/datum/status_effect/watery_tile_wetness), "Exiting planet sea did not remove watery_tile_wetness")
	qdel(walker, force = TRUE)

	// 3. Items and mobs spawned directly on untouched sea tiles (regular new + mapload InitAtom).
	var/turf/open/water/beach/planet/spawn_sea_new = room_turf(1, 2).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/obj/item/flashlight/spawned_item = new(spawn_sea_new)
	TEST_ASSERT(spawn_sea_new.immerse_added, "new item on planet sea did not trigger lazy immerse")
	TEST_ASSERT(HAS_TRAIT(spawned_item, TRAIT_IMMERSED), "new item on planet sea did not receive TRAIT_IMMERSED")
	TEST_ASSERT(has_immerse_overlay(spawned_item), "new item on planet sea did not receive immerse overlay")
	qdel(spawned_item, force = TRUE)

	var/turf/open/water/beach/planet/spawn_sea_mob = room_turf(2, 2).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/mob/living/carbon/human/consistent/spawned_mob = new(spawn_sea_mob)
	TEST_ASSERT(spawn_sea_mob.immerse_added, "new mob on planet sea did not trigger lazy immerse")
	TEST_ASSERT(HAS_TRAIT(spawned_mob, TRAIT_IMMERSED), "new mob on planet sea did not receive TRAIT_IMMERSED")
	TEST_ASSERT(spawned_mob.has_status_effect(/datum/status_effect/watery_tile_wetness), "new mob on planet sea did not get wetted")
	qdel(spawned_mob, force = TRUE)

	// Mapload path: simulate ruin/spawner atom created during INITIALIZATION_INNEW_MAPLOAD and initialized via InitAtom.
	var/turf/open/water/beach/planet/mapload_sea = room_turf(3, 2).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/old_init_state = SSatoms.initialized
	SSatoms.initialized = INITIALIZATION_INNEW_MAPLOAD
	var/obj/item/flashlight/map_item = new(mapload_sea)
	SSatoms.initialized = old_init_state
	// Reset immerse_added & elements to also exercise the InitAtom hook when Entered was skipped (e.g. native mapload).
	mapload_sea.RemoveElement(/datum/element/immerse, mapload_sea.icon, mapload_sea.icon_state, mapload_sea.immerse_overlay, mapload_sea.immerse_overlay_color, alpha = mapload_sea.immerse_overlay_alpha)
	mapload_sea.RemoveElement(/datum/element/watery_tile)
	mapload_sea.immerse_added = FALSE
	SSatoms.InitAtom(map_item, FALSE, list(TRUE))
	TEST_ASSERT(mapload_sea.immerse_added, "Mapload InitAtom on planet sea did not trigger lazy immerse")
	TEST_ASSERT(HAS_TRAIT(map_item, TRAIT_IMMERSED), "Mapload item on planet sea did not receive TRAIT_IMMERSED")
	TEST_ASSERT(has_immerse_overlay(map_item), "Mapload item on planet sea did not receive immerse overlay")
	qdel(map_item, force = TRUE)

	// 4. Thrown object landing on untouched planet sea tile: no immerse overlay mid-flight, immersed on landing.
	var/turf/open/water/beach/planet/throw_sea = room_turf(3, 1).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/obj/item/flashlight/thrown_item = new(dry_sand)
	thrown_item.throw_at(throw_sea, range = 4, speed = 2, spin = FALSE)
	var/throw_deadline = world.time + 3 SECONDS
	while(thrown_item.throwing && world.time < throw_deadline)
		stoplag(1)
	TEST_ASSERT_EQUAL(get_turf(thrown_item), throw_sea, "Thrown item did not land on target planet sea tile")
	TEST_ASSERT(throw_sea.immerse_added, "Thrown item landing on planet sea did not trigger lazy immerse")
	TEST_ASSERT(HAS_TRAIT(thrown_item, TRAIT_IMMERSED), "Thrown item landing on planet sea did not receive TRAIT_IMMERSED")
	TEST_ASSERT(has_immerse_overlay(thrown_item), "Thrown item landing on planet sea did not receive immerse overlay")
	qdel(thrown_item, force = TRUE)

	// 5. Message-in-a-bottle screentip context and right-click toss onto untouched planet sea tile.
	var/turf/open/water/beach/planet/bottle_sea = room_turf(4, 1).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/mob/living/carbon/human/consistent/tosser = new(dry_sand)
	var/obj/item/reagent_containers/cup/glass/bottle/bottle = new(dry_sand)
	var/obj/item/paper/note = new(bottle)
	bottle.message_in_a_bottle = note
	tosser.put_in_hands(bottle)
	var/list/bottle_ctx = list()
	TEST_ASSERT_EQUAL(bottle.add_item_context(bottle, bottle_ctx, bottle_sea, tosser), CONTEXTUAL_SCREENTIP_SET, "Message bottle did not show RMB screentip on planet sea")
	TEST_ASSERT_EQUAL(bottle_ctx[SCREENTIP_CONTEXT_RMB], "Toss message", "Message bottle screentip text mismatch on planet sea")
	TEST_ASSERT_EQUAL(bottle.interact_with_atom_secondary(bottle_sea, tosser), ITEM_INTERACT_SUCCESS, "Tossing message bottle into planet sea failed")
	TEST_ASSERT(QDELETED(bottle), "Tossed message bottle was not consumed on planet sea")
	TEST_ASSERT(!length(bottle_sea._listen_lookup), "Message bottle check unexpectedly registered signals on planet sea")
	qdel(tosser, force = TRUE)

/datum/unit_test/voidcrew_planet_sea_base/lazy_swimming

/datum/unit_test/voidcrew_planet_sea_base/lazy_swimming/Run()
	save_room()

	var/turf/open/dry_sand = room_turf(0, 1).ChangeTurf(/turf/open/misc/asteroid/sand/beach, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/deep/shared_deep = room_turf(1, 0).ChangeTurf(/turf/open/water/beach/deep, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/deep/planet/planet_deep = room_turf(2, 0).ChangeTurf(/turf/open/water/beach/deep/planet, flags = CHANGETURF_IGNORE_AIR)
	TEST_ASSERT_EQUAL(planet_deep.is_swimming_tile, shared_deep.is_swimming_tile, "Planet deep sea changed is_swimming_tile relative to shared /turf/open/water/beach/deep")

	// Verify lazy swimming tile stamina drain & drowning on a lazy subtype with is_swimming_tile = TRUE.
	var/turf/open/water/beach/deep/planet/swimming_test/swim_sea = room_turf(1, 1).ChangeTurf(/turf/open/water/beach/deep/planet/swimming_test, flags = CHANGETURF_IGNORE_AIR)
	TEST_ASSERT(!length(swim_sea._listen_lookup) && !swim_sea.immerse_added, "Lazy swimming sea attached elements eagerly")

	var/mob/living/carbon/human/consistent/swimmer = new(dry_sand)
	swimmer.forceMove(swim_sea)
	TEST_ASSERT(swim_sea.immerse_added, "Lazy swimming sea did not attach elements on walk-in")
	TEST_ASSERT(HAS_TRAIT(swimmer, TRAIT_IMMERSED), "Swimmer did not get TRAIT_IMMERSED on lazy swimming sea")
	var/datum/status_effect/swimming/swim_effect = swimmer.has_status_effect(/datum/status_effect/swimming)
	TEST_ASSERT_NOTNULL(swim_effect, "Swimmer did not receive /datum/status_effect/swimming on lazy swimming sea")
	TEST_ASSERT(swimmer.getStaminaLoss() > 0, "Swimmer did not take stamina entry drain on lazy swimming sea")

	// Prone drowning check: ticking swimming while lying down deals OXY damage.
	var/stam_before_tick = swimmer.getStaminaLoss()
	var/oxy_before_tick = swimmer.getOxyLoss()
	swimmer.set_resting(TRUE, silent = TRUE, instant = TRUE)
	swim_effect.tick(5)
	TEST_ASSERT(swimmer.getStaminaLoss() > stam_before_tick, "Swimmer did not take ticking stamina loss in lazy swimming sea")
	TEST_ASSERT(swimmer.getOxyLoss() > oxy_before_tick, "Prone swimmer did not take drowning OXY loss in lazy swimming sea")

	// Stepping back onto sand stops swimming.
	swimmer.forceMove(dry_sand)
	TEST_ASSERT_NULL(swimmer.has_status_effect(/datum/status_effect/swimming), "Swimmer kept swimming status effect after exiting to dry sand")
	qdel(swimmer, force = TRUE)

/datum/unit_test/voidcrew_planet_sea_base/lazy_fishing

/datum/unit_test/voidcrew_planet_sea_base/lazy_fishing/Run()
	save_room()

	var/turf/open/dry_sand = room_turf(0, 1).ChangeTurf(/turf/open/misc/asteroid/sand/beach, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/planet/cast_sea = room_turf(1, 1).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/deep/planet/deep_sea = room_turf(2, 1).ChangeTurf(/turf/open/water/beach/deep/planet, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/planet/release_sea = room_turf(1, 2).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/planet/portal_sea = room_turf(2, 2).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/planet/examine_sea = room_turf(3, 2).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)
	var/turf/open/water/beach/planet/boom_sea = room_turf(4, 2).ChangeTurf(/turf/open/water/beach/planet, flags = CHANGETURF_IGNORE_AIR)

	var/datum/fish_source/beach_src = GLOB.preset_fish_sources[/datum/fish_source/ocean/beach]
	var/datum/fish_source/ocean_src = GLOB.preset_fish_sources[/datum/fish_source/ocean]
	var/mob/living/carbon/human/consistent/angler = new(dry_sand)

	// 1. NPC fishing: ambient_fish_source, targeting strategy, and profound_fisher all recognize untouched planet sea.
	TEST_ASSERT_EQUAL(ambient_fish_source(cast_sea), beach_src, "ambient_fish_source failed on untouched planet shallow sea")
	TEST_ASSERT_EQUAL(ambient_fish_source(deep_sea), ocean_src, "ambient_fish_source failed on untouched planet deep sea")
	TEST_ASSERT(!length(cast_sea._listen_lookup), "ambient_fish_source unexpectedly registered signals on planet sea")

	var/datum/targeting_strategy/fishing/strat = new
	TEST_ASSERT(strat.can_attack(angler, cast_sea, 7), "Fishing AI targeting strategy rejected untouched planet shallow sea")
	TEST_ASSERT(strat.can_attack(angler, deep_sea, 7), "Fishing AI targeting strategy rejected untouched planet deep sea")
	TEST_ASSERT(!strat.can_attack(angler, dry_sand, 7), "Fishing AI targeting strategy accepted dry sand")
	qdel(strat)

	var/datum/component/profound_fisher/npc_fisher = angler.AddComponent(/datum/component/profound_fisher)
	TEST_ASSERT(npc_fisher.should_fish_on(angler, cast_sea), "profound_fisher.should_fish_on rejected untouched planet sea")
	qdel(npc_fisher)

	// 2. Rod cast promotes untouched planet sea to /datum/component/fishing_spot with the right fish source.
	var/obj/item/fishing_rod/rod = new(dry_sand)
	rod.hook_hit(cast_sea, angler)
	var/datum/component/fishing_spot/spot_comp = cast_sea.GetComponent(/datum/component/fishing_spot)
	TEST_ASSERT_NOTNULL(spot_comp, "Casting fishing rod into untouched planet sea did not attach fishing_spot component")
	TEST_ASSERT_EQUAL(spot_comp?.fish_source, beach_src, "Promoted planet shallow sea got wrong fish_source")
	TEST_ASSERT(HAS_TRAIT(cast_sea, TRAIT_FISHING_SPOT), "Promoted planet shallow sea missing TRAIT_FISHING_SPOT")
	TEST_ASSERT_NULL(cast_sea.fish_source, "Promoted planet shallow sea did not clear raw fish_source")
	if(GLOB.fishing_challenges_by_user[angler])
		qdel(GLOB.fishing_challenges_by_user[angler])
	qdel(rod, force = TRUE)

	// Also verify deep sea promotes to /datum/fish_source/ocean.
	var/obj/item/fishing_rod/deep_rod = new(dry_sand)
	deep_rod.hook_hit(deep_sea, angler)
	var/datum/component/fishing_spot/deep_comp = deep_sea.GetComponent(/datum/component/fishing_spot)
	TEST_ASSERT_NOTNULL(deep_comp, "Casting fishing rod into untouched planet deep sea did not attach fishing_spot component")
	TEST_ASSERT_EQUAL(deep_comp?.fish_source, ocean_src, "Promoted planet deep sea got wrong fish_source")
	if(GLOB.fishing_challenges_by_user[angler])
		qdel(GLOB.fishing_challenges_by_user[angler])
	qdel(deep_rod, force = TRUE)

	// 3. Catch-and-release screentip and release into untouched planet sea.
	var/obj/item/fish/clownfish/fish = new(dry_sand)
	var/list/fish_ctx = list()
	TEST_ASSERT_EQUAL(fish.add_item_context(release_sea, fish_ctx, fish, angler), CONTEXTUAL_SCREENTIP_SET, "Fish did not show Release screentip on untouched planet sea")
	TEST_ASSERT_EQUAL(fish_ctx[SCREENTIP_CONTEXT_RMB], "Release", "Fish screentip text mismatch on untouched planet sea")
	fish.released(release_sea, angler)
	TEST_ASSERT(QDELETED(fish), "Released fish was not qdeleted on untouched planet sea")

	// 4. Fishing portal generator link + unlink on ChangeTurf.
	var/obj/machinery/fishing_portal_generator/portal = new(dry_sand)
	var/obj/item/multitool/tool = new(dry_sand)
	portal.multitool_act(angler, tool)
	var/list/portal_ctx = list()
	TEST_ASSERT_EQUAL(portal.multitool_context(tool, portal_ctx, portal_sea, angler), CONTEXTUAL_SCREENTIP_SET, "Fish-porter multitool context rejected untouched planet sea")
	TEST_ASSERT_EQUAL(portal_ctx[SCREENTIP_CONTEXT_LMB], "Link to fish-porter", "Fish-porter multitool context text mismatch")
	tool.melee_attack_chain(angler, portal_sea)
	TEST_ASSERT_EQUAL(LAZYACCESS(portal.linked_fishing_spots, portal_sea), beach_src, "Multitool failed to link fish-porter to untouched planet sea")
	TEST_ASSERT(HAS_TRAIT(portal_sea, TRAIT_FISHING_SPOT), "Linking fish-porter did not promote TRAIT_FISHING_SPOT on planet sea")
	portal_sea.ChangeTurf(/turf/open/floor/iron, flags = CHANGETURF_IGNORE_AIR)
	TEST_ASSERT(!length(portal.linked_fishing_spots), "Changing linked planet sea turf did not unlink fish-porter")
	qdel(tool, force = TRUE)
	qdel(portal, force = TRUE)

	// 5. Examine and examine_more on untouched planet sea with TRAIT_EXAMINE_FISHING_SPOT.
	ADD_TRAIT(angler, TRAIT_EXAMINE_FISHING_SPOT, INNATE_TRAIT)
	var/list/exam_list = examine_sea.examine(angler)
	var/exam_text = jointext(exam_list, "\n")
	TEST_ASSERT(findtext(exam_text, "This is a fishing spot"), "examine() on untouched planet sea omitted fishing spot notice")
	var/list/exam_more_list = examine_sea.examine_more(angler)
	TEST_ASSERT(length(exam_more_list) > 0, "examine_more() on untouched planet sea returned no catchable fish")
	TEST_ASSERT(!length(examine_sea._listen_lookup), "examine() unexpectedly registered signals on planet sea")

	// 6. Explosive fishing on untouched planet sea runs cleanly.
	boom_sea.ex_act(EXPLODE_HEAVY)
	TEST_ASSERT_EQUAL(boom_sea.fish_source, /datum/fish_source/ocean/beach, "ex_act corrupted fish_source on untouched planet sea")
	qdel(angler, force = TRUE)
