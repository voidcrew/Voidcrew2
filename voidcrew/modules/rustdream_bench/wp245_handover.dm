#ifdef RUSTDREAM_BENCH
/**
 * WP-245: what a built planet level is tied to, and the hand-over spike.
 *
 * Bench builds only. `wp245_ties` builds real planets through load_level() in a playing round
 * and asks the engine (`rd_ho_mark` / `rd_ho_census`) what the built level owns, what it
 * references that existed before the build, and what outside the level references it.
 */

/datum/controller/master/OnConfigLoad()
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job) && findtext("[job["mode"]]", "wp245_") == 1)
			CONFIG_SET(number/rustdream_native_lighting, 1)
			CONFIG_SET(flag/rustdream_checked_unload, TRUE)
			CONFIG_SET(flag/rustdream_recipe_planets, TRUE)
			CONFIG_SET(flag/enable_stacked_planets, TRUE)
			CONFIG_SET(string/tts_http_url, "")
	return ..()

/// One rectangle per plane of the planet: list(x, y, z, width, height).
/datum/controller/subsystem/rustdream_bench/proc/wp245_rects(obj/structure/overmap/planet/target)
	var/list/rects = list()
	for(var/datum/map_footprint/layer as anything in target.footprint?.get_stack_footprints())
		if(!layer.z_value || isnull(layer.low_x))
			continue
		rects += list(list(layer.low_x, layer.low_y, layer.z_value, layer.high_x - layer.low_x + 1, layer.high_y - layer.low_y + 1))
	return rects

/// Waits until smoothing, air rebuilds and native lighting have nothing queued for two ticks.
/datum/controller/subsystem/rustdream_bench/proc/wp245_settle(cap = 2 MINUTES)
	var/start = world.time
	var/idle = 0
	while(world.time < start + cap)
		var/busy = length(SSicon_smooth.smooth_queue) || length(SSicon_smooth.deferred)
		busy ||= length(SSair.adjacent_rebuild) || length(SSair.rebuild_queue) || length(SSair.expansion_queue)
		// The lighting drain must have come up short in a tick after this wait began: an idle
		// drain earlier in the starting tick says nothing about work queued since.
		busy ||= SSlighting.rd_native && (SSlighting.rd_render_idle_tick <= start || length(SSlighting.rd_dirty_overlay_cells) || length(SSlighting.rd_overlay_queue))
		if(busy)
			idle = 0
		else if(++idle >= 2)
			return world.time - start
		sleep(world.tick_lag)
	return -1

/datum/controller/subsystem/rustdream_bench/proc/wp245_ties_one(planet_key, rep, seed)
	var/obj/structure/overmap/planet/target = find_or_spawn_planet(planet_key)
	if(!target)
		return list("planet" = planet_key, "rep" = rep, "error" = "no planet contact")
	target.zone_band = planet_key == "mycelial" ? ZONE_RED : zone_band
	target.preserve_level = FALSE
	target.cancel_despawn_timer()
	target.worldgen_seed = seed
	LAZYSET(busy_seeds, target, seed)
	rand_seed(seed)
	var/runtimes = GLOB.total_runtimes
	var/list/marks = RD_CALL("rd_ho_mark")()
	rustg_time_reset("wp245")
	var/started = world.time
	var/load_result = target.load_level()
	var/dock_ms = rustg_time_milliseconds("wp245")
	var/deadline = world.time + 3 MINUTES
	while(target.rd_build && world.time < deadline)
		sleep(world.tick_lag)
	var/ruins_ms = rustg_time_milliseconds("wp245")
	var/settle_ds = wp245_settle()
	var/built_ms = rustg_time_milliseconds("wp245")
	var/list/rects = wp245_rects(target)
	var/list/record = list("planet" = planet_key, "rep" = rep, "seed" = seed, "load_result" = load_result,
		"marks" = marks, "rects" = rects, "dock_ms" = dock_ms, "ruins_done_ms" = ruins_ms, "built_ms" = built_ms,
		"settle_ds" = settle_ds, "build_ticks" = (world.time - started) / world.tick_lag,
		"build_runtimes" = GLOB.total_runtimes - runtimes, "world_time" = world.time,
		"planned_ruins" = target.rd_planned_ruins, "stamped_ruins" = target.rd_stamped_ruins)
	if(length(rects))
		var/out = "[out_dir]/ties_[planet_key]_[rep].json"
		record["census"] = RD_CALL("rd_ho_census")(list("rects" = rects, "out" = out, "label" = "[planet_key] rep [rep] seed [seed]",
			"no_follow" = wp245_no_follow, "detail" = 600))
		record["census_file"] = out
		if(!isnull(wp245_planet_copy))
			record["copy"] = wp245_copy_planet(rects, "[planet_key]_[rep]", wp245_planet_copy)
	else
		record["error"] = "no footprint after load"
	target.cancel_despawn_timer()
	rustg_time_reset("wp245")
	record["unload_ok"] = !!target.unload_level()
	record["unload_ms"] = rustg_time_milliseconds("wp245")
	LAZYREMOVE(busy_seeds, target)
	sleep(3 SECONDS)
	rustg_file_append("[json_encode(record)]\n", "[out_dir]/ties.ndjson")
	log_world("wp245: [planet_key] rep=[rep] seed=[seed] dock=[dock_ms]ms built=[built_ms]ms runtimes=[record["build_runtimes"]]")
	return record

/datum/controller/subsystem/rustdream_bench
	/// Field names the census does not follow out of a datum that is not an atom of the level.
	var/list/wp245_no_follow = list("next", "prev")
	/// Job key "wp245_planet_copy": install options. Set: every built planet is captured and installed on fresh pads.
	var/list/wp245_planet_copy

/**
 * What a whole level costs to hand over: capture the built planet, install the capture on fresh
 * reserved pads of the same sizes in this world. The copy is not a working planet (its planet
 * datum is the original's); it measures the capture and the install at a real level's size.
 */
/datum/controller/subsystem/rustdream_bench/proc/wp245_copy_planet(list/rects, name, list/options)
	var/list/record = list()
	var/file = "[out_dir]/[name].capture"
	record["capture"] = json_decode(RD_CALL("rd_ho_capture")(list("rects" = rects, "file" = file, "label" = name,
		"no_follow" = wp245_no_follow, "time" = world.time)))
	var/list/looks = list()
	for(var/list/rect as anything in rects)
		looks += wp245_looks(rect)
	var/list/targets = list()
	for(var/list/rect as anything in rects)
		var/datum/turf_reservation/pad = SSmapping.request_turf_block_reservation(rect[4], rect[5],
			turf_type_override = /turf/open/space/basic, requester = "wp245 planet copy")
		if(!pad)
			record["error"] = "no reservation of [rect[4]]x[rect[5]]"
			return record
		wp245_pads += pad
		var/turf/start = pad.bottom_left_turfs[1]
		targets += list(list(start.x, start.y, start.z, rect[4], rect[5]))
	record["install_rects"] = targets
	record["target_settle_ds"] = wp245_settle()
	var/runtimes = GLOB.total_runtimes
	RD_CALL("rd_ho_mark")()
	rustg_time_reset("wp245i")
	var/list/spec = list("rects" = targets, "file" = file, "time" = world.time)
	for(var/key in options)
		spec[key] = options[key]
	var/result = RD_CALL("rd_ho_install")(spec)
	record["install_wall_ms"] = rustg_time_milliseconds("wp245i")
	record["install"] = istext(result) ? json_decode(result) : result
	var/list/installed_looks = list()
	for(var/list/rect as anything in targets)
		installed_looks += wp245_looks(rect)
	record["looks"] = wp245_compare_looks(looks, installed_looks)
	record["installed_census"] = RD_CALL("rd_ho_census")(list("rects" = targets, "out" = "[out_dir]/[name].installed.census.json",
		"label" = "[name] installed from its capture", "no_follow" = wp245_no_follow, "detail" = 600))
	record["install_runtimes"] = GLOB.total_runtimes - runtimes
	rustg_time_reset("wp245i")
	record["install_settle_ds"] = wp245_settle()
	record["install_settle_wall_ms"] = rustg_time_milliseconds("wp245i")
	sleep(10 SECONDS)
	record["runtimes_after_10s"] = GLOB.total_runtimes - runtimes
	return record

/datum/controller/subsystem/rustdream_bench/proc/run_wp245_ties()
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/list/summary = list("mode" = mode, "run_id" = run_id, "base_seed" = base_seed,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init_ms), "boot_runtimes" = GLOB.total_runtimes,
		"native_lighting" = !!SSlighting.rd_native, "checked_unload" = !!CONFIG_GET(flag/rustdream_checked_unload),
		"recipe_planets" = !!CONFIG_GET(flag/rustdream_recipe_planets), "handover" = rd_has("handover"),
		"log_directory" = GLOB.log_directory)
	busy_seeds = list()
	var/list/job = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
	if(islist(job["wp245_planet_copy"]))
		wp245_planet_copy = job["wp245_planet_copy"]
	sleep(5 SECONDS)
	summary["quiet_sec"] = wait_for_post_init_quiet(25)
	var/list/builds = list()
	if(!rd_has("handover"))
		summary["error"] = "engine has no handover system"
	else
		for(var/planet_key in planets)
			for(var/rep in 1 to reps)
				// The same seed every time: two builds in one world and two worlds can be compared.
				builds += list(wp245_ties_one(planet_key, rep, base_seed))
	summary["builds"] = builds
	summary["total_runtimes_end"] = GLOB.total_runtimes
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp245: COMPLETE, requesting shutdown")
	sleep(2)
	shutdown()

/**
 * The hand-over spike. A builder world builds one ruin on fresh planetary ground and the engine
 * captures the result (`rd_ho_capture`). The live world installs that file natively
 * (`rd_ho_install`), builds the same ruin the normal way next to it, and both pads are compared.
 *
 * Config: "planets" lists ruin map file names, "wp245_builder" picks where the builder runs:
 * "thread" (a second world in this process, RUSTYOND_BUILDER_WORLD=1) or "self" (this world
 * captures its own build: tests capture and install without a second world).
 */

/// A fresh block of reserved space turfs for one ruin with a one-tile ring: list(x, y, z, width, height).
/datum/controller/subsystem/rustdream_bench/proc/wp245_pad(datum/map_template/ruin/ruin)
	var/datum/turf_reservation/pad = SSmapping.request_turf_block_reservation(ruin.width + 2, ruin.height + 2,
		turf_type_override = /turf/open/space/basic, requester = "wp245 spike")
	if(!pad)
		CRASH("wp245: no reservation for [ruin.suffix]")
	wp245_pads += pad
	var/turf/start = pad.bottom_left_turfs[1]
	return list(start.x, start.y, start.z, ruin.width + 2, ruin.height + 2)

/// Planetary ground and the ruin, in one synchronous call after rand_seed (as rd_compare_ruins does).
/datum/controller/subsystem/rustdream_bench/proc/wp245_build(datum/map_template/ruin/ruin, list/rect, seed)
	var/turf/start = locate(rect[1], rect[2], rect[3])
	var/turf/corner = locate(rect[1] + 1, rect[2] + 1, rect[3])
	var/runtimes = GLOB.total_runtimes
	rand_seed(seed)
	rustg_time_reset("wp245b")
	var/area/overmap_encounter/planetoid/lava/surface = new
	for(var/turf/tile as anything in block(start, locate(rect[1] + rect[4] - 1, rect[2] + rect[5] - 1, rect[3])))
		tile.change_area(tile.loc, surface)
		tile.ChangeTurf(/turf/open/misc/asteroid/basalt/lava_land_surface, flags = CHANGETURF_IGNORE_AIR)
	var/ground_ms = rustg_time_milliseconds("wp245b")
	planet_ruin_area_instancing_begin(corner.z)
	var/list/bounds = ruin.load(corner)
	planet_ruin_area_instancing_end(corner.z)
	var/load_ms = rustg_time_milliseconds("wp245b") - ground_ms
	var/settle_ds = wp245_settle()
	return list("ground_ms" = ground_ms, "load_ms" = load_ms, "settle_ds" = settle_ds,
		"settle_wall_ms" = rustg_time_milliseconds("wp245b") - ground_ms - load_ms,
		"ok" = !!length(bounds), "runtimes" = GLOB.total_runtimes - runtimes)

/datum/controller/subsystem/rustdream_bench/proc/wp245_dump_value(v, list/rect, depth = 0)
	if(isnull(v) || isnum(v))
		return v
	if(islist(v))
		if(depth >= 4)
			return list("list", length(v))
		var/list/items = list()
		for(var/key in v)
			var/assoc = isnum(key) || isnull(key) ? null : v[key]
			items += list(list(wp245_dump_value(key, rect, depth + 1), wp245_dump_value(assoc, rect, depth + 1)))
		return list("list", items)
	if(ispath(v))
		return list("path", "[v]")
	if(isfile(v))
		return list("file", "[v]")
	if(istext(v))
		return list("text", v)
	if(isturf(v) || ismovable(v))
		var/atom/thing = v
		var/turf/where = get_turf(thing)
		return list("atom", "[thing.type]", where ? where.x - rect[1] : null, where ? where.y - rect[2] : null, where ? where.z - rect[3] : null)
	if(isdatum(v))
		var/datum/thing = v
		return list("datum", "[thing.type]")
	return list("value", "[v]")

/datum/controller/subsystem/rustdream_bench/proc/wp245_dump_atom(atom/thing, list/rect)
	var/list/fields = list()
	for(var/field in thing.vars)
		if(field in wp245_dump_skip)
			continue
		fields[field] = wp245_dump_value(thing.vars[field], rect)
	var/list/inside = list()
	for(var/atom/movable/item as anything in thing.contents)
		inside += list(wp245_dump_atom(item, rect))
	return list("[thing.type]", fields, inside)

/// What game code sees on a pad, cell by cell: every var of every turf and of everything on it.
/// Reading vars makes the engine build lighting holders it had kept native, so this runs after the
/// engine's own count of the pad. It holds the game thread for seconds on a large ruin: bench only.
/datum/controller/subsystem/rustdream_bench/proc/wp245_dump_pad(list/rect, path, computed = TRUE)
	var/list/cells = list()
	var/list/area_ids = list()
	for(var/dy in 0 to rect[5] - 1)
		for(var/dx in 0 to rect[4] - 1)
			var/turf/tile = locate(rect[1] + dx, rect[2] + dy, rect[3])
			var/area/place = tile.loc
			if(!(place in area_ids))
				area_ids[place] = length(area_ids) + 1
			var/list/row = wp245_dump_atom(tile, rect)
			// What no var holds: the light the engine computed for the tile and the air it returns.
			// return_air() gives a planetary turf its own mixture, so a pad that is read twice
			// is read without these the first time.
			var/list/seen = row[2]
			if(computed)
				seen["#lumcount"] = round(tile.get_lumcount(), 0.001)
			var/datum/gas_mixture/air = computed ? tile.return_air() : null
			if(air)
				seen["#air_moles"] = round(air.total_moles(), 0.01)
				seen["#air_temperature"] = round(air.temperature, 0.01)
			cells += list(list(dx, dy, "[place.type]", area_ids[place], row))
			// No yield: the pad must not live on while it is being read.
	rustg_file_write(json_encode(cells), path)
	return length(cells)

/**
 * The look of every atom on the pad in a fixed order, as type, interned appearance and the
 * atom's own reference text. Two appearances are equal only when every visual var, overlay
 * and underlay is: this sees what the var dump cannot (the contents of overlay lists, the
 * engine's direction bits). Only comparable inside one world.
 */
/datum/controller/subsystem/rustdream_bench/proc/wp245_looks(list/rect)
	var/list/looks = list()
	for(var/dy in 0 to rect[5] - 1)
		for(var/dx in 0 to rect[4] - 1)
			wp245_looks_of(locate(rect[1] + dx, rect[2] + dy, rect[3]), looks)
	return looks

/datum/controller/subsystem/rustdream_bench/proc/wp245_looks_of(atom/thing, list/looks)
	looks[++looks.len] = thing.type
	looks[++looks.len] = thing.appearance
	looks[++looks.len] = ref(thing)
	for(var/atom/movable/inside as anything in thing.contents)
		wp245_looks_of(inside, looks)

#define WP245_OWN_REFERENCE "naming its own atom"

/datum/controller/subsystem/rustdream_bench/proc/wp245_compare_looks(list/a, list/b)
	var/list/result = list("atoms_a" = length(a) / 3, "atoms_b" = length(b) / 3, "same" = 0, "own_reference_only" = 0, "different" = 0, "type_mismatch" = 0)
	var/list/by_type = list()
	var/list/by_part = list()
	for(var/i in 1 to min(length(a), length(b)) step 3)
		if(a[i] != b[i])
			result["type_mismatch"]++
			continue
		if(a[i + 1] == b[i + 1])
			result["same"]++
			continue
		var/list/parts = wp245_look_diff(a[i + 1], b[i + 1], a[i + 2], b[i + 2])
		by_part[length(parts) ? parts.Join(", ") : "nothing a var shows"]++
		// A look that names its own atom (a render target, the emissive blocker drawn from it)
		// has to differ between two atoms: that is the look carried right.
		var/own_only = length(parts) > 0
		for(var/part in parts)
			if(!findtext(part, WP245_OWN_REFERENCE))
				own_only = FALSE
		if(own_only)
			result["own_reference_only"]++
		else
			result["different"]++
			by_type["[a[i]]"]++
	result["different_by_type"] = by_type
	result["different_by_part"] = by_part
	return result

#define WP245_LOOK_PART(NAME) if(first.NAME != second.NAME) { parts |= #NAME }

/**
 * Which parts of two unequal looks differ, as game code can see them: a list of part names.
 * first_ref and second_ref are the reference texts of the two atoms the looks belong to.
 */
/datum/controller/subsystem/rustdream_bench/proc/wp245_look_diff(first_look, second_look, first_ref, second_ref, depth = 0)
	// Vars the compiler does not know on an image are read through vars when they are there.
	var/static/list/names = list("opacity", "density", "invisibility", "desc", "suffix", "luminosity", "gender", "infra_luminosity",
		"vis_flags", "screen_loc", "mouse_over_pointer", "mouse_drag_pointer", "mouse_drop_pointer", "mouse_drop_zone")
	var/mutable_appearance/first = new(first_look)
	var/mutable_appearance/second = new(second_look)
	var/list/parts = list()
	WP245_LOOK_PART(icon)
	WP245_LOOK_PART(icon_state)
	WP245_LOOK_PART(dir)
	WP245_LOOK_PART(layer)
	WP245_LOOK_PART(plane)
	WP245_LOOK_PART(alpha)
	WP245_LOOK_PART(pixel_x)
	WP245_LOOK_PART(pixel_y)
	WP245_LOOK_PART(pixel_w)
	WP245_LOOK_PART(pixel_z)
	WP245_LOOK_PART(appearance_flags)
	WP245_LOOK_PART(blend_mode)
	WP245_LOOK_PART(maptext)
	WP245_LOOK_PART(maptext_x)
	WP245_LOOK_PART(maptext_y)
	WP245_LOOK_PART(maptext_width)
	WP245_LOOK_PART(maptext_height)
	WP245_LOOK_PART(text)
	WP245_LOOK_PART(name)
	WP245_LOOK_PART(mouse_opacity)
	WP245_LOOK_PART(override)
	for(var/name in names)
		if((name in first.vars) && first.vars[name] != second.vars[name])
			parts |= name
	if(first.render_target != second.render_target)
		parts |= (first.render_target == first_ref && second.render_target == second_ref) ? "render_target [WP245_OWN_REFERENCE]" : "render_target"
	if(first.render_source != second.render_source)
		parts |= (first.render_source == first_ref && second.render_source == second_ref) ? "render_source [WP245_OWN_REFERENCE]" : "render_source"
	if(json_encode(first.color) != json_encode(second.color))
		parts |= "color"
	var/matrix/one = first.transform
	var/matrix/two = second.transform
	if("[one.a] [one.b] [one.c] [one.d] [one.e] [one.f]" != "[two.a] [two.b] [two.c] [two.d] [two.e] [two.f]")
		parts |= "transform"
	if(length(first.filters) != length(second.filters))
		parts |= "filters ([length(first.filters)] and [length(second.filters)])"
	for(var/kind in list("overlays", "underlays"))
		var/list/mine = kind == "overlays" ? first.overlays : first.underlays
		var/list/theirs = kind == "overlays" ? second.overlays : second.underlays
		if(length(mine) != length(theirs))
			parts |= "[kind] ([length(mine)] and [length(theirs)])"
			continue
		for(var/n in 1 to length(mine))
			if(mine[n] == theirs[n])
				continue
			if(depth >= 2)
				parts |= kind
				continue
			var/list/inner = wp245_look_diff(mine[n], theirs[n], first_ref, second_ref, depth + 1)
			if(!length(inner))
				parts |= "[kind]: nothing a var shows"
			for(var/part in inner)
				parts |= "[kind]: [part]"
	return parts

#undef WP245_LOOK_PART
#undef WP245_OWN_REFERENCE

/datum/controller/subsystem/rustdream_bench
	/// Looks of the builder's pads at capture time, by ruin (same-world arm).
	var/list/wp245_builder_looks = list()
	var/list/wp245_pads = list()
	/// Position and view vars that differ by pad, and the var list itself.
	var/list/wp245_dump_skip = list("vars", "x", "y", "z", "locs", "contents", "vis_locs", "appearance")

/datum/controller/subsystem/rustdream_bench/proc/wp245_census(list/rect, path, label)
	return RD_CALL("rd_ho_census")(list("rects" = list(rect), "out" = path, "label" = label, "no_follow" = wp245_no_follow, "detail" = 600))

/// Builder side: build once to warm the world, then build again and capture.
/// dump: also write what game code sees on the pad, right after the capture and the census.
/datum/controller/subsystem/rustdream_bench/proc/wp245_builder_one(datum/map_template/ruin/ruin, name, seed, warm, dump = FALSE)
	var/list/record = list("ruin" = name, "width" = ruin.width, "height" = ruin.height)
	if(warm)
		record["warm"] = wp245_build(ruin, wp245_pad(ruin), seed)
	var/list/rect = wp245_pad(ruin)
	record["rect"] = rect
	record["marks"] = RD_CALL("rd_ho_mark")()
	record["build"] = wp245_build(ruin, rect, seed)
	record["world_time"] = world.time
	record["capture"] = json_decode(RD_CALL("rd_ho_capture")(list("rects" = list(rect), "file" = "[out_dir]/[name].capture",
		"label" = "[name] builder", "no_follow" = wp245_no_follow, "time" = world.time)))
	record["census"] = wp245_census(rect, "[out_dir]/[name].builder.census.json", "[name] built in the builder world")
	wp245_builder_looks[name] = wp245_looks(rect)
	if(dump)
		record["dump_cells"] = wp245_dump_pad(rect, "[out_dir]/[name].builder.dump.json")
	return record

/// Live side: the normal build, then the install of the builder's capture beside it.
/datum/controller/subsystem/rustdream_bench/proc/wp245_live_one(datum/map_template/ruin/ruin, name, seed, warm, list/options)
	var/list/record = list("ruin" = name, "width" = ruin.width, "height" = ruin.height)
	if(warm)
		record["warm"] = wp245_build(ruin, wp245_pad(ruin), seed)
	var/list/normal = wp245_pad(ruin)
	record["normal_rect"] = normal
	RD_CALL("rd_ho_mark")()
	record["normal"] = wp245_build(ruin, normal, seed)
	record["normal_census"] = wp245_census(normal, "[out_dir]/[name].normal.census.json", "[name] built normally in the live world")
	// Every pad is read at the same age: right after its build (or install) and the engine's count.
	record["dump_normal_cells"] = wp245_dump_pad(normal, "[out_dir]/[name].normal.dump.json")
	var/file = "[out_dir]/[name].capture"
	var/waited = 0
	while(!rustg_file_exists(file) && waited < 15 MINUTES)
		sleep(1 SECONDS)
		waited += 1 SECONDS
	record["waited_for_capture_ds"] = waited
	if(!rustg_file_exists(file))
		record["error"] = "no capture arrived"
		return record
	var/list/target = wp245_pad(ruin)
	record["install_rect"] = target
	// The fresh reservation's own air and smoothing work is done before its turfs are replaced:
	// the installer swaps turfs natively and does not unqueue what the old ones had pending.
	record["target_settle_ds"] = wp245_settle()
	var/runtimes = GLOB.total_runtimes
	RD_CALL("rd_ho_mark")()
	rustg_time_reset("wp245i")
	var/list/spec = list("rects" = list(target), "file" = file, "time" = world.time)
	for(var/key in options)
		spec[key] = options[key]
	var/result = RD_CALL("rd_ho_install")(spec)
	record["install_wall_ms"] = rustg_time_milliseconds("wp245i")
	record["install"] = istext(result) ? json_decode(result) : result
	// Same world as the builder's pad: every atom's look must be the builder's, appearance for appearance.
	if(wp245_builder_looks[name])
		record["looks"] = wp245_compare_looks(wp245_builder_looks[name], wp245_looks(target))
	// The engine's count (it reads nothing through game code), then what game code sees before the
	// pad has lived. The engine casts the installed light sources at its next tick boundary, so
	// the light level is only comparable in the second read, after one settle.
	record["installed_census"] = wp245_census(target, "[out_dir]/[name].installed.census.json", "[name] installed from the capture")
	record["dump_installed0_cells"] = wp245_dump_pad(target, "[out_dir]/[name].installed0.dump.json", FALSE)
	rustg_time_reset("wp245i")
	record["install_settle_ds"] = wp245_settle()
	record["install_settle_wall_ms"] = rustg_time_milliseconds("wp245i")
	record["dump_installed_cells"] = wp245_dump_pad(target, "[out_dir]/[name].installed.dump.json")
	record["install_runtimes"] = GLOB.total_runtimes - runtimes
	// Ordinary game time on the installed pad: anything half-registered shows up as a runtime.
	sleep(10 SECONDS)
	record["runtimes_after_10s"] = GLOB.total_runtimes - runtimes
	return record

/// world.cpu and world.map_cpu once a second: how busy this world's game thread is.
/datum/controller/subsystem/rustdream_bench/proc/wp245_cpu_samples(seconds)
	var/list/cpu = list()
	var/list/map_cpu = list()
	for(var/i in 1 to seconds)
		sleep(1 SECONDS)
		cpu += world.cpu
		map_cpu += world.map_cpu
	return list("cpu" = cpu, "map_cpu" = map_cpu)

/datum/controller/subsystem/rustdream_bench/proc/wp245_ruins_by_file()
	var/list/by_file = list()
	for(var/key in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[key]
		by_file[ruin.suffix] = ruin
	return by_file

/datum/controller/subsystem/rustdream_bench/proc/run_wp245_spike()
	var/list/job = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
	var/role = rd_has("handover", 2) ? RD_CALL("rd_ho_role")() : "none"
	var/builder_mode = "[job["wp245_builder"] || "self"]"
	var/warm = isnull(job["wp245_warm"]) ? TRUE : !!job["wp245_warm"]
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/list/summary = list("mode" = mode, "run_id" = run_id, "role" = role, "builder" = builder_mode, "warm" = warm,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init_ms), "boot_runtimes" = GLOB.total_runtimes,
		"native_lighting" = !!SSlighting.rd_native, "world_time_start" = world.time, "log_directory" = GLOB.log_directory)
	var/list/by_file = wp245_ruins_by_file()
	var/list/records = list()
	if(role == "none")
		summary["error"] = "engine has no handover system at version 2"
	else if(role == "builder")
		// A builder's shutdown() ends its own world only; the process belongs to the live world.
		for(var/name in planets)
			var/datum/map_template/ruin/ruin = by_file[name]
			if(!ruin)
				records += list(list("ruin" = name, "error" = "no such ruin file"))
				continue
			records += list(wp245_builder_one(ruin, name, base_seed, warm, TRUE))
		summary["records"] = records
		summary["total_runtimes_end"] = GLOB.total_runtimes
		summary["world_time_end"] = world.time
		rustg_file_write(json_encode(summary), "[out_dir]/builder_summary.json")
		log_world("wp245: builder world finished [length(records)] captures")
		if(!job["wp245_builder_keep"])
			shutdown()
		return
	else
		sleep(5 SECONDS)
		summary["quiet_sec"] = wait_for_post_init_quiet(25)
		// The live world idles through the same two windows in both arms. With "thread" a builder
		// world boots during the second, so the difference between the arms is what that costs it.
		summary["idle_before_builder"] = wp245_cpu_samples(15)
		if(builder_mode == "thread")
			rustg_time_reset("wp245w")
			summary["builder_start"] = RD_CALL("rd_ho_builder_start")(text2num("[job["wp245_builder_ticks"] || 60000]"))
		summary["idle_while_builder_boots"] = wp245_cpu_samples(35)
		for(var/name in planets)
			var/datum/map_template/ruin/ruin = by_file[name]
			if(!ruin)
				records += list(list("ruin" = name, "error" = "no such ruin file"))
				continue
			var/list/record = list()
			if(builder_mode == "self")
				record["builder"] = wp245_builder_one(ruin, name, base_seed, warm, TRUE)
			var/list/live = wp245_live_one(ruin, name, base_seed, warm && builder_mode != "self", job["wp245_install"])
			for(var/key in live)
				record[key] = live[key]
			records += list(record)
			rustg_file_append("[json_encode(record)]\n", "[out_dir]/spike.ndjson")
		if(builder_mode == "thread")
			summary["builder_wall_ms_until_live_done"] = rustg_time_milliseconds("wp245w")
	summary["records"] = records
	summary["total_runtimes_end"] = GLOB.total_runtimes
	summary["world_time_end"] = world.time
	rustg_file_write(json_encode(summary), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("wp245: spike COMPLETE, requesting shutdown")
	sleep(2)
	shutdown()
#endif
