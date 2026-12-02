#ifdef RUSTDREAM_BENCH
/// The lead's paired worlds use the same DMB and seed, changing only the lighting capability.
GLOBAL_VAR(rd_lighting_boot_start)

/world/New()
	GLOB.rd_lighting_boot_start = world.realtime
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job) && (job["mode"] in list("lighting", "lighting_levels")) && job["base_seed"])
			if(job["mode"] == "lighting_levels")
				GLOB.rd_census_seed = job["base_seed"]
			rand_seed(job["base_seed"])
			if(Master)
				Master.random_seed = job["base_seed"]
	return ..()

/datum/controller/subsystem/rustdream_bench
	var/list/rd_lighting_tick_cost = list()
	var/list/rd_lighting_errors = list()
	var/terrain_source_batches = 0
	var/terrain_source_rows = 0
	var/terrain_receiver_runs = 0
	var/terrain_receiver_tiles = 0

/datum/controller/subsystem/lighting/fire(resumed, init_tick_checks)
	if(SSrustdream_bench?.mode != "lighting" || init_tick_checks || !SSticker.HasRoundStarted() || world.time >= SSticker.round_start_time + 2 MINUTES)
		return ..()
	var/stamp = world.time
	var/before = world.tick_usage
	. = ..()
	if(world.time != stamp)
		SSrustdream_bench.rd_lighting_errors += "Lighting fire crossed a tick at [stamp]"
	else
		var/key = "[stamp - SSticker.round_start_time]"
		SSrustdream_bench.rd_lighting_tick_cost[key] += (world.tick_usage - before) * world.tick_lag

/datum/controller/subsystem/rustdream_bench/proc/rd_lighting_run()
	var/list/report = list("native" = SSlighting.rd_native, "seed" = base_seed, "errors" = rd_lighting_errors, "log_directory" = GLOB.log_directory)
	report["boot_to_playing_ms"] = (world.realtime - GLOB.rd_lighting_boot_start) * 100
	report["tick_lag_ds"] = world.tick_lag
	var/list/init_times = collect_subsystem_init_times()
	report["subsystem_init_total_ms"] = subsystem_init_total_ms(init_times)
	report["subsystem_init_ms"] = init_times
	report["init_runtimes"] = GLOB.total_runtimes
	rustg_file_write(json_encode(report), "[out_dir]/boot.json")
	if(mode == "lighting_levels")
		// Hold autonomous movement and population at their spawn points while both
		// backend queues drain. Power and ordinary map/atom initialization stay live.
		for(var/datum/controller/subsystem/paused as anything in list(SSambient_npcs, SSmobs, SSmovement, SSai_movement, SSai_controllers, SSai_behaviors, SSnightshift))
			paused.can_fire = FALSE
	if(mode == "lighting")
		rd_lighting_measure_idle(report)
	rd_lighting_scenario(report)
	report["total_runtimes"] = GLOB.total_runtimes
	if(!report["completed"])
		rd_lighting_errors += "Scenario incomplete"
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	sleep(2)
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/rd_lighting_measure_idle(list/report)
	var/first_tick = SSticker.round_start_time
	while(world.time < first_tick + 2 MINUTES)
		sleep(world.tick_lag)
	var/list/cost = list()
	for(var/ds = 0; ds < 2 MINUTES; ds += world.tick_lag)
		cost += rd_lighting_tick_cost["[ds]"] || 0
	report["lighting_ms_per_round_tick"] = cost

/datum/controller/subsystem/rustdream_bench/proc/rd_lighting_scenario(list/report)
	rand_seed(base_seed)
	var/obj/structure/overmap/planet/planet = find_or_spawn_planet("lava")
	if(!planet)
		return
	if(mode == "lighting_levels")
		rand_seed(base_seed + 701)
		var/turf/chart = SSovermap.get_unused_overmap_square_in_zone_band(zone_band, tries = 10000)
		if(!chart)
			rd_lighting_errors += "No chart square in the scenario's zone"
			return
		planet.forceMove(chart)
		report["planet_chart"] = rd_light_coords(chart)
	planet.zone_band = zone_band
	planet.preserve_level = TRUE
	planet.rd_drop_prewarm()
	var/before_load = GLOB.total_runtimes
	terrain_source_batches = 0
	terrain_source_rows = 0
	terrain_receiver_runs = 0
	terrain_receiver_tiles = 0
	begin_measurement("cold_lava")
	var/datum/rd_planet_plan/plan = planet.rd_prepare_plan(base_seed)
	report["worker_seed"] = plan?.seed
	var/load_error = planet.load_level()
	report["lava_load_ms"] = end_measurement()
	report["lava_ticks"] = tick_samples
	report["stages"] = stage_records
	report["settle_ms"] = lighting_settle_ms
	report["load_runtimes"] = GLOB.total_runtimes - before_load
	report["level_commit"] = planet.rd_native_ground
	report["terrain_batches"] = list("source_batches" = terrain_source_batches, "source_rows" = terrain_source_rows, "receiver_runs" = terrain_receiver_runs, "receiver_tiles" = terrain_receiver_tiles)
	rustg_file_write(json_encode(report), "[out_dir]/landing.json")
	if(load_error || !planet.loaded)
		return
	planet.cancel_despawn_timer()
	report["planet"] = planet.footprint.describe()
	if(mode == "lighting_levels")
		// The Goon's first-fit berth must see all boot-time template releases completed.
		var/deadline = world.time + 2 MINUTES
		while(rd_census_releases_pending() && world.time < deadline)
			sleep(world.tick_lag)
		if(rd_census_releases_pending())
			rd_lighting_errors += "Template reservation release did not settle"
			return
	rand_seed(base_seed) // Identical hull and module choices after both lighting backends finish the load.
	var/obj/structure/overmap/ship/ship = SSshuttle.create_ship(/datum/map_template/shuttle/voidcrew/goon)
	var/obj/docking_port/mobile/port = ship?.shuttle
	if(!port)
		return
	if(mode == "lighting_levels")
		rd_lighting_level_census(report, port, planet.footprint)
		return
	var/list/hull = list()
	var/turf/open/floor/start
	var/turf/open/floor/finish
	var/obj/machinery/door/airlock/door
	var/turf/closed/wall/wall
	for(var/turf/tile as anything in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(!tile || !port.shuttle_areas[tile.loc])
			continue
		hull += tile
		if(!door)
			for(var/obj/machinery/door/airlock/candidate in tile)
				if(candidate.density && candidate.opacity && !candidate.locked && !candidate.welded && !candidate.seal)
					door = candidate
					break
	if(door)
		var/turf/doorway = get_turf(door)
		for(var/turf/tile as anything in hull)
			if(istype(tile, /turf/closed/wall) && (!wall || get_dist(tile, doorway) < get_dist(wall, doorway)))
				wall = tile
			if(isfloorturf(tile) && tile != doorway && (!finish || get_dist(tile, doorway) < get_dist(finish, doorway)))
				finish = tile
		for(var/turf/open/floor/tile in hull)
			if(finish && get_dist(tile, finish) >= 3)
				start = tile
				break
	if(!start || !finish || !door || !wall)
		rd_lighting_errors += "Goon lacked an eligible floor pair, closed opaque door or wall"
		return
	var/list/regions = list("ship" = hull)
	var/list/origins = list("ship" = list(port.x, port.y, port.z))
	for(var/datum/map_footprint/layer as anything in planet.footprint.get_stack_footprints())
		var/key = "planet-[planet.footprint.z_value - layer.z_value]"
		regions[key] = layer.get_block()
		origins[key] = list(layer.low_x, layer.low_y, layer.z_value)
	report["origins"] = origins
	rand_seed(base_seed)
	var/mob/carrier = new(start)
	var/obj/lamp = new(carrier)
	lamp.set_light(5, 1, "#e05020")
	var/obj/fixed = new(start)
	fixed.set_light(4, 1, "#4080ff")
	report["look"] = list("start" = rd_light_coords(start), "finish" = rd_light_coords(finish), "door" = rd_light_coords(get_turf(door)), "wall" = rd_light_coords(wall))
	rustg_file_write(json_encode(list("look" = report["look"], "planet" = report["planet"], "origins" = origins)), "[out_dir]/scene.json")
	rd_lighting_snapshot("settled", regions, origins)
	fixed.set_light(l_on = FALSE)
	rd_lighting_snapshot("off", regions, origins)
	carrier.forceMove(finish)
	if(carrier.loc != finish)
		rd_lighting_errors += "Carrier failed to move"
	rd_lighting_snapshot("carried", regions, origins)
	door.autoclose = FALSE
	door.open(BYPASS_DOOR_CHECKS)
	if(door.density || door.opacity)
		rd_lighting_errors += "Door failed to open"
	rd_lighting_snapshot("door", regions, origins)
	wall.dismantle_wall(devastated = TRUE)
	if(isclosedturf(wall))
		rd_lighting_errors += "Wall failed to dismantle"
	rd_lighting_snapshot("wall", regions, origins)
	report["completed"] = TRUE

/datum/controller/subsystem/rustdream_bench/proc/rd_lighting_region_ready(list/regions)
	for(var/region in regions)
		for(var/turf/tile as anything in regions[region])
			CHECK_TICK
			if(!tile.lighting_object)
				continue
			if(!SSlighting.rd_native)
				if(tile.lighting_object.needs_update)
					return FALSE
				for(var/datum/lighting_corner/corner in list(tile.lighting_corner_SW, tile.lighting_corner_SE, tile.lighting_corner_NW, tile.lighting_corner_NE))
					if(corner?.needs_update)
						return FALSE
					for(var/datum/light_source/lamp as anything in corner?.affecting)
						if(lamp.needs_update)
							return FALSE
				continue
			var/list/colors = tile.rd_light_colors()
			var/mutable_appearance/mask = tile.lighting_object.current_underlay
			if(!colors || !mask)
				return FALSE
			var/area/ground = tile.loc
			if(tile.luminosity != (colors[1] || ground.area_has_base_lighting))
				return FALSE
			if(!colors[1])
				if(mask.icon_state != "lighting_dark")
					return FALSE
				continue
			var/white = TRUE
			for(var/i in 0 to 11)
				if(colors[i+2] != 1)
					white = FALSE
				if(!mask.icon_state && (!islist(mask.color) || mask.color[1+i+round(i/3)] != colors[i+2]))
					return FALSE
			if(white ? mask.icon_state != "lighting_transparent" : !!mask.icon_state)
				return FALSE
	return TRUE

/proc/rd_light_coords(turf/tile)
	return list(tile.x, tile.y, tile.z)

/datum/controller/subsystem/rustdream_bench/proc/rd_lighting_snapshot(stage, list/regions, list/origins)
	// Destructive reads belong exclusively to SSlighting. Compare each installed mask
	// against its published colors, including the area's visibility floor.
	var/deadline = world.time + 3 MINUTES
	var/quiet = 0
	while(quiet < 2 && world.time < deadline)
		sleep(world.tick_lag)
		quiet = rd_lighting_region_ready(regions) ? quiet + 1 : 0
	if(quiet < 2)
		rd_lighting_errors += "Settle timeout at [stage]"
	var/path = "[out_dir]/[stage].ndjson"
	rustg_file_write("", path)
	var/list/buffer = list()
	for(var/region in regions)
		var/list/origin = origins[region]
		for(var/turf/tile as anything in regions[region])
			CHECK_TICK
			var/area/ground = tile.loc
			if((!ground.static_lighting || tile.space_lit) && !tile.rd_light_receiver())
				continue
			var/mutable_appearance/mask
			var/num_masks = 0
			for(var/mutable_appearance/under as anything in tile.underlays)
				if(under.icon == LIGHTING_ICON)
					mask = under
					num_masks++
			var/list/owners = list()
			if(!SSlighting.rd_native)
				for(var/datum/lighting_corner/corner in list(tile.lighting_corner_SW, tile.lighting_corner_SE, tile.lighting_corner_NW, tile.lighting_corner_NE))
					for(var/datum/light_source/source as anything in corner?.affecting)
						if(!source.effect_str?[corner] || !source.source_turf)
							continue
						var/turf/from = source.source_turf
						owners |= "[source.source_atom.type]@[from.x],[from.y],[from.z]"
			var/list/record = list("region" = region, "offset" = list(tile.x-origin[1], tile.y-origin[2], tile.z-origin[3]), "xyz" = rd_light_coords(tile),
				"turf" = "[tile.type]", "area" = "[ground.type]", "receiver" = tile.rd_light_receiver(), "state" = mask ? (mask.icon_state || "matrix") : "absent",
				"underlays" = num_masks, "matrix" = mask?.color, "plane" = mask?.plane, "luminosity" = tile.luminosity, "lumcount" = tile.get_lumcount(), "reaching" = owners)
			buffer += json_encode(record)
			if(length(buffer) >= 128)
				rustg_file_append("[jointext(buffer, "\n")]\n", path)
				buffer.Cut()
	if(length(buffer))
		rustg_file_append("[jointext(buffer, "\n")]\n", path)
/// Capture complete levels including empty space. The small dynamic probe uses its own scene.
/datum/controller/subsystem/rustdream_bench/proc/rd_lighting_level_census(list/report, obj/docking_port/mobile/port, datum/map_footprint/site)
	var/list/levels = list("ship" = port.z)
	for(var/datum/map_footprint/layer as anything in site.get_stack_footprints())
		levels["planet-[site.z_value - layer.z_value]"] = layer.z_value
	report["levels"] = levels
	report["dimensions"] = list(world.maxx, world.maxy)
	report["ship_port"] = rd_light_coords(get_turf(port))
	rustg_file_write(json_encode(report), "[out_dir]/scene.json")
	var/start = world.time
	var/quiet = 0
	while(quiet < 2 && world.time < start + 2 MINUTES)
		sleep(world.tick_lag)
		if(SSlighting.rd_native)
			quiet = SSlighting.rd_render_idle_tick >= start && !RD_CALL("rd_light_pending")() ? quiet + 1 : 0
		else
			quiet = !length(SSlighting.current_sources) && !length(SSlighting.sources_queue) && !length(SSlighting.corners_queue) && !length(SSlighting.objects_queue) ? quiet + 1 : 0
	report["settled"] = quiet >= 2
	report["census_wait_ds"] = world.time - start
	// One immutable game tick. Yielding while scanning would combine snapshots of
	// different owners and fixtures. Keep memory bounded to one encoded scanline.
	var/snapshot_tick = world.time
	var/list/overlay_owners = rd_census_overlay_owners()
	rd_lighting_site_diagnostics(site, out_dir)
	var/list/hulls = list()
	for(var/obj/structure/overmap/ship/hull as anything in SSovermap.simulated_ships)
		if(hull.shuttle)
			hulls += list(list("[hull.source_template?.type]", hull.theme, rd_light_coords(get_turf(hull.shuttle))))
	report["hulls"] = hulls
	for(var/region in levels)
		var/z = levels[region]
		var/path = "[out_dir]/[region].ndjson"
		rustg_file_write("", path)
		rustg_file_write("", "[out_dir]/sources-[region].ndjson")
		rustg_file_write("", "[out_dir]/fixtures-[region].ndjson")
		for(var/y in 1 to world.maxy)
			var/list/scanline = list()
			var/list/emitters = list()
			var/list/fixtures = list()
			for(var/x in 1 to world.maxx)
				var/turf/tile = locate(x, y, z)
				if(tile.rd_light_registered || tile.light || length(tile.contents))
					emitters += rd_census_emitters_on(tile)
				for(var/obj/machinery/light/fixture in tile.contents)
					fixtures += list(rd_census_fixture(tile, fixture))
				var/masks = 0
				var/mutable_appearance/mask
				for(var/mutable_appearance/under as anything in tile.underlays)
					if(under.icon == LIGHTING_ICON)
						mask = under
						masks++
				var/list/colors
				var/receiver = tile.rd_light_receiver()
				if(receiver)
					if(SSlighting.rd_native)
						var/list/published = tile.rd_light_colors()
						colors = published?.Copy(2)
					else
						colors = list()
						for(var/datum/lighting_corner/corner as anything in list(tile.lighting_corner_SW, tile.lighting_corner_SE, tile.lighting_corner_NW, tile.lighting_corner_NE))
							colors += list(corner?.cache_r || 0, corner?.cache_g || 0, corner?.cache_b || 0)
				var/area/ground = tile.loc
				scanline += list(list("[tile.type]", "[ground.type]", tile.get_lumcount(), colors, !!tile.lighting_object, receiver, masks,
					mask ? (mask.icon_state || "matrix") : "absent", tile.luminosity, mask?.color, tile.light_range, tile.icon_state, ground.base_lighting_color, tile.dynamic_lumcount, overlay_owners[tile]))
			rustg_file_append("[json_encode(scanline)]\n", path)
			if(length(fixtures))
				rustg_file_append("[json_encode(fixtures)]\n", "[out_dir]/fixtures-[region].ndjson")
			if(length(emitters))
				rustg_file_append("[json_encode(emitters)]\n", "[out_dir]/sources-[region].ndjson")
	report["snapshot_ticks"] = world.time - snapshot_tick
	if(report["snapshot_ticks"])
		rd_lighting_errors += "Census unexpectedly yielded"
	report["fixture_repeat"] = rd_census_test_repeat_fixture(port)
	if(!report["fixture_repeat"]["passed"])
		rd_lighting_errors += "No lit Goon fixture survived 1000 repeat updates with its original switchcount and bulb status"
	report["completed"] = TRUE

/// Exercise an ordinary lit fixture after collecting the map so a failure cannot taint the census.
/proc/rd_census_test_repeat_fixture(obj/docking_port/mobile/port)
	for(var/turf/tile as anything in port.return_ordered_turfs(port.x, port.y, port.z, port.dir))
		if(!tile || !port.shuttle_areas[tile.loc])
			continue
		for(var/obj/machinery/light/fixture in tile)
			if(!fixture.on || fixture.status != LIGHT_OK || !fixture.has_power() || !fixture.light_on || !fixture.light_range || !fixture.light_power)
				continue
			var/list/result = list("coords" = rd_light_coords(tile), "type" = "[fixture.type]", "calls" = 1000,
				"before_switchcount" = fixture.switchcount, "before_status" = fixture.status)
			for(var/i in 1 to 1000)
				fixture.update()
			result["after_switchcount"] = fixture.switchcount
			result["after_status"] = fixture.status
			result["passed"] = fixture.on && fixture.switchcount == result["before_switchcount"] && fixture.status == result["before_status"]
			return result
	return list("passed" = FALSE, "calls" = 0, "error" = "No working, lit, powered fixture on the Goon")

/proc/rd_census_emitter(turf/tile, atom/lamp)
	var/atom/top = ismovable(lamp.loc) ? lamp.loc : lamp
	var/list/offset = calculate_light_offset(top)
	return list(tile.x, tile.y, tile.z, "[lamp.type]", lamp.light_range, lamp.light_power, lamp.light_color,
		lamp.light_height, lamp.light_dir, lamp.light_angle, offset[1], offset[2], "[top.type]")

/// Lighting-level censuses pin each roll at its point of use. The global stream may be
/// consumed by unrelated callbacks any time the map loader yields.
GLOBAL_VAR(rd_census_seed)

/proc/rd_census_releases_pending()
	for(var/list/packet as anything in SSmapping.lists_to_reserve)
		if(length(packet))
			return TRUE
	return FALSE

/proc/rd_census_seed_roll(atom/place, salt)
	if(!GLOB.rd_census_seed)
		return
	// Under 2^24 for the benchmark maps, so DM can represent every seed exactly.
	rand_seed(GLOB.rd_census_seed + place.x * 1009 + place.y * 9173 + place.z * 65537 + salt)

/datum/controller/subsystem/overmap/setup_trader_outposts()
	if(!GLOB.rd_census_seed)
		return ..()
	// The physical reservation allocator is first-fit. Load each band in fixed order.
	var/list/outposts = list(/obj/structure/overmap/trader_outpost/black_market, /obj/structure/overmap/trader_outpost/outfitter, /obj/structure/overmap/trader_outpost/general)
	for(var/band in list(ZONE_RED, ZONE_YELLOW, ZONE_GREEN))
		rand_seed(GLOB.rd_census_seed + band)
		var/turf/spot = get_unused_overmap_square_in_zone_band(band, tries = 10000)
		if(!spot)
			CRASH("No free overmap tile for benchmark trader band [band]")
		var/path = outposts[ZONE_RED - band + 1]
		var/obj/structure/overmap/trader_outpost/trader = new path(spot)
		trader.load_level()

/datum/controller/subsystem/npc_ships/initialize_pirates()
	if(!GLOB.rd_census_seed)
		return ..()
	if(initialized_pirates)
		return
	var/list/ships = list(/obj/structure/overmap/ship/npc/pirate/skeleton, /obj/structure/overmap/ship/npc/pirate/lustrous, /obj/structure/overmap/ship/npc/pirate/interdyne, /obj/structure/overmap/ship/npc/pirate/grey)
	for(var/i in 1 to length(ships))
		rand_seed(GLOB.rd_census_seed + i)
		if(!spawn_pirate(ships[i], (i % 2) ? ZONE_RED : ZONE_YELLOW))
			CRASH("Could not create benchmark hull [ships[i]]")
	initialized_pirates = TRUE

/// A live light overlay records its holder and its exact affected tiles independently of
/// complex lighting. Read it once per component before snapshotting the immutable tick.
/proc/rd_census_overlay_owners()
	var/list/result = list()
	for(var/datum/component/overlay_lighting/glow)
		if(!length(glow.affected_turfs))
			continue
		var/atom/owner = glow.parent
		var/atom/holder = glow.current_holder
		var/turf/origin = get_turf(holder)
		var/list/entry = list("[owner?.type]", "[holder?.type]", origin?.x, origin?.y, origin?.z, glow.lum_power)
		for(var/turf/lit as anything in glow.affected_turfs)
			LAZYADD(result[lit], list(entry))
	return result

/proc/rd_census_fixture(turf/tile, obj/machinery/light/fixture)
	var/area/room = fixture.get_room_area()
	return list("xyz" = rd_light_coords(tile), "type" = "[fixture.type]", "dir" = fixture.dir,
		"status" = fixture.status, "on" = fixture.on, "switchcount" = fixture.switchcount, "light_on" = fixture.light_on,
		"range" = fixture.light_range, "power" = fixture.light_power, "color" = fixture.light_color,
		"machine_stat" = fixture.machine_stat, "power_mode" = fixture.use_power, "area_power_light" = room?.power_light,
		"area_lightswitch" = room?.lightswitch, "low_power" = fixture.low_power_mode,
		"major_emergency" = fixture.major_emergency, "nightshift" = fixture.nightshift_enabled)

/// Record the real owner even when the complex source is carried by another atom.
/proc/rd_census_emitters_on(turf/tile)
	var/list/sources = list()
	if(tile.rd_light_registered || tile.light)
		sources += list(rd_census_emitter(tile, tile))
	for(var/atom/movable/item as anything in tile.contents)
		if(item.rd_light_registered || item.light)
			sources += list(rd_census_emitter(tile, item))
		if(SSlighting.rd_native)
			for(var/atom/movable/carried as anything in item.rd_carried_lights)
				sources += list(rd_census_emitter(tile, carried))
		else
			for(var/datum/light_source/light as anything in item.light_sources)
				if(light.source_atom != item && light.source_turf == tile)
					sources += list(rd_census_emitter(tile, light.source_atom))
	return sources

/// Compare the settled legacy footprint with a fresh, nondestructive DM view from each arena lamp.
/proc/rd_lighting_site_diagnostics(datum/map_footprint/site, out_dir)
	var/list/spots = list(list(8, 57), list(7, 58))
	var/list/cave = list()
	for(var/list/offset as anything in spots)
		var/turf/tile = locate(site.low_x + offset[1], site.low_y + offset[2], site.z_value)
		var/list/owners = list()
		for(var/datum/component/overlay_lighting/glow)
			if(tile in glow.affected_turfs)
				var/atom/owner = glow.parent
				var/atom/holder = glow.current_holder
				var/turf/holder_tile = get_turf(holder)
				owners += list(list("[owner.type]", "[holder.type]", holder_tile?.x, holder_tile?.y, holder_tile?.z, glow.lum_power))
		cave += list(list("xy" = list(tile.x, tile.y), "type" = "[tile.type]", "dynamic" = tile.dynamic_lumcount, "owners" = owners,
			"raw_static" = rd_lighting_static_average(tile), "total" = tile.get_lumcount()))
	var/list/arena = list()
	for(var/obj/effect/light_emitter/lamp in world)
		var/turf/origin = get_turf(lamp)
		if(origin?.z != site.z_value || origin.x < site.low_x || origin.x > site.high_x || origin.y < site.low_y || origin.y > site.high_y || !istype(origin.loc, /area/ruin/unpowered/hierophant))
			continue
		var/list/seen = list()
		var/reach = CEILING(lamp.light_range, 1)
		var/old_lum = origin.luminosity
		origin.luminosity = reach
		for(var/turf/sample in view(reach, origin))
			if(!IS_OPAQUE_TURF(sample))
				seen[sample] = TRUE
		origin.luminosity = old_lum
		var/list/edges = list()
		for(var/turf/edge in RANGE_TURFS(reach, origin))
			if(edge.loc == origin.loc || !edge.lighting_object)
				continue
			var/list/corners = list(edge.lighting_corner_SW, edge.lighting_corner_SE, edge.lighting_corner_NW, edge.lighting_corner_NE)
			var/list/provenance = list()
			for(var/i in 1 to 4)
				var/dx = (i == 1 || i == 3) ? -1 : 1
				var/dy = i <= 2 ? -1 : 1
				var/fresh = !!(seen[edge] || seen[locate(edge.x + dx, edge.y, edge.z)] || seen[locate(edge.x, edge.y + dy, edge.z)] || seen[locate(edge.x + dx, edge.y + dy, edge.z)])
				var/datum/lighting_corner/corner = corners[i]
				var/strength = lamp.light?.effect_str?[corner]
				provenance += list(list(fresh, strength, corner?.lum_r, corner?.lum_g, corner?.lum_b))
			edges += list(list(edge.x, edge.y, edge.dynamic_lumcount, rd_lighting_static_average(edge), provenance))
		arena += list(list("xy" = list(origin.x, origin.y), "range" = lamp.light_range, "power" = lamp.light_power, "height" = lamp.light_height, "edges" = edges))
	rustg_file_write(json_encode(list("cave" = cave, "arena" = arena)), "[out_dir]/lighting-sites.json")

/// Unclipped brightness so a bright white corner cannot conceal a missing source.
/proc/rd_lighting_static_average(turf/tile)
	if(SSlighting.rd_native)
		return RD_CALL("rd_light_lum")(tile, 0, 64, 0) * 64
	var/total = 0
	for(var/datum/lighting_corner/corner in list(tile.lighting_corner_NE, tile.lighting_corner_SE, tile.lighting_corner_SW, tile.lighting_corner_NW))
		total += corner.lum_r + corner.lum_b + corner.lum_g
	return total / 12

#endif
