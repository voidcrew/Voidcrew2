#define RD_CLEAN_HOLDER (1<<0)
#define RD_CLEAN_CORNER (1<<1)
#define RD_CLEAN_SOURCE (1<<2)
#define RD_CLEAN_SIGNAL (1<<3)
#define RD_CLEAN_COMPONENT (1<<4)
#define RD_CLEAN_SHAFT (1<<5)
#define RD_CLEAN_AIR (1<<6)
#define RD_CLEAN_STAR (1<<7)
#define RD_CLEAN_EMITTER (1<<8)
#define RD_CLEAN_UNKNOWN (1<<9)
#define RD_CLEAN_CONTENTS (1<<10)

/datum/config_entry/flag/rustdream_checked_unload

/// The incoming registration index also covers owners on other z levels. Warm its
/// first census and amortize changes during normal play. Each call is a bounded slice.
SUBSYSTEM_DEF(rd_cleanup)
	name = "Planet cleanup index"
	flags = SS_BACKGROUND
	wait = 1
	init_stage = INITSTAGE_MAX
	dependencies = list(/datum/controller/subsystem/rd_planet_tiles)
	/// Checked recipe releases drive this same journal to readiness at every read.
	var/active_recipe_releases = 0
	/// Planet builds mutate shared registration singletons every tick; coalesce until build finishes.
	var/active_builds = 0

/datum/controller/subsystem/rd_cleanup/Initialize()
	can_fire = CONFIG_GET(flag/rustdream_checked_unload) && rd_can_commit_planet() && rd_has("level_cleanup")
	return SS_INIT_SUCCESS

/datum/controller/subsystem/rd_cleanup/fire()
	if(active_recipe_releases || active_builds || !CONFIG_GET(flag/rustdream_checked_unload) || !rd_can_commit_planet() || !rd_has("level_cleanup"))
		return
	// At most three two-millisecond slices; stop as soon as the journal drains.
	for(var/slice in 1 to 3)
		if(RD_CALL("rd_cleanup_sync")() || MC_TICK_CHECK)
			break

/datum/map_footprint/var/rd_cleanup_pending = FALSE
/datum/rd_planet_plan/var/cleanup_deadline
/datum/rd_planet_plan/var/driving_cleanup_index = FALSE
/// Air-suppression rectangles registered in SSair.rd_releasing_rects by this release plan.
/datum/rd_planet_plan/var/list/air_release_rects
/// A single rectangle can stay under its native write watch right up to publication.
/datum/rd_planet_plan/var/single_wide_release = FALSE
/datum/rd_planet_plan/var/single_region_release = FALSE

/datum/rd_planet_plan/proc/begin_release_air(list/regions)
	if(!SSair?.initialized || !length(regions))
		return
	finish_release_air()
	var/list/registered = list()
	LAZYINITLIST(SSair.rd_releasing_rects)
	for(var/list/region as anything in regions)
		var/datum/space_level/level = region[1]
		var/list/rect = region[2]
		var/list/box = list(level.z_value, rect[1], rect[2], rect[3], rect[4])
		registered += list(box)
		SSair.rd_releasing_rects += list(box)
	air_release_rects = registered
	check_budget()
	for(var/list/region as anything in regions)
		var/datum/space_level/level = region[1]
		var/list/rect = region[2]
		level.rd_scrub_release_air(rect, src)

/datum/rd_planet_plan/proc/finish_release_air()
	var/list/registered = air_release_rects
	if(!registered)
		return
	air_release_rects = null
	if(SSair?.rd_releasing_rects)
		for(var/list/box as anything in registered)
			var/idx = SSair.rd_releasing_rects.Find(box)
			if(idx)
				SSair.rd_releasing_rects.Cut(idx, idx + 1)
		UNSETEMPTY(SSair.rd_releasing_rects)

/proc/rd_rect_covered_in_release_air(target_z, list/rect)
	if(!length(SSair?.rd_releasing_rects))
		return FALSE
	for(var/list/box as anything in SSair.rd_releasing_rects)
		if(box[1] == target_z && box[2] <= rect[1] && box[3] <= rect[2] && box[4] >= rect[3] && box[5] >= rect[4])
			return TRUE
	return FALSE

/datum/rd_planet_plan/proc/bounded_cleanup()
	return recipe_headroom || use_playing_budget() || istype(src, /datum/rd_planet_plan/release_budget)

/proc/rd_regions_band_blocked(list/regions)
	if(!length(Master.rd_band_handles))
		return FALSE
	if(!rd_has("level_commit_concurrent"))
		return TRUE
	for(var/list/region as anything in regions)
		var/datum/space_level/level = region[1]
		var/list/rect = region[2]
		if(Master.rd_band_blocked(level.z_value, rect[1], rect[2], rect[3], rect[4]))
			return TRUE
	return FALSE

/datum/rd_planet_plan/proc/wait_cleanup_index(index_advanced = FALSE, band_blocked = FALSE)
	if(world.time >= cleanup_deadline)
		return decline_release("Cleanup index or band did not become ready before the lease deadline")
	if(!build_owner_valid())
		return decline_release("Lost release claim")
	if(!index_advanced && band_blocked)
		// Another planet owns a conflicting band cursor; wait without claiming a budget queue slot.
		if(Master.rd_service_owner == src)
			Master.rd_end_service()
		sleep(world.tick_lag)
		return build_owner_valid() ? TRUE : decline_release("Lost release claim")
	var/ok = (bounded_cleanup() && index_advanced) ? check_budget(2) : yield_budget(2)
	if(!ok)
		return decline_release("Lost release claim")
	return TRUE


/// One checked handle at a time. The list of rectangles is frozen under the slot
/// lease. On a shared z only the departing footprint is eligible.
/datum/rd_planet_plan/proc/release_checked_stack(datum/map_zone/zone, datum/map_footprint/root, whole_level)
	// Checked teardown drives rd_cleanup_sync() explicitly before every read.
	// Let deletion and shaft-detach writes accumulate until a reader needs the index.
	// Other checked readers can still sync it themselves during a budget yield.
	if(SSrd_cleanup)
		driving_cleanup_index = TRUE
		SSrd_cleanup.active_recipe_releases++
	. = release_checked_regions(zone, root, whole_level)
	finish_release_air()
	finish_cleanup_index()

/datum/rd_planet_plan/proc/finish_cleanup_index()
	if(driving_cleanup_index)
		driving_cleanup_index = FALSE
		if(SSrd_cleanup)
			SSrd_cleanup.active_recipe_releases--

/datum/rd_planet_plan/proc/release_checked_regions(datum/map_zone/zone, datum/map_footprint/root, whole_level)
	cleanup_deadline = world.time + (use_playing_budget() ? 10 MINUTES : 8 MINUTES)
	var/list/regions = list()
	var/area/reset = GLOB.areas_by_type[world.area]
	var/list/observers = list()
	var/turf/holding
	var/list/levels = root.get_stack_z_values()
	// A legacy light on another retiring depth can still own this depth's corners.
	// Release those sources before requiring the first plane to be pristine.
	var/prepare_whole_stack = !SSlighting.rd_native && length(levels) > 1
	for(var/depth in 1 to length(zone.z_levels))
		var/datum/space_level/level = zone.z_levels[depth]
		var/datum/map_footprint/layer = root.footprint_for_depth(depth)
		if(!layer || layer.level != level)
			return decline_release("Missing release footprint on z[level.z_value]")
		if(whole_level)
			SSweather.set_z_level_weather_trait(level, null)
		if(layer in uninstalled_stack_layers)
			continue
		var/list/bounds = list(layer.low_x, layer.low_y, layer.high_x, layer.high_y)
		var/list/rects = list(bounds)
		if(whole_level && !layer.is_whole_level())
			if(level.can_sweep_by_slot(layer))
				rects += level.cordon_strips
			else
				rects = list(list(1, 1, world.maxx, world.maxy))
		for(var/list/rect as anything in rects)
			regions += list(list(level, rect))
	// When every stack layer was refused before any terrain committed, nothing was
	// installed to sweep or seal - avoid blocking behind other planets' active bands.
	if(!length(regions))
		return TRUE
	// Do not park a nested observer on another level which this stack is retiring.
	for(var/z in 1 to world.maxz)
		if(!(z in levels))
			holding = locate(1, 1, z)
			break
	if(!certify_release_regions(zone, root, whole_level, regions, reset, holding, observers, prepare_whole_stack))
		rd_return_observers(observers, holding, root)
		return FALSE
	// Restore observers after the caller has returned the certified slot. Never move
	// a ghost back over a freshly claimed site or after it moved away independently.
	if(length(observers))
		addtimer(CALLBACK(GLOBAL_PROC, GLOBAL_PROC_REF(rd_return_observers), observers, holding), 0)
	return TRUE

/datum/rd_planet_plan/proc/certify_release_regions(datum/map_zone/zone, datum/map_footprint/root, whole_level, list/regions, area/reset, turf/holding, list/observers, prepare_whole_stack)
	begin_release_air(regions)
	for(var/list/region as anything in regions)
		var/datum/space_level/level = region[1]
		var/list/rect = region[2]
#ifdef RUSTDREAM_BENCH
		var/start = rustg_time_milliseconds("bench_build")
		WRITE_LOG(GLOB.worldgen_log, "RD_CLEANUP_BEGIN z=[level.z_value] rect=[json_encode(rect)]")
#endif
		if(!level.rd_prepare_checked(rect, src, holding, observers))
			return FALSE
#ifdef RUSTDREAM_BENCH
		WRITE_LOG(GLOB.worldgen_log, "RD_CLEANUP_PREPARED z=[level.z_value] ms=[rustg_time_milliseconds("bench_build") - start]")
#endif
		if(!prepare_whole_stack)
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_begin("td_scrub_air")
#endif
			level.rd_scrub_release_air(rect, src)
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("td_scrub_air")
			SSrustdream_bench?.wp244_phase_begin("td_certify_region")
#endif
			if(!level.rd_certify_region(rect, src, reset, holding, observers))
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("td_certify_region")
#endif
				return FALSE
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("td_certify_region")
#endif
	if(prepare_whole_stack)
		for(var/list/region as anything in regions)
			var/datum/space_level/level = region[1]
			var/list/rect = region[2]
			level.rd_scrub_release_air(rect, src)
			if(!level.rd_certify_region(rect, src, reset, holding, observers))
				return FALSE
	finish_release_air()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("td_station_turfs_and_border")
#endif
	for(var/datum/space_level/level as anything in zone.z_levels)
		var/datum/map_footprint/layer = root.footprint_for_z(level.z_value)
		if(layer in uninstalled_stack_layers)
			continue
		check_budget()
		var/list/stale = list()
		var/checked = 0
		for(var/turf/registered as anything in GLOB.station_turfs.Copy())
			if(registered?.z == level.z_value && (whole_level || layer.contains_turf(registered)))
				stale += registered
			if(!(++checked % 256))
				check_budget()
		if(length(stale))
			GLOB.station_turfs -= stale
		if(length(GLOB.dug_up_basalt))
			var/list/stale_basalt = list()
			checked = 0
			for(var/turf/dug as anything in GLOB.dug_up_basalt.Copy())
				if(dug?.z == level.z_value && (whole_level || layer.contains_turf(dug)))
					stale_basalt += dug
				if(!(++checked % 256))
					check_budget()
			if(length(stale_basalt))
				GLOB.dug_up_basalt -= stale_basalt
		if(whole_level)
			level.cordon_placed = FALSE
			level.cordon_breached = FALSE
			level.cordon_strips = null
		else
			for(var/turf/border as anything in map_boundary_ring(layer.low_x, layer.low_y, layer.high_x, layer.high_y, level.z_value))
				if(!istype(border, /turf/cordon))
					border.air_update_turf(TRUE, TRUE)
				check_budget()
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("td_station_turfs_and_border")
	SSrustdream_bench?.wp244_phase_begin("td_final_seal")
#endif
	// Check all reset rectangles in one turn. A single region can yield
	// because its native watch remains live through its final receipt.
	single_region_release = length(regions) == 1
	single_wide_release = single_region_release && root.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET
	var/read_only_seal = single_wide_release ? rd_has("level_cleanup_seal", 2) : (bounded_cleanup() && rd_has("level_cleanup_seal"))
	for(var/attempt = 1; attempt <= 3; attempt++)
		if(attempt == 3 && !single_wide_release)
			read_only_seal = FALSE
		while(TRUE)
			// Drain the cleanup journal under normal 2 ms slices before reserving a
			// large seal turn so each 2 ms sync call is not gated on seal_reserve.
			while(rd_regions_band_blocked(regions) || !RD_CALL("rd_cleanup_sync")())
				var/blocked = rd_regions_band_blocked(regions)
				if(!wait_cleanup_index(index_advanced = !blocked, band_blocked = blocked))
					return FALSE
			if(read_only_seal)
				// With vertical_adj_index, rd_region_released skips full-plane neighbor scans (~1-3 ms for 3 depths).
				var/seal_reserve = single_wide_release ? 4 : (rd_feature_enabled("vertical_adj_index") ? 8 : (root.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET ? min(30, 60 * world.tick_lag) : min(18, 50 * world.tick_lag)))
				if(!check_budget(seal_reserve))
					return decline_release("Lost release claim")
			if(!rd_regions_band_blocked(regions) && RD_CALL("rd_cleanup_sync")())
				break
			var/blocked = rd_regions_band_blocked(regions)
			if(!wait_cleanup_index(index_advanced = !blocked, band_blocked = blocked))
				return FALSE
		var/complete = TRUE
		for(var/list/region as anything in regions)
			var/datum/space_level/level = region[1]
			var/list/rect = region[2]
			if(read_only_seal)
				var/clean
				if(single_wide_release)
					clean = level.rd_seal_wide_region(rect, reset)
				else
					clean = RD_CALL("rd_region_released")(level.z_value, rect[1], rect[2], rect[3]-rect[1]+1, rect[4]-rect[2]+1, /turf/open/space/basic, reset)
				if(clean == 1)
					continue
				if(clean == -1)
					if(!wait_cleanup_index(index_advanced = TRUE))
						return FALSE
				if(!single_wide_release)
					// A yield or repair invalidates every earlier rectangle's seal.
					if(clean == -1)
						attempt--
					else
						if(!level.rd_prepare_checked(rect, src, holding, observers))
							return FALSE
						if(!level.rd_certify_region(rect, src, reset, holding, observers))
							return FALSE
					complete = FALSE
					break
				// The wide lease has only this rectangle. Its paged watch
				// covers writes during the fallback, including after timeout.
				read_only_seal = FALSE
			var/list/vacated = list()
			var/list/cert
			try
				cert = level.rd_checked_bands(rect, src, reset, vacated, atomic = TRUE)
			catch(var/exception/error)
				if(Master.rd_unclosed_band || rd_error_code(error.desc) != RD_ERR_RECT_MOVABLE)
					level.rd_repair_release_areas(vacated, reset)
					return decline_release(error.desc)
			if(!cert || !cert["clean"] || length(vacated - reset))
				level.rd_repair_release_areas(vacated, reset)
				if(!level.rd_prepare_checked(rect, src, holding, observers))
					return FALSE
				if(!level.rd_certify_region(rect, src, reset, holding, observers))
					return FALSE
				complete = FALSE
				break
		if(complete)
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("td_final_seal")
			if(SSrustdream_bench?.wp244_active)
				SSrustdream_bench.wp250_unload_info["single_wide_release"] = !!single_wide_release
				SSrustdream_bench.wp250_unload_info["read_only_seal"] = !!read_only_seal
				SSrustdream_bench.wp250_unload_info["regions"] = length(regions)
				SSrustdream_bench.wp250_unload_info["seal_attempts"] = attempt
				SSrustdream_bench.wp250_unload_info["recipe_headroom"] = !!recipe_headroom
			WRITE_LOG(GLOB.worldgen_log, "RD_STACK_CERTIFICATE regions=[length(regions)] clean=1 wait_ms=[release_wait_ms] readonly=[read_only_seal]")
#endif
			return TRUE
		if(attempt == 3)
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("td_final_seal")
#endif
			return decline_release("Stack changed during final publication")
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("td_final_seal")
#endif
	return FALSE

/proc/rd_return_observers(list/observers, turf/holding, datum/map_footprint/retained)
	for(var/atom/movable/occupant as anything in observers)
		var/turf/destination = observers[occupant]
		if(!QDELETED(occupant) && occupant.loc == holding && destination && (!map_footprint_containing_turf(destination) || retained?.contains_turf(destination)))
			rd_move_nonphysical_occupant(occupant, destination, restoring = TRUE)

/datum/space_level/proc/rd_seal_wide_region(list/rect, area/reset)
	return RD_CALL("rd_region_released")(z_value, rect[1], rect[2], rect[3] - rect[1] + 1, rect[4] - rect[2] + 1, /turf/open/space/basic, reset, 4000)

/// A coordinate reference follows replacements. Mark only the queried birth
/// which may need its subtype Destroy. A raw or same-type ChangeTurf resets
/// this instance field. No callback or yield separates a strip query from marking.
/turf/var/tmp/rd_retiring_birth

/datum/space_level/proc/rd_evacuate_mobs(atom/movable/member, turf/tile, turf/holding, list/observers)
	// get_all_contents visits the same breadth-first order without shifting the
	// unvisited tail for each child of a stocked container or equipped body.
	for(var/mob/body in member.get_all_contents())
		if(get_turf(body) != tile)
			continue
		var/atom/movable/evacuated
		if(istype(body, /mob/living) && body.key)
			evacuated = body.ghostize(can_reenter_corpse = FALSE)
			body.key = null
		else if(rd_is_nonphysical_occupant(body))
			evacuated = body
		if(!evacuated)
			continue
		if(!holding)
			return FALSE
		observers[evacuated] = tile
		if(!rd_move_nonphysical_occupant(evacuated, holding, restoring = FALSE))
			return FALSE
	return TRUE

/datum/space_level/proc/rd_clear_checked_contents(list/rect, datum/rd_planet_plan/budget, turf/holding, list/observers)
	// Natively bulk-delete unmodified, sole-referenced simple movables (flora,
	// rocks, bushes, fluff, ore, inert decals) before building the DM members
	// list so they never enter DM qdel or SSgarbage.
	if(rd_has("level_cleanup_movables"))
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_begin("td_bulk_delete_movables")
		var/bulk_deleted = 0
		var/bulk_skipped = 0
#endif
		budget.check_budget(2)
		rd_certify_region_movables(z_value, rect, budget)
		var/bulk_w = rect[3] - rect[1] + 1
		var/bulk_y = rect[2]
		var/bulk_end = rect[4]
		var/bulk_expanded = rd_feature_enabled("movable_bulk_expand")
		var/bulk_strip = bulk_expanded ? (bulk_end - bulk_y + 1) : max(16, round(32768 / bulk_w))
		var/bulk_budget_us = bulk_expanded ? 4000 : 2000
		var/bulk_reserve_ms = bulk_expanded ? 4 : 2
		while(bulk_y <= bulk_end)
			if(!budget.check_budget(bulk_reserve_ms))
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("td_bulk_delete_movables")
#endif
				return budget.decline_release("Lost release claim")
			var/bulk_h = min(bulk_strip, bulk_end - bulk_y + 1)
			var/list/bulk = RD_CALL("rd_region_bulk_delete_movables")(z_value, rect[1], bulk_y, bulk_w, bulk_h, bulk_budget_us)
			if(!islist(bulk))
				break
#ifdef RUSTDREAM_BENCH
			bulk_deleted += bulk["deleted"]
			bulk_skipped += bulk["skipped"]
#endif
			var/next_y = bulk["done"] ? (bulk_y + bulk_h) : bulk["next_y"]
			if(!isnum(next_y) || next_y <= bulk_y)
				break
			bulk_y = next_y
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("td_bulk_delete_movables")
		if(SSrustdream_bench)
			SSrustdream_bench.wp255_bulk_deleted += bulk_deleted
			SSrustdream_bench.wp255_bulk_skipped += bulk_skipped
		WRITE_LOG(GLOB.worldgen_log, "RD_BULK_MOVABLES z=[z_value] deleted=[bulk_deleted] skipped=[bulk_skipped]")
#endif
	// Destructors publish map and lighting changes after DM dispatch. The first
	// burst on a quiet map is the largest; subsequent bursts have measured output.
	for(var/pass in 1 to 5)
		var/list/members = RD_CALL("rd_region_contents")(z_value, rect[1], rect[2], rect[3]-rect[1]+1, rect[4]-rect[2]+1)
		if(!islist(members))
			return FALSE
		if(!length(members))
			return TRUE
		if(pass == 5)
			var/list/samples = list()
			for(var/atom/movable/survivor in members)
				if(length(samples) >= 3)
					break
				samples += "[survivor.type]"
			return budget.decline_release("Live occupants remain after four cleanup passes on z[z_value] (n=[length(members)] types=[samples.Join(",")])")
#ifdef RUSTDREAM_BENCH
		var/start = rustg_time_milliseconds("bench_build")
		var/wait_start = budget.release_wait_ms
		SSrustdream_bench?.wp244_phase_begin("td_clear_observers")
#endif
		var/visited = 0
		for(var/atom/movable/member in members)
			if(!(visited++ % 64) || (budget.recipe_headroom && length(member.contents)))
				if(!budget.check_budget())
#ifdef RUSTDREAM_BENCH
					SSrustdream_bench?.wp244_phase_end("td_clear_observers")
#endif
					return budget.decline_release("Lost release claim")
			var/turf/tile = member.loc
			if(!isturf(tile) || tile.z != z_value || !ISINRANGE(tile.x, rect[1], rect[3]) || !ISINRANGE(tile.y, rect[2], rect[4]))
				continue
			if(ismob(member) || length(member.contents))
				if(!rd_evacuate_mobs(member, tile, holding, observers))
#ifdef RUSTDREAM_BENCH
					SSrustdream_bench?.wp244_phase_end("td_clear_observers")
#endif
					return FALSE
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("td_clear_observers")
		SSrustdream_bench?.wp244_phase_begin("td_clear_qdel")
		var/moved = rustg_time_milliseconds("bench_build")
		var/observer_wait = budget.release_wait_ms - wait_start
#endif
		var/first_destroy_tick = world.time
		var/is_bounded = budget.bounded_cleanup()
		var/is_recipe = budget.recipe_headroom && !budget.use_playing_budget()
		var/fast_teardown = rd_feature_enabled("fast_teardown_qdel")
		// One person costs about as much as a tick can spare, so each waits for a fresh tick. Offer every
		// fresh tick to one of them first and spend the rest of it on the small members.
		var/list/people = null
		var/list/small = members
		if(budget.recipe_headroom && rd_feature_enabled("teardown_fill"))
			people = list()
			small = list()
			for(var/atom/movable/member in members)
				if(ishuman(member))
					people += member
				else
					small += member
		var/person_ms = people ? RD_TEARDOWN_PERSON_MS : 26
		var/next_person = 1
		var/next_small = 1
		while(next_small <= length(small) || next_person <= length(people))
			var/person_turn = next_small > length(small)
			var/atom/movable/member = person_turn ? people[next_person] : small[next_small]
			// Humans synchronously retire anatomy and equipped items. Full containers
			// can recursively destroy their contents. Reserve their measured cost before
			// rechecking the member's current location and evacuating any new occupants.
			var/reserve_ms = 0
			if(is_recipe)
				if(first_destroy_tick == world.time)
					reserve_ms = min(4, 24 * world.tick_lag)
				else if(!fast_teardown)
					reserve_ms = min(1, 24 * world.tick_lag)
			if(is_bounded)
				if(ishuman(member))
					reserve_ms = person_ms
				else if(istype(member, /obj/structure/closet))
					reserve_ms = fast_teardown ? (length(member.contents) > 10 ? 12 : 4) : 16
			if(!person_turn && next_person <= length(people))
				budget.offered_reserve_ms = person_ms
			var/has_budget = reserve_ms ? budget.check_budget(reserve_ms) : RD_CHECK_BUDGET(budget)
			budget.offered_reserve_ms = 0
			if(!has_budget)
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("td_clear_qdel")
#endif
				return budget.decline_release("Lost release claim")
			if(budget.offer_taken)
				budget.offer_taken = FALSE
				person_turn = TRUE
				member = people[next_person]
			if(person_turn)
				next_person++
			else
				next_small++
			if(!member)
				continue
			var/turf/tile = member.loc
			if(QDELETED(member) || !isturf(tile) || tile.z != z_value || !ISINRANGE(tile.x, rect[1], rect[3]) || !ISINRANGE(tile.y, rect[2], rect[4]))
				continue
			// A callback or budget yield may have put another observer in this container.
			if(ismob(member) || length(member.contents))
				if(!rd_evacuate_mobs(member, tile, holding, observers))
#ifdef RUSTDREAM_BENCH
					SSrustdream_bench?.wp244_phase_end("td_clear_qdel")
#endif
					return FALSE
			if(member.loc != tile || rd_is_nonphysical_occupant(member))
				continue
			if(istype(member, /obj/machinery/duct))
				var/obj/machinery/duct/duct = member
				duct.drop_on_wrench = null
			// The shell's gameplay Destroy creates, outfits and gibs an adult
			// ashwalker. Retire the contained ghost spawner first on lease expiry.
			if(istype(member, /obj/structure/ash_walker_eggshell))
				var/obj/structure/ash_walker_eggshell/shell = member
				if(shell.egg && shell.egg.loc == shell)
					QDEL_NULL(shell.egg)
#ifdef RUSTDREAM_BENCH
			var/started = rustg_time_milliseconds("bench_build")
			var/member_type = member.type
			if(SSrustdream_bench?.wp244_active)
				SSrustdream_bench.wp244_td_movables++
				SSrustdream_bench.wp250_td_movables_by_z["[z_value]"]++
#endif
			qdel(member)
#ifdef RUSTDREAM_BENCH
			var/destroy_ms = rustg_time_milliseconds("bench_build") - started
			if(destroy_ms >= 10)
				WRITE_LOG(GLOB.worldgen_log, "RD_CLEAN_SLOW_MEMBER z=[z_value] type=[member_type] ms=[destroy_ms]")
#endif
			if(!rd_finish_interrupted_qdel(member, tile))
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("td_clear_qdel")
#endif
				return budget.decline_release("Interrupted deletion on z[z_value]")

#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("td_clear_qdel")
		var/waits = budget.release_wait_ms - wait_start
		WRITE_LOG(GLOB.worldgen_log, "RD_CLEAN_CONTENTS z=[z_value] pass=[pass] count=[length(members)] observers_ms=[moved-start-observer_wait] destroy_ms=[rustg_time_milliseconds("bench_build")-moved-(waits-observer_wait)] observers_wait_ms=[observer_wait] destroy_wait_ms=[waits-observer_wait] wait_ms=[waits]")
#endif

/datum/space_level/proc/rd_prepare_checked(list/rect, datum/rd_planet_plan/budget, turf/holding, list/observers, inspect_registrations = FALSE)
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench)
		SSrustdream_bench.wp255_checked_unload_ran = TRUE
		SSrustdream_bench.wp255_bounded_cleanup = budget.bounded_cleanup()
#endif
	if(!rd_clear_checked_contents(rect, budget, holding, observers))
		return FALSE
	// Stop any retiring turf (e.g. lava) still queued in SSobj before checked band reset,
	// so SSobj cannot fire PROCESS_KILL on the released space coordinate afterwards.
	if(SSobj)
		var/list/stop_tiles = null
		for(var/turf/proc_tile in SSobj.processing)
			if(proc_tile.z == z_value && ISINRANGE(proc_tile.x, rect[1], rect[3]) && ISINRANGE(proc_tile.y, rect[2], rect[4]))
				LAZYADD(stop_tiles, proc_tile)
		for(var/turf/proc_tile in SSobj.currentrun)
			if(proc_tile.z == z_value && ISINRANGE(proc_tile.x, rect[1], rect[3]) && ISINRANGE(proc_tile.y, rect[2], rect[4]))
				LAZYADD(stop_tiles, proc_tile)
		for(var/turf/proc_tile as anything in stop_tiles)
			STOP_PROCESSING(SSobj, proc_tile)
	var/width = rect[3] - rect[1] + 1
	var/strip_height = max(1, round(4096 / width))
	var/list/by_flags = list()
	var/list/retiring = list()
	var/list/registrations = list()
	var/candidate_batch = budget.recipe_headroom ? 8 : 32
	var/retirement_batch = budget.recipe_headroom ? 16 : 32
	var/callback_reserve = budget.recipe_headroom ? 1 : 0
	var/anonymous_holders = budget.bounded_cleanup() && SSlighting.rd_native && SSlighting.rd_renderer_owned
#ifdef RUSTDREAM_BENCH
	var/sync_ms = 0
	var/rows_ms = 0
	var/list/flag_ms = list()
	var/list/flag_wait_ms = list()
	var/wait_start = budget.release_wait_ms
#endif
	// A legacy cave has a DM lighting holder on almost every tile. Retire those
	// directly from the sparse field index, before constructing obligation rows.
	// A newly created holder still appears in the subsequent checked strip.
	if(!SSlighting.rd_native)
#ifdef RUSTDREAM_BENCH
		var/start = rustg_time_milliseconds("bench_build")
		var/before_wait = budget.release_wait_ms
#endif
		var/height = rect[4] - rect[2] + 1
		var/holder_strip = width > 255 ? strip_height : height
		for(var/y = rect[2]; y <= rect[4]; y += holder_strip)
			budget.check_budget(2)
			var/list/touched = RD_CALL("rd_region_touched")(z_value, rect[1], y, width, min(holder_strip, rect[4]-y+1), TRUE)
			var/count = 0
			for(var/turf/tile as anything in touched)
				if(!(count++ % 64))
					budget.check_budget()
				var/datum/lighting_object/holder = tile.lighting_object
				if(holder)
					qdel(holder, force = TRUE)
					if(!QDELETED(holder))
						return budget.decline_release("Lighting holder refused deletion at [tile.x],[tile.y],[z_value]")
#ifdef RUSTDREAM_BENCH
		flag_ms["[RD_CLEAN_HOLDER]"] = rustg_time_milliseconds("bench_build") - start - (budget.release_wait_ms - before_wait)
		flag_wait_ms["[RD_CLEAN_HOLDER]"] = budget.release_wait_ms - before_wait
#endif
	// Natively detach safe tile signal registrations (self-signals like lazy
	// fishing and audited signal-only elements like watery_tile / decal) before
	// syncing the cleanup index so 80k+ water tiles never enter DM cleanup.
	if(rd_has("level_cleanup", 4))
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_begin("td_scrub_signals")
#endif
		var/scrub_y = rect[2]
		var/scrub_end = rect[4]
		var/scrub_strip = rd_feature_enabled("movable_bulk_expand") ? (scrub_end - scrub_y + 1) : max(32, round(32768 / width))
		while(scrub_y <= scrub_end)
			if(!budget.check_budget(4))
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("td_scrub_signals")
#endif
				return budget.decline_release("Lost release claim")
			var/scrub_h = min(scrub_strip, scrub_end - scrub_y + 1)
			var/list/scrub = RD_CALL("rd_region_scrub_safe_signals")(z_value, rect[1], scrub_y, width, scrub_h, 4000)
			if(!islist(scrub))
				break
			var/next_y = scrub["done"] ? (scrub_y + scrub_h) : scrub["next_y"]
			if(!isnum(next_y) || next_y <= scrub_y)
				break
			scrub_y = next_y
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("td_scrub_signals")
#endif
	// Flush the journal once after the destructor phase. Subsequent strip reads
	// ask for another slice only when independent world activity dirties the index.
#ifdef RUSTDREAM_BENCH
	var/index_wait_start = budget.release_wait_ms
	SSrustdream_bench?.wp244_phase_begin("td_cleanup_sync")
#endif
	while(TRUE)
		if(!budget.check_budget(2))
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("td_cleanup_sync")
#endif
			return budget.decline_release("Lost release claim")
#ifdef RUSTDREAM_BENCH
		var/start = rustg_time_milliseconds("bench_build")
#endif
		var/ready = RD_CALL("rd_cleanup_sync")()
#ifdef RUSTDREAM_BENCH
		sync_ms += rustg_time_milliseconds("bench_build") - start
#endif
		if(ready)
			break
		if(world.time >= budget.cleanup_deadline)
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("td_cleanup_sync")
#endif
			return budget.decline_release("Cleanup index did not drain before the lease deadline")
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("td_cleanup_sync")
	var/index_wait = budget.release_wait_ms - index_wait_start
	var/rows_wait_start = budget.release_wait_ms
	SSrustdream_bench?.wp244_phase_begin("td_region_obligations")
#endif
	var/native_mode = 0
	if(rd_has("level_cleanup", 3) && SSlighting.rd_native)
		var/whole_rect = rect[1] == 1 && rect[2] == 1 && rect[3] == world.maxx && rect[4] == world.maxy
		var/z_has_overlay_watcher = FALSE
		if(whole_rect && SSlighting.rd_overlay_watchers)
			for(var/turf/cell as anything in SSlighting.rd_overlay_watchers)
				if(cell?.z == z_value)
					z_has_overlay_watcher = TRUE
					break
		native_mode = (whole_rect && !z_has_overlay_watcher) ? 2 : 1
	for(var/y = rect[2]; y <= rect[4]; y += strip_height)
		var/height = min(strip_height, rect[4] - y + 1)
		var/offset = 0
		var/list/strip_regs = list()
		budget.check_budget(2)
		while(TRUE)
#ifdef RUSTDREAM_BENCH
			var/start = rustg_time_milliseconds("bench_build")
#endif
			var/list/page = native_mode ? RD_CALL("rd_region_obligations")(z_value, rect[1], y, width, height, offset, native_mode) : RD_CALL("rd_region_obligations")(z_value, rect[1], y, width, height, offset)
			if(!page["ready"])
#ifdef RUSTDREAM_BENCH
				sync_ms += rustg_time_milliseconds("bench_build") - start
#endif
				if(!budget.wait_cleanup_index(index_advanced = TRUE))
#ifdef RUSTDREAM_BENCH
					SSrustdream_bench?.wp244_phase_end("td_region_obligations")
#endif
					return FALSE
				offset = 0
				strip_regs.Cut()
				continue
			if(inspect_registrations)
				strip_regs += page["registrations"]
				offset += length(page["registrations"])
				if(offset < page["registration_count"])
#ifdef RUSTDREAM_BENCH
					rows_ms += rustg_time_milliseconds("bench_build") - start
#endif
					continue
				registrations += strip_regs
			for(var/list/row as anything in page["rows"])
				var/flags = row[2]
#ifdef RUSTDREAM_BENCH
				if(SSrustdream_bench?.wp244_active)
					SSrustdream_bench.wp244_td_flag_counts["[flags]"]++
					var/list/zf = SSrustdream_bench.wp250_td_flags_by_z["[z_value]"]
					if(!zf)
						zf = list()
						SSrustdream_bench.wp250_td_flags_by_z["[z_value]"] = zf
					zf["[flags]"]++
#endif
				if(flags & (RD_CLEAN_UNKNOWN | RD_CLEAN_SHAFT))
					var/turf/tile = row[1]
					tile.rd_retiring_birth = row[3]
					retiring += list(row)
					if(flags == RD_CLEAN_UNKNOWN)
						continue
				var/key = "[flags]"
				var/list/bucket = by_flags[key]
				if(!bucket)
					by_flags[key] = bucket = list()
				bucket += list(row)
#ifdef RUSTDREAM_BENCH
			rows_ms += rustg_time_milliseconds("bench_build") - start
#endif
			break
	for(var/list/reg as anything in registrations)
		rd_unregister_coordinate(reg[1], reg[2], reg[3])
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("td_region_obligations")
	var/rows_wait = budget.release_wait_ms - rows_wait_start
	SSrustdream_bench?.wp244_phase_begin("td_clean_candidates")
#endif
	for(var/key in by_flags)
		var/list/bucket = by_flags[key]
#ifdef RUSTDREAM_BENCH
		var/start = rustg_time_milliseconds("bench_build")
		var/before_wait = budget.release_wait_ms
		SSrustdream_bench?.wp244_phase_begin("td_clean_flag_[key]")
#endif
		var/count = 0
		for(var/list/row as anything in bucket)
			if(!(count++ % candidate_batch))
				if(!budget.check_budget(callback_reserve))
#ifdef RUSTDREAM_BENCH
					SSrustdream_bench?.wp244_phase_end("td_clean_flag_[key]")
					SSrustdream_bench?.wp244_phase_end("td_clean_candidates")
#endif
					return budget.decline_release("Lost release claim")
			if(!rd_clean_candidate(row, budget, anonymous_holders))
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("td_clean_flag_[key]")
				SSrustdream_bench?.wp244_phase_end("td_clean_candidates")
#endif
				return FALSE
#ifdef RUSTDREAM_BENCH
		SSrustdream_bench?.wp244_phase_end("td_clean_flag_[key]")
		flag_ms[key] += rustg_time_milliseconds("bench_build") - start - (budget.release_wait_ms - before_wait)
		flag_wait_ms[key] += budget.release_wait_ms - before_wait
#endif
	// A corner still shared during the lighting pass can become idle when a
	// later row releases its source. Retire unknowns only after those callbacks.
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("td_clean_candidates")
	var/retire_start = rustg_time_milliseconds("bench_build")
	var/retire_wait = budget.release_wait_ms
	SSrustdream_bench?.wp244_phase_begin("td_retire_candidates")
#endif
	var/min_air_x = rect[1] == 1 ? 0 : rect[1]
	var/max_air_x = rect[3] == world.maxx ? world.maxx + 1 : rect[3]
	var/min_air_y = rect[2] == 1 ? 0 : rect[2]
	var/max_air_y = rect[4] == world.maxy ? world.maxy + 1 : rect[4]
	var/vertical_air_covered = rd_rect_covered_in_release_air(z_value, rect)
	if(vertical_air_covered && length(SSmapping.multiz_levels) >= z_value)
		var/list/z_links = SSmapping.multiz_levels[z_value]
		if(z_links[Z_LEVEL_UP] && !rd_rect_covered_in_release_air(z_value + 1, rect))
			vertical_air_covered = FALSE
		if(vertical_air_covered && z_links[Z_LEVEL_DOWN] && !rd_rect_covered_in_release_air(z_value - 1, rect))
			vertical_air_covered = FALSE
	var/retired = 0
	for(var/list/row as anything in retiring)
		if(!(retired++ % retirement_batch))
			if(!budget.check_budget(callback_reserve))
#ifdef RUSTDREAM_BENCH
				SSrustdream_bench?.wp244_phase_end("td_retire_candidates")
#endif
				return budget.decline_release("Lost release claim")
		var/turf/tile = row[1]
		var/skip_air_recalc = vertical_air_covered && !(tile.turf_flags & RESERVATION_TURF) && tile.x > min_air_x && tile.x < max_air_x && tile.y > min_air_y && tile.y < max_air_y
		if(!rd_retire_candidate(row, anonymous_holders, skip_air_recalc))
#ifdef RUSTDREAM_BENCH
			SSrustdream_bench?.wp244_phase_end("td_retire_candidates")
#endif
			return FALSE
#ifdef RUSTDREAM_BENCH
		if(SSrustdream_bench?.wp244_active)
			SSrustdream_bench.wp244_td_retired++
			SSrustdream_bench.wp250_td_retired_by_z["[z_value]"]++
#endif
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("td_retire_candidates")
	WRITE_LOG(GLOB.worldgen_log, "RD_CLEAN_PHASE z=[z_value] rect=[json_encode(rect)] index_ms=[sync_ms] rows_ms=[rows_ms] flags_ms=[json_encode(flag_ms)] retire_ms=[rustg_time_milliseconds("bench_build") - retire_start - (budget.release_wait_ms - retire_wait)] wait_ms=[budget.release_wait_ms-wait_start] index_wait_ms=[index_wait] rows_wait_ms=[rows_wait] flag_wait_ms=[json_encode(flag_wait_ms)] retire_wait_ms=[budget.release_wait_ms-retire_wait]")
#endif
	return TRUE

/datum/space_level/proc/rd_clean_candidate(list/row, datum/rd_planet_plan/budget, anonymous_holders)
	var/turf/tile = row[1]
	var/flags = row[2]
	if((flags & (RD_CLEAN_UNKNOWN | RD_CLEAN_SHAFT)) && tile.rd_retiring_birth != row[3])
		return TRUE
	var/datum/lighting_object/holder
	if(flags & RD_CLEAN_HOLDER)
		holder = anonymous_holders ? RD_CALL("rd_light_dm_holder")(tile) : tile.lighting_object
	if(holder)
		if(SSlighting.rd_native && istype(budget, /datum/rd_planet_plan/whole_release))
			holder.rd_releasing_plane = TRUE
		qdel(holder, force = TRUE)
		if(!QDELETED(holder))
			holder.rd_releasing_plane = FALSE
			return budget.decline_release("Lighting holder refused deletion at [tile.x],[tile.y],[z_value]")
	if(flags & (RD_CLEAN_SOURCE|RD_CLEAN_CORNER))
		tile.scrub_lighting_for_teardown()
	if(flags & RD_CLEAN_EMITTER)
		tile.rd_remove_light()
	if(flags & (RD_CLEAN_COMPONENT|RD_CLEAN_SHAFT|RD_CLEAN_SIGNAL))
		tile.scrub_datum_state_for_raw_swap()
		if(tile._listen_lookup || length(tile._signal_procs))
			tile._clear_signal_refs(releasing_coordinate = TRUE)
	if(flags & RD_CLEAN_SHAFT)
		if(tile.rd_explicit_light_links)
			tile.rd_explicit_light_links = FALSE
		if(isopenspaceturf(tile))
			var/turf/below = GET_TURF_BELOW(tile)
			if(below)
				LAZYREMOVE(below.atmos_adjacent_turfs, tile)
	if(flags & RD_CLEAN_AIR)
		var/turf/open/open = tile
		if(isopenturf(open) && (open.excited || open.excited_group))
			SSair.remove_from_active(open)
	if(flags & RD_CLEAN_STAR)
		GLOB.starlight -= tile
	return TRUE

/// A shaft prototype or unknown instance state gets the original subtype's
/// Destroy. Preserve live occupants, shared lighting and any newer birth.
/datum/space_level/proc/rd_retire_candidate(list/row, renderer_owned, skip_air_recalc = FALSE)
	var/turf/tile = row[1]
	if(tile.rd_retiring_birth != row[3] || tile.type == /turf/open/space/basic)
		return TRUE
	if(!(row[2] & RD_CLEAN_UNKNOWN) && !isopenspaceturf(tile))
		return TRUE
	if(length(tile.contents) || tile.light || length(tile.light_sources))
		return TRUE
	// Reading lighting_object would itself create a holder on an anonymous receiver.
	if(renderer_owned ? RD_CALL("rd_light_dm_holder")(tile) : tile.lighting_object)
		return TRUE
	if(tile.lighting_corner_NE || tile.lighting_corner_NW || tile.lighting_corner_SE || tile.lighting_corner_SW)
		return TRUE
	if((tile.datum_flags & DF_ISPROCESSING) && SSobj)
		STOP_PROCESSING(SSobj, tile)
	tile.changing_turf = TRUE
	qdel(tile)
	if(tile.rd_retiring_birth != row[3])
		return TRUE
	if(!QDELETED(tile))
		tile.changing_turf = FALSE
		return FALSE
	if(length(tile.contents))
		return FALSE
	return tile.rd_replace_retired_turf(renderer_owned ? row[3] : null, skip_air_recalc)

/// An adjacent live cell may share again as soon as DM yields. Remove the
/// processing entry before replacement and repair both sides while still here.
/// Interior tiles whose neighbours are all inside SSair.rd_releasing_rects skip
/// adjacency recomputation because the checked band reset wipes their edges.
/turf/proc/rd_replace_retired_turf(renderer_birth, skip_air_recalc = FALSE)
	var/turf/open/open = src
	if(isopenturf(open) && (open.excited || open.excited_group))
		SSair.remove_from_active(open)
	if(renderer_birth)
		if(rd_retiring_birth != renderer_birth)
			return TRUE
		// Destroy and air callbacks can publish new owners. Keep the lease if one arrived.
		if(length(contents) || RD_CALL("rd_light_dm_holder")(src) || rd_light_registered || light || length(light_sources) || lighting_corner_NE || lighting_corner_NW || lighting_corner_SE || lighting_corner_SW)
			return FALSE
		if(SSlighting.rd_retire_plan)
			// Raw new observes the old coordinate. Retire only this generation's
			// unobserved mask before that read can synthesize a DM lighting object.
			RD_CALL("rd_light_retire_plan")(src, renderer_birth)
	var/turf/replacement = new /turf/open/space/basic(src)
	if(!skip_air_recalc)
		replacement.immediate_calculate_adjacent_turfs()
	return TRUE

/datum/space_level/proc/rd_repair_release_areas(list/vacated, area/reset)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_begin("td_repair_areas")
#endif
	for(var/area/region as anything in vacated)
		region.rd_refresh_turfs(z_value)
	reap_emptied_areas(vacated - reset)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_phase_end("td_repair_areas")
#endif

/datum/space_level/proc/rd_certify_region(list/rect, datum/rd_planet_plan/budget, area/reset, turf/holding, list/observers)
	for(var/attempt in 1 to 4)
		var/list/vacated = list()
		var/list/cert
		try
			cert = rd_checked_bands(rect, budget, reset, vacated)
		catch(var/exception/error)
			rd_repair_release_areas(vacated, reset)
			if(attempt == 4 || Master.rd_unclosed_band || rd_error_code(error.desc) != RD_ERR_RECT_MOVABLE)
				return budget.decline_release(error.desc)
			// An arrival or salvage can race the last admission query.
			if(!rd_prepare_checked(rect, budget, holding, observers))
				return FALSE
			continue
		// Cordon strips generally keep their existing default area. A clean receipt
		// with only that area changed no membership in the level's area lists.
		if(!budget.bounded_cleanup() || !cert["clean"] || length(vacated) != 1 || vacated[1] != reset)
			rd_repair_release_areas(vacated, reset)
		if(cert["clean"])
#ifdef RUSTDREAM_BENCH
			if(SSrustdream_bench?.mode == "shared_unload")
				SSrustdream_bench.shared_native_tiles += cert["checked"]
#endif
			return TRUE
		if(cert["resized"])
			return budget.decline_release("World resized during release of z[z_value]")
		if(attempt == 4)
			return budget.decline_release("Unresolved release on z[z_value]: [cert["exception_count"]] exceptions, [cert["registration_count"]] registrations, plane_links=[cert["plane_links"]]")
		// Samples cap at 64. Conflicts and writes behind cover the entire handle.
		// A replacement-only exception still needs another complete checked receipt.
		if(!rd_prepare_checked(rect, budget, holding, observers, inspect_registrations = TRUE))
			return FALSE
		rd_scrub_release_air(rect, budget)

/datum/space_level/proc/rd_unregister_coordinate(turf/tile, datum/owner, field)
	if(field == "starlight")
		GLOB.starlight -= tile
		return
	if(!owner || owner == tile)
		return
	switch(field)
		if("_signal_procs")
			var/list/signals = owner._signal_procs?[tile]
			if(length(signals))
				owner.UnregisterSignal(tile, signals.Copy())
		if("_listen_lookup")
			for(var/signal in owner._listen_lookup?.Copy())
				var/listeners = owner._listen_lookup[signal]
				if(listeners != tile && !(islist(listeners) && (tile in listeners)))
					continue
				tile.UnregisterSignal(owner, signal)
				// A raw swap can already have removed the subscriber's half.
				listeners = owner._listen_lookup?[signal]
				if(listeners == tile)
					owner._listen_lookup -= signal
				else if(islist(listeners) && (tile in listeners))
					var/list/remaining = listeners - tile
					owner._listen_lookup[signal] = length(remaining) == 1 ? remaining[1] : remaining
		if("parent")
			var/datum/component/component = owner
			if(istype(component) && component.parent == tile && !QDELETED(component))
				qdel(component)
		if("trait_sources")
			var/datum/element/give_turf_traits/traits = owner
			if(istype(traits))
				for(var/source in traits.trait_sources?[tile]?.Copy())
					var/atom/movable/member = locate(source)
					if(member?.loc == tile)
						continue
					LAZYREMOVEASSOC(traits.trait_sources, tile, source)
					for(var/trait in traits.traits)
						REMOVE_TRAIT(tile, trait, source)
				if(!traits.trait_sources?[tile])
					traits.UnregisterSignal(tile, COMSIG_TURF_CHANGE)
		if("turf_list")
			var/datum/excited_group/group = owner
			if(istype(group) && (tile in group.turf_list))
				group.garbage_collect()
		// Other foreign owner fields need their owner's detach operation. The
		// subsequent certificate keeps an unrecognized attachment out of reuse.

/datum/space_level/proc/rd_checked_bands(list/rect, datum/rd_planet_plan/budget, area/reset, list/vacated, atomic = FALSE)
	var/width = rect[3] - rect[1] + 1
	var/height = rect[4] - rect[2] + 1
	var/can_yield = !atomic || budget.single_wide_release || budget.single_region_release
	var/bounded_finish = width > 255 || (budget.bounded_cleanup() && width * height > 2048)
	var/fast_bands = rd_feature_enabled("fast_teardown_qdel")
	var/verify_rows = can_yield && bounded_finish && rd_has("level_cleanup", 2) ? (fast_bands ? max(64, round(65536 / width)) : max(16, round(16384 / width))) : 0
	var/band_budget_us = fast_bands ? 4000 : 2000
	var/band_reserve_ms = fast_bands ? 4 : 2
#ifdef RUSTDREAM_BENCH
	var/band_start = rustg_time_milliseconds("bench_build")
	var/band_wait = budget.release_wait_ms
#endif
	var/handle
	while(!handle)
		if(Master.rd_unclosed_band)
			throw EXCEPTION("Native cursor [Master.rd_unclosed_band] still open")
		if(!Master.rd_band_blocked(z_value, rect[1], rect[2], rect[3], rect[4]))
			handle = RD_CALL("rd_level_release_checked_begin")(z_value, rect[1], rect[2], width, height, /turf/open/space/basic, reset)
		if(!handle)
			if(!can_yield)
				return null
			var/blocked = Master.rd_band_blocked(z_value, rect[1], rect[2], rect[3], rect[4])
			if(!budget.wait_cleanup_index(index_advanced = !blocked, band_blocked = blocked))
				throw EXCEPTION(budget.release_fallback_reason)
	Master.rd_register_band(handle, z_value, rect[1], rect[2], rect[3], rect[4])
	var/list/receipt
	try
		var/done = FALSE
		while(!receipt)
			if(can_yield)
				budget.check_budget(done ? 2 : band_reserve_ms)
			var/list/step
			if(done)
				step = verify_rows ? RD_CALL("rd_level_finish")(handle, verify_rows) : RD_CALL("rd_level_finish")(handle)
			else
				step = RD_CALL("rd_level_band")(handle, height, band_budget_us)
			if(!step["ready"])
				if(step["verifying"])
					continue
				if(!can_yield)
					RD_CALL("rd_level_cancel")(handle)
					Master.rd_unregister_band(handle)
					vacated |= SSmapping.areas_in_z["[z_value]"] || list()
					vacated |= reset
					return null
				if(!budget.wait_cleanup_index(index_advanced = TRUE))
					throw EXCEPTION(budget.release_fallback_reason)
			else if(done)
				receipt = step
			else
				done = step["done"]
	catch(var/exception/error)
		try
			RD_CALL("rd_level_cancel")(handle)
		catch(var/exception/cancel_error)
			Master.rd_unclosed_band = handle
			log_mapping("Could not cancel release cursor [handle]: [cancel_error.desc]")
		Master.rd_unregister_band(handle)
		vacated |= SSmapping.areas_in_z["[z_value]"] || list()
		vacated |= reset
		throw error
	Master.rd_unregister_band(handle)
	vacated |= receipt["previous_areas"]
	vacated |= reset
	var/list/cert = receipt["certificate"]
	if(!islist(cert) || cert["checked"] != width * height || (cert["clean"] && (cert["exception_count"] || cert["registration_count"] || cert["resized"] || cert["plane_links"] || length(cert["written_behind"]) || length(cert["conflicts"]) || receipt["tiles"] != width * height)))
		throw EXCEPTION("Incomplete checked release receipt on z[z_value]")
#ifdef RUSTDREAM_BENCH
	WRITE_LOG(GLOB.worldgen_log, "RD_CERTIFICATE z=[z_value] rect=[json_encode(rect)] checked=[cert["checked"]] clean=[cert["clean"]] exceptions=[cert["exception_count"]] registrations=[cert["registration_count"]] behind=[length(cert["written_behind"])] conflicts=[length(cert["conflicts"])] native_ms=[receipt["ms"]] publication=[atomic] band_wall_ms=[rustg_time_milliseconds("bench_build") - band_start] band_wait_ms=[budget.release_wait_ms - band_wait]")
	if(SSrustdream_bench?.wp244_active)
		SSrustdream_bench.wp250_unload_certs += list(list(
			"z" = z_value,
			"width" = width,
			"height" = height,
			"checked" = cert["checked"],
			"clean" = !!cert["clean"],
			"exceptions" = cert["exception_count"],
			"registrations" = cert["registration_count"],
			"behind" = length(cert["written_behind"]),
			"conflicts" = length(cert["conflicts"]),
			"native_ms" = receipt["ms"],
			"atomic" = !!atomic,
			"verify_rows" = verify_rows,
			"recipe_rows" = 0,
			"band_wall_ms" = round(rustg_time_milliseconds("bench_build") - band_start, 0.01),
			"band_wait_ms" = round(budget.release_wait_ms - band_wait, 0.01),
		))
	if(!cert["clean"] && length(cert["exceptions"]))
		var/list/example = cert["exceptions"][1]
		var/turf/tile = example[1]
		var/list/fields = list()
		for(var/list/registration as anything in cert["registrations"])
			var/datum/owner = registration[2]
			fields |= "[owner?.type].[registration[3]] qdeling=[owner ? !!QDELING(owner) : "n/a"]"
		WRITE_LOG(GLOB.worldgen_log, "RD_CERTIFICATE_EXCEPTION at=[tile.x],[tile.y],[tile.z] type=[tile.type] flags=[example[2]] generation=[example[3]] registrations=[json_encode(fields)]")
		log_mapping("RD_CERTIFICATE_EXCEPTION at=[tile.x],[tile.y],[tile.z] type=[tile.type] flags=[example[2]] generation=[example[3]] registrations=[json_encode(fields)]")
#endif
	return cert

#undef RD_CLEAN_HOLDER
#undef RD_CLEAN_CORNER
#undef RD_CLEAN_SOURCE
#undef RD_CLEAN_SIGNAL
#undef RD_CLEAN_COMPONENT
#undef RD_CLEAN_SHAFT
#undef RD_CLEAN_AIR
#undef RD_CLEAN_STAR
#undef RD_CLEAN_EMITTER
#undef RD_CLEAN_UNKNOWN
#undef RD_CLEAN_CONTENTS
