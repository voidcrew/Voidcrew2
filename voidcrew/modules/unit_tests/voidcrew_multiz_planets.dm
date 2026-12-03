/// Verifies definition_version = 2 multi-z planet registration without breaking v1 planets.
/datum/unit_test/voidcrew_multiz_planet_definition/Run()
	var/datum/overmap/planet/registration = allocate(/datum/overmap/planet/mycelial_abyss)
	TEST_ASSERT_NULL(registration.planet_definition_error, "Mycelial Abyss failed overmap planet validation: [registration.planet_definition_error]")
	TEST_ASSERT_EQUAL(registration.planet_size, 123, "Mycelial Abyss footprint should match packed lattice size")
	var/datum/planet/multiz/definition = allocate(registration.planet_template)
	TEST_ASSERT_EQUAL(definition.planet_levels, 3, "Mycelial Abyss should declare three depths")
	TEST_ASSERT_EQUAL(length(definition.layer_types), 3, "Mycelial Abyss should declare three layer definitions")
	TEST_ASSERT(ispath(definition.worldgen_type, /datum/worldgen_v2/mycelial_abyss), "Missing Worldgen v2 typepath")
	TEST_ASSERT_EQUAL(definition.definition_version, 2, "Multi-z planets must use definition_version = 2")
	TEST_ASSERT_NULL(definition.validation_error(), "Mycelial Abyss planet definition failed validation")

	// Existing v1 planet definitions must remain version 1 and valid.
	for(var/v1_type in list(/datum/planet/lava, /datum/planet/snow, /datum/planet/beach, /datum/planet/jungle, /datum/planet/wasteland))
		var/datum/planet/v1_def = allocate(v1_type)
		TEST_ASSERT_EQUAL(v1_def.definition_version, 1, "Existing v1 planet [v1_type] changed definition_version")
		TEST_ASSERT_NULL(v1_def.validation_error(), "Existing v1 planet [v1_type] failed validation")

/// Verifies deterministic Worldgen v2 geological & 3D reachability invariants across 3 seeds.
/datum/unit_test/voidcrew_worldgen_v2_invariants/Run()
	for(var/seed in list(1042, 7731, 9009))
		var/datum/worldgen_v2/mycelial_abyss/gen = allocate(/datum/worldgen_v2/mycelial_abyss)
		TEST_ASSERT(gen.plan(seed, 123, throttled = FALSE), "Worldgen v2 plan() failed on seed [seed]")
		var/list/stats = gen.audit_invariants()
		TEST_ASSERT_EQUAL(stats["dock_holes"], 0, "Seed [seed]: Z3 landing strip had openspace holes")
		TEST_ASSERT_EQUAL(stats["stray_z3_water"], 0, "Seed [seed]: stray Z3 water bordered openspace without a lip")
		TEST_ASSERT_EQUAL(stats["bad_bridges"], 0, "Seed [seed]: bridge spawned inside waterfall plunge exclusion box")
		TEST_ASSERT_EQUAL(stats["orphan_bridges"], 0, "Seed [seed]: orphan bridge tile spawned without water/chasm span")
		TEST_ASSERT(stats["amber_meadow_tiles"] > 100, "Seed [seed]: Z3 Amber Spore-Meadow biome missing")
		TEST_ASSERT(stats["crystal_terrace_tiles"] > 100, "Seed [seed]: Z2 Crystalline Terrace biome missing")
		TEST_ASSERT_EQUAL(stats["vein_2x2"], 0, "Seed [seed]: Z1 mycelial veins formed a 2x2 waffle loop")
		TEST_ASSERT(stats["sanctum_reachable"], "Seed [seed]: Z1 Sovereign Sanctum was unreachable by 3D BFS")
		TEST_ASSERT(stats["waterfalls"] >= 2, "Seed [seed]: expected >= 2 3-tier waterfalls, got [stats["waterfalls"]]")
		TEST_ASSERT(stats["updrafts_z1"] >= 2, "Seed [seed]: expected >= 2 Z1 updraft chimneys, got [stats["updrafts_z1"]]")
		TEST_ASSERT(stats["ramps_32"] >= 2, "Seed [seed]: expected >= 2 Z3<->Z2 root ramps, got [stats["ramps_32"]]")
		TEST_ASSERT(stats["ramps_21"] >= 2, "Seed [seed]: expected >= 2 Z2<->Z1 root ramps, got [stats["ramps_21"]]")

/// Verifies real 3-z packed planet build, consecutive Z linkage, aligned cordons, per-layer
/// baseturfs, cross-z site identity, Z1 player teardown protection, and clean top-down teardown.
/datum/unit_test/voidcrew_multiz_planet_lifecycle
	var/obj/structure/overmap/planet/mycelial_abyss/site
	var/mob/living/basic/z1_player
	var/datum/map_footprint/cotenant_fp

/datum/unit_test/voidcrew_multiz_planet_lifecycle/Destroy()
	if(z1_player)
		GLOB.player_list -= z1_player
	if(cotenant_fp && !QDELETED(cotenant_fp))
		cotenant_fp.zone?.release_slot(cotenant_fp)
		cotenant_fp = null
	if(!QDELETED(site))
		site.cancel_despawn_timer()
		site.remove_docks()
		if(site.mapzone)
			site.remove_mapzone(throttled = FALSE)
	return ..()

/datum/unit_test/voidcrew_multiz_planet_lifecycle/Run()
	site = allocate(/obj/structure/overmap/planet/mycelial_abyss)
	site.zone_band = 1 // ZONE_GREEN
	site.worldgen_seed = 1042

	site.load_level()
	TEST_ASSERT(site.loaded, "Mycelial Abyss did not reach dock-ready through load_level()")
	TEST_ASSERT_NOTNULL(site.mapzone, "Multi-z planet did not claim a mapzone")
	TEST_ASSERT_NOTNULL(site.footprint, "Multi-z planet did not attach a primary footprint")
	TEST_ASSERT_EQUAL(length(site.mapzone.z_levels), 3, "Multi-z zone must own 3 z-levels")

	var/datum/space_level/z1_lvl = site.mapzone.z_levels[3]
	var/datum/space_level/z2_lvl = site.mapzone.z_levels[2]
	var/datum/space_level/z3_lvl = site.mapzone.z_levels[1]
	TEST_ASSERT_EQUAL(z2_lvl.z_value, z1_lvl.z_value + 1, "Z2 must immediately follow Z1")
	TEST_ASSERT_EQUAL(z3_lvl.z_value, z2_lvl.z_value + 1, "Z3 must immediately follow Z2")

	// Primary footprint & reserve docks must sit on Z3 Canopy Shelf (top of the stack).
	TEST_ASSERT_EQUAL(site.footprint.z_value, z3_lvl.z_value, "Primary footprint must bind to Z3 surface")
	TEST_ASSERT_NOTNULL(site.reserve_dock, "Primary reserve dock was not created")
	TEST_ASSERT_EQUAL(site.reserve_dock.z, z3_lvl.z_value, "Reserve dock must sit on Z3 Canopy Shelf")

	// Aligned cordons painted across all 3 levels.
	TEST_ASSERT(z1_lvl.cordon_placed && z2_lvl.cordon_placed && z3_lvl.cordon_placed, "Aligned cordons must be painted on all 3 z-levels")

	// Per-layer baseturfs resolve distinctly through footprint_baseturf_for_turf().
	var/turf/z1_center = site.footprint.footprint_for_depth(3).get_center_turf()
	var/turf/z2_center = site.footprint.footprint_for_depth(2).get_center_turf()
	var/turf/z3_center = site.footprint.footprint_for_depth(1).get_center_turf()
	TEST_ASSERT_EQUAL(footprint_baseturf_for_turf(z1_center), /turf/open/misc/mycelial/abyss_basalt, "Z1 baseturf must be abyss_basalt")
	TEST_ASSERT_EQUAL(footprint_baseturf_for_turf(z2_center), /turf/open/openspace/mycelial, "Z2 baseturf must be mycelial openspace")
	TEST_ASSERT_EQUAL(footprint_baseturf_for_turf(z3_center), /turf/open/openspace/mycelial, "Z3 baseturf must be mycelial openspace")

	// Cross-z same-site recognition across Z1/Z2/Z3 vs isolation from a packed co-tenant slot.
	TEST_ASSERT(turfs_share_map_site(z1_center, z3_center), "Z1 and Z3 of the same planet must share a map site")
	cotenant_fp = site.mapzone.claim_stack_slot(site.footprint.tenant_class, null, 3)
	TEST_ASSERT_NOTNULL(cotenant_fp, "Packed 3-z zone must support co-tenant slots (capacity 4)")
	var/turf/cotenant_z1 = cotenant_fp.footprint_for_depth(3).get_center_turf()
	TEST_ASSERT(!turfs_share_map_site(z1_center, cotenant_z1), "Co-tenant slot on same z-level must not share map site")
	site.mapzone.release_slot(cotenant_fp)
	cotenant_fp = null

	// A living connected player down on Z1 must hold the whole 3-z planet against teardown.
	z1_player = allocate(/mob/living/basic, z1_center)
	GLOB.player_list |= z1_player
	TEST_ASSERT(!site.can_release_interior(), "A living player on Z1 failed to protect the 3-z planet from teardown")
	GLOB.player_list -= z1_player
	qdel(z1_player)
	z1_player = null
	TEST_ASSERT(site.can_release_interior(), "Abandoned 3-z planet remained blocked after Z1 player left")

	// Clean top-down teardown (Z3 -> Z2 -> Z1) must leave zero orphaned z_holder effects in the wiped slot.
	var/list/turf/z2_slot_turfs = site.footprint.footprint_for_depth(2).get_block()
	var/list/turf/z3_slot_turfs = site.footprint.footprint_for_depth(1).get_block()
	site.cancel_despawn_timer()
	TEST_ASSERT(site.unload_level(), "Mycelial Abyss did not release through unload_level()")
	TEST_ASSERT_NULL(site.mapzone, "remove_mapzone() did not clear mapzone")
	TEST_ASSERT_NULL(site.footprint, "remove_mapzone() did not clear footprint")

	var/orphan_holders = 0
	for(var/turf/t as anything in (z2_slot_turfs + z3_slot_turfs))
		for(var/obj/effect/abstract/z_holder/zh in t)
			orphan_holders++
	TEST_ASSERT_EQUAL(orphan_holders, 0, "Top-down multi-z teardown left [orphan_holders] orphaned z_holder effects")
