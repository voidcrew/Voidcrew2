/// Element-for-element exactness test comparing every /datum/worldgen_v2 grid
/// helper's DM reference body against the RustDream engine implementation
/// (synchronous, async worker job, and multi-step worker pipeline) across
/// sizes 64, 123, 255, and 510 and five seeds.
/datum/unit_test/rustdream_grid_helpers/proc/assert_exact_list(list/a, list/b, label)
	if(!islist(a) || !islist(b))
		return "[label]: missing list (a=[islist(a)] b=[islist(b)])"
	var/n = length(a)
	if(n != length(b))
		return "[label]: length mismatch [n] != [length(b)]"
	for(var/i in 1 to n)
		var/va = a[i]
		var/vb = b[i]
		if(isnull(va) != isnull(vb) || va != vb)
			return "[label]: diff at [i]: dm='[isnull(va) ? "null" : va]' engine='[isnull(vb) ? "null" : vb]'"
	return null

/// The DM reference builders and the list comparisons here run for several ticks' worth of time in one
/// go. A sleeper that resumes ahead of the master controller every tick makes it wake late, and it doubles
/// its sleep each time: nothing fired for ten seconds and more, one check short of the failsafe restarting it.
/datum/unit_test/rustdream_grid_helpers/proc/controller_first()
	if(RUNNING_BEFORE_MASTER)
		sleep(0)

/// CHECK_TICK, then resume behind the controller.
/datum/unit_test/rustdream_grid_helpers/proc/yield_tick()
	CHECK_TICK
	controller_first()

/datum/unit_test/rustdream_grid_helpers/Run()
	var/datum/worldgen_v2/gen = allocate(/datum/worldgen_v2)

	// Without the engine capability, the public helpers must fall back cleanly to DM.
	if(!rd_has("grid"))
		var/list/dm_n = gen.dm_build_smooth_noise(32, 8, 42010, FALSE)
		var/list/fb_n = gen.build_smooth_noise(32, 8, 42010, FALSE)
		var/err = assert_exact_list(dm_n, fb_n, "fallback smooth_noise")
		if(err)
			return TEST_FAIL(err)
		return

	var/list/sizes = list(64, 123, 255, 510)
	var/list/seeds = list(1, 1042, 7731, 42010, 42101)

	for(var/size in sizes)
		var/count = size * size
		var/period = max(4, round(size / 8))
		var/scale = max(8, round(size / 6))
		for(var/seed in seeds)
			// 1. smooth_noise (sync + worker)
			var/list/dm_noise = gen.dm_build_smooth_noise(size, period, seed, FALSE)
			yield_tick()
			var/list/sync_noise = rd_grid_smooth_noise(size, period, seed, FALSE, FALSE)
			var/list/work_noise = rd_grid_smooth_noise(size, period, seed, TRUE, TRUE)
			controller_first()
			var/err = assert_exact_list(dm_noise, sync_noise, "smooth_noise sync sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			err = assert_exact_list(dm_noise, work_noise, "smooth_noise worker sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			yield_tick()

			// 2. warped_fbm with fractional warp_amp and non-integer octave2 period (sync + worker)
			var/list/dm_fbm = gen.dm_build_warped_fbm(size, seed, scale, 7.5, FALSE)
			yield_tick()
			var/list/sync_fbm = rd_grid_warped_fbm(size, seed, scale, 7.5, FALSE, FALSE)
			var/list/work_fbm = rd_grid_warped_fbm(size, seed, scale, 7.5, TRUE, TRUE)
			controller_first()
			err = assert_exact_list(dm_fbm, sync_fbm, "warped_fbm sync sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			err = assert_exact_list(dm_fbm, work_fbm, "warped_fbm worker sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			yield_tick()

			// Build realistic masks from the fBm output (including null entries to check null vs 0 preservation).
			var/list/land_mask = new /list(count)
			var/list/cave_mask = new /list(count)
			for(var/i in 1 to count)
				var/v = dm_fbm[i]
				if(v > 0.54)
					land_mask[i] = TRUE
				else if(v > 0.25)
					land_mask[i] = FALSE
				// v <= 0.25 stays null to verify null preservation on borders and nb==2 cells.
				if(v > 0.58 && dm_noise[i] > 0.45)
					cave_mask[i] = TRUE
			yield_tick()

			// 3. smooth_bool_mask (sync + worker)
			var/list/dm_sm = gen.dm_smooth_bool_mask(land_mask, size, 2, FALSE)
			yield_tick()
			var/list/sync_sm = rd_grid_smooth_mask(land_mask, size, 2, FALSE, FALSE)
			var/list/work_sm = rd_grid_smooth_mask(land_mask, size, 2, TRUE, TRUE)
			controller_first()
			err = assert_exact_list(dm_sm, sync_sm, "smooth_mask sync sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			err = assert_exact_list(dm_sm, work_sm, "smooth_mask worker sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			yield_tick()

			// 4. distance_field (both directions, sync + worker)
			var/list/dm_ld = gen.dm_build_distance_field(dm_sm, size, TRUE, FALSE)
			var/list/dm_sd = gen.dm_build_distance_field(dm_sm, size, FALSE, FALSE)
			yield_tick()
			var/list/sync_ld = rd_grid_distance_field(dm_sm, size, TRUE, FALSE, FALSE)
			var/list/work_sd = rd_grid_distance_field(dm_sm, size, FALSE, TRUE, TRUE)
			controller_first()
			err = assert_exact_list(dm_ld, sync_ld, "distance_field(TRUE) sync sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			err = assert_exact_list(dm_sd, work_sd, "distance_field(FALSE) worker sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			yield_tick()

			// 5. flood_reach (mask seed_truthy=FALSE + explicit 1-based index seeds)
			var/list/dm_reach = gen.dm_build_flood_reach(cave_mask, dm_sm, size, FALSE, FALSE)
			yield_tick()
			var/list/sync_reach = rd_grid_flood_reach(cave_mask, dm_sm, size, FALSE, FALSE, FALSE)
			var/list/work_reach = rd_grid_flood_reach(cave_mask, dm_sm, size, FALSE, TRUE, TRUE)
			controller_first()
			err = assert_exact_list(dm_reach, sync_reach, "flood_reach mask sync sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			err = assert_exact_list(dm_reach, work_reach, "flood_reach mask worker sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)

			var/list/idx_seeds = list(1, round(count / 2), count)
			var/list/dm_ireach = gen.dm_build_flood_reach(cave_mask, idx_seeds, size, null, FALSE)
			var/list/work_ireach = rd_grid_flood_reach(cave_mask, idx_seeds, size, null, TRUE, TRUE)
			controller_first()
			err = assert_exact_list(dm_ireach, work_ireach, "flood_reach indices worker sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			yield_tick()

			// 6. weighted_path (exact 1-based binary heap Dijkstra, sync + worker)
			var/list/cost_grid = new /list(count)
			var/w_lo = max(2, round(size / 2) - 24)
			var/w_hi = min(size - 1, round(size / 2) + 24)
			for(var/wy in w_lo to w_hi)
				var/wrow = (wy - 1) * size
				for(var/wx in w_lo to w_hi)
					var/wi = wrow + wx
					if(dm_fbm[wi] > 0.22 || wx == w_lo || wy == w_lo || wx == w_hi || wy == w_hi)
						cost_grid[wi] = 1 + 4.8 * dm_noise[wi]
			var/w_src = (w_lo - 1) * size + w_lo
			var/w_dst = (w_hi - 1) * size + w_hi
			var/list/dm_wpath = gen.dm_build_weighted_path(cost_grid, size, w_src, w_dst, w_lo, w_hi, w_lo, w_hi, FALSE)
			var/list/sync_wpath = rd_grid_weighted_path(cost_grid, size, w_src, w_dst, w_lo, w_hi, w_lo, w_hi, FALSE, FALSE)
			var/list/work_wpath = rd_grid_weighted_path(cost_grid, size, w_src, w_dst, w_lo, w_hi, w_lo, w_hi, TRUE, TRUE)
			controller_first()
			err = assert_exact_list(dm_wpath, sync_wpath, "weighted_path sync sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			err = assert_exact_list(dm_wpath, work_wpath, "weighted_path worker sz=[size] seed=[seed]")
			if(err)
				return TEST_FAIL(err)
			yield_tick()

			// 7. Multi-step worker pipeline on seed 42010 at every size (chains smooth_mask -> distance_field + flood_reach)
			if(seed == 42010)
				var/list/pipe = rd_grid_pipeline(size, list(
					list("name" = "noise", "op" = "smooth_noise", "period" = period, "seed" = seed),
					list("name" = "fbm", "op" = "warped_fbm", "seed" = seed, "scale" = scale, "warp_amp" = 7.5),
					list("name" = "sm", "op" = "smooth_mask", "mask" = "raw_land", "passes" = 2),
					list("name" = "ld", "op" = "distance_field", "mask" = "sm", "from_truthy" = 1),
					list("name" = "sd", "op" = "distance_field", "mask" = "sm", "from_truthy" = 0),
					list("name" = "reach", "op" = "flood_reach", "walkable" = "raw_cave", "seeds" = "sm", "seed_truthy" = 0),
				), list("raw_land" = land_mask, "raw_cave" = cave_mask), list("noise", "fbm", "sm", "ld", "sd", "reach"), TRUE, TRUE)
				if(!islist(pipe))
					return TEST_FAIL("pipeline worker returned non-list at sz=[size]")
				err = assert_exact_list(dm_noise, pipe["noise"], "pipeline noise sz=[size]")
				if(err)
					return TEST_FAIL(err)
				err = assert_exact_list(dm_fbm, pipe["fbm"], "pipeline fbm sz=[size]")
				if(err)
					return TEST_FAIL(err)
				err = assert_exact_list(dm_sm, pipe["sm"], "pipeline smooth_mask sz=[size]")
				if(err)
					return TEST_FAIL(err)
				err = assert_exact_list(dm_ld, pipe["ld"], "pipeline distance_field(TRUE) sz=[size]")
				if(err)
					return TEST_FAIL(err)
				err = assert_exact_list(dm_sd, pipe["sd"], "pipeline distance_field(FALSE) sz=[size]")
				if(err)
					return TEST_FAIL(err)
				err = assert_exact_list(dm_reach, pipe["reach"], "pipeline flood_reach sz=[size]")
				if(err)
					return TEST_FAIL(err)
				yield_tick()

	// Edge cases: negative/zero/fractional seeds, non-integer period, all-true/all-false distance fields,
	// arbitrary numeric values preserved in smooth_bool_mask.
	for(var/edge_seed in list(0, -12345, -5.3, 42.7))
		var/list/dm_e = gen.dm_build_smooth_noise(64, 11.52, edge_seed, FALSE)
		var/list/en_e = rd_grid_smooth_noise(64, 11.52, edge_seed, FALSE, FALSE)
		var/err = assert_exact_list(dm_e, en_e, "edge smooth_noise seed=[edge_seed]")
		if(err)
			return TEST_FAIL(err)

	var/list/all_true = new /list(64 * 64)
	var/list/all_false = new /list(64 * 64)
	for(var/i in 1 to 64 * 64)
		all_true[i] = TRUE
		all_false[i] = FALSE
	var/err_at = assert_exact_list(gen.dm_build_distance_field(all_true, 64, TRUE, FALSE), rd_grid_distance_field(all_true, 64, TRUE, FALSE, FALSE), "edge dist all_true")
	if(err_at)
		return TEST_FAIL(err_at)
	var/err_af = assert_exact_list(gen.dm_build_distance_field(all_false, 64, FALSE, FALSE), rd_grid_distance_field(all_false, 64, FALSE, FALSE, FALSE), "edge dist all_false")
	if(err_af)
		return TEST_FAIL(err_af)

	var/list/mixed = new /list(16 * 16)
	for(var/i in 1 to 16 * 16)
		if((i % 5) == 0)
			mixed[i] = 7.5
		else if((i % 3) == 0)
			mixed[i] = FALSE
	var/err_mix = assert_exact_list(gen.dm_smooth_bool_mask(mixed, 16, 2, FALSE), rd_grid_smooth_mask(mixed, 16, 2, TRUE, TRUE), "edge mixed general mask")
	if(err_mix)
		return TEST_FAIL(err_mix)

	// Unreachable weighted_path returns empty list in both DM and engine.
	var/list/wall_costs = new /list(16 * 16)
	for(var/wy in 1 to 16)
		for(var/wx in 1 to 16)
			if(wx != 8)
				wall_costs[(wy - 1) * 16 + wx] = 1
	var/err_unr = assert_exact_list(gen.dm_build_weighted_path(wall_costs, 16, 1, 16, 1, 16, 1, 16, FALSE), rd_grid_weighted_path(wall_costs, 16, 1, 16, 1, 16, 1, 16, FALSE, FALSE), "edge weighted_path unreachable")
	if(err_unr)
		return TEST_FAIL(err_unr)
