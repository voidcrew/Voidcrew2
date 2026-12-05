#ifdef RUSTDREAM_BENCH
/**
 * Landing view course (job config "landing_course"): one crewed hull lands on a lava planet that was charted a
 * while before, as a crew flying to it does, and every step of the view from aboard (see
 * voidcrew/modules/landing_animation/landing_view*.dm) leaves a mark with its world.time.
 *
 * Each mark is written to landing_marks.ndjson and also sent to the seated clients as an output() to the
 * control "rdmark", so the load client's wire record holds it in the same stream, and on the same clock, as the
 * images and animations it is about. While marks are on, every tick sends its world.time the same way.
 *
 * Nothing here changes what the view shows or when: the overrides only take a note and call on.
 */
/datum/controller/subsystem/rustdream_bench
	var/landing_course = FALSE
	/// TRUE while landing marks are being taken
	var/landing_marks = FALSE
	/// How long the hull stays down before it lifts again
	var/landing_stay = 10 SECONDS

/datum/controller/subsystem/rustdream_bench/proc/landing_wire(text)
	for(var/client/player as anything in GLOB.clients)
		if(player.rd_load_seated)
			player << output(text, "rdmark")

/datum/controller/subsystem/rustdream_bench/proc/landing_mark(label, list/detail)
	if(!landing_marks)
		return
	var/list/mark = list("label" = label, "wt" = world.time, "ms" = rustg_time_milliseconds("busy_round"),
		"unix" = rustg_unix_timestamp(), "detail" = detail)
	rustg_file_append("[json_encode(mark)]\n", "[out_dir]/landing_marks.ndjson")
	landing_wire("RD_MARK [world.time] [label]")

/// Every tick while marks are on: its world.time on the wire and its wall length on file
/datum/controller/subsystem/rustdream_bench/proc/landing_tick()
	var/wall_ms = rustg_time_milliseconds("landing_tick")
	rustg_time_reset("landing_tick")
	rustg_file_append("[world.time] [wall_ms] [world.tick_usage] [rustg_unix_timestamp()]\n", "[out_dir]/landing_ticks.txt")
	landing_wire("RD_T [world.time]")

/// A number json_encode can write
/proc/rd_landing_number(value)
	if(value == INFINITY)
		return "inf"
	if(value == -INFINITY)
		return "-inf"
	return value

/datum/landing_view/proc/bench_piece(datum/landing_view_piece/piece)
	if(!piece)
		return "none"
	if(piece == ground)
		return "ground"
	if(piece == close)
		return "close"
	if(piece == light)
		return "light"
	if(piece == shadow)
		return "shadow"
	if(piece.sky)
		return "sky layer=[piece.sky.layer] plane=[piece.sky.plane] state=[piece.sky.icon_state] color=[piece.sky.color]"
	var/list/first = length(piece.parts) ? piece.parts[1] : null
	var/mutable_appearance/look = first?[1]
	return "picture layer=[look?.layer] plane=[look?.plane] parts=[length(piece.parts)]"

/datum/landing_view/proc/bench_track(datum/landing_track/track)
	if(!track || !length(track.times))
		return null
	return list("t" = track.times, "v" = track.values, "c" = track.curves)

/// What [piece] is and how it is meant to move, for a mark
/datum/landing_view/proc/bench_detail(datum/landing_view_piece/piece)
	var/list/planes = list()
	for(var/list/part as anything in piece.parts)
		var/mutable_appearance/look = part[1]
		var/key = "[look.plane]/[look.layer]"
		planes[key]++
		if(length(planes) >= 24)
			break
	return list("piece" = bench_piece(piece), "held_back" = piece.held_back, "shown" = piece.shown,
		"give_at" = rd_landing_number(piece.give_at), "drop_at" = rd_landing_number(piece.drop_at), "cull_from" = piece.cull_from,
		"parts" = length(piece.parts), "plane_layer" = planes, "turn" = piece.turn, "end" = piece.end_time(),
		"now" = piece.state_at(world.time), "viewers" = length(viewers), "ended" = ended,
		"scale" = bench_track(piece.scale), "alpha" = bench_track(piece.alpha), "slide_x" = bench_track(piece.slide_x),
		"slide_y" = bench_track(piece.slide_y), "scale_with" = bench_track(piece.scale_with), "scale_factor" = piece.scale_factor)

/datum/landing_view/descent/New(obj/docking_port/mobile/shuttle, list/hull_turfs, list/berth_turfs, rotation, obj/structure/overmap/site, touchdown, planet_size)
	SSrustdream_bench?.landing_mark("descent_new", list("touchdown" = touchdown, "planet_size" = planet_size, "rotation" = rotation,
		"hull_tiles" = length(hull_turfs), "shuttle_next_fire" = SSshuttle.next_fire, "shuttle_wait" = SSshuttle.wait))
	. = ..()
	SSrustdream_bench?.landing_mark("descent_made", list("pieces" = length(pieces), "viewers" = length(viewers), "ended" = ended,
		"ground" = list(ground_x, ground_y, ground_z, ground_half_w, ground_half_h), "pivot" = list(pivot_x, pivot_y, transit_z),
		"detail_reach" = detail_reach(), "veil_hole" = veil_hole()))

/datum/landing_view/Destroy(force)
	SSrustdream_bench?.landing_mark("view_destroyed", list("type" = "[type]", "viewers" = length(viewers)))
	return ..()

/datum/landing_view/fade_away()
	SSrustdream_bench?.landing_mark("view_fade_away", list("type" = "[type]", "ended" = ended))
	return ..()

/datum/landing_view/show(datum/landing_view_piece/piece, replay = TRUE)
	if(SSrustdream_bench?.landing_marks)
		var/list/detail = bench_detail(piece)
		detail["replay"] = replay
		SSrustdream_bench.landing_mark("show", detail)
	return ..(piece, replay)

/datum/landing_view/reveal(datum/landing_view_piece/piece)
	SSrustdream_bench?.landing_mark("reveal", list("piece" = bench_piece(piece), "held_back" = piece.held_back, "parts" = length(piece.parts), "ended" = ended))
	return ..(piece)

/datum/landing_view/take_back(datum/landing_view_piece/piece)
	SSrustdream_bench?.landing_mark("take_back", list("piece" = bench_piece(piece), "shown" = piece.shown, "ended" = ended))
	return ..(piece)

/datum/landing_view/give_picture(datum/landing_view_viewer/viewer, datum/landing_view_piece/piece, replay = TRUE, list/frames = list())
	if(!SSrustdream_bench?.landing_marks)
		return ..(viewer, piece, replay, frames)
	var/before = length(viewer.images?[piece])
	. = ..(viewer, piece, replay, frames)
	var/after = length(viewer.images?[piece])
	if(before != after || replay)
		SSrustdream_bench.landing_mark("give", list("piece" = bench_piece(piece), "replay" = replay, "before" = before, "after" = after,
			"frames" = length(frames), "held_back" = piece.held_back, "slot" = viewer.client?.rd_load_slot))

/datum/landing_view/add_viewer(client/watcher, turf/eye_turf)
	SSrustdream_bench?.landing_mark("viewer_added", list("type" = "[type]", "slot" = watcher?.rd_load_slot, "eye" = list(eye_turf?.x, eye_turf?.y, eye_turf?.z)))
	return ..(watcher, eye_turf)

/datum/landing_view/proc/bench_baked(what, datum/landing_view_piece/piece, datum/callback/then)
	SSrustdream_bench?.landing_mark("[what]_done", list("piece" = bench_piece(piece), "parts" = length(piece.parts), "ended" = ended))
	then?.Invoke()

/datum/landing_view/bake_far(datum/landing_view_piece/piece, datum/callback/then)
	set waitfor = FALSE
	SSrustdream_bench?.landing_mark("bake_far_start", list("piece" = bench_piece(piece)))
	return ..(piece, CALLBACK(src, PROC_REF(bench_baked), "bake_far", piece, then))

/datum/landing_view/bake_near(datum/landing_view_piece/piece, reach, datum/callback/then, which = LANDING_GROUND_ALL, in_one_go = FALSE)
	set waitfor = FALSE
	SSrustdream_bench?.landing_mark("bake_near_start", list("piece" = bench_piece(piece), "reach" = reach, "which" = which, "in_one_go" = in_one_go))
	return ..(piece, reach, CALLBACK(src, PROC_REF(bench_baked), "bake_near", piece, then), which, in_one_go)

/datum/landing_view/bake_light(datum/landing_view_piece/piece, datum/callback/then)
	set waitfor = FALSE
	SSrustdream_bench?.landing_mark("bake_light_start", list("piece" = bench_piece(piece)))
	return ..(piece, CALLBACK(src, PROC_REF(bench_baked), "bake_light", piece, then))

/datum/landing_animation/freeze()
	SSrustdream_bench?.landing_mark("freeze", list("touchdown" = touchdown_time, "frozen" = frozen))
	return ..()

/datum/landing_animation/landed()
	SSrustdream_bench?.landing_mark("landed", list("touchdown" = touchdown_time))
	return ..()

/obj/docking_port/mobile/voidcrew/initiate_docking(obj/docking_port/stationary/new_dock, movement_direction, force = FALSE)
	SSrustdream_bench?.landing_mark("dock_begin", list("port" = "[src]", "to" = "[new_dock]", "transit" = istype(new_dock, /obj/docking_port/stationary/transit)))
	. = ..(new_dock, movement_direction, force)
	SSrustdream_bench?.landing_mark("dock_end", list("port" = "[src]", "result" = .))

/datum/controller/subsystem/rustdream_bench/proc/landing_ship_docked(obj/structure/overmap/ship/source)
	SIGNAL_HANDLER
	landing_mark("ship_docked", list("state" = source.state))

/// One hull, no residents, no second ship: nothing else builds or moves while the hull comes down
/datum/controller/subsystem/rustdream_bench/proc/landing_prepare_round(list/report)
	var/obj/structure/overmap/ship/phalanx = SSovermap.initial_ship
	if(!findtext(phalanx?.name, "Phalanx"))
		phalanx = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/phalanx)
	rand_seed(base_seed)
	schedule_ships = list(phalanx)
	report["ships"] = list(busy_ship(phalanx))
	report["residents"] = list()
	return list(phalanx, null, list())

/datum/controller/subsystem/rustdream_bench/proc/landing_flight(obj/structure/overmap/ship/phalanx)
	flight_ship = phalanx
	var/obj/structure/overmap/planet/site = busy_contact("lava", base_seed + 4)
	if(!site)
		return "Missing cold lava contact"
	RegisterSignal(site, COMSIG_VOIDCREW_SITE_LOAD_FINISHED, PROC_REF(busy_ready))
	rand_seed(base_seed)
	busy_mark("idle", list("pipenets" = length(SSair.networks), "living" = length(GLOB.mob_living_list)))
	// charted from a distance, as a crew on its way does: the survey resumes no approach, and the descent
	// starts over ground that has been there a while
	if(get_turf(phalanx) == get_turf(site))
		return "The hull is already over the contact"
	busy_mark("full_request")
	phalanx.request_site_load(site, null)
	var/deadline = world.time + 4 MINUTES
	while((!site.loaded || site.loading || site.rd_build) && world.time < deadline)
		sleep(world.tick_lag)
	if(!site.loaded || site.loading || site.rd_build)
		return "The lava survey did not finish"
	site.cancel_despawn_timer()
	site.preserve_level = TRUE
	if(!stock_connected && !site.rd_built)
		return "Incomplete worker installation on the lava survey"
	sleep(20 SECONDS)
	phalanx.forceMove(get_turf(site))
	phalanx.full_stop()
	busy_mark("over_contact", list("state" = phalanx.state, "hover" = !!phalanx.hover_view))
	sleep(6 SECONDS)
	RegisterSignal(phalanx, COMSIG_VOIDCREW_SHIP_DOCKED, PROC_REF(landing_ship_docked))
	rustg_time_reset("landing_tick")
	landing_marks = TRUE
	landing_mark("dock_request", list("flight" = load_cycles + 1, "state" = phalanx.state, "tick_lag" = world.tick_lag, "hover" = !!phalanx.hover_view))
	busy_mark("dock_request")
	phalanx.overmap_object_act(null, site)
	deadline = world.time + 2 MINUTES
	while((phalanx.loc != site || phalanx.state != OVERMAP_SHIP_IDLE) && world.time < deadline)
		sleep(world.tick_lag)
	var/down = phalanx.loc == site && phalanx.state == OVERMAP_SHIP_IDLE && !phalanx.shuttle_is_in_transit()
	busy_mark("landing_transfer_done", list("down" = down))
	sleep(landing_stay)
	landing_mark("marks_end", list("down" = down))
	landing_marks = FALSE
	UnregisterSignal(phalanx, COMSIG_VOIDCREW_SHIP_DOCKED)
	if(!down)
		return "Incomplete landing: [json_encode(flight_state(phalanx, site, site))]"
	var/obj/docking_port/stationary/berth = phalanx.shuttle.get_docked()
	if(!berth || (berth != site.reserve_dock && berth != site.reserve_dock_secondary))
		return "Hull did not reach the lava berth"
	load_ground_counts["lava"][site.rd_native_ground ? "native" : "fallback"]++
	busy_mark("launch_request")
	COOLDOWN_RESET(phalanx, undock_cooldown)
	var/refusal = phalanx.undock()
	if(refusal)
		return "[refusal]"
	deadline = world.time + 2 MINUTES
	while((phalanx.loc == site || phalanx.state != OVERMAP_SHIP_FLYING || !phalanx.shuttle_is_in_transit()) && world.time < deadline)
		sleep(world.tick_lag)
	if(phalanx.loc == site || !phalanx.shuttle_is_in_transit())
		return "Phalanx failed to return to transit"
	return_stranded_crew(site)
	// away from the contact, so the next survey resumes no approach either
	var/turf/away = SSovermap.get_unused_overmap_square()
	if(away)
		phalanx.forceMove(away)
		phalanx.full_stop()
	site.cancel_despawn_timer()
	site.preserve_level = FALSE
	site.rd_approach_release_at = world.time
	busy_mark("full_unload")
	if(!site.unload_level() || site.loaded || site.footprint)
		return "Unload failed: [site.get_interior_release_blocker()]"
	UnregisterSignal(site, COMSIG_VOIDCREW_SITE_LOAD_FINISHED)
	busy_mark("complete")
	return TRUE
#endif
