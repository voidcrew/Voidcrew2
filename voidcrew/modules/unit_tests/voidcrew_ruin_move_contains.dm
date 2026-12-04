/**
 * # The reserved-yard move check skips contains() only where it is always FALSE
 *
 * rd_ruin_blocks_move() skips mover.contains(x) when the mover is a movable and x stands on a turf.
 * contains() walks x's loc chain upward, which from a turf meets only that turf and its area.
 * This checks that claim, and that a body carried inside the mover is still found.
 */
/datum/unit_test/voidcrew_ruin_move_contains

/datum/unit_test/voidcrew_ruin_move_contains/Run()
	var/obj/structure/closet/carrier = allocate(/obj/structure/closet, run_loc_floor_bottom_left)
	var/mob/living/carbon/human/walker = allocate(/mob/living/carbon/human/consistent, run_loc_floor_bottom_left)
	var/mob/living/carbon/human/rider = allocate(/mob/living/carbon/human/consistent, run_loc_floor_bottom_left)
	rider.forceMove(carrier)
	var/obj/item/held = allocate(/obj/item/pen, run_loc_floor_bottom_left)
	held.forceMove(rider)
	for(var/atom/movable/mover as anything in list(carrier, walker, rider, held))
		for(var/atom/candidate as anything in list(carrier, walker, rider, held, run_loc_floor_bottom_left))
			var/skipped = isturf(candidate.loc)
			if(skipped)
				TEST_ASSERT(!mover.contains(candidate), "[mover] contains [candidate], which stands on a turf")
	TEST_ASSERT(carrier.contains(rider), "the carrier lost its rider")
	TEST_ASSERT(carrier.contains(held), "the carrier lost the rider's pen")
	TEST_ASSERT(!walker.contains(rider), "the walker contains another body")
