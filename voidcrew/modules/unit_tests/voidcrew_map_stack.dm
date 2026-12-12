/**
 * # Voidcrew three-level planet stack slot tests (WP-45)
 *
 * Covers the stack slot register, vertical linkage invariants, multi-slot packing,
 * partial and final release, and z-level ceiling enforcement for 3-level planet stacks:
 *
 *  1. Claiming a stack slot deals one footprint rectangle across three consecutive
 *     z-levels (surface top -> middle caves -> deep caves), with top above-closed,
 *     bottom below-closed, and middle linked both ways.
 *  2. Multiple stacks pack onto the same 3-level stack zone (up to 4) without overlap
 *     and stay isolated from single-level find_free_slot()/claim_slot().
 *  3. Releasing one stack leaves a co-tenant stack untouched across all three layers;
 *     releasing the last stack returns all three layers together and preserves the
 *     zone's permanent stack_depth and vertical links for recycling.
 *  4. Stack claims and stack z-level mints obey SSmapping.z_headroom(3): refused when
 *     fewer than 3 levels remain (without growing world.maxz), allowed to pack and
 *     recycle already-minted stack zones at exact ceiling, and unblocked again once
 *     the ceiling is raised.
 *
 * Literals rather than MAP_SLOT_* / MAP_TENANT_CLASS_* / PLANET_STACK_* defines: unit
 * tests compile before voidcrew/_DEFINES in tgstation.dme (same convention as
 * voidcrew_map_packing.dm).
 */
/datum/unit_test/voidcrew_whole_planet_claim/Run()
	var/datum/map_zone/zone = allocate(/datum/map_zone)
	zone.stack_depth = 3
	var/datum/map_footprint/full = zone.claim_stack_slot("whole_planet")
	TEST_ASSERT_NOTNULL(full, "An empty stack must accept a whole planet")
	TEST_ASSERT_EQUAL(zone.slot_capacity, 1, "Another tenant could be dealt the same levels")
	TEST_ASSERT_NULL(zone.claim_stack_slot("planet_stack"), "A packed planet claimed an occupied whole level")
	TEST_ASSERT_NULL(zone.claim_stack_slot("whole_planet"), "Two whole planets claimed the same levels")
	var/list/rect = map_slot_rect(full.tenant_class, full.slot_index)
	TEST_ASSERT_EQUAL(jointext(rect, ","), "1,1,[SSmapping.rd_original_maxx || world.maxx],[SSmapping.rd_original_maxy || world.maxy]", "Classic whole planet geometry changed")
	TEST_ASSERT(zone.release_slot(full), "Exclusive stack could not be recycled")
	var/datum/map_footprint/packed = zone.claim_stack_slot("planet_stack")
	TEST_ASSERT_NOTNULL(packed, "Released whole levels did not return to the stack pool")
	TEST_ASSERT_EQUAL(zone.slot_capacity, 4, "Recycled stack lost its shared lattice")
	TEST_ASSERT_NULL(zone.claim_stack_slot("whole_planet"), "A whole planet displaced a packed tenant")
	zone.release_slot(packed)

/datum/unit_test/voidcrew_large_planet_claim/Run()
	var/original_z_ceiling = CONFIG_GET(number/max_z_levels)
	var/original_pop_start = CONFIG_GET(number/max_z_levels_pop_scale_start)
	var/original_lease_cap = CONFIG_GET(number/max_large_planet_leases)
	var/original_mem_mib = CONFIG_GET(number/max_large_planet_memory_mib)
	CONFIG_SET(number/max_z_levels_pop_scale_start, 0)
	if(original_z_ceiling > 0 && original_z_ceiling < world.maxz + 9)
		CONFIG_SET(number/max_z_levels, world.maxz + 9)

	var/previously_held = SSovermap.large_planet_leases()
	// Default capacity allows at least three concurrent 3-level large planets.
	TEST_ASSERT(SSovermap.large_planet_lease_limit(3) >= previously_held + 3, "Default capacity limit must allow at least three stacked large planets")
	var/datum/map_zone/zone = allocate(/datum/map_zone)
	var/datum/map_footprint/large = zone.claim_slot("large_planet")
	TEST_ASSERT_NOTNULL(large, "Large planet could not claim an empty zone")
	TEST_ASSERT_EQUAL(jointext(map_slot_rect("large_planet"), ","), "1,1,[world.maxx],[world.maxy]", "Large site must reach the physical world corner")
	TEST_ASSERT_EQUAL(zone.slot_capacity, 1, "Large planet offered another berth-sized tenant slot")
	var/datum/map_zone/other_zone = allocate(/datum/map_zone)
	var/datum/map_footprint/second = other_zone.claim_slot("large_planet")
	TEST_ASSERT_NOTNULL(second, "Another wide site could not use a separate zone")

	var/datum/map_footprint/third = SSovermap.claim_free_slot("large_planet", null)
	TEST_ASSERT_NOTNULL(third, "A third wide lease was refused despite default capacity headroom")
	if(third)
		var/datum/map_zone/third_zone = third.zone
		TEST_ASSERT(third_zone.release_slot(third), "Clearing the third wide lease failed")
		qdel(third_zone)

	// Explicit lease config cap refuses a third concurrent wide lease.
	CONFIG_SET(number/max_large_planet_leases, previously_held + 2)
	TEST_ASSERT_NULL(SSovermap.claim_free_slot("large_planet", null), "A third wide lease bypassed max_large_planet_leases")
	CONFIG_SET(number/max_large_planet_leases, 0)

	// Memory budget refuses another wide lease when exhausted.
	var/per_level_mib = max(1, CONFIG_GET(number/large_planet_level_mib))
	CONFIG_SET(number/max_large_planet_memory_mib, SSovermap.large_planet_leased_levels() * per_level_mib)
	TEST_ASSERT_NULL(SSovermap.claim_free_slot("large_planet", null), "A wide lease bypassed max_large_planet_memory_mib")
	CONFIG_SET(number/max_large_planet_memory_mib, original_mem_mib)

	// When rustdream_ruin_builder is on (under native lighting + handover v4), its memory reserve
	// reduces the derived large-planet lease limit while still fitting 3 stacked large planets at default 6144 MiB.
	if(rd_has("handover", 4) && (!SSlighting?.rd_configured || SSlighting.rd_native))
		var/original_builder = CONFIG_GET(flag/rustdream_ruin_builder)
		CONFIG_SET(flag/rustdream_ruin_builder, FALSE)
		var/limit_off = SSovermap.large_planet_lease_limit(3)
		CONFIG_SET(flag/rustdream_ruin_builder, TRUE)
		var/limit_on = SSovermap.large_planet_lease_limit(3)
		CONFIG_SET(flag/rustdream_ruin_builder, original_builder)
		if(!SSrd_ruin_builder?.builder_started && CONFIG_GET(number/ruin_builder_memory_mib) >= per_level_mib * 3)
			TEST_ASSERT(limit_on < limit_off, "Enabling rustdream_ruin_builder did not subtract builder memory from large_planet_lease_limit(3) ([limit_on] vs [limit_off])")
		TEST_ASSERT(limit_on >= previously_held + 3, "Builder-adjusted limit must still allow three stacked large planets at default memory budget (got [limit_on])")

	TEST_ASSERT_NULL(zone.claim_slot("planet"), "An ordinary planet shared the large planet's lease")
	large.rd_cleanup_pending = TRUE
	TEST_ASSERT_EQUAL(SSovermap.large_planet_leases(), previously_held + 2, "An uncertified plane disappeared from admission")
	TEST_ASSERT(other_zone.release_slot(second), "Clearing the second lease failed")
	large.rd_cleanup_pending = FALSE
	TEST_ASSERT(zone.release_slot(large), "Could not release a cleared large planet lease")
	TEST_ASSERT_EQUAL(SSovermap.large_planet_leases(), previously_held, "Large planet admission did not recover after release")
	var/datum/map_footprint/ordinary = zone.claim_slot("planet")
	TEST_ASSERT_NOTNULL(ordinary, "A released large level could not be reused by a packed planet")
	TEST_ASSERT_EQUAL(zone.slot_capacity, 4, "Recycled zone lost its four original slots")
	zone.release_slot(ordinary)

	CONFIG_SET(number/max_z_levels, original_z_ceiling)
	CONFIG_SET(number/max_z_levels_pop_scale_start, original_pop_start)
	CONFIG_SET(number/max_large_planet_leases, original_lease_cap)
	CONFIG_SET(number/max_large_planet_memory_mib, original_mem_mib)

/datum/unit_test/voidcrew_map_stack_slots

/datum/unit_test/voidcrew_map_stack_slots/Run()
	var/stack_depth = 3 // PLANET_STACK_DEPTH
	var/slot_side = 123 // MAP_SLOT_SIDE
	var/stack_class = "planet_stack" // MAP_TENANT_CLASS_PLANET_STACK
	var/flat_class = "flat" // MAP_TENANT_CLASS_FLAT

	var/original_ceiling = CONFIG_GET(number/max_z_levels)
	var/original_start = CONFIG_GET(number/max_z_levels_pop_scale_start)
	CONFIG_SET(number/max_z_levels_pop_scale_start, 0)
	if(original_ceiling > 0 && original_ceiling < world.maxz + stack_depth)
		CONFIG_SET(number/max_z_levels, world.maxz + stack_depth)

	var/datum/map_footprint/first = SSovermap.claim_free_stack(stack_depth, stack_class, zone_name = "Test Planet Stack")
	if(!first)
		TEST_FAIL("claim_free_stack([stack_depth]) returned null with headroom available")
		CONFIG_SET(number/max_z_levels, original_ceiling)
		CONFIG_SET(number/max_z_levels_pop_scale_start, original_start)
		return

	var/datum/map_zone/zone = first.zone
	if(!zone || zone.stack_depth != stack_depth)
		TEST_FAIL("Stacked slot zone has stack_depth=[zone?.stack_depth], expected [stack_depth]")
	if(first.stack_depth != stack_depth || first.stack_index != 1 || length(first.get_stack_footprints()) != stack_depth)
		TEST_FAIL("Root stack footprint metadata wrong: depth=[first.stack_depth], index=[first.stack_index], layers=[length(first.get_stack_footprints())]")
	if(zone.tenant_class != stack_class || zone.used_slot_count() != 1)
		TEST_FAIL("Stack zone after 1st claim has class='[zone.tenant_class]', used=[zone.used_slot_count()]")

	if(length(zone.z_levels) < stack_depth)
		var/list/datum/space_level/minted = SSmapping.add_new_zlevel_stack(
			list("Stack test top", "Stack test mid", "Stack test deep"),
			list(),
			depth = stack_depth,
			mint_reason = "unit test voidcrew_map_stack_slots",
		)
		if(length(minted) != stack_depth)
			TEST_FAIL("add_new_zlevel_stack([stack_depth]) returned [length(minted)] levels")
			zone.release_slot(first)
			CONFIG_SET(number/max_z_levels, original_ceiling)
			CONFIG_SET(number/max_z_levels_pop_scale_start, original_start)
			return
		zone.add_space_level_stack(minted)

	if(!first.attach_stack_levels(zone.z_levels))
		TEST_FAIL("attach_stack_levels() failed for first stack footprint")
		zone.release_slot(first)
		CONFIG_SET(number/max_z_levels, original_ceiling)
		CONFIG_SET(number/max_z_levels_pop_scale_start, original_start)
		return

	// ---- 1. Consecutive surface-downward z-levels and identical rect across layers ----

	var/list/datum/map_footprint/first_layers = first.get_stack_footprints()
	var/datum/map_footprint/top_layer = first_layers[1]
	var/datum/map_footprint/mid_layer = first_layers[2]
	var/datum/map_footprint/deep_layer = first_layers[3]
	var/z_top = top_layer.z_value
	var/z_mid = mid_layer.z_value
	var/z_deep = deep_layer.z_value

	if(z_mid != z_top - 1 || z_deep != z_top - 2)
		TEST_FAIL("Stack z-levels are not consecutive downward: top=z[z_top], mid=z[z_mid], deep=z[z_deep]")

	for(var/k in 1 to stack_depth)
		var/datum/map_footprint/layer = first_layers[k]
		if(layer.low_x != first.low_x || layer.low_y != first.low_y || layer.high_x != first.high_x || layer.high_y != first.high_y)
			TEST_FAIL("Layer [k] rect ([layer.low_x],[layer.low_y])..([layer.high_x],[layer.high_y]) differs from surface rect ([first.low_x],[first.low_y])..([first.high_x],[first.high_y])")
		if(layer.get_width() != slot_side || layer.get_height() != slot_side)
			TEST_FAIL("Layer [k] size is [layer.get_width()]x[layer.get_height()], expected [slot_side]x[slot_side]")

	// ---- 2. Vertical linkage boundaries and plane offsets -----------------------------

	var/cx = round((first.low_x + first.high_x) / 2)
	var/cy = round((first.low_y + first.high_y) / 2)
	var/turf/top_turf = locate(cx, cy, z_top)
	var/turf/mid_turf = locate(cx, cy, z_mid)
	var/turf/deep_turf = locate(cx, cy, z_deep)

	if(SSmapping.level_trait(z_top, ZTRAIT_UP) || !SSmapping.level_trait(z_top, ZTRAIT_DOWN))
		TEST_FAIL("Top stack level z[z_top] has wrong vertical traits (UP=[SSmapping.level_trait(z_top, ZTRAIT_UP)], DOWN=[SSmapping.level_trait(z_top, ZTRAIT_DOWN)])")
	if(!SSmapping.level_trait(z_mid, ZTRAIT_UP) || !SSmapping.level_trait(z_mid, ZTRAIT_DOWN))
		TEST_FAIL("Middle stack level z[z_mid] has wrong vertical traits (UP=[SSmapping.level_trait(z_mid, ZTRAIT_UP)], DOWN=[SSmapping.level_trait(z_mid, ZTRAIT_DOWN)])")
	if(!SSmapping.level_trait(z_deep, ZTRAIT_UP) || SSmapping.level_trait(z_deep, ZTRAIT_DOWN))
		TEST_FAIL("Bottom stack level z[z_deep] has wrong vertical traits (UP=[SSmapping.level_trait(z_deep, ZTRAIT_UP)], DOWN=[SSmapping.level_trait(z_deep, ZTRAIT_DOWN)])")

	if(GET_TURF_ABOVE(top_turf) != null || GET_TURF_BELOW(top_turf) != mid_turf)
		TEST_FAIL("Top stack turf vertical links broken: above=[GET_TURF_ABOVE(top_turf)], below=[GET_TURF_BELOW(top_turf)]")
	if(GET_TURF_ABOVE(mid_turf) != top_turf || GET_TURF_BELOW(mid_turf) != deep_turf)
		TEST_FAIL("Middle stack turf vertical links broken: above=[GET_TURF_ABOVE(mid_turf)], below=[GET_TURF_BELOW(mid_turf)]")
	if(GET_TURF_ABOVE(deep_turf) != mid_turf || GET_TURF_BELOW(deep_turf) != null)
		TEST_FAIL("Bottom stack turf vertical links broken: above=[GET_TURF_ABOVE(deep_turf)], below=[GET_TURF_BELOW(deep_turf)]")

	if(SSmapping.z_level_to_plane_offset[z_top] != 0 || SSmapping.z_level_to_plane_offset[z_mid] != 1 || SSmapping.z_level_to_plane_offset[z_deep] != 2)
		TEST_FAIL("Stack plane offsets wrong: top=[SSmapping.z_level_to_plane_offset[z_top]], mid=[SSmapping.z_level_to_plane_offset[z_mid]], deep=[SSmapping.z_level_to_plane_offset[z_deep]]")

	// ---- 3. Multi-layer containment and baseturf lookup -------------------------------

	if(!first.contains_turf(top_turf) || !first.contains_turf(mid_turf) || !first.contains_turf(deep_turf))
		TEST_FAIL("Root stack footprint must match turfs on all three layers")
	if(mid_layer.contains_turf(top_turf) || !mid_layer.contains_turf(mid_turf) || mid_layer.contains_turf(deep_turf))
		TEST_FAIL("Child layer footprint must match only its own z-level")
	if(length(first.get_stack_z_values()) != stack_depth)
		TEST_FAIL("get_stack_z_values() returned [length(first.get_stack_z_values())] z-levels, expected [stack_depth]")

	first.set_stack_baseturf(/turf/open/misc/asteroid/snow/breathable)
	for(var/turf/layer_turf as anything in list(top_turf, mid_turf, deep_turf))
		if(footprint_baseturf_for_turf(layer_turf) != /turf/open/misc/asteroid/snow/breathable)
			TEST_FAIL("footprint_baseturf_for_turf() missed stack baseturf on z[layer_turf.z]")

	// ---- 4. Packing a co-tenant stack and isolation from single-level slots -----------

	var/datum/map_footprint/second = SSovermap.claim_free_stack(stack_depth, stack_class, zone_name = "Test Planet Stack")
	if(!second)
		TEST_FAIL("Second stack claim failed when zone still had free slots")
	else
		if(second.zone != zone)
			TEST_FAIL("Second stack claim did not pack into the partially filled stack zone")
		if(second.slot_index == first.slot_index)
			TEST_FAIL("Second stack claim received duplicate slot_index [second.slot_index]")
		if(second.z_value != z_top || second.footprint_for_depth(2)?.z_value != z_mid || second.footprint_for_depth(3)?.z_value != z_deep)
			TEST_FAIL("Second stack claim did not auto-attach to the zone's existing three z-levels")
		var/turf/second_mid_turf = locate(round((second.low_x + second.high_x) / 2), round((second.low_y + second.high_y) / 2), z_mid)
		if(first.contains_turf(second_mid_turf) || !second.contains_turf(second_mid_turf))
			TEST_FAIL("Co-tenant stack containment overlapped or missed on middle layer")

	if(zone.has_free_slot(flat_class, 1) || !isnull(zone.claim_slot(flat_class)))
		TEST_FAIL("Single-level claim_slot() was allowed onto a 3-level stack zone")
	var/list/flat_lookup = SSovermap.find_free_slot(flat_class)
	if(length(flat_lookup) && flat_lookup[1] == zone)
		TEST_FAIL("Single-level find_free_slot() returned a 3-level stack zone")

	// ---- 5. Partial release keeps co-tenant intact; final release returns all 3 -------

	if(second)
		if(zone.is_last_occupant(first))
			TEST_FAIL("is_last_occupant() returned TRUE while a co-tenant stack was still held")
		zone.clear_to_uninitialized_space(first)
		if(!zone.release_slot(first))
			TEST_FAIL("release_slot(first) returned FALSE")
		first = null

		if(zone.used_slot_count() != 1 || !zone.taken || zone.tenant_class != stack_class)
			TEST_FAIL("Zone state wrong after releasing first of two stacks: used=[zone.used_slot_count()], taken=[zone.taken], class='[zone.tenant_class]'")
		for(var/k in 1 to stack_depth)
			var/datum/space_level/layer_lvl = zone.z_levels[k]
			var/datum/map_footprint/co_layer = second.footprint_for_depth(k)
			if(length(layer_lvl.footprints) != 1 || co_layer?.level != layer_lvl)
				TEST_FAIL("Co-tenant stack layer [k] was disturbed by releasing sibling slot")

		if(!zone.is_last_occupant(second))
			TEST_FAIL("is_last_occupant() returned FALSE for the sole remaining stack")
		zone.clear_to_uninitialized_space(second)
		if(!zone.release_slot(second))
			TEST_FAIL("release_slot(second) returned FALSE")
		second = null
	else
		zone.clear_to_uninitialized_space(first)
		zone.release_slot(first)
		first = null

	if(zone.used_slot_count() != 0 || zone.taken || !isnull(zone.tenant_class))
		TEST_FAIL("Empty stack zone did not reset occupancy: used=[zone.used_slot_count()], taken=[zone.taken], class='[zone.tenant_class]'")
	if(zone.stack_depth != stack_depth || length(zone.z_levels) != stack_depth)
		TEST_FAIL("Empty stack zone lost its permanent stack_depth or z_levels: depth=[zone.stack_depth], z_levels=[length(zone.z_levels)]")
	for(var/k in 1 to stack_depth)
		if(length(zone.z_levels[k].footprints) != 0)
			TEST_FAIL("Layer [k] still retains [length(zone.z_levels[k].footprints)] footprint(s) after final stack release")
	if(SSmapping.level_trait(z_top, ZTRAIT_UP) || !SSmapping.level_trait(z_top, ZTRAIT_DOWN) || !SSmapping.level_trait(z_deep, ZTRAIT_UP) || SSmapping.level_trait(z_deep, ZTRAIT_DOWN))
		TEST_FAIL("Vertical traits were not preserved across full stack release")

	// Recycling the emptied stack zone must not mint fresh z-levels.
	var/maxz_before_recycle = world.maxz
	var/datum/map_footprint/recycled = SSovermap.claim_free_stack(stack_depth, stack_class, zone_name = "Test Planet Stack")
	if(!recycled || recycled.zone != zone || world.maxz != maxz_before_recycle)
		TEST_FAIL("Recycling emptied stack zone failed or grew world.maxz ([maxz_before_recycle] -> [world.maxz])")
	if(recycled)
		recycled.zone.release_slot(recycled)

	CONFIG_SET(number/max_z_levels, original_ceiling)
	CONFIG_SET(number/max_z_levels_pop_scale_start, original_start)

/datum/unit_test/voidcrew_map_stack_ceiling

/datum/unit_test/voidcrew_map_stack_ceiling/Run()
	var/stack_depth = 3 // PLANET_STACK_DEPTH
	var/stack_class = "planet_stack" // MAP_TENANT_CLASS_PLANET_STACK

	var/original_ceiling = CONFIG_GET(number/max_z_levels)
	var/original_start = CONFIG_GET(number/max_z_levels_pop_scale_start)
	var/original_per = CONFIG_GET(number/max_z_levels_pop_scale_per)
	var/original_floor = CONFIG_GET(number/max_z_levels_pop_floor)
	CONFIG_SET(number/max_z_levels_pop_scale_start, 0)

	// Temporarily occupy any pre-existing free 3-level stack slots (e.g. left empty by an
	// earlier unit test) so ceiling checks deterministically hit the fresh-mint gate.
	var/list/datum/map_footprint/pinned = list()
	while(TRUE)
		var/datum/map_footprint/existing = SSovermap.claim_free_stack(stack_depth, stack_class, create_zone = FALSE)
		if(!existing)
			break
		pinned += existing

	var/base_maxz = world.maxz

	// ---- 1. Headroom < 3: single/pair fits, but a 3-level stack must be refused -------

	CONFIG_SET(number/max_z_levels, base_maxz + 2)
	if(!SSmapping.z_headroom(1) || !SSmapping.z_headroom(2) || SSmapping.z_headroom(stack_depth))
		TEST_FAIL("z_headroom() mismatch with 2 levels free: (1)=[SSmapping.z_headroom(1)], (2)=[SSmapping.z_headroom(2)], (3)=[SSmapping.z_headroom(stack_depth)]")

	var/datum/map_footprint/refused_claim = SSovermap.claim_free_stack(stack_depth, stack_class, zone_name = "Ceiling Refused Stack")
	if(!isnull(refused_claim))
		TEST_FAIL("claim_free_stack(3) succeeded with only 2 z-levels of headroom")
		refused_claim.zone.release_slot(refused_claim)
	if(world.maxz != base_maxz)
		TEST_FAIL("Refused claim_free_stack(3) moved world.maxz from [base_maxz] to [world.maxz]")

	var/list/refused_mint = SSmapping.add_new_zlevel_stack("Ceiling refused", list(), depth = stack_depth, mint_reason = "unit test voidcrew_map_stack_ceiling refused")
	if(!isnull(refused_mint))
		TEST_FAIL("add_new_zlevel_stack(3) minted despite only 2 z-levels of headroom")
	if(world.maxz != base_maxz)
		TEST_FAIL("Refused add_new_zlevel_stack(3) moved world.maxz from [base_maxz] to [world.maxz]")

	// ---- 2. Exact headroom == 3: one stack mints and reaches the exact ceiling --------

	CONFIG_SET(number/max_z_levels, base_maxz + stack_depth)
	if(!SSmapping.z_headroom(stack_depth))
		TEST_FAIL("z_headroom(3) refused with exactly 3 z-levels of headroom")

	var/datum/map_footprint/slot_one = SSovermap.claim_free_stack(stack_depth, stack_class, zone_name = "Ceiling Exact Stack")
	if(!slot_one)
		TEST_FAIL("claim_free_stack(3) refused with exactly 3 z-levels of headroom")
	else
		var/datum/map_zone/zone = slot_one.zone
		var/list/datum/space_level/minted = SSmapping.add_new_zlevel_stack(
			list("Ceiling top", "Ceiling mid", "Ceiling deep"),
			list(),
			depth = stack_depth,
			mint_reason = "unit test voidcrew_map_stack_ceiling exact",
		)
		if(length(minted) != stack_depth)
			TEST_FAIL("add_new_zlevel_stack(3) failed at exact 3-level headroom (got [length(minted)])")
			zone.release_slot(slot_one)
		else
			zone.add_space_level_stack(minted)
			slot_one.attach_stack_levels(zone.z_levels)
			var/ceiling_maxz = world.maxz
			if(ceiling_maxz != base_maxz + stack_depth)
				TEST_FAIL("Minting a 3-level stack moved world.maxz from [base_maxz] to [ceiling_maxz], expected [base_maxz + stack_depth]")

			// ---- 3. Packing and recycling at exact ceiling without moving world.maxz --

			var/list/datum/map_footprint/held = list(slot_one)
			for(var/i in 2 to 4)
				var/datum/map_footprint/packed = SSovermap.claim_free_stack(stack_depth, stack_class, zone_name = "Ceiling Exact Stack")
				if(!packed || packed.zone != zone)
					TEST_FAIL("Packing stack slot [i]/4 at exact ceiling failed")
				else
					held += packed
			if(world.maxz != ceiling_maxz)
				TEST_FAIL("Packing into existing stack zone at ceiling grew world.maxz ([ceiling_maxz] -> [world.maxz])")

			var/datum/map_footprint/overflow = SSovermap.claim_free_stack(stack_depth, stack_class, zone_name = "Ceiling Overflow Stack")
			if(!isnull(overflow))
				TEST_FAIL("5th stack claim succeeded past the z-ceiling")
				overflow.zone.release_slot(overflow)
			if(world.maxz != ceiling_maxz)
				TEST_FAIL("Refused overflow stack claim grew world.maxz ([ceiling_maxz] -> [world.maxz])")

			for(var/datum/map_footprint/fp as anything in held)
				zone.release_slot(fp)
			held.Cut()

			var/datum/map_footprint/reused = SSovermap.claim_free_stack(stack_depth, stack_class, zone_name = "Ceiling Reused Stack")
			if(!reused || reused.zone != zone || world.maxz != ceiling_maxz)
				TEST_FAIL("Recycling an already-minted empty stack zone at exact ceiling failed or grew world.maxz")
			if(reused)
				zone.release_slot(reused)

			// ---- 4. Raising the ceiling restores headroom (not sticky) ----------------

			CONFIG_SET(number/max_z_levels, ceiling_maxz + stack_depth)
			if(!SSmapping.z_headroom(stack_depth))
				TEST_FAIL("z_headroom(3) remained FALSE after raising max_z_levels above world.maxz + 3")

	for(var/datum/map_footprint/pin as anything in pinned)
		pin.zone?.release_slot(pin)

	CONFIG_SET(number/max_z_levels, original_ceiling)
	CONFIG_SET(number/max_z_levels_pop_scale_start, original_start)
	CONFIG_SET(number/max_z_levels_pop_scale_per, original_per)
	CONFIG_SET(number/max_z_levels_pop_floor, original_floor)
