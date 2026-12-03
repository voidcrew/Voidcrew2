#ifdef RUSTDREAM_BENCH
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
	var/turf/eye = get_turf(player.eye)
	var/list/size = getviewsize(player.view)
	var/list/cells = list()
	var/list/screen = list()
	var/list/row = list("marker" = marker, "tick" = GLOB.rustdream_bench_ticks, "wt" = world.time,
		"eye" = eye ? list(eye.x, eye.y, eye.z) : null, "size" = size, "screen" = screen, "cells" = cells,
		"sight" = player.mob.sight, "see_invisible" = player.mob.see_invisible)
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
/datum/controller/subsystem/rustdream_bench/proc/viewport_shaft(obj/structure/overmap/planet/contact)
	for(var/datum/map_footprint/deck as anything in contact.footprint.get_stack_footprints())
		for(var/turf/tile as anything in deck.get_block())
			if(!isopenspaceturf(tile))
				continue
			var/turf/below = GET_TURF_BELOW(tile)
			if(!isopenturf(below) || isopenspaceturf(below))
				continue
			for(var/dir in GLOB.cardinals)
				var/turf/edge = get_step(tile, dir)
				if(deck.contains_turf(edge) && isopenturf(edge) && !isopenspaceturf(edge) && !edge.is_blocked_turf())
					return list(edge, tile, below)
	return null

/datum/controller/subsystem/rustdream_bench/proc/viewport_planet(client/player, obj/structure/overmap/ship/ship, obj/machinery/computer/helm/helm, label, list/report)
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
	ship.full_stop()
	ship.forceMove(get_turf(contact))
	adjust_reserve_dock_to_shuttle(contact.reserve_dock, ship.shuttle)
	ship.dock(contact, contact.reserve_dock, instant = TRUE)
	var/deadline = world.time + 1 MINUTES
	while(contact.reserve_dock.get_docked() != ship.shuttle && world.time < deadline)
		sleep(world.tick_lag)
	if(contact.reserve_dock.get_docked() != ship.shuttle)
		return "[label] hull did not dock"
	viewport_snapshot(player, "[label]_landing")
	var/list/site = viewport_shaft(contact)
	var/mob/living/body = player.mob
	if(site)
		var/turf/edge = site[1]
		var/turf/shaft = site[2]
		var/turf/below = site[3]
		body.forceMove(edge)
		sleep(4 * world.tick_lag)
		viewport_snapshot(player, "[label]_edge")
		body.forceMove(shaft) // Ordinary openspace.Entered invokes zFall.
		if(get_turf(body) == shaft)
			shaft.zFall(body)
		var/fall_tick = GLOB.rustdream_bench_ticks
		sleep(world.tick_lag)
		viewport_snapshot(player, "[label]_down_1")
		sleep(world.tick_lag)
		viewport_snapshot(player, "[label]_down_3")
		report["[label]_descent"] = list("from" = list(shaft.x, shaft.y, shaft.z),
			"expected" = list(below.x, below.y, below.z), "arrived" = list(body.x, body.y, body.z),
			"tick" = fall_tick)
		if(body.z != below.z)
			report["errors"] += "[label] ordinary fall did not reach the expected z"
	else
		report["errors"] += "No accessible [label] shaft with a solid floor below"
	body.forceMove(get_turf(helm))
	COOLDOWN_RESET(ship, undock_cooldown)
	problem = ship.undock()
	if(problem)
		return "[label] departure refused ([problem])"
	deadline = world.time + 2 MINUTES
	while(!ship.shuttle_is_in_transit() && world.time < deadline)
		sleep(world.tick_lag)
	if(!ship.shuttle_is_in_transit())
		return "[label] hull did not return to transit"
	sleep(3 * world.tick_lag)
	viewport_snapshot(player, "[label]_return")
	contact.cancel_despawn_timer()
	contact.preserve_level = FALSE
	contact.rd_approach_release_at = world.time
	if(!contact.unload_level())
		return "[label] site release failed ([contact.get_interior_release_blocker()])"
	return null

/datum/controller/subsystem/rustdream_bench/proc/viewport_course(list/report)
	load_players = 1
	busy_marks = list()
	busy_seeds = list()
	load_camps = list()
	rustg_time_reset("busy_round")
	var/obj/structure/overmap/ship/ship = SSovermap.initial_ship
	if(!ship?.shuttle || !length(ship.helm_consoles))
		ship = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/phalanx)
	var/obj/machinery/computer/helm/helm = locate() in ship.helm_consoles
	if(!helm)
		return "No helm on the crew ship"
	rustg_file_write("ready", "[out_dir]/load_ready.txt")
	rustg_time_reset("viewport_join")
	var/client/player
	while(!player && rustg_time_milliseconds("viewport_join") < 120000)
		for(var/client/candidate in GLOB.clients)
			if(candidate.rd_load_slot == 1 && candidate.fully_created && isnewplayer(candidate.mob))
				player = candidate
				break
		if(!player)
			sleep(world.tick_lag)
	if(!player)
		return "Loopback guest did not reach the lobby"
	sleep(4 * world.tick_lag)
	viewport_snapshot(player, "lobby")
	var/list/receipt = list()
	queue_connected_seat(player, list(ship), receipt)
	rustg_time_reset("viewport_join")
	while(!receipt["done"] && rustg_time_milliseconds("viewport_join") < 120000)
		sleep(world.tick_lag)
	if(!player.rd_load_seated || receipt["result"] != TRUE)
		return "Crew latejoin failed ([receipt["result"]])"
	sleep(4 * world.tick_lag)
	viewport_snapshot(player, "ship")
	viewport_walk(player, report)
	player.mob.forceMove(get_turf(helm))
	helm.ui_interact(player.mob)
	sleep(4 * world.tick_lag)
	viewport_snapshot(player, "helm")
	var/datum/tgui/ui = SStgui.get_open_ui(player.mob, helm)
	report["helm_ui"] = !!ui
	ui?.close()
	// Today's helm draws its chart from TGUI contact data. The owner instead
	// teleported their body to the overmap. Do that before any remote eye can
	// warm this link's chart cells.
	var/turf/chart = SSovermap.overmap_centre
	var/turf/deck = get_turf(helm)
	player.mob.forceMove(chart)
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
	player.mob.forceMove(deck)
	sleep(3 * world.tick_lag)
	player.mob.reset_perspective(chart)
	sleep(4 * world.tick_lag)
	viewport_snapshot(player, "overmap_eye")
	player.mob.reset_perspective(null)
	for(var/label in list("ice", "mycelial"))
		var/problem = viewport_planet(player, ship, helm, label, report)
		if(problem)
			report["errors"] += problem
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
