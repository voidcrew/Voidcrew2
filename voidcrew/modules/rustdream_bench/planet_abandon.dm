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

/datum/controller/subsystem/rustdream_bench/proc/abandon_picture(client/player, label, list/expected)
	sleep(3 * world.tick_lag)
	var/turf/eye = get_turf(player.eye)
	if(!eye)
		throw EXCEPTION("Observer camera missing at [label]")
	var/list/row = list("marker" = label, "eye" = list(eye.x, eye.y, eye.z))
	expected += list(row)
	abandon_mark("camera", row)
	player << output("RD_PICTURE [label]", "rdpicture")
	sleep(2 * world.tick_lag)

/datum/controller/subsystem/rustdream_bench/proc/abandon_visit(client/player, obj/structure/overmap/planet/site, session, index, list/expected)
	for(var/datum/map_footprint/deck as anything in site.footprint.get_stack_footprints())
		var/turf/target = deck.get_center_turf()
		player.mob.forceMove(target)
		player.mob.reset_perspective(null)
		if(get_turf(player.eye) != target)
			throw EXCEPTION("Observer did not arrive on z[deck.z_value]")
		abandon_picture(player, "[session]-[index]-z[deck.z_value]", expected)

/datum/controller/subsystem/rustdream_bench/proc/abandon_edit(obj/structure/overmap/planet/site, client/player)
	var/datum/map_footprint/deck = site.footprint.footprint_for_depth(2)
	var/turf/center = deck.get_center_turf()
	var/turf/tile = locate(center.x + 1, center.y, center.z)
	var/turf/neighbor = locate(center.x + 2, center.y, center.z)
	var/before = tile.type
	var/neighbor_before = neighbor.type
	var/placed_type
	if(player)
		player.mob.forceMove(center)
		player.mob.reset_perspective(null)
		togglebuildmode(player.mob)
		var/datum/buildmode/builder = player.click_intercept
		if(!istype(builder))
			throw EXCEPTION("Build mode did not start")
		builder.InterceptClickOn(player.mob, "left=1", tile)
		builder.InterceptClickOn(player.mob, "left=1", neighbor)
		if(tile.type == before || neighbor.type == neighbor_before)
			throw EXCEPTION("Build mode did not replace both turfs")
		placed_type = tile.type
		builder.InterceptClickOn(player.mob, "right=1", tile)
		togglebuildmode(player.mob)
	else
		// Exercise the identical mutations without ever sending the area to a link.
		tile.place_on_top(/turf/open/floor/plating, flags = CHANGETURF_INHERIT_AIR)
		neighbor.place_on_top(/turf/open/floor/plating, flags = CHANGETURF_INHERIT_AIR)
		placed_type = tile.type
		tile.ScrapeAway(flags = CHANGETURF_INHERIT_AIR)
	// place_on_top saves an open turf itself and a closed turf's existing
	// baseturfs. Both can be scraped, but only an open turf must be restored.
	if(placed_type == before || tile.type == placed_type || (ispath(before, /turf/open) && tile.type != before) || neighbor.type == neighbor_before)
		throw EXCEPTION("Unexpected edited turf types after placing and scraping")
	abandon_mark("edited", list("z" = center.z, "x" = tile.x, "y" = tile.y,
		"before" = "[before]", "placed" = "[placed_type]", "after_scrape" = "[tile.type]", "remaining_change" = "[neighbor.type]"))

/datum/controller/subsystem/rustdream_bench/proc/abandon_disconnect(session, list/expected)
	rustg_file_write(json_encode(expected), "[out_dir]/disconnect-[session].json")
	var/end = world.time + 2 MINUTES
	while(length(GLOB.clients) && world.time < end)
		sleep(world.tick_lag)
	if(length(GLOB.clients))
		throw EXCEPTION("Guest session [session] did not disconnect")
	abandon_mark("disconnected", list("session" = session))

/datum/controller/subsystem/rustdream_bench/proc/abandon_course(list/job, list/report, variant)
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
		player = abandon_connect(1)
		report["observer_sessions"]++
	var/turf/home = player ? get_turf(player.mob) : null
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
		if(connect && s > 1)
			if(natural_owner && s == 2)
				abandon_wait_until(mycelial_begin_ms + 273000)
			player = abandon_connect(s)
			report["observer_sessions"]++
			if(player.ckey != guest_key)
				throw EXCEPTION("Reconnect changed guest identity")
		var/list/expected = list()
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
			abandon_visit(player, stacks[length(stacks)], s, length(stacks), expected)
		if(plan["edit"] && s == 1)
			abandon_edit(stacks[1], player)
			report["edits"]++
		if(connect)
			if(natural_owner)
				var/list/leave_offsets_ms = list(268000, 291000, 398000)
				abandon_wait_until(mycelial_begin_ms + leave_offsets_ms[s])
			// The unedited control leaves the planet before disconnect. The
			// edited replay drops the socket with the ghost still on a depth.
			if(variant == "seen")
				player.mob.forceMove(home)
				player.mob.reset_perspective(null)
			abandon_picture(player, "[s]-leave", expected)
			player = null
			abandon_disconnect(s, expected)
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

/datum/controller/subsystem/rustdream_bench/proc/run_planet_abandon()
	rustg_time_reset("planet_abandon")
	var/list/report = list("mode" = mode, "subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()),
		"log_directory" = GLOB.log_directory)
	try
		var/list/job = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
		var/variant = job["replay_variant"] || "owner"
		if(variant == "unseen_pair")
			report["variant"] = variant
			var/list/courses = list()
			report["courses"] = courses
			for(var/control in list("unseen", "unseen_edited"))
				var/list/course = list("variant" = control)
				courses += list(course)
				abandon_course(job, course, control)
				course["passed"] = TRUE
				abandon_mark("course_finished", course)
		else
			abandon_course(job, report, variant)
	catch(var/exception/error)
		report["error"] = "[error.name] [error.desc] ([error.file]:[error.line])"
	report["passed"] = !report["error"]
	abandon_mark("finished", report)
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()
