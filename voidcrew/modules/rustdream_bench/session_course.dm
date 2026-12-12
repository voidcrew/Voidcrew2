#ifdef RUSTDREAM_BENCH
/**
 * Scripted play session (job config "session_course", mode "connected_round"): one hull, one player, and
 * nothing happens until the player's script asks for it. The engine's `tools/vc/client_diff.py` plays the same
 * script against stock DreamDaemon and against RustDream and compares what each server sent the player.
 *
 * The script asks for a step with a topic, "?rdsession=<step>". The step is answered with a mark, an output()
 * to the control "rdmark" reading "RD_MARK <step> <world.time>", which the load client waits for
 * (`wait-mark <step>`). So the script runs at the pace each server allows, and the marks sit in the client's
 * frame record at the place the step finished. A step that fails ends the round with its reason in
 * summary.json. Steps that start something long (a survey, a landing, a launch) answer at once and send a
 * second mark when the thing is done: "charted", "landed", "aloft".
 *
 * The steps only put the player where a player would walk to, and fly the hull the way the helm would: every
 * frame the client receives still comes from the game's ordinary code.
 */
/datum/controller/subsystem/rustdream_bench
	var/session_course = FALSE
	var/session_planet = "lava"
	var/list/session_residents
	var/external_client = FALSE
	var/external_end_after_return_sec = 0
	var/obj/structure/overmap/ship/session_ship
	var/obj/structure/overmap/planet/session_site
	var/session_ended = FALSE
	var/session_error
	/// The step being carried out and when it began (wall milliseconds on the "load_window" clock)
	var/session_busy
	var/session_busy_since = 0
	var/list/session_steps
	/// The last client object greeted in the player's slot, to tell a return from the first visit
	var/client/session_seen
	var/obj/item/session_item
	var/mob/living/carbon/human/session_home_body
	var/mob/living/carbon/human/session_guest
	var/obj/item/clothing/head/utility/hardhat/session_hat
	var/obj/item/wrench/session_wrench
	var/obj/structure/ladder/session_ladder

/// One hull and optional residents: nothing moves that the script did not ask for
/datum/controller/subsystem/rustdream_bench/proc/session_prepare_round(list/report)
	var/obj/structure/overmap/ship/phalanx = SSovermap.initial_ship
	if(!findtext(phalanx?.name, "Phalanx"))
		phalanx = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/phalanx)
	rand_seed(base_seed)
	schedule_ships = list(phalanx)
	report["ships"] = list(phalanx.name)
	report["residents"] = list()
	var/list/residents = list()
	if(islist(session_residents) && length(session_residents))
		for(var/key in session_residents)
			var/seed = base_seed + 1 + length(residents)
			var/obj/structure/overmap/planet/site = busy_contact(key, seed)
			site.preserve_level = TRUE
			rand_seed(seed)
			if(site.load_level() || !site.loaded)
				throw EXCEPTION("Session resident [key] could not load")
			residents += site
			var/list/resident = list("key" = key, "seed" = seed, "slot" = site.footprint.slot_index, "z" = site.footprint.z_value, "levels" = site.footprint.get_stack_z_values())
			report["residents"] += list(resident)
			busy_mark("session_resident", resident)
	return list(phalanx, null, residents)

/datum/controller/subsystem/rustdream_bench/proc/session_player()
	for(var/client/player as anything in GLOB.clients)
		if(player?.rd_load_slot == 1)
			return player

/datum/controller/subsystem/rustdream_bench/proc/session_mark(label, list/detail)
	busy_mark("session_[label]", detail)
	session_steps += list(list("step" = label, "wt" = world.time, "ms" = rustg_time_milliseconds("load_window")))
	var/client/player = session_player()
	if(player)
		player << output("RD_MARK [label] [world.time]", "rdmark")

/datum/controller/subsystem/rustdream_bench/proc/session_fail(step, reason)
	if(!session_error)
		session_error = "Session step [step] failed: [reason]"
	session_mark("[step]_failed", list("reason" = "[reason]"))

/datum/controller/subsystem/rustdream_bench/proc/session_run(list/report, obj/structure/overmap/ship/phalanx)
	report["complete"] = FALSE
	report["session_course"] = TRUE
	report["expected_players"] = load_players
	report["requested_seconds"] = load_seconds
	if(load_players != 1)
		throw EXCEPTION("The session course takes one player")
	load_actions = list()
	load_movers = list()
	load_camps = list()
	load_ground_counts = list("ice" = list("native" = 0, "fallback" = 0), "lava" = list("native" = 0, "fallback" = 0))
	if(!load_ground_counts[session_planet])
		load_ground_counts[session_planet] = list("native" = 0, "fallback" = 0)
	session_steps = list()
	report["steps"] = session_steps
	report["session_planet"] = session_planet
	session_ship = phalanx
	flight_ship = phalanx
	session_site = busy_contact(session_planet, base_seed + 4)
	if(!session_site)
		throw EXCEPTION("Missing cold [session_planet] contact")
	RegisterSignal(session_site, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(busy_ready))
	rand_seed(base_seed)
	rustg_time_reset("load_window")
	rustg_file_write("ready", "[out_dir]/load_ready.txt")
	busy_mark("load_ready")
	var/limit_ms = load_seconds * 1000
	var/returned_at_ms = 0
	while(!session_ended)
		sleep(world.tick_lag)
		var/client/player = session_player()
		if(player && player != session_seen && player.fully_created)
			session_seen = player
			var/is_return = !isnewplayer(player.mob)
			session_mark(is_return ? "returned" : "lobby", list("mob" = "[player.mob?.type]", "seated" = player.rd_load_seated))
			if(is_return && external_end_after_return_sec > 0 && !returned_at_ms)
				returned_at_ms = rustg_time_milliseconds("load_window")
		if(returned_at_ms && external_end_after_return_sec > 0)
			if(rustg_time_milliseconds("load_window") - returned_at_ms >= external_end_after_return_sec * 1000)
				session_mark("auto_end")
				session_ended = TRUE
				break
		if(session_error)
			throw EXCEPTION(session_error)
		var/elapsed = rustg_time_milliseconds("load_window")
		var/step_limit = (session_busy == "wp264_setup") ? 300000 : 60000
		if(session_busy && elapsed - session_busy_since > step_limit)
			throw EXCEPTION("Session step [session_busy] did not answer within [step_limit / 1000] s")
		if(elapsed > limit_ms)
			throw EXCEPTION("The session script did not reach its end within [load_seconds] s (last step [length(session_steps) ? session_steps[length(session_steps)]["step"] : "none"])")
	connected_active = FALSE
	report["complete"] = TRUE
	report["elapsed_ms"] = rustg_time_milliseconds("load_window")
	report["actions"] = load_actions
	report["moves_by_slot"] = load_movers
	report["ground_installations"] = load_ground_counts

/client/Topic(href, href_list, hsrc, hsrc_command)
	if(!rd_load_slot || !href_list["rdsession"] || !SSrustdream_bench?.session_course)
		return ..()
	if(usr != mob)
		return
	SSrustdream_bench.session_step(src, href_list["rdsession"])

/client/verb/rd_session_step(step as text)
	set name = "rdsession"
	set hidden = TRUE
	if(!rd_load_slot)
		return
	if(SSrustdream_bench?.session_course)
		SSrustdream_bench.session_step(src, step)
	else if(SSrustdream_bench?.mode == "target_goal" && SSrustdream_bench.tg_real_client && rd_load_slot == SSrustdream_bench.load_players + 1)
		SSrustdream_bench.tg_real_step(src, step)

/datum/controller/subsystem/rustdream_bench/proc/session_step(client/player, step)
	set waitfor = FALSE
	if(session_ended)
		return
	if(session_busy)
		session_fail(step, "step [session_busy] is still running")
		return
	session_busy = step
	session_busy_since = rustg_time_milliseconds("load_window")
	// No try here: a runtime under a try abandons the whole call, where the game would only log it.
	// A step that dies leaves session_busy set and the round ends on its 60 s limit.
	var/result = session_do(player, step)
	session_busy = null
	if(result == TRUE)
		session_mark(step)
	else
		session_fail(step, result)

/datum/controller/subsystem/rustdream_bench/proc/session_clear_floor(turf/tile, obj/docking_port/mobile/port)
	return isfloorturf(tile) && port.shuttle_areas[tile.loc] && !tile.is_blocked_turf(TRUE) && tile.return_air()?.return_pressure() > 60

/// The first floor tile of the hull, in the docking port's own order, with clear floor on all eight sides:
/// the same tile on both servers and before and after a flight, whatever berth the latejoin gave.
/datum/controller/subsystem/rustdream_bench/proc/session_walk_spot()
	var/obj/docking_port/mobile/port = session_ship.shuttle
	for(var/turf/tile as anything in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(!tile || !session_clear_floor(tile, port))
			continue
		var/clear = TRUE
		for(var/turf/beside as anything in RANGE_TURFS(1, tile))
			if(!session_clear_floor(beside, port))
				clear = FALSE
				break
		if(clear)
			return tile
	return null

/datum/controller/subsystem/rustdream_bench/proc/session_lane_tile(turf/tile, obj/docking_port/mobile/port)
	if(!tile || !session_clear_floor(tile, port))
		return FALSE
	if((locate(/obj/machinery/door) in tile) || (locate(/obj/structure/window) in tile) || (locate(/obj/structure/railing) in tile))
		return FALSE
	return TRUE

/// Longest clear east-west floor corridor in the hull, returning its west start tile
/datum/controller/subsystem/rustdream_bench/proc/session_walk_lane()
	var/obj/docking_port/mobile/port = session_ship.shuttle
	var/turf/best_start = null
	var/best_len = 0
	for(var/turf/tile as anything in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(!session_lane_tile(tile, port))
			continue
		var/turf/west = get_step(tile, WEST)
		if(west && session_lane_tile(west, port))
			continue
		var/run_len = 1
		var/turf/cur = get_step(tile, EAST)
		while(cur && run_len < 20 && session_lane_tile(cur, port))
			run_len++
			cur = get_step(cur, EAST)
		if(run_len > best_len)
			best_len = run_len
			best_start = tile
	if(best_len < 5)
		return null
	busy_mark("session_hallway_info", list("x" = best_start.x, "y" = best_start.y, "z" = best_start.z, "length" = best_len))
	return best_start

/// Stands the player at the hull's helm console, facing it, as a pilot would walk up to it
/datum/controller/subsystem/rustdream_bench/proc/session_helm_stand(mob/living/body)
	var/obj/docking_port/mobile/port = session_ship.shuttle
	for(var/turf/tile as anything in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(!tile || !port.shuttle_areas[tile.loc])
			continue
		for(var/obj/machinery/computer/helm/console in tile)
			if(console.viewer)
				continue
			for(var/direction in list(console.dir, SOUTH, NORTH, EAST, WEST))
				var/turf/stand = get_step(console, direction)
				if(!session_clear_floor(stand, port))
					continue
				body.forceMove(stand)
				body.setDir(get_dir(stand, console))
				return TRUE
	return "No helm console with clear floor beside it"

/datum/controller/subsystem/rustdream_bench/proc/session_clear_ground(turf/tile, obj/docking_port/mobile/port)
	return isopenturf(tile) && !islava(tile) && !ischasm(tile) && !isopenspaceturf(tile) && !port.shuttle_areas[tile.loc] && !tile.is_blocked_turf(TRUE)

/// Open ground beside the landed hull, clear on all eight sides, nearest ring first and in a fixed order
/datum/controller/subsystem/rustdream_bench/proc/session_ground_spot()
	var/obj/docking_port/mobile/port = session_ship.shuttle
	var/datum/map_footprint/ground = session_site.footprint
	if(!ground)
		return null
	var/list/corners = port.return_coords()
	var/low_x = min(corners[1], corners[3])
	var/high_x = max(corners[1], corners[3])
	var/low_y = min(corners[2], corners[4])
	var/high_y = max(corners[2], corners[4])
	for(var/reach in 2 to 8)
		for(var/x in (low_x - reach) to (high_x + reach))
			for(var/y in (low_y - reach) to (high_y + reach))
				if(x != low_x - reach && x != high_x + reach && y != low_y - reach && y != high_y + reach)
					continue
				var/turf/tile = locate(x, y, port.z)
				if(!tile || !ground.contains_turf(tile) || !session_clear_ground(tile, port))
					continue
				var/clear = TRUE
				for(var/turf/beside as anything in RANGE_TURFS(1, tile))
					if(!session_clear_ground(beside, port))
						clear = FALSE
						break
				if(clear)
					return tile
	return null

/// TRUE, or the reason the step could not be done
/datum/controller/subsystem/rustdream_bench/proc/session_do(client/player, step)
	var/mob/living/carbon/human/body = player.mob
	if(step == "join")
		if(!isnewplayer(player.mob))
			return "the player is not in the lobby"
		var/seated = connected_seat(player, list(session_ship))
		if(seated != TRUE)
			return seated
		body = player.mob
		var/turf/spot = session_walk_spot()
		if(!spot)
			return "no clear floor in the hull"
		body.forceMove(spot)
		body.setDir(SOUTH)
		connected_active = TRUE
		return TRUE
	if(!istype(body) || !player.rd_load_seated)
		return "the player has no body yet"
	if(findtext(step, "wp264_") == 1)
		return wp264_session_do(player, step)
	if(findtext(step, "visual_") == 1)
		return session_visual_step(player, step)
	switch(step)
		if("spot")
			var/turf/spot = session_walk_spot()
			if(!spot)
				return "no clear floor in the hull"
			body.forceMove(spot)
			body.setDir(SOUTH)
			return TRUE
		if("hallway")
			var/turf/lane = session_walk_lane()
			if(!lane)
				return "no clear east-west hallway in the hull"
			body.forceMove(lane)
			body.setDir(EAST)
			return TRUE
		if("fov_cues")
			// Sound cues behind a limited field of view: the player looks west from the west end of the
			// hallway, and everything the cues stand on lies behind them, under the dark of the cone.
			var/turf/lane = session_walk_lane()
			if(!lane)
				return "no clear east-west hallway in the hull"
			body.forceMove(lane)
			body.setDir(WEST)
			body.add_fov_trait("rdsession", FOV_90_DEGREES)
			session_follow_fov_cues(body, lane)
			return TRUE
		if("close_popups")
			GLOB.tutorial_checklist_hidden |= player.ckey
			var/datum/tgui/ui = SStgui.get_open_ui(body, GLOB.tutorial_checklist)
			ui?.close()
			return TRUE
		if("item")
			QDEL_NULL(session_item)
			for(var/direction in list(EAST, WEST, NORTH, SOUTH))
				var/turf/place = get_step(body, direction)
				if(isopenturf(place) && !place.is_blocked_turf(TRUE))
					session_item = new /obj/item/wrench(place)
					return TRUE
			return "no clear tile beside the player for an item"
		if("effects")
			// The game's own helpers for the animation targets a client is sent besides movable atoms:
			// the client itself (camera shake, colour flash), a filter and a turf.
			shake_camera(body, 1 SECONDS, 1)
			flash_color(body, flash_color = "#960000", flash_time = 2 SECONDS)
			var/atom/movable/target = session_item || body
			target.add_filter("rdsession", 1, gauss_blur_filter(0))
			target.transition_filter("rdsession", list("size" = 2), 1 SECONDS)
			addtimer(CALLBACK(target, TYPE_PROC_REF(/datum, remove_filter), "rdsession"), 2 SECONDS)
			var/turf/floor = get_step(body, NORTH)
			if(floor)
				animate(floor, color = "#ff8080", time = 0.5 SECONDS)
				animate(color = null, time = 0.5 SECONDS)
			return TRUE
		if("helm")
			return session_helm_stand(body)
		if("chart")
			if(session_site.loaded || session_site.loading)
				return "the contact is already charted"
			if(get_turf(session_ship) == get_turf(session_site))
				return "the hull is already over the contact"
			session_ship.request_site_load(session_site, null)
			session_follow_chart()
			return TRUE
		if("approach")
			if(!session_site.loaded)
				return "the contact is not charted"
			session_ship.forceMove(get_turf(session_site))
			session_ship.full_stop()
			return TRUE
		if("land")
			if(get_turf(session_ship) != get_turf(session_site))
				return "the hull is not over the contact"
			session_ship.overmap_object_act(null, session_site)
			session_follow_landing()
			return TRUE
		if("ground")
			if(session_ship.loc != session_site)
				return "the hull is not down"
			var/turf/ground = session_ground_spot()
			if(!ground)
				return "no clear ground beside the landed hull"
			body.forceMove(ground)
			body.setDir(SOUTH)
			return TRUE
		if("takeoff")
			if(session_ship.loc != session_site)
				return "the hull is not down"
			COOLDOWN_RESET(session_ship, undock_cooldown)
			var/refusal = session_ship.undock()
			if(refusal)
				return "[refusal]"
			session_follow_takeoff()
			return TRUE
		if("away")
			var/turf/away = SSovermap.get_unused_overmap_square()
			if(!away)
				return "no free overmap square"
			session_ship.forceMove(away)
			session_ship.full_stop()
			return TRUE
		if("world_info")
			busy_mark("session_world_info", list("maxx" = world.maxx, "maxy" = world.maxy, "maxz" = world.maxz,
				"x" = body.x, "y" = body.y, "z" = body.z, "orig_maxx" = SSmapping.rd_original_maxx, "orig_maxy" = SSmapping.rd_original_maxy))
			return TRUE
		if("end")
			session_ended = TRUE
			return TRUE
	return "unknown step"

/// Real-client inspection course. Both crews use ordinary membership and HUD registration.
/// A single stock client visits each body so both crew views can be recorded on one desktop.
/datum/controller/subsystem/rustdream_bench/proc/session_visual_step(client/player, step)
	var/mob/living/carbon/human/body = player.mob
	switch(step)
		if("visual_crews")
			if(session_home_body || !(body.mind in session_ship.ship_team.members))
				return "the home viewer must be a member of the seated ship"
			var/obj/structure/overmap/ship/other_ship
			for(var/obj/structure/overmap/ship/candidate in SSovermap.simulated_ships)
				if(candidate != session_ship && candidate.ship_team && candidate.ship_team != session_ship.ship_team)
					other_ship = candidate
					break
			if(!other_ship)
				other_ship = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/goon)
			if(!other_ship?.ship_team)
				return "missing second ship team"
			session_home_body = body
			var/mob/living/carbon/human/companion = new /mob/living/carbon/human/consistent(get_step(body, WEST))
			session_guest = new /mob/living/carbon/human/consistent(get_step(body, EAST))
			companion.mind_initialize()
			session_guest.mind_initialize()
			companion.fully_replace_character_name(companion.real_name, "Blue crew")
			session_guest.fully_replace_character_name(session_guest.real_name, "Red crew")
			companion.equip_to_slot_if_possible(new /obj/item/clothing/under/color/blue(companion), ITEM_SLOT_ICLOTHING)
			session_guest.equip_to_slot_if_possible(new /obj/item/clothing/under/color/red(session_guest), ITEM_SLOT_ICLOTHING)
			if(!session_ship.ship_team.join_member(companion.mind) || !other_ship.ship_team.join_member(session_guest.mind))
				return "crew enrollment failed"
			var/mob/living/carbon/human/guest_mate = new /mob/living/carbon/human/consistent(get_step(body, NORTH))
			guest_mate.mind_initialize()
			guest_mate.fully_replace_character_name(guest_mate.real_name, "Red crewmate")
			guest_mate.equip_to_slot_if_possible(new /obj/item/clothing/under/color/red(guest_mate), ITEM_SLOT_ICLOTHING)
			return other_ship.ship_team.join_member(guest_mate.mind) ? TRUE : "second crew enrollment failed"
		if("visual_guest", "visual_home")
			var/mob/living/carbon/human/next_viewer = step == "visual_guest" ? session_guest : session_home_body
			if(!next_viewer || next_viewer.client)
				return "missing available crew body"
			var/datum/antagonist/crew/prior_crew = next_viewer.mind?.has_antag_datum(/datum/antagonist/crew)
			player.mob = next_viewer
			if(player.mob != next_viewer || !prior_crew || next_viewer.mind?.has_antag_datum(/datum/antagonist/crew) != prior_crew)
				return "crew membership changed on viewer transfer"
			return TRUE
		if("visual_equip")
			if(body.head && !body.dropItemToGround(body.head))
				return "occupied head slot"
			if(!session_hat)
				session_hat = new(get_turf(body))
				session_wrench = new(get_turf(body))
			if(!body.equip_to_slot_if_possible(session_hat, ITEM_SLOT_HEAD) || !body.put_in_hands(session_wrench))
				return "hat or wrench equip failed"
			if(!session_hat.on)
				session_hat.toggle_helmet_light(body)
			body.setDir(SOUTH)
			return body.head == session_hat && body.get_held_index_of_item(session_wrench) ? TRUE : "missing equipped item"
		if("visual_unequip")
			if(!body.dropItemToGround(session_hat) || !body.dropItemToGround(session_wrench))
				return "hat or wrench drop failed"
			return session_hat.loc == get_turf(body) && session_wrench.loc == get_turf(body) ? TRUE : "missing dropped item"
		if("visual_storm")
			var/datum/weather_site/site = SSweather.get_weather_site_for_turf(get_turf(body))
			if(!site || session_ship.loc != session_site || !session_site.footprint.contains_turf(get_turf(body)))
				return "missing planet weather site"
			if(!site.has_active_weather())
				site.active_weather = SSweather.run_weather(/datum/weather/snow_storm, list(site.z_value), null, site)
			return site.has_active_weather() ? TRUE : "no active weather"
		if("visual_ladder")
			var/datum/map_footprint/lower = session_site.footprint?.footprint_for_depth(2)
			if(!lower || session_ship.loc != session_site)
				return "expected a multi-level planet and a landed ship"
			var/turf/ground = get_turf(body)
			for(var/turf/top in RANGE_TURFS(18, ground))
				var/turf/bottom = locate(top.x, top.y, lower.z_value)
				if(!lower.contains_turf(bottom) || !session_clear_ground(top, session_ship.shuttle) || !session_clear_ground(bottom, session_ship.shuttle))
					continue
				if(!session_site.footprint.contains_turf(top) || (locate(/obj/structure/ladder) in top) || (locate(/obj/structure/ladder) in bottom))
					continue
				var/obj/structure/ladder/base = new(bottom)
				session_ladder = new(top, null, base)
				body.forceMove(top)
				return session_ladder.down == base ? TRUE : "ladder failed to link"
			return "no walkable pair of adjacent planet levels"
		if("visual_injury")
			if(!session_ladder || get_turf(body) != get_turf(session_ladder))
				return "injury scene must be at the top of the ladder"
			var/obj/item/bodypart/arm = body.get_bodypart(BODY_ZONE_L_ARM)
			if(!arm)
				return "left arm already missing"
			REMOVE_TRAIT(body, TRAIT_GODMODE, "connected_round")
			arm.dismember()
			ADD_TRAIT(body, TRAIT_GODMODE, "connected_round")
			return !body.get_bodypart(BODY_ZONE_L_ARM) ? TRUE : "limb was not lost"
		if("visual_climb")
			if(!session_ladder?.down || !body.Adjacent(session_ladder))
				return "cannot reach linked ladder"
			session_ladder.use(body, FALSE)
			var/stop_at = world.time + 10 SECONDS
			while(body.z != session_ladder.down.z && world.time < stop_at)
				sleep(world.tick_lag)
			return body.z == session_ladder.down.z ? TRUE : "climb did not reach lower level"
	return "unknown visual step"

/// Repeats the game's own cues for a minute: their icons play once and end empty
/datum/controller/subsystem/rustdream_bench/proc/session_follow_fov_cues(mob/living/body, turf/lane)
	set waitfor = FALSE
	var/list/cues = list("footstep" = 2, "talk" = 3, "attack" = 4, "gunfire" = 5)
	for(var/repeats in 1 to 40)
		for(var/state in cues)
			var/turf/tile = locate(lane.x + cues[state], lane.y, lane.z)
			play_fov_effect(tile, 7, state, time = 1.5 SECONDS, override_list = list(body))
		sleep(1.5 SECONDS)
		if(session_ended || QDELETED(body))
			return

/datum/controller/subsystem/rustdream_bench/proc/session_follow_chart()
	set waitfor = FALSE
	var/obj/structure/overmap/planet/site = session_site
	var/deadline = world.time + 6 MINUTES
	while((!site.loaded || site.loading || site.rd_build) && world.time < deadline && !session_ended)
		sleep(world.tick_lag)
	if(!site.loaded || site.loading || site.rd_build)
		session_fail("charted", "the [session_planet] survey did not finish")
		return
	site.cancel_despawn_timer()
	site.preserve_level = TRUE
	load_ground_counts[session_planet][site.rd_native_ground ? "native" : "fallback"]++
	session_mark("charted", list("planet" = session_planet, "worker_built" = site.rd_built, "native_ground" = site.rd_native_ground,
		"slot" = site.footprint?.slot_index, "z" = site.footprint?.z_value,
		"maxx" = world.maxx, "maxy" = world.maxy, "maxz" = world.maxz))

/datum/controller/subsystem/rustdream_bench/proc/session_follow_landing()
	set waitfor = FALSE
	var/obj/structure/overmap/ship/ship = session_ship
	var/obj/structure/overmap/planet/site = session_site
	var/deadline = world.time + 3 MINUTES
	while((ship.loc != site || ship.state != OVERMAP_SHIP_IDLE) && world.time < deadline && !session_ended)
		sleep(world.tick_lag)
	if(ship.loc != site || ship.state != OVERMAP_SHIP_IDLE || ship.shuttle_is_in_transit())
		session_fail("landed", "incomplete landing: [json_encode(flight_state(ship, site, site))]")
		return
	var/obj/docking_port/stationary/berth = ship.shuttle.get_docked()
	if(!berth || (berth != site.reserve_dock && berth != site.reserve_dock_secondary))
		session_fail("landed", "the hull did not reach the lava berth")
		return
	session_mark("landed")

/datum/controller/subsystem/rustdream_bench/proc/session_follow_takeoff()
	set waitfor = FALSE
	var/obj/structure/overmap/ship/ship = session_ship
	var/obj/structure/overmap/planet/site = session_site
	var/deadline = world.time + 3 MINUTES
	while((ship.loc == site || ship.state != OVERMAP_SHIP_FLYING || !ship.shuttle_is_in_transit()) && world.time < deadline && !session_ended)
		sleep(world.tick_lag)
	if(ship.loc == site || !ship.shuttle_is_in_transit())
		session_fail("aloft", "the hull did not return to transit")
		return
	return_stranded_crew(site)
	session_mark("aloft")
#endif
