#ifdef RUSTDREAM_BENCH
/// Configure before subsystem OnConfigLoad hooks latch the lighting and cleanup settings.
/datum/controller/master/OnConfigLoad()
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job) && ((job["mode"] in list("mycelial_dm", "mycelial_recipe", "viewport_tour")) || (job["mode"] == "connected_round" && (length(job["response_planets"]) || length(job["response_concurrent"])) && !job["stock_connected"])))
			CONFIG_SET(number/rustdream_native_lighting, 1)
			CONFIG_SET(flag/rustdream_checked_unload, TRUE)
			CONFIG_SET(flag/rustdream_recipe_planets, job["mode"] != "mycelial_dm")
	return ..()

/datum/controller/subsystem/rustdream_bench
	var/list/mycelial_phases
	var/mycelial_realize_stage
	var/mycelial_realize_start_ms
	var/mycelial_course
	var/mycelial_stop_air = FALSE
	var/mycelial_holds_air = FALSE
	var/list/mycelial_edit_orders

	/// Retain the submitted lists until after the dock timer stops so preview can replay the job.
	var/list/mycelial_inputs

/datum/controller/subsystem/rustdream_bench/proc/mycelial_realization_stage(stage)
	if(!mycelial_phases)
		return
	var/now = rustg_time_milliseconds("bench_build")
	if(mycelial_realize_stage)
		mycelial_phases["[mycelial_realize_stage]_ms"] = now - mycelial_realize_start_ms
	mycelial_realize_stage = stage
	mycelial_realize_start_ms = now
	current_stage = stage || "docks_and_lighting"

/// Disaggregate the previous pre_terrain label while the authored replay is timed.
/world/incrementMaxZ()
	var/list/phases = SSrustdream_bench?.mycelial_phases
	if(!phases)
		return ..()
	var/previous = SSrustdream_bench.current_stage
	SSrustdream_bench.current_stage = "z_growth"
	var/start = rustg_time_milliseconds("bench_build")
	. = ..()
	phases["grow_z_ms"] += rustg_time_milliseconds("bench_build") - start
	SSrustdream_bench.current_stage = previous

/datum/controller/subsystem/mapping/update_plane_tracking(datum/space_level/update_with)
	var/list/phases = SSrustdream_bench?.mycelial_phases
	if(!phases)
		return ..()
	var/previous = SSrustdream_bench.current_stage
	SSrustdream_bench.current_stage = "plane_tracking"
	var/start = rustg_time_milliseconds("bench_build")
	. = ..()
	phases["plane_tracking_ms"] += rustg_time_milliseconds("bench_build") - start
	SSrustdream_bench.current_stage = previous

/datum/planet_recipe/mycelial_abyss/export_inputs(datum/worldgen_v2/mycelial_abyss/generator, list/document, datum/rd_planet_plan/plan)
	. = ..()
	if(SSrustdream_bench?.mycelial_phases && !SSrustdream_bench.mycelial_course)
		SSrustdream_bench.mycelial_inputs = .

/// These wrappers measure the same authored generator on both paths, including its yields.
/datum/worldgen_v2/mycelial_abyss/plan(seed, size = 123, throttled = FALSE)
	var/list/phases = SSrustdream_bench?.mycelial_phases
	if(!phases)
		return ..()
	var/start = rustg_time_milliseconds("bench_build")
	. = ..()
	phases["plan_ms"] = rustg_time_milliseconds("bench_build") - start
	phases["plan_seed"] = plan_seed
	phases["plan_size"] = plan_size

/datum/worldgen_v2/mycelial_abyss/realize_stack(datum/map_footprint/primary_fp, list/datum/space_level/levels, list/area/layer_areas, zone_band = ZONE_GREEN, throttled = TRUE)
	var/list/phases = SSrustdream_bench?.mycelial_phases
	if(!phases)
		return ..()
	var/start = rustg_time_milliseconds("bench_build")
	. = ..()
	phases["dm_realization_ms"] = rustg_time_milliseconds("bench_build") - start

/datum/worldgen_v2/mycelial_abyss/populate_flora_stack(ox, oy, z1_val, z2_val, z3_val, size, zone_band = ZONE_GREEN, throttled = TRUE)
	var/list/phases = SSrustdream_bench?.mycelial_phases
	if(!phases)
		return ..()
	var/start = rustg_time_milliseconds("bench_build")
	. = ..()
	phases["flora_excluding_landmarks_ms"] = rustg_time_milliseconds("bench_build") - start - phases["landmarks_ms"]

/datum/worldgen_v2/mycelial_abyss/populate_landmarks_stack(ox, oy, z1_val, z2_val, z3_val, size, zone_band, list/reserved_z1, list/reserved_z2, list/reserved_z3)
	var/list/phases = SSrustdream_bench?.mycelial_phases
	if(!phases)
		return ..()
	var/start = rustg_time_milliseconds("bench_build")
	. = ..()
	phases["landmarks_ms"] = rustg_time_milliseconds("bench_build") - start
	phases["landmarks"] = .

/datum/worldgen_v2/mycelial_abyss/register_fauna_spawns(ox, oy, z1_val, z2_val, z3_val, size, zone_band = ZONE_GREEN)
	var/list/phases = SSrustdream_bench?.mycelial_phases
	if(!phases)
		return ..()
	var/start = rustg_time_milliseconds("bench_build")
	. = ..()
	phases["fauna_ms"] = rustg_time_milliseconds("bench_build") - start

/datum/controller/subsystem/rustdream_bench/proc/run_mycelial_recipe()
	var/list/job = json_decode(file2text("data/rustdream_bench_job.json"))
	mycelial_course = job["mycelial_course"]
	var/list/report = list("mode" = mode, "seed" = base_seed, "zone_band" = ZONE_RED,
		"recipe_enabled" = CONFIG_GET(flag/rustdream_recipe_planets),
		"native_lighting" = !!SSlighting.rd_native, "checked_unload" = CONFIG_GET(flag/rustdream_checked_unload),
		"subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()),
		"boot_runtimes" = GLOB.total_runtimes, "log_directory" = GLOB.log_directory)
	var/list/errors = list()
	report["errors"] = errors
	var/outcome = mycelial_run_course(report, errors, job)
	if(outcome != TRUE)
		errors += outcome || "Mycelial course ended before completion"
	mycelial_resume_air()
	mycelial_phases = null
	report["total_runtimes"] = GLOB.total_runtimes
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	sleep(2)
	shutdown()


/datum/controller/subsystem/rustdream_bench/proc/mycelial_run_course(list/report, list/errors, list/job)
	if(!report["native_lighting"] || !report["checked_unload"] || (report["recipe_enabled"] != (mode == "mycelial_recipe")))
		return "Benchmark configuration did not take effect"
	if(!mycelial_course)
		return mycelial_lifecycle(report, errors)
	else
		var/timing_first = mycelial_course == "timing_and_equivalence"
		var/proof = mycelial_course == "equivalence" || timing_first
		if(!proof && mycelial_course != "timing")
			return "Unknown Mycelial course [mycelial_course]"
		var/list/seeds = proof ? job["proof_seeds"] : list(base_seed)
		if(!length(seeds))
			return "The equivalence course requires seeds"
		busy_marks = list()
		busy_seeds = list()
		var/list/setup = busy_prepare_round(report)
		var/list/residents = setup?[3]
		if(length(residents) != 3)
			return "Expected three resident planets"
		report["course"] = mycelial_course
		report["runs"] = list()
		meter_all_plans = !proof || timing_first
		mc_windows = list()
		if(meter_all_plans)
			begin_measurement("busy_idle")
			RD_CALL("rd_test_level_sample")("mycelial_idle_start")
			sleep(15 SECONDS)
			end_measurement()
			RD_CALL("rd_test_level_sample")("mycelial_idle_end")
			rustg_file_write(json_encode(tick_samples), "[out_dir]/idle-ticks.json")
		if(timing_first)
			mycelial_course = "timing"
			var/list/timing = list("mode" = mode, "seed" = base_seed, "native_lighting" = report["native_lighting"],
				"checked_unload" = report["checked_unload"], "recipe_enabled" = report["recipe_enabled"])
			report["timing"] = timing
			WRITE_LOG(GLOB.worldgen_log, "MYCELIAL_TIMING_BEGIN seed=[base_seed] mode=[mode]")
			var/timing_result = mycelial_lifecycle(timing, errors)
			if(timing_result != TRUE)
				return timing_result
			WRITE_LOG(GLOB.worldgen_log, "MYCELIAL_TIMING_END seed=[base_seed] mode=[mode]")
			mycelial_course = "equivalence"
			meter_all_plans = FALSE
		for(var/seed in seeds)
			base_seed = seed
			var/list/case = list("mode" = mode, "seed" = seed, "native_lighting" = report["native_lighting"],
				"checked_unload" = report["checked_unload"], "recipe_enabled" = report["recipe_enabled"])
			report["runs"] += list(case)
			WRITE_LOG(GLOB.worldgen_log, "MYCELIAL_CASE_BEGIN seed=[seed] mode=[mode]")
			var/case_result = mycelial_lifecycle(case, errors, proof && job["trace_release_writers"])
			if(case_result != TRUE)
				return case_result
			WRITE_LOG(GLOB.worldgen_log, "MYCELIAL_CASE_END seed=[seed] mode=[mode]")
			rustg_file_write(json_encode(report), "[out_dir]/summary.json")
			if(length(errors))
				break
		report["mc_windows"] = mc_windows
		for(var/obj/structure/overmap/planet/resident as anything in residents)
			if(!resident.loaded || !resident.footprint)
				errors += "Resident unloaded during the course"
	return TRUE
/// The ordinary SSair fire can pause between stages. Stop immediately after
/// a completed cycle so a yielding coordinate scan cannot straddle cycles.
/datum/controller/subsystem/air/fire(resumed = FALSE)
	. = ..()
	if(SSrustdream_bench?.mycelial_stop_air && can_fire && state == SS_RUNNING && currentpart == SSAIR_PIPENETS)
		SSrustdream_bench.mycelial_stop_air = FALSE
		SSrustdream_bench.mycelial_holds_air = TRUE
		can_fire = FALSE

/datum/controller/subsystem/rustdream_bench/proc/mycelial_air_boundary()
	if(!SSair.can_fire && !mycelial_holds_air)
		return null
	mycelial_stop_air = TRUE
	mycelial_holds_air = FALSE
	SSair.can_fire = TRUE
	var/deadline = world.time + 60 SECONDS
	while(mycelial_stop_air && world.time < deadline)
		sleep(world.tick_lag)
	if(!mycelial_holds_air)
		return null
	return SSair.times_fired

/datum/controller/subsystem/rustdream_bench/proc/mycelial_resume_air()
	mycelial_stop_air = FALSE
	if(mycelial_holds_air)
		SSair.can_fire = TRUE
		mycelial_holds_air = FALSE

/proc/rd_mycelial_air_direction(turf/here, turf/there)
	if(here.z == there.z)
		return get_dir(here, there)
	return there.z > here.z ? UP : DOWN

/datum/controller/subsystem/rustdream_bench/proc/mycelial_lifecycle(list/report, list/errors, trace_release_writers = FALSE)
	var/obj/structure/overmap/planet/contact = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/mycelial_abyss, 1, ZONE_RED, strict_band = TRUE)
	if(!contact || contact.loaded || length(GLOB.clients))
		return "Expected a new headless red-band contact"
	contact.worldgen_seed = base_seed
	if(mycelial_course == "equivalence")
		report["before_build_air_cycle"] = mycelial_air_boundary()
		if(isnull(report["before_build_air_cycle"]))
			return "Unable to synchronize atmosphere at before_build_air_cycle"
	rand_seed(base_seed)
	sleep(world.tick_lag)
	mycelial_phases = list()
	report["authored"] = mycelial_phases
	begin_measurement("build")
	if(mycelial_course == "timing")
		RD_CALL("rd_test_level_sample")("mycelial_build_start")
	var/problem = contact.load_level()
	report["dock_ms"] = rustg_time_milliseconds("bench_build")
	sleep(world.tick_lag)
	end_measurement()
	if(mycelial_course == "timing")
		RD_CALL("rd_test_level_sample")("mycelial_build_end")
		rustg_file_write(json_encode(tick_samples), "[out_dir]/build-ticks.json")
	report["build_ticks"] = summarize_ticks(tick_samples)
	report["build_stages"] = stage_records.Copy()
	report["lighting_settle_ms"] = lighting_settle_ms
	report["ready_runtimes"] = GLOB.total_runtimes
	if(mycelial_inputs)
		rustg_file_write(json_encode(mycelial_inputs), "[out_dir]/recipe-inputs.json")
		mycelial_inputs = null
	mycelial_phases = null
	if(problem || !contact.loaded || !contact.footprint?.contains_turf(contact.reserve_dock?.loc) || !contact.footprint.contains_turf(contact.reserve_dock_secondary?.loc))
		return "Failed to reach both docks: [problem]"
	contact.cancel_despawn_timer()
	report["recipe_metrics"] = contact.rd_stack_last_metrics
	report["rd_native_ground"] = !!contact.rd_native_ground
	if(islist(contact.rd_stack_last_metrics) != !!report["recipe_enabled"] || !!contact.rd_authored_recipe_ground != !!report["recipe_enabled"])
		errors += "Build path did not match requested mode"

	var/datum/map_footprint/root = contact.footprint
	var/datum/map_zone/zone = contact.mapzone
	var/key = contact.planet_key
	var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[key]
	var/slot = root.slot_index
	var/list/docks = list()
	for(var/obj/docking_port/stationary/port as anything in list(contact.reserve_dock, contact.reserve_dock_secondary))
		docks += list(list(port.x - root.low_x, port.y - root.low_y, port.z - root.z_value, port.dir, port.width, port.height))
	report["docks"] = docks

	// Pending smoothing can change icon_state and the junction after the ready signal.
	// Wait outside the build window and check the snapshot for queued cells as well.
	var/smooth_start = world.time
	while(rd_census_smoothing_pending() && world.time < smooth_start + 20 SECONDS)
		sleep(world.tick_lag)
	if(mycelial_course == "equivalence")
		SSair.process_adjacent_rebuild(TRUE)
		report["settled_air_cycle"] = mycelial_air_boundary()
		if(isnull(report["settled_air_cycle"]))
			return "Unable to synchronize atmosphere at settled_air_cycle"
	report["smoothing_wait_ds"] = world.time - smooth_start
	var/list/layers = list()
	var/list/bounds = list()
	var/depth = 0
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		depth++
		bounds += list(list(layer.low_x, layer.low_y, layer.high_x, layer.high_y, layer.z_value))
		if(mycelial_course == "timing")
			continue
		var/list/counts = mycelial_capture_depth(layer, depth, tracker, mycelial_course ? "[base_seed]-settled-" : "")
		if(mycelial_course == "equivalence")
			counts["vertical"] = RD_CALL("rd_vertical_stats")(layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height())
		layers += list(counts)
		if(counts["queued"])
			errors += "Depth [depth] still has [counts["queued"]] queued cells at capture"
	report["layers"] = layers
	report["bounds"] = bounds
	if(mycelial_course == "equivalence")
		mycelial_edit_orders = list()
		report["edits"] = mycelial_edits(root)
		report["old_air_order"] = mycelial_edit_orders
		mycelial_edit_orders = null
		mycelial_settle(root)
		SSair.process_adjacent_rebuild(TRUE)
		for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
			mycelial_capture_depth(layer, layer.stack_index, tracker, "[base_seed]-after_change-")
		report["edited_air_cycle"] = mycelial_air_boundary()
		if(isnull(report["edited_air_cycle"]))
			return "Unable to synchronize atmosphere at edited_air_cycle"
		report["edited_layers"] = list()
		for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
			var/list/after = mycelial_capture_depth(layer, layer.stack_index, tracker, "[base_seed]-edited-")
			after["vertical"] = RD_CALL("rd_vertical_stats")(layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height())
			report["edited_layers"] += list(after)
			if(after["queued"])
				errors += "Queued smoothing after edits at depth [layer.stack_index]"
		mycelial_resume_air()
	if(depth != 3 || !tracker)
		errors += "Expected three depths and one live fauna tracker"
	var/list/climates = list()
	for(var/area/region as anything in contact.weather_site?.owned_areas)
		climates += "[region.type]"
	report["weather_areas"] = climates
	rustg_file_write(json_encode(report), "[out_dir]/ready.json")

	sleep(world.tick_lag)
	begin_measurement("release")
	if(mycelial_course == "timing")
		RD_CALL("rd_test_level_sample")("mycelial_release_start")
	else if(trace_release_writers)
		RD_CALL("rd_test_trace_marker")("mycelial_release_start")
	report["unload_return"] = contact.unload_level()
	report["release_ms"] = rustg_time_milliseconds("bench_build")
	if(trace_release_writers)
		RD_CALL("rd_test_trace_marker")("mycelial_release_end")
	sleep(world.tick_lag)
	end_measurement()
	if(mycelial_course == "timing")
		RD_CALL("rd_test_level_sample")("mycelial_release_end")
		rustg_file_write(json_encode(tick_samples), "[out_dir]/release-ticks.json")
	report["release_ticks"] = summarize_ticks(tick_samples)
	report["slot_returned"] = !zone.taken || !zone.slots[slot]
	report["tracker_removed"] = !SSplanet_mobs.tracked_planets[key]
	report["release_runtimes"] = GLOB.total_runtimes
	if(!report["unload_return"] || !report["slot_returned"] || !report["tracker_removed"] || contact.loaded || contact.footprint || contact.mapzone)
		errors += "Release retained the lease, tracker or footprint"
	var/list/remains = list()
	for(var/list/rect as anything in bounds)
		var/dirty = 0
		var/scanned = 0
		var/holders = 0
		var/members = 0
		for(var/y in rect[2] to rect[4])
			for(var/x in rect[1] to rect[3])
				var/turf/tile = locate(x, y, rect[5])
				scanned++
				if(tile.type != /turf/open/space/basic || tile.loc != GLOB.areas_by_type[world.area])
					dirty++
				for(var/atom/movable/member as anything in tile.contents)
					if(istype(member, /obj/effect/abstract/z_holder))
						holders++
					if(!isobserver(member) && member != tile.lighting_object)
						members++
			CHECK_TICK
		var/list/remnant = list("z" = rect[5], "scanned" = scanned, "dirty_turfs" = dirty, "holders" = holders, "members" = members)
		if(mycelial_course == "equivalence")
			remnant["vertical"] = RD_CALL("rd_vertical_stats")(rect[5], rect[1], rect[2], rect[3]-rect[1]+1, rect[4]-rect[2]+1)
		remains += list(remnant)
		if(dirty || holders || members)
			errors += "Release of z[rect[5]] retained [dirty] turfs, [holders] shaft holders and [members] movables"
	report["post_release"] = remains
	return TRUE

/// Gas IDs key the mole counts. Nine significant digits round-trip DM floats.
/proc/rd_mycelial_air(turf/open/tile, list/shared_cache)
	var/datum/gas_mixture/air = tile.return_air_readonly()
	if(!air)
		return null
	var/list/contents = shared_cache[air]
	var/is_shared = !!tile.has_shared_planet_air()
	if(!contents)
		var/list/composition = list()
		for(var/gas in air.gases)
			composition["[gas]"] = num2text(air.gases[gas][MOLES], 9)
		contents = list(num2text(air.temperature, 9), num2text(air.volume, 9), composition)
		if(is_shared)
			shared_cache[air] = contents
	return list(tile.planetary_atmos, is_shared, contents)

/datum/controller/subsystem/rustdream_bench/proc/mycelial_capture_depth(datum/map_footprint/layer, depth, datum/planet_mob_tracker/tracker, prefix = "")
	var/list/types = list()
	var/list/areas = list()
	var/list/connectors = list()
	var/list/objects = list()
	var/list/bosses = list()
	var/list/indices = new/list(layer.get_width() * layer.get_height())
	var/list/state_to_id = list()
	var/list/palette = list()
	var/list/shared_cache = list()
	var/list/icon_cache = list()
	var/shafts = 0
	var/water = 0
	var/walls = 0
	var/visible_lower = 0
	var/projected = 0
	var/eligible = 0
	var/shared_air = 0
	var/spawns = 0
	var/queued = 0
	var/index = 0
	for(var/y in layer.low_y to layer.high_y)
		for(var/x in layer.low_x to layer.high_x)
			var/turf/tile = locate(x, y, layer.z_value)
			var/area/region = tile.loc
			types["[tile.type]"]++
			areas["[region.type]"]++
			if(isopenspaceturf(tile))
				shafts++
				var/turf/below = GET_TURF_BELOW(tile)
				var/area/overmap_encounter/planetoid/lower = below?.loc
				if(istype(lower) && lower.project_shaft_wash)
					eligible++
					if(below in tile.vis_contents)
						visible_lower++
					if(lower.projected_wash && (lower.projected_wash in tile.vis_contents))
						projected++
			if(istype(tile, /turf/open/water/mycelial))
				water++
			if(istype(tile, /turf/closed/mineral/mycelial))
				walls++
			if(tracker?.surface_spawn_turfs?[tile])
				spawns++
			if(tile.smoothing_flags & SMOOTH_QUEUED)
				queued++
			var/list/air
			if(isopenturf(tile))
				var/turf/open/floor = tile
				if(floor.has_shared_planet_air())
					shared_air++
				air = rd_mycelial_air(floor, shared_cache)

			var/icon_value = tile.icon
			var/icon_id = isnull(icon_value) ? null : "[icon_value]"
			if(istype(icon_value, /icon))
				if(!icon_cache[icon_value])
					icon_cache[icon_value] = md5(icon2base64(icon_value))
				icon_id = "icon-md5-[icon_cache[icon_value]]"
			var/matrix/m = tile.transform
			var/list/transform = m ? list(num2text(m.a, 9), num2text(m.b, 9), num2text(m.c, 9), num2text(m.d, 9), num2text(m.e, 9), num2text(m.f, 9)) : null
			var/ore_type
			var/ore_amount
			var/mined_turf
			if(istype(tile, /turf/closed/mineral))
				var/turf/closed/mineral/rock = tile
				ore_type = rock.mineralType ? "[rock.mineralType]" : null
				ore_amount = rock.mineralAmt
				mined_turf = rock.turf_type ? "[rock.turf_type]" : null
			var/list/state = list("[tile.type]", "[region.type]", icon_id, tile.icon_state, tile.dir, tile.smoothing_junction,
				tile.pixel_x, tile.pixel_y, tile.pixel_w, tile.pixel_z, transform, tile.opacity, tile.density,
				list(tile.blocks_air, tile.initial_gas_mix, air), ore_type, ore_amount, mined_turf)
			if(prefix)
				var/edges = 0
				var/reciprocal = 0
				for(var/turf/neighbor as anything in tile.atmos_adjacent_turfs)
					var/direction = rd_mycelial_air_direction(tile, neighbor)
					edges |= direction
					if(tile in neighbor.atmos_adjacent_turfs)
						reciprocal |= direction
				state += list(num2text(tile.layer, 20), tile.plane, rd_bench_exact(rd_bench_overlay_rows(tile.overlays)), tile.smoothing_flags, list(edges, reciprocal))
			var/state_key = json_encode(state)
			var/state_id = state_to_id[state_key]
			if(!state_id)
				palette += list(state)
				state_id = length(palette)
				state_to_id[state_key] = state_id
			indices[++index] = state_id

			for(var/obj/item in tile)
				if(istype(item, /obj/structure) || istype(item, /obj/effect/overlay) || istype(item, /obj/item) || istype(item, /obj/machinery))
					objects["[item.type]"]++
				if(istype(item, /obj/structure/stairs/mycelial_root_ramp) || istype(item, /obj/structure/mycelial_updraft_chimney) || istype(item, /obj/structure/mycelial_cushion_cap) || istype(item, /obj/effect/overlay/mycelial_waterfall))
					connectors["[item.type]"]++
			for(var/mob/living/basic/mycelial_sovereign/boss in tile)
				var/turf/home = boss.home_turf
				bosses += list(list("x" = x - layer.low_x, "y" = y - layer.low_y, "in_sanctum" = istype(region, /area/overmap_encounter/planetoid/mycelial_sanctum),
					"home_x" = home?.x - layer.low_x, "home_y" = home?.y - layer.low_y, "home_z" = home?.z == tile.z))
		CHECK_TICK

	var/list/grid = list("depth" = depth, "width" = layer.get_width(), "height" = layer.get_height(), "origin" = list(layer.low_x, layer.low_y, layer.z_value),
		"fields" = list("turf", "area", "icon", "icon_state", "dir", "junction", "pixel_x", "pixel_y", "pixel_w", "pixel_z", "transform", "opacity", "density", "air", "mineralType", "mineralAmt", "turf_type"),
		"palette" = palette, "cells" = indices)
	if(prefix)
		grid["fields"] += list("layer", "plane", "overlays", "smoothing_flags", "air_links")
	rustg_file_write(json_encode(grid), "[out_dir]/[prefix]depth-[depth].json")
	return list("depth" = depth, "z" = layer.z_value, "cells" = index, "types" = types, "areas" = areas, "objects" = objects,
		"connectors" = connectors, "bosses" = bosses, "shafts" = shafts, "water" = water, "walls" = walls, "spawns" = spawns,
		"eligible_shafts" = eligible, "visible_lower_turfs" = visible_lower, "shafts_with_wash" = projected, "shared_air" = shared_air, "queued" = queued)
#endif
