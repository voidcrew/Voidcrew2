/// An authored generator supplies exact turf paths, including its own variant
/// choices. The established level receipt owns all eager initialization and air.
/proc/rd_can_commit_authored_images()
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.mode in list("mycelial_appearance_dm", "mycelial_timing_dm"))
		return FALSE
#endif
	return rd_can_commit_planet() && rd_has("level_smoothed") && rd_has("level_stack")

/// Add one real ring of neighbours around the plan. A null entry is a physical
/// world edge. Custom live smoothing groups need the ordinary DM smoother.
/proc/rd_authored_halo(datum/map_footprint/layer, list/padded, list/classes, verify)
	var/w = layer.get_width()
	var/h = layer.get_height()
	for(var/y in 0 to h + 1)
		var/step_x = (y == 0 || y == h + 1) ? 1 : w + 1
		for(var/x = 0; x <= w + 1; x += step_x)
			var/turf/neighbor = locate(layer.low_x + x - 1, layer.low_y + y - 1, layer.z_value)
			var/index = 1 + x + y * (w + 2)
			var/turf/path = neighbor?.type
			if(verify && padded[index] != path)
				return FALSE
			if(!neighbor)
				continue
			var/signature = initial(path.smoothing_groups)
			if(neighbor.smoothing_groups != (signature ? GLOB.bitflag_lists[signature] : null) || ((neighbor.smoothing_flags ^ initial(path.smoothing_flags)) & SMOOTH_PROC_FILTER))
				return FALSE
			if(!verify)
				padded[index] = path
				if(!classes[path])
					classes[path] = rd_tile_class_spec(path, null)
	return TRUE

/// An earlier signal handler can replace this turf, even with another of its type.
/datum/rd_planet_plan/proc/publish_authored_multiz(list/receipt)
	if(!SSmapping.max_plane_offset)
		return
	for(var/turf/tile as anything in receipt["image_multiz"])
		if(!RD_CALL("rd_planet_image_current")(job, 1, tile))
			continue
		var/turf/neighbor = GET_TURF_ABOVE(tile)
		if(neighbor)
			neighbor.multiz_turf_new(tile, DOWN)
			if(!RD_CALL("rd_planet_image_current")(job, 1, tile))
				continue
		neighbor = GET_TURF_BELOW(tile)
		if(neighbor)
			neighbor.multiz_turf_new(tile, UP)

/datum/worldgen_v2/mycelial_abyss/proc/rd_install_depth(datum/map_footprint/layer, area/overmap_encounter/planetoid/region, geological_level, throttled)
	var/size = plan_size
	var/list/padded = new/list((size + 2) * (size + 2))
	var/list/area_keys = new/list(size * size)
	var/list/classes = list()
	var/datum/rd_planet_plan/install = new
	install.site = layer
	var/committed = FALSE
	try
		if(layer.get_width() != size || layer.get_height() != size)
			throw EXCEPTION("Authored terrain dimensions differ from the claimed footprint")
		if(!region.area_limited_icon_smoothing && rd_authored_halo(layer, padded, classes, FALSE))
			for(var/y in 1 to size)
				var/row = (y - 1) * size
				for(var/x in 1 to size)
					var/i = row + x
					var/turf/path
					switch(geological_level)
						if(1)
							path = rd_z1_turf(z1_grid[i], x, y)
						if(2)
							path = rd_z2_turf(z2_grid[i])
						if(3)
							path = rd_z3_turf(z3_grid[i])
					padded[1 + x + y * (size + 2)] = path
					area_keys[i] = 0
					if(!classes[path])
						classes[path] = rd_tile_class_spec(path, null)
				SSovermap.worldgen_yield(throttled, min_iterations = 1)
			var/list/grid = list("width" = size, "height" = size, "padded" = padded, "areas" = area_keys, "classes" = classes)
			if(rd_has("level_smoothed", 2))
				grid["image_multiz"] = TRUE
			install.job = RD_CALL("rd_planet_from_grid")(grid)
			if(install.job && rd_job_wait(install.job) == RD_JOB_DONE && install.prepare_dense_substrate(layer))
				install.info = RD_CALL("rd_planet_info")(install.job)
				install.claim_stack_commit_tick(RD_PLANET_NATIVE_RESERVE_MS)
				if(install.can_replace_stack_layer(layer) && rd_authored_halo(layer, padded, classes, TRUE))
					GLOB.rd_initializing_planets += install
					var/list/receipt = install.commit_terrain_level(1, layer, list(region))
					if(!receipt || receipt["tiles"] != size * size)
						throw EXCEPTION("Incomplete authored terrain commit on z[layer.z_value]")
					committed = TRUE
					install.publish_authored_multiz(receipt)
#ifdef RUSTDREAM_BENCH
					if(SSrustdream_bench?.mode == "mycelial_appearance_native")
						var/list/by_type = list()
						for(var/y in 1 to size)
							for(var/x in 1 to size)
								var/key = "[padded[1 + x + y * (size + 2)]]"
								if(!by_type[key])
									by_type[key] = list(0, 0)
								by_type[key][1]++
						for(var/turf/eager as anything in receipt["eager_tiles"])
							by_type["[eager.type]"][2]++
						WRITE_LOG(GLOB.worldgen_log, "RD_MYCELIAL_CLASSES depth=[layer.stack_index] planned_eager=[json_encode(by_type)]")
#endif
					install.publish_committed_areas(receipt, layer.z_value)
					install.initialize_committed_turfs(receipt, layer, region, region)
#ifdef RUSTDREAM_BENCH
					WRITE_LOG(GLOB.worldgen_log, "RD_MYCELIAL_IMAGE depth=[layer.stack_index] image=[receipt["tiles"]-receipt["eager"]] eager=[receipt["eager"]]")
#endif
	catch(var/exception/error)
		qdel(install)
		throw error
	qdel(install)
	if(!committed)
		layer.level.fill_in(area_override = region, footprint = layer)
	return committed
