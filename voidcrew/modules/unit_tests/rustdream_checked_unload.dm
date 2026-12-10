/obj/effect/rd_release_test_watcher
	var/hits = 0

/obj/effect/rd_release_test_watcher/proc/observe(datum/source)
	SIGNAL_HANDLER
	hits++

/// Exercise the real owner and LINDA paths on an isolated pair of adjacent floors.
/proc/rd_release_lifecycle_probe(list/out)
	var/datum/turf_reservation/pad = SSmapping.request_turf_block_reservation(5, 5, turf_type_override = /turf/closed/wall, requester = "checked unload test")
	if(!pad)
		throw EXCEPTION("No fixture reservation")
	try
		rd_exercise_retired_turf(pad.bottom_left_turfs[1], out)
	catch(var/exception/error)
		qdel(pad)
		throw error
	qdel(pad)

/proc/rd_exercise_retired_turf(turf/corner, list/out)
	var/turf/open/tile = locate(corner.x+2, corner.y+2, corner.z)
	var/turf/open/neighbor = get_step(tile, EAST)
	tile.ChangeTurf(/turf/open/floor/iron)
	neighbor.ChangeTurf(/turf/open/floor/iron)
	tile.immediate_calculate_adjacent_turfs()
	neighbor.immediate_calculate_adjacent_turfs()
	var/obj/effect/rd_release_test_watcher/live = new(neighbor)
	var/obj/effect/rd_release_test_watcher/old = new(tile)
	var/list/connection = list("rd_test_range" = TYPE_PROC_REF(/obj/effect/rd_release_test_watcher, observe))
	var/datum/component/connect_range/kept = live.AddComponent(/datum/component/connect_range, live, connection, 0)
	var/datum/component/connect_range/retired = old.AddComponent(/datum/component/connect_range, old, connection, 1)
	var/datum/component/seethrough/see = old.AddComponent(/datum/component/seethrough)
	var/datum/component/redirect_attack_hand_from_turf/click = old.AddComponent(/datum/component/redirect_attack_hand_from_turf, FALSE)
	out["before"] = list(length(retired.turfs), length(see.watched_turfs), click.vars["current_turf"] == tile)
	SEND_SIGNAL(neighbor, "rd_test_range")
	// Resizing the tracked range must reconnect overlapping cells, including the center.
	live.AddComponent(/datum/component/connect_range, live, connection, 1)
	SEND_SIGNAL(neighbor, "rd_test_range")
	live.AddComponent(/datum/component/connect_range, live, connection, 0)
	qdel(old)
	out["qdeling"] = list(!!QDELING(retired), !!QDELING(see), !!QDELING(click))
	out["cleared"] = !length(retired.turfs) && !length(see.watched_turfs) && !click.vars["current_turf"]
	var/datum/gas_mixture/standard = SSair.parse_gas_string(OPENTURF_DEFAULT_ATMOS, /datum/gas_mixture/turf)
	tile.copy_air(standard)
	neighbor.copy_air(standard)
	SSair.add_to_active(tile, TRUE)
	SSair.add_to_active(neighbor, TRUE)
	var/datum/excited_group/group = new
	group.add_turf(tile)
	group.add_turf(neighbor)
	neighbor.air.remove_ratio(0.75)
	var/pressure = tile.air.return_pressure()
	var/cycle = max(tile.current_cycle, neighbor.current_cycle, SSair.times_fired) + 1
	neighbor.process_cell(cycle)
	out["pressure_kpa"] = list(pressure, tile.air.return_pressure())
	out["linked"] = list(!!tile.atmos_adjacent_turfs?[neighbor], !!neighbor.atmos_adjacent_turfs?[tile])
	out["shared"] = (pressure > tile.air.return_pressure()) && (tile in neighbor.atmos_adjacent_turfs) && (neighbor in tile.atmos_adjacent_turfs)
	tile.scrub_lighting_for_teardown()
	tile.changing_turf = TRUE
	qdel(tile)
	tile.rd_replace_retired_turf()
	out["retired_air"] = isnull(tile.air) && !(tile in SSair.active_turfs) && !(tile in group.turf_list) && !(tile in neighbor.atmos_adjacent_turfs) && !(neighbor in tile.atmos_adjacent_turfs)
	neighbor.process_cell(cycle + 1)
	SEND_SIGNAL(neighbor, "rd_test_range")
	out["live_watcher"] = !QDELETED(kept) && (neighbor in kept.turfs) && live.hits == 3
	out["ok"] = out["before"][1] && out["before"][2] && out["before"][3] && out["qdeling"][1] && out["qdeling"][2] && out["qdeling"][3] && out["cleared"] && out["shared"] && out["retired_air"] && out["live_watcher"]
	qdel(live)

/// Verify that retiring an inner rectangle while skipping air recalc on its
/// strictly interior tiles leaves every external rim tile's atmos_adjacent_turfs
/// identical to full per-tile recalculation (no stale inward edges, all external
/// edges preserved).
/proc/rd_release_rim_adjacency_probe(list/out)
	var/datum/turf_reservation/pad = SSmapping.request_turf_block_reservation(7, 7, turf_type_override = /turf/closed/wall, requester = "checked unload rim air test")
	if(!pad)
		throw EXCEPTION("No fixture reservation for rim adjacency test")
	try
		var/turf/corner = pad.bottom_left_turfs[1]
		var/x0 = corner.x
		var/y0 = corner.y
		var/z0 = corner.z
		// 5x5 live floor region inside the 7x7 walled pad; inner 3x3 is the retiring rect.
		var/list/rect = list(x0 + 2, y0 + 2, x0 + 4, y0 + 4)
		var/list/inner = list()
		var/list/outer_ring = list()
		for(var/dx in 1 to 5)
			for(var/dy in 1 to 5)
				var/turf/tile = locate(x0 + dx, y0 + dy, z0)
				tile.ChangeTurf(/turf/open/floor/iron)
				if(dx >= 2 && dx <= 4 && dy >= 2 && dy <= 4)
					inner[tile] = TRUE
				else
					outer_ring += tile
		for(var/dx in 1 to 5)
			for(var/dy in 1 to 5)
				var/turf/tile = locate(x0 + dx, y0 + dy, z0)
				tile.immediate_calculate_adjacent_turfs()

		// Record expected post-unload adjacency for every external rim tile
		// (all pre-existing external edges minus any edge into the retired rect).
		var/list/expected_external = list()
		var/before_inward_edges = 0
		for(var/turf/rim as anything in outer_ring)
			var/list/keep = list()
			for(var/turf/neighbor as anything in rim.atmos_adjacent_turfs)
				if(inner[neighbor])
					before_inward_edges++
				else
					keep[neighbor] = TRUE
			expected_external[rim] = keep

		// Retire inner 3x3: rim tiles (8) recompute adjacency, center tile (1) skips it.
		var/skipped_interior = 0
		var/recomputed_rim = 0
		for(var/turf/tile as anything in inner)
			var/skip_air = tile.x > rect[1] && tile.x < rect[3] && tile.y > rect[2] && tile.y < rect[4]
			if(skip_air)
				skipped_interior++
			else
				recomputed_rim++
			tile.scrub_lighting_for_teardown()
			tile.changing_turf = TRUE
			qdel(tile)
			tile.rd_replace_retired_turf(null, skip_air)

		var/stale_inward = 0
		var/external_mismatches = 0
		for(var/turf/rim as anything in outer_ring)
			var/list/expected = expected_external[rim]
			var/list/actual = rim.atmos_adjacent_turfs
			for(var/turf/neighbor as anything in actual)
				if(inner[neighbor])
					stale_inward++
				else if(!expected[neighbor])
					external_mismatches++
			for(var/turf/neighbor as anything in expected)
				if(!actual?[neighbor])
					external_mismatches++

		var/interior_clean = TRUE
		for(var/turf/open/tile as anything in inner)
			if(tile.type != /turf/open/space/basic || !isnull(tile.air) || length(tile.atmos_adjacent_turfs))
				interior_clean = FALSE
				break

		out["before_inward_edges"] = before_inward_edges
		out["skipped_interior"] = skipped_interior
		out["recomputed_rim"] = recomputed_rim
		out["stale_inward"] = stale_inward
		out["external_mismatches"] = external_mismatches
		out["interior_clean"] = interior_clean
		out["ok"] = before_inward_edges == 12 && skipped_interior == 1 && recomputed_rim == 8 && stale_inward == 0 && external_mismatches == 0 && interior_clean
	catch(var/exception/error)
		qdel(pad)
		throw error
	qdel(pad)

#ifdef UNIT_TESTS
/datum/unit_test/rd_release_lifecycle/Run()
	var/list/result = list()
	rd_release_lifecycle_probe(result)
	if(!result["ok"])
		Fail("Turf release failed its live air or component checks: [json_encode(result)]", __FILE__, __LINE__)
	var/list/rim_result = list()
	rd_release_rim_adjacency_probe(rim_result)
	if(!rim_result["ok"])
		Fail("Turf release rim adjacency check failed: [json_encode(rim_result)]", __FILE__, __LINE__)
#endif
