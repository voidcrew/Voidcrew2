/// Verifies that a stacked whole-level planet built through the native route ends
/// in the exact same lighting state whether built cold (minting its levels and
/// creating an override area not in layer_types for the first time) or warm
/// (reusing the released whole-level stack after that area type already existed).

/area/overmap_encounter/planetoid/rd_cw_surface
	name = "\improper Cold Warm Surface"
	outdoors = TRUE
	static_lighting = FALSE
	ambient_lighting = TRUE
	base_lighting_color = LIGHT_COLOR_TUNGSTEN
	base_lighting_alpha = 255

/area/overmap_encounter/planetoid/rd_cw_surface/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/rd_cw_cave
	name = "\improper Cold Warm Cave"
	outdoors = FALSE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#3D5A66"
	base_lighting_alpha = 40

/area/overmap_encounter/planetoid/rd_cw_cave/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/rd_cw_override
	name = "\improper Cold Warm Override"
	outdoors = FALSE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#3C7FA6"
	base_lighting_alpha = 110

/area/overmap_encounter/planetoid/rd_cw_override/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/rd_cw_deep
	name = "\improper Cold Warm Deep"
	outdoors = FALSE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#2C5E7A"
	base_lighting_alpha = 70

/area/overmap_encounter/planetoid/rd_cw_deep/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/turf/open/openspace/rd_cw_aperture
	name = "cold warm aperture"
	baseturfs = /turf/open/openspace/rd_cw_aperture
	initial_gas_mix = OPENTURF_DEFAULT_ATMOS
	planetary_atmos = TRUE
	rd_see_through = TRUE
	lazy_openspace_init = TRUE

/turf/open/misc/asteroid/sand/beach/rd_cw_window
	name = "cold warm window"
	baseturfs = /turf/open/misc/asteroid/sand/beach/rd_cw_window
	initial_gas_mix = OPENTURF_DEFAULT_ATMOS
	planetary_atmos = TRUE
	alpha = 165
	rd_see_through = TRUE

/datum/planet_environment/rd_cw_light_test
	area_type = /area/overmap_encounter/planetoid/rd_cw_surface
	baseturf = /turf/open/misc/asteroid/sand/beach

/datum/planet_layer/rd_cw_deep
	layer_name = "Deep"
	area_type = /area/overmap_encounter/planetoid/rd_cw_deep
	baseturf = /turf/open/misc/asteroid/sand/beach/dense

/datum/planet_layer/rd_cw_mid
	layer_name = "Mid"
	area_type = /area/overmap_encounter/planetoid/rd_cw_cave
	baseturf = /turf/open/misc/asteroid/sand/beach/dense

/datum/planet_layer/rd_cw_top
	layer_name = "Top"
	area_type = /area/overmap_encounter/planetoid/rd_cw_surface
	baseturf = /turf/open/misc/asteroid/sand/beach
	static_lighting = FALSE
	ambient_lighting = TRUE

/datum/worldgen_v2/rd_cw_light_test
	uses_terrain_table = TRUE

/datum/worldgen_v2/rd_cw_light_test/realize_stack(datum/map_footprint/primary_fp, list/datum/space_level/levels, list/area/layer_areas, zone_band = ZONE_GREEN, throttled = TRUE)
	if(!primary_fp || length(levels) < PLANET_STACK_DEPTH)
		return FALSE
	var/size = plan_size
	for(var/ly in 1 to size)
		var/in_y = ly >= 40 && ly <= 59
		for(var/lx in 1 to size)
			var/in_patch = in_y && lx >= 40 && lx <= 59
			set_planned_turf(3, lx, ly, /turf/open/misc/asteroid/sand/beach/dense)
			if(in_patch)
				set_planned_turf(2, lx, ly, /turf/open/openspace/rd_cw_aperture, /area/overmap_encounter/planetoid/rd_cw_override)
				set_planned_turf(1, lx, ly, /turf/open/misc/asteroid/sand/beach/rd_cw_window)
			else
				set_planned_turf(2, lx, ly, /turf/open/misc/asteroid/sand/beach/dense)
				set_planned_turf(1, lx, ly, /turf/open/misc/asteroid/sand/beach)
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
	return commit_planned_terrain()

/datum/planet/multiz/rd_cw_light_test
	whole_level = TRUE
	planet_size = PLANET_FULL_SIZE
	environment = /datum/planet_environment/rd_cw_light_test
	worldgen_type = /datum/worldgen_v2/rd_cw_light_test
	layer_types = list(
		/datum/planet_layer/rd_cw_deep,
		/datum/planet_layer/rd_cw_mid,
		/datum/planet_layer/rd_cw_top,
	)

/datum/overmap/planet/rd_cw_light_test
	name = "Cold Warm Lighting Test Planet"
	spawn_rate = -1
	planet_template = /datum/planet/multiz/rd_cw_light_test

/obj/structure/overmap/planet/rd_cw_light_test
	planet = /datum/overmap/planet/rd_cw_light_test

/datum/unit_test/rustdream_planet_light_cold_warm
	priority = TEST_LONGER
	var/obj/structure/overmap/planet/rd_cw_light_test/active_contact
	var/old_recipe_flag
	var/old_stacked_flag
	var/old_checked_unload
	var/flags_saved = FALSE

/datum/unit_test/rustdream_planet_light_cold_warm/Destroy()
	if(!QDELETED(active_contact))
		if(active_contact.loaded)
			active_contact.cancel_despawn_timer()
			active_contact.unload_level()
		qdel(active_contact)
		active_contact = null
	if(flags_saved)
		CONFIG_SET(flag/rustdream_recipe_planets, old_recipe_flag)
		CONFIG_SET(flag/enable_stacked_planets, old_stacked_flag)
		CONFIG_SET(flag/rustdream_checked_unload, old_checked_unload)
		flags_saved = FALSE
	return ..()

/datum/unit_test/rustdream_planet_light_cold_warm/proc/certify_fixtures()
	RD_CALL("rd_class_vertical")(/turf/open/openspace/rd_cw_aperture, "open")
	RD_CALL("rd_class_vertical")(/turf/open/misc/asteroid/sand/beach/rd_cw_window, "window")
	RD_CALL("rd_class_see_through")(/turf/open/openspace/rd_cw_aperture, TRUE)
	RD_CALL("rd_class_see_through")(/turf/open/misc/asteroid/sand/beach/rd_cw_window, TRUE)
	SSrd_planet_tiles.vertical_classes[/turf/open/openspace/rd_cw_aperture] = "open"
	SSrd_planet_tiles.vertical_classes[/turf/open/misc/asteroid/sand/beach/rd_cw_window] = "window"
	if(!SSrd_planet_tiles.certified_classes[/turf/open/openspace/rd_cw_aperture])
		var/datum/rd_certified_class/open_claim = new(list(/turf/open/openspace/rd_cw_aperture), null, null, "probe", 0, "open", TRUE)
		var/open_res = open_claim.certify(/turf/open/openspace/rd_cw_aperture)
		qdel(open_claim)
		if(open_res != TRUE)
			return "rd_cw_aperture failed certification: [open_res]"
		SSrd_planet_tiles.certified_classes[/turf/open/openspace/rd_cw_aperture] = TRUE
	if(!SSrd_planet_tiles.certified_classes[/turf/open/misc/asteroid/sand/beach/rd_cw_window])
		var/datum/rd_certified_class/win_claim = new(list(/turf/open/misc/asteroid/sand/beach/rd_cw_window), null, null, "probe", 0, "window", TRUE)
		var/win_res = win_claim.certify(/turf/open/misc/asteroid/sand/beach/rd_cw_window)
		qdel(win_claim)
		if(win_res != TRUE)
			return "rd_cw_window failed certification: [win_res]"
		SSrd_planet_tiles.certified_classes[/turf/open/misc/asteroid/sand/beach/rd_cw_window] = TRUE
	return null

/datum/unit_test/rustdream_planet_light_cold_warm/proc/wait_lighting_settle(cap_ds = 20 SECONDS)
	var/deadline = world.time + cap_ds
	if(SSlighting.rd_native)
		var/idle = 0
		while(world.time < deadline)
			if(!length(SSlighting.rd_dirty_overlay_cells) && !length(SSlighting.rd_overlay_queue))
				idle++
				if(idle >= 3)
					return TRUE
			else
				idle = 0
			sleep(world.tick_lag)
		return FALSE
	while((length(SSlighting.sources_queue) || length(SSlighting.corners_queue) || length(SSlighting.objects_queue)) && world.time < deadline)
		sleep(world.tick_lag)
	return TRUE

/datum/unit_test/rustdream_planet_light_cold_warm/proc/measure_lighting_state(datum/map_footprint/root)
	var/list/layers = root.get_stack_footprints()
	var/list/zs = list()
	var/list/dm_holders = list()
	var/list/native_rx = list()
	var/list/registered = list()
	var/list/vstats = list()
	var/patch_dm_holders = 0
	var/patch_native_rx = 0
	var/native_light = !!SSlighting.rd_native

	for(var/depth in 1 to length(layers))
		var/datum/map_footprint/layer = layers[depth]
		zs += layer.z_value
		var/d_dm = 0
		var/d_rx = 0
		var/d_reg = 0
		for(var/turf/tile as anything in layer.get_block())
			if(native_light)
				if(RD_CALL("rd_light_dm_holder")(tile))
					d_dm++
				if(RD_CALL("rd_light_receiver")(tile))
					d_rx++
			else if(tile.lighting_object)
				d_dm++
			if(tile.rd_light_registered)
				d_reg++
			if(depth == 2 && tile.type == /turf/open/openspace/rd_cw_aperture)
				if(native_light ? !!RD_CALL("rd_light_dm_holder")(tile) : !!tile.lighting_object)
					patch_dm_holders++
				if(native_light && RD_CALL("rd_light_receiver")(tile))
					patch_native_rx++
			CHECK_TICK
		dm_holders += d_dm
		native_rx += d_rx
		registered += d_reg
		vstats += list(RD_CALL("rd_vertical_stats")(layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height()))

	// Verify real vertical light propagation from depth 3 up into the depth 2 override aperture.
	var/datum/map_footprint/mid_layer = layers[2]
	var/datum/map_footprint/deep_layer = layers[3]
	var/turf/mid_center = locate(mid_layer.low_x + 49, mid_layer.low_y + 49, mid_layer.z_value)
	var/turf/deep_center = locate(deep_layer.low_x + 49, deep_layer.low_y + 49, deep_layer.z_value)
	var/obj/item/wrench/lamp = new(deep_center)
	lamp.set_light(l_range = 4, l_power = 2, l_color = "#ffdd88", l_on = TRUE)
	sleep(4 * world.tick_lag)
	wait_lighting_settle(10 SECONDS)
	var/deep_lum = deep_center.get_lumcount()
	var/mid_lum = mid_center.get_lumcount()
	var/mid_holder_after_light = native_light ? !!RD_CALL("rd_light_dm_holder")(mid_center) : !!mid_center.lighting_object
	qdel(lamp)
	sleep(3 * world.tick_lag)

	return list(
		"zs" = zs,
		"dm_holders" = dm_holders,
		"native_rx" = native_rx,
		"registered" = registered,
		"patch_dm_holders" = patch_dm_holders,
		"patch_native_rx" = patch_native_rx,
		"vstats" = vstats,
		"deep_lum" = deep_lum,
		"mid_lum" = mid_lum,
		"mid_holder_after_light" = mid_holder_after_light,
	)

/datum/unit_test/rustdream_planet_light_cold_warm/Run()
	if(!SSlighting.rd_native || !rd_has("planet_table") || !rd_has("level_see_through") || !rd_has("level_vertical") || !rd_has("level_certify") || !rd_can_commit_planet())
		return

	var/cert_err = certify_fixtures()
	if(cert_err)
		return TEST_FAIL(cert_err)

	old_recipe_flag = CONFIG_GET(flag/rustdream_recipe_planets)
	old_stacked_flag = CONFIG_GET(flag/enable_stacked_planets)
	old_checked_unload = CONFIG_GET(flag/rustdream_checked_unload)
	flags_saved = TRUE
	CONFIG_SET(flag/rustdream_recipe_planets, TRUE)
	CONFIG_SET(flag/enable_stacked_planets, TRUE)
	CONFIG_SET(flag/rustdream_checked_unload, TRUE)

	if(GLOB.areas_by_type[/area/overmap_encounter/planetoid/rd_cw_override])
		return TEST_FAIL("Override area already existed before cold build.")

	// 1. Cold build: mints a fresh whole-level 3-z stack and creates rd_cw_override for the first time.
	active_contact = new(SSovermap.get_unused_overmap_square())
	active_contact.preserve_level = FALSE
	active_contact.zone_band = 1
	active_contact.worldgen_seed = 42777
	rand_seed(42777)
	var/cold_err = active_contact.load_level()
	if(cold_err || !active_contact.loaded || !active_contact.rd_native_ground)
		return TEST_FAIL("Cold native build failed: err=[cold_err] loaded=[active_contact.loaded] native=[active_contact.rd_native_ground]")
	active_contact.cancel_despawn_timer()
	if(!wait_lighting_settle(20 SECONDS))
		return TEST_FAIL("Cold build lighting did not settle")
	var/list/cold = measure_lighting_state(active_contact.footprint)

	// Unload cold build cleanly so the next build reuses the released whole-level stack.
	active_contact.unload_level()
	var/deadline = world.time + 45 SECONDS
	while((active_contact.unloading || active_contact.mapzone) && world.time < deadline)
		sleep(world.tick_lag)
	if(active_contact.loaded || active_contact.unloading || active_contact.mapzone)
		return TEST_FAIL("Cold build did not finish unloading within timeout")
	QDEL_NULL(active_contact)

	// 2. Warm build: same seed on the reused whole-level 3-z stack, after rd_cw_override has already existed.
	active_contact = new(SSovermap.get_unused_overmap_square())
	active_contact.preserve_level = FALSE
	active_contact.zone_band = 1
	active_contact.worldgen_seed = 42777
	rand_seed(42777)
	var/warm_err = active_contact.load_level()
	if(warm_err || !active_contact.loaded || !active_contact.rd_native_ground)
		return TEST_FAIL("Warm native build failed: err=[warm_err] loaded=[active_contact.loaded] native=[active_contact.rd_native_ground]")
	active_contact.cancel_despawn_timer()
	if(!wait_lighting_settle(20 SECONDS))
		return TEST_FAIL("Warm build lighting did not settle")
	var/list/warm = measure_lighting_state(active_contact.footprint)

	// Unload warm build cleanly.
	active_contact.unload_level()
	deadline = world.time + 45 SECONDS
	while((active_contact.unloading || active_contact.mapzone) && world.time < deadline)
		sleep(world.tick_lag)
	QDEL_NULL(active_contact)

	if(json_encode(cold["zs"]) != json_encode(warm["zs"]))
		return TEST_FAIL("Warm build did not reuse the released whole-level stack: cold=[json_encode(cold["zs"])] warm=[json_encode(warm["zs"])]")

	for(var/depth in 1 to 3)
		if(cold["dm_holders"][depth] != warm["dm_holders"][depth])
			return TEST_FAIL("Depth [depth] dm_holders mismatch cold=[cold["dm_holders"][depth]] warm=[warm["dm_holders"][depth]]")
		if(cold["native_rx"][depth] != warm["native_rx"][depth])
			return TEST_FAIL("Depth [depth] native_rx mismatch cold=[cold["native_rx"][depth]] warm=[warm["native_rx"][depth]]")
		if(cold["registered"][depth] != warm["registered"][depth])
			return TEST_FAIL("Depth [depth] light_registered mismatch cold=[cold["registered"][depth]] warm=[warm["registered"][depth]]")
		if(json_encode(cold["vstats"][depth]) != json_encode(warm["vstats"][depth]))
			return TEST_FAIL("Depth [depth] vertical stats mismatch cold=[json_encode(cold["vstats"][depth])] warm=[json_encode(warm["vstats"][depth])]")

	if(cold["patch_dm_holders"] != warm["patch_dm_holders"] || cold["patch_native_rx"] != warm["patch_native_rx"])
		return TEST_FAIL("Override aperture patch mismatch cold=(dm=[cold["patch_dm_holders"]],rx=[cold["patch_native_rx"]]) warm=(dm=[warm["patch_dm_holders"]],rx=[warm["patch_native_rx"]])")

	if(SSlighting.rd_native && SSlighting.rd_renderer_owned)
		if(cold["patch_dm_holders"] != 0)
			return TEST_FAIL("Declared see-through override patch must use anonymous planned holders, got [cold["patch_dm_holders"]] DM holders")
		if(cold["patch_native_rx"] != 400)
			return TEST_FAIL("Expected 400 native receivers in override aperture patch, got [cold["patch_native_rx"]]")
		if(cold["vstats"][2]["light_down"] != 400 || warm["vstats"][2]["light_down"] != 400)
			return TEST_FAIL("Expected 400 depth-2 vertical light links both cold and warm, got cold=[cold["vstats"][2]["light_down"]] warm=[warm["vstats"][2]["light_down"]]")
		if(cold["mid_holder_after_light"] || warm["mid_holder_after_light"])
			return TEST_FAIL("Vertical lighting on declared aperture must stay anonymous without materializing a DM holder")

	if(cold["mid_lum"] <= 0 || warm["mid_lum"] <= 0 || abs(cold["mid_lum"] - warm["mid_lum"]) > 0.01)
		return TEST_FAIL("Vertical light from depth 3 into depth 2 override aperture differed: cold=[cold["mid_lum"]] (deep=[cold["deep_lum"]]) warm=[warm["mid_lum"]] (deep=[warm["deep_lum"]])")
