/// A corner belongs to four coordinates. Keep its identity through both native
/// swaps so a source on the other side of a slot boundary keeps its contribution.
/datum/rd_planet_plan/var/list/substrate_corners

/proc/rd_restore_substrate_corners(list/saved)
	for(var/turf/tile as anything in saved)
		var/list/state = saved[tile]
		tile.adopt_lighting_from_raw_swap(state[1], state[2], state[3], state[4], state[5])
		tile.lighting_corners_initialised = state[6]

/datum/rd_planet_plan/proc/substrate_refused(datum/map_footprint/layer, turf/tile, reason)
	WRITE_LOG(GLOB.worldgen_log, "RD_SUBSTRATE_REFUSED [layer.describe()] tile=([tile.x],[tile.y],[tile.z]) type=[tile.type] area=[tile.loc?.type] reason=[reason]")
	return FALSE

/// Only an empty space tile's own starlight may bring a signal registration.
/// A foreign source or a second subscriber on the same signal still needs callbacks.
/turf/open/space/proc/rd_substrate_blocker()
	if(length(_datum_components))
		return "component"
	if(length(_signal_procs) || length(_status_traits) || length(_active_timers))
		return "live datum registration"
	if(light_on || light)
		if(!light_on || !(src in GLOB.starlight) || (light && (light.source_atom != src || light.top_atom != src)))
			return "foreign light source"
	if(length(light_sources) && (length(light_sources) != 1 || light_sources[1] != light))
		return "attached light source"
	if(length(_listen_lookup) && (!light || length(_listen_lookup) != 1 || _listen_lookup[COMSIG_TURF_NO_LONGER_BLOCK_LIGHT] != light))
		return "listener [jointext(_listen_lookup, ",")]"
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
	if(!layer.owner || layer.zone?.slots?[layer.slot_index] != layer.get_stack_root() || layer.low_x < rect[1] || layer.low_y < rect[2] || layer.high_x > rect[3] || layer.high_y > rect[4])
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
	var/list/members = RD_CALL("rd_region_contents")(z, x, y, w, h)
	if(length(members))
		var/atom/movable/member = members[1]
		return substrate_refused(layer, get_turf(member), "movable [member.type]")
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
	var/list/touched = RD_CALL("rd_region_touched")(z, x, y, w, h, TRUE)
	var/list/saved
	var/list/lit
	for(var/turf/open/space/tile as anything in touched)
		var/reason = tile.rd_substrate_blocker()
		if(reason)
			return substrate_refused(layer, tile, reason)
		if(tile.light_on || tile.lighting_object)
			LAZYADD(lit, tile)
		if((tile.flags_1 & INITIALIZED_1) || length(tile.overlays))
			needs_release = TRUE
		if(tile.lighting_corner_NE || tile.lighting_corner_SE || tile.lighting_corner_SW || tile.lighting_corner_NW || tile.dynamic_lumcount)
			LAZYSET(saved, tile, list(tile.lighting_corner_NE, tile.lighting_corner_SE, tile.lighting_corner_SW, tile.lighting_corner_NW, tile.dynamic_lumcount, tile.lighting_corners_initialised))
	if(!prepare)
		return TRUE
	if(needs_release || length(lit))
		for(var/turf/open/space/tile as anything in lit)
			tile.release_light_for_raw_swap()
		if(length(lit))
			GLOB.starlight -= lit
		var/list/receipt = RD_CALL("rd_level_release")(z, x, y, w, h, /turf/open/space/basic, space_area)
		if(receipt?["tiles"] != w * h)
			throw EXCEPTION("Incomplete native planet substrate release")
		rd_restore_substrate_corners(saved)
#ifdef RUSTDREAM_BENCH
		WRITE_LOG(GLOB.worldgen_log, "RD_SUBSTRATE_RELEASE z=[z] x=[x] y=[y] tiles=[receipt["tiles"]] touched=[length(touched)] lighting=[length(lit)] ms=[receipt["ms"]]")
#endif
	if(final_check && length(saved))
		LAZYSET(substrate_corners, layer, saved)
	return TRUE
