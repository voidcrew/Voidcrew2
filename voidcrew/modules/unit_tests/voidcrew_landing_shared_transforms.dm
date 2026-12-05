/// A part's transforms worked out once per handout and shared between viewers must equal the ones worked out
/// for each viewer on their own: every part, every frame, every viewer.
/datum/unit_test/voidcrew_landing_shared_transforms/Run()
	var/datum/landing_view/view = allocate(/datum/landing_view)
	var/datum/landing_view_piece/piece = allocate(/datum/landing_view_piece)
	piece.turn = 37
	piece.scale.mark(world.time, 0.4)
	piece.scale.mark(world.time + 3 SECONDS, 1.2)
	piece.slide_x.mark(world.time, 2)
	piece.slide_x.mark(world.time + 2 SECONDS, -1.5)
	piece.slide_y.mark(world.time + 1 SECONDS, 0)
	piece.slide_y.mark(world.time + 2.6 SECONDS, 3.25)
	piece.alpha.mark(world.time, 0)
	piece.alpha.mark(world.time + 1 SECONDS, 255)
	var/list/parts = list(list(null, 0, 0, 1), list(null, 48, -16, 0.5), list(null, -100.5, 33.25, 1))
	var/list/frames = list()
	for(var/viewer in 1 to 3)
		for(var/part_index in 1 to length(parts))
			var/list/part = parts[part_index]
			var/image/shared = image(loc = run_loc_floor_bottom_left)
			view.play_part(piece, shared, part, frames)
			var/list/matrices = piece.matrix_cache[part]
			TEST_ASSERT_EQUAL(length(matrices), length(frames), "Part [part_index] has a transform count unlike its frames")
			for(var/i in 1 to length(frames))
				assert_same_matrix(matrices[i], piece.matrix_of(frames[i][3], part[2], part[3]), "viewer [viewer] part [part_index] frame [i]")
			var/image/own = image(loc = run_loc_floor_bottom_left)
			piece.play_on(own, part[2], part[3], part[4], frames)
			assert_same_matrix(shared.transform, own.transform, "viewer [viewer] part [part_index] start")
			TEST_ASSERT_EQUAL(shared.alpha, own.alpha, "Viewer [viewer] part [part_index] starts at another alpha")
	TEST_ASSERT(length(frames) > 2, "The test motion was sampled into too few frames to compare")
	// a new handout gets its own transforms
	var/list/later = list()
	view.play_part(piece, image(loc = run_loc_floor_bottom_left), parts[1], later)
	TEST_ASSERT_EQUAL(piece.matrix_frames, later, "A new handout kept the old handout's transforms")

/datum/unit_test/voidcrew_landing_shared_transforms/proc/assert_same_matrix(matrix/got, matrix/expected, where)
	TEST_ASSERT(got.a == expected.a && got.b == expected.b && got.c == expected.c && got.d == expected.d && got.e == expected.e && got.f == expected.f, \
		"Shared transform differs at [where]: [got.a],[got.b],[got.c],[got.d],[got.e],[got.f] vs [expected.a],[expected.b],[expected.c],[expected.d],[expected.e],[expected.f]")
