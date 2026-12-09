/// Exercises the general /datum/worldgen_v2 terrain-table route and verifies
/// tile-by-tile parity against the DM fallback path plus clean refusal handling.

/area/overmap_encounter/planetoid/rd_table_test_surface
	name = "\improper Table Test Surface"
	outdoors = TRUE
	static_lighting = FALSE
	ambient_lighting = TRUE
	base_lighting_color = LIGHT_COLOR_TUNGSTEN
	base_lighting_alpha = 255

/area/overmap_encounter/planetoid/rd_table_test_surface/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/rd_table_test_cave
	name = "\improper Table Test Cave"
	outdoors = FALSE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#3D5A66"
	base_lighting_alpha = 40

/area/overmap_encounter/planetoid/rd_table_test_cave/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/rd_table_test_extra
	name = "\improper Table Test Extra"
	outdoors = FALSE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#3C7FA6"
	base_lighting_alpha = 110

/area/overmap_encounter/planetoid/rd_table_test_extra/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/datum/planet_environment/rd_table_test
	area_type = /area/overmap_encounter/planetoid/rd_table_test_surface
	baseturf = /turf/open/misc/asteroid/sand/beach

/datum/planet_layer/rd_table_test_deep
	layer_name = "Deep"
	area_type = /area/overmap_encounter/planetoid/rd_table_test_cave
	baseturf = /turf/open/misc/asteroid/sand/beach/dense

/datum/planet_layer/rd_table_test_mid
	layer_name = "Mid"
	area_type = /area/overmap_encounter/planetoid/rd_table_test_cave
	baseturf = /turf/open/misc/asteroid/sand/beach/dense

/datum/planet_layer/rd_table_test_top
	layer_name = "Top"
	area_type = /area/overmap_encounter/planetoid/rd_table_test_surface
	baseturf = /turf/open/misc/asteroid/sand/beach
	static_lighting = FALSE
	ambient_lighting = TRUE

/datum/worldgen_v2/rd_table_test
	uses_terrain_table = TRUE

/datum/worldgen_v2/rd_table_test/realize_stack(datum/map_footprint/primary_fp, list/datum/space_level/levels, list/area/layer_areas, zone_band = ZONE_GREEN, throttled = TRUE)
	if(!primary_fp || length(levels) < PLANET_STACK_DEPTH)
		return FALSE
	var/size = plan_size
	var/ox = primary_fp.low_x
	var/oy = primary_fp.low_y
	var/datum/space_level/top_level = levels[1]
	var/datum/space_level/mid_level = levels[2]
	var/datum/space_level/deep_level = levels[3]
	var/top_z = top_level.z_value
	var/mid_z = mid_level.z_value
	var/deep_z = deep_level.z_value
	for(var/ly in 1 to size)
		for(var/lx in 1 to size)
			var/border = lx <= 3 || ly <= 3 || lx >= size - 2 || ly >= size - 2
			place_turf(locate(ox + lx - 1, oy + ly - 1, deep_z), border ? /turf/closed/mineral/mycelial/abyss : /turf/open/misc/asteroid/sand/beach/dense)
			var/extra = (lx > 10 && lx <= 20 && ly > 10 && ly <= 20) ? /area/overmap_encounter/planetoid/rd_table_test_extra : null
			place_turf(locate(ox + lx - 1, oy + ly - 1, mid_z), border ? /turf/closed/mineral/mycelial/terrace : /turf/open/misc/asteroid/sand/beach/dense, extra)
			var/top_turf = (lx > 12 && lx <= 18 && ly > 12 && ly <= 18) ? /turf/open/water/beach : /turf/open/misc/asteroid/sand/beach
			place_turf(locate(ox + lx - 1, oy + ly - 1, top_z), top_turf, null, lx == 5 && ly == 5)
		if(throttled)
			SSovermap.worldgen_yield(TRUE, min_iterations = 1)
	if(!commit_planned_terrain())
		return FALSE
	new /obj/structure/ladder(locate(ox + 25, oy + 25, mid_z))
	new /obj/structure/ladder(locate(ox + 25, oy + 25, top_z))
	return TRUE

/datum/planet/multiz/rd_table_test
	planet_size = PLANET_MIN_SIZE
	environment = /datum/planet_environment/rd_table_test
	worldgen_type = /datum/worldgen_v2/rd_table_test
	layer_types = list(
		/datum/planet_layer/rd_table_test_deep,
		/datum/planet_layer/rd_table_test_mid,
		/datum/planet_layer/rd_table_test_top,
	)

/datum/overmap/planet/rd_table_test
	name = "Table Test Planet"
	spawn_rate = -1
	planet_template = /datum/planet/multiz/rd_table_test

/obj/structure/overmap/planet/rd_table_test
	planet = /datum/overmap/planet/rd_table_test

/datum/unit_test/rustdream_planet_table/Run()
	if(!rd_has("planet_table"))
		if(!rd_table_route_block(/datum/worldgen_v2/rd_table_test))
			return TEST_FAIL("Terrain table route must decline without engine capability.")
		return
	// Invalid request returns text error rather than raising a runtime.
	var/bad = RD_CALL("rd_planet_table_submit")(list(
		"width" = 2,
		"height" = 2,
		"seed" = 1,
		"band" = 0,
		"deadline" = null,
		"levels" = list(list("turfs" = list(/turf/open/misc/asteroid/sand/beach), "classes" = list())),
	))
	if(!istext(bad))
		return TEST_FAIL("Invalid terrain table submission must return diagnostic text, got: [bad]")

	var/old_flag = CONFIG_GET(flag/rustdream_recipe_planets)
	var/old_stacked = CONFIG_GET(flag/enable_stacked_planets)
	CONFIG_SET(flag/rustdream_recipe_planets, TRUE)
	CONFIG_SET(flag/enable_stacked_planets, TRUE)
	var/list/route = rd_planet_route(/datum/planet/multiz/rd_table_test)
	if(route["route"] != "table")
		CONFIG_SET(flag/rustdream_recipe_planets, old_flag)
		CONFIG_SET(flag/enable_stacked_planets, old_stacked)
		return TEST_FAIL("Expected table route, got [json_encode(route)]")

	var/turf/spot_native = SSovermap.get_unused_overmap_square()
	var/obj/structure/overmap/planet/rd_table_test/native_contact = new(spot_native)
	native_contact.preserve_level = FALSE
	native_contact.worldgen_seed = 4242
	var/native_err = native_contact.load_level()
	if(native_err || !native_contact.loaded || !native_contact.rd_native_ground)
		qdel(native_contact)
		CONFIG_SET(flag/rustdream_recipe_planets, old_flag)
		CONFIG_SET(flag/enable_stacked_planets, old_stacked)
		return TEST_FAIL("Native table planet failed to build: [native_err]")
	var/list/native_snap = snapshot_planet(native_contact.footprint)
	native_contact.unload_level()
	var/deadline = world.time + 30 SECONDS
	while((native_contact.unloading || native_contact.mapzone) && world.time < deadline)
		sleep(world.tick_lag)
	qdel(native_contact)

	CONFIG_SET(flag/rustdream_recipe_planets, FALSE)
	var/turf/spot_dm = SSovermap.get_unused_overmap_square()
	var/obj/structure/overmap/planet/rd_table_test/dm_contact = new(spot_dm)
	dm_contact.preserve_level = FALSE
	dm_contact.worldgen_seed = 4242
	var/dm_err = dm_contact.load_level()
	if(dm_err || !dm_contact.loaded || dm_contact.rd_native_ground)
		qdel(dm_contact)
		CONFIG_SET(flag/rustdream_recipe_planets, old_flag)
		CONFIG_SET(flag/enable_stacked_planets, old_stacked)
		return TEST_FAIL("Fallback DM planet failed to build: [dm_err]")
	var/list/dm_snap = snapshot_planet(dm_contact.footprint)
	dm_contact.unload_level()
	deadline = world.time + 30 SECONDS
	while((dm_contact.unloading || dm_contact.mapzone) && world.time < deadline)
		sleep(world.tick_lag)
	qdel(dm_contact)
	CONFIG_SET(flag/rustdream_recipe_planets, old_flag)
	CONFIG_SET(flag/enable_stacked_planets, old_stacked)

	if(length(native_snap) != length(dm_snap))
		return TEST_FAIL("Depth count mismatch: native=[length(native_snap)] dm=[length(dm_snap)]")
	for(var/depth in 1 to length(native_snap))
		var/list/a = native_snap[depth]
		var/list/b = dm_snap[depth]
		if(length(a) != length(b))
			return TEST_FAIL("Tile count mismatch at depth [depth]: native=[length(a)] dm=[length(b)]")
		for(var/i in 1 to length(a))
			if(a[i] != b[i])
				return TEST_FAIL("Tile diff at depth [depth] index [i]: native='[a[i]]' dm='[b[i]]'")

/datum/unit_test/rustdream_planet_table/proc/snapshot_planet(datum/map_footprint/root)
	var/list/out = list()
	var/smooth_deadline = world.time + 15 SECONDS
	while(length(SSicon_smooth.smooth_queue) && world.time < smooth_deadline)
		sleep(world.tick_lag)
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		var/list/rows = list()
		for(var/y in layer.low_y to layer.high_y)
			for(var/x in layer.low_x to layer.high_x)
				var/turf/T = locate(x, y, layer.z_value)
				var/area/A = T.loc
				var/movables = 0
				for(var/atom/movable/M as anything in T.contents)
					if(M != T.lighting_object)
						movables++
				rows += "[T.type]|[A?.type]|[T.icon]|[T.icon_state]|[T.dir]|[T.color]|[T.plane]|[T.layer]|[length(T.overlays)]|[T.opacity]|[T.density]|[T.smoothing_junction]|[T.turf_flags & NO_RUINS]|[movables]"
		out += list(rows)
	return out
