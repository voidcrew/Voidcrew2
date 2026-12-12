// Behaviour tests for engine-managed see-through turfs (rd_see_through / rd_class_see_through /
// lazy_openspace_init / static_overlay image certification).

/proc/rd_see_through_test_water_overlay()
	var/static/mutable_appearance/overlay
	if(!overlay)
		overlay = mutable_appearance('icons/turf/beach.dmi', "water", alpha = 110)
	return overlay

/turf/open/openspace/rd_see_through_fixture
	name = "open water fixture"
	baseturfs = /turf/open/openspace/rd_see_through_fixture
	initial_gas_mix = OPENTURF_DEFAULT_ATMOS
	planetary_atmos = TRUE
	rd_see_through = TRUE
	lazy_openspace_init = TRUE

/turf/open/openspace/rd_see_through_fixture/Initialize(mapload)
	. = ..()
	overlays += rd_see_through_test_water_overlay()

/turf/open/misc/asteroid/sand/beach/rd_see_through_window_fixture
	name = "see-through surface fixture"
	baseturfs = /turf/open/misc/asteroid/sand/beach/rd_see_through_window_fixture
	initial_gas_mix = OPENTURF_DEFAULT_ATMOS
	planetary_atmos = TRUE
	alpha = 165
	rd_see_through = TRUE

/turf/open/water/beach/deep/rd_lazy_water_fixture
	name = "lazy sea fixture"
	baseturfs = /turf/open/water/beach/deep/rd_lazy_water_fixture
	planetary_atmos = TRUE
	light_range = 0
	light_power = 0
	alpha = 165
	rd_see_through = TRUE
	lazy_water_init = TRUE
	fish_source = /datum/fish_source/ocean

/datum/unit_test/rustdream_see_through
	priority = TEST_LONGER
	var/obj/structure/overmap/planet/beach/level_fixture/contact
	var/list/spawned = list()

/datum/unit_test/rustdream_see_through/Destroy()
	for(var/datum/thing as anything in spawned)
		if(!QDELETED(thing))
			qdel(thing, force = TRUE)
	spawned.Cut()
	if(!QDELETED(contact) && contact.loaded)
		contact.cancel_despawn_timer()
		contact.unload_level()
	contact = null
	return ..()

/datum/unit_test/rustdream_see_through/Run()
	if(!rd_has("level_see_through") || !rd_has("level_vertical") || !rd_has("level_certify") || !rd_can_commit_planet())
		return

	// 1. Register vertical + see-through declarations and certify both classes via live probe.
	var/mutable_appearance/water_overlay = rd_see_through_test_water_overlay()
	RD_CALL("rd_class_vertical")(/turf/open/openspace/rd_see_through_fixture, "open")
	RD_CALL("rd_class_vertical")(/turf/open/misc/asteroid/sand/beach/rd_see_through_window_fixture, "window")
	RD_CALL("rd_class_see_through")(/turf/open/openspace/rd_see_through_fixture, TRUE)
	RD_CALL("rd_class_see_through")(/turf/open/misc/asteroid/sand/beach/rd_see_through_window_fixture, TRUE)
	SSrd_planet_tiles.vertical_classes[/turf/open/openspace/rd_see_through_fixture] = "open"
	SSrd_planet_tiles.vertical_classes[/turf/open/misc/asteroid/sand/beach/rd_see_through_window_fixture] = "window"

	var/datum/rd_certified_class/open_claim = new(list(/turf/open/openspace/rd_see_through_fixture), null, null, "probe", 0, "open", TRUE, water_overlay)
	var/open_result = open_claim.certify(/turf/open/openspace/rd_see_through_fixture)
	qdel(open_claim)
	if(open_result != TRUE)
		return TEST_FAIL("Expected openspace see-through fixture with static_overlay to certify, got: [open_result]")

	var/datum/rd_certified_class/window_claim = new(list(/turf/open/misc/asteroid/sand/beach/rd_see_through_window_fixture), null, null, "probe", 0, "window", TRUE)
	var/window_result = window_claim.certify(/turf/open/misc/asteroid/sand/beach/rd_see_through_window_fixture)
	qdel(window_claim)
	if(window_result != TRUE)
		return TEST_FAIL("Expected window see-through fixture to certify, got: [window_result]")

	// 2. Establish a 3-level stack to test stacking, ChangeTurf, falling, air, lighting, and unload obligations.
	contact = allocate(/obj/structure/overmap/planet/beach/level_fixture, SSovermap.get_unused_overmap_square())
	contact.preserve_level = FALSE
	contact.zone_band = 1
	contact.worldgen_seed = 43721
	rand_seed(contact.worldgen_seed)
	var/failure = contact.load_level()
	if(failure || !contact.loaded || !contact.footprint)
		return TEST_FAIL("Could not establish three-level stack for see-through test: [failure]")
	contact.cancel_despawn_timer()

	var/list/layers = contact.footprint.get_stack_footprints()
	if(length(layers) != 3)
		return TEST_FAIL("Expected 3 stack footprints, got [length(layers)]")
	var/datum/map_footprint/top_layer = layers[1]
	var/datum/map_footprint/mid_layer = layers[2]
	var/datum/map_footprint/bot_layer = layers[3]
	var/cx = top_layer.low_x + 3
	var/cy = top_layer.low_y + 3
	var/turf/top_t = locate(cx, cy, top_layer.z_value)
	var/turf/mid_t = locate(cx, cy, mid_layer.z_value)
	var/turf/bot_t = locate(cx, cy, bot_layer.z_value)

	// 3. Place stacked see-through column: window (top) -> open (mid) -> solid floor (bottom).
	bot_t.ChangeTurf(/turf/open/misc/asteroid/sand/beach)
	mid_t.ChangeTurf(/turf/open/openspace/rd_see_through_fixture)
	top_t.ChangeTurf(/turf/open/misc/asteroid/sand/beach/rd_see_through_window_fixture)
	top_t = locate(cx, cy, top_layer.z_value)
	mid_t = locate(cx, cy, mid_layer.z_value)
	bot_t = locate(cx, cy, bot_layer.z_value)

	if(!istransparentturf(top_t))
		return TEST_FAIL("top window see-through turf must satisfy istransparentturf()")
	if(!istransparentturf(mid_t))
		return TEST_FAIL("mid openspace see-through turf must satisfy istransparentturf()")
	if(HAS_TRAIT(top_t, TURF_Z_TRANSPARENT_TRAIT))
		return TEST_FAIL("native see-through top turf must not attach TURF_Z_TRANSPARENT_TRAIT")
	if(HAS_TRAIT(mid_t, TURF_Z_TRANSPARENT_TRAIT))
		return TEST_FAIL("native see-through mid turf must not attach TURF_Z_TRANSPARENT_TRAIT")
	if(length(top_t._listen_lookup))
		return TEST_FAIL("native see-through top turf must not register signals")
	if(length(mid_t._listen_lookup))
		return TEST_FAIL("lazy openspace see-through mid turf must not register signals")
	if(top_t.alpha != 165)
		return TEST_FAIL("top see-through turf must preserve alpha = 165, got [top_t.alpha]")
	if(length(mid_t.overlays) != 1)
		return TEST_FAIL("mid see-through turf must preserve its static water overlay, got [length(mid_t.overlays)]")

	for(var/turf/neighbor as anything in RANGE_TURFS(1, top_t))
		if(locate(/obj/effect/abstract/z_holder) in neighbor)
			return TEST_FAIL("no z_holder allowed near native see-through top turf")
	for(var/turf/neighbor as anything in RANGE_TURFS(1, mid_t))
		if(locate(/obj/effect/abstract/z_holder) in neighbor)
			return TEST_FAIL("no z_holder allowed near native see-through mid turf")

	// 4. Vertical air (and vertical lighting when native lighting is enabled): open mid links to bottom, window top does not link air.
	var/list/mid_stats = RD_CALL("rd_vertical_stats")(mid_layer.z_value, cx, cy, 1, 1)
	var/list/top_stats = RD_CALL("rd_vertical_stats")(top_layer.z_value, cx, cy, 1, 1)
	if(SSlighting.rd_native)
		if(mid_stats["light_down"] != 1)
			return TEST_FAIL("mid see-through tile must have vertical light link down, got [mid_stats["light_down"]]")
		if(top_stats["light_down"] != 1)
			return TEST_FAIL("top window see-through tile must have vertical light link down, got [top_stats["light_down"]]")
	if(mid_stats["air_down"] != 1)
		return TEST_FAIL("open see-through tile must link vertical air down, got [mid_stats["air_down"]]")
	if(top_stats["air_down"] != 0)
		return TEST_FAIL("window see-through tile must not link vertical air down, got [top_stats["air_down"]]")

	// 5. Lazy openspace spawn drop: a movable created on mid_t must fall to bot_t without per-tile signals.
	var/obj/item/wrench/dropped = new(mid_t)
	spawned += dropped
	if(dropped.loc != bot_t)
		return TEST_FAIL("item spawned on lazy_openspace_init see-through tile must fall to floor below (loc=[dropped.loc])")
	qdel(dropped)

	// 6. Lower-turf replacement & movable movement below must keep vertical links intact.
	bot_t.ChangeTurf(/turf/closed/wall)
	bot_t = locate(cx, cy, bot_layer.z_value)
	var/list/mid_after_wall = RD_CALL("rd_vertical_stats")(mid_layer.z_value, cx, cy, 1, 1)
	if(mid_after_wall["air_down"] != 0)
		return TEST_FAIL("closed wall below must disconnect vertical air, got [mid_after_wall["air_down"]]")
	bot_t.ChangeTurf(/turf/open/misc/asteroid/sand/beach)
	bot_t = locate(cx, cy, bot_layer.z_value)
	var/list/mid_after_open = RD_CALL("rd_vertical_stats")(mid_layer.z_value, cx, cy, 1, 1)
	if(mid_after_open["air_down"] != 1)
		return TEST_FAIL("reopening lower floor must restore vertical air, got [mid_after_open["air_down"]]")

	// 7. Runtime ChangeTurf both ways (see-through -> opaque -> see-through).
	mid_t.ChangeTurf(/turf/open/floor/iron)
	mid_t = locate(cx, cy, mid_layer.z_value)
	if(istransparentturf(mid_t))
		return TEST_FAIL("opaque replacement must clear istransparentturf()")
	var/list/mid_opaque_stats = RD_CALL("rd_vertical_stats")(mid_layer.z_value, cx, cy, 1, 1)
	if(SSlighting.rd_native && mid_opaque_stats["light_down"] != 0)
		return TEST_FAIL("opaque replacement must clear vertical light link, got [mid_opaque_stats["light_down"]]")
	if(mid_opaque_stats["air_down"] != 0)
		return TEST_FAIL("opaque replacement must clear vertical air link, got [mid_opaque_stats["air_down"]]")

	mid_t.ChangeTurf(/turf/open/openspace/rd_see_through_fixture)
	mid_t = locate(cx, cy, mid_layer.z_value)
	if(!istransparentturf(mid_t))
		return TEST_FAIL("reinstalling see-through turf via ChangeTurf must restore istransparentturf()")
	var/list/mid_restored_stats = RD_CALL("rd_vertical_stats")(mid_layer.z_value, cx, cy, 1, 1)
	if(SSlighting.rd_native && mid_restored_stats["light_down"] != 1)
		return TEST_FAIL("reinstalling see-through turf must restore vertical light link, got [mid_restored_stats["light_down"]]")
	if(mid_restored_stats["air_down"] != 1)
		return TEST_FAIL("reinstalling see-through turf must restore vertical air link, got [mid_restored_stats["air_down"]]")

	// 8. Cleanup obligations: certified native see-through tiles must not carry SHAFT/SIGNAL obligations.
	var/list/page
	// The cold cleanup index is built in slices, so wait on game time, not on a slice count. Not on the wall clock
	// either: a garbage collector reference search stops a test world for minutes without a slice running. A cold
	// index takes over a minute, and two to three after such a search. A planet release also allows it eight.
	var/sync_deadline = world.time + 8 MINUTES
	while(!RD_CALL("rd_cleanup_sync")() && world.time < sync_deadline)
		CHECK_TICK
	page = RD_CALL("rd_region_obligations")(top_layer.z_value, cx, cy, 1, 1, 0)
	if(!page?["ready"])
		return TEST_FAIL("cleanup index must become ready for obligation query")
	for(var/list/row as anything in page["rows"])
		var/flags = row[2]
		if(flags & (1<<5))
			return TEST_FAIL("native see-through tile must not carry RD_CLEAN_SHAFT obligation (flags=[flags])")
		if(flags & (1<<3))
			return TEST_FAIL("native see-through tile must not carry RD_CLEAN_SIGNAL obligation (flags=[flags])")

	// 9. Abstract effects (e.g. z_holder) must not register watery_tile signals or trigger immerse,
	// while real movables in water still receive immersion.
	var/turf/water_spot = locate(cx + 2, cy, top_layer.z_value)
	water_spot.ChangeTurf(/turf/open/water/beach)
	var/turf/open/water/beach/water_turf = locate(cx + 2, cy, top_layer.z_value)
	var/obj/effect/abstract/z_holder/holder = new(water_turf)
	spawned += holder
	if(length(holder._listen_lookup))
		return TEST_FAIL("abstract z_holder entering water must not acquire watery_tile signals")
	if(water_turf.immerse_added)
		return TEST_FAIL("abstract z_holder entering water must not trigger immerse element")
	qdel(holder)
	var/obj/item/wrench/real_item = new(water_turf)
	spawned += real_item
	if(!water_turf.immerse_added)
		return TEST_FAIL("real item entering water must still trigger immerse element")
	if(!HAS_TRAIT(real_item, TRAIT_IMMERSED))
		return TEST_FAIL("real item in water must receive TRAIT_IMMERSED")
	qdel(real_item)

	// 10. Opt-in lazy_water_init: passes constructor probe with zero signals/components/traits,
	// preserves ambient/lazy fishing, catch-and-release, message-in-a-bottle, and watery_tile/immerse on real things.
	var/datum/rd_certified_class/water_claim = new(list(/turf/open/water/beach/deep/rd_lazy_water_fixture), null, null, "probe", 0, "window", TRUE)
	var/water_result = water_claim.certify(/turf/open/water/beach/deep/rd_lazy_water_fixture)
	qdel(water_claim)
	if(water_result != TRUE)
		return TEST_FAIL("Expected lazy_water_init sea fixture to pass constructor probe, got: [water_result]")

	var/turf/lazy_spot = locate(cx + 3, cy, top_layer.z_value)
	lazy_spot.ChangeTurf(/turf/open/water/beach/deep/rd_lazy_water_fixture)
	var/turf/open/water/beach/deep/rd_lazy_water_fixture/lazy_water = locate(cx + 3, cy, top_layer.z_value)
	if(length(lazy_water._listen_lookup))
		return TEST_FAIL("lazy_water_init turf must not register signals in Initialize")
	if(length(lazy_water._datum_components))
		return TEST_FAIL("lazy_water_init turf must not attach components/elements in Initialize")
	if(length(lazy_water._status_traits))
		return TEST_FAIL("lazy_water_init turf must not add status traits in Initialize")
	if(lazy_water.fish_source != /datum/fish_source/ocean)
		return TEST_FAIL("lazy_water_init turf must carry its compile-time fish_source, got [lazy_water.fish_source]")
	if(!istype(ambient_fish_source(lazy_water), /datum/fish_source/ocean))
		return TEST_FAIL("ambient_fish_source must resolve ocean table on lazy_water_init turf without signals")
	if(length(lazy_water._listen_lookup))
		return TEST_FAIL("read-only fishing queries must not materialize signals on lazy_water_init turf")

	var/obj/effect/abstract/z_holder/lazy_holder = new(lazy_water)
	spawned += lazy_holder
	if(lazy_water.immerse_added || length(lazy_holder._listen_lookup))
		return TEST_FAIL("abstract z_holder must not activate watery_tile or immerse on lazy_water_init turf")
	qdel(lazy_holder)

	var/mob/living/carbon/human/swimmer = allocate(/mob/living/carbon/human, locate(cx + 4, cy, top_layer.z_value))
	swimmer.set_fire_stacks(5)
	swimmer.ignite_mob()
	swimmer.forceMove(lazy_water)
	if(!lazy_water.immerse_added)
		return TEST_FAIL("real mob entering lazy_water_init turf must attach watery_tile and immerse")
	if(!HAS_TRAIT(swimmer, TRAIT_IMMERSED))
		return TEST_FAIL("mob entering lazy_water_init turf must gain TRAIT_IMMERSED")
	if(swimmer.on_fire || swimmer.fire_stacks >= 5)
		return TEST_FAIL("lazy_water_init turf must extinguish burning mob and reduce fire_stacks on entry (on_fire=[swimmer.on_fire] stacks=[swimmer.fire_stacks])")
	if(!swimmer.has_status_effect(/datum/status_effect/watery_tile_wetness))
		return TEST_FAIL("lazy_water_init turf must apply watery_tile_wetness on entry")

	var/obj/item/fishing_rod/rod = new(locate(cx + 4, cy, top_layer.z_value))
	spawned += rod
	rod.hook_hit(lazy_water, swimmer)
	if(!lazy_water.GetComponent(/datum/component/fishing_spot) || !HAS_TRAIT(lazy_water, TRAIT_FISHING_SPOT))
		return TEST_FAIL("casting rod into lazy_water_init turf must promote it to a fishing_spot component")
	if(GLOB.fishing_challenges_by_user[swimmer])
		qdel(GLOB.fishing_challenges_by_user[swimmer])

	for(var/turf/open/water/water_path as anything in typesof(/turf/open/water))
		if(initial(water_path.lazy_water_init) && !isnull(initial(water_path.fishing_datum)) && initial(water_path.fish_source) != initial(water_path.fishing_datum))
			return TEST_FAIL("[water_path] sets lazy_water_init = TRUE without matching compile-time fish_source ([initial(water_path.fish_source)] != [initial(water_path.fishing_datum)])")
