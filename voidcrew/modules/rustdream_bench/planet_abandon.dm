#include "abandon_variants.dm"

/// A real round with a connected observer or a playerless control. Each event is
/// flushed separately so the last completed operation survives a process exit.
/datum/controller/subsystem/rustdream_bench/proc/abandon_mark(event, list/detail)
	var/list/row = list("event" = event, "ms" = rustg_time_milliseconds("planet_abandon"),
		"world_time" = world.time, "clients" = length(GLOB.clients), "maxz" = world.maxz, "detail" = detail)
	rustg_file_append("[json_encode(row)]\n", "[out_dir]/abandon.ndjson")

/datum/controller/subsystem/rustdream_bench/proc/abandon_connect(session)
	rustg_file_write("ready", "[out_dir]/connect-[session].txt")
	var/end = world.time + 2 MINUTES
	var/client/player
	while(!player && world.time < end)
		for(var/client/candidate in GLOB.clients)
			if(candidate.is_localhost() && is_guest_key(candidate.key) && candidate.fully_created && candidate.mob)
				player = candidate
				break
		if(!player)
			sleep(world.tick_lag)
	if(!player)
		throw EXCEPTION("Guest session [session] did not join")
	if(isnewplayer(player.mob))
		var/mob/dead/new_player/lobby = player.mob
		// The confirmed Observe action in the dock terminal calls this same proc.
		INVOKE_ASYNC(lobby, TYPE_PROC_REF(/mob/dead/new_player, make_me_an_observer), TRUE)
	while(player && !isobserver(player.mob) && world.time < end)
		sleep(world.tick_lag)
	if(!player || !isobserver(player.mob))
		throw EXCEPTION("Guest session [session] did not become an observer")
	abandon_mark("observer", list("session" = session, "mob_type" = "[player.mob.type]"))
	return player

/datum/controller/subsystem/rustdream_bench/proc/abandon_build(obj/structure/overmap/planet/site, mob/user, full_size)
	if(!site)
		throw EXCEPTION("Missing planet contact")
	abandon_mark("load_begin", list("name" = site.name, "type" = "[site.type]"))
	var/problem = site.load_level(user)
	if(problem || !site.loaded || !site.footprint || !site.reserve_dock)
		throw EXCEPTION("Could not load [site.name]: [problem]")
	var/list/decks = site.footprint.get_stack_footprints()
	var/list/dimensions = list()
	for(var/datum/map_footprint/deck as anything in decks)
		dimensions += list(list(deck.get_width(), deck.get_height(), deck.z_value))
		if(full_size && (deck.get_width() != 255 || deck.get_height() != 255 || !deck.is_whole_level()))
			throw EXCEPTION("Unexpected full planet dimensions on z[deck.z_value]")
	if(full_size && length(decks) != 3)
		throw EXCEPTION("Missing full planet depth")
	abandon_mark("loaded", list("name" = site.name, "decks" = dimensions, "native" = !!site.rd_native_ground,
		"recipe" = !!site.rd_authored_recipe_ground, "timer_ds" = site.get_interior_hold_remaining()))

/// Preserve relative arrival times on the real-timer playtest replay. A busy
/// build may overrun the scheduled time. Its timestamps are kept in the log.
/datum/controller/subsystem/rustdream_bench/proc/abandon_wait_until(target_ms)
	while(rustg_time_milliseconds("planet_abandon") < target_ms)
		sleep(2 SECONDS)

/proc/rd_abandon_at(atom/what, x, y, z)
	return what && what.x == x && what.y == y && what.z == z

/proc/rd_abandon_location(atom/thing)
	if(!thing)
		return null
	return list("coord" = list(thing.x, thing.y, thing.z), "type" = "[thing.type]")

/datum/controller/subsystem/rustdream_bench/proc/abandon_picture(client/player, label, list/expected, turf/destination)
	var/turf/eye = get_turf(player?.eye)
	if(!eye || !destination || !rd_abandon_at(eye, destination.x, destination.y, destination.z) || !rd_abandon_at(player.mob, eye.x, eye.y, eye.z))
		abandon_mark("camera_mismatch", list("label" = label, "target" = rd_abandon_location(destination), "body" = rd_abandon_location(player?.mob), "eye" = rd_abandon_location(player?.eye)))
		throw EXCEPTION("Observer body/camera diverged before publishing [label]")
	var/list/row = list("marker" = label, "eye" = list(eye.x, eye.y, eye.z))
	expected += list(row)
	abandon_mark("camera", row)
	player << output("RD_PICTURE [label]", "rdpicture")
	sleep(2 * world.tick_lag)

/// The admin Jump to Coordinate verb does abstract_move(locate(x,y,z)).
/// Its return is not an arrival receipt. Ghost forceMove even returns TRUE on
/// a refused abstract move. Check the physical mob and its camera after ticks.
/datum/controller/subsystem/rustdream_bench/proc/abandon_jump(client/player, turf/target, label)
	if(!target || !isobserver(player?.mob))
		return FALSE
	var/wanted_x = target.x
	var/wanted_y = target.y
	var/wanted_z = target.z
	var/list/held = GLOB.rd_ruin_holds_by_z["[wanted_z]"]
	if(rd_held_ruin_at(target, held) || istype(target, /turf/cordon/secret) || is_secret_level(wanted_z))
		abandon_mark("rejected_jump", list("label" = label, "target" = rd_abandon_location(target), "secret" = !!is_secret_level(wanted_z), "body" = rd_abandon_location(player.mob)))
		return FALSE
	var/list/origin = rd_abandon_location(player.mob)
	player.mob.abstract_move(locate(wanted_x, wanted_y, wanted_z))
	player.mob.reset_perspective(null)
	sleep(3 * world.tick_lag)
	// Retain physical placement even when a HUD kept a different camera.
	// The explicit turf camera is allowed only after the body reached it.
	var/explicit_eye = FALSE
	if(rd_abandon_at(player?.mob, wanted_x, wanted_y, wanted_z) && !rd_abandon_at(get_turf(player.eye), wanted_x, wanted_y, wanted_z))
		player.perspective = EYE_PERSPECTIVE
		player.set_eye(locate(wanted_x, wanted_y, wanted_z))
		explicit_eye = TRUE
		sleep(3 * world.tick_lag)
	var/turf/eye = get_turf(player?.eye)
	var/ok = rd_abandon_at(player?.mob, wanted_x, wanted_y, wanted_z) && rd_abandon_at(eye, wanted_x, wanted_y, wanted_z)
	abandon_mark("jump", list("label" = label, "ok" = ok, "from" = origin, "target" = rd_abandon_location(target),
		"body" = rd_abandon_location(player?.mob), "eye" = rd_abandon_location(eye), "explicit_eye" = explicit_eye))
	return ok

/// Prefer the real docking berth on the surface and its column at lower
/// depths. Whole-level planets can still have deferred ruins near their centre.
/// Try independent patches of open, unreserved ground. Keep all game guards.
/datum/controller/subsystem/rustdream_bench/proc/abandon_landing(datum/map_footprint/deck, obj/structure/overmap/planet/site, client/player, label)
	var/turf/berth = get_turf(site.reserve_dock)
	var/turf/middle = deck.get_center_turf()
	var/list/anchors = list(list(berth.x, berth.y), list(middle.x, middle.y), list(32,32), list(220,32), list(32,220), list(220,220))
	for(var/list/xy as anything in anchors)
		var/turf/anchor = locate(xy[1], xy[2], deck.z_value)
		var/list/held = GLOB.rd_ruin_holds_by_z["[deck.z_value]"]
		var/turf/chosen
		if(isopenturf(anchor) && !isopenspaceturf(anchor) && !rd_held_ruin_at(anchor, held))
			chosen = anchor
		else
			for(var/turf/open/candidate in block(max(deck.low_x, xy[1]-8), max(deck.low_y, xy[2]-8), deck.z_value, min(deck.high_x, xy[1]+8), min(deck.high_y, xy[2]+8), deck.z_value))
				if(!isopenspaceturf(candidate) && !rd_held_ruin_at(candidate, held))
					chosen = candidate
					break
		if(chosen && (!player || abandon_jump(player, chosen, label)))
			return chosen
	abandon_mark("no_landing", list("label" = label, "z" = deck.z_value, "secret" = !!is_secret_level(deck.z_value),
		"held_yards" = length(GLOB.rd_ruin_holds_by_z["[deck.z_value]"]), "body" = rd_abandon_location(player?.mob),
		"eye" = rd_abandon_location(get_turf(player?.eye))))
	throw EXCEPTION("No usable landing on z[deck.z_value] for [label]")

/datum/controller/subsystem/rustdream_bench/proc/abandon_visit(client/player, obj/structure/overmap/planet/site, session, index, list/expected)
	var/turf/last
	for(var/datum/map_footprint/deck as anything in site.footprint.get_stack_footprints())
		var/label = "[session]-[index]-z[deck.z_value]"
		last = abandon_landing(deck, site, player, label)
		abandon_picture(player, label, expected, last)
	return last

/// Leave the planet before the unedited control logs out. A reconnect can
/// inherit the last ghost's turf. Prove the body and camera are off every deck.
/datum/controller/subsystem/rustdream_bench/proc/abandon_leave_site(client/player, obj/structure/overmap/planet/site, label)
	var/list/depths = list()
	for(var/datum/map_footprint/deck as anything in site.footprint.get_stack_footprints())
		depths += deck.z_value
	var/obj/effect/landmark/observer_start/start = locate(/obj/effect/landmark/observer_start) in GLOB.landmarks_list
	var/list/choices = list(SSovermap.overmap_centre, get_turf(start),
		locate(OVERMAP_LEFT_SIDE_COORD + 5, OVERMAP_NORTH_SIDE_COORD - 5, OVERMAP_Z_LEVEL),
		locate(OVERMAP_RIGHT_SIDE_COORD - 5, OVERMAP_SOUTH_SIDE_COORD + 5, OVERMAP_Z_LEVEL))
	for(var/turf/candidate as anything in choices)
		if(!candidate || (candidate.z in depths))
			continue
		if(abandon_jump(player, candidate, label))
			abandon_mark("off_planet", list("label" = label, "planet_z" = depths, "departure" = rd_abandon_location(candidate)))
			return candidate
	throw EXCEPTION("Observer could not leave the planet for [label]")

/datum/controller/subsystem/rustdream_bench/proc/abandon_edit(obj/structure/overmap/planet/site, client/player)
	var/datum/map_footprint/deck = site.footprint.footprint_for_depth(2)
	var/turf/center = abandon_landing(deck, site, player, "edit")
	var/list/cells = list()
	for(var/turf/open/candidate in spiral_range_turfs(24, center))
		if(!deck.contains_turf(candidate) || isopenspaceturf(candidate) || isplatingturf(candidate) || rd_abandon_at(candidate, center.x, center.y, center.z))
			continue
		cells += list(list(candidate.x, candidate.y, candidate.z))
		if(length(cells) == 2)
			break
	if(length(cells) < 2)
		throw EXCEPTION("Could not find two editable open turfs beside the observer")
	var/list/first = cells[1]
	var/list/second = cells[2]
	var/turf/tile = locate(first[1], first[2], first[3])
	var/turf/neighbor = locate(second[1], second[2], second[3])
	var/before = tile.type
	var/neighbor_before = neighbor.type
	var/placed_type
	if(player)
		togglebuildmode(player.mob)
		var/datum/buildmode/builder = player.click_intercept
		if(!istype(builder))
			throw EXCEPTION("Build mode did not start")
		builder.InterceptClickOn(player.mob, "left=1", tile)
		builder.InterceptClickOn(player.mob, "left=1", neighbor)
		tile = locate(first[1], first[2], first[3])
		neighbor = locate(second[1], second[2], second[3])
		if(tile.type == before || neighbor.type == neighbor_before)
			throw EXCEPTION("Build mode did not replace both turfs")
		placed_type = tile.type
		builder.InterceptClickOn(player.mob, "right=1", tile)
		togglebuildmode(player.mob)
	else
		// Exercise the identical mutations without ever sending the area to a link.
		tile.place_on_top(/turf/open/floor/plating, flags = CHANGETURF_INHERIT_AIR)
		neighbor.place_on_top(/turf/open/floor/plating, flags = CHANGETURF_INHERIT_AIR)
		tile = locate(first[1], first[2], first[3])
		placed_type = tile.type
		tile.ScrapeAway(flags = CHANGETURF_INHERIT_AIR)
	tile = locate(first[1], first[2], first[3])
	neighbor = locate(second[1], second[2], second[3])
	// place_on_top saves an open turf itself and a closed turf's existing
	// baseturfs. Both can be scraped, but only an open turf must be restored.
	if(placed_type == before || tile.type == placed_type || neighbor.type == neighbor_before)
		throw EXCEPTION("Edit receipt at [first[1]],[first[2]],[first[3]]: [before] to [placed_type] to [tile.type]; neighbor [neighbor_before] to [neighbor.type]")
	abandon_mark("edited", list("z" = center.z, "x" = tile.x, "y" = tile.y,
		"before" = "[before]", "placed" = "[placed_type]", "after_scrape" = "[tile.type]", "remaining_change" = "[neighbor.type]"))
	return center

/datum/controller/subsystem/rustdream_bench/proc/abandon_disconnect(session, list/expected)
	rustg_file_write(json_encode(expected), "[out_dir]/disconnect-[session].json")
	var/end = world.time + 2 MINUTES
	while(length(GLOB.clients) && world.time < end)
		sleep(world.tick_lag)
	if(length(GLOB.clients))
		throw EXCEPTION("Guest session [session] did not disconnect")
	abandon_mark("disconnected", list("session" = session))

/datum/controller/subsystem/rustdream_bench/proc/abandon_course(list/job, list/report, variant, session_offset = 0)
	var/list/plan = rd_abandon_plan(variant)
	if(!plan)
		throw EXCEPTION("Unknown replay_variant [variant]")
	var/plain = !plan["stacks"]
	var/canonical = plan["stacks"] == 2
	var/connect = plan["sessions"] > 0
	var/seconds = job["replay_hold_seconds"]
	if(isnull(seconds))
		seconds = plain ? 2700 : (canonical ? 3600 : 90)
	if(!isnum(seconds) || seconds < 1 || seconds > 21600)
		throw EXCEPTION("Invalid replay_hold_seconds")
	var/short_delay = job["replay_abandon_seconds"]
	if(!isnull(short_delay) && (!isnum(short_delay) || short_delay < 1 || short_delay > 900 || plain))
		throw EXCEPTION("Invalid replay_abandon_seconds")
	report["variant"] = variant
	report["post_leave_min_seconds"] = seconds
	report["timer_override_seconds"] = short_delay
	report["observer_sessions"] = 0
	report["session_offset"] = session_offset
	report["edits"] = 0
	report["full_stacks"] = 0
	report["recipe_enabled"] = CONFIG_GET(flag/rustdream_recipe_planets)
	report["checked_unload_enabled"] = CONFIG_GET(flag/rustdream_checked_unload)
	abandon_mark("round", report)
	var/list/waiting = list()
	var/list/stacks = list()
	var/natural_owner = canonical && isnull(short_delay)
	var/mycelial_begin_ms
	var/client/player
	if(natural_owner)
		// Login was 27s before the first Mycelial allocation.
		abandon_wait_until(873000)
	if(connect)
		player = abandon_connect(session_offset + 1)
		report["observer_sessions"]++
	if(canonical)
		// The last planet to unload in the saved round was a shared Mycelial
		// resident, distinct from the two whole-level admin creations.
		if(natural_owner)
			abandon_wait_until(900000)
		var/obj/structure/overmap/planet/mycelial
		for(var/obj/structure/overmap/planet/mycelial_abyss/contact in GLOB.overmap_planets)
			if(contact.zone_band == ZONE_RED && !contact.loaded && !contact.loading)
				mycelial = contact
				if(contact.designation == "IV")
					break
		if(!mycelial)
			mycelial = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/mycelial_abyss, 4, ZONE_RED)
		mycelial_begin_ms = rustg_time_milliseconds("planet_abandon")
		abandon_build(mycelial, player.mob, FALSE)
		waiting += mycelial
		if(natural_owner)
			abandon_wait_until(mycelial_begin_ms + 69000)
		var/obj/structure/overmap/planet/lava = find_or_spawn_planet("lava")
		abandon_build(lava, player.mob, FALSE)
		waiting += lava
	var/sessions = max(1, plan["sessions"])
	var/guest_key = player?.ckey
	for(var/s = 1 to sessions)
		var/session = session_offset + s
		if(connect && s > 1)
			if(natural_owner && s == 2)
				abandon_wait_until(mycelial_begin_ms + 273000)
			player = abandon_connect(session)
			report["observer_sessions"]++
			if(player.ckey != guest_key)
				throw EXCEPTION("Reconnect changed guest identity")
		var/list/expected = list()
		var/turf/leave_at
		if(!plain && (s == 1 || (canonical && s == 3)))
			// Same contact placement and Build Now path as spawn_stacked_planet.
			if(natural_owner)
				abandon_wait_until(mycelial_begin_ms + (s == 1 ? 91000 : 353000))
			var/obj/structure/overmap/planet/site = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/ice/deep/full, 1, ZONE_GREEN)
			abandon_build(site, player?.mob, TRUE)
			report["full_stacks"]++
			stacks += site
			waiting += site
		if(connect)
			leave_at = abandon_visit(player, stacks[length(stacks)], session, length(stacks), expected)
		if(plan["edit"] && s == 1)
			leave_at = abandon_edit(stacks[1], player)
			report["edits"]++
		if(connect)
			if(natural_owner)
				var/list/leave_offsets_ms = list(268000, 291000, 398000)
				abandon_wait_until(mycelial_begin_ms + leave_offsets_ms[s])
			// The unedited control leaves the planet before disconnect. The
			// edited replay drops the socket with the ghost still on a depth.
			if(variant == "seen")
				leave_at = abandon_leave_site(player, stacks[length(stacks)], "[session]-leave")
			else if(!abandon_jump(player, leave_at, "[session]-leave"))
				throw EXCEPTION("Guest failed to reach the final departure turf in session [session]")
			abandon_picture(player, "[session]-leave", expected, leave_at)
			player = null
			abandon_disconnect(session, expected)
	if(short_delay)
		for(var/obj/structure/overmap/planet/site as anything in waiting)
			if(!site.loaded)
				continue
			if(!site.despawn_timer_id)
				throw EXCEPTION("Expected an armed production timer for [site.name]")
			var/old_delay = site.get_interior_hold_remaining()
			site.cancel_despawn_timer()
			site.despawn_timer_id = addtimer(CALLBACK(site, TYPE_PROC_REF(/obj/structure/overmap/planet, attempt_despawn)), short_delay SECONDS, TIMER_STOPPABLE)
			abandon_mark("timer_shortened", list("name" = site.name, "previous_ds" = old_delay, "new_ds" = short_delay SECONDS))
	var/start_ms = rustg_time_milliseconds("planet_abandon")
	var/next_heartbeat = start_ms
	var/list/unloaded = list()
	while(TRUE)
		if(length(GLOB.clients))
			throw EXCEPTION("Unexpected client during the empty round")
		for(var/obj/structure/overmap/planet/site as anything in waiting.Copy())
			if(!site.loaded && !site.mapzone && !site.unloading)
				var/list/event = list("name" = site.name, "coord" = list(site.x, site.y), "type" = "[site.type]")
				unloaded += list(event)
				abandon_mark("unloaded", event)
				waiting -= site
		var/now = rustg_time_milliseconds("planet_abandon")
		if(now >= next_heartbeat)
			var/loaded = 0
			for(var/obj/structure/overmap/planet/site as anything in GLOB.overmap_planets)
				if(site.loaded)
					loaded++
			abandon_mark("empty_round", list("elapsed_ms" = now - start_ms, "awaiting_unloads" = length(waiting),
				"loaded_planets" = loaded, "overmap_fires" = SSovermap.times_fired))
			next_heartbeat = now + 30000
		if(now - start_ms >= seconds * 1000 && !length(waiting))
			if(report["observer_sessions"] != plan["sessions"] || report["edits"] != plan["edit"] || report["full_stacks"] != plan["stacks"] || length(unloaded) != plan["stacks"] + (canonical ? 2 : 0))
				throw EXCEPTION("Course counts do not match the selected variant")
			report["post_leave_observed_ms"] = now - start_ms
			report["unloaded"] = unloaded
			return
		sleep(2 SECONDS)

/datum/controller/subsystem/rustdream_bench/proc/abandon_observer_rebuild(list/job, list/report, session_offset = 0)
	var/seconds = job["replay_hold_seconds"]
	if(isnull(seconds))
		seconds = 5
	var/short_delay = job["replay_abandon_seconds"]
	if(isnull(short_delay))
		short_delay = 2
	report["variant"] = "observer_rebuild"
	report["post_leave_min_seconds"] = seconds
	report["timer_override_seconds"] = short_delay
	report["observer_sessions"] = 0
	report["session_offset"] = session_offset
	report["edits"] = 0
	report["full_stacks"] = 0
	report["recipe_enabled"] = CONFIG_GET(flag/rustdream_recipe_planets)
	report["checked_unload_enabled"] = CONFIG_GET(flag/rustdream_checked_unload)
	abandon_mark("round", report)

	var/session = session_offset + 1
	var/client/player = abandon_connect(session)
	report["observer_sessions"]++
	var/list/expected = list()
	var/list/unloaded = list()
	var/mob/eye/camera/cam_eye
	var/obj/item/crowbar/blocker_item
	var/mob/living/basic/lizard/space/blocker_mob
	var/rebuild_error
	try
		var/obj/structure/overmap/planet/site1 = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/ice/deep/full, 1, ZONE_GREEN)
		abandon_build(site1, player.mob, TRUE)
		report["full_stacks"]++
		var/list/first_z = site1.footprint.get_stack_z_values()
		report["first_z_values"] = first_z.Copy()
		var/rd_build_ref = site1.rd_build ? text_ref(site1.rd_build) : null

		// Wait for deferred ruins to finish and release rd_build, matching the playtest session.
		var/ruin_wait_start = world.time
		var/ruin_deadline = world.time + 90 SECONDS
		var/ruins_left = length(site1.rd_build?.pending_ruins)
		while(site1.rd_build && world.time < ruin_deadline)
			sleep(world.tick_lag)
			var/pending = length(site1.rd_build?.pending_ruins)
			if(pending < ruins_left)
				ruins_left = pending
				ruin_deadline = world.time + 90 SECONDS
		report["first_rd_build_cleared"] = !site1.rd_build
		report["ruin_wait_seconds"] = (world.time - ruin_wait_start) / (1 SECONDS)
		if(site1.rd_build)
			throw EXCEPTION("Deferred ruin setup stalled for 90 seconds, [ruins_left] placements remaining")

		// Record text refs (not WEAKREF, which returns null once QDELETED) for all committed
		// stack areas and planetary anomalies so we can inspect refcounts after teardown.
		var/list/area_refs = list()
		for(var/z in first_z)
			for(var/area/overmap_encounter/planetoid/region in SSmapping.areas_in_z["[z]"])
				area_refs |= text_ref(region)
		var/list/anomaly_refs = list()
		for(var/z in first_z)
			for(var/obj/effect/anomaly/anom in RD_CALL("rd_region_contents")(z, 1, 1, world.maxx, world.maxy))
				anomaly_refs |= text_ref(anom)
		report["first_area_count"] = length(area_refs)
		report["first_anomaly_count"] = length(anomaly_refs)

		// Visit every depth, then park BOTH the connected observer and a camera eye on depth 1 during teardown.
		abandon_visit(player, site1, session, 1, expected)
		var/datum/map_footprint/surface_deck = site1.footprint.footprint_for_depth(1)
		var/turf/parked = abandon_landing(surface_deck, site1, player, "[session]-park")
		abandon_picture(player, "[session]-park", expected, parked)
		var/list/obs_park_coord = list(player.mob.x, player.mob.y, player.mob.z)
		var/area/before_area = get_area(player.mob)
		var/before_area_type = "[before_area?.type]"
		before_area = null
		report["observer_before_teardown"] = list(
			"coord" = obs_park_coord.Copy(),
			"type" = "[player.mob.type]",
			"area" = before_area_type,
		)

		var/turf/eye_turf_target = locate(20, 20, first_z[1])
		cam_eye = new /mob/eye/camera(eye_turf_target)
		cam_eye.use_visibility = FALSE
		cam_eye.setLoc(eye_turf_target, force_update = TRUE)
		var/list/eye_park_coord = list(cam_eye.x, cam_eye.y, cam_eye.z)

		// Shorten the production abandonment timer and wait for teardown while observer and camera eye remain.
		if(!site1.despawn_timer_id)
			throw EXCEPTION("Expected an armed production timer for [site1.name]")
		site1.cancel_despawn_timer()
		site1.despawn_timer_id = addtimer(CALLBACK(site1, TYPE_PROC_REF(/obj/structure/overmap/planet, attempt_despawn)), short_delay SECONDS, TIMER_STOPPABLE)
		var/unload_wait_start = world.time
		var/unload_deadline = world.time + 90 SECONDS
		var/teardown_started = FALSE
		while((site1.loaded || site1.mapzone || site1.unloading) && world.time < unload_deadline)
			if(site1.unloading && !teardown_started)
				teardown_started = TRUE
				unload_deadline = max(unload_deadline, world.time + 180 SECONDS)
			sleep(5)
		report["first_unload_wait_seconds"] = (world.time - unload_wait_start) / (1 SECONDS)
		if(site1.loaded || site1.mapzone || site1.unloading)
			throw EXCEPTION("First stacked planet did not unload with observer and camera eye present")
		var/list/unload_event = list("name" = site1.name, "coord" = list(site1.x, site1.y), "type" = "[site1.type]")
		unloaded += list(unload_event)
		abandon_mark("unloaded", unload_event)

		// Wait past GC_FILTER_QUEUE (1s) and at least two SSgarbage fires (2s each), plus SSarea_contents drain.
		sleep(5 SECONDS)
		var/area_drain_deadline = world.time + 15 SECONDS
		while((length(SSarea_contents.currentrun) || length(SSarea_contents.marked_for_clearing)) && world.time < area_drain_deadline)
			sleep(2)
		var/turf/after_teardown_turf = get_turf(player.mob)
		var/area/after_teardown_area = get_area(player.mob)
		report["observer_after_teardown"] = list(
			"qdeleted" = !!QDELETED(player.mob),
			"client" = !!(player.mob?.client == player),
			"coord" = after_teardown_turf ? list(after_teardown_turf.x, after_teardown_turf.y, after_teardown_turf.z) : null,
			"area" = "[after_teardown_area?.type]",
		)
		var/turf/eye_after_td_turf = get_turf(cam_eye)
		var/area/eye_after_td_area = get_area(cam_eye)
		report["camera_eye_after_teardown"] = list(
			"qdeleted" = !!QDELETED(cam_eye),
			"coord" = eye_after_td_turf ? list(eye_after_td_turf.x, eye_after_td_turf.y, eye_after_td_turf.z) : null,
			"area" = "[eye_after_td_area?.type]",
		)
		abandon_mark("observer_after_teardown", report["observer_after_teardown"])

		var/list/check_queue_set = list()
		for(var/list/entry as anything in SSgarbage.queues[GC_QUEUE_CHECK])
			if(length(entry) >= GC_QUEUE_ITEM_REF && entry[GC_QUEUE_ITEM_REF])
				check_queue_set[text_ref(entry[GC_QUEUE_ITEM_REF])] = TRUE

		if(rd_build_ref)
			var/datum/plan_check = locate(rd_build_ref)
			var/same_plan = istype(plan_check, /datum/rd_planet_plan)
			var/plan_rc = same_plan ? refcount(plan_check) : 0
			var/plan_qdel = same_plan ? !!QDELETED(plan_check) : TRUE
			var/plan_type = same_plan ? "[plan_check.type]" : null
			plan_check = null
			report["rd_build_gc"] = list(
				"resolved" = same_plan,
				"type" = plan_type,
				"qdeleted" = plan_qdel,
				"refcount" = plan_rc,
				"in_check_queue" = same_plan && !!check_queue_set[rd_build_ref],
			)

		var/list/anomaly_gc = list()
		var/leaked_anomalies = 0
		for(var/anom_ref in anomaly_refs)
			var/obj/effect/anomaly/anom = locate(anom_ref)
			if(!istype(anom))
				anom = null
				anomaly_gc += list(list("resolved" = FALSE))
				continue
			var/has_area = !isnull(anom.impact_area)
			var/filter_len = length(anom.filters)
			var/anom_rc = refcount(anom)
			var/anom_qdel = !!QDELETED(anom)
			var/anom_type = "[anom.type]"
			anom = null
			anomaly_gc += list(list("resolved" = TRUE, "type" = anom_type, "qdeleted" = anom_qdel, "refcount" = anom_rc, "has_impact_area" = has_area, "filters" = filter_len))
			if(!anom_qdel || has_area)
				leaked_anomalies++
		report["anomaly_gc"] = anomaly_gc
		report["leaked_anomalies"] = leaked_anomalies

		var/list/area_refcounts = list()
		var/leaked_areas = 0
		for(var/area_ref in area_refs)
			var/area/overmap_encounter/planetoid/region = locate(area_ref)
			if(!istype(region))
				region = null
				area_refcounts += list(list("resolved" = FALSE))
				continue
			var/rc = refcount(region)
			var/qdel_state = !!QDELETED(region)
			var/region_type = "[region.type]"
			var/in_check = !!check_queue_set[area_ref]
			var/datum/qdel_item/qitem = SSgarbage.items[region.type]
			var/gc_failures = qitem ? qitem.failures : 0
			region = null
			area_refcounts += list(list("resolved" = TRUE, "type" = region_type, "qdeleted" = qdel_state, "refcount" = rc, "in_check_queue" = in_check, "gc_failures" = gc_failures))
			if(!qdel_state || in_check || gc_failures || rc > 2)
				leaked_areas++
		report["area_refcounts"] = area_refcounts
		report["leaked_areas"] = leaked_areas
		abandon_mark("area_refcounts", list("leaked" = leaked_areas, "areas" = area_refcounts))

		// Rebuild a second stacked planet into the SAME slot while BOTH observer and camera eye remain on z5.
		var/obj/structure/overmap/planet/site2 = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/ice/deep/full, 1, ZONE_GREEN)
		abandon_mark("rebuild_begin", list("name" = site2.name, "type" = "[site2.type]"))
		var/load_err = site2.load_level(player.mob)
		report["second_load_error"] = load_err
		if(load_err || !site2.loaded || !site2.footprint || !site2.reserve_dock)
			rebuild_error = "Second stacked planet build failed: [load_err]"
			abandon_mark("rebuild_failed", list("error" = rebuild_error))
		else
			report["full_stacks"]++
			var/list/second_z = site2.footprint.get_stack_z_values()
			report["second_z_values"] = second_z.Copy()
			report["reused_same_slot"] = compare_list(first_z, second_z)
			var/turf/after_rebuild_turf = get_turf(player.mob)
			var/area/after_rebuild_area = get_area(player.mob)
			var/turf/eye_turf = get_turf(player.eye)
			var/obs_hits = 0
			if(after_rebuild_turf)
				for(var/atom/movable/item as anything in after_rebuild_turf.contents)
					if(item == player.mob)
						obs_hits++
			report["observer_after_rebuild"] = list(
				"qdeleted" = !!QDELETED(player.mob),
				"client" = !!(player.mob?.client == player),
				"coord" = after_rebuild_turf ? list(after_rebuild_turf.x, after_rebuild_turf.y, after_rebuild_turf.z) : null,
				"same_coord" = after_rebuild_turf && compare_list(obs_park_coord, list(after_rebuild_turf.x, after_rebuild_turf.y, after_rebuild_turf.z)),
				"turf_type" = "[after_rebuild_turf?.type]",
				"area" = "[after_rebuild_area?.type]",
				"contents_hits" = obs_hits,
				"eye" = eye_turf ? list(eye_turf.x, eye_turf.y, eye_turf.z) : null,
			)
			var/turf/cam_after_turf = get_turf(cam_eye)
			var/area/cam_after_area = get_area(cam_eye)
			var/cam_hits = 0
			if(cam_after_turf)
				for(var/atom/movable/item as anything in cam_after_turf.contents)
					if(item == cam_eye)
						cam_hits++
			report["camera_eye_after_rebuild"] = list(
				"qdeleted" = !!QDELETED(cam_eye),
				"coord" = cam_after_turf ? list(cam_after_turf.x, cam_after_turf.y, cam_after_turf.z) : null,
				"same_coord" = cam_after_turf && compare_list(eye_park_coord, list(cam_after_turf.x, cam_after_turf.y, cam_after_turf.z)),
				"turf_type" = "[cam_after_turf?.type]",
				"area" = "[cam_after_area?.type]",
				"contents_hits" = cam_hits,
			)
			abandon_mark("rebuilt", list("second_z" = second_z, "reused_same_slot" = report["reused_same_slot"], "observer" = report["observer_after_rebuild"], "camera_eye" = report["camera_eye_after_rebuild"]))
			if(!after_rebuild_turf || QDELETED(player.mob) || player.mob.client != player || obs_hits != 1 || !report["observer_after_rebuild"]["same_coord"] || !istype(after_rebuild_area, /area/overmap_encounter/planetoid))
				rebuild_error = "Observer invalid after rebuild: [json_encode(report["observer_after_rebuild"])]"
			else if(!cam_after_turf || QDELETED(cam_eye) || cam_hits != 1 || !report["camera_eye_after_rebuild"]["same_coord"] || !istype(cam_after_area, /area/overmap_encounter/planetoid))
				rebuild_error = "Camera eye invalid after rebuild: [json_encode(report["camera_eye_after_rebuild"])]"
			else if(!report["reused_same_slot"])
				rebuild_error = "Rebuild allocated new slot [json_encode(second_z)] instead of reusing [json_encode(first_z)]"
			else if(leaked_areas)
				rebuild_error = "[leaked_areas] torn-down stack area(s) still held after teardown"
			else if(leaked_anomalies)
				rebuild_error = "[leaked_anomalies] torn-down anomaly(s) retained impact_area"
			else if(report["rd_build_gc"]?["in_check_queue"])
				rebuild_error = "rd_build failed GC_QUEUE_FILTER and entered GC_QUEUE_CHECK"
			else
				abandon_picture(player, "[session]-rebuilt", expected, after_rebuild_turf)

				// Tear down stack 2, then verify real physical blockers still refuse builds and populate the admin refusal message.
				QDEL_NULL(cam_eye)
				if(!site2.unload_level())
					throw EXCEPTION("Could not unload second stacked planet")
				var/list/unload2_event = list("name" = site2.name, "coord" = list(site2.x, site2.y), "type" = "[site2.type]")
				unloaded += list(unload2_event)
				abandon_mark("unloaded", unload2_event)

				var/turf/item_tile = locate(10, 10, first_z[1])
				blocker_item = new /obj/item/crowbar(item_tile)
				var/obj/structure/overmap/planet/site3 = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/ice/deep/full, 1, ZONE_GREEN)
				var/item_err = site3.load_level(player.mob)
				var/item_admin_msg = site3.rd_admin_load_failure_message(item_err)
				report["item_blocker_check"] = list(
					"crew_error" = item_err,
					"loaded" = !!site3.loaded,
					"refusal_detail" = site3.rd_last_refusal_detail,
					"admin_message" = item_admin_msg,
				)
				QDEL_NULL(blocker_item)

				var/turf/mob_tile = locate(12, 12, first_z[1])
				blocker_mob = new /mob/living/basic/lizard/space(mob_tile)
				QDEL_NULL(blocker_mob.ai_controller)
				var/obj/structure/overmap/planet/site4 = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/ice/deep/full, 1, ZONE_GREEN)
				var/mob_err = site4.load_level(player.mob)
				var/mob_admin_msg = site4.rd_admin_load_failure_message(mob_err)
				report["living_blocker_check"] = list(
					"crew_error" = mob_err,
					"loaded" = !!site4.loaded,
					"refusal_detail" = site4.rd_last_refusal_detail,
					"admin_message" = mob_admin_msg,
				)
				QDEL_NULL(blocker_mob)
				abandon_mark("blocker_checks", list("item" = report["item_blocker_check"], "living" = report["living_blocker_check"]))

				if(site3.loaded || item_err != "No charting capacity free - try again shortly." || !findtext(item_admin_msg, "/obj/item/crowbar") || !findtext(item_admin_msg, "(10,10,[first_z[1]])"))
					rebuild_error = "Physical item blocker check failed: [json_encode(report["item_blocker_check"])]"
				else if(site4.loaded || mob_err != "No charting capacity free - try again shortly." || !findtext(mob_admin_msg, "/mob/living/basic/lizard/space") || !findtext(mob_admin_msg, "(12,12,[first_z[1]])"))
					rebuild_error = "Living mob blocker check failed: [json_encode(report["living_blocker_check"])]"
	catch(var/exception/error)
		rebuild_error = "[error.name] [error.desc] ([error.file]:[error.line])"
	QDEL_NULL(cam_eye)
	QDEL_NULL(blocker_item)
	QDEL_NULL(blocker_mob)
	player = null
	abandon_disconnect(session, expected)
	var/hold_start = rustg_time_milliseconds("planet_abandon")
	sleep(seconds SECONDS)
	report["post_leave_observed_ms"] = rustg_time_milliseconds("planet_abandon") - hold_start
	report["unloaded"] = unloaded
	if(rebuild_error)
		throw EXCEPTION(rebuild_error)

/datum/controller/subsystem/rustdream_bench/proc/run_planet_abandon()
	rustg_time_reset("planet_abandon")
	var/list/report = list("mode" = mode, "subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()),
		"log_directory" = GLOB.log_directory, "native_lighting" = !!SSlighting.rd_native, "ruin_builder" = !!rd_ruin_builder_enabled())
	if(rd_ruin_builder_enabled() && !wp264_cold_builder)
		report["builder_warm_info"] = wp264_wait_builder_warm(list("ice_deep_full"), ZONE_GREEN)
	try
		var/list/job = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
		var/variant = job["replay_variant"] || "owner"
		if(variant == "unseen_pair" || variant == "connected_pair")
			report["variant"] = variant
			var/list/courses = list()
			report["courses"] = courses
			var/list/controls = variant == "unseen_pair" ? list("unseen", "unseen_edited") : list("owner", "seen")
			var/session_offset = 0
			for(var/control in controls)
				var/list/course = list("variant" = control)
				courses += list(course)
				abandon_course(job, course, control, session_offset)
				session_offset += course["observer_sessions"]
				course["passed"] = TRUE
				abandon_mark("course_finished", course)
		else if(variant == "observer_rebuild")
			abandon_observer_rebuild(job, report)
		else
			abandon_course(job, report, variant)
	catch(var/exception/error)
		report["error"] = "[error.name] [error.desc] ([error.file]:[error.line])"
	report["passed"] = !report["error"]
	if(rd_ruin_builder_enabled() && rd_has("handover", 4))
		report["builder_stats"] = RD_CALL("rd_ho_pool_stats")()
	abandon_mark("finished", report)
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()
