// Unit-test-only fixtures for late multi-level automatic image certification and
// boot-vs-late re-certification parity. Intentionally omits /datum/overmap/planet
// so rd_log_route_table() never certifies late_stack_fixture at boot.

/turf/open/misc/asteroid/sand/beach/late_stack_fixture
	turf_flags = NO_RUINS

/turf/open/misc/asteroid/sand/beach/late_stack_fixture/mid

/turf/open/misc/asteroid/sand/beach/late_stack_fixture/deep

// Never registered in rd_class_declarations() or any biome; used only for direct
// certification negative controls via throwaway /datum/rd_certified_class claims.
/turf/open/misc/asteroid/sand/beach/plane_tamper_fixture
	turf_flags = NO_RUINS

/turf/open/misc/asteroid/sand/beach/bad_plane_value/Initialize(mapload)
	. = ..()
	plane = WALL_PLANE

/turf/open/misc/asteroid/sand/beach/bad_plane_writer/Initialize(mapload)
	. = ..()
	plane = plane

/turf/open/misc/asteroid/sand/beach/bad_plane_only_writer/Initialize(mapload)
	SHOULD_CALL_PARENT(FALSE)
	prepare_planet_atmosphere()
	air = planetary_shared_air()
	flags_1 |= INITIALIZED_1
	plane = FLOOR_PLANE
	assemble_baseturfs()
	return INITIALIZE_HINT_NORMAL

/datum/biome/late_stack_fixture
	open_turf_types = list(/turf/open/misc/asteroid/sand/beach/late_stack_fixture = 1)

/datum/biome/cave/late_stack_fixture
	open_turf_types = list(/turf/open/misc/asteroid/sand/beach/late_stack_fixture/mid = 1)

/datum/biome/cave/late_stack_fixture/deep
	open_turf_types = list(/turf/open/misc/asteroid/sand/beach/late_stack_fixture/deep = 1)

/area/overmap_encounter/planetoid/beach/late_stack_fixture
	use_environment_daylight = FALSE
	static_lighting = FALSE
	ambient_lighting = TRUE
	base_lighting_alpha = 92
	base_lighting_color = "#7297AA"

/area/overmap_encounter/planetoid/cave/late_stack_fixture
	use_environment_daylight = FALSE
	static_lighting = FALSE
	ambient_lighting = TRUE
	base_lighting_alpha = 40
	base_lighting_color = "#7297AA"

/area/overmap_encounter/planetoid/cave/late_stack_fixture/deep
	use_environment_daylight = FALSE
	static_lighting = FALSE
	ambient_lighting = TRUE
	base_lighting_alpha = 48
	base_lighting_color = "#84B9CF"

/datum/planet/beach/late_stack_fixture
	planet_levels = 3
	planet_size = 7
	ruin_settings = null
	river_settings = null

/datum/planet/beach/late_stack_fixture/proc/uniform_table(list/bands, biome)
	var/list/table = list()
	for(var/heat in bands)
		var/list/row = list()
		for(var/humidity in GLOB.planet_humidity_bands)
			row[humidity] = biome
		table[heat] = row
	return table

/datum/planet/beach/late_stack_fixture/rd_level_specs()
	return list(
		list("area_type" = /area/overmap_encounter/planetoid/beach/late_stack_fixture,
			"overworld_biomes" = uniform_table(GLOB.planet_heat_bands, /datum/biome/late_stack_fixture),
			"mountain_height" = 1, "perlin_zoom" = 23, "rivers" = FALSE, "dock_strip_rows" = 0,
			"links_down" = 1, "link_spacing" = 1, "link_type" = /obj/structure/ladder,
			"landing_turf" = /turf/open/misc/asteroid/sand/beach/late_stack_fixture),
		list("area_type" = /area/overmap_encounter/planetoid/cave/late_stack_fixture,
			"cave_only" = TRUE, "cave_biomes" = uniform_table(GLOB.planet_cave_heat_bands, /datum/biome/cave/late_stack_fixture),
			"landing_turf" = /turf/open/misc/asteroid/sand/beach/late_stack_fixture/mid,
			"initial_closed_chance" = 0, "smoothing_iterations" = 0, "rivers" = FALSE,
			"links_down" = 1, "link_spacing" = 1, "link_type" = /obj/structure/ladder),
		list("area_type" = /area/overmap_encounter/planetoid/cave/late_stack_fixture/deep,
			"cave_only" = TRUE, "cave_biomes" = uniform_table(GLOB.planet_cave_heat_bands, /datum/biome/cave/late_stack_fixture/deep),
			"landing_turf" = /turf/open/misc/asteroid/sand/beach/late_stack_fixture/deep,
			"initial_closed_chance" = 0, "smoothing_iterations" = 0, "rivers" = FALSE),
	)

/// Verify that automatic image certification of brand-new planet floors succeeds
/// AFTER a three-level stack exists, that native level commits install the exact
/// right plane, layer, and overlays on every depth against DM-initialized twins,
/// and that non-standard plane writes or forged plane probes are still refused.
/datum/unit_test/rustdream_image_after_stack
	priority = TEST_LONGER
	var/obj/structure/overmap/planet/beach/level_fixture/contact
	var/list/committed_rects = list()
	var/list/created_areas = list()
	var/job_handle = 0

/datum/unit_test/rustdream_image_after_stack/Destroy()
	var/area/space_area = GLOB.areas_by_type[world.area]
	var/list/touched_z = list()
	for(var/list/rect as anything in committed_rects)
		touched_z |= rect[1]
		if(rd_has("level", 2) && space_area)
			try
				RD_CALL("rd_level_release")(rect[1], rect[2], rect[3], rect[4], rect[5], /turf/open/space/basic, space_area)
			catch(var/exception/err)
				log_mapping("rustdream_image_after_stack cleanup release: [err]")
	committed_rects.Cut()
	if(rd_has("level", 2))
		for(var/z in touched_z)
			space_area?.rd_refresh_turfs(z)
	for(var/area/region as anything in created_areas)
		if(!QDELETED(region))
			if(rd_has("level", 2))
				if(length(touched_z))
					for(var/z in touched_z)
						region.rd_refresh_turfs(z)
				else
					for(var/z in 1 to world.maxz)
						region.rd_refresh_turfs(z)
			qdel(region)
	created_areas.Cut()
	if(job_handle && rd_has("job"))
		try
			RD_CALL("rd_job_free")(job_handle)
		catch(var/exception/err)
			log_mapping("rustdream_image_after_stack cleanup job_free: [err]")
	job_handle = 0
	if(!QDELETED(contact) && contact.loaded)
		contact.cancel_despawn_timer()
		contact.unload_level()
	contact = null
	return ..()

/datum/unit_test/rustdream_image_after_stack/Run()
	if(!rd_has("planet", 2) || !rd_has("recipe") || !rd_has("level_certify") || !rd_can_commit_planet())
		return

	// 1. Ensure an active three-level planet stack exists BEFORE automatic discovery runs.
	contact = allocate(/obj/structure/overmap/planet/beach/level_fixture, SSovermap.get_unused_overmap_square())
	contact.preserve_level = FALSE
	contact.zone_band = 1
	contact.worldgen_seed = 43719
	rand_seed(contact.worldgen_seed)
	var/failure = contact.load_level()
	if(failure || !contact.loaded || !contact.footprint)
		return TEST_FAIL("Could not establish three-level stack before late certification: [failure]")
	contact.cancel_despawn_timer()
	if(SSmapping.max_plane_offset < 2)
		return TEST_FAIL("Expected max_plane_offset >= 2 after loading a 3-level stack, got [SSmapping.max_plane_offset]")
	var/list/layers = contact.footprint.get_stack_footprints()
	if(length(layers) != 3)
		return TEST_FAIL("Expected 3 stack footprints, got [length(layers)]")
	var/list/stack_z = list()
	var/datum/map_footprint/top_layer = layers[1]
	var/low_x = top_layer.low_x
	var/low_y = top_layer.low_y
	for(var/d in 1 to 3)
		var/datum/map_footprint/layer = layers[d]
		if(GET_Z_PLANE_OFFSET(layer.z_value) != d - 1)
			return TEST_FAIL("Stack depth [d] z=[layer.z_value] has offset [GET_Z_PLANE_OFFSET(layer.z_value)], expected [d - 1]")
		stack_z += layer.z_value

	// 2. Prove brand-new floors were not discovered at boot, then certify them late.
	var/list/floors = list(
		/turf/open/misc/asteroid/sand/beach/late_stack_fixture,
		/turf/open/misc/asteroid/sand/beach/late_stack_fixture/mid,
		/turf/open/misc/asteroid/sand/beach/late_stack_fixture/deep,
	)
	for(var/turf/floor_type as anything in floors)
		if(SSrd_planet_tiles.certified_classes[floor_type] || (floor_type in SSrd_planet_tiles.discovered_classes))
			return TEST_FAIL("[floor_type] was already discovered before late certification ran")

	var/datum/planet/beach/late_stack_fixture/definition = allocate(/datum/planet/beach/late_stack_fixture)
	var/list/recipe_args = definition.rd_classic_recipe_spec(FALSE, TRUE)
	if(!islist(recipe_args))
		return TEST_FAIL("Late fixture recipe export failed: [GLOB.rd_export_reason]")
	for(var/turf/floor_type as anything in floors)
		if(!SSrd_planet_tiles.certified_classes[floor_type])
			return TEST_FAIL("Late automatic certification refused [floor_type]: [SSrd_planet_tiles.discovered_classes[floor_type] || "discovery never ran"]")
		var/list/record = recipe_args[3]["surface"]["classes"][floor_type]
		if(!(record["image"] || record["icon_variants"]?[1]?[1]))
			return TEST_FAIL("Late-certified [floor_type] did not receive an image handle")

	// 3. Commit the late-certified 3-level recipe onto all three depths of the stack
	//    and compare native image tiles against DM-initialized twin tiles.
	var/recipe_handle = RD_CALL("rd_recipe_define")(recipe_args[1], recipe_args[2], recipe_args[3], recipe_args[4])
	if(!isnum(recipe_handle) || recipe_handle <= 0)
		return TEST_FAIL("Late fixture rd_recipe_define failed: [recipe_handle]")
	job_handle = RD_CALL("rd_recipe_submit")(recipe_handle, list("seed" = 91827, "width" = 7, "height" = 7, "band" = 0, "deadline" = null))
	if(!isnum(job_handle) || job_handle <= 0)
		return TEST_FAIL("Late fixture rd_recipe_submit failed: [job_handle]")
	if(rd_job_wait(job_handle) != RD_JOB_DONE)
		return TEST_FAIL("Late fixture job failed: [RD_CALL("rd_job_error")(job_handle)]")

	if(!contact.unload_level())
		return TEST_FAIL("Could not unload fixture stack before 3-level commit parity check")

	var/engine_x = low_x + 2
	var/twin_x = low_x + 12
	var/patch_y = low_y + 2
	var/area/overmap_encounter/planetoid/beach/late_stack_fixture/surface_area = new(null, 0, FALSE, definition)
	var/area/overmap_encounter/planetoid/cave/late_stack_fixture/mid_area = new(null, null, FALSE, definition)
	var/area/overmap_encounter/planetoid/cave/late_stack_fixture/deep/deep_area = new(null, 2, FALSE, definition)
	created_areas += list(surface_area, mid_area, deep_area)
	if(length(mid_area.lighting_effects) < 2)
		return TEST_FAIL("Expected multi-offset lighting_effects on depth 2 test area, got len [length(mid_area.lighting_effects)]")
	if(length(deep_area.lighting_effects) != 1 || deep_area.base_lighting_plane_offset != 2)
		return TEST_FAIL("Expected single-depth area-owned lighting on depth 3 test area")

	var/list/depth_areas = list(surface_area, mid_area, deep_area)
	for(var/d in 1 to 3)
		var/z = stack_z[d]
		var/area/depth_area = depth_areas[d]
		var/turf/expected_floor = floors[d]
		var/expected_offset = d - 1
		var/expected_plane = GET_NEW_PLANE(initial(expected_floor.plane), expected_offset)
		var/expected_layer = initial(expected_floor.layer)
		var/list/receipt = RD_CALL("rd_level_commit")(job_handle, d, z, engine_x, patch_y, list(depth_area, depth_area))
		committed_rects += list(list(z, engine_x, patch_y, 7, 7))
		if(!islist(receipt) || receipt["tiles"] != 49)
			return TEST_FAIL("Depth [d] native commit failed or returned unexpected tile count")
		var/list/eager_tiles = receipt["eager_tiles"] || list()
		var/image_tiles = receipt["tiles"] - length(eager_tiles)
		if(image_tiles < 45)
			return TEST_FAIL("Depth [d] expected certified image tiles, got only [image_tiles]/49 (eager=[length(eager_tiles)])")

		committed_rects += list(list(z, twin_x, patch_y, 7, 7))
		for(var/turf/tile as anything in block(twin_x, patch_y, z, twin_x + 6, patch_y + 6, z))
			tile.change_area(tile.loc, depth_area)
			var/turf/placed = tile.ChangeTurf(expected_floor, flags = CHANGETURF_IGNORE_AIR)
			placed.assemble_baseturfs(initial(placed.baseturfs) || placed.type)

		var/list/native_block = block(engine_x, patch_y, z, engine_x + 6, patch_y + 6, z)
		var/list/twin_block = block(twin_x, patch_y, z, twin_x + 6, patch_y + 6, z)
		var/checked_images = 0
		for(var/i in 1 to length(native_block))
			var/turf/native_tile = native_block[i]
			var/turf/twin_tile = twin_block[i]
			if(native_tile in eager_tiles)
				continue
			checked_images++
			if(native_tile.type != expected_floor || twin_tile.type != expected_floor)
				return TEST_FAIL("Depth [d] cell [i]: type [native_tile.type] vs [twin_tile.type] (expected [expected_floor])")
			var/turf/open/native = native_tile
			var/turf/open/twin = twin_tile
			if(native.plane != expected_plane || twin.plane != expected_plane)
				return TEST_FAIL("Depth [d] cell [i]: plane native=[native.plane] twin=[twin.plane] expected=[expected_plane]")
			if(native.layer != expected_layer || twin.layer != expected_layer)
				return TEST_FAIL("Depth [d] cell [i]: layer native=[native.layer] twin=[twin.layer] expected=[expected_layer]")
			if(native.icon != twin.icon || native.icon_state != twin.icon_state)
				return TEST_FAIL("Depth [d] cell [i]: icon/state mismatch ([native.icon]:[native.icon_state] vs [twin.icon]:[twin.icon_state])")
			if(native.luminosity != twin.luminosity || native.flags_1 != twin.flags_1 || native.baseturfs != twin.baseturfs || native.air != twin.air)
				return TEST_FAIL("Depth [d] cell [i]: state mismatch lum=[native.luminosity]/[twin.luminosity] flags=[native.flags_1]/[twin.flags_1]")
			if(length(native.overlays) != length(twin.overlays))
				return TEST_FAIL("Depth [d] cell [i]: overlay count native=[length(native.overlays)] vs twin=[length(twin.overlays)]")
			if(d == 2)
				if(length(native.overlays) != 1)
					return TEST_FAIL("Depth 2 cell [i]: expected 1 multi-offset base lighting overlay, got [length(native.overlays)]")
				var/mutable_appearance/native_ov = new(native.overlays[1])
				var/mutable_appearance/twin_ov = new(twin.overlays[1])
				var/expected_light_plane = GET_NEW_PLANE(LIGHTING_PLANE, expected_offset)
				if(native_ov.plane != expected_light_plane || twin_ov.plane != expected_light_plane || native_ov.icon_state != twin_ov.icon_state || native_ov.layer != twin_ov.layer)
					return TEST_FAIL("Depth 2 cell [i]: overlay mismatch native=([native_ov.plane],[native_ov.layer],[native_ov.icon_state]) twin=([twin_ov.plane],[twin_ov.layer],[twin_ov.icon_state]) expected_plane=[expected_light_plane]")
			else if(length(native.overlays) != 0)
				return TEST_FAIL("Depth [d] cell [i]: expected 0 turf overlays, got [length(native.overlays)]")
		if(checked_images < 45)
			return TEST_FAIL("Depth [d]: only verified [checked_images] certified image tiles")

	// Release our 3-level patches before running negative controls.
	var/area/space_area = GLOB.areas_by_type[world.area]
	for(var/list/rect as anything in committed_rects)
		RD_CALL("rd_level_release")(rect[1], rect[2], rect[3], rect[4], rect[5], /turf/open/space/basic, space_area)
	committed_rects.Cut()
	for(var/z in stack_z)
		space_area.rd_refresh_turfs(z)
	for(var/area/region as anything in created_areas)
		for(var/z in stack_z)
			region.rd_refresh_turfs(z)
		qdel(region)
	created_areas.Cut()
	RD_CALL("rd_job_free")(job_handle)
	job_handle = 0

	// 4. Negative controls: non-standard plane writes, forged plane probes, and rd_image_define.
	for(var/turf/bad_type as anything in list(
		/turf/open/misc/asteroid/sand/beach/bad_plane_value,
		/turf/open/misc/asteroid/sand/beach/bad_plane_writer,
		/turf/open/misc/asteroid/sand/beach/bad_plane_only_writer,
	))
		var/datum/rd_certified_class/bad_claim = new(list(bad_type))
		var/bad_result = bad_claim.certify(bad_type)
		qdel(bad_claim)
		if(bad_result == TRUE)
			return TEST_FAIL("Expected certification refusal for [bad_type], but it was accepted")
		if(!findtext("[bad_result]", "plane"))
			return TEST_FAIL("Expected plane-specific certification refusal for [bad_type], got: [bad_result]")

	// 4b. Non-zero plane-offset certification (depth 2, offset 1: /turf/Initialize
	//     writes plane = plane - PLANE_RANGE even with offset-0 no-op skipping),
	//     offset-0/offset-1 declaration parity, and forged plane_samples controls.
	var/turf/tamper_type = /turf/open/misc/asteroid/sand/beach/plane_tamper_fixture
	var/datum/rd_certified_class/tamper_claim = new(list(tamper_type))
	var/turf/offset_corner = locate(engine_x, patch_y, stack_z[2])
	committed_rects += list(list(stack_z[2], engine_x, patch_y, 5, 5))
	var/list/base_probe = rd_probe_class_at(tamper_type, 2, /area/overmap_encounter/planetoid/beach, FALSE, tamper_claim, offset_corner)
	RD_CALL("rd_level_release")(stack_z[2], engine_x, patch_y, 5, 5, /turf/open/space/basic, space_area)
	committed_rects.Cut()
	space_area.rd_refresh_turfs(stack_z[2])
	var/expected_offset1_plane = GET_NEW_PLANE(initial(tamper_type.plane), 1)
	if(!islist(base_probe) || !islist(base_probe["plane_samples"]) || length(base_probe["plane_samples"]) != 2)
		qdel(tamper_claim)
		return TEST_FAIL("Expected 2 plane_samples from offset-1 probe of [tamper_type]")
	if(base_probe["row"]?["plane"] != expected_offset1_plane || base_probe["plane_samples"][1]["z"] != stack_z[2])
		qdel(tamper_claim)
		return TEST_FAIL("Unexpected offset-1 probe plane=[base_probe["row"]?["plane"]] z=[base_probe["plane_samples"][1]["z"]]")
	var/offset1_cert = RD_CALL("rd_class_certify")(tamper_type, list("evidence" = "probe", "probe" = base_probe))
	if(offset1_cert != TRUE)
		qdel(tamper_claim)
		return TEST_FAIL("Non-zero plane-offset certification refused [tamper_type] on depth 2: [offset1_cert]")
	var/list/flat_probe = rd_probe_class(tamper_type, 2, tamper_claim)
	var/flat_cert = RD_CALL("rd_class_certify")(tamper_type, list("evidence" = "probe", "probe" = flat_probe))
	qdel(tamper_claim)
	if(flat_cert != TRUE)
		return TEST_FAIL("Offset-0 re-certification disagreed with offset-1 certification for [tamper_type]: [flat_cert]")

	var/list/missing_samples = base_probe.Copy()
	missing_samples -= "plane_samples"
	if(RD_CALL("rd_class_certify")(tamper_type, list("evidence" = "probe", "probe" = missing_samples)) == TRUE)
		return TEST_FAIL("rd_class_certify accepted self.plane without plane_samples")

	var/list/short_samples = base_probe.Copy()
	short_samples["plane_samples"] = list(base_probe["plane_samples"][1])
	if(RD_CALL("rd_class_certify")(tamper_type, list("evidence" = "probe", "probe" = short_samples)) == TRUE)
		return TEST_FAIL("rd_class_certify accepted incomplete plane_samples")

	var/list/wrong_writer = base_probe.Copy()
	var/list/ws = base_probe["plane_samples"][1].Copy()
	ws["writers"] = list("/turf/open/Initialize")
	wrong_writer["plane_samples"] = list(ws, base_probe["plane_samples"][2])
	if(RD_CALL("rd_class_certify")(tamper_type, list("evidence" = "probe", "probe" = wrong_writer)) == TRUE)
		return TEST_FAIL("rd_class_certify accepted forged plane writer proc")

	var/list/wrong_value = base_probe.Copy()
	var/list/wrow = base_probe["row"].Copy()
	wrow["plane"] = WALL_PLANE
	wrong_value["row"] = wrow
	var/list/vs1 = base_probe["plane_samples"][1].Copy()
	var/list/vs2 = base_probe["plane_samples"][2].Copy()
	vs1["value"] = WALL_PLANE
	vs2["value"] = WALL_PLANE
	wrong_value["plane_samples"] = list(vs1, vs2)
	if(RD_CALL("rd_class_certify")(tamper_type, list("evidence" = "probe", "probe" = wrong_value)) == TRUE)
		return TEST_FAIL("rd_class_certify accepted mismatched self.plane value")

	var/list/wrong_z = base_probe.Copy()
	var/list/zs1 = base_probe["plane_samples"][1].Copy()
	zs1["z"] = stack_z[1]
	wrong_z["plane_samples"] = list(zs1, base_probe["plane_samples"][2])
	if(RD_CALL("rd_class_certify")(tamper_type, list("evidence" = "probe", "probe" = wrong_z)) == TRUE)
		return TEST_FAIL("rd_class_certify accepted plane value inconsistent with sample z offset")

	var/define_refused = FALSE
	var/turf/open/sand_path = /turf/open/misc/asteroid/sand/beach/late_stack_fixture
	var/gas = initial(sand_path.initial_gas_mix)
	var/list/bad_image_row = list(
		"flags_1" = initial(sand_path.flags_1) | INITIALIZED_1,
		"baseturfs" = rd_image_baseturfs(sand_path),
		"name" = initial(sand_path.name),
		"initial_gas_mix" = gas,
		"air" = rd_image_shared_air(gas),
		"icon_state" = initial(sand_path.icon_state),
		"plane" = FLOOR_PLANE,
		"version" = 3,
	)
	try
		RD_CALL("rd_image_define")(sand_path, bad_image_row)
	catch(var/exception/err)
		if(findtext("[err]", "plane"))
			define_refused = TRUE
	if(!define_refused)
		return TEST_FAIL("rd_image_define must continue refusing caller-supplied plane")

	TEST_NOTICE(src, "Late multi-level certification, 3-depth parity, and negative controls passed")

/// Re-certify every class declared in rd_class_declarations() AFTER a three-level
/// stack exists and assert the result matches boot-time certification identically.
/datum/unit_test/rustdream_recertify_after_stack
	priority = TEST_LONGER
	var/obj/structure/overmap/planet/beach/level_fixture/contact

/datum/unit_test/rustdream_recertify_after_stack/Destroy()
	if(!QDELETED(contact) && contact.loaded)
		contact.cancel_despawn_timer()
		contact.unload_level()
	contact = null
	return ..()

/datum/unit_test/rustdream_recertify_after_stack/Run()
	if(!rd_has("level_certify") || !rd_can_commit_planet())
		return

	var/has_three_stack = FALSE
	for(var/z in 1 to length(SSmapping.z_level_to_stack))
		var/list/stack = SSmapping.z_level_to_stack[z]
		if(islist(stack) && length(stack) >= 3)
			has_three_stack = TRUE
			break
	if(!has_three_stack || SSmapping.max_plane_offset < 2)
		contact = allocate(/obj/structure/overmap/planet/beach/level_fixture, SSovermap.get_unused_overmap_square())
		contact.preserve_level = FALSE
		contact.zone_band = 1
		contact.worldgen_seed = 43719
		rand_seed(contact.worldgen_seed)
		var/failure = contact.load_level()
		if(failure || !contact.loaded)
			return TEST_FAIL("Could not establish a 3-level stack before re-certification: [failure]")
		contact.cancel_despawn_timer()
	if(SSmapping.max_plane_offset < 2)
		return TEST_FAIL("Expected max_plane_offset >= 2 before re-certification, got [SSmapping.max_plane_offset]")

	var/list/groups = rd_class_declarations()
	var/checked = 0
	var/checked_dirt = FALSE
	var/checked_mycelial_open = FALSE
	var/checked_mycelial_wall = FALSE
	for(var/turf/path as anything in groups)
		var/datum/rd_certified_class/group = groups[path]
		if(!SSrd_planet_tiles.certified_classes[path])
			return TEST_FAIL("Declared class [path] was NOT certified at boot")
		var/result = group.certify(path)
		if(result != TRUE)
			return TEST_FAIL("Late re-certification of [path] (evidence=[group.evidence]) disagreed with boot: [result]")
		checked++
		if(path == /turf/open/misc/dirt/dry)
			checked_dirt = TRUE
		if(path == /turf/open/misc/mycelial/canopy_loam)
			checked_mycelial_open = TRUE
		if(path == /turf/closed/mineral/mycelial/terrace)
			checked_mycelial_wall = TRUE

	if(!checked_dirt)
		return TEST_FAIL("Expected /turf/open/misc/dirt/dry in rd_class_declarations()")
	if(rd_has("level_smoothed") && (!checked_mycelial_open || !checked_mycelial_wall))
		return TEST_FAIL("Expected smoothed mycelial classes in rd_class_declarations()")
	TEST_NOTICE(src, "Re-certified all [checked] declared classes after a 3-level stack (all matched boot)")
