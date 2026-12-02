GLOBAL_VAR(rd_installing_mineral)
GLOBAL_VAR(rd_parent_mineral)

/// A live template may yield between Initialize and pipeline construction.
/// Nested stamps can temporarily hold the same machine.
/obj/machinery/var/rd_template_atmos_pending = 0

/// The contact owns the speculative plan. A course never claims ground. A builder
/// detaches the plan before it first yields, so cancelling a course cannot free it.
/datum/rd_planet_plan
	var/job
	var/seed
	var/size
	var/band
	var/recipe
	var/list/info
	var/use_level_commit = FALSE
	var/list/committed_areas
	var/list/ruin_turfs
	var/list/courses = list()
	/// Local to the current template's InitializeAtoms call. Nested loads replace and restore it.
	var/list/template_corpses
	/// Actual visual requests from this ruin. The loader finishes them outside NPC construction.
	var/list/template_appearances
	var/deadline
	var/work_left

	var/datum/map_footprint/site
	var/area/overmap_encounter/planetoid/surface
	var/area/overmap_encounter/planetoid/cave/cave

/datum/rd_planet_plan/Destroy()
	finish_terrain_smoothing()
	if(job)
		RD_CALL("rd_job_free")(job)
		job = null
	courses = null
	template_corpses = null
	committed_areas = null
	ruin_turfs = null
	template_appearances = null
	site = null
	surface = null
	cave = null
	return ..()

/obj/structure/overmap/planet
	var/datum/rd_planet_plan/rd_prewarm
	var/datum/rd_planet_plan/rd_build
	var/rd_expiry
	var/rd_built = FALSE
	var/rd_native_ground = FALSE

/obj/structure/overmap/planet/proc/rd_prepare_plan()
	if(!is_terrain_planet() || !rd_has("planet", 2) || !rd_has("job"))
		return
	var/datum/planet/recipe = initial(planet.planet_template)
	var/size = min(initial(recipe.planet_size), MAP_SLOT_SIDE)
	var/band = clamp(get_effective_zone_band() - ZONE_GREEN, 0, 2)
	if(rd_prewarm && rd_prewarm.recipe == recipe && rd_prewarm.size == size && rd_prewarm.band == band)
		return rd_prewarm
	rd_drop_prewarm()
	var/datum/planet/definition = new recipe
	var/handle = definition.rd_type_handle(2)
	qdel(definition)
	if(!handle)
		return
	var/datum/rd_planet_plan/plan = new
	plan.use_level_commit = rd_can_commit_planet()
	plan.recipe = recipe
	plan.band = band
	plan.size = size
	plan.seed = rand(1, 16777215)
	plan.job = RD_CALL("rd_planet_submit")(handle, list("width" = size, "height" = size, "band" = band, "seed" = plan.seed, "deadline" = null))
	if(!plan.job)
		qdel(plan)
		return
	rd_prewarm = plan
	rd_expiry = addtimer(CALLBACK(src, PROC_REF(rd_drop_prewarm)), 2 MINUTES, TIMER_STOPPABLE)
	return plan

/obj/structure/overmap/planet/proc/rd_drop_prewarm()
	if(rd_expiry)
		deltimer(rd_expiry)
		rd_expiry = null
	QDEL_NULL(rd_prewarm)

/obj/structure/overmap/planet/proc/rd_acquire_plan(obj/structure/overmap/ship/waiting_ship)
	var/datum/rd_planet_plan/plan
	try
		plan = rd_prepare_plan()
		if(!plan)
			return
		rd_prewarm = null
		rd_drop_prewarm()
		plan.courses.Cut()
		if(rd_job_wait(plan.job) != RD_JOB_DONE)
			qdel(plan)
			return
		plan.info = RD_CALL("rd_planet_info")(plan.job)
		if(!islist(plan.info) || plan.info["width"] != plan.size || plan.info["height"] != plan.size || plan.info["levels"] != 1 || plan.info["tiles"] != plan.size * plan.size)
			throw EXCEPTION("Worker returned inconsistent planet dimensions")
	catch(var/exception/error)
		log_mapping("Planet [name] could not acquire a worker plan: [error]")
		qdel(plan)
		return
	// Terrain, area ownership, ruin filler/lighting, and final light updates each
	// visit the footprint. Replace the estimate with exact counts after ruins.
	plan.work_left = plan.info["tiles"] * 6 + plan.info["objects"] + plan.info["mobs"]
	// A coasting hull has a concrete next tile crossing. Stopped ships and
	// administrative loads use the ordinary ten-second landing target.
	var/until_move = waiting_ship?.movement_callback_id ? timeleft(waiting_ship.movement_callback_id) : 0
	plan.deadline = world.time + (until_move > 0 ? until_move : 10 SECONDS)
	return plan

/obj/structure/overmap/ship/proc/rd_plot_course(obj/structure/overmap/planet/destination)
	if(istype(destination))
		destination.rd_add_course(src)

/obj/structure/overmap/planet/proc/rd_add_course(datum/requester)
	if(loaded || loading || unloading)
		return
	try
		var/datum/rd_planet_plan/plan = rd_prepare_plan()
		if(plan)
			plan.courses[REF(requester)] = TRUE
	catch(var/exception/error)
		log_mapping("Prewarm declined for [name]: [error]")

/obj/structure/overmap/ship/proc/rd_leave_course(obj/structure/overmap/next_target, arrived = FALSE)
	var/obj/structure/overmap/planet/old = autopilot_dock_ref?.resolve()
	if(!istype(old) || !old.rd_prewarm || old == next_target)
		return
	old.rd_remove_course(src, arrived)

/obj/structure/overmap/planet/proc/rd_remove_course(datum/requester, arrived)
	if(!rd_prewarm)
		return
	rd_prewarm.courses -= REF(requester)
	// Docking dispatches asynchronously. Leave an unclaimed arrival to the TTL
	// if the approach is refused, and let a successful build take it immediately.
	if(!arrived && !length(rd_prewarm.courses))
		rd_drop_prewarm()

/// A wall-clock guard is needed on engines where tick_usage is sampled only at
/// tick boundaries. All builders share a start time, so simultaneous arrivals do
/// not each spend the full allowance. Estimated cost is refined from timed work.
/datum/rd_planet_plan/var/unit_ms = 0.05
/datum/rd_planet_plan/var/sample_tick = -1
/datum/rd_planet_plan/var/sample_start
/datum/rd_planet_plan/var/sample_units = 0

/datum/rd_planet_plan/proc/budget_due(units = 1)
	var/static/last_tick = -1
	if(last_tick != world.time)
		last_tick = world.time
		rustg_time_reset("rd_build_budget")
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.on_worldgen_slice_start()
#endif
	var/now = rustg_time_milliseconds("rd_build_budget")
	work_left = max(0, work_left - units)
	if(sample_tick != world.time || !sample_units)
		sample_tick = world.time
		sample_units = 0
		sample_start = now
	sample_units += units
	var/ticks_left = max(1, (deadline - world.time) / world.tick_lag)
	var/tick_ms = world.tick_lag * 100
	var/allowance = deadline <= world.time ? tick_ms * 0.35 : clamp(unit_ms * work_left / ticks_left, tick_ms * 0.08, tick_ms * 0.35)
	if(now < allowance && !TICK_CHECK)
		return
	if(sample_units && now > sample_start)
		unit_ms = 0.75 * unit_ms + 0.25 * (now - sample_start) / sample_units
	sample_units = 0
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.on_worldgen_slice_yield()
#endif
	return TRUE

/datum/rd_planet_plan/proc/check_budget(units = 1, in_loader = FALSE)
	if(!budget_due(units) && (in_loader || !Master.map_loading))
		return
	do
		sleep(world.tick_lag)
	while(!in_loader && Master.map_loading)
	if(QDELETED(src) || (site && (QDELETED(site) || !site.owner)))
		throw EXCEPTION("Planet footprint released during build")

/// Resolve once at template entry. Templates loaded elsewhere keep their own
/// scheduling even if a planet is simultaneously holding the ruin queue.
/proc/rd_template_budget(turf/origin)
	var/obj/structure/overmap/planet/owner = SSovermap?.worldgen_owner
	if(istype(owner) && owner.rd_build?.site?.contains_turf(origin))
		return owner.rd_build

/// Claim the empty terrain rectangle using the strongest available bridge.
/datum/rd_planet_plan/proc/install(area/overmap_encounter/planetoid/ground, datum/map_footprint/footprint)
	site = footprint
	surface = ground
	if(site.get_width() != size || site.get_height() != size)
		throw EXCEPTION("Planet plan dimensions differ from the claimed slot")
	var/datum/map_generator/planet_generator/generator = surface.map_generator
	if(ispath(generator))
		generator = new generator
		surface.map_generator = generator
	if(use_level_commit && (!rd_can_commit_planet() || (info["terrain"] && !can_replace_substrate())))
		use_level_commit = FALSE
	if(use_level_commit)
		cave = new
		cave.planet_type = surface.planet_type
		cave.prepare_planet_definition()
		cave.map_generator = generator
		install_committed_terrain()
	else if(!info["terrain"])
		var/datum/planet/definition = surface.planet_type
		var/handle = definition.rd_type_handle(1)
		var/base_job = RD_CALL("rd_planet_submit")(handle, list("seed" = seed, "width" = size, "height" = size, "band" = band, "deadline" = null))
		if(!base_job)
			throw EXCEPTION("Planet terrain worker is busy")
		try
			if(rd_job_wait(base_job) != RD_JOB_DONE || !surface.rd_install_terrain(base_job, site, src))
				throw EXCEPTION("Parent terrain install failed")
		catch(var/exception/error)
			RD_CALL("rd_job_free")(base_job)
			throw error
		RD_CALL("rd_job_free")(base_job)
		install_parent_geology()
	else
		if(info["cave_tiles"])
			cave = new
			cave.planet_type = surface.planet_type
			cave.prepare_planet_definition()
			cave.map_generator = generator
		var/installed = 0
		while(installed < info["terrain"])
			var/list/rows = RD_CALL("rd_planet_take")(job, "terrain", 32)
			if(!length(rows))
				throw EXCEPTION("Incomplete worker terrain")
			for(var/list/row as anything in rows)
				check_budget()
				var/turf/tile = locate(site.low_x + row[1], site.low_y + row[2], site.z_value)
				var/area/destination = row[6] ? cave : surface
				tile.change_area(tile.loc, destination)
				// Suppress only this tile's random ore roll. A neighbouring
				// ruin or another build may initialize minerals in this tick.
				GLOB.rd_installing_mineral = tile
				tile = generator.place_biome_turf(tile, row[4], row[6])
				GLOB.rd_installing_mineral = null
				tile.generating_biome = SSmapping.biomes[row[5]]
				tile.planet_river = row[7]
				if(ismineralturf(tile))
					var/turf/closed/mineral/rock = tile
					if(row[8])
						rock.Change_Ore(row[8])
						rock.mineralAmt = row[9]
					if(row[10])
						rock.turf_type = row[10]
				installed++
		surface.reg_in_areas_in_z()
		cave?.reg_in_areas_in_z()
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.mode == "compare_dm")
		SSrustdream_bench.distribution_installs++
		SSrustdream_bench.distribution_terrain_seed = seed
#endif

/// Parent v2 exports every final turf class as an eager row. Both shipped river
/// types occur only as rivers; the other painted cells are rock opened to its
/// mined floor. Apply those differences to the same-seed base before ruins load.
/// Ordinary mineral type/amount require the terrain columns on newer engines.
/datum/rd_planet_plan/proc/install_parent_geology()
	var/datum/planet/definition = surface.planet_type
	var/datum/planet_rivers/rivers = new definition.river_settings
	var/river_type = rivers.enabled ? rivers.turf_type : null
	qdel(rivers)
	var/remaining = info["eager"]
	if(remaining != size * size)
		throw EXCEPTION("Parent materialization requires an all-eager recipe")
	while(remaining)
		var/list/rows = RD_CALL("rd_planet_take")(job, "eager", min(32, remaining))
		if(!length(rows))
			throw EXCEPTION("Incomplete eager terrain")
		remaining -= length(rows)
		for(var/list/row as anything in rows)
			check_budget()
			var/turf/tile = locate(site.low_x + row[1], site.low_y + row[2], site.z_value)
			var/final_type = row[4]
			var/turf/closed/mineral/rock = tile
			if(river_type && (final_type == river_type || (ismineralturf(tile) && final_type == rock.turf_type)))
				place_river_turf(tile, final_type)
			else if(ismineralturf(tile) && tile.type != final_type && ispath(final_type, /turf/closed/mineral))
				var/datum/biome/biome = tile.generating_biome
				var/mined_floor = rock.turf_type
				rock = tile.ChangeTurf(final_type, flags = CHANGETURF_IGNORE_AIR)
				rock.generating_biome = biome
				rock.turf_type = mined_floor
				rock.assemble_baseturfs(initial(rock.baseturfs) || rock.type)

/datum/rd_planet_plan/proc/populate(obj/structure/overmap/planet/owner, list/areas)
	var/list/candidates = list()
	var/strip_top = owner.get_dock_strip_top_y(site.level)
	var/list/kinds = list("bleed", "objects", "mobs", "spawners", "megafauna", "anomalies")
	work_left = info["tiles"]
	for(var/kind in kinds)
		work_left += info[kind]
	for(var/kind in kinds)
		var/remaining = info[kind]
		while(remaining > 0)
			var/list/rows = RD_CALL("rd_planet_take")(job, kind, min(remaining, 32))
			if(!length(rows))
				log_mapping("Incomplete worker [kind] plan for [owner].")
				return FALSE
			remaining -= length(rows)
			for(var/list/row as anything in rows)
				check_budget()
				var/turf/tile = locate(site.low_x + row[1], site.low_y + row[2], site.z_value)
				if(!areas[tile.loc])
					continue
				if(tile.y > strip_top && (tile.turf_flags & NO_RUINS))
					continue // A live template has claimed even its unchanged yard cells.
				if(kind == "bleed")
					tile.update_ambient_bleed()
					continue
				var/datum/biome/biome = tile.generating_biome
				if(tile.density || tile.planet_river || !biome || !(tile.type in biome.open_turf_types))
					continue
				var/spawn_type = row[4]
				switch(kind)
					if("objects")
						if(tile.turf_flags & TURF_BLOCKS_POPULATE_TERRAIN_FLORAFEATURES)
							continue
						new spawn_type(tile)
					if("mobs")
						candidates[tile] = spawn_type
					else
						if(tile.turf_flags & NO_RUINS)
							continue
						if(kind == "anomalies")
							if((locate(/obj/structure) in tile) || (locate(/mob/living) in tile))
								continue
							new spawn_type(tile)
						else
							var/datum/npc_spawn_context/context = new(surface.map_generator, owner.zone_band, "auto", source_turf = tile)
							spawn_npc_in_zone(spawn_type, tile, context)
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.distribution_site(kind == "objects" ? ((spawn_type in biome.flora_spawn_list) ? "flora" : "features") : kind, tile, spawn_type)
#endif
	var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[owner.planet_key]
	tracker.surface_spawn_turfs = candidates
	return TRUE

/// A v2 placement is level-local and its fourth field is a template type.
/// Until WP-41 exists the parent has no placements and still seeds real ruins.
/datum/rd_planet_plan/proc/stamp_ruins(obj/structure/overmap/planet/owner, list/areas)
	var/remaining = info["ruins"]
	var/list/templates = list()
	for(var/name in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[name]
		templates[ruin.type] = ruin
	var/list/bounds = owner.get_terrain_bounds(site.level)
	while(remaining)
		var/list/rows = RD_CALL("rd_planet_take")(job, "ruins", min(remaining, 8))
		if(!length(rows))
			log_mapping("Incomplete worker ruin plan for [owner].")
			return FALSE
		remaining -= length(rows)
		for(var/list/row as anything in rows)
			var/datum/map_template/ruin/ruin = templates[row[4]]
			var/turf/center = locate(site.low_x + row[1], site.low_y + row[2], site.z_value)
			if(!ruin || row[3] != 1 || !site.contains_turf(center) || !ruin.try_to_place(site.z_value, null, center, TRUE, bounds, areas))
				log_mapping("Invalid worker ruin at ([row[1]], [row[2]]) for [owner].")
				return FALSE
			check_budget()
	return TRUE

/datum/rd_planet_plan/proc/finish_lighting()
	if(committed_areas)
		// Each cave/ruin object has already entered the lighting subsystem.
		for(var/datum/lighting_object/light as anything in SSlighting.objects_queue.Copy())
			if(!QDELETED(light) && light.needs_update && site.contains_turf(light.affected_turf))
				light.update()
			check_budget()
		return
	for(var/turf/tile as anything in site.get_block())
		check_budget()
		if(tile.lighting_object?.needs_update)
			tile.lighting_object.update()

/datum/rd_planet_plan/proc/create_template_corpses(list/markers)
	for(var/obj/effect/mob_spawn/corpse/human/marker as anything in markers)
		check_budget()
		if(QDELETED(marker) || !site.contains_turf(get_turf(marker)))
			continue
		marker.rd_spawn_budget = src
		marker.create()

/datum/rd_planet_plan/proc/finish_template_appearances(list/requests)
	for(var/list/request as anything in requests)
		check_budget()
		set_dynamic_human_appearance(request, src)

#ifdef RUSTDREAM_BENCH
/// One synchronous call, measured only if control returned in its starting tick.
/datum/rd_planet_plan/proc/profile_eager_step(step, class, start_tick, start_usage)
	if(start_tick != world.time)
		return
	var/elapsed = TICK_USAGE_TO_MS(start_usage)
	if(elapsed >= world.tick_lag * 50)
		log_world("rd-eager-step wt=[world.time] step=[step] type=[class] ms=[round(elapsed, 0.1)]")
#endif

#ifdef UNIT_TESTS
/datum/unit_test/rd_planet_pair
	priority = TEST_LONGER
	var/pending = 2
	var/list/errors = list()

/datum/unit_test/rd_planet_pair/proc/build_one(obj/structure/overmap/planet/target)
	var/error = target.load_level()
	if(error || !target.rd_built)
		errors += "[target.type]: [error || "v2 build failed"]"
	pending--

/// Reproduce the six active pumps that ran before their pipelines existed during
/// a live gas-station stamp. Use the same queued loader as the build.
/datum/unit_test/rd_planet_pair/proc/check_gas_station(obj/structure/overmap/planet/owner)
	var/datum/map_template/ruin/lavaland/lizgas/station
	for(var/key in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[key]
		if(istype(ruin, /datum/map_template/ruin/lavaland/lizgas))
			station = ruin
			break
	if(!station || !SSovermap.worldgen_claim(owner, "planet gas-station test"))
		return FALSE
	var/datum/map_footprint/fp = owner.footprint
	var/turf/center = locate(fp.low_x + 30, fp.low_y + 30, fp.z_value)
	owner.rd_build = new
	owner.rd_build.site = fp
	owner.rd_build.deadline = world.time + 10 SECONDS
	planet_ruin_area_instancing_begin(fp.z_value)
	var/placed = station.load(center, centered = TRUE)
	planet_ruin_area_instancing_end(fp.z_value)
	// Drive the same deferred appearance path even when the chosen ruins contain no undead.
	owner.rd_build.template_appearances = list()
	var/mob/living/basic/zombie/zombie = new(center)
	var/list/requests = owner.rd_build.template_appearances
	owner.rd_build.template_appearances = null
	owner.rd_build.finish_template_appearances(requests)
	var/zombie_ready = length(requests) && zombie.icon == 'icons/mob/human/human.dmi' && length(zombie.overlays)
	qdel(zombie)
	QDEL_NULL(owner.rd_build)
	SSovermap.worldgen_release(owner)
	if(!placed || !zombie_ready)
		return FALSE
	var/connected = 0
	for(var/turf/tile as anything in station.get_affected_turfs(center, TRUE))
		for(var/obj/machinery/atmospherics/components/binary/pump/on/pink/pump in tile)
			if(pump.rd_template_atmos_pending || !pump.parents[2]?.air)
				return FALSE
			connected++
	return connected >= 1

/datum/unit_test/rd_planet_pair/Run()
	if(!rd_has("planet", 2))
		return
	var/obj/structure/overmap/planet/lava/a = allocate(/obj/structure/overmap/planet/lava, SSovermap.get_unused_overmap_square())
	var/obj/structure/overmap/planet/ice/b = allocate(/obj/structure/overmap/planet/ice, SSovermap.get_unused_overmap_square())
	a.zone_band = ZONE_YELLOW
	b.zone_band = ZONE_YELLOW
	a.rd_add_course(src)
	var/first_job = a.rd_prewarm?.job
	if(!(first_job && !a.footprint))
		return TEST_FAIL("Course submission must not claim a slot.")
	a.rd_add_course(b)
	a.rd_remove_course(src)
	if(a.rd_prewarm?.job != first_job)
		return TEST_FAIL("Replot cancelled another ship's job.")
	a.rd_remove_course(b)
	TEST_ASSERT_NULL(a.rd_prewarm, "Last departed course retained the job.")
	a.rd_add_course(src)
	a.rd_remove_course(src, arrived = TRUE)
	TEST_ASSERT_NOTNULL(a.rd_prewarm, "Autopilot arrival freed its job before asynchronous docking.")
	b.rd_add_course(src)
	var/lava_job = a.rd_prewarm.job
	var/ice_job = b.rd_prewarm?.job
	INVOKE_ASYNC(src, PROC_REF(build_one), a)
	INVOKE_ASYNC(src, PROC_REF(build_one), b)
	var/overlapped = FALSE
	var/reused_jobs = FALSE
	var/timeout = world.time + 5 MINUTES
	while(pending && world.time < timeout)
		if(a.rd_build?.site && b.rd_build?.site)
			overlapped = TRUE
			reused_jobs = a.rd_build.job == lava_job && b.rd_build.job == ice_job
		sleep(world.tick_lag)
	if(!(!pending && !length(errors)))
		return TEST_FAIL("Concurrent builds failed: [jointext(errors, ", ")]")
	if(!(overlapped))
		return TEST_FAIL("The two builds never owned active terrain plans at the same time.")
	if(!(reused_jobs))
		return TEST_FAIL("Arrival discarded a prewarmed job.")
	if(!(a.footprint != b.footprint && !a.footprint.contains_turf(b.reserve_dock.loc)))
		return TEST_FAIL("Sites overlapped.")
	for(var/obj/structure/overmap/planet/owner as anything in list(a,b))
		if(!(owner.loaded && owner.footprint.contains_turf(owner.reserve_dock.loc) && owner.footprint.contains_turf(owner.reserve_dock_secondary.loc)))
			return TEST_FAIL("Bad dock ownership.")
		TEST_ASSERT_NOTNULL(owner.weather_site, "Missing weather registration.")
		var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[owner.planet_key]
		if(!(tracker?.footprint == owner.footprint && length(tracker.surface_spawn_turfs)))
			return TEST_FAIL("Missing local mob candidates.")
		var/ore = 0
		var/rivers = 0
		for(var/turf/tile as anything in owner.footprint.get_block())
			if(tile.planet_river)
				rivers++
			if(ismineralturf(tile))
				var/turf/closed/mineral/wall = tile
				if(wall.mineralType)
					ore++
		if(!(ore && rivers))
			return TEST_FAIL("Missing ore or river on [owner.type].")
		TEST_NOTICE(src, "[owner.type]: [ore] ore walls, [rivers] river tiles, [length(tracker.surface_spawn_turfs)] mob candidates.")
	if(!(check_gas_station(a)))
		return TEST_FAIL("The gas-station fixture failed to connect its pump or finish the zombie appearance.")
	// A hot spring in a lava ruin continues a filter animation during Initialize.
	var/turf/spring = locate(a.footprint.low_x + 2, a.footprint.low_y + 2, a.footprint.z_value)
	spring = spring.ChangeTurf(/turf/open/water/hot_spring/lavaland_atmos)
	if(!spring.get_filter("hot_spring_waves"))
		return TEST_FAIL("The hot spring lost its named wave filter.")
	var/turf/other_dock = b.reserve_dock.loc
	var/area/other_area = other_dock.loc
	if(!(a.unload_level()))
		return TEST_FAIL("First teardown failed.")
	if(!(b.reserve_dock?.loc == other_dock && other_dock.loc == other_area && b.footprint.contains_turf(other_dock)))
		return TEST_FAIL("First teardown damaged its neighbour.")
	if(!(b.unload_level()))
		return TEST_FAIL("Second teardown failed.")
#endif
