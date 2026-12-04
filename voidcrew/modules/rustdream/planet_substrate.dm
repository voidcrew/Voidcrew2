/// A corner belongs to four coordinates. Keep its identity through both native
/// swaps so a source on the other side of a slot boundary keeps its contribution.
/datum/rd_planet_plan/var/list/substrate_corners
/datum/rd_planet_plan/var/list/substrate_watches

/// Turf identity follows the coordinate. Keep the exact receiver-side signal
/// table (including dispatch order) paired with the subscribers' _signal_procs.
/// Only toggle it around a synchronous bridge call that creates no movables.
/proc/rd_set_substrate_watches(list/watches, suspended)
	for(var/turf/tile as anything in watches)
		tile._listen_lookup = suspended ? null : watches[tile]

/proc/rd_restore_substrate_corners(list/saved)
	for(var/turf/tile as anything in saved)
		var/list/state = saved[tile]
		tile.adopt_lighting_from_raw_swap(state[1], state[2], state[3], state[4], state[5])
		tile.lighting_corners_initialised = state[6]

/// Non-physical observers and camera eyes are not physically in the world and must
/// neither block native builds nor be destroyed by teardown.
/proc/rd_is_nonphysical_occupant(atom/movable/member)
	return istype(member, /mob/dead) || istype(member, /mob/eye)

/// First physical movable in `members`, or null when every entry is non-physical.
/proc/rd_first_physical_occupant(list/members)
	for(var/atom/movable/member as anything in members)
		if(!rd_is_nonphysical_occupant(member))
			return member
	return null

/// Pick a real holding turf outside `(x1..x2, y1..y2)` on `z_value` and outside any
/// z-level listed in `excluded_z`. Returns null only on a single-level whole-plane rect.
/proc/rd_pick_nonphysical_holding_turf(z_value, x1, y1, x2, y2, list/excluded_z = null)
	var/partial = x1 > 1 || y1 > 1 || x2 < world.maxx || y2 < world.maxy
	if(partial && !(z_value in excluded_z))
		if(x1 > 1)
			return locate(x1 - 1, y1, z_value)
		if(y1 > 1)
			return locate(x1, y1 - 1, z_value)
		if(x2 < world.maxx)
			return locate(x2 + 1, y1, z_value)
		if(y2 < world.maxy)
			return locate(x1, y2 + 1, z_value)
	for(var/z in 1 to world.maxz)
		if(z != z_value && !(z in excluded_z))
			return locate(1, 1, z)
	if(partial)
		if(x1 > 1)
			return locate(x1 - 1, y1, z_value)
		if(y1 > 1)
			return locate(x1, y1 - 1, z_value)
		if(x2 < world.maxx)
			return locate(x2 + 1, y1, z_value)
		if(y2 < world.maxy)
			return locate(x1, y2 + 1, z_value)
	return null

/// Move a non-physical occupant onto `destination` without subtype range vetoes.
/// On restore, refresh camera visibility and parallax for camera eyes.
/proc/rd_move_nonphysical_occupant(atom/movable/occupant, turf/destination, restoring = FALSE)
	if(QDELETED(occupant) || !destination)
		return FALSE
	if(istype(occupant, /mob/eye))
		occupant.abstract_move(destination)
		if(restoring && istype(occupant, /mob/eye/camera))
			var/mob/eye/camera/camera_eye = occupant
			if(camera_eye.use_visibility)
				camera_eye.update_visibility()
			camera_eye.update_parallax_contents()
		return occupant.loc == destination
	occupant.forceMove(destination)
	return occupant.loc == destination

/// Park non-physical occupants inside `(z, x, y, w, h)` onto `holding` (recording their
/// original coordinate turfs in `parked`). Returns TRUE when every non-physical occupant
/// in the rectangle is parked (including when none were present).
/proc/rd_park_nonphysical_occupants(z, x, y, w, h, list/parked, turf/holding)
	var/list/members = RD_CALL("rd_region_contents")(z, x, y, w, h)
	for(var/atom/movable/member as anything in members)
		if(!rd_is_nonphysical_occupant(member))
			continue
		var/turf/origin = member.loc
		if(!isturf(origin))
			continue
		if(!holding)
			return FALSE
		parked[member] = origin
		if(!rd_move_nonphysical_occupant(member, holding, restoring = FALSE))
			return FALSE
	return TRUE

/// Restore parked non-physical occupants that have not moved away or been deleted.
/proc/rd_restore_nonphysical_occupants(list/parked, turf/holding)
	for(var/atom/movable/occupant as anything in parked)
		var/turf/destination = parked[occupant]
		if(!QDELETED(occupant) && occupant.loc == holding && destination)
			rd_move_nonphysical_occupant(occupant, destination, restoring = TRUE)

/// Keep only a refused slot out of the pool. Its presence also stops the last
/// healthy sibling's teardown from treating these foreign turfs as its own.
/datum/map_footprint/var/turf/rd_failed_at
/datum/map_footprint/var/rd_unclosed_band_z = 0
/datum/rd_planet_plan/var/turf/refused_at
/datum/rd_planet_plan/var/refused_reason
/datum/rd_planet_plan/var/refused_detail

/datum/map_footprint/proc/can_retry_stack_claim()
	if(!rd_failed_at || rd_cleanup_pending || rd_unclosed_band_z || owner || rd_first_physical_occupant(rd_failed_at.contents))
		return FALSE
	var/turf/open/space/space = rd_failed_at
	if(!istype(space) || (space.type != /turf/open/space/basic && space.type != /turf/open/space))
		return FALSE
	if(space.loc != GLOB.areas_by_type[world.area] || (space.turf_flags & (NO_RUINS | RESERVATION_TURF | UNUSED_RESERVATION_TURF)))
		return FALSE
	var/datum/map_footprint/layer = footprint_for_z(space.z)
	if(!layer || space.rd_substrate_blocker(layer))
		return FALSE
	for(var/turf/other as anything in space.atmos_adjacent_turfs)
		if(!layer.contains_turf(other))
			return FALSE
	return TRUE

/datum/rd_planet_plan/proc/substrate_refused(datum/map_footprint/layer, turf/tile, reason)
	refused_at = tile
	refused_reason = reason
	refused_detail = "substrate occupied on [layer.describe()] at ([tile.x],[tile.y],[tile.z]): [reason]"
	WRITE_LOG(GLOB.worldgen_log, "RD_SUBSTRATE_REFUSED [layer.describe()] tile=([tile.x],[tile.y],[tile.z]) type=[tile.type] area=[tile.loc?.type] reason=[reason]")
	return FALSE

/// A connect_range on a different coordinate can watch empty space across a
/// cordon. Verify ownership and both halves of each registration. These three
/// signals describe contents changes, none of which occur in an empty raw swap.
/turf/open/space/proc/rd_substrate_listener_blocker(datum/map_footprint/layer)
	var/static/list/location_signals = list(COMSIG_ATOM_ENTERED, COMSIG_ATOM_EXITED, COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON)
	for(var/signal in _listen_lookup)
		var/entry = _listen_lookup[signal]
		if(light && signal == COMSIG_TURF_NO_LONGER_BLOCK_LIGHT && entry == light)
			continue
		var/list/receivers = islist(entry) ? entry : list(entry)
		if(!entry || !length(receivers))
			return "empty listener registration for [signal]"
		for(var/datum/receiver as anything in receivers)
			if(!(signal in location_signals) || QDELETED(receiver))
				return "listener [signal] from [receiver?.type]"
			var/datum/component/connect_range/watch = receiver.GetComponent(/datum/component/connect_range)
			if(QDELETED(watch) || watch.parent != receiver || QDELETED(watch.tracked) || !(src in watch.turfs))
				return "unverified range listener [signal] from [receiver.type]"
			var/turf/origin = get_turf(watch.tracked)
			if(!origin || layer.contains_turf(origin))
				return "local range listener [signal] from [receiver.type]"
			if(!watch.connections[signal] || receiver._signal_procs?[src]?[signal] != watch.connections[signal])
				return "unpaired range listener [signal] from [receiver.type]"
	return null

/turf/open/space/proc/rd_substrate_blocker(datum/map_footprint/layer)
	if(length(_datum_components))
		return "component"
	if(length(_signal_procs) || length(_status_traits) || length(_active_timers))
		return "live datum registration"
	if(light_on || light || rd_light_registered)
		if(!light_on || !(src in GLOB.starlight) || (light && (light.source_atom != src || light.top_atom != src)))
			return "foreign light source"
	if(length(light_sources) && (length(light_sources) != 1 || light_sources[1] != light))
		return "attached light source"
	if(length(_listen_lookup))
		var/listener_blocker = rd_substrate_listener_blocker(layer)
		if(listener_blocker)
			return listener_blocker
	if(lighting_object && lighting_object.affected_turf != src)
		return "foreign lighting object"
	if(length(overlays))
		var/mutable_appearance/stars = GLOB.starlight_overlays[GET_TURF_PLANE_OFFSET(src) + 1]
		for(var/overlay as anything in overlays)
			if(overlay != stars && overlay != stars?.appearance)
				return "foreign overlay"
	if(length(underlays))
		var/mutable_appearance/lighting = lighting_object?.current_underlay
		for(var/underlay as anything in underlays)
			if(underlay != lighting && underlay != lighting?.appearance)
				return "foreign underlay"
	if(excited || excited_group || requires_activation || (air && air != space_gas))
		return "active atmosphere"
	if(destination_z || changing_turf || length(vis_contents) || length(vis_locs))
		return "live turf state"
	return null

/// Confirm that even a damaged footprint cannot reach a neighbour or a shared
/// cordon. A lost claim must abort the build, including the worker row fallback.
/datum/rd_planet_plan/proc/check_substrate_bounds(datum/map_footprint/layer)
	var/list/rect = map_slot_rect(layer.tenant_class, layer.slot_index)
	if(!layer.owner || layer.zone?.slots?[layer.slot_index] != layer.get_stack_root() || layer.zone.tenant_class != layer.tenant_class || layer.low_x < rect[1] || layer.low_y < rect[2] || layer.high_x > rect[3] || layer.high_y > rect[4])
		substrate_refused(layer, locate(layer.low_x, layer.low_y, layer.z_value), "outside claimed slot")
		throw EXCEPTION("Planet substrate is outside its claimed slot")
	for(var/datum/map_footprint/other as anything in layer.level.footprints)
		if(other != layer && other.low_x <= layer.high_x && other.high_x >= layer.low_x && other.low_y <= layer.high_y && other.high_y >= layer.low_y)
			substrate_refused(layer, locate(max(other.low_x, layer.low_x), max(other.low_y, layer.low_y), layer.z_value), "neighbour footprint")
			throw EXCEPTION("Planet substrate overlaps another tenant")
	for(var/list/strip as anything in layer.level.cordon_strips)
		if(strip[1] <= layer.high_x && strip[3] >= layer.low_x && strip[2] <= layer.high_y && strip[4] >= layer.low_y)
			substrate_refused(layer, locate(max(strip[1], layer.low_x), max(strip[2], layer.low_y), layer.z_value), "shared cordon")
			throw EXCEPTION("Planet substrate overlaps the shared cordon")

/// Dense initialized space can need thousands of lighting deregistrations. Check
/// the entire slot first, then retire small bands, checking again after each yield.
/// The final whole-rectangle check catches arrivals on an already prepared band.
/datum/rd_planet_plan/proc/prepare_dense_substrate(datum/map_footprint/layer)
	check_substrate_bounds(layer)
	if(length(RD_CALL("rd_region_touched")(layer.z_value, layer.low_x, layer.low_y, layer.get_width(), layer.get_height(), TRUE)) <= 512)
		return TRUE
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.mode == "live_round")
		SSrustdream_bench.record_admission_census(layer, "before_dense_preparation")
#endif
	for(var/prepare in list(FALSE, TRUE))
		for(var/y = layer.low_y; y <= layer.high_y; y += 4)
			check_budget()
			check_substrate_bounds(layer)
			if(!inspect_substrate(layer, y, min(4, layer.high_y - y + 1), prepare))
				return FALSE
	return TRUE

/// No yield from the final inspection to native publication. The sparse field
/// index omits turf prototypes, area reassignment and bound turf flag columns.
/datum/rd_planet_plan/proc/can_replace_substrate(datum/map_footprint/layer = site)
	check_substrate_bounds(layer)
	return inspect_substrate(layer, layer.low_y, layer.get_height(), TRUE, TRUE)

/datum/rd_planet_plan/proc/inspect_substrate(datum/map_footprint/layer, y, h, prepare, final_check = FALSE)
	var/z = layer.z_value
	var/x = layer.low_x
	var/w = layer.get_width()
	var/area/space_area = GLOB.areas_by_type[world.area]
#ifdef RUSTDREAM_BENCH
	if(final_check && SSrustdream_bench?.mode == "live_round")
		SSrustdream_bench.record_admission_census(layer)
#endif
	var/list/members = RD_CALL("rd_region_contents")(z, x, y, w, h)
	var/atom/movable/blocker = rd_first_physical_occupant(members)
	if(blocker)
		return substrate_refused(layer, get_turf(blocker), "movable [blocker.type]")
	var/needs_release = FALSE
	for(var/turf/tile as anything in block(x, y, z, layer.high_x, y + h - 1, z))
		if(tile.loc != space_area)
			return substrate_refused(layer, tile, "foreign area")
		if(tile.type != /turf/open/space/basic)
			if(tile.type != /turf/open/space)
				return substrate_refused(layer, tile, "foreign turf")
			needs_release = TRUE
		if(tile.turf_flags & (NO_RUINS | RESERVATION_TURF | UNUSED_RESERVATION_TURF))
			return substrate_refused(layer, tile, "reserved turf")
		// Adjacency can live in a bound column without a sparse DM entry.
		// Native replacement unlinks external endpoints, including vertical ones.
		for(var/turf/other as anything in tile.atmos_adjacent_turfs)
			if(!layer.contains_turf(other))
				return substrate_refused(layer, tile, "air link to ([other.x],[other.y],[other.z])")
	var/list/touched = RD_CALL("rd_region_touched")(z, x, y, w, h, TRUE)
	var/list/saved
	var/list/lit
	var/list/watches
	for(var/turf/open/space/tile as anything in touched)
		var/reason = tile.rd_substrate_blocker(layer)
		if(reason)
			return substrate_refused(layer, tile, reason)
		if(tile.light_on || tile.lighting_object)
			LAZYADD(lit, tile)
		if((tile.flags_1 & INITIALIZED_1) || length(tile.overlays))
			needs_release = TRUE
	if(!prepare)
		return TRUE
	for(var/turf/open/space/tile as anything in lit)
		tile.release_light_for_raw_swap()
	if(length(lit))
		GLOB.starlight -= lit
	// Retiring a source can unregister its signal and idle shared corners on
	// another touched tile. Save the surviving state after every source retires.
	for(var/turf/open/space/tile as anything in touched)
		if(length(tile._listen_lookup))
			LAZYSET(watches, tile, tile._listen_lookup)
		if(tile.lighting_corner_NE || tile.lighting_corner_SE || tile.lighting_corner_SW || tile.lighting_corner_NW || tile.dynamic_lumcount)
			LAZYSET(saved, tile, list(tile.lighting_corner_NE, tile.lighting_corner_SE, tile.lighting_corner_SW, tile.lighting_corner_NW, tile.dynamic_lumcount, tile.lighting_corners_initialised))
	if(needs_release || length(lit) || length(watches))
		var/list/receipt
		var/list/parked = list()
		var/turf/holding = rd_pick_nonphysical_holding_turf(z, x, y, layer.high_x, y + h - 1, site?.get_stack_z_values())
		if(!rd_park_nonphysical_occupants(z, x, y, w, h, parked, holding))
			rd_restore_nonphysical_occupants(parked, holding)
			return substrate_refused(layer, locate(x, y, z), "non-physical occupant could not be parked")
		rd_set_substrate_watches(watches, TRUE)
		try
			receipt = RD_CALL("rd_level_release")(z, x, y, w, h, /turf/open/space/basic, space_area)
		catch(var/exception/error)
			rd_set_substrate_watches(watches, FALSE)
			rd_restore_nonphysical_occupants(parked, holding)
			throw error
		rd_set_substrate_watches(watches, FALSE)
		rd_restore_nonphysical_occupants(parked, holding)
		if(receipt?["tiles"] != w * h)
			throw EXCEPTION("Incomplete native planet substrate release")
		rd_restore_substrate_corners(saved)
#ifdef RUSTDREAM_BENCH
		WRITE_LOG(GLOB.worldgen_log, "RD_SUBSTRATE_RELEASE z=[z] x=[x] y=[y] tiles=[receipt["tiles"]] touched=[length(touched)] lighting=[length(lit)] watched=[length(watches)] ms=[receipt["ms"]]")
#endif
	if(final_check && length(saved))
		LAZYSET(substrate_corners, layer, saved)
	if(final_check && length(watches))
		LAZYSET(substrate_watches, layer, watches)
	return TRUE
