/**
 * # RustDream Three-Level Planet Stacks (WP-45)
 *
 * Drives multi-level (surface / caves / deep caves) planet generation over the WP-44
 * worker + level-commit bridge:
 *
 *  1. Claims one footprint slot across three consecutive z-levels via SSovermap.claim_free_stack()
 *     (minting bottom-up via SSmapping.add_new_zlevel_stack() when fresh, with ZTRAIT_UP/ZTRAIT_DOWN
 *     enforcing closed top-above and bottom-below boundaries).
 *  2. Creates per-depth area instances before entering the commit loop, then commits all three
 *     levels back-to-back with NO sleep between commits and atomic rd_level_release rollback if a
 *     later commit fails.
 *  3. Runs per-level eager initialization under the tick budget, deepest level last (surface,
 *     caves, deep caves), deferring SSicon_smooth across all three layers until eager init finishes.
 *  4. Seeds surface ruins, drains and applies v2 plans (bleed, objects, mobs, spawners, megafauna,
 *     anomalies) across all three depths, and places traversal at each row of the `links` stream
 *     (stone ledge stairs + planetary-atmos openspace matching the ice_traverse prototype where
 *     cardinal exit/approach geometry fits; paired ladders as fallback).
 *  5. Tears down all three levels via rd_level_release (with legacy sweep fallback) and returns
 *     all three sibling footprints together.
 */

// ---- WP-37B STAND-IN START -----------------------------------------------------------
// WP-37b (bindings.dm, images.dm, planet_build.dm, planet_teardown.dm) has not landed on
// this branch yet. Keep the stand-in procs prefixed `rd_stack_*` and idempotent via
// rd_var_bound() so merging with WP-37b has no duplicate-proc conflicts and can swap these
// calls to SSrd_planet_tiles / rd_refresh_turfs / rd_release_planet directly.

/// Active stacked planet builds currently initializing committed eager turfs in slices.
/// Checked by SSicon_smooth so an initialized wall does not smooth against an uninitialized
/// committed neighbour whose smoothing_groups are still unparsed.
GLOBAL_LIST_EMPTY(rd_stack_initializing_planets)

/proc/rd_stack_pending_smoothing(atom/thing)
	var/turf/where = get_turf(thing)
	if(!where)
		return null
	for(var/datum/rd_planet_plan/plan as anything in GLOB.rd_stack_initializing_planets)
		var/datum/map_footprint/site = plan?.site
		if(!site || isnull(site.low_x))
			continue
		if(where.x < site.low_x - 1 || where.x > site.high_x + 1 || where.y < site.low_y - 1 || where.y > site.high_y + 1)
			continue
		if(site.footprint_for_z(where.z))
			return plan
	return null

/datum/rd_planet_plan/proc/finish_stack_smoothing()
	if(!(src in GLOB.rd_stack_initializing_planets))
		return
	GLOB.rd_stack_initializing_planets -= src
	SSicon_smooth?.free_deferred(src)

/// Exact runtime Initialize chains reviewed for empty, unstacked surface turfs (mirrors WP-37b images.dm).
/proc/rd_stack_reviewed_turfs()
	var/static/list/reviewed = list(
		/turf/open/floor/plating/mossy_stone, /turf/open/floor/plating/rubble, /turf/open/floor/plating/tunnel,
		/turf/open/misc/asteroid/planetary_basalt/lava_land_surface, /turf/open/misc/asteroid/snow/breathable,
		/turf/open/misc/asteroid/sand/beach, /turf/open/misc/asteroid/sand/beach/dense,
		/turf/open/misc/dirt/dry, /turf/open/misc/dirt/jungle, /turf/open/misc/dirt/jungle/dark,
		/turf/open/misc/dirt/jungle/wasteland, /turf/open/misc/dirt/snow, /turf/open/misc/dust, /turf/open/misc/wasteland,
	)
	return reviewed

/// Same bottom-to-top chain and shared list identity as assemble_baseturfs().
/proc/rd_stack_image_baseturfs(turf/path)
	var/turf/base = initial(path.baseturfs) || path
	if(islist(base))
		return string_list(base)
	var/list/stack = list(base)
	while(initial(base.baseturfs) != base)
		base = initial(base.baseturfs)
		if(!base || (base in stack))
			throw EXCEPTION("Invalid baseturfs chain for [path]")
		stack.Insert(1, base)
	return length(stack) == 1 ? base : string_list(stack)

/proc/rd_stack_register_image_context(turf/open/path, list/recipe)
#ifdef PLANETARY_ATMOS_SHARED_MIX
	var/static/list/registered = list()
	var/gas = recipe["gas"]
	var/list/gases = registered[path]
	if(!gases)
		registered[path] = gases = list()
	if(gases[gas])
		return
	var/datum/gas_mixture/immutable/planetary/shared_turf/shared = GLOB.planetary_shared_turf_air[gas]
	if(!shared)
		shared = new
		shared.parse_string_immutable(gas)
		GLOB.planetary_shared_turf_air[gas] = shared
	var/turf/parent = path.parent_type
	if(initial(path.temperature) != initial(parent.temperature) && initial(path.temperature) != shared.temperature)
		return
	if(!SSair.planetary[gas])
		var/datum/gas_mixture/immutable/planetary/above = new
		above.parse_string_immutable(gas)
		SSair.planetary[gas] = above
	var/list/row = list(
		"initial_gas_mix" = gas,
		"air" = shared,
		"flags_1" = initial(path.flags_1) | INITIALIZED_1,
		"baseturfs" = rd_stack_image_baseturfs(path),
		"name" = initial(path.name),
	)
	var/signature = initial(path.smoothing_groups)
	if(signature)
		SET_SMOOTHING_GROUPS(signature, row["smoothing_groups"])
	signature = initial(path.canSmoothWith)
	if(signature)
		SET_SMOOTHING_GROUPS(signature, row["canSmoothWith"])
	var/list/states = list()
	for(var/list/ticket as anything in recipe["icon_variants"])
		states |= ticket[2]
	if(!length(states))
		states += initial(path.icon_state)
	for(var/state in states)
		row["icon_state"] = state
		RD_CALL("rd_image_define")(path, row)
	gases[gas] = TRUE
#endif

/// Idempotently binds planet turf columns and registers baseline reviewed open-turf images.
/// Compatible with both level v1 (byond-dmb-next-36a7bde / wp44) and level v2 (WP-37b).
/proc/rd_stack_ensure_tile_registration()
	var/static/ready = FALSE
	if(ready)
		return TRUE
	if(!rd_has("level") || !rd_has("vars") || !rd_has("planet", 2) || !rd_has("job"))
		return FALSE
	try
		if(!RD_CALL("rd_var_bound")(/turf, "generating_biome"))
			RD_CALL("rd_var_bind")(list( \
				list(/turf, "generating_biome", "tile", "palette8"), \
				list(/turf, "turf_flags", "tile", "u32"), \
				list(/turf, "planet_river", "tile", "bit"), \
				list(/turf/closed/mineral, "mineralType", "tile", "palette8"), \
				list(/turf/closed/mineral, "mineralAmt", "tile", "u8"), \
				list(/turf/closed/mineral, "scan_state", "tile", "palette16"), \
				list(/turf/closed/mineral, "turf_type", "tile", "palette8"), \
				list(/turf, "smoothing_junction", "tile", "u8"), \
				list(/turf, "atmos_adjacent_turfs", "tile", "val")))
		for(var/turf/open/path as anything in rd_stack_reviewed_turfs())
			try
				rd_stack_register_image_context(path, rd_tile_class_spec(path, null))
			catch(var/exception/img_error)
				// Stacked levels always fall back to eager initialization inside rd_level_commit,
				// so declined image registration (e.g. pre-d9c6529 engines whose table() cannot
				// see /var/global lists on GLOB) is non-fatal for stacked planets.
				log_mapping("RustDream stack image registration skipped (eager fallback active): [img_error]")
				break
		ready = TRUE
	catch(var/exception/error)
		log_mapping("RustDream stack tile registration declined: [error]")
		return FALSE
	return TRUE

/proc/rd_stack_can_commit()
	return rd_stack_ensure_tile_registration()

/// Wraps rd_region_touched across level v1 (5 args) and level v2 (6 args with include_images).
/proc/rd_stack_region_touched(z_value, x1, y1, w, h)
	if(rd_has("level", 2))
		return RD_CALL("rd_region_touched")(z_value, x1, y1, w, h, TRUE)
	return RD_CALL("rd_region_touched")(z_value, x1, y1, w, h)

/// Replace this area's per-z turf list from the engine and discard queued removals for it.
/area/proc/rd_stack_refresh_turfs(z_level)
	LISTASSERTLEN(turfs_by_zlevel, z_level, list())
	turfs_by_zlevel[z_level] = RD_CALL("rd_area_turfs")(src, z_level)
	if(length(turfs_to_uncontain_by_zlevel) >= z_level)
		turfs_to_uncontain_by_zlevel[z_level] = list()
		trim_trailing_empty_uncontain_lists()

/// Native level-release teardown for one layer of a committed stacked planet.
/// Returns TRUE if released cleanly, FALSE to let the legacy sweeps take over.
/datum/space_level/proc/rd_stack_try_release(datum/map_footprint/site, whole_level, datum/rd_planet_plan/budget)
	if(!budget?.rd_stack_commit || !rd_stack_can_commit())
		return FALSE
	if(!site || isnull(site.low_x) || site.z_value != z_value)
		return FALSE
	var/list/rects = list(list(site.low_x, site.low_y, site.high_x, site.high_y))
	if(whole_level)
		if(can_sweep_by_slot(site))
			rects += cordon_strips
		else
			rects = list(list(1, 1, world.maxx, world.maxy))
	var/area/reset_area = GLOB.areas_by_type[world.area]
	var/list/vacated = list()
	for(var/list/rect as anything in rects)
		if(!rd_stack_release_rect(rect, reset_area, vacated, budget))
			for(var/area/region as anything in vacated)
				region.rd_stack_refresh_turfs(z_value)
			reap_emptied_areas(vacated - reset_area)
			return FALSE
		budget.check_budget()
	for(var/area/region as anything in vacated)
		region.rd_stack_refresh_turfs(z_value)
	if(length(GLOB.station_turfs))
		var/list/kept_station_turfs = list()
		for(var/turf/registered as anything in GLOB.station_turfs)
			if(registered && registered.z == z_value && (whole_level || site.contains_turf(registered)))
				continue
			kept_station_turfs += registered
		GLOB.station_turfs = kept_station_turfs
	reap_emptied_areas(vacated - reset_area)
	if(whole_level)
		cordon_placed = FALSE
		cordon_breached = FALSE
		cordon_strips = null
	else
		for(var/turf/border as anything in map_boundary_ring(site.low_x, site.low_y, site.high_x, site.high_y, z_value))
			border.air_update_turf(TRUE, TRUE)
			budget.check_budget()
	return TRUE

/datum/space_level/proc/rd_stack_release_rect(list/rect, area/reset_area, list/vacated, datum/rd_planet_plan/budget)
	var/x1 = rect[1]
	var/y1 = rect[2]
	var/w = rect[3] - x1 + 1
	var/h = rect[4] - y1 + 1
	// Release keyed bodies (including ones in lockers) before deleting contents.
	for(var/mob/living/body as anything in GLOB.mob_living_list.Copy())
		var/turf/where = body.key ? get_turf(body) : null
		if(where?.z == z_value && ISINRANGE(where.x, x1, rect[3]) && ISINRANGE(where.y, y1, rect[4]))
			body.ghostize(can_reenter_corpse = FALSE)
			body.key = null
	var/list/observers = list()
	var/list/receipt
	try
		var/list/members = RD_CALL("rd_region_contents")(z_value, x1, y1, w, h)
		for(var/pass in 1 to 4)
			for(var/atom/movable/member as anything in members)
				budget.check_budget()
				var/turf/tile = member?.loc
				if(!isturf(tile) || tile.z != z_value || !ISINRANGE(tile.x, x1, rect[3]) || !ISINRANGE(tile.y, y1, rect[4]))
					continue
				if(istype(member, /mob/dead) || QDELETED(member))
					continue
				if(istype(member, /obj/machinery/duct))
					var/obj/machinery/duct/duct = member
					duct.drop_on_wrench = null
				qdel(member)
			members = RD_CALL("rd_region_contents")(z_value, x1, y1, w, h)
			var/live = FALSE
			for(var/atom/movable/member as anything in members)
				if(!istype(member, /mob/dead))
					live = TRUE
					break
			if(!live)
				break
			if(pass == 4)
				return FALSE
		var/list/touched = rd_stack_region_touched(z_value, x1, y1, w, h)
		for(var/turf/tile as anything in touched)
			budget.check_budget()
			if(isarea(tile.loc))
				vacated |= tile.loc
			if(isopenspaceturf(tile))
				tile.UnregisterSignal(tile, COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON)
			tile.scrub_lighting_for_teardown()
			tile.scrub_datum_state_for_raw_swap()
			var/turf/open/open = tile
			if(isopenturf(open) && (open.excited || open.excited_group))
				SSair.remove_from_active(open)
			if(isspaceturf(tile) && tile.light_on)
				GLOB.starlight -= tile
		// Revalidate after the last yield, strip any turf SSair re-activated while we
		// yielded, and park observers while rd_level_release runs. No yield after this point.
		members = RD_CALL("rd_region_contents")(z_value, x1, y1, w, h)
		for(var/atom/movable/member as anything in members)
			if(!istype(member, /mob/dead))
				return FALSE
		if(SSair.initialized)
			for(var/turf/open/active_tile as anything in SSair.active_turfs.Copy())
				if(active_tile && active_tile.z == z_value && ISINRANGE(active_tile.x, x1, rect[3]) && ISINRANGE(active_tile.y, y1, rect[4]))
					SSair.remove_from_active(active_tile)
			for(var/datum/excited_group/group as anything in SSair.excited_groups.Copy())
				for(var/turf/open/member_turf as anything in group.turf_list)
					if(member_turf && member_turf.z == z_value && ISINRANGE(member_turf.x, x1, rect[3]) && ISINRANGE(member_turf.y, y1, rect[4]))
						group.garbage_collect()
						break
			for(var/turf/rebuild_tile as anything in SSair.adjacent_rebuild.Copy())
				if(rebuild_tile && rebuild_tile.z == z_value && ISINRANGE(rebuild_tile.x, x1, rect[3]) && ISINRANGE(rebuild_tile.y, y1, rect[4]))
					SSair.adjacent_rebuild -= rebuild_tile
			for(var/turf/open/hp_tile as anything in SSair.high_pressure_delta.Copy())
				if(hp_tile && hp_tile.z == z_value && ISINRANGE(hp_tile.x, x1, rect[3]) && ISINRANGE(hp_tile.y, y1, rect[4]))
					SSair.high_pressure_delta -= hp_tile
					if(SSair.currentpart == SSAIR_HIGHPRESSURE)
						SSair.currentrun -= hp_tile
			for(var/turf/sc_tile as anything in SSair.active_super_conductivity.Copy())
				if(sc_tile && sc_tile.z == z_value && ISINRANGE(sc_tile.x, x1, rect[3]) && ISINRANGE(sc_tile.y, y1, rect[4]))
					SSair.active_super_conductivity -= sc_tile
					if(SSair.currentpart == SSAIR_SUPERCONDUCTIVITY)
						SSair.currentrun -= sc_tile
		for(var/mob/dead/ghost as anything in members)
			observers[ghost] = ghost.loc
			ghost.moveToNullspace()
		receipt = RD_CALL("rd_level_release")(z_value, x1, y1, w, h, /turf/open/space/basic, reset_area)
	catch(var/exception/error)
		log_mapping("RustDream stack release on z[z_value] at ([x1],[y1]) declined: [error]")
	for(var/mob/dead/ghost as anything in observers)
		if(!QDELETED(ghost) && !ghost.loc)
			ghost.forceMove(observers[ghost])
	if(!receipt)
		return FALSE
	if(islist(receipt["previous_areas"]))
		vacated |= receipt["previous_areas"]
	vacated |= reset_area
	return TRUE

// ---- WP-37B STAND-IN END -------------------------------------------------------------

// ---- Multi-level planet recipe hooks, areas and openspace turf -----------------------

/datum/planet
	/// Number of consecutive z-levels this planet definition generates (1 = single-level
	/// planet; 3 = surface, caves and deep caves built through WP-44/WP-45).
	var/planet_levels = 1

/// Optional per-depth v2 level_specs list (surface-to-deep). Null lets the engine pick
/// its defaults (cave_only 0/1/1, CA +0/+5/+10, rivers 1/0/0, 2 links per pair spaced 12).
/datum/planet/proc/rd_level_specs()
	return null

/// Cached v2 planet definition handle for stacked recipes, including optional level_specs
/// and pre-registered reviewed images.
/datum/planet/proc/rd_stack_type_handle()
	if(!rd_stack_can_commit())
		return 0
	var/static/list/stack_handles = list()
	if(stack_handles[type])
		return stack_handles[type]
	var/list/spec = rd_spec(2)
	if(isnull(spec))
		return 0
	var/list/level_specs = rd_level_specs()
	if(length(level_specs))
		spec["level_specs"] = level_specs
	var/list/classes = spec["tile_classes"]
	for(var/turf/open/path as anything in rd_stack_reviewed_turfs())
		if(classes[path])
			try
				rd_stack_register_image_context(path, classes[path])
			catch()
				break
	var/handle = RD_CALL("rd_planet_define")(spec)
	if(handle)
		stack_handles[type] = handle
		return handle
	return 0

/// Returns the number of consecutive z-levels this overmap planet requires.
/obj/structure/overmap/planet/proc/get_planet_levels()
	if(!is_terrain_planet())
		return 1
	var/datum/planet/recipe = initial(planet.planet_template)
	return max(1, initial(recipe.planet_levels) || 1)

/// Middle-layer cave area for stacked planets. Statically lit and dark like surface caves
/// (matches the ice_traverse mid-cave area).
/area/overmap_encounter/planetoid/cave/stack_mid
	name = "\improper Subterranean Caverns"
	sound_environment = SOUND_ENVIRONMENT_CAVE
	ambientsounds = SPOOKY
	outdoors = FALSE
	static_lighting = TRUE
	base_lighting_alpha = 0

/// Deepest-layer cave area for stacked planets. Statically lit with a dim cold ambient
/// wash so cavern walls and ledges stay legible without a headlamp (matches ice_traverse deep).
/area/overmap_encounter/planetoid/cave/stack_deep
	name = "\improper Deep Caverns"
	sound_environment = SOUND_ENVIRONMENT_CAVE
	ambientsounds = SPOOKY
	outdoors = FALSE
	static_lighting = TRUE
	base_lighting_alpha = 48
	base_lighting_color = "#84B9CF"

/// Planetary-atmosphere open space placed above stone-ledge stairs in stacked planets.
/// Unlike /turf/open/openspace/icemoon, never self-replaces on NO_RUINS landing cells.
/turf/open/openspace/planet_stack
	name = "cavern drop"
	desc = "A drop into the caverns below."
	baseturfs = /turf/open/openspace/planet_stack
	planetary_atmos = TRUE
	initial_gas_mix = ICEMOON_DEFAULT_ATMOS

// ---- Stacked plan state & overmap planet hooks ---------------------------------------

/datum/rd_planet_plan
	/// Depth count requested for this plan (1 = ordinary single-level planet, 3 = stack).
	var/stack_levels = 1
	/// TRUE when this plan committed terrain through rd_level_commit (used by teardown).
	var/rd_stack_commit = FALSE
	/// Surface-first list of rd_level_commit receipts [1..stack_levels].
	var/list/stack_receipts
	/// Surface-first list of assoc area whitelists owned at each depth [1..stack_levels].
	var/list/stack_owned_areas_by_depth
	/// Union assoc list of all owned planetoid areas across all depths.
	var/list/stack_all_owned_areas
	/// Surface-first timing telemetry captured during build (ms).
	var/list/stack_commit_ms
	var/list/stack_convert_ms
	var/list/stack_eager_counts
	var/list/stack_eager_wall_ms
	var/list/stack_eager_active_ms
	/// Placed traversal summaries for logging and diagnostics.
	var/list/stack_placed_links
	/// Surface turfs covered by worker-planned ruins stamped during this build.
	var/list/stack_ruin_turfs
	/// Count of worker-planned ruins stamped on depth 1.
	var/stack_ruins_placed = 0

/obj/structure/overmap/planet
	/// TRUE when this planet's loaded interior was committed via the WP-45 stack path.
	var/rd_stack_native_ground = FALSE
	/// Last completed stack build metrics (commit/eager ms, link summaries), for inspection.
	var/list/rd_stack_last_metrics

/// Speculatively submits a multi-level worker job for a stacked planet.
/obj/structure/overmap/planet/proc/rd_stack_prepare_plan()
	var/levels = get_planet_levels()
	if(levels < 2 || !is_terrain_planet() || !rd_stack_can_commit())
		return null
	var/datum/planet/recipe = initial(planet.planet_template)
	var/size = min(initial(recipe.planet_size), MAP_SLOT_SIDE)
	var/band = clamp(get_effective_zone_band() - ZONE_GREEN, 0, 2)
	if(rd_prewarm && rd_prewarm.stack_levels == levels && rd_prewarm.recipe == recipe && rd_prewarm.size == size && rd_prewarm.band == band)
		return rd_prewarm
	rd_drop_prewarm()
	var/datum/planet/definition = new recipe
	var/handle = definition.rd_stack_type_handle()
	qdel(definition)
	if(!handle)
		return null
	var/datum/rd_planet_plan/plan = new
	plan.stack_levels = levels
	plan.rd_stack_commit = TRUE
	plan.recipe = recipe
	plan.band = band
	plan.size = size
	plan.seed = rand(1, 16777215)
	plan.job = RD_CALL("rd_planet_submit")(handle, list(
		"width" = size,
		"height" = size,
		"band" = band,
		"seed" = plan.seed,
		"deadline" = null,
		"levels" = levels,
	))
	if(!plan.job)
		qdel(plan)
		return null
	rd_prewarm = plan
	rd_expiry = addtimer(CALLBACK(src, PROC_REF(rd_drop_prewarm)), 2 MINUTES, TIMER_STOPPABLE)
	return plan

/// Acquires and waits for a ready multi-level worker plan before claiming stack ground.
/obj/structure/overmap/planet/proc/rd_stack_acquire_plan(obj/structure/overmap/ship/waiting_ship)
	var/datum/rd_planet_plan/plan
	try
		plan = rd_stack_prepare_plan()
		if(!plan)
			return null
		rd_prewarm = null
		rd_drop_prewarm()
		plan.courses.Cut()
		if(rd_job_wait(plan.job) != RD_JOB_DONE)
			qdel(plan)
			return null
		plan.info = RD_CALL("rd_planet_info")(plan.job)
		if(!islist(plan.info) \
			|| plan.info["width"] != plan.size \
			|| plan.info["height"] != plan.size \
			|| plan.info["levels"] != plan.stack_levels \
			|| plan.info["tiles"] != plan.size * plan.size * plan.stack_levels)
			throw EXCEPTION("Worker returned inconsistent stacked planet dimensions")
	catch(var/exception/error)
		log_mapping("Stacked planet [name] could not acquire a worker plan: [error]")
		qdel(plan)
		return null
	plan.work_left = plan.info["tiles"] + plan.info["objects"] + plan.info["mobs"] + plan.info["bleed"] + plan.info["links"]
	var/until_move = waiting_ship?.movement_callback_id ? timeleft(waiting_ship.movement_callback_id) : 0
	plan.deadline = world.time + (until_move > 0 ? until_move : 10 SECONDS)
	return plan

// ---- Three-level stack build ---------------------------------------------------------

/**
 * Updates traits on an underground stack level (depths 2..D) when the first tenant takes
 * the level. Preserves ZTRAIT_UP and ZTRAIT_DOWN permanently and deliberately registers no
 * weather site or climate storm trait underground.
 */
/obj/structure/overmap/planet/proc/apply_stack_underground_traits(datum/space_level/level, list/new_traits, first_tenant = null)
	if(isnull(level))
		return FALSE
	if(isnull(first_tenant))
		first_tenant = length(level.footprints) <= 1
	if(!first_tenant)
		return TRUE

	var/preserved_up = level.traits[ZTRAIT_UP]
	var/preserved_down = level.traits[ZTRAIT_DOWN]
	for(var/old_trait in level.traits)
		var/list/trait_levels = SSmapping.z_trait_levels[old_trait]
		if(trait_levels)
			trait_levels -= level.z_value

	level.traits = new_traits.Copy()
	if(preserved_up)
		level.traits[ZTRAIT_UP] = preserved_up
	if(preserved_down)
		level.traits[ZTRAIT_DOWN] = preserved_down

	for(var/new_trait in level.traits)
		var/list/trait_levels = SSmapping.z_trait_levels[new_trait]
		if(!trait_levels)
			trait_levels = list()
			SSmapping.z_trait_levels[new_trait] = trait_levels
		trait_levels |= list(level.z_value)

	SSweather.unregister_z_level(level.z_value)
	return TRUE

/**
 * Builds a multi-level stacked terrain planet (surface, caves, deep caves) through WP-44
 * and the stack slot register.
 *
 * Returns TRUE on success; FALSE if refused (ceiling, no slot, unavailable bridge, or
 * failed commit after clean rollback).
 */
/obj/structure/overmap/planet/proc/build_planet_stack(datum/worldgen_probe/parent_probe)
	var/datum/worldgen_probe/build_probe = worldgen_begin("planet-stack-build", "[display_name || name]", parent_probe?.id)
	if(!rd_build || !rd_stack_can_commit())
		worldgen_end(build_probe, "no-bridge")
		return FALSE

	var/levels = rd_build.stack_levels
	var/datum/overmap/planet/planet_info = new planet
	if(planet_info.planet_definition_error)
		log_mapping("Stacked planet '[name]' was not generated: [planet_info.planet_definition_error]")
		qdel(planet_info)
		worldgen_end(build_probe, "bad-definition")
		return FALSE
	var/planet_size = planet_info.planet_size
	var/ruin_trait = planet_info.ruin_type
	var/planet_type = planet_info.planet_template
	var/weather_trait = planet_info.weather_trait
	var/area/surface_area_type = planet_info.surface_area
	var/turf/ground_baseturf = planet_info.baseturf
	qdel(planet_info)

	if(isnull(zone_band))
		zone_band = SSovermap.get_zone_band_for_turf(get_turf(src))

	var/list/surface_traits = list(ZTRAIT_MINING = TRUE, ZTRAIT_LINKAGE = UNAFFECTED)
	if(ruin_trait)
		surface_traits[ruin_trait] = TRUE
	if(ground_baseturf)
		surface_traits[ZTRAIT_BASETURF] = ground_baseturf

	var/list/underground_traits = list(ZTRAIT_MINING = TRUE, ZTRAIT_LINKAGE = UNAFFECTED)
	if(ground_baseturf)
		underground_traits[ZTRAIT_BASETURF] = ground_baseturf

	// Claim the stack slot across all `levels` layers BEFORE any sleep.
	footprint = SSovermap.claim_free_stack(levels, MAP_TENANT_CLASS_PLANET_STACK, src, zone_name = "Planet Stack")
	if(isnull(footprint))
		log_mapping("SSovermap: stacked planet '[display_name || name]' could not claim a [levels]-level stack slot - build aborted")
		worldgen_end(build_probe, "no-slot")
		return FALSE

	footprint.enable_planetary_faction()
	footprint.set_stack_baseturf(ground_baseturf)
	var/datum/map_zone/zone = footprint.zone
	mapzone = zone
	var/level_first_tenant = zone.used_slot_count() <= 1

	while(zone.rd_minting)
		sleep(world.tick_lag)

	if(length(zone.z_levels) < levels)
		if(!SSmapping.z_headroom(levels))
			log_mapping("SSovermap: stacked planet '[display_name || name]' refused - insufficient z-level headroom for [levels] levels")
			var/datum/map_footprint/unlevelled = footprint
			footprint = null
			mapzone = null
			zone.release_slot(unlevelled)
			worldgen_end(build_probe, "z-ceiling")
			return FALSE
		zone.rd_minting = TRUE
		var/list/level_names = list("Planet surface", "Planet caverns", "Planet deep caverns")
		var/list/per_level_traits = list(surface_traits)
		for(var/k in 2 to levels)
			per_level_traits += list(underground_traits)
		var/list/minted = SSmapping.add_new_zlevel_stack(
			level_names,
			per_level_traits,
			depth = levels,
			mint_reason = "stacked planet '[display_name || name]' claimed [footprint.describe()] of a fresh [levels]-level stack zone - [SSovermap.describe_zone_occupancy(zone)]",
		)
		zone.rd_minting = FALSE
		if(length(minted) != levels)
			log_mapping("SSovermap: stacked planet '[display_name || name]' refused - stack mint returned [length(minted)]/[levels] levels")
			var/datum/map_footprint/unlevelled_after = footprint
			footprint = null
			mapzone = null
			zone.release_slot(unlevelled_after)
			worldgen_end(build_probe, "z-ceiling")
			return FALSE
		zone.add_space_level_stack(minted)

	if(!footprint.attach_stack_levels(zone.z_levels))
		log_mapping("SSovermap: stacked planet '[display_name || name]' could not attach [levels] stack levels")
		var/datum/map_footprint/unattached = footprint
		footprint = null
		mapzone = null
		zone.release_slot(unattached)
		worldgen_end(build_probe, "attach-failed")
		return FALSE

	// Verify consecutive surface-downward z-ordering invariant before committing.
	var/datum/space_level/surface_level = zone.z_levels[1]
	var/surface_z = surface_level.z_value
	for(var/k in 1 to levels)
		var/datum/space_level/layer_level = zone.z_levels[k]
		if(!layer_level || layer_level.z_value != surface_z - k + 1)
			log_mapping("SSovermap: stacked planet '[display_name || name]' stack levels are not consecutive downward from z[surface_z]")
			var/datum/map_footprint/bad_stack = footprint
			footprint = null
			mapzone = null
			zone.release_slot(bad_stack)
			worldgen_end(build_probe, "non-consecutive-z")
			return FALSE

	if(!apply_planet_level_traits(surface_level, surface_traits, weather_trait, level_first_tenant))
		log_mapping("SSovermap: stacked planet '[display_name || name]' could not apply surface traits to z[surface_z]")
		var/datum/map_footprint/rejected = footprint
		footprint = null
		mapzone = null
		zone.release_slot(rejected)
		worldgen_end(build_probe, "no-level")
		return FALSE
	for(var/k in 2 to levels)
		apply_stack_underground_traits(zone.z_levels[k], underground_traits, level_first_tenant)

	// Narrow all three layer footprints to the exact same rectangle.
	var/bound_w = min(planet_size, footprint.get_width())
	var/bound_h = min(planet_size, footprint.get_height())
	footprint.set_stack_rect(footprint.low_x, footprint.low_y, bound_w, bound_h)
	rd_build.site = footprint

	if(footprint.get_width() != rd_build.size || footprint.get_height() != rd_build.size)
		log_mapping("SSovermap: stacked planet '[display_name || name]' slot size mismatch ([footprint.get_width()]x[footprint.get_height()] vs [rd_build.size])")
		worldgen_end(build_probe, "size-mismatch")
		return FALSE

	// Place inter-slot cordon on all three levels once per level.
	for(var/k in 1 to levels)
		zone.z_levels[k].place_cordon(rd_build)

	if(!rd_build.can_replace_stack_substrate())
		log_mapping("SSovermap: stacked planet '[display_name || name]' stack substrate is not clean for rd_level_commit")
		worldgen_end(build_probe, "dirty-substrate")
		return FALSE

	// Commit all three levels back-to-back (NO sleep between commits) and run eager phase deepest-last.
	var/datum/worldgen_probe/stage_probe = worldgen_begin("stage", "stack-terrain", build_probe.id)
	var/datum/planet/definition = new planet_type
	try
		rd_build.install_stack_terrain(src, surface_area_type, definition)
		rd_build.run_stack_eager_phase()
	catch(var/exception/error)
		GLOB.rd_installing_mineral = null
		rd_build.finish_stack_smoothing()
		qdel(definition)
		log_mapping("Stacked planet '[name]' terrain install aborted: [error]")
		worldgen_end(stage_probe, "failed")
		worldgen_end(build_probe, "failed")
		return FALSE
	worldgen_end(stage_probe)

	// Scope weather strictly to the surface level's owned planetoid areas (never underground).
	var/list/surface_owned_areas = rd_build.stack_owned_areas_by_depth[1]
	if(weather_site && length(surface_owned_areas))
		var/list/storm_areas = list()
		for(var/area/owned_area as anything in surface_owned_areas)
			storm_areas += owned_area
		weather_site.set_owned_areas(storm_areas)

	// Dock strip NO_RUINS was written by rd_level_commit; register across all three z-levels with SSplanet_mobs.
	planet_key = "[REF(src)]"
	SSplanet_mobs.register_planet(planet_key, surface_level.z_value, footprint, zone_band)

	// Surface ruins (depth 1 only; WP-44 already flagged surface link landings and dock strip NO_RUINS).
	stage_probe = worldgen_begin("stage", "ruins", build_probe.id)
	if(!SSovermap.worldgen_claim(src, "stacked planet ruins ([name])"))
		worldgen_end(stage_probe, "queue-timeout")
		worldgen_end(build_probe, "queue-timeout")
		return FALSE
	var/used_planned_ruins = !!rd_build.info["ruins"]
	if(used_planned_ruins)
		planet_ruin_area_instancing_begin(surface_level.z_value)
		var/placed = rd_build.stamp_stack_ruins(src, surface_owned_areas)
		planet_ruin_area_instancing_end(surface_level.z_value)
		if(!placed)
			SSovermap.worldgen_release(src)
			worldgen_end(stage_probe, "invalid-plan")
			worldgen_end(build_probe, "invalid-plan")
			return FALSE
	else
		seed_planet_ruins(surface_level, planet_type, surface_area_type, surface_owned_areas)
	SSovermap.worldgen_release(src)
	worldgen_end(stage_probe)
	if(used_planned_ruins)
		rd_build.finish_stack_ruin_terrain(src)
	else
		generate_ruin_terrain(surface_level)
		light_ruin_terrain(surface_level, rd_build.surface)

	// Drain v2 population plans across all three depths (deepest level processed last).
	stage_probe = worldgen_begin("stage", "populate", build_probe.id)
	if(!rd_build.populate_stack(src))
		worldgen_end(stage_probe, "invalid-plan")
		worldgen_end(build_probe, "invalid-plan")
		return FALSE
	worldgen_end(stage_probe)

	// Place vertical traversal objects at every row of the WP-44 `links` stream.
	stage_probe = worldgen_begin("stage", "links", build_probe.id)
	if(!rd_build.place_stack_links(src))
		worldgen_end(stage_probe, "invalid-links")
		worldgen_end(build_probe, "invalid-links")
		return FALSE
	worldgen_end(stage_probe)

	// Drain queued lighting updates across all three depths.
	stage_probe = worldgen_begin("stage", "lighting", build_probe.id)
	rd_build.finish_stack_lighting()
	worldgen_end(stage_probe)

	// Adopt any mapped ruin or populated mobs across all three levels into our planet faction.
	footprint.add_planetary_faction_to_existing_mobs()
	create_docking_ports()

	rd_stack_last_metrics = list(
		"seed" = rd_build.seed,
		"levels" = levels,
		"surface_z" = surface_z,
		"gen_ms" = rd_build.info["gen_ms"],
		"commit_ms" = rd_build.stack_commit_ms?.Copy(),
		"convert_ms" = rd_build.stack_convert_ms?.Copy(),
		"eager_counts" = rd_build.stack_eager_counts?.Copy(),
		"eager_wall_ms" = rd_build.stack_eager_wall_ms?.Copy(),
		"eager_active_ms" = rd_build.stack_eager_active_ms?.Copy(),
		"ruins" = rd_build.stack_ruins_placed,
		"links" = rd_build.stack_placed_links?.Copy(),
	)

	log_mapping("SSovermap: Built [levels]-level stacked planet '[name]' band [zone_band] on z[surface_z]..[surface_z - levels + 1] ([footprint.low_x],[footprint.low_y])-[footprint.high_x],[footprint.high_y] | commit_ms=[json_encode(rd_build.stack_commit_ms)] eager=[json_encode(rd_build.stack_eager_counts)] eager_wall_ms=[json_encode(rd_build.stack_eager_wall_ms)] links=[length(rd_build.stack_placed_links)]")
	worldgen_end(build_probe)
	return TRUE

/// Verifies every layer of the claimed stack slot is clean uninitialized space before commit.
/datum/rd_planet_plan/proc/can_replace_stack_substrate()
	var/w = site.get_width()
	var/h = site.get_height()
	for(var/k in 1 to stack_levels)
		var/datum/map_footprint/layer = site.footprint_for_depth(k)
		if(!layer?.z_value)
			return FALSE
		var/list/touched = rd_stack_region_touched(layer.z_value, layer.low_x, layer.low_y, w, h)
		for(var/turf/tile as anything in touched)
			if((tile.flags_1 & INITIALIZED_1) || tile._listen_lookup || tile._datum_components || tile.light || tile.lighting_object)
				return FALSE
			check_budget()
		if(length(RD_CALL("rd_region_contents")(layer.z_value, layer.low_x, layer.low_y, w, h)))
			return FALSE
	return TRUE

/**
 * Allocates per-depth area instances and commits all `stack_levels` levels back-to-back
 * with NO sleep between commits. If any later commit fails, every earlier committed level
 * is immediately rolled back with rd_level_release and all created areas are cleaned up.
 */
/datum/rd_planet_plan/proc/install_stack_terrain(obj/structure/overmap/planet/owner, area/surface_area_type, datum/planet/definition)
	var/surface_z = site.z_value
	var/x0 = site.low_x
	var/y0 = site.low_y
	var/datum/map_generator/planet_generator/generator = new definition.terrain_generator

	var/list/areas_by_depth = new /list(stack_levels)
	var/list/created_areas = list()
	for(var/k in 1 to stack_levels)
		var/area/overmap_encounter/planetoid/depth_surface = new surface_area_type
		if(depth_surface.planet_type && depth_surface.planet_type != definition)
			qdel(depth_surface.planet_type)
		QDEL_NULL(depth_surface.planet_environment)
		depth_surface.planet_type = definition
		depth_surface.prepare_planet_definition()
		depth_surface.map_generator = generator
		depth_surface.zone_band = owner.zone_band

		var/area/overmap_encounter/planetoid/cave/depth_cave
		if(k == 1)
			depth_cave = new /area/overmap_encounter/planetoid/cave
		else if(k == stack_levels)
			depth_cave = new /area/overmap_encounter/planetoid/cave/stack_deep
		else
			depth_cave = new /area/overmap_encounter/planetoid/cave/stack_mid
		if(depth_cave.planet_type && depth_cave.planet_type != definition)
			qdel(depth_cave.planet_type)
		QDEL_NULL(depth_cave.planet_environment)
		depth_cave.planet_type = definition
		depth_cave.prepare_planet_definition()
		depth_cave.map_generator = generator
		depth_cave.zone_band = owner.zone_band

		areas_by_depth[k] = list(depth_surface, depth_cave)
		created_areas += depth_surface
		created_areas += depth_cave

	surface = areas_by_depth[1][1]
	cave = areas_by_depth[1][2]

	stack_receipts = new /list(stack_levels)
	stack_commit_ms = new /list(stack_levels)
	stack_convert_ms = new /list(stack_levels)
	var/list/committed_depths = list()
	var/area/reset_area = GLOB.areas_by_type[world.area]

	// CRITICAL: no sleep, CHECK_TICK or worldgen_yield inside this commit loop.
	try
		for(var/k in 1 to stack_levels)
			var/target_z = surface_z - k + 1
			var/list/receipt = RD_CALL("rd_level_commit")(job, k, target_z, x0, y0, areas_by_depth[k])
			if(!islist(receipt))
				throw EXCEPTION("rd_level_commit returned invalid receipt for depth [k]")
			stack_receipts[k] = receipt
			stack_commit_ms[k] = receipt["ms"]
			stack_convert_ms[k] = receipt["convert_ms"]
			committed_depths += k
	catch(var/exception/error)
		for(var/prev_k in committed_depths)
			var/prev_z = surface_z - prev_k + 1
			var/list/prev_receipt = stack_receipts[prev_k]
			try
				RD_CALL("rd_level_release")(prev_z, x0, y0, size, size, /turf/open/space/basic, reset_area)
			catch(var/exception/release_err)
				log_mapping("RustDream stack rollback on z[prev_z] failed: [release_err]")
			if(islist(prev_receipt))
				if(islist(prev_receipt["previous_areas"]))
					for(var/area/prev_area as anything in prev_receipt["previous_areas"])
						prev_area?.rd_stack_refresh_turfs(prev_z)
				for(var/area/comm_area as anything in prev_receipt["area_tiles"])
					comm_area?.rd_stack_refresh_turfs(prev_z)
			reset_area?.rd_stack_refresh_turfs(prev_z)
		for(var/area/created as anything in created_areas)
			if(created && !QDELETED(created))
				qdel(created)
		surface = null
		cave = null
		stack_receipts = null
		throw error

	// Refresh per-z area turf lists and reap unused placeholder areas (e.g. surface slots on cave-only depths).
	stack_owned_areas_by_depth = new /list(stack_levels)
	stack_all_owned_areas = list()
	for(var/k in 1 to stack_levels)
		var/target_z = surface_z - k + 1
		var/list/receipt = stack_receipts[k]
		var/list/area_tiles = receipt["area_tiles"]
		reset_area?.rd_stack_refresh_turfs(target_z)
		if(islist(receipt["previous_areas"]))
			for(var/area/previous as anything in receipt["previous_areas"])
				previous?.rd_stack_refresh_turfs(target_z)
		var/list/owned_at_depth = list()
		for(var/area/region as anything in area_tiles)
			region.rd_stack_refresh_turfs(target_z)
			region.reg_in_areas_in_z()
			if(istype(region, /area/overmap_encounter/planetoid))
				owned_at_depth[region] = TRUE
				stack_all_owned_areas[region] = TRUE
		stack_owned_areas_by_depth[k] = owned_at_depth
		for(var/area/candidate as anything in areas_by_depth[k])
			if(!area_tiles[candidate])
				if(candidate == cave)
					cave = null
				qdel(candidate)

	// Re-read post-commit info to include any placement-dependent eager fallback counts.
	info = RD_CALL("rd_planet_info")(job)

/**
 * Runs each level's eager turf initialization under the tick budget, deepest level last
 * (depth 1 = surface, depth 2 = caves, depth 3 = deep caves).
 */
/datum/rd_planet_plan/proc/run_stack_eager_phase()
	var/total_eager = 0
	for(var/k in 1 to stack_levels)
		var/list/receipt = stack_receipts[k]
		total_eager += length(receipt["eager_tiles"])
	work_left = total_eager + info["objects"] + info["bleed"] + info["mobs"] + info["links"]

	stack_eager_counts = new /list(stack_levels)
	stack_eager_wall_ms = new /list(stack_levels)
	stack_eager_active_ms = new /list(stack_levels)

	GLOB.rd_stack_initializing_planets |= src
	for(var/k in 1 to stack_levels)
		var/list/receipt = stack_receipts[k]
		var/list/eager = receipt["eager_tiles"]
		stack_eager_counts[k] = length(eager)
		rustg_time_reset("rd_stack_metrics")
		var/start = rustg_time_milliseconds("rd_stack_metrics")
		var/active_ms = 0
		var/slice_start = start

		var/list/z_offsets = SSmapping.z_level_to_plane_offset
		for(var/turf/tile as anything in eager)
			GLOB.rd_installing_mineral = tile
			SSatoms.InitAtom(tile, FALSE, list(FALSE))
			GLOB.rd_installing_mineral = null
			if(isopenturf(tile) && SSair.initialized)
				CALCULATE_ADJACENT_TURFS(tile, NORMAL_TURF)
			var/area/ground = tile.loc
			if(SSlighting.initialized && !tile.space_lit && !tile.lighting_object && (ground.static_lighting || (ground.ambient_lighting && !tile.skips_lighting_object())))
				tile.lighting_build_overlay()
			// Plane-offset > 0 levels receive base lighting per turf rather than on the area
			// (see /area/proc/add_base_lighting and /turf/ChangeTurf); rd_level_commit swaps
			// turfs into an already-constructed area, so attach the matching offset overlay here.
			var/z_offset = (tile.z <= length(z_offsets)) ? z_offsets[tile.z] : 0
			if(z_offset && ground.lighting_effects && (z_offset + 1) <= length(ground.lighting_effects))
				tile.luminosity = 1
				tile.add_overlay(ground.lighting_effects[z_offset + 1])

			if(budget_due() || Master.map_loading)
				var/before = rustg_time_milliseconds("rd_stack_metrics")
				active_ms += before - slice_start
				do
					sleep(world.tick_lag)
				while(Master.map_loading)
				if(QDELETED(src) || (site && (QDELETED(site) || !site.owner)))
					throw EXCEPTION("Planet footprint released during build")
				slice_start = rustg_time_milliseconds("rd_stack_metrics")

		var/end = rustg_time_milliseconds("rd_stack_metrics")
		active_ms += end - slice_start
		stack_eager_wall_ms[k] = round(end - start, 0.1)
		stack_eager_active_ms[k] = round(active_ms, 0.1)

	finish_stack_smoothing()

/**
 * Stamps worker-planned surface ruins from `rd_planet_take(job, "ruins", ...)`.
 * Worker rows carry zero-based lower-left offsets `list(dx, dy, 1, template_type)` whose
 * rects were already marked `NO_RUINS` during terrain commit, so this stamps directly via
 * `rd_load_planned()` (falling back to uncentered `load(corner)`) rather than `try_to_place()`.
 */
/datum/rd_planet_plan/proc/stamp_stack_ruins(obj/structure/overmap/planet/owner, list/owned_areas)
	stack_ruin_turfs = list()
	stack_ruins_placed = 0
	var/remaining = info["ruins"]
	if(!remaining)
		return TRUE
	var/list/templates = list()
	for(var/ruin_name in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[ruin_name]
		templates[ruin.type] = ruin

	SSore_generation.ore_vent_minerals = expand_weights(GLOB.ore_vent_minerals_lavaland)

	var/static/list/clear_below_typecache = typecacheof(list(
		/obj/structure/spawner,
		/mob/living/simple_animal,
		/obj/structure/flora,
	))
	var/turf/origin = locate(site.low_x, site.low_y, site.z_value)
	var/has_native_ruin = rd_has("ruin")
	var/index = 0

	while(remaining > 0)
		var/list/rows = RD_CALL("rd_planet_take")(job, "ruins", min(remaining, 8))
		if(!length(rows))
			log_mapping("Incomplete stacked worker ruin plan for [owner].")
			return FALSE
		remaining -= length(rows)
		for(var/list/row as anything in rows)
			index++
			var/datum/map_template/ruin/ruin = templates[row[4]]
			var/turf/corner = origin ? locate(origin.x + row[1], origin.y + row[2], origin.z) : null
			var/turf/top_right = (ruin && corner) ? locate(corner.x + ruin.width - 1, corner.y + ruin.height - 1, corner.z) : null
			if(!ruin || row[3] != 1 || !corner || !top_right || !site.contains_turf(corner) || !site.contains_turf(top_right))
				log_mapping("Invalid stacked worker ruin at ([row[1]], [row[2]]) depth [row[3]] for [owner].")
				return FALSE
			var/list/affected = block(corner, top_right)
			for(var/turf/tile as anything in affected)
				check_budget()
				for(var/atom/thing as anything in tile)
					if(clear_below_typecache[thing.type])
						qdel(thing)
			if(has_native_ruin)
				ruin.rd_register()
			if(!ruin.rd_load_planned(job, index, origin, row))
				log_mapping("Stacked worker ruin [ruin.type] failed to load at ([corner.x], [corner.y], [corner.z]) for [owner].")
				return FALSE
			ruin.loaded++
			stack_ruins_placed++
			for(var/turf/tile as anything in affected)
				check_budget()
				tile.turf_flags |= NO_RUINS
			stack_ruin_turfs |= affected
			var/turf/center = locate(corner.x + round(ruin.width / 2), corner.y + round(ruin.height / 2), corner.z)
			if(center)
				new /obj/effect/landmark/ruin(center, ruin)
			check_budget()
	return TRUE

/// Runs ruin terrain generation, orphaned genturf paving, and outdoor yard daylighting
/// scoped strictly to the turfs covered by worker-planned ruins on depth 1.
/datum/rd_planet_plan/proc/finish_stack_ruin_terrain(obj/structure/overmap/planet/owner)
	if(!length(stack_ruin_turfs))
		return
	var/list/ruin_area_turfs = list()
	var/list/rejected_areas = list()
	for(var/turf/tile as anything in stack_ruin_turfs)
		check_budget()
		var/area/tile_area = tile.loc
		if(isnull(tile_area) || rejected_areas[tile_area])
			continue
		if(!ruin_area_turfs[tile_area])
			if(istype(tile_area, /area/overmap_encounter/planetoid) || !tile_area.map_generator)
				rejected_areas[tile_area] = TRUE
				continue
			ruin_area_turfs[tile_area] = list()
		ruin_area_turfs[tile_area] += tile
	for(var/area/ruin_area as anything in ruin_area_turfs)
		owner.generate_one_ruin_area(ruin_area, ruin_area_turfs[ruin_area])
		check_budget()
	owner.fill_orphaned_genturf(stack_ruin_turfs)

	if(!surface?.base_lighting_alpha)
		return
	var/daylight_power = RUIN_DAYLIGHT_POWER(surface.base_lighting_alpha)
	var/daylight_color = surface.base_lighting_color
	if(daylight_color == COLOR_STARLIGHT)
		daylight_color = GLOB.starlight_color
	for(var/turf/tile as anything in stack_ruin_turfs)
		check_budget()
		var/area/tile_area = tile.loc
		if(isnull(tile_area) || istype(tile_area, /area/overmap_encounter))
			continue
		if(!tile_area.outdoors || tile_area.ambient_lighting)
			continue
		if(!isopenturf(tile) || tile.light_range)
			continue
		tile.set_light(l_range = RUIN_DAYLIGHT_RANGE, l_power = daylight_power, l_color = daylight_color, l_on = TRUE)

/**
 * Drains v2 plan streams across all `stack_levels` depths under the tick budget.
 * Each row carries its 1-based depth in row[3] (1 = surface, 2 = caves, 3 = deep caves),
 * emitted in surface-to-deep order so the deepest level runs last.
 */
/datum/rd_planet_plan/proc/populate_stack(obj/structure/overmap/planet/owner)
	var/list/candidates = list()
	var/surface_z = site.z_value
	var/strip_top = owner.get_dock_strip_top_y(site.level)
	var/datum/map_generator/planet_gen = surface?.map_generator || cave?.map_generator
	var/list/kinds = list("bleed", "objects", "mobs", "spawners", "megafauna", "anomalies")
	work_left = info["links"]
	for(var/kind in kinds)
		work_left += info[kind]

	for(var/kind in kinds)
		var/remaining = info[kind]
		while(remaining > 0)
			var/list/rows = RD_CALL("rd_planet_take")(job, kind, min(remaining, 32))
			if(!length(rows))
				log_mapping("Incomplete stacked worker [kind] plan for [owner].")
				return FALSE
			remaining -= length(rows)
			for(var/list/row as anything in rows)
				check_budget()
				var/depth = row[3]
				if(depth < 1 || depth > stack_levels)
					continue
				var/target_z = surface_z - depth + 1
				var/turf/tile = locate(site.low_x + row[1], site.low_y + row[2], target_z)
				if(!tile || !stack_all_owned_areas[tile.loc])
					continue
				if(kind == "bleed")
					tile.update_ambient_bleed()
					continue
				if(depth == 1)
					if(tile.y > strip_top && (tile.turf_flags & NO_RUINS))
						continue
				else if(tile.turf_flags & NO_RUINS)
					continue
				var/datum/biome/biome = tile.generating_biome
				if(ispath(biome))
					biome = SSmapping.biomes[biome]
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
						else if(planet_gen)
							var/datum/npc_spawn_context/context = new(planet_gen, owner.zone_band, "auto", source_turf = tile)
							spawn_npc_in_zone(spawn_type, tile, context)

	var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[owner.planet_key]
	if(tracker)
		tracker.surface_spawn_turfs = candidates
	return TRUE

/// Checks whether `candidate` is an unobstructed walkable floor inside `layer_fp` suitable
/// for stepping off or onto a stone-ledge stair.
/datum/rd_planet_plan/proc/is_clear_stair_neighbor(turf/candidate, datum/map_footprint/layer_fp)
	if(!candidate || !layer_fp?.contains_turf(candidate))
		return FALSE
	if(!isopenturf(candidate) || candidate.density || isopenspaceturf(candidate))
		return FALSE
	if(candidate.planet_river || istype(candidate, /turf/open/lava))
		return FALSE
	if(candidate.is_blocked_turf(TRUE))
		return FALSE
	if((locate(/obj/structure/stairs) in candidate) || (locate(/obj/structure/ladder) in candidate))
		return FALSE
	return TRUE

/**
 * Picks a cardinal stair climb direction `dir` (the direction a player walks off `lower`
 * to ascend through `upper` onto `get_step(upper, dir)`), matching /obj/structure/stairs
 * movement rules:
 *  - `get_step(upper, dir)` must be a clear non-openspace floor inside `upper_fp`
 *  - `lower` must have at least one clear approach neighbor in a direction != `dir`
 *    (Cross() blocks entering a terminator stair from `dir`), preferring REVERSE_DIR(dir)
 *    for straight-through flow.
 * Returns 0 when no cardinal direction fits (caller falls back to paired ladders).
 */
/datum/rd_planet_plan/proc/pick_stair_direction(turf/upper, turf/lower, datum/map_footprint/upper_fp, datum/map_footprint/lower_fp)
	if(!upper || !lower)
		return 0
	if((locate(/obj/structure/stairs) in upper) || (locate(/obj/structure/ladder) in upper))
		return 0
	if((locate(/obj/structure/stairs) in lower) || (locate(/obj/structure/ladder) in lower))
		return 0

	var/best_dir = 0
	var/best_score = 0
	for(var/cardinal in GLOB.cardinals)
		var/turf/upper_exit = get_step(upper, cardinal)
		if(!is_clear_stair_neighbor(upper_exit, upper_fp))
			continue
		var/score = 0
		if(is_clear_stair_neighbor(get_step(lower, REVERSE_DIR(cardinal)), lower_fp))
			score = 2
		else if(is_clear_stair_neighbor(get_step(lower, turn(cardinal, 90)), lower_fp) || is_clear_stair_neighbor(get_step(lower, turn(cardinal, -90)), lower_fp))
			score = 1
		if(score > best_score)
			best_score = score
			best_dir = cardinal
	return best_dir

/**
 * Places vertical traversal at every row of `rd_planet_take(job, "links", max)`.
 *
 * Follows the owner's ice_traverse prototype wherever geometry fits:
 *  - /obj/structure/stairs/stone ("stone ledge") on the lower turf (default automatic
 *    terminator resolves to TRUE for a single non-chained stair)
 *  - /turf/open/openspace/planet_stack directly above on the upper turf (planetary atmos)
 * Falls back to paired /obj/structure/ladder (upper.link_down(lower)) when the recipe
 * requests a ladder path or when cardinal stair exit/approach geometry is pinched.
 */
/datum/rd_planet_plan/proc/place_stack_links(obj/structure/overmap/planet/owner)
	stack_placed_links = list()
	var/remaining = info["links"]
	if(!remaining)
		return TRUE
	var/surface_z = site.z_value

	while(remaining > 0)
		var/list/rows = RD_CALL("rd_planet_take")(job, "links", min(remaining, 32))
		if(!length(rows))
			log_mapping("Incomplete stacked worker links plan for [owner].")
			return FALSE
		remaining -= length(rows)
		for(var/list/row as anything in rows)
			check_budget()
			var/dx = row[1]
			var/dy = row[2]
			var/k = row[3]
			var/obj_path = row[4]
			if(k < 1 || k >= stack_levels)
				continue
			var/upper_z = surface_z - k + 1
			var/lower_z = surface_z - k
			var/turf/upper = locate(site.low_x + dx, site.low_y + dy, upper_z)
			var/turf/lower = locate(site.low_x + dx, site.low_y + dy, lower_z)
			var/datum/map_footprint/upper_fp = site.footprint_for_depth(k)
			var/datum/map_footprint/lower_fp = site.footprint_for_depth(k + 1)
			if(!upper || !lower || !upper_fp?.contains_turf(upper) || !lower_fp?.contains_turf(lower))
				continue

			var/use_ladder = ispath(obj_path, /obj/structure/ladder)
			var/stair_dir = use_ladder ? 0 : pick_stair_direction(upper, lower, upper_fp, lower_fp)
			if(stair_dir)
				var/stair_type = ispath(obj_path, /obj/structure/stairs) ? obj_path : /obj/structure/stairs/stone
				var/obj/structure/stairs/ledge = new stair_type(lower)
				if(stair_type == /obj/structure/stairs/stone)
					ledge.name = "stone ledge"
				ledge.setDir(stair_dir)
				ledge.update_appearance()

				var/old_flags = upper.turf_flags & (RESERVATION_TURF | UNUSED_RESERVATION_TURF | NO_RUINS)
				var/datum/biome/old_biome = upper.generating_biome
				var/old_gas = isopenturf(upper) ? upper.initial_gas_mix : null
				upper = upper.ChangeTurf(/turf/open/openspace/planet_stack, /turf/open/openspace/planet_stack, CHANGETURF_INHERIT_AIR)
				if(old_gas)
					upper.initial_gas_mix = old_gas
				upper.turf_flags |= old_flags | NO_RUINS
				upper.generating_biome = old_biome
				lower.turf_flags |= NO_RUINS

				stack_placed_links += list(list(
					"depth" = k,
					"dx" = dx,
					"dy" = dy,
					"x" = upper.x,
					"y" = upper.y,
					"upper_z" = upper_z,
					"lower_z" = lower_z,
					"kind" = "stairs",
					"dir" = stair_dir,
					"type" = "[stair_type]",
				))
			else
				var/ladder_type = ispath(obj_path, /obj/structure/ladder) ? obj_path : /obj/structure/ladder
				var/obj/structure/ladder/lower_ladder = new ladder_type(lower)
				var/obj/structure/ladder/upper_ladder = new ladder_type(upper, null, lower_ladder)
				upper.turf_flags |= NO_RUINS
				lower.turf_flags |= NO_RUINS
				stack_placed_links += list(list(
					"depth" = k,
					"dx" = dx,
					"dy" = dy,
					"x" = upper.x,
					"y" = upper.y,
					"upper_z" = upper_z,
					"lower_z" = lower_z,
					"kind" = "ladder",
					"dir" = 0,
					"type" = "[upper_ladder.type]",
					"fallback" = !use_ladder,
				))
	return TRUE

/// Drains queued lighting updates for all three levels inside this stack's footprint.
/datum/rd_planet_plan/proc/finish_stack_lighting()
	for(var/datum/lighting_object/light as anything in SSlighting.objects_queue.Copy())
		if(!QDELETED(light) && light.needs_update && site.contains_turf(light.affected_turf))
			light.update()
		check_budget()

/// Releases all three committed stack levels and returns their stack slot together.
/obj/structure/overmap/planet/proc/rd_stack_teardown()
	if(!footprint)
		remove_mapzone()
		return
	var/datum/rd_planet_plan/budget = new
	budget.stack_levels = max(1, footprint.stack_depth || get_planet_levels())
	budget.rd_stack_commit = rd_stack_can_commit() && (rd_stack_native_ground || rd_build?.rd_stack_commit)
	budget.work_left = footprint.get_width() * footprint.get_height() * budget.stack_levels * 2
	budget.deadline = world.time + 15 SECONDS
	remove_mapzone(throttled = budget)
	qdel(budget)

// ---- Opt-in three-level planet variant & admin spawn verb ----------------------------

/// Opt-in three-level frozen planet definition: surface (depth 1) with plasma rivers and
/// three stone-ledge shafts down into dark subterranean caverns (depth 2), and two shafts
/// further down into dimly lit deep caverns (depth 3). Leaves /datum/planet/snow untouched.
/datum/planet/snow/deep
	planet_levels = PLANET_STACK_DEPTH

/datum/planet/snow/deep/rd_level_specs()
	return list(
		list(
			"cave_only" = FALSE,
			"rivers" = TRUE,
			"links_down" = 3,
			"link_spacing" = 16,
			"link_type" = /obj/structure/stairs/stone,
		),
		list(
			"cave_only" = TRUE,
			"rivers" = FALSE,
			"links_down" = 2,
			"link_spacing" = 16,
			"link_type" = /obj/structure/stairs/stone,
		),
		list(
			"cave_only" = TRUE,
			"rivers" = FALSE,
		),
	)

/datum/overmap/planet/ice/deep
	name = "Deep Frozen Planet"
	desc = "A frozen planet cut with deep cavern shafts."
	color = "#6FD8FF"
	spawn_rate = -1
	planet_template = /datum/planet/snow/deep
	parallax_theme = PARALLAX_THEME_ICEMOON
	chart_variant = "ice"

/obj/structure/overmap/planet/ice/deep
	planet = /datum/overmap/planet/ice/deep

ADMIN_VERB(spawn_stacked_planet, R_ADMIN|R_DEBUG, "Overmap: Spawn Stacked Planet", "Place an opt-in three-level Deep Frozen Planet contact on the overmap.", ADMIN_CATEGORY_DEBUG)
	var/list/band_choices = list(
		"Green" = ZONE_GREEN,
		"Yellow" = ZONE_YELLOW,
		"Red" = ZONE_RED,
	)
	var/band_label = tgui_input_list(user, "Which zone band should the three-level planet spawn in?", "Spawn Stacked Planet", band_choices)
	if(!band_label)
		return
	var/wanted_band = band_choices[band_label]
	var/obj/structure/overmap/planet/spawned = SSovermap.spawn_dynamic_planet(/obj/structure/overmap/planet/ice/deep, 1, wanted_band)
	if(!spawned)
		to_chat(user, span_warning("Could not place a Deep Frozen Planet on the overmap (no free square)."))
		return
	var/list/coords = spawned.get_relative_overmap_coords()
	to_chat(user, span_notice("Spawned '[spawned.name]' in [band_label] band at overmap ([coords[1]], [coords[2]])."))
	message_admins("[key_name_admin(user)] spawned stacked planet '[spawned.name]' ([band_label]) at overmap ([coords[1]], [coords[2]]).")
	log_admin("[key_name(user)] spawned stacked planet '[spawned.name]' ([band_label]) at ([coords[1]], [coords[2]]).")
	BLACKBOX_LOG_ADMIN_VERB("Spawn Stacked Planet")

	if(tgui_alert(user, "Build its three-level interior now, or leave it unloaded until a ship visits?", "Spawn Stacked Planet", list("Leave Unloaded", "Build Now")) == "Build Now")
		var/error = spawned.load_level(user)
		if(error)
			to_chat(user, span_warning("Stacked planet build did not complete: [error]"))
		else
			var/list/z_vals = spawned.footprint?.get_stack_z_values()
			to_chat(user, span_notice("Built '[spawned.name]' across z-levels [jointext(z_vals, ", ")]."))
