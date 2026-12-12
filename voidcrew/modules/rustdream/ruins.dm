/// Use the verified WP-41 native stamps for planned placements when explicitly enabled.
/datum/config_entry/flag/rustdream_native_ruins

/// The parsed map currently holding the global preloader and its SSatoms source.
/datum/controller/master/var/datum/parsed_map/rd_map_reader

/obj/structure/overmap/planet/var/datum/rd_planet_plan/rd_ruin_budget

/// Repeated templates on a wide planet share their parsed definitions until the last stamp completes.
/datum/rd_planet_plan/var/list/repeated_ruin_maps

/// A retained template caches the immutable map definition. Each stamp gets fresh
/// bounds, blacklist, area instances and reader state, even when two use the same DMM.
/datum/map_template/proc/rd_reader_for_load(datum/rd_planet_plan/budget)
	var/datum/map_template/ruin/ruin = src
	var/repeat_on_site = !keep_cached_map && budget?.recipe_headroom && istype(ruin) && ruin.allow_duplicates
	var/datum/parsed_map/definition = cached_map
	if(repeat_on_site && !definition)
		definition = budget.repeated_ruin_maps?[src]
#ifdef RUSTDREAM_BENCH
	if(definition && SSrustdream_bench?.wp244_cur_ruin)
		SSrustdream_bench.wp244_cur_ruin["cached_parse"] = TRUE
	if(!definition)
		SSrustdream_bench?.wp244_ruin_step_begin("parse_dmm")
#endif
	if(!definition)
		definition = new(file(mappath), rd_parse_budget = budget)
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_ruin_step_end("parse_dmm")
		if(SSrustdream_bench?.rd_record_ruin_parses)
			SSrustdream_bench.rd_ruin_parse_log += list(list(
				"planet" = budget?.owner_planet ? REF(budget.owner_planet) : null,
				"mappath" = mappath,
				"key_len" = definition.key_len,
				"models" = length(definition.grid_models),
				"grid_sets" = length(definition.gridSets),
				"def_hash" = SSrustdream_bench.proof_hash_parsed_map(definition),
				"errors" = definition.check_for_errors(),
			))
#endif
	if(keep_cached_map)
		cached_map = definition
	else
		cached_map = null
		if(!repeat_on_site)
			return definition
		LAZYSET(budget.repeated_ruin_maps, src, definition)
	var/datum/parsed_map/reader = new
	reader.rd_cache_source = definition
	reader.original_path = definition.original_path
	reader.map_format = definition.map_format
	reader.key_len = definition.key_len
	reader.line_len = definition.line_len
	reader.grid_models = definition.grid_models
	reader.gridSets = definition.gridSets
	reader.parsed_bounds = definition.parsed_bounds?.Copy()
	reader.bounds = reader.parsed_bounds
	reader.modelCache = definition.modelCache
	return reader

/// Swap all three fields as a unit. While active these slots hold the ambient
/// values to restore. While asleep they hold only this reader's pending edit.
/datum/parsed_map
	var/datum/parsed_map/rd_cache_source
	var/rd_use_preloader = FALSE
	var/list/rd_preloader_attributes
	var/rd_preloader_path
	var/datum/rd_template_load/rd_receipt

/datum/parsed_map/proc/rd_swap_preloader()
	var/enabled = GLOB.use_preloader
	var/list/attributes = GLOB._preloader_attributes
	var/path = GLOB._preloader_path
	GLOB.use_preloader = rd_use_preloader
	GLOB._preloader_attributes = rd_preloader_attributes
	GLOB._preloader_path = rd_preloader_path
	rd_use_preloader = enabled
	rd_preloader_attributes = attributes
	rd_preloader_path = path

/datum/parsed_map/proc/rd_begin_slice()
	if(rd_budget && !rd_budget.build_owner_valid())
		return FALSE
	if(rd_budget && !rd_budget.check_ruin_turn())
		return FALSE
	while(Master.rd_map_reader || (rd_budget?.legacy_ruin_budget && Master.map_loading))
		if(rd_budget && Master.rd_service_owner == rd_budget)
			Master.rd_end_service()
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.landing_budget_stop(rd_budget, "reader")
		var/wp244_t0 = SSrustdream_bench?.wp244_active ? rustg_time_milliseconds("wp244_clock") : null
#endif
		sleep(0)
		while(Master.rd_map_reader || (rd_budget?.legacy_ruin_budget && Master.map_loading))
			if(rd_budget && !rd_budget.build_owner_valid())
#ifdef RUSTDREAM_BENCH
				if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
					SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
#endif
				return FALSE
			sleep(world.tick_lag)
#ifdef RUSTDREAM_BENCH
		if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
			SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
#endif
		if(rd_budget && !rd_budget.build_owner_valid())
			return FALSE
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.landing_wait(rd_budget, null)
#endif
		if(rd_budget && (!rd_budget.check_budget() || !rd_budget.check_ruin_turn()))
			return FALSE
		// check_budget can yield. Recheck ownership before installing the preloader.
	Master.rd_map_reader = src
	rd_swap_preloader()
	SSatoms.map_loader_begin(REF(src))
	if(rd_receipt)
		SSatoms.rd_init_batches[REF(src)] = rd_receipt
	loading = TRUE
	return TRUE

/datum/parsed_map/proc/rd_end_slice()
	if(rd_receipt)
		SSatoms.rd_init_batches -= REF(src)
	SSatoms.map_loader_stop(REF(src))
	rd_swap_preloader()
	loading = FALSE
	Master.rd_map_reader = null

/// Only called between model entries, completed atom creations, or coordinates.
/// build_cache() can also run independently before a load installs any globals.
/datum/parsed_map/proc/rd_yield_slice()
	var/resume_read = loading
#ifdef RUSTDREAM_BENCH
	if(resume_read && rd_budget)
		SSrustdream_bench?.landing_reader_yield(rd_budget)
#endif
	if(resume_read)
		rd_end_slice()
	if(rd_budget)
		if(!rd_budget.yield_budget())
			return FALSE
	else
#ifdef RUSTDREAM_BENCH
		var/wp244_t0 = SSrustdream_bench?.wp244_active ? rustg_time_milliseconds("wp244_clock") : null
		stoplag()
		if(!isnull(wp244_t0) && SSrustdream_bench?.wp244_active)
			SSrustdream_bench.wp244_sleep_ms += rustg_time_milliseconds("wp244_clock") - wp244_t0
#else
		stoplag()
#endif
	if(resume_read)
		return rd_begin_slice()
	return !rd_budget || rd_budget.build_owner_valid()

/// The same receipt follows immediate initializers in New, ordinary initializers
/// and the late pass. Nested loads and two calls on one template have distinct receipts.
/datum/rd_template_load
	var/list/late = list()
	var/list/created
	var/list/queued_deletions
	var/datum/rd_planet_plan/init_drain/init_pacer
	var/datum/rd_planet_plan/budget
	var/list/bounds
	var/list/corpses
	var/list/appearances

/datum/rd_template_load/New(list/collect)
	created = collect

/// An atom that never ran Initialize still holds smoothing_groups and canSmoothWith as text.
/// SMOOTH_AGAINST indexes a neighbour's groups as a list, so reading that text is a "bad index".
#define RD_LEAVE_SMOOTHING(thing) \
	if(!(thing.flags_1 & INITIALIZED_1) && (thing.smoothing_flags || thing.smoothing_groups || thing.canSmoothWith)) { \
		thing.smoothing_flags = NONE; \
		thing.smoothing_groups = null; \
		thing.canSmoothWith = null; \
	}

/datum/rd_planet_plan/proc/hold_stamp_smoothing(datum/rd_template_load/load, turf/corner, width, height)
	if(isnull(ruin_smoothing))
		return
	load.bounds = list(corner.x, corner.y, corner.z, corner.x + width - 1, corner.y + height - 1, corner.z)
	ruin_smoothing += load

/datum/rd_planet_plan/proc/release_stamp_smoothing(datum/rd_template_load/load)
	if(isnull(ruin_smoothing))
		return
	ruin_smoothing -= load
	if(!build_owner_valid() || cancel_ruins)
		drop_stamp_smoothers(load)
		return
	if(SSicon_smooth.deferred_by_source[load])
		SSicon_smooth.free_deferred(load)

/// A cancelled stamp stops initializing part way (CreateAtoms returns when its yield is refused),
/// so some of its atoms keep their unparsed smoothing groups. Nothing may smooth against them:
/// forget every queued smoother on the stamp or beside it instead of releasing it.
/// Those atoms outlive this call: the teardown deletes the stamp one atom at a time over many
/// ticks, and each deleted structure queues its neighbours again. So the atoms that never
/// initialized also leave smoothing for good, as readers and as neighbours.
/datum/rd_planet_plan/proc/drop_stamp_smoothers(datum/rd_template_load/load)
	for(var/atom/held as anything in SSicon_smooth.deferred_by_source[load])
		held.smoothing_flags &= ~SMOOTH_QUEUED
	SSicon_smooth.deferred_by_source -= load
	var/list/bounds = load.bounds
	if(!bounds)
		return
	var/turf/low = locate(max(1, bounds[MAP_MINX] - 1), max(1, bounds[MAP_MINY] - 1), bounds[MAP_MINZ])
	var/turf/high = locate(min(world.maxx, bounds[MAP_MAXX] + 1), min(world.maxy, bounds[MAP_MAXY] + 1), bounds[MAP_MAXZ])
	for(var/turf/tile as anything in block(low, high))
		if(tile.smoothing_flags & SMOOTH_QUEUED)
			SSicon_smooth.remove_from_queues(tile)
		RD_LEAVE_SMOOTHING(tile)
		for(var/atom/movable/thing as anything in tile)
			if(thing.smoothing_flags & SMOOTH_QUEUED)
				SSicon_smooth.remove_from_queues(thing)
			RD_LEAVE_SMOOTHING(thing)

#undef RD_LEAVE_SMOOTHING

/datum/rd_template_load/proc/drain_pacer(datum/rd_planet_plan/owner)
	if(!init_pacer)
		init_pacer = new(owner)
	return init_pacer

/datum/rd_template_load/proc/begin_deferred(datum/rd_planet_plan/plan, list/template_bounds)
	budget = plan
	bounds = template_bounds
	corpses = list()
	appearances = list()
	LAZYADD(plan.template_loads, src)

/datum/rd_template_load/proc/end_deferred()
	LAZYREMOVE(budget.template_loads, src)
	budget = null

/// Late callbacks run after SSatoms restores its source. Resolve those by their
/// own template rectangle (innermost first), including on a packed z-level.
/proc/rd_deferred_load(turf/tile)
	var/datum/rd_planet_plan/plan = rd_template_budget(tile)
	if(!length(plan?.template_loads))
		return
	var/datum/rd_template_load/active = SSatoms.rd_init_batches[SSatoms.get_initialized_source()]
	if(active)
		return active.budget == plan ? active : null
	for(var/i in length(plan.template_loads) to 1 step -1)
		var/datum/rd_template_load/load = plan.template_loads[i]
		var/list/bounds = load.bounds
		if(tile.x >= bounds[MAP_MINX] && tile.x <= bounds[MAP_MAXX] && tile.y >= bounds[MAP_MINY] && tile.y <= bounds[MAP_MAXY] && tile.z >= bounds[MAP_MINZ] && tile.z <= bounds[MAP_MAXZ])
			return load

/datum/map_template/proc/rd_finish_cancelled_stamp_init(list/bounds, datum/rd_planet_plan/budget, datum/rd_template_load/receipt)
	if(!SSatoms.initialized || !length(bounds) || !budget?.can_drain_init())
		return
	if(!receipt)
		receipt = new(returns_created_atoms ? created_atoms : null)
	var/datum/rd_planet_plan/pacer = receipt.drain_pacer(budget)
	rd_drain_constructed_atoms(bounds, budget, receipt, pacer)
	QDEL_NULL(receipt.init_pacer)

/datum/map_template/proc/rd_drain_constructed_atoms(list/bounds, datum/rd_planet_plan/budget, datum/rd_template_load/receipt, datum/rd_planet_plan/pacer)
	var/turf/low = locate(bounds[MAP_MINX], bounds[MAP_MINY], bounds[MAP_MINZ])
	var/turf/high = locate(bounds[MAP_MAXX], bounds[MAP_MAXY], bounds[MAP_MAXZ])
	if(!low || !high)
		return
	var/list/areas = list()
	var/list/pending_turfs = list()
	var/list/pending_movables = list()
	var/stride = 0
	for(var/turf/tile as anything in block(low, high))
		if(!(++stride & 15) && !pacer.check_budget())
			return
		var/area/tile_area = tile.loc
		if(tile_area)
			areas |= tile_area
		if(!(tile.flags_1 & INITIALIZED_1))
			pending_turfs += tile
		for(var/atom/movable/thing as anything in tile)
			if(istype(thing, /obj/docking_port/mobile))
				continue
			if(!(thing.flags_1 & INITIALIZED_1))
				pending_movables += thing
	var/list/pending = list()
	var/list/new_areas = list()
	var/list/registered_z = SSmapping.areas_in_z["[bounds[MAP_MINZ]]"]
	for(var/area/tile_area as anything in areas)
		if(!(tile_area.flags_1 & INITIALIZED_1))
			pending += tile_area
			new_areas += tile_area
		else if(!registered_z || !(tile_area in registered_z))
			new_areas += tile_area
	if(length(new_areas))
		SSmapping.reg_in_areas_in_z(new_areas)
	pending += pending_turfs
	pending += pending_movables
	if(length(pending))
		rd_initialize_bounds_atoms(pending, bounds, budget, receipt)

/datum/map_template/proc/rd_initialize_bounds_atoms(list/atoms, list/bounds, datum/rd_planet_plan/budget, datum/rd_template_load/receipt)
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.rd_record_ruin_parses && budget?.site && length(bounds))
		SSrustdream_bench.proof_record_ruin_stamp(budget.site, bounds)
#endif
	if(!receipt && budget)
		receipt = new(returns_created_atoms ? created_atoms : null)
	if(!budget)
		SSatoms.InitializeAtoms(atoms, returns_created_atoms ? created_atoms : null, rd_receipt = receipt)
		return
	receipt.begin_deferred(budget, bounds)
	SSatoms.InitializeAtoms(atoms, rd_budget = budget, rd_receipt = receipt)
	var/list/markers = receipt.corpses
	receipt.corpses = null
	var/list/requests = receipt.appearances
	receipt.appearances = null
	if(budget.build_owner_valid())
		budget.create_template_corpses(markers)
	if(budget.build_owner_valid())
		budget.finish_template_appearances(requests)
	receipt.end_deferred()

/// Only a footprint currently stamping ruins lends its budget to template work.
/proc/rd_template_budget(turf/origin)
	if(!length(GLOB.rd_initializing_planets))
		return
	var/datum/map_footprint/site = map_footprint_containing_turf(origin)
	var/obj/structure/overmap/planet/owner = site?.owner
	if(istype(owner))
		var/datum/rd_planet_plan/plan = owner.rd_ruin_budget
		var/datum/rd_ruin_site/placement = plan?.active_ruin
		if(placement && (origin.z != placement.corner.z || placement.distance(origin)))
			return // An unrelated live template on an open planet owns its own reader.
		return plan

/obj/structure/overmap/planet/proc/rd_begin_ruins(list/owned_areas)
	rd_ruin_budget = rd_build || new /datum/rd_planet_plan
	rd_ruin_budget.site = footprint
	rd_ruin_budget.begin_deferred_areasize(owned_areas)
	if(rd_ruin_budget.job)
		rd_ruin_budget.ruin_smoothing = list()
		// Row-installed terrain also replaced every cell with surface or cave ground.
		// Only stamps can introduce a ruin area; keep a full scan if terrain itself
		// can leave genturfs for fill_orphaned_genturf().
		var/list/info = rd_ruin_budget.info
		if(isnull(rd_ruin_budget.ruin_turfs) && info?["ruins"] && info["terrain"] == footprint.get_width() * footprint.get_height() && length(info["turf_types"]))
			rd_ruin_budget.ruin_turfs = list()
			for(var/path in info["turf_types"])
				if(ispath(path, /turf/open/genturf))
					rd_ruin_budget.ruin_turfs = null
					break
	if(!rd_build)
		rd_ruin_budget.legacy_ruin_budget = TRUE
	GLOB.rd_initializing_planets |= rd_ruin_budget
#ifdef RUSTDREAM_BENCH
	if(!rd_ruin_budget.late_running)
		SSrustdream_bench?.landing_ruins_begin(src)
#endif
	return rd_ruin_budget

/obj/structure/overmap/planet/proc/rd_end_ruins()
	if(rd_ruin_budget?.rd_active_stamps)
		rd_ruin_budget.close_stamps_when_idle = TRUE
		return
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.landing_ruins_end(src)
#endif
	if(!rd_ruin_budget)
		return
	rd_ruin_budget.rd_ho_abort_active_session()
	rd_ruin_budget.rd_ho_clear_prefetch()
	rd_ruin_budget.rd_ho_cancel_demand()
	rd_ruin_budget.finish_deferred_areasize()
	rd_ruin_budget.finish_terrain_smoothing()
	if(rd_ruin_budget != rd_build)
		qdel(rd_ruin_budget)
	rd_ruin_budget = null

/// The native cache returns area paths on success and a per-template fallback reason otherwise.
/datum/map_template/ruin
	var/list/rd_area_paths
	var/rd_fallback_reason
#ifdef RUSTDREAM_BENCH
	var/rd_native_loads = 0
#endif

/datum/map_template/ruin/proc/rd_register()
	if(!isnull(rd_area_paths) || rd_fallback_reason)
		return
	if(!should_place_on_top)
		rd_fallback_reason = "custom template load options"
	else
		var/result = RD_CALL("rd_template_define")(type, mappath)
		if(islist(result))
			rd_area_paths = result
			rd_fallback_reason = rd_check_ruin_snapshot()
		else
			rd_fallback_reason = result || "template unavailable"
	if(rd_fallback_reason)
		rd_route_decline("ruin [mappath] uses the ordinary loader: [rd_fallback_reason]")

/// Only a map revision with a matching post-InitializeAtoms comparison can use the live adapter.
/datum/map_template/ruin/proc/rd_check_ruin_snapshot()
	var/static/list/verified = list(
		"icemoon_micro_cairn.dmm" = "e68737c77094bdffa545e9603214d9a4",
		"icemoon_surface_lust.dmm" = "d32ada1f22f92daf14e8e94f060aace8",
		"icemoon_surface_ore_vent.dmm" = "b0c3b1656e5f521c909152dee874ffa9",
		"jungle_micro_digsite.dmm" = "98b260e04ef65689bc9dd8ff13ce0f38",
		"jungle_surface_abandonedsolgov.dmm" = "35e25cf6431cc4ac6c7fc499d96ee83f",
		"jungle_surface_roommates.dmm" = "42d4e4097186790f99a8aece2aee0be0",
		"lavaland_micro_meteor.dmm" = "bdc3cec3589e8eb2bd0ee33da7074979",
		"lavaland_strong_rock.dmm" = "daebd932358d3685364222e6dcb3c333",
		"lavaland_surface_elite_tumor.dmm" = "ed7f48f7c3ccf151ea453f90155a77a6",
		"lavaland_surface_ore_vent.dmm" = "b4ec681bfa31fe5ab6b766b6ef36be1f",
		"lavaland_surface_puzzle.dmm" = "8983208a83604b88be329b4ff5507afa",
		"lavaland_surface_random_ripley.dmm" = "8a63effe0e5fb935b810bf3a89188592",
		"wasteland_micro_graves.dmm" = "b862923d964686ed04100d1db1310db5",
		"wasteland_micro_wreck.dmm" = "563a01423ebdb992175086fd81298169")
	switch(suffix)
		if("lavaland_micro_camp.dmm", "lavaland_surface_watcher_grave.dmm")
			return "generated corpse traits or death times differ between live loads"
		if("lavaland_surface_gluttony.dmm")
			return "generated appearances and object vars differ after initialization"
		if("lavaland_surface_dead_ratvar.dmm")
			return "generated object pixel offsets differ after initialization"
		if("icemoon_surface_mining_site.dmm")
			return "generated appearance, fuel and corpse vars differ after initialization"
	var/expected = verified[suffix]
	if(!expected)
		return "no matching post-initialization comparison"
	if(rustg_hash_file(RUSTG_HASH_MD5, mappath) != expected)
		return "map changed since post-initialization comparison"
	return null

/// Resolve type families and variant IDs before handing the single-level recipe to workers.
/datum/planet_ruins/proc/rd_pool()
	var/list/rows = list()
	var/list/selected = selected_templates()
	var/list/available = list()
	var/list/pool = list()
	for(var/key in selected)
		var/datum/map_template/ruin/ruin = selected[key]
		available[ruin.type] = TRUE
		pool |= ruin
	// A linked ruin may come from another theme or from outside an explicit selection.
	for(var/i = 1, i <= length(pool), i++)
		var/datum/map_template/ruin/ruin = pool[i]
		if(ruin.rd_needs_lower_level())
			continue
		var/list/exclude = list()
		var/list/linked = list()
		for(var/link_type in ruin.always_spawn_with)
			if(!(ruin.always_spawn_with[link_type] in list(PLACE_DEFAULT, PLACE_SAME_Z)))
				return null
			for(var/other_key in SSmapping.ruins_templates)
				var/datum/map_template/ruin/other = SSmapping.ruins_templates[other_key]
				if(istype(other, link_type) && !other.rd_needs_lower_level())
					linked |= other.type
					pool |= other
		for(var/excluded_type in ruin.never_spawn_with)
			for(var/other_key in selected)
				var/datum/map_template/ruin/other = selected[other_key]
				if(istype(other, excluded_type))
					exclude |= other.type
		rows += list(list("type" = ruin.type, "id" = ruin.id, "width" = ruin.width, "height" = ruin.height,
			"cost" = ruin.cost, "mineral_cost" = ruin.mineral_cost, "weight" = ruin.placement_weight,
			"duplicates" = !!ruin.allow_duplicates, "forced" = !!available[ruin.type] && !!ruin.always_place,
			"unpickable" = !available[ruin.type] || !!ruin.unpickable,
			"exclude" = exclude, "linked" = linked))
	return list("templates" = rows, "budget" = CONFIG_GET(number/lavaland_budget) * budget_multiplier, "mineral_budget" = mineral_budget)

/// seedRuins cannot place this template on a single-level planet.
/datum/map_template/ruin/proc/rd_needs_lower_level()
	for(var/link_type in always_spawn_with)
		if(always_spawn_with[link_type] == PLACE_BELOW)
			return TRUE
	return FALSE

/// A previous ruin's inhabitants can wander into a later reserved rectangle.
/// Only clear ground after its placement has been accepted.
/datum/map_template/ruin/proc/clear_ruin_footprint(list/affected_turfs, datum/rd_planet_plan/rd_budget)
	var/static/list/clear_below_typecache = typecacheof(list(
		/obj/structure/spawner,
		/mob/living/simple_animal,
		/obj/structure/flora
	))
	for(var/turf/T as anything in affected_turfs)
		if(rd_budget && !rd_budget.check_budget())
			return
		for(var/atom/thing as anything in T)
			if(clear_below_typecache[thing.type])
				qdel(thing)

/// Ruin generators can cache per-biome turf lists and noise on the instance. Isolate a
/// live placement from both completed yards and another coroutine on a shared mining area.
/datum/map_generator/var/datum/rd_planet_plan/rd_ruin_budget

/datum/rd_planet_plan/proc/generate_guarded_ruin_area(area/region, list/tiles)
	var/datum/map_generator/prototype = region.map_generator
	var/generator_type = ispath(prototype) ? prototype : prototype.type
	var/datum/map_generator/generator = new generator_type
	generator.rd_ruin_budget = src
	generator.generate_terrain(tiles, region)

	generator.rd_ruin_budget = null
	qdel(generator)

/// Distance to the closest tile in either possible parked hull, including its full apron.
#define RD_RUIN_READY_RADIUS 32
#define RD_RUIN_GUARD_RADIUS 24

/obj/structure/overmap/planet
	/// Null follows the allocation class. A contact can override it before its next build.
	var/rd_defer_ruins
	var/rd_planned_ruins = 0
	var/rd_stamped_ruins = 0
	var/rd_deferred_at_ready = 0
#ifdef RUSTDREAM_BENCH
	var/rd_last_ruin_ms
#endif

/datum/rd_ruin_site
	var/datum/map_template/ruin/ruin
	var/turf/corner
	var/list/row
	/// One-based worker index. The native stamp API uses this even after a reorder.
	var/worker_index
	var/berth_distance
	/// TRUE when this placement was installed from the background ruin builder pool.
	var/built_by_builder = FALSE

/datum/rd_ruin_site/New(datum/map_template/ruin/template, turf/placement, list/worker_row, index)
	ruin = template
	corner = placement
	row = worker_row
	worker_index = index

/datum/rd_ruin_site/proc/distance_from_berths(datum/map_footprint/site)
	var/first_x = site.low_x + RESERVE_DOCK_DEFAULT_PADDING + 1
	var/first_y = site.low_y + RESERVE_DOCK_DEFAULT_PADDING + 1
	var/second_x = first_x + RESERVE_DOCK_MAX_SIZE_LONG + RESERVE_DOCK_DEFAULT_PADDING
	var/right = corner.x + ruin.width - 1
	var/top = corner.y + ruin.height - 1
	var/dy = max(0, first_y - top, corner.y - (first_y + RESERVE_DOCK_MAX_SIZE_SHORT - 1))
	var/first_dx = max(0, first_x - right, corner.x - (first_x + RESERVE_DOCK_MAX_SIZE_LONG - 1))
	var/second_dx = max(0, second_x - right, corner.x - (second_x + RESERVE_DOCK_MAX_SIZE_LONG - 1))
	return max(dy, min(first_dx, second_dx))

/proc/cmp_rd_ruin_distance(datum/rd_ruin_site/a, datum/rd_ruin_site/b)
	if(a.berth_distance == b.berth_distance)
		return a.worker_index - b.worker_index
	return a.berth_distance - b.berth_distance

/datum/rd_planet_plan
	/// Sorted by minimum Chebyshev distance from either berth. Includes the current stamp until complete.
	var/list/pending_ruins
	var/datum/rd_ruin_site/active_ruin
	var/datum/rd_ruin_site/urgent_ruin
	var/ruin_guard_tick
	/// The tick that last measured every waiting yard against the players' views.
	var/urgent_scan_tick
	var/late_running = FALSE
	var/cancel_ruins = FALSE

/datum/rd_planet_plan/proc/discard_pending_ruins()
	cancel_ruins = TRUE
	rd_ho_abort_active_session()
	rd_ho_clear_prefetch()
	rd_ho_cancel_demand()
	for(var/datum/rd_ruin_site/placement as anything in pending_ruins)
		placement.release()
	pending_ruins = null
	active_ruin = null
	urgent_ruin = null

/// Consume each worker row once. Packed planets using the original policy stream in worker order.
/datum/rd_planet_plan/proc/stamp_ruins(obj/structure/overmap/planet/owner)
	var/count = info["ruins"]
	owner.rd_planned_ruins = count
	var/consumed = 0
	var/list/templates = list()
	for(var/name in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[name]
		templates[ruin.type] = ruin
	var/turf/origin = locate(site.low_x, site.low_y, site.z_value)
	var/strip_top = owner.get_dock_strip_top_y(site.level)
	// Keep one mineral allocation pool across both sides of dock readiness.
	ruin_minerals = expand_weights(GLOB.ore_vent_minerals_lavaland)
	var/defer = isnull(owner.rd_defer_ruins) ? (site.is_whole_level() || site.is_exclusive_planet()) : owner.rd_defer_ruins
	if(defer && !isnull(ruin_turfs))
		pending_ruins = list()
	var/list/cached_rows = planned_ruin_rows
	planned_ruin_rows = null
	while(consumed < count)
		var/list/rows
		if(islist(cached_rows))
			var/batch_end = min(consumed + 8, length(cached_rows))
			rows = cached_rows.Copy(consumed + 1, batch_end + 1)
		else
			rows = RD_CALL("rd_planet_take")(job, "ruins", min(count - consumed, 8))
		if(!length(rows) || length(rows) > count - consumed)
			log_mapping("Invalid worker ruin count after [consumed]/[count] on [owner].")
			return FALSE
		for(var/list/row as anything in rows)
			if(!check_budget())
				return FALSE
			consumed++
			var/datum/map_template/ruin/ruin = length(row) == 4 ? templates[row[4]] : null
			if(!ruin || !ruin.rd_corner_fits(row, site, strip_top))
				log_mapping("Invalid worker ruin [consumed] on [owner]: [json_encode(row)]")
				return FALSE
			var/turf/corner = locate(origin.x + row[1], origin.y + row[2], origin.z)
			var/datum/rd_ruin_site/placement = new(ruin, corner, row, consumed)
			if(isnull(pending_ruins))
				if(!stamp_worker_ruin(owner, placement))
					return FALSE
			else
				placement.berth_distance = placement.distance_from_berths(site)
				pending_ruins += placement
				placement.hold()
	if(isnull(pending_ruins))
		log_mapping("Placed [owner.rd_stamped_ruins]/[count] worker-planned ruins on [owner].")
		return TRUE
	sortTim(pending_ruins, GLOBAL_PROC_REF(cmp_rd_ruin_distance))
	while(length(pending_ruins))
		var/datum/rd_ruin_site/nearest = pending_ruins[1]
		if(nearest.berth_distance > RD_RUIN_READY_RADIUS)
			break
		if(!stamp_guarded_ruin(nearest))
			return FALSE
	return TRUE

/// Keep the original reader, native index, object initialization and stamp receipt for both policies.
/datum/rd_planet_plan/proc/stamp_worker_ruin(obj/structure/overmap/planet/owner, datum/rd_ruin_site/placement)
	var/datum/map_template/ruin/ruin = placement.ruin
	var/turf/corner = placement.corner
	var/list/bounds
#ifdef RUSTDREAM_BENCH
	var/wp244_own_ruin = SSrustdream_bench?.wp244_active && !SSrustdream_bench.wp244_cur_ruin
	if(wp244_own_ruin)
		SSrustdream_bench.wp244_ruin_begin(ruin, corner, late_running)
	SSrustdream_bench?.wp244_ruin_step_begin("clear_footprint")
#endif
	ruin.clear_ruin_footprint(ruin.get_affected_turfs(corner), src)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("clear_footprint")
#endif
	if(!build_owner_valid())
#ifdef RUSTDREAM_BENCH
		if(wp244_own_ruin)
			SSrustdream_bench.wp244_ruin_end()
#endif
		return FALSE
	var/used_builder = FALSE
	var/list/install_state = list()
	var/builder_eligible_here = rd_ruin_builder_enabled() && ruin.rd_can_use_builder(corner)
	if(builder_eligible_here)
		bounds = ruin.rd_install_from_builder(corner, owner, src, install_state)
		if(bounds)
			used_builder = TRUE
			placement.built_by_builder = TRUE
			if(isnull(pending_ruins))
				LAZYINITLIST(builder_ruin_turfs)
				var/turf/b_bl = locate(bounds[MAP_MINX], bounds[MAP_MINY], bounds[MAP_MINZ])
				var/turf/b_tr = locate(bounds[MAP_MAXX], bounds[MAP_MAXY], bounds[MAP_MAXZ])
				for(var/turf/bt as anything in block(b_bl, b_tr))
					builder_ruin_turfs[bt] = TRUE
	if(!used_builder)
		if(builder_eligible_here)
			var/fb_band = rd_ruin_builder_zone_band(owner, corner)
			rd_ho_consume_demand(rd_ruin_builder_pool_key(ruin, fb_band))
		if(install_state["started"] || !build_owner_valid() || cancel_ruins)
#ifdef RUSTDREAM_BENCH
			if(wp244_own_ruin)
				SSrustdream_bench.wp244_ruin_end()
#endif
			return FALSE
		if(CONFIG_GET(flag/rustdream_native_ruins) && rd_has("ruin"))
			bounds = ruin.rd_load_planned(job, placement.worker_index, locate(site.low_x, site.low_y, site.z_value), placement.row)
		else
			bounds = ruin.load(corner)

	if(!bounds || !build_owner_valid() || site.owner != owner)
#ifdef RUSTDREAM_BENCH
		if(wp244_own_ruin)
			SSrustdream_bench.wp244_ruin_end()
#endif
		log_mapping("Failed planned ruin [ruin.mappath] at ([corner.x],[corner.y],[corner.z]).")
		return FALSE
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("no_ruins_landmark")
#endif
	ruin.loaded++
	var/turf/placed_corner = locate(bounds[MAP_MINX], bounds[MAP_MINY], bounds[MAP_MINZ])
	var/turf/far_corner = locate(bounds[MAP_MAXX], bounds[MAP_MAXY], bounds[MAP_MAXZ])
	var/no_ruins_stride = 0
	for(var/turf/tile as anything in block(placed_corner, far_corner))
		tile.turf_flags |= NO_RUINS
		if(!(++no_ruins_stride & 63) && !check_budget())
			return FALSE
	var/turf/center = locate(placed_corner.x + round(ruin.width / 2), placed_corner.y + round(ruin.height / 2), placed_corner.z)
	new /obj/effect/landmark/ruin(center, ruin)
	owner.rd_stamped_ruins++
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("no_ruins_landmark")
	if(wp244_own_ruin)
		SSrustdream_bench.wp244_ruin_end()
	if(owner.rd_stamped_ruins == owner.rd_planned_ruins)
		owner.rd_last_ruin_ms = rustg_time_milliseconds("bench_build")
	SSrustdream_bench?.landing_stamp(owner, ruin, corner, bounds)
#endif
	return TRUE

/// The yard stays closed through the generator, orphaned genturf backstop, daylight and lighting.
/datum/rd_planet_plan/proc/stamp_guarded_ruin(datum/rd_ruin_site/placement)
	var/datum/rd_ruin_site/interrupted = active_ruin
	var/list/previous_turfs = ruin_turfs
	fast_tick = -1
	active_ruin = placement
	ruin_turfs = list()
	. = finish_guarded_stamp(placement)
	fast_tick = -1
	active_ruin = interrupted
	ruin_turfs = previous_turfs

/datum/rd_planet_plan/proc/finish_guarded_stamp(datum/rd_ruin_site/placement)
	if(!check_ruin_turn())
		return FALSE
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_begin(placement.ruin, placement.corner, late_running)
#endif
	var/obj/structure/overmap/planet/owner = site.owner
	if(!stamp_worker_ruin(owner, placement))
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_ruin_end()
#endif
		return FALSE
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("generate_ruin_terrain")
	var/wp244_prev_tag = SSrustdream_bench?.wp244_init_tag
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = "ruin_gen"
#endif
	if(placement.built_by_builder)
		owner.fill_orphaned_genturf(ruin_turfs)
	else
		owner.generate_ruin_terrain(site.level)
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp244_init_tag = wp244_prev_tag
	SSrustdream_bench?.wp244_ruin_step_end("generate_ruin_terrain")
	SSrustdream_bench?.wp244_ruin_step_begin("light_ruin_terrain")
#endif
	owner.light_ruin_terrain(site.level, surface)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_end("light_ruin_terrain")
#endif
	if(!SSlighting.rd_native)
		for(var/turf/tile as anything in ruin_turfs)
			if(!check_budget())
				return FALSE
			if(tile.lighting_object?.needs_update)
				tile.lighting_object.update()
	if(!build_owner_valid())
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_ruin_end()
#endif
		return FALSE
	placement.release()
	pending_ruins -= placement
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_end()
#endif
	return TRUE

/// The waiting yard that should go first: one a player tried to enter, or else the one nearest a view.
/// A plan asks several times a tick, with dozens of yards waiting. Views move a tile a tick at most and the
/// radius is many tiles, so the distances are measured once a tick. An attempt to enter counts at once.
/datum/rd_planet_plan/proc/find_urgent_ruin(list/views)
	var/static/once_a_tick = rd_feature_enabled("ruin_scan_once_a_tick")
	var/measure = !once_a_tick || urgent_scan_tick != world.time
	urgent_scan_tick = world.time
	var/best_distance = RD_RUIN_GUARD_RADIUS + 1
	for(var/datum/rd_ruin_site/candidate as anything in pending_ruins)
		if(!measure && !candidate.ingress_requested)
			continue
		var/distance = candidate.ingress_requested ? 0 : candidate.nearest_guard_view(views)
#ifdef RUSTDREAM_RUIN_SHADOW
		GLOB.rd_guard_comparisons++
		if(distance != candidate.guard_distance())
			GLOB.rd_guard_disagreements++
#endif
		if(distance < best_distance)
			best_distance = distance
			. = candidate

/// No reader/preloader or SSatoms source is owned across this wait. An approached yard
/// can interrupt a distant stamp between slices, each keeping its own bounds and receipts.
/datum/rd_planet_plan/proc/check_ruin_turn()
	while(active_ruin)
		if(!build_owner_valid())
			return FALSE
		var/list/views = active_ruin.collect_guard_views()
		if(late_running && !urgent_ruin && !rd_ho_in_commit && length(GLOB.clients))
			urgent_ruin = find_urgent_ruin(views)
		if(urgent_ruin && urgent_ruin != active_ruin && !rd_ho_in_commit)
			var/datum/rd_ruin_site/priority = urgent_ruin
			var/stamped = stamp_guarded_ruin(priority)
			urgent_ruin = null
			if(!stamped)
				if(!build_owner_valid())
					return FALSE
				// Only the urgent ruin failed while the planet is staying loaded:
				// retire that single yard and let the interrupted stamp and remaining ruins finish.
				priority.release()
				pending_ruins -= priority
				log_mapping("Planet [owner_planet] skipped failed urgent ruin [priority.ruin?.name] and resumed remaining stamps.")
			continue
		var/blocked = !active_ruin.nearest_guard_view(views) || active_ruin.display_blocked()
#ifdef RUSTDREAM_RUIN_SHADOW
		GLOB.rd_block_comparisons++
		if(blocked != active_ruin.view_blocked())
			GLOB.rd_guard_disagreements++
#endif
		if(!blocked)
			ruin_guard_tick = world.time
			return TRUE
		if(Master.rd_service_owner == src)
			Master.rd_end_service()
		sleep(world.tick_lag)
	return TRUE

/obj/structure/overmap/planet/proc/rd_finish_pending_ruins(datum/rd_planet_plan/plan)
	if(QDELETED(src) || plan != rd_build || !plan?.build_owner_valid())
		return
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("ruins_deferred")
#endif
	plan.late_running = TRUE
	plan.begin_stamp()
	var/paused_cleanup = FALSE
	if(SSrd_cleanup)
		SSrd_cleanup.active_builds++
		paused_cleanup = TRUE
	// No try/catch here: it would turn one runtime in any ruin atom into the loss of every ruin after it.
	// A runtime inside the helper ends the helper only, so the count below is still given back.
	rd_stamp_pending_ruins(plan)
	if(paused_cleanup)
		SSrd_cleanup.active_builds--
	plan.late_running = FALSE
	plan.end_stamp()
	if(rd_ruin_budget == plan)
		rd_end_ruins()
	if(rd_build == plan && !length(plan.pending_ruins) && !plan.cancel_ruins)
		QDEL_NULL(rd_build)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("ruins_deferred")
#endif

/obj/structure/overmap/planet/proc/rd_stamp_pending_ruins(datum/rd_planet_plan/plan)
	rd_begin_ruins()
	while(length(plan.pending_ruins) && plan.build_owner_valid())
		var/datum/rd_ruin_site/placement = plan.pending_ruins[1]
		var/stamped = plan.stamp_guarded_ruin(placement)
		plan.urgent_ruin = null
		if(!stamped)
			if(!plan.build_owner_valid())
				break
			placement.release()
			plan.pending_ruins -= placement
			log_mapping("Planet [name] skipped failed ruin [placement.ruin?.name] and continued with [length(plan.pending_ruins)] remaining yards.")
			continue
	if(!length(plan.pending_ruins) && plan.build_owner_valid())
		footprint.add_planetary_faction_to_existing_mobs()

/obj/structure/overmap/planet/proc/rd_stop_pending_ruins()
	var/datum/rd_planet_plan/plan = rd_ruin_budget || rd_build
	if(!plan || QDELETED(plan))
		return
	plan.cancel_ruins = TRUE
	while(!QDELETED(plan) && (plan.late_running || plan.rd_active_stamps))
		sleep(world.tick_lag)

#undef RD_RUIN_GUARD_RADIUS
#undef RD_RUIN_READY_RADIUS

/datum/map_template/ruin/proc/rd_corner_fits(list/row, datum/map_footprint/site, strip_top)
	if(row[3] != 1 || !isnum(row[1]) || !isnum(row[2]) || row[1] != round(row[1]) || row[2] != round(row[2]))
		return FALSE
	var/pad = TRANSITIONEDGE + SPACERUIN_MAP_EDGE_PAD
	return row[1] >= pad && row[2] >= pad && site.low_y + row[2] > strip_top && \
		row[1] + width + pad <= site.get_width() && row[2] + height + pad <= site.get_height()

/// set_loc has already moved the turf's native contents membership. Publish its DM area indexes.
/// Existing live lighting corners, signals and baseturf layers need the game's transfer hooks.
/proc/rd_ruin_live_ground(turf/tile, area/assigned, area/old_area, turf_type)
	if(assigned)
		LISTASSERTLEN(old_area.turfs_to_uncontain_by_zlevel, tile.z, list())
		LISTASSERTLEN(assigned.turfs_by_zlevel, tile.z, list())
		old_area.turfs_to_uncontain_by_zlevel[tile.z] += tile
		assigned.turfs_by_zlevel[tile.z] += tile
	if(turf_type)
		tile.load_on_top(turf_type, CHANGETURF_DEFER_CHANGE)
	else if(assigned)
		tile.on_change_area(old_area, assigned)

/// The caller passes the same job's row from rd_planet_take("ruins"), and its one-based index.
/// A declined template is loaded once at the planned position using the ordinary loader.
/datum/map_template/ruin/proc/rd_load_planned(job, index, turf/origin, list/row)
	if(row[4] != type || row[3] != 1 || !origin)
		return null
	var/turf/corner = locate(origin.x + row[1], origin.y + row[2], origin.z)
	if(!corner || corner.x + width - 1 > world.maxx || corner.y + height - 1 > world.maxy)
		return null
	var/datum/rd_planet_plan/budget = rd_template_budget(corner)
	if(budget && !budget.build_owner_valid())
		return null
	if(isnull(rd_area_paths) || rd_fallback_reason)
		return load(corner)
	budget?.begin_stamp()
	. = rd_stamp_planned(job, index, origin, corner, budget)
	budget?.end_stamp()

/datum/map_template/ruin/proc/rd_stamp_planned(job, index, turf/origin, turf/corner, datum/rd_planet_plan/budget)
	var/list/bounds = list(corner.x, corner.y, corner.z, corner.x + width - 1, corner.y + height - 1, corner.z)
	// Mirror map_template/load's air detachment before any live turf replacement.
	var/list/to_rebuild = SSair.adjacent_rebuild
	for(var/turf/border as anything in CORNER_BLOCK_OFFSET(corner, width + 2, height + 2, -1, -1))
		if(budget && !budget.check_budget())
			return null
		SSair.remove_from_active(border)
		to_rebuild -= border
		for(var/turf/neighbor as anything in border.atmos_adjacent_turfs)
			neighbor.atmos_adjacent_turfs?.Remove(border)
		border.atmos_adjacent_turfs?.Cut()
	var/datum/rd_template_load/receipt = new
	var/datum/parsed_map/reader = new
	reader.rd_budget = budget
	reader.rd_receipt = receipt
	if(!reader.rd_begin_slice())
		return null
	budget?.hold_stamp_smoothing(receipt, corner, width, height)
	var/result = rd_spawn_bound_ruin(job, index, origin, corner, budget)
	reader.rd_end_slice()
	if(istext(result))
		budget?.release_stamp_smoothing(receipt)
		return (!budget || budget.build_owner_valid()) ? load(corner) : null
	if(!islist(result))
		rd_finish_cancelled_stamp_init(bounds, budget, receipt)
		budget?.release_stamp_smoothing(receipt)
		log_mapping("Native stamp failed after starting [mappath] at ([corner.x],[corner.y],[corner.z]).")
		return null
	for(var/turf/tile as anything in block(corner, locate(bounds[MAP_MAXX], bounds[MAP_MAXY], corner.z)))
		if(budget && !budget.check_budget())
			rd_finish_cancelled_stamp_init(bounds, budget, receipt)
			budget.release_stamp_smoothing(receipt)
			return null
		tile.AfterChange(CHANGETURF_IGNORE_AIR)
	require_area_resort()
	if(!isnull(budget?.ruin_turfs))
		budget.record_ruin_bounds(bounds)
	// Includes pre-existing movables, areas, turfs, late loaders, power, pipes and border air.
	initTemplateBounds(bounds, budget, receipt)
	budget?.release_stamp_smoothing(receipt)
	if(budget && !budget.build_owner_valid())
		return null
	if(has_ceiling)
		generate_ceiling(get_affected_turfs(corner), budget)
#ifdef RUSTDREAM_BENCH
	rd_native_loads++
#endif
	return bounds

/// The native stamp invokes turf callbacks. The caller owns the reader until this returns.
/datum/map_template/ruin/proc/rd_spawn_bound_ruin(job, index, turf/origin, turf/corner, datum/rd_planet_plan/budget)
	var/list/bindings = list("origin" = origin)
	for(var/area_type in rd_area_paths)
		var/area/instance = GLOB.areas_by_type[area_type]
		if(ispath(area_type, /area/ruin) && (budget?.job || (planet_ruin_area_instancing_on_z(corner.z) && instance?.has_contained_turfs())))
			instance = new_planet_ruin_area(area_type)
		if(!instance)
			instance = new area_type(null)
		bindings[area_type] = instance
	return RD_CALL("rd_ruin_spawn")(job, index, bindings)

/// The native region index iterates the same row-major coordinates and each turf's contents
/// in insertion order. Existing pipes and cables still participate in network setup.
/datum/rd_planet_plan/proc/collect_template_atoms(list/bounds, list/turfs, list/areas, list/cables, list/atmos_machines)
	var/list/pending = list()
	var/scanned = 0
	for(var/turf/tile as anything in turfs)
		if(!(scanned++ % 16) && !check_budget())
			return null
		areas |= tile.loc
		if(!(tile.flags_1 & INITIALIZED_1))
			pending += tile
	var/list/fixtures = RD_CALL("rd_region_contents")(bounds[MAP_MINZ], bounds[MAP_MINX], bounds[MAP_MINY], bounds[MAP_MAXX] - bounds[MAP_MINX] + 1, bounds[MAP_MAXY] - bounds[MAP_MINY] + 1)
	if(!islist(fixtures))
		return null
	for(var/atom/movable/member in fixtures)
		if(!(scanned++ % 16) && !check_budget())
			return null
		if(QDELETED(member) || istype(member, /obj/docking_port/mobile))
			continue
		if(!(member.flags_1 & INITIALIZED_1))
			pending += member
		if(istype(member, /obj/structure/cable))
			cables += member
		else if(istype(member, /obj/machinery/atmospherics))
			atmos_machines += member
			var/obj/machinery/atmospherics/machine = member
			machine.rd_template_atmos_pending++
	return areas + pending

/// Mirror the two neighbouring-source wakeups from lighting_object/New for reused overlays.
/// Only the template and its one-tile border can contain such a source.
/turf/proc/rd_wake_ruin_edge_light(list/reused_lights)
	for(var/turf/neighbor as anything in RANGE_TURFS(1, src))
		if(!reused_lights[neighbor])
			continue
		if(isspaceturf(src))
			var/turf/open/space/space_tile = src
			space_tile.enable_starlight()
			return
		var/area/dark_area = neighbor.loc
		if(!dark_area.ambient_lighting && !istype(neighbor, /turf/cordon))
			enable_ambient_bleed(loc)
			return
