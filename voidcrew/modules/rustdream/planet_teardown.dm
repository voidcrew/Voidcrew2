/// On older bridges take a coordinate-scoped snapshot in
/// slices. Recheck location when consuming it: an item may have left on a ship.
/// The per-turf empty() and final uninitialized-space sweep reconcile late drops.
/datum/space_level/proc/rd_delete_contents(list/turfs, datum/rd_planet_plan/budget)
	var/list/members = list()
	var/list/region = list()
	for(var/turf/tile as anything in turfs)
		region[tile] = TRUE
		for(var/atom/movable/member as anything in tile.contents.Copy())
			if(member != tile.lighting_object && !rd_is_nonphysical_occupant(member))
				members += member
			budget.check_budget()
		budget.check_budget()
	ghostize_teardown_mobs(turfs)
	for(var/atom/movable/member as anything in members)
		if(!QDELETED(member) && region[member.loc] && !rd_is_nonphysical_occupant(member))
			if(istype(member, /obj/machinery/duct))
				var/obj/machinery/duct/duct = member
				duct.drop_on_wrench = null
			qdel(member)
		budget.check_budget()

/// The zone owns its slot until cleanup, including all budget yields, finishes.
/obj/structure/overmap/planet/proc/rd_teardown()
	var/datum/rd_planet_plan/budget
	if(footprint?.is_exclusive_planet() && footprint.is_whole_level())
		budget = new /datum/rd_planet_plan/whole_release
	else
		budget = new /datum/rd_planet_plan/release_budget
#ifdef RUSTDREAM_BENCH
	budget.bench_label = "unload:[type]:[REF(src)]"
#endif
	var/checked_dm_stack = CONFIG_GET(flag/rustdream_checked_unload) && rd_can_commit_planet() && rd_has("level_cleanup")
	budget.require_checked_release = istype(rd_build, /datum/rd_planet_plan/authored) || (rd_native_ground && ispath(initial(planet.planet_template), /datum/planet/multiz))
	budget.use_level_commit = rd_can_commit_planet() && (rd_native_ground || rd_build?.committed_areas || checked_dm_stack || budget.require_checked_release)
	budget.recipe_headroom = footprint?.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET || rd_authored_recipe_ground || istype(rd_build, /datum/rd_planet_plan/authored)
	if(budget.recipe_headroom && SSovermap.worldgen_owner == src && !rd_build_cancelled)
		budget.recipe_ticket = SSovermap.worldgen_active_ticket
	budget.uninstalled_stack_layers = rd_build?.uninstalled_stack_layers
	remove_mapzone(throttled = budget)
	qdel(budget)

/datum/rd_planet_plan/release_budget
	playing_share_limit = RD_PLANET_RELEASE_SHARE

/datum/rd_planet_plan/var/require_checked_release = FALSE

/datum/rd_planet_plan/whole_release
	parent_type = /datum/rd_planet_plan/release_budget
	use_spare_tick = TRUE

#ifdef RUSTDREAM_BENCH
/datum/map_footprint/var/turf/rd_first_vent_tile

/// Inspect both indices independently: a replaced turf can no longer identify its old listeners.
/turf/proc/rd_trace_vent_signal(stage)
	var/datum/element/give_turf_traits/element = SSdcs.GetElement(list(/datum/element/give_turf_traits, string_list(list(TRAIT_NO_TERRAFORM))), FALSE)
	var/list/procs = element?._signal_procs?[src]
	var/reverse = _listen_lookup?[COMSIG_TURF_CHANGE]
	var/list/listeners = list()
	if(reverse)
		for(var/datum/listener as anything in (islist(reverse) ? reverse : list(reverse)))
			listeners += "[listener.type] [REF(listener)]"
	var/list/occupants = list()
	for(var/obj/structure/ore_vent/vent in src)
		occupants += "[vent.type] [REF(vent)]"
	var/list/sample = list(
		"stage" = stage, "x" = x, "y" = y, "z" = z, "turf" = "[type]",
		"element" = "[/datum/element/give_turf_traits]", "element_ref" = element ? REF(element) : null,
		"forward" = procs, "reverse" = listeners, "target_signals" = _listen_lookup,
		"sources" = element?.trait_sources?[src], "occupants" = occupants,
	)
	WRITE_LOG(GLOB.worldgen_log, "RD_VENT_SIGNAL [json_encode(sample)]")

/datum/rd_planet_plan/var/release_wait_ms = 0

/datum/rd_planet_plan/release_budget/yield_budget(reserve_ms = 0, next_tick = FALSE)
	var/start = rustg_time_milliseconds("bench_build")
	. = ..()
	release_wait_ms += rustg_time_milliseconds("bench_build") - start
#endif

/datum/rd_planet_plan/var/release_bands = FALSE
/datum/rd_planet_plan/var/release_fallback_reason

/// Save the innermost refusal. The caller logs it once when it starts the sweep.
/datum/rd_planet_plan/proc/decline_release(reason)
	release_fallback_reason ||= reason
	return FALSE

/datum/space_level/proc/rd_release_planet(datum/map_footprint/site, whole_level, datum/rd_planet_plan/budget)
	var/list/rects = list(list(site.low_x, site.low_y, site.high_x, site.high_y))
#ifdef RUSTDREAM_BENCH
	site.rd_first_vent_tile?.rd_trace_vent_signal("release_start")
#endif
	budget.release_bands = FALSE
	if(site.is_exclusive_planet() && site.is_whole_level())
		// A whole-plane cursor expires native topology and avoids waking neighboring legacy strips.
		budget.release_bands = budget.can_use_level_bands(site)
		if(!budget.release_bands)
			rects = list()
			for(var/y = site.low_y; y <= site.high_y; y += 32)
				rects += list(list(site.low_x, y, site.high_x, min(site.high_y, y + 31)))
	else if(whole_level)
		if(can_sweep_by_slot(site))
			rects += cordon_strips
		else
			rects = list(list(1, 1, world.maxx, world.maxy))
	var/area/reset_area = GLOB.areas_by_type[world.area]
	var/list/vacated = list()
	var/list/air_regions = list()
	for(var/list/rect as anything in rects)
		air_regions += list(list(src, rect))
	budget.begin_release_air(air_regions)
	for(var/list/rect as anything in rects)
		if(!rd_release_rect(rect, reset_area, vacated, budget))
			budget.finish_release_air()
			// Reconcile successful strips before handing the live plane to the normal sweep.
			for(var/area/region as anything in vacated)
				region.rd_refresh_turfs(z_value)
			reap_emptied_areas(vacated - reset_area)
			return FALSE
		budget.check_budget()
	budget.finish_release_air()
	// Floor and wall refs follow their coordinate across a raw replacement.
	// Match the legacy teardown's register cleanup, including older map state.
	var/list/stale_station_turfs = list()
	var/checked = 0
	for(var/turf/registered as anything in GLOB.station_turfs.Copy())
		if(registered && registered.z == z_value && (whole_level || site.contains_turf(registered)))
			stale_station_turfs += registered
		if(!(++checked % 64))
			budget.check_budget()
	if(length(stale_station_turfs))
		GLOB.station_turfs -= stale_station_turfs
	for(var/area/region as anything in vacated)
		budget.check_budget()
		region.rd_refresh_turfs(z_value)
	reap_emptied_areas(vacated - reset_area)
	if(whole_level)
		if(site.is_exclusive_planet() && site.is_whole_level() && !rd_check_released_plane(reset_area, budget))
			return FALSE
		cordon_placed = FALSE
		cordon_breached = FALSE
		cordon_strips = null
	else
		for(var/turf/border as anything in map_boundary_ring(site.low_x, site.low_y, site.high_x, site.high_y, z_value))
			// A standing cordon is airless. The bridge already unlinks the old
			// endpoint on both sides of the rectangle. Leave intact walls alone.
			if(istype(border, /turf/cordon))
				continue
			border.air_update_turf(TRUE, TRUE)
			budget.check_budget()
#ifdef RUSTDREAM_BENCH
	site.rd_first_vent_tile?.rd_trace_vent_signal("release_end")
#endif
	return TRUE

/datum/space_level/proc/rd_release_rect(list/rect, area/reset_area, list/vacated, datum/rd_planet_plan/budget)
	var/x1 = rect[1]
	var/y1 = rect[2]
	var/w = rect[3] - x1 + 1
	var/h = rect[4] - y1 + 1
	var/banded = budget.release_bands && w == world.maxx && (w > 1 || h > 1)
#ifdef RUSTDREAM_BENCH
	var/start_ms = rustg_time_milliseconds("bench_build")
	var/start_wait = budget.release_wait_ms
	var/contents_end_ms
	var/contents_wait_ms
	var/touched_end_ms
	var/touched_wait_ms
	var/movable_count
	var/touched_count
#endif
	// A keyed body may be in a locker and absent from the direct-contents snapshot.
	for(var/mob/living/body in GLOB.mob_living_list.Copy())
		var/turf/where = body.key ? get_turf(body) : null
		if(where?.z == z_value && ISINRANGE(where.x, x1, rect[3]) && ISINRANGE(where.y, y1, rect[4]))
			body.ghostize(can_reenter_corpse = FALSE)
			body.key = null
	var/list/observers = list()
	var/turf/holding_turf
	var/list/shafts = list()
	var/list/receipt
	var/list/members = RD_CALL("rd_region_contents")(z_value, x1, y1, w, h)
#ifdef RUSTDREAM_BENCH
	movable_count = length(members)
#endif
	// Destroy can drop salvage onto the floor or refuse a qdel. Recheck
	// membership on every pass and fall back if live contents persist.
	for(var/pass in 1 to 4)
		for(var/i in 1 to length(members))
			budget.check_budget()
			var/atom/movable/member = members[i]
			members[i] = null // Destroyed contents should be collectible as soon as their callbacks finish.
			var/turf/tile = member?.loc
			if(!isturf(tile) || tile.z != z_value || !ISINRANGE(tile.x, x1, rect[3]) || !ISINRANGE(tile.y, y1, rect[4]))
				continue
			if(rd_is_nonphysical_occupant(member) || QDELETED(member))
				continue
			if(istype(member, /obj/machinery/duct))
				var/obj/machinery/duct/duct = member
				duct.drop_on_wrench = null
#ifdef RUSTDREAM_BENCH
			var/trace_vent = FALSE
			if(istype(member, /obj/structure/ore_vent))
				var/datum/map_footprint/site = map_footprint_containing_turf(tile)
				trace_vent = site?.rd_first_vent_tile == tile
#endif
			qdel(member)
#ifdef RUSTDREAM_BENCH
			if(trace_vent)
				tile.rd_trace_vent_signal("after_qdel")
#endif
			if(!rd_finish_interrupted_qdel(member, tile))
				return budget.decline_release("Interrupted deletion at ([tile.x],[tile.y],[z_value])")
		members = RD_CALL("rd_region_contents")(z_value, x1, y1, w, h)
		var/live = FALSE
		for(var/atom/movable/member as anything in members)
			if(!rd_is_nonphysical_occupant(member))
				live = TRUE
				break
		if(!live)
			break
		if(pass == 4)
			return budget.decline_release("live contents after four deletion passes at ([x1],[y1],[z_value])")
	// Sparse fields own DM-side registrations. The engine retires pure
	// columns and image-to-image air lists when it replaces the rectangle.
#ifdef RUSTDREAM_BENCH
	contents_end_ms = rustg_time_milliseconds("bench_build")
	contents_wait_ms = budget.release_wait_ms - start_wait
#endif
	var/list/touched = RD_CALL("rd_region_touched")(z_value, x1, y1, w, h, TRUE)
#ifdef RUSTDREAM_BENCH
	touched_count = length(touched)
#endif
	var/anonymous_release = SSlighting.rd_renderer_owned && istype(budget, /datum/rd_planet_plan/whole_release)
	var/checked = 0
	for(var/turf/tile as anything in touched)
		// Most sparse tiles only have ordinary terrain fields. Amortize
		// the clock read but check before the unbounded component callbacks.
		if(!(++checked % 16) || tile._datum_components)
			budget.check_budget()
		if(isopenspaceturf(tile))
			var/turf/below = GET_TURF_BELOW(tile)
			if(below)
				shafts[tile] = below
			tile.UnregisterSignal(tile, COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON)
		// An exclusive release retires unobserved masks as it resets their coordinates.
		var/datum/lighting_object/holder = anonymous_release ? RD_CALL("rd_light_dm_holder")(tile) : tile.lighting_object
		// The exclusive plane lease includes every same-z ambient neighbor. Their own
		// strips retire those receivers and emitters. Outside this lease Destroy wakes them.
		if(holder && SSlighting.rd_native && istype(budget, /datum/rd_planet_plan/whole_release))
			holder.rd_releasing_plane = TRUE
		var/dm_lighting = tile.lighting_corner_NE || tile.lighting_corner_SE || tile.lighting_corner_SW || tile.lighting_corner_NW || tile.light
		if(dm_lighting || tile.rd_light_registered)
			if(anonymous_release && !holder && !dm_lighting)
				tile.rd_remove_light()
			else
				tile.scrub_lighting_for_teardown()
		else if(holder)
			qdel(holder, force = TRUE)
		if(holder && !QDELETED(holder))
			holder.rd_releasing_plane = FALSE
			return budget.decline_release("lighting object refused deletion at ([tile.x],[tile.y],[z_value])")
		if(tile._datum_components || tile._listen_lookup || HAS_TRAIT(tile, TURF_Z_TRANSPARENT_TRAIT))
			tile.scrub_datum_state_for_raw_swap()
		if(tile._listen_lookup || length(tile._signal_procs))
			tile._clear_signal_refs(releasing_coordinate = TRUE)
		var/turf/open/open = tile
		if(isopenturf(open) && (open.excited || open.excited_group))
			SSair.remove_from_active(open)
		if(isspaceturf(tile) && tile.light_on)
			GLOB.starlight -= tile
	// Revalidate after the last yield. Keep dead mobs and their coordinates
	// across the atomic release, which requires a vacant rectangle.
	if(banded)
		// A peer may be finishing its install. Wait before the final live snapshot.
		while(TRUE)
			if(Master.rd_band_blocked(z_value, x1, y1, rect[3], rect[4]))
				if(Master.rd_service_owner == budget)
					Master.rd_end_service()
				sleep(world.tick_lag)
				if(!budget.build_owner_valid())
					return budget.decline_release("Lost release claim")
				continue
			if(!budget.check_budget(2))
				return budget.decline_release("Lost release claim")
			if(!Master.rd_band_blocked(z_value, x1, y1, rect[3], rect[4]))
				break
		if(Master.rd_unclosed_band)
			return budget.decline_release("unclosed native band [Master.rd_unclosed_band]")
	else if(w * h >= MAP_SLOT_SIDE * MAP_SLOT_SIDE)
		budget.check_budget(RD_PLANET_NATIVE_RESERVE_MS)
	members = RD_CALL("rd_region_contents")(z_value, x1, y1, w, h)
	if(!islist(members))
		return budget.decline_release("Missing final contents census")
	for(var/atom/movable/member as anything in members)
		if(!rd_is_nonphysical_occupant(member))
			return budget.decline_release("[member.type] arrived before publication at ([member.x],[member.y],[z_value])")
	for(var/atom/movable/occupant as anything in members)
		// Movement callbacks (including client z registration) need a real
		// destination. Park on the same level when the rectangle permits.
		if(!holding_turf)
			holding_turf = rd_release_holding_turf(rect)
			if(!holding_turf)
				return budget.decline_release("no holding turf for observers")
		observers[occupant] = occupant.loc
		if(!rd_move_nonphysical_occupant(occupant, holding_turf, restoring = FALSE))
			rd_restore_nonphysical_occupants(observers, holding_turf)
			return budget.decline_release("Observer refused evacuation")
	rd_scrub_release_air(rect)
#ifdef RUSTDREAM_BENCH
	touched_end_ms = rustg_time_milliseconds("bench_build")
	touched_wait_ms = budget.release_wait_ms - start_wait - contents_wait_ms
#endif
	if(banded)
		receipt = rd_release_bands(rect, reset_area, vacated, budget)
	else
		try
			receipt = RD_CALL("rd_level_release")(z_value, x1, y1, w, h, /turf/open/space/basic, reset_area)
		catch(var/exception/error)
			budget.decline_release(error.desc)
	if(receipt || banded)
		// Even a cancelled release can already have reset the rows containing a shaft.
		rd_unlink_released_shafts(shafts)
	rd_restore_nonphysical_occupants(observers, holding_turf)
	if(!receipt)
		return budget.decline_release("native release returned no receipt at ([x1],[y1],[z_value])")
	vacated |= receipt["previous_areas"]
	vacated |= reset_area
#ifdef RUSTDREAM_BENCH
	if(istype(budget, /datum/rd_planet_plan/whole_release))
		WRITE_LOG(GLOB.worldgen_log, "RD_RELEASE_PHASES z=[z_value] movables=[movable_count] touched=[touched_count] contents_ms=[contents_end_ms - start_ms] contents_wait_ms=[contents_wait_ms] touched_ms=[touched_end_ms - contents_end_ms] touched_wait_ms=[touched_wait_ms] band_ms=[rustg_time_milliseconds("bench_build") - touched_end_ms] budget_wait_ms=[budget.release_wait_ms - start_wait]")
	if(SSrustdream_bench?.mode == "shared_unload")
		SSrustdream_bench.shared_native_tiles += receipt["tiles"]
	WRITE_LOG(GLOB.worldgen_log, "RD_LEVEL_RELEASE z=[z_value] x=[x1] y=[y1] tiles=[receipt["tiles"]] ms=[receipt["ms"]] freed_bytes=[receipt["freed_bytes"]]")
#endif
	return TRUE

/// qdel normally clears the in-progress marker or queues the object. A destructor
/// which left it set cannot be retried. Preserve its remaining children first.
/proc/rd_finish_interrupted_qdel(atom/movable/member, turf/tile)
	if(!member || member.gc_destroyed != GC_CURRENTLY_BEING_QDELETED)
		return TRUE
	if(member.loc && member.loc != tile)
		return FALSE
	for(var/atom/movable/child as anything in member.contents.Copy())
		child.forceMove(tile)
		if(child?.loc == member)
			return FALSE
	SSgarbage.Queue(member, GC_QUEUE_HARDDELETE)
	if(member.loc)
		member.moveToNullspace()
	return TRUE

/// The caller has emptied and checked this strip and owns the exclusive level lease.
/// A write or arrival on a still-pending row excludes that coordinate from the native
/// receipt. Feed skipped tiles through the normal live-content and registration guards.
/datum/space_level/proc/rd_release_bands(list/rect, area/reset_area, list/vacated, datum/rd_planet_plan/budget)
	var/height = rect[4] - rect[2] + 1
	var/handle = RD_CALL("rd_level_release_begin")(z_value, rect[1], rect[2], world.maxx, height, /turf/open/space/basic, reset_area)
	if(!handle)
		budget.decline_release("native release cursor was refused")
		return null
	Master.rd_register_band(handle, z_value, rect[1], rect[2], rect[1] + world.maxx - 1, rect[4])
	var/list/conflicts = list()
	var/list/receipt
#ifdef RUSTDREAM_BENCH
	var/bands = 0
	var/max_band_ms = 0
	var/start_tick = world.time
#endif
	try
		while(TRUE)
#ifdef RUSTDREAM_BENCH
			var/start = TICK_USAGE_REAL
#endif
			var/list/step = RD_CALL("rd_level_band")(handle, world.maxy, 2000)
#ifdef RUSTDREAM_BENCH
			max_band_ms = max(max_band_ms, (TICK_USAGE_REAL - start) * world.tick_lag)
			bands++
#endif
			conflicts += step["conflicts"]
			if(step["done"])
				break
			budget.check_budget(2)
		receipt = RD_CALL("rd_level_finish")(handle)
	catch(var/exception/error)
		try
			RD_CALL("rd_level_cancel")(handle)
		catch(var/exception/cancel_error)
			Master.rd_unclosed_band = handle
			var/turf/origin = locate(1, 1, z_value)
			var/datum/map_footprint/layer = map_footprint_containing_turf(origin)
			var/datum/map_footprint/root = layer?.get_stack_root()
			if(root)
				root.rd_failed_at = origin
				root.rd_unclosed_band_z = z_value
			log_mapping("Unclosed release band [handle] on z[z_value]: [cancel_error.desc]")
		Master.rd_unregister_band(handle)
		// A cancelled release keeps its completed rows. Repair their old area indices
		// before the caller hands the remaining coordinates to the legacy sweep.
		vacated |= SSmapping.areas_in_z["[z_value]"] || list()
		vacated |= reset_area
		budget.decline_release(error.desc)
		return null
	Master.rd_unregister_band(handle)
	vacated |= receipt["previous_areas"]
	vacated |= reset_area
	if(receipt["tiles"] + length(conflicts) != world.maxx * height)
		budget.decline_release("incomplete band receipt: [receipt["tiles"]] released and [length(conflicts)] conflicts")
		return null
#ifdef RUSTDREAM_BENCH
	WRITE_LOG(GLOB.worldgen_log, "RD_LEVEL_BANDS op=release z=[z_value] calls=[bands] max_ms=[max_band_ms] ticks=[1 + (world.time - start_tick) / world.tick_lag] conflicts=[length(conflicts)]")
#endif
	for(var/turf/tile as anything in conflicts)
		budget.check_budget()
		if(!rd_release_rect(list(tile.x, tile.y, tile.x, tile.y), reset_area, vacated, budget))
			return null
	return receipt

/// Ordinary activity on a completed row can leave a handful of new cells in an otherwise empty
/// plane. Repair their row spans under the same lease, then take a fresh atomic census. Keep
/// the ordinary sweep for a veto or a plane that continues to change during the repair.
/datum/space_level/proc/rd_check_released_plane(area/reset_area, datum/rd_planet_plan/budget)
	for(var/pass in 1 to 3)
		budget.check_budget(RD_PLANET_NATIVE_RESERVE_MS)
		var/list/changed = RD_CALL("rd_region_touched")(z_value, 1, 1, world.maxx, world.maxy)
		var/check_areas = RD_CALL("rd_area_turf_count")(reset_area, z_value) != world.maxx * world.maxy
		for(var/turf/tile as anything in block(1, 1, z_value, world.maxx, world.maxy, z_value))
			if(tile.type != /turf/open/space/basic || (check_areas && tile.loc != reset_area))
				changed += tile
		for(var/atom/movable/member as anything in RD_CALL("rd_region_contents")(z_value, 1, 1, world.maxx, world.maxy))
			if(!rd_is_nonphysical_occupant(member))
				changed += member.loc
		if(!length(changed))
			return check_areas ? budget.decline_release("reset area count disagrees with empty census") : TRUE
		if(pass == 3)
			return budget.decline_release("[length(changed)] changed entries after two reconciliation passes")
		var/list/rows = new /list(world.maxy)
		for(var/turf/tile as anything in changed)
			var/list/row = rows[tile.y]
			if(row)
				row[1] = min(row[1], tile.x)
				row[3] = max(row[3], tile.x)
			else
				rows[tile.y] = list(tile.x, tile.y, tile.x, tile.y)
		var/list/vacated = list()
		var/ok = TRUE
		for(var/list/rect as anything in rows)
			if(!rect)
				continue
			budget.check_budget()
			if(!rd_release_rect(rect, reset_area, vacated, budget))
				ok = FALSE
				break
		for(var/area/region as anything in vacated)
			region.rd_refresh_turfs(z_value)
		reap_emptied_areas(vacated - reset_area)
		if(!ok)
			return FALSE

/// Pick a real coordinate outside the atomic replacement. Full-plane resets
/// can use the overmap. If the world is just one plane, use the ordinary sweep.
/datum/space_level/proc/rd_release_holding_turf(list/rect)
	if(rect[1] > 1)
		return locate(rect[1] - 1, rect[2], z_value)
	if(rect[2] > 1)
		return locate(rect[1], rect[2] - 1, z_value)
	if(rect[3] < world.maxx)
		return locate(rect[3] + 1, rect[2], z_value)
	if(rect[4] < world.maxy)
		return locate(rect[1], rect[4] + 1, z_value)
	if(world.maxz > 1)
		return locate(1, 1, z_value == 1 ? 2 : 1)

/// SSair may reactivate a pressurized ruin while the touched-turf pass yields. Remove
/// every remaining queued reference in O(N) using in-place swap-with-last and budget yields
/// so unloading never triggers an O(N^2) Timer or planet_ms tick spike.
/datum/space_level/proc/rd_scrub_release_air(list/rect, datum/rd_planet_plan/budget = null)
	if(!SSair.initialized)
		return
	var/x1 = rect[1]
	var/y1 = rect[2]
	var/x2 = rect[3]
	var/y2 = rect[4]
	var/steps = 0

	// 1. In-place O(1) swap-removal over SSair.active_turfs (order-independent).
	var/list/active = SSair.active_turfs
	var/idx = length(active)
	while(idx >= 1)
		var/n = length(active)
		if(idx > n)
			idx = n
			if(idx < 1)
				break
		var/turf/open/active_tile = active[idx]
		if(active_tile && active_tile.z == z_value && ISINRANGE(active_tile.x, x1, x2) && ISINRANGE(active_tile.y, y1, y2))
			if(idx < n)
				active[idx] = active[n]
			active.len = n - 1
			#ifdef VISUALIZE_ACTIVE_TURFS
			active_tile.remove_atom_colour(TEMPORARY_COLOUR_PRIORITY, COLOR_VIBRANT_LIME)
			#endif
			if(istype(active_tile))
				active_tile.excited = FALSE
		idx--
		if(!(++steps % 512) && budget)
			budget.check_budget()

	// Also scrub SSair.currentrun if SSair is mid-pass over active_turfs.
	if(SSair.currentpart == SSAIR_ACTIVETURFS && length(SSair.currentrun))
		var/list/crun = SSair.currentrun
		idx = length(crun)
		while(idx >= 1)
			if(SSair.currentpart != SSAIR_ACTIVETURFS || SSair.currentrun != crun)
				break
			var/n = length(crun)
			if(idx > n)
				idx = n
				if(idx < 1)
					break
			var/turf/open/run_tile = crun[idx]
			if(isturf(run_tile) && run_tile.z == z_value && ISINRANGE(run_tile.x, x1, x2) && ISINRANGE(run_tile.y, y1, y2))
				if(idx < n)
					crun[idx] = crun[n]
				crun.len = n - 1
			idx--
			if(!(++steps % 512) && budget)
				budget.check_budget()

	// 2. In-place O(1) swap-removal over SSair.excited_groups (avoids O(N^2) excited_groups -= group).
	var/list/groups = SSair.excited_groups
	var/list/removed_groups
	idx = length(groups)
	while(idx >= 1)
		var/n = length(groups)
		if(idx > n)
			idx = n
			if(idx < 1)
				break
		var/datum/excited_group/group = groups[idx]
		var/hit = FALSE
		if(group)
			for(var/turf/open/member_turf as anything in group.turf_list)
				if(member_turf && member_turf.z == z_value && ISINRANGE(member_turf.x, x1, x2) && ISINRANGE(member_turf.y, y1, y2))
					hit = TRUE
					break
		if(hit)
			if(idx < n)
				groups[idx] = groups[n]
			groups.len = n - 1
			if(group.display_id)
				group.hide_turfs()
			for(var/turf/open/current_turf as anything in group.turf_list)
				current_turf.excited_group = null
			group.turf_list.Cut()
			LAZYSET(removed_groups, group, TRUE)
		idx--
		if(!(++steps % 64) && budget)
			budget.check_budget()

	if(length(removed_groups) && SSair.currentpart == SSAIR_EXCITEDGROUPS && length(SSair.currentrun))
		var/list/grun = SSair.currentrun
		idx = length(grun)
		while(idx >= 1)
			var/n = length(grun)
			if(idx > n)
				idx = n
				if(idx < 1)
					break
			if(removed_groups[grun[idx]])
				if(idx < n)
					grun[idx] = grun[n]
				grun.len = n - 1
			idx--

	// 3. O(N) associative filter for SSair.adjacent_rebuild (preserves queue order and goal values).
	if(length(SSair.adjacent_rebuild))
		var/list/old_rebuild = SSair.adjacent_rebuild
		var/list/kept_rebuild = list()
		var/dropped = FALSE
		for(var/turf/rebuild_tile as anything in old_rebuild)
			if(rebuild_tile && rebuild_tile.z == z_value && ISINRANGE(rebuild_tile.x, x1, x2) && ISINRANGE(rebuild_tile.y, y1, y2))
				dropped = TRUE
			else
				kept_rebuild[rebuild_tile] = old_rebuild[rebuild_tile]
			if(!(++steps % 256) && budget)
				budget.check_budget()
				if(SSair.adjacent_rebuild != old_rebuild)
					break
		if(dropped && SSair.adjacent_rebuild == old_rebuild)
			SSair.adjacent_rebuild = kept_rebuild
	for(var/turf/open/hp_tile as anything in SSair.high_pressure_delta.Copy())
		if(hp_tile && hp_tile.z == z_value && ISINRANGE(hp_tile.x, x1, rect[3]) && ISINRANGE(hp_tile.y, y1, rect[4]))
			SSair.high_pressure_delta -= hp_tile
			if(SSair.currentpart == SSAIR_HIGHPRESSURE)
				SSair.currentrun -= hp_tile
		if(!(++steps % 256) && budget)
			budget.check_budget()
	for(var/turf/sc_tile as anything in SSair.active_super_conductivity.Copy())
		if(sc_tile && sc_tile.z == z_value && ISINRANGE(sc_tile.x, x1, rect[3]) && ISINRANGE(sc_tile.y, y1, rect[4]))
			SSair.active_super_conductivity -= sc_tile
			if(SSair.currentpart == SSAIR_SUPERCONDUCTIVITY)
				SSair.currentrun -= sc_tile
		if(!(++steps % 256) && budget)
			budget.check_budget()
	for(var/obj/machinery/atmospherics/remake as anything in SSair.rebuild_queue.Copy())
		var/turf/where = remake ? get_turf(remake) : null
		if(where && where.z == z_value && ISINRANGE(where.x, x1, rect[3]) && ISINRANGE(where.y, y1, rect[4]))
			remake.rebuilding = FALSE
			SSair.rebuild_queue -= remake
		if(!(++steps % 256) && budget)
			budget.check_budget()

/// The v2 bridge unlinks horizontal boundary air. Until the next depth is released,
/// the floor below each shaft still exists and must forget its former upstairs neighbour.
/datum/space_level/proc/rd_unlink_released_shafts(list/shafts)
	for(var/turf/opening as anything in shafts)
		if(opening.type != /turf/open/space/basic)
			continue
		var/turf/below = shafts[opening]
		LAZYREMOVE(below.atmos_adjacent_turfs, opening)
