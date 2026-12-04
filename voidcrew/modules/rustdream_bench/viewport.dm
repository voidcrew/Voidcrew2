#ifdef RUSTDREAM_BENCH
/datum/controller/subsystem/rustdream_bench
	var/viewport_eye_only = FALSE
	var/viewport_ghost_levels = FALSE
	var/viewport_ghost_lifecycle = FALSE

/datum/controller/subsystem/rustdream_bench/proc/viewport_move(client/player, turf/destination)
	if(viewport_eye_only)
		player.mob.reset_perspective(destination)
	else
		player.mob.forceMove(destination)

/// A DM identity is local to the VM. Preserve it for relations between rows;
/// the comparison with the wire uses map coordinates and appearance fields.
/proc/rd_viewport_atom(atom/thing)
	var/list/result = list("ref" = "\ref[thing]", "type" = "[thing.type]", "name" = thing.name,
		"icon" = "[thing.icon]", "icon_state" = thing.icon_state, "dir" = thing.dir, "plane" = thing.plane,
		"layer" = thing.layer, "alpha" = thing.alpha, "color" = thing.color, "invisibility" = thing.invisibility,
		"overlays" = length(thing.overlays), "underlays" = length(thing.underlays))
	if(ismovable(thing))
		var/atom/movable/moving = thing
		result["screen_loc"] = moving.screen_loc
	if(isturf(thing))
		result["coord"] = list(thing.x, thing.y, thing.z)
	return result

/proc/rd_viewport_children(atom/owner)
	var/list/children = list()
	var/list/visible
	if(isturf(owner))
		var/turf/tile = owner
		visible = tile.vis_contents
	else if(ismovable(owner))
		var/atom/movable/moving = owner
		visible = moving.vis_contents
	for(var/atom/child in visible)
		children += list(rd_viewport_atom(child))
	return children

/datum/controller/subsystem/rustdream_bench/proc/viewport_snapshot(client/player, marker)
	if(viewport_eye_only)
		marker = "eye_only_[marker]"
	var/turf/eye = get_turf(player.eye)
	var/list/size = getviewsize(player.view)
	var/list/cells = list()
	var/list/screen = list()
	var/list/row = list("marker" = marker, "tick" = GLOB.rustdream_bench_ticks, "wt" = world.time,
		"eye" = eye ? list(eye.x, eye.y, eye.z) : null, "size" = size, "screen" = screen, "cells" = cells,
		"sight" = player.mob.sight, "see_invisible" = player.mob.see_invisible)
	if(viewport_ghost_lifecycle && isobserver(player.mob))
		var/datum/hud/ghost/hud = player.mob.hud_used
		var/datum/plane_master_group/group = hud.get_plane_group(PLANE_GROUP_MAIN)
		row["ghost_hud"] = list("hud" = REF(hud), "button" = REF(hud.floor_change),
			"plane_master" = REF(hud.get_plane_master(HUD_PLANE)), "plane_offset" = hud.current_plane_offset,
			"group_offset" = group.active_offset, "hud_version" = hud.hud_version, "combo" = player.combo_hud_enabled,
			"show_ghost_hud" = player.prefs.read_preference(/datum/preference/toggle/ghost_hud))
	// No sleep or movement between marking this link and recording the VM values.
	player << output("RD_PICTURE [marker]", "rdpicture")
	for(var/atom/movable/item in player.screen)
		var/list/member = rd_viewport_atom(item)
		member["vis_contents"] = rd_viewport_children(item)
		screen += list(member)
	if(eye)
		var/list/in_view = list()
		for(var/atom/member in view(player.view, player.eye))
			in_view[member] = TRUE
		var/left = eye.x - round(size[1] / 2)
		var/bottom = eye.y - round(size[2] / 2)
		for(var/dy in 0 to size[2] - 1)
			for(var/dx in 0 to size[1] - 1)
				var/turf/tile = locate(left + dx, bottom + dy, eye.z)
				var/list/cell = list("x" = left + dx, "y" = bottom + dy, "z" = eye.z, "in_bounds" = !!tile)
				cells += list(cell)
				if(!tile)
					continue
				cell["appearance"] = rd_viewport_atom(tile)
				cell["in_view"] = !!in_view[tile]
				cell["vis_contents"] = rd_viewport_children(tile)
				var/list/movables = list()
				cell["movables"] = movables
				for(var/atom/movable/item in tile)
					var/list/member = rd_viewport_atom(item)
					member["in_view"] = !!in_view[item]
					movables += list(member)
				if(isopenspaceturf(tile))
					var/turf/below = GET_TURF_BELOW(tile)
					cell["openspace"] = TRUE
					cell["below"] = below ? rd_viewport_atom(below) : null
					cell["below_mimic"] = below && (below in tile.vis_contents)
	rustg_file_append("[json_encode(row)]\n", "[out_dir]/truth.ndjson")
	// Output reaches the link after this tick's map publication. Defer later
	// eye/view/movement mutations until that publication has finished.
	sleep(world.tick_lag)

/datum/controller/subsystem/rustdream_bench/proc/viewport_walk(client/player, list/report)
	var/mob/living/body = player.mob
	var/turf/start = get_turf(body)
	var/moves = 0
	var/attempts = 0
	var/list/route = list(NORTH, EAST, SOUTH, WEST)
	rustg_time_reset("viewport_walk")
	while(rustg_time_milliseconds("viewport_walk") < 60000)
		var/turf/before = get_turf(body)
		var/direction = route[1 + (attempts++ % length(route))]
		step(body, direction)
		moves += get_turf(body) != before
		var/list/layers = list()
		for(var/atom/movable/screen/parallax_layer/layer in player.parallax_layers)
			layers += list(list("type" = "[layer.type]", "overlays" = length(layer.overlays)))
		var/list/row = list("ms" = rustg_time_milliseconds("viewport_walk"), "moves" = moves, "layers" = layers)
		rustg_file_append("[json_encode(row)]\n", "[out_dir]/parallax.ndjson")
		sleep(0.6 SECONDS)
	report["walk"] = list("moves" = moves, "attempts" = attempts, "ms" = rustg_time_milliseconds("viewport_walk"))
	body.forceMove(start)

/// Select an actual shaft and an adjacent solid tile on the same footprint.
/// Selection does not depend on the lower turf already being in vis_contents.
/datum/controller/subsystem/rustdream_bench/proc/viewport_shaft(obj/structure/overmap/planet/contact, list/report, label)
	var/shaft_type = istype(contact, /obj/structure/overmap/planet/mycelial_abyss) ? /turf/open/openspace/mycelial : /turf/open/openspace/planet_stack
	var/list/updraft_route
	for(var/datum/map_footprint/deck as anything in contact.footprint.get_stack_footprints())
		for(var/turf/tile as anything in deck.get_block())
			if(!istype(tile, shaft_type) || !deck.contains_turf(tile))
				continue
			var/turf/below = GET_TURF_BELOW(tile)
			if(!isopenturf(below) || isopenspaceturf(below) || below.is_blocked_turf() || istype(below.loc, /area/shuttle))
				continue
			for(var/dir in GLOB.cardinals)
				var/turf/edge = get_step(tile, dir)
				if(!deck.contains_turf(edge) || !isopenturf(edge) || isopenspaceturf(edge) || istype(edge.loc, /area/shuttle) || edge.is_blocked_turf())
					continue
				if(locate(/obj/structure/mycelial_updraft_chimney) in below)
					// This is an up-route. Entering the lower tile immediately
					// carries the rider to an upper rim, before the next tick.
					if(!updraft_route)
						updraft_route = list(edge, tile, below)
						report["[label]_first_updraft"] = list(below.x, below.y, below.z)
					break
				return list(edge, tile, below)
	return updraft_route

/datum/controller/subsystem/rustdream_bench/proc/viewport_planet(client/player, obj/structure/overmap/ship/ship, atom/home_anchor, label, list/report)
	var/obj/structure/overmap/planet/contact
	if(label == "mycelial")
		contact = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/mycelial_abyss, 1, ZONE_RED, strict_band = TRUE)
	else
		contact = busy_contact("ice_deep", base_seed)
	if(!contact || contact.loaded)
		return "Missing fresh [label] contact"
	contact.worldgen_seed = base_seed
	rand_seed(base_seed)
	var/problem = contact.load_level()
	if(problem || !contact.footprint || !contact.reserve_dock)
		return "[label] landing site failed to load ([problem])"
	contact.cancel_despawn_timer()
	report["[label]_recipe_ground"] = !!contact.rd_authored_recipe_ground
	if(label == "mycelial" && !contact.rd_authored_recipe_ground)
		report["errors"] += "Mycelial did not use the recipe path"
	var/docked = FALSE
	if(ship?.shuttle && !viewport_eye_only)
		try
			ship.full_stop()
			ship.forceMove(get_turf(contact))
			adjust_reserve_dock_to_shuttle(contact.reserve_dock, ship.shuttle)
			ship.dock(contact, contact.reserve_dock, instant = TRUE)
			var/deadline = world.time + 2 MINUTES
			while((contact.reserve_dock.get_docked() != ship.shuttle || ship.loc != contact || ship.state != OVERMAP_SHIP_IDLE) && world.time < deadline)
				sleep(world.tick_lag)
			docked = contact.reserve_dock.get_docked() == ship.shuttle && ship.loc == contact && ship.state == OVERMAP_SHIP_IDLE
		catch(var/exception/error)
			report["errors"] += "[label] docking: [error.desc]"
	report["[label]_docked"] = docked
	if(!docked)
		report["errors"] += "[label] measuring independently of hull docking"
		viewport_move(player, get_turf(contact.reserve_dock))
	sleep(2 * world.tick_lag)
	viewport_snapshot(player, "[label]_landing")
	var/list/site = viewport_shaft(contact, report, label)
	var/mob/living/body = player.mob
	if(site)
		var/turf/edge = site[1]
		var/turf/shaft = site[2]
		var/turf/below = site[3]
		report["[label]_used_updraft"] = !!(locate(/obj/structure/mycelial_updraft_chimney) in below)
		viewport_move(player, edge)
		sleep(4 * world.tick_lag)
		viewport_snapshot(player, "[label]_edge")
		if(viewport_eye_only)
			viewport_move(player, below)
		else
			try
				body.forceMove(shaft) // Ordinary openspace.Entered invokes zFall.
				if(get_turf(body) == shaft)
					shaft.zFall(body)
			catch(var/exception/error)
				// An Entered callback can throw after doMove sets loc.
				// Capture this landing even if a signal diagnosed an error.
				report["[label]_fall_warning"] = "[error.file]:[error.line]"
		var/fall_tick = GLOB.rustdream_bench_ticks
		sleep(world.tick_lag)
		viewport_snapshot(player, "[label]_down_1")
		sleep(world.tick_lag)
		viewport_snapshot(player, "[label]_down_3")
		var/turf/arrived = get_turf(player.eye)
		report["[label]_descent"] = list("from" = list(shaft.x, shaft.y, shaft.z),
			"expected" = list(below.x, below.y, below.z), "arrived" = list(arrived?.x, arrived?.y, arrived?.z),
			"body" = list(body.x, body.y, body.z), "shaft_type" = "[shaft.type]", "floor_type" = "[below.type]",
			"edge_area" = "[edge.loc.type]", "floor_area" = "[below.loc.type]", "tick" = fall_tick)
		if(!viewport_eye_only && body.z != below.z)
			// Record the failed natural fall separately, then actually put
			// the same player on this site's lower deck to exercise delivery.
			// If a fall entered the new area then put the body back at the
			// edge, its synthetic player's mood may still listen to the
			// destination. Normally exit_area removes this exact listener.
			var/datum/mood/mood = body.mob_mood
			var/area/lower_area = below.loc
			if(get_area(body) != lower_area && mood?._signal_procs?[lower_area]?[COMSIG_AREA_BEAUTY_UPDATED] == TYPE_PROC_REF(/datum/mood, update_beauty))
				mood.UnregisterSignal(lower_area, COMSIG_AREA_BEAUTY_UPDATED)
				report["[label]_repaired_stale_mood_signal"] = TRUE
			try
				body.forceMove(below)
			catch(var/exception/error)
				report["[label]_direct_warning"] = "[error.file]:[error.line]"
			var/direct_tick = GLOB.rustdream_bench_ticks
			sleep(world.tick_lag)
			viewport_snapshot(player, "[label]_direct_down_1")
			sleep(world.tick_lag)
			viewport_snapshot(player, "[label]_direct_down_3")
			report["[label]_direct_descent"] = list("body" = list(body.x, body.y, body.z), "tick" = direct_tick)
			if(body.z != below.z)
				report["errors"] += "[label] forced move also missed the lower deck"
	else
		report["errors"] += "No accessible [label] shaft with a solid floor below"
	viewport_move(player, get_turf(home_anchor))
	if(docked)
		COOLDOWN_RESET(ship, undock_cooldown)
		problem = ship.undock()
		var/deadline = world.time + 2 MINUTES
		while(!problem && (ship.loc == contact || ship.state != OVERMAP_SHIP_FLYING || !ship.shuttle_is_in_transit()) && world.time < deadline)
			sleep(world.tick_lag)
		if(ship.loc == contact || ship.state != OVERMAP_SHIP_FLYING || !ship.shuttle_is_in_transit())
			report["errors"] += "[label] hull did not return to transit ([problem])"
	sleep(3 * world.tick_lag)
	viewport_snapshot(player, "[label]_return")
	contact.cancel_despawn_timer()
	contact.preserve_level = FALSE
	contact.rd_approach_release_at = world.time
	if(!contact.unload_level())
		return "[label] site release failed ([contact.get_interior_release_blocker()])"
	return null

/// The observer driver clicks both halves of the real HUD button after its
/// named picture arrives. Only the initial placement is performed by the bench.
/datum/controller/subsystem/rustdream_bench/proc/viewport_ghost_course(client/player, list/report)
	var/obj/structure/overmap/planet/contact = busy_contact("ice_deep", base_seed)
	if(!contact || contact.load_level() || !contact.footprint)
		return "Deep ice did not load"
	contact.cancel_despawn_timer()
	var/list/site = viewport_shaft(contact, report, "ice")
	if(!site)
		return "No connected ice decks"
	var/turf/edge = site[1]
	var/turf/lower = GET_TURF_BELOW(edge)
	if(!lower)
		return "No lower deck at the rim"
	// Our outer test catches runtimes. On a cold world the first screentip
	// logs a once-per-type legacy signal diagnostic using CRASH(), which would
	// otherwise abort the observed client's lobby transfer inside that catch.
	var/mob/dead/observer/prior = new(edge)
	try
		var/datum/hud/ghost/prior_hud = new(prior)
		qdel(prior_hud)
	catch(var/exception/error)
		if(!findtext(error.desc, "the older method. Change it to RegisterSignals"))
			qdel(prior)
			return "Unexpected reference HUD diagnostic at [error.file]:[error.line]"
		report["screentip_first_registration_warning"] = TRUE
	qdel(prior)
	var/mob/dead/new_player/lobby = player.mob
	lobby.make_me_an_observer(confirmed = TRUE)
	var/mob/dead/observer/ghost = player.mob
	if(!istype(ghost))
		return "Lobby did not transfer to observer"
	ghost.forceMove(edge)
	sleep(4 * world.tick_lag)
	viewport_snapshot(player, "ghost_before")
	var/list/legs = list("down", "up")
	if(viewport_ghost_lifecycle)
		legs += list("down_again", "replacement_up", "high_down", "high_up")
	for(var/leg in legs)
		var/turf/expected = (leg in list("down", "down_again", "high_down")) ? lower : edge
		rustg_time_reset("ghost_click")
		while(get_turf(ghost) != expected && rustg_time_milliseconds("ghost_click") < 10000)
			sleep(world.tick_lag)
		viewport_snapshot(player, "ghost_[leg]_first")
		sleep(3 * world.tick_lag)
		viewport_snapshot(player, "ghost_[leg]_later")
		if(get_turf(ghost) != expected)
			return "Ghost did not move [leg] through the HUD"
		if(!viewport_ghost_lifecycle)
			continue
		if(leg == "down")
			// Exercise the same data HUDs shown by the admin combo-HUD verb.
			player.enable_combo_hud()
			viewport_snapshot(player, "ghost_combo")
			ghost.hud_used.show_hud(ghost.hud_used.hud_version)
			viewport_snapshot(player, "ghost_redraw")
			var/datum/plane_master_group/group = ghost.hud_used.get_plane_group(PLANE_GROUP_MAIN)
			group.rebuild_hud()
			viewport_snapshot(player, "ghost_planes_rebuilt")
			// Positive removal control. This changes the synthetic guest's in-memory preference.
			var/datum/preference/preference = GLOB.preference_entries[/datum/preference/toggle/ghost_hud]
			var/original_tab = player.prefs.current_window
			player.prefs.current_window = PREFERENCE_TAB_GAME_PREFERENCES
			if(!player.prefs.update_preference(preference, FALSE))
				return "Could not disable the ghost HUD preference"
			viewport_snapshot(player, "ghost_pref_off")
			if(!player.prefs.update_preference(preference, TRUE))
				return "Could not enable the ghost HUD preference"
			player.prefs.current_window = original_tab
			viewport_snapshot(player, "ghost_pref_on")
		if(leg == "replacement_up")
			// Age the connected client's appearance table without loading another world.
			// Every screen atom changes appearance once per publication. 132 * 512 > 2^16.
			// Use a transparent atom so the original HUD remains usable throughout.
			var/list/probes = list()
			for(var/i in 1 to 512)
				var/atom/movable/screen/probe = new
				probe.alpha = 0
				probe.screen_loc = "1,1"
				probes += probe
			player.screen += probes
			for(var/generation in 1 to 132)
				for(var/atom/movable/screen/probe in probes)
					probe.name = "appearance generation [generation]"
				sleep(2 * world.tick_lag)
			viewport_snapshot(player, "ghost_high_water")
			player.screen -= probes
			QDEL_LIST(probes)
			viewport_snapshot(player, "ghost_high_ready")
		if(leg == "down_again" || leg == "high_down")
			var/datum/weakref/old_hud = WEAKREF(ghost.hud_used)
			var/datum/weakref/old_button = WEAKREF(ghost.hud_used.floor_change)
			// Observer Logout queues the departing mob for deletion after a transfer.
			// Give the same client another ghost at this depth to exercise its normal Login.
			player.disable_combo_hud()
			var/mob/dead/observer/replacement = new(lower)
			replacement.forceMove(lower)
			player.mob = replacement
			ghost = replacement
			sleep(2 * world.tick_lag)
			report["[leg]_old_hud_live_after_logout"] = !!old_hud.resolve()
			report["[leg]_old_button_live_after_logout"] = !!old_button.resolve()
			viewport_snapshot(player, leg == "high_down" ? "ghost_high_replacement" : "ghost_replacement")
	return null

/datum/controller/subsystem/rustdream_bench/proc/viewport_course(list/report)
	load_players = 1
	busy_marks = list()
	busy_seeds = list()
	load_camps = list()
	rustg_time_reset("busy_round")
	rustg_file_write("ready", "[out_dir]/load_ready.txt")
	rustg_time_reset("viewport_join")
	var/client/player
	while(!player && rustg_time_milliseconds("viewport_join") < 120000)
		for(var/client/candidate in GLOB.clients)
			if(candidate.is_localhost() && is_guest_key(candidate.key) && candidate.fully_created && isnewplayer(candidate.mob))
				// Older guest logins may omit the numbered URL option. This
				// bench admits a single loopback guest and numbers it here.
				candidate.rd_load_slot = 1
				player = candidate
				break
		if(!player)
			sleep(world.tick_lag)
	if(!player)
		return "Loopback guest did not reach the lobby"
	if(viewport_ghost_levels)
		return viewport_ghost_course(player, report)
	sleep(4 * world.tick_lag)
	viewport_snapshot(player, "lobby")
	var/obj/structure/overmap/ship/ship = SSovermap.initial_ship
	if(!findtext(ship?.name, "Phalanx"))
		try
			var/obj/structure/overmap/ship/phalanx = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/phalanx)
			if(phalanx?.shuttle)
				ship = phalanx
		catch(var/exception/error)
			report["errors"] += "Could not commission Phalanx: [error.desc]"
	report["crew_ship"] = ship?.name
	var/obj/machinery/computer/helm/helm
	if(ship?.shuttle)
		// Helms register lazily on connection. Look through the actual deck
		// just as the game's pirate crew does when this registry is empty.
		for(var/obj/machinery/computer/helm/console in ship.helm_consoles)
			if(!console.viewer)
				helm = console
				break
		if(!helm)
			var/obj/docking_port/mobile/port = ship.shuttle
			for(var/turf/deck_tile as anything in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
				if(!deck_tile || !port.shuttle_areas[deck_tile.loc])
					continue
				for(var/obj/machinery/computer/helm/console in deck_tile)
					if(!console.viewer)
						helm = console
						break
				if(helm)
					break
	var/atom/home_anchor = helm || ship?.shuttle || get_turf(player.mob) || SSovermap.overmap_centre
	var/list/receipt = list()
	if(ship?.shuttle)
		queue_connected_seat(player, list(ship), receipt)
	rustg_time_reset("viewport_join")
	while(ship?.shuttle && !receipt["done"] && rustg_time_milliseconds("viewport_join") < 45000)
		sleep(world.tick_lag)
	if(!player.rd_load_seated || receipt["result"] != TRUE)
		report["errors"] += "Crew latejoin failed ([receipt["result"]]); continuing on the guest eye"
		viewport_eye_only = TRUE
		viewport_move(player, get_turf(home_anchor))
	report["eye_only"] = viewport_eye_only
	sleep(4 * world.tick_lag)
	viewport_snapshot(player, "ship")
	if(!viewport_eye_only)
		try
			viewport_walk(player, report)
		catch(var/exception/error)
			report["errors"] += "Walking: [error.desc]"
	if(helm && !viewport_eye_only)
		try
			viewport_move(player, get_turf(helm))
			helm.ui_interact(player.mob)
			sleep(4 * world.tick_lag)
			viewport_snapshot(player, "helm")
			var/datum/tgui/ui = SStgui.get_open_ui(player.mob, helm)
			report["helm_ui"] = !!ui
			ui?.close()
		catch(var/exception/error)
			report["errors"] += "Helm UI: [error.desc]"
	else
		report["errors"] += "Helm UI unavailable"
	// Today's helm draws its chart from TGUI contact data. The owner instead
	// teleported their body to the overmap. Do that before any remote eye can
	// warm this link's chart cells.
	var/turf/chart = SSovermap.overmap_centre
	var/turf/deck = get_turf(home_anchor)
	viewport_move(player, chart)
	sleep(world.tick_lag)
	viewport_snapshot(player, "overmap_down_1")
	sleep(world.tick_lag)
	viewport_snapshot(player, "overmap")
	var/normal_view = player.view
	spawn(0)
		player.change_view("94x90")
	sleep(4 * world.tick_lag)
	viewport_snapshot(player, "overmap_zoom")
	spawn(0)
		player.change_view(normal_view)
	sleep(4 * world.tick_lag)
	viewport_move(player, deck)
	sleep(3 * world.tick_lag)
	player.mob.reset_perspective(chart)
	sleep(4 * world.tick_lag)
	viewport_snapshot(player, "overmap_eye")
	player.mob.reset_perspective(null)
	for(var/label in list("ice", "mycelial"))
		try
			var/problem = viewport_planet(player, ship, home_anchor, label, report)
			if(problem)
				report["errors"] += problem
		catch(var/exception/error)
			report["errors"] += "[label]: [error.desc] ([error.file]:[error.line])"
	return null

/datum/controller/subsystem/rustdream_bench/proc/run_viewport_tour()
	var/list/report = list("mode" = mode, "seed" = base_seed, "errors" = list(), "log_directory" = GLOB.log_directory,
		"subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()))
	try
		var/problem = viewport_course(report)
		if(problem)
			report["errors"] += problem
	catch(var/exception/error)
		report["errors"] += "[error.desc] ([error.file]:[error.line])"
	report["complete"] = !length(report["errors"])
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("finished", "[out_dir]/load_finished.txt")
	rustg_time_reset("viewport_drain")
	while(!rustg_file_exists("[out_dir]/load_drained.txt") && rustg_time_milliseconds("viewport_drain") < 10000)
		sleep(world.tick_lag)
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()
#endif
