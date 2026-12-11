/// Native RustDream grid arithmetic helpers for /datum/worldgen_v2 planners.
/// Reproduces the DM reference helpers bit-for-bit on the engine, running on
/// JobSystem workers for large throttled grids via rd_job_wait().

/// Minimum grid side length at which throttled helper calls run on a worker thread.
#define RD_GRID_WORKER_MIN_SIZE 200

/// Evaluate a grid spec synchronously (small/unthrottled) or on a worker thread
/// (large throttled grids or force_worker = TRUE). Returns null if the grid
/// capability is unavailable or a worker job fails so callers fall back to DM.
/proc/rd_grid_eval(list/spec, size, throttled = FALSE, force_worker = FALSE)
	if(!rd_has("grid"))
		return null
	if((force_worker || (throttled && size >= RD_GRID_WORKER_MIN_SIZE)) && rd_has("job"))
		var/datum/rd_planet_plan/owner_plan = istype(throttled, /datum/rd_planet_plan) ? throttled : (throttled ? SSovermap.worldgen_recipe_budget : null)
		var/job = RD_CALL("rd_grid_submit")(spec)
		if(isnum(job) && job > 0)
			if(owner_plan && Master.rd_service_owner == owner_plan)
				Master.rd_end_service()
			var/status = rd_job_wait(job)
			if(status == RD_JOB_DONE)
				if(owner_plan && !QDELETED(owner_plan))
					owner_plan.check_budget(2)
				var/result = RD_CALL("rd_grid_take")(job)
				RD_CALL("rd_job_free")(job)
				return result
			RD_CALL("rd_job_free")(job)
			return null
	return RD_CALL("rd_grid_run")(spec)

/proc/rd_grid_smooth_noise(size, period, seed, throttled = FALSE, force_worker = FALSE)
	if(!rd_has("grid") || !isnum(size) || size < 1 || !isnum(period) || period <= 0 || !isnum(seed))
		return null
	return rd_grid_eval(list(
		"op" = "smooth_noise",
		"size" = size,
		"period" = period,
		"seed" = seed,
	), size, throttled, force_worker)

/proc/rd_grid_warped_fbm(size, seed, scale = 24, warp_amp = 8, throttled = FALSE, force_worker = FALSE)
	if(!rd_has("grid") || !isnum(size) || size < 1 || !isnum(seed) || !isnum(scale) || scale <= 0 || !isnum(warp_amp))
		return null
	return rd_grid_eval(list(
		"op" = "warped_fbm",
		"size" = size,
		"seed" = seed,
		"scale" = scale,
		"warp_amp" = warp_amp,
	), size, throttled, force_worker)

/proc/rd_grid_smooth_mask(list/mask, size, passes = 2, throttled = FALSE, force_worker = FALSE)
	if(!rd_has("grid") || !islist(mask) || !isnum(size) || size < 1 || length(mask) != size * size || !isnum(passes) || passes < 0)
		return null
	return rd_grid_eval(list(
		"op" = "smooth_mask",
		"size" = size,
		"mask" = mask,
		"passes" = passes,
	), size, throttled, force_worker)

/proc/rd_grid_distance_field(list/mask, size, from_truthy = TRUE, throttled = FALSE, force_worker = FALSE)
	if(!rd_has("grid") || !islist(mask) || !isnum(size) || size < 1 || length(mask) != size * size)
		return null
	return rd_grid_eval(list(
		"op" = "distance_field",
		"size" = size,
		"mask" = mask,
		"from_truthy" = from_truthy ? 1 : 0,
	), size, throttled, force_worker)

/proc/rd_grid_flood_reach(list/walkable, list/seeds, size, seed_truthy = null, throttled = FALSE, force_worker = FALSE)
	if(!rd_has("grid") || !islist(walkable) || !islist(seeds) || !isnum(size) || size < 1 || length(walkable) != size * size)
		return null
	if(!isnull(seed_truthy) && length(seeds) != size * size)
		return null
	var/list/spec = list(
		"op" = "flood_reach",
		"size" = size,
		"walkable" = walkable,
		"seeds" = seeds,
	)
	if(!isnull(seed_truthy))
		spec["seed_truthy"] = seed_truthy ? 1 : 0
	return rd_grid_eval(spec, size, throttled, force_worker)

/proc/rd_grid_weighted_path(list/costs, size, src_idx, dst_idx, min_x = 1, max_x = null, min_y = 1, max_y = null, throttled = FALSE, force_worker = FALSE)
	if(!rd_has("grid") || !islist(costs) || !isnum(size) || size < 1 || length(costs) != size * size)
		return null
	var/count = size * size
	if(!isnum(src_idx) || src_idx < 1 || src_idx > count || !isnum(dst_idx) || dst_idx < 1 || dst_idx > count)
		return null
	var/list/spec = list(
		"op" = "weighted_path",
		"size" = size,
		"costs" = costs,
		"src" = src_idx,
		"dst" = dst_idx,
	)
	if(!isnull(min_x))
		spec["min_x"] = min_x
	if(!isnull(max_x))
		spec["max_x"] = max_x
	if(!isnull(min_y))
		spec["min_y"] = min_y
	if(!isnull(max_y))
		spec["max_y"] = max_y
	return rd_grid_eval(spec, size, throttled, force_worker)

/proc/rd_grid_pipeline(size, list/steps, list/inputs = null, list/outputs = null, throttled = FALSE, force_worker = FALSE)
	if(!rd_has("grid") || !isnum(size) || size < 1 || !islist(steps) || !length(steps))
		return null
	var/list/spec = list(
		"op" = "pipeline",
		"size" = size,
		"steps" = steps,
	)
	if(islist(inputs) && length(inputs))
		spec["inputs"] = inputs
	if(islist(outputs) && length(outputs))
		spec["outputs"] = outputs
	return rd_grid_eval(spec, size, throttled, force_worker)

/proc/rd_grid_octave_fbm(size, seed, period, octaves, warp = 0, warp_period = 30, throttled = FALSE, force_worker = FALSE)
	if(!rd_has("grid", 2) || !isnum(size) || size < 1 || !isnum(seed) || !isnum(period) || period <= 0 || !isnum(octaves) || octaves < 1 || octaves > 16 || !isnum(warp))
		return null
	return rd_grid_eval(list(
		"op" = "octave_fbm",
		"size" = size,
		"seed" = seed,
		"period" = period,
		"octaves" = octaves,
		"warp" = warp,
		"warp_period" = warp_period,
	), size, throttled, force_worker)

/proc/rd_grid_priority_flood(list/ground, list/land, size, eps = 0.0005, throttled = FALSE, force_worker = FALSE)
	if(!rd_has("grid", 2) || !islist(ground) || !islist(land) || !isnum(size) || size < 1 || length(ground) != size * size || length(land) != size * size || !isnum(eps))
		return null
	return rd_grid_eval(list(
		"op" = "priority_flood",
		"size" = size,
		"ground" = ground,
		"land" = land,
		"eps" = eps,
	), size, throttled, force_worker)

/proc/rd_grid_nth(list/values, rank, descending = FALSE, start = 1)
	if(!rd_has("grid", 2) || !islist(values) || !isnum(rank) || rank < 1 || !isnum(start) || start < 1)
		return null
	if(start > length(values) || rank > length(values) - start + 1)
		return null
	return RD_CALL("rd_grid_nth")(values, rank, descending ? 1 : 0, start)
