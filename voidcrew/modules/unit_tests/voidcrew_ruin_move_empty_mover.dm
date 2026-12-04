/// rd_ruin_blocks_move skips the containment walk for a mover that holds nothing. Whether a mover carries a body
/// or an eye must come out the same with and without that shortcut, for empty and loaded movers alike.
/datum/unit_test/voidcrew_ruin_move_empty_mover/Run()
	var/mob/living/carbon/human/body = allocate(/mob/living/carbon/human/consistent)
	var/obj/structure/closet/inner = allocate(/obj/structure/closet)
	var/obj/structure/closet/outer = allocate(/obj/structure/closet)
	var/obj/structure/closet/empty = allocate(/obj/structure/closet)
	var/obj/item/stack/sheet/iron/held = allocate(/obj/item/stack/sheet/iron)
	var/obj/item/storage/box/box = allocate(/obj/item/storage/box)
	inner.forceMove(outer)
	body.forceMove(inner)
	held.forceMove(box)
	var/list/movers = list(body, inner, outer, empty, held, box)
	var/list/targets = list(body, inner, outer, empty, held, box, run_loc_floor_bottom_left)
	var/carried = 0
	for(var/atom/movable/mover as anything in movers)
		var/carries = length(mover.contents)
		for(var/atom/target as anything in targets)
			var/old_answer = mover == target || mover.contains(target)
			var/new_answer = mover == target || (carries && mover.contains(target))
			TEST_ASSERT_EQUAL(!!new_answer, !!old_answer, "[mover] carrying [target] differs with the empty-mover shortcut")
			carried += !!old_answer
	TEST_ASSERT(carried > length(movers), "The test never had a mover carrying something else")
