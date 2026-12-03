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

#ifdef UNIT_TESTS
/datum/unit_test/rd_release_lifecycle/Run()
	var/list/result = list()
	rd_release_lifecycle_probe(result)
	if(!result["ok"])
		Fail("Turf release failed its live air or component checks: [json_encode(result)]", __FILE__, __LINE__)
#endif
