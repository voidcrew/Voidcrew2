#ifdef RUSTDREAM_BENCH
/// The lead's paired worlds use the same DMB and seed, changing only the lighting capability.
GLOBAL_VAR(rd_lighting_boot_start)

/world/New()
	GLOB.rd_lighting_boot_start = world.realtime
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job) && (job["mode"] in list("lighting", "lighting_levels")) && job["base_seed"])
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
	for(var/region in levels)
		var/z = levels[region]
		var/path = "[out_dir]/[region].ndjson"
		rustg_file_write("", path)
		for(var/y in 1 to world.maxy)
			var/list/scanline = list()
			var/list/emitters = list()
			for(var/x in 1 to world.maxx)
				var/turf/tile = locate(x, y, z)
				if(tile.rd_light_registered || tile.light)
					emitters += list(rd_census_emitter(tile, tile))
				for(var/atom/movable/item as anything in tile.contents)
					if(item.rd_light_registered || item.light)
						emitters += list(rd_census_emitter(tile, item))
					for(var/atom/movable/lamp as anything in item.rd_carried_lights)
						emitters += list(rd_census_emitter(tile, lamp))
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
					mask ? (mask.icon_state || "matrix") : "absent", tile.luminosity, mask?.color, tile.light_range, tile.icon_state, ground.base_lighting_color))
				CHECK_TICK
			rustg_file_append("[json_encode(scanline)]\n", path)
			if(length(emitters))
				rustg_file_append("[json_encode(emitters)]\n", "[out_dir]/sources-[region].ndjson")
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
	return list(tile.x, tile.y, tile.z, "[lamp.type]", lamp.light_range, lamp.light_power, lamp.light_color)
#endif
