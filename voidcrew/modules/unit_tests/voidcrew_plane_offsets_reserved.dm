/**
 * # Plane offsets for the deepest planet stack exist from round start
 *
 * SSmapping grows max_plane_offset to PLANET_STACK_DEPTH - 1 during init, so minting a stack later never
 * makes every connected HUD rebuild its plane masters in one tick. A group built at once (a client joining
 * now) must hold exactly the plane masters a group grown one offset at a time (the mid-round signal path)
 * ends with: same planes, types, offsets and render targets.
 */
/datum/unit_test/voidcrew_plane_offsets_reserved

/datum/unit_test/voidcrew_plane_offsets_reserved/Run()
	var/deepest = 3 - 1 // PLANET_STACK_DEPTH - 1 (the define is not visible to unit tests)
	TEST_ASSERT(SSmapping.max_plane_offset >= deepest, "max_plane_offset is [SSmapping.max_plane_offset] after init, below the deepest planet stack offset [deepest]")

	var/datum/plane_master_group/hudless/whole = allocate(/datum/plane_master_group/hudless)
	var/datum/plane_master_group/hudless/grown = allocate(/datum/plane_master_group/hudless)
	QDEL_LIST_ASSOC_VAL(grown.plane_masters)
	grown.plane_masters = list()
	for(var/offset in 0 to SSmapping.max_plane_offset)
		grown.build_plane_masters(offset, offset)

	TEST_ASSERT_EQUAL(length(grown.plane_masters), length(whole.plane_masters), "a group grown offset by offset has a different number of plane masters")
	for(var/plane_key in whole.plane_masters)
		var/atom/movable/screen/plane_master/expected = whole.plane_masters[plane_key]
		var/atom/movable/screen/plane_master/actual = grown.plane_masters[plane_key]
		TEST_ASSERT_NOTNULL(actual, "a group grown offset by offset lacks plane [plane_key] ([expected.type])")
		TEST_ASSERT_EQUAL(actual.type, expected.type, "plane [plane_key] has a different type")
		TEST_ASSERT_EQUAL(actual.offset, expected.offset, "plane [plane_key] has a different offset")
		TEST_ASSERT_EQUAL(actual.render_target, expected.render_target, "plane [plane_key] has a different render target")

	// Every plane a level of the deepest stack draws to has its master.
	for(var/atom/movable/screen/plane_master/master_type as anything in whole.get_plane_types())
		if(initial(master_type.offsetting_flags) & BLOCKS_PLANE_OFFSETTING)
			continue
		for(var/offset in 0 to deepest)
			var/plane_key = "[GET_NEW_PLANE(initial(master_type.plane), offset)]"
			TEST_ASSERT_NOTNULL(whole.plane_masters[plane_key], "no [master_type] master for offset [offset]")
