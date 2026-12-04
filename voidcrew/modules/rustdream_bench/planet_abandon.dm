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
	var/rebuild_error
	try
		var/obj/structure/overmap/planet/site1 = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/ice/deep/full, 1, ZONE_GREEN)
		abandon_build(site1, player.mob, TRUE)
		report["full_stacks"]++
		var/list/first_z = site1.footprint.get_stack_z_values()
		report["first_z_values"] = first_z.Copy()

		// Wait for deferred ruins to finish and release rd_build, matching the playtest session.
		var/ruin_deadline = world.time + 90 SECONDS
		while(site1.rd_build && world.time < ruin_deadline)
			sleep(world.tick_lag)
		report["first_rd_build_cleared"] = !site1.rd_build

		// Record weakrefs to the committed stack areas so checking refcount() holds no extra ref.
		var/list/area_weakrefs = list()
		for(var/z in first_z)
			for(var/area/overmap_encounter/planetoid/region in SSmapping.areas_in_z["[z]"])
				area_weakrefs |= WEAKREF(region)

		// Visit every depth, then park the connected observer on depth 1 (surface) during teardown.
		abandon_visit(player, site1, session, 1, expected)
		var/datum/map_footprint/surface_deck = site1.footprint.footprint_for_depth(1)
		var/turf/parked = abandon_landing(surface_deck, site1, player, "[session]-park")
		abandon_picture(player, "[session]-park", expected, parked)
		var/area/before_area = get_area(player.mob)
		report["observer_before_teardown"] = list(
			"coord" = list(player.mob.x, player.mob.y, player.mob.z),
			"type" = "[player.mob.type]",
			"area" = "[before_area?.type]",
		)

		// Shorten the production abandonment timer and wait for teardown while the observer stays connected.
		if(!site1.despawn_timer_id)
			throw EXCEPTION("Expected an armed production timer for [site1.name]")
		site1.cancel_despawn_timer()
		site1.despawn_timer_id = addtimer(CALLBACK(site1, TYPE_PROC_REF(/obj/structure/overmap/planet, attempt_despawn)), short_delay SECONDS, TIMER_STOPPABLE)
		var/unload_deadline = world.time + 90 SECONDS
		while((site1.loaded || site1.mapzone || site1.unloading) && world.time < unload_deadline)
			sleep(5)
		if(site1.loaded || site1.mapzone || site1.unloading)
			throw EXCEPTION("First stacked planet did not unload with observer present")
		var/list/unload_event = list("name" = site1.name, "coord" = list(site1.x, site1.y), "type" = "[site1.type]")
		unloaded += list(unload_event)
		abandon_mark("unloaded", unload_event)

		// Let 0-tick timers and SSarea_contents settle before inspecting observer and area refcounts.
		sleep(2 SECONDS)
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
		abandon_mark("observer_after_teardown", report["observer_after_teardown"])

		var/list/area_refcounts = list()
		var/leaked_areas = 0
		for(var/datum/weakref/wref as anything in area_weakrefs)
			var/area/region = wref.resolve()
			if(!region)
				area_refcounts += list(list("resolved" = FALSE))
				continue
			var/rc = refcount(region)
			var/qdel_state = !!QDELETED(region)
			var/region_type = "[region.type]"
			region = null
			area_refcounts += list(list("resolved" = TRUE, "type" = region_type, "qdeleted" = qdel_state, "refcount" = rc))
			if(!qdel_state || rc > 2)
				leaked_areas++
		report["area_refcounts"] = area_refcounts
		report["leaked_areas"] = leaked_areas
		abandon_mark("area_refcounts", list("leaked" = leaked_areas, "areas" = area_refcounts))

		// Attempt to build a second stacked planet into the same slot while the observer is still connected.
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
			report["observer_after_rebuild"] = list(
				"qdeleted" = !!QDELETED(player.mob),
				"client" = !!(player.mob?.client == player),
				"coord" = after_rebuild_turf ? list(after_rebuild_turf.x, after_rebuild_turf.y, after_rebuild_turf.z) : null,
				"turf_type" = "[after_rebuild_turf?.type]",
				"area" = "[after_rebuild_area?.type]",
				"eye" = eye_turf ? list(eye_turf.x, eye_turf.y, eye_turf.z) : null,
			)
			abandon_mark("rebuilt", list("second_z" = second_z, "reused_same_slot" = report["reused_same_slot"], "observer" = report["observer_after_rebuild"]))
			if(!after_rebuild_turf || QDELETED(player.mob) || player.mob.client != player)
				rebuild_error = "Observer invalid after rebuild"
			else if(!report["reused_same_slot"])
				rebuild_error = "Rebuild allocated new slot [json_encode(second_z)] instead of reusing [json_encode(first_z)]"
			else
				abandon_picture(player, "[session]-rebuilt", expected, after_rebuild_turf)
				if(leaked_areas)
					rebuild_error = "[leaked_areas] torn-down stack area(s) still held after teardown"
	catch(var/exception/error)
		rebuild_error = "[error.name] [error.desc] ([error.file]:[error.line])"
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
		"log_directory" = GLOB.log_directory)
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
	abandon_mark("finished", report)
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()
