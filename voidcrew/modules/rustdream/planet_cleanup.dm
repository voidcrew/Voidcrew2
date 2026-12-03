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

/// The incoming registration index also covers owners on other z levels. Warm its
/// first census and amortize changes during normal play. Each call is a bounded slice.
SUBSYSTEM_DEF(rd_cleanup)
	name = "Planet cleanup index"
	flags = SS_BACKGROUND
	wait = 1
	init_stage = INITSTAGE_MAX
	dependencies = list(/datum/controller/subsystem/rd_planet_tiles)

/datum/controller/subsystem/rd_cleanup/Initialize()
	can_fire = rd_can_commit_planet() && rd_has("level_cleanup")
	return SS_INIT_SUCCESS

/datum/controller/subsystem/rd_cleanup/fire()
	if(!rd_can_commit_planet() || !rd_has("level_cleanup"))
		return
	// At most three two-millisecond slices; stop as soon as the journal drains.
	for(var/slice in 1 to 3)
		if(RD_CALL("rd_cleanup_sync")() || MC_TICK_CHECK)
			break

/datum/map_footprint/var/rd_cleanup_pending = FALSE
/datum/rd_planet_plan/var/cleanup_deadline

/datum/rd_planet_plan/proc/wait_cleanup_index()
	if(world.time >= cleanup_deadline)
		throw EXCEPTION("Cleanup index or band did not become ready before the lease deadline")
	yield_budget(2)


/// One checked handle at a time. The list of rectangles is frozen under the slot
/// lease. On a shared z only the departing footprint is eligible.
/datum/rd_planet_plan/proc/release_checked_stack(datum/map_zone/zone, datum/map_footprint/root, whole_level)
	cleanup_deadline = world.time + 4 MINUTES
	var/list/regions = list()
	var/area/reset = GLOB.areas_by_type[world.area]
	var/list/observers = list()
	var/turf/holding
	var/list/levels = root.get_stack_z_values()
	for(var/depth in 1 to length(zone.z_levels))
		var/datum/space_level/level = zone.z_levels[depth]
		var/datum/map_footprint/layer = root.footprint_for_depth(depth)
		if(!layer || layer.level != level)
			throw EXCEPTION("Missing release footprint on z[level.z_value]")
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
	// Do not park a nested observer on another level which this stack is retiring.
	for(var/z in 1 to world.maxz)
		if(!(z in levels))
			holding = locate(1, 1, z)
			break
	try
		for(var/list/region as anything in regions)
			var/datum/space_level/level = region[1]
			var/list/rect = region[2]
#ifdef RUSTDREAM_BENCH
			var/start = rustg_time_milliseconds("bench_build")
			WRITE_LOG(GLOB.worldgen_log, "RD_CLEANUP_BEGIN z=[level.z_value] rect=[json_encode(rect)]")
#endif
			level.rd_prepare_checked(rect, src, holding, observers)
#ifdef RUSTDREAM_BENCH
			WRITE_LOG(GLOB.worldgen_log, "RD_CLEANUP_PREPARED z=[level.z_value] ms=[rustg_time_milliseconds("bench_build") - start]")
#endif
			level.rd_scrub_release_air(rect)
			level.rd_certify_region(rect, src, reset, holding, observers)
		for(var/datum/space_level/level as anything in zone.z_levels)
			var/datum/map_footprint/layer = root.footprint_for_z(level.z_value)
			if(layer in uninstalled_stack_layers)
				continue
			var/list/stale = list()
			for(var/turf/registered as anything in GLOB.station_turfs)
				if(registered?.z == level.z_value && (whole_level || layer.contains_turf(registered)))
					stale += registered
			GLOB.station_turfs -= stale
			if(whole_level)
				level.cordon_placed = FALSE
				level.cordon_breached = FALSE
				level.cordon_strips = null
			else
				for(var/turf/border as anything in map_boundary_ring(layer.low_x, layer.low_y, layer.high_x, layer.high_y, level.z_value))
					if(!istype(border, /turf/cordon))
						border.air_update_turf(TRUE, TRUE)
		// A later depth's Destroy, air repair or a yield can dirty an earlier receipt.
		// Re-certify the reset substrate in one DM turn with no intervening callbacks.
		// The v1 API has no read-only multi-rectangle seal.
		for(var/attempt in 1 to 3)
			while(Master.rd_band_handle || !RD_CALL("rd_cleanup_sync")())
				wait_cleanup_index()
			var/complete = TRUE
			for(var/list/region as anything in regions)
				var/datum/space_level/level = region[1]
				var/list/rect = region[2]
				var/list/vacated = list()
				var/list/cert
				try
					cert = level.rd_checked_bands(rect, src, reset, vacated, atomic = TRUE)
				catch(var/exception/error)
					if(Master.rd_unclosed_band || !findtext(error.desc, "contains a movable"))
						level.rd_repair_release_areas(vacated, reset)
						throw error
				if(!cert || !cert["clean"] || length(vacated - reset))
					level.rd_repair_release_areas(vacated, reset)
					level.rd_prepare_checked(rect, src, holding, observers)
					level.rd_certify_region(rect, src, reset, holding, observers)
					complete = FALSE
					break
			if(complete)
#ifdef RUSTDREAM_BENCH
				WRITE_LOG(GLOB.worldgen_log, "RD_STACK_CERTIFICATE regions=[length(regions)] clean=1")
#endif
				break
			if(attempt == 3)
				throw EXCEPTION("Stack changed during final publication")
	catch(var/exception/error)
		rd_return_observers(observers, holding, root)
		throw error
	// Restore observers after the caller has returned the certified slot. Never move
	// a ghost back over a freshly claimed site or after it moved away independently.
	if(length(observers))
		addtimer(CALLBACK(GLOBAL_PROC, GLOBAL_PROC_REF(rd_return_observers), observers, holding), 0)

/proc/rd_return_observers(list/observers, turf/holding, datum/map_footprint/retained)
	for(var/mob/dead/ghost as anything in observers)
		var/turf/destination = observers[ghost]
		if(!QDELETED(ghost) && ghost.loc == holding && destination && (!map_footprint_containing_turf(destination) || retained?.contains_turf(destination)))
			ghost.forceMove(destination)

/datum/space_level/proc/rd_prepare_checked(list/rect, datum/rd_planet_plan/budget, turf/holding, list/observers, inspect_registrations = FALSE)
	// Query a row at a time. Discard the unconsumed suffix after a yield or a
	// replacement. Only the bridge knows whether a saved turf generation is current.
	for(var/y in rect[2] to rect[4])
		var/x = rect[1]
		while(x <= rect[3])
			budget.check_budget(2)
			var/end_x = min(x + 63, rect[3])
			var/list/page = RD_CALL("rd_region_obligations")(z_value, x, y, end_x - x + 1, 1)
			if(!page["ready"])
				budget.wait_cleanup_index()
				continue
			if(inspect_registrations && page["registration_count"])
				var/list/targets = list()
				// Pages count registrations, not tiles. Narrow to individual targets
				// if the first page was truncated, including registrations 65 onward.
				if(page["registration_count"] > length(page["registrations"]))
					for(var/list/candidate as anything in page["rows"])
						targets |= candidate[1]
				else
					for(var/list/reg as anything in page["registrations"])
						targets |= reg[1]
				for(var/turf/target as anything in targets)
					budget.check_budget()
					rd_reconcile_coordinate(target, budget, holding, observers)
				// Requery this span after owner callbacks before touching its other rows.
				rd_prepare_checked(list(x, y, end_x, y), budget, holding, observers)
				x = end_x + 1
				continue
			var/tick = world.time
			var/list/rows = page["rows"]
			x = end_x + 1
			for(var/list/row as anything in rows)
				var/turf/tile = row[1]
				if(world.time != tick)
					x = tile.x
					break
				if(rd_clean_candidate(row, budget, holding, observers))
					// The callbacks may have replaced this tile or one farther along.
					if(row[2] & RD_CLEAN_CONTENTS)
						rd_finish_occupied(tile, budget, holding, observers)
					x = tile.x + 1
					break

/datum/space_level/proc/rd_finish_occupied(turf/tile, datum/rd_planet_plan/budget, turf/holding, list/observers)
	for(var/pass in 1 to 4)
		var/list/row = rd_current_cleanup_row(tile, budget)
		if(!row)
			return
		rd_clean_candidate(row, budget, holding, observers)
		if(!(row[2] & RD_CLEAN_CONTENTS) || !length(tile.contents))
			return
	throw EXCEPTION("Live occupant refused cleanup at [tile.x],[tile.y],[tile.z]")

/datum/space_level/proc/rd_current_cleanup_row(turf/tile, datum/rd_planet_plan/budget)
	while(TRUE)
		var/list/page = RD_CALL("rd_region_obligations")(z_value, tile.x, tile.y, 1, 1)
		if(page["ready"])
			return length(page["rows"]) ? page["rows"][1] : null
		budget.wait_cleanup_index()

/datum/space_level/proc/rd_clean_candidate(list/row, datum/rd_planet_plan/budget, turf/holding, list/observers)
	var/turf/tile = row[1]
	var/flags = row[2]
	if(flags != RD_CLEAN_HOLDER)
		row = rd_current_cleanup_row(tile, budget)
		if(!row)
			return FALSE
		flags = row[2]
	if(flags & RD_CLEAN_CONTENTS)
		for(var/atom/movable/member as anything in row[4])
			if(member?.loc != tile)
				continue
			for(var/mob/body in member.get_all_contents_type(/mob))
				if(get_turf(body) != tile)
					continue
				if(istype(body, /mob/living) && body.key)
					body.ghostize(can_reenter_corpse = FALSE)
					body.key = null
				if(istype(body, /mob/dead))
					if(!holding)
						throw EXCEPTION("No observer holding turf outside stack")
					observers[body] = tile
					body.forceMove(holding)
					if(body.loc != holding)
						throw EXCEPTION("Observer refused evacuation")
			if(member?.loc == tile && !QDELETED(member) && !istype(member, /mob/dead))
				if(istype(member, /obj/machinery/duct))
					var/obj/machinery/duct/duct = member
					duct.drop_on_wrench = null
				try
					qdel(member)
				catch(var/exception/error)
					// Match the ordinary release's interrupted-Destroy recovery for a
					// partially initialized stamp. A refusal never takes this branch.
					if(!member)
						continue
					if(member.gc_destroyed != GC_CURRENTLY_BEING_QDELETED || (member.loc && member.loc != tile))
						throw error
					for(var/atom/movable/child as anything in member.contents.Copy())
						child.forceMove(tile)
						if(child?.loc == member)
							throw error
					SSgarbage.Queue(member, GC_QUEUE_HARDDELETE)
					if(member.loc)
						member.moveToNullspace()
		// A destruction can release salvage, ghostize a body, or replace this turf.
		// The caller gets a fresh row for the remaining work before admission.
		return TRUE
	var/datum/lighting_object/holder = (flags & RD_CLEAN_HOLDER) ? tile.lighting_object : null
	if((flags & RD_CLEAN_HOLDER) && holder)
		if(SSlighting.rd_native && istype(budget, /datum/rd_planet_plan/whole_release))
			holder.rd_releasing_plane = TRUE
		qdel(holder, force = TRUE)
		if(!QDELETED(holder))
			holder.rd_releasing_plane = FALSE
			throw EXCEPTION("Lighting holder refused deletion at [tile.x],[tile.y],[z_value]")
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
	// A shaft prototype itself is an obligation. Unknown instance state gets the
	// original subtype's Destroy. Keep live shared lighting and occupants intact.
	if((isopenspaceturf(tile) || (flags & RD_CLEAN_UNKNOWN)) && tile.type != /turf/open/space/basic && !length(tile.contents) && !tile.lighting_object && !tile.light && !length(tile.light_sources))
		if(tile.lighting_corner_NE || tile.lighting_corner_NW || tile.lighting_corner_SE || tile.lighting_corner_SW)
			return FALSE
		// The holder, component and light destructors above can replace a turf,
		// even with the same prototype in the same tick. Require its exact birth.
		var/list/live = rd_current_cleanup_row(tile, budget)
		if(!live || live[3] != row[3] || !(live[2] & (RD_CLEAN_UNKNOWN|RD_CLEAN_SHAFT)) || length(live[4]))
			return TRUE
		tile.changing_turf = TRUE
		qdel(tile)
		if(!QDELETED(tile))
			tile.changing_turf = FALSE
			throw EXCEPTION("Turf refused deletion at [tile.x],[tile.y],[z_value]")
		live = rd_current_cleanup_row(tile, budget)
		if(!live || live[3] != row[3])
			return TRUE
		if(length(live[4]))
			throw EXCEPTION("Occupant arrived during turf Destroy at [tile.x],[tile.y],[z_value]")
		tile.rd_replace_retired_turf()
		return TRUE
	return FALSE

/// An adjacent live cell may share again as soon as DM yields. Remove the
/// processing entry before replacement and repair both sides while still here.
/turf/proc/rd_replace_retired_turf()
	var/turf/open/open = src
	if(isopenturf(open) && (open.excited || open.excited_group))
		SSair.remove_from_active(open)
	var/turf/replacement = new /turf/open/space/basic(src)
	replacement.immediate_calculate_adjacent_turfs()

/datum/space_level/proc/rd_repair_release_areas(list/vacated, area/reset)
	for(var/area/region as anything in vacated)
		region.rd_refresh_turfs(z_value)
	reap_emptied_areas(vacated - reset)

/datum/space_level/proc/rd_certify_region(list/rect, datum/rd_planet_plan/budget, area/reset, turf/holding, list/observers)
	for(var/attempt in 1 to 4)
		var/list/vacated = list()
		var/list/cert
		try
			cert = rd_checked_bands(rect, budget, reset, vacated)
		catch(var/exception/error)
			rd_repair_release_areas(vacated, reset)
			if(attempt == 4 || Master.rd_unclosed_band || !findtext(error.desc, "contains a movable"))
				throw error
			// An arrival or salvage can race the last admission query.
			rd_prepare_checked(rect, budget, holding, observers)
			continue
		rd_repair_release_areas(vacated, reset)
		if(cert["clean"])
#ifdef RUSTDREAM_BENCH
			if(SSrustdream_bench?.mode == "shared_unload")
				SSrustdream_bench.shared_native_tiles += cert["checked"]
#endif
			return
		if(cert["resized"])
			throw EXCEPTION("World resized during release of z[z_value]")
		if(attempt == 4)
			throw EXCEPTION("Unresolved release on z[z_value]: [cert["exception_count"]] exceptions, [cert["registration_count"]] registrations, plane_links=[cert["plane_links"]]")
		// Samples cap at 64. Conflicts and writes behind cover the entire handle.
		// A replacement-only exception still needs another complete checked receipt.
		var/list/dirty = list()
		dirty |= cert["conflicts"]
		dirty |= cert["written_behind"]
		for(var/list/row as anything in cert["exceptions"])
			dirty |= row[1]
		if(length(dirty) > 64 || cert["exception_count"] > length(dirty))
			rd_prepare_checked(rect, budget, holding, observers, inspect_registrations = TRUE)
		else
			for(var/turf/tile as anything in dirty)
				budget.check_budget()
				rd_reconcile_coordinate(tile, budget, holding, observers)
		rd_scrub_release_air(rect)

/datum/space_level/proc/rd_reconcile_coordinate(turf/tile, datum/rd_planet_plan/budget, turf/holding, list/observers)
	var/offset = 0
	var/list/registrations = list()
	while(TRUE)
		var/list/page = RD_CALL("rd_region_obligations")(z_value, tile.x, tile.y, 1, 1, offset)
		if(!page["ready"])
			// Registration order can change during a yield. Restart this one cell.
			budget.wait_cleanup_index()
			offset = 0
			registrations.Cut()
			continue
		registrations += page["registrations"]
		offset += length(page["registrations"])
		if(offset < page["registration_count"])
			continue
		for(var/list/reg as anything in registrations)
			rd_unregister_coordinate(tile, reg[2], reg[3])
		break
	// Detach callbacks can replace the tile. Re-read flags and live occupants.
	rd_prepare_checked(list(tile.x, tile.y, tile.x, tile.y), budget, holding, observers)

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
	var/handle
	while(!handle)
		if(Master.rd_unclosed_band)
			throw EXCEPTION("Native cursor [Master.rd_unclosed_band] still open")
		if(!Master.rd_band_handle)
			handle = RD_CALL("rd_level_release_checked_begin")(z_value, rect[1], rect[2], width, height, /turf/open/space/basic, reset)
		if(!handle)
			if(atomic)
				return null
			budget.wait_cleanup_index()
	Master.rd_band_handle = handle
	var/list/receipt
	try
		var/done = FALSE
		while(!receipt)
			if(!atomic)
				budget.check_budget(2)
			var/list/step
			if(done)
				step = RD_CALL("rd_level_finish")(handle)
			else
				step = RD_CALL("rd_level_band")(handle, height, 2000)
			if(!step["ready"])
				if(atomic)
					RD_CALL("rd_level_cancel")(handle)
					Master.rd_band_handle = 0
					vacated |= SSmapping.areas_in_z["[z_value]"] || list()
					vacated |= reset
					return null
				budget.wait_cleanup_index()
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
		Master.rd_band_handle = 0
		vacated |= SSmapping.areas_in_z["[z_value]"] || list()
		vacated |= reset
		throw error
	Master.rd_band_handle = 0
	vacated |= receipt["previous_areas"]
	vacated |= reset
	var/list/cert = receipt["certificate"]
	if(!islist(cert) || cert["checked"] != width * height || (cert["clean"] && (cert["exception_count"] || cert["registration_count"] || cert["resized"] || cert["plane_links"] || length(cert["written_behind"]) || length(cert["conflicts"]) || receipt["tiles"] != width * height)))
		throw EXCEPTION("Incomplete checked release receipt on z[z_value]")
#ifdef RUSTDREAM_BENCH
	WRITE_LOG(GLOB.worldgen_log, "RD_CERTIFICATE z=[z_value] rect=[json_encode(rect)] checked=[cert["checked"]] clean=[cert["clean"]] exceptions=[cert["exception_count"]] registrations=[cert["registration_count"]] behind=[length(cert["written_behind"])] conflicts=[length(cert["conflicts"])] native_ms=[receipt["ms"]] publication=[atomic]")
	if(!cert["clean"] && length(cert["exceptions"]))
		var/list/example = cert["exceptions"][1]
		var/turf/tile = example[1]
		var/list/fields = list()
		for(var/list/registration as anything in cert["registrations"])
			var/datum/owner = registration[2]
			fields |= "[owner?.type].[registration[3]] qdeling=[owner ? QDELING(owner) : "n/a"]"
		WRITE_LOG(GLOB.worldgen_log, "RD_CERTIFICATE_EXCEPTION at=[tile.x],[tile.y],[tile.z] type=[tile.type] flags=[example[2]] generation=[example[3]] registrations=[json_encode(fields)]")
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
