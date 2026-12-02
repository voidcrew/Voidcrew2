/// The calculation backend owns live registrations for the lifetime of the world.
/datum/controller/subsystem/lighting
	var/static/rd_native = FALSE
	var/static/rd_configured = FALSE
	/// Map constructors can request lighting before the config disable list is available.
	var/static/list/rd_early_emitters
	/// Last tick on which the renderer consumed rows. Initialize and the MC can overlap.
	var/static/rd_render_tick = -1

/datum/controller/subsystem/lighting/OnConfigLoad()
	. = ..()
	if(rd_configured)
		return
	rd_configured = TRUE
	rd_native = rd_has("lighting", 1)
	if(rd_native)
		wait = 1
	else
		rd_init_legacy_queues()
	for(var/atom/lamp in rd_early_emitters)
		if(!QDELETED(lamp))
			lamp.update_light()
	rd_early_emitters = null

/datum/controller/subsystem/lighting/proc/rd_init_legacy_queues()
	if(!isnull(sources_queue))
		return
	sources_queue = list()
	current_sources = list()
	corners_queue = list()
	objects_queue = list()

/atom
	/// The registered bit survives a direct edit of a light var until removal.
	var/tmp/rd_light_registered = FALSE
	var/tmp/rd_setting_light = FALSE

/atom/proc/rd_set_light()
	if(!light_on || !light_range || !light_power || QDELETED(src))
		rd_remove_light()
		return
	var/atom/top = ismovable(loc) ? loc : src
	var/list/offset = calculate_light_offset(top)
	RD_CALL("rd_light_set")(src, light_range, light_power, light_color, light_height, light_dir, light_angle, offset[1], offset[2])
	rd_light_registered = TRUE
	return top

/atom/proc/rd_remove_light()
	RD_CALL("rd_light_remove")(src)
	rd_light_registered = FALSE

/atom/movable
	/// Only carried emitters need an explicit relation for custom holder offsets.
	var/tmp/atom/movable/rd_light_holder
	var/tmp/list/rd_carried_lights

/atom/movable/rd_set_light()
	. = ..()
	var/atom/movable/holder = (. && . != src) ? . : null
	if(holder == rd_light_holder)
		return
	if(rd_light_holder)
		LAZYREMOVE(rd_light_holder.rd_carried_lights, src)
	rd_light_holder = holder
	if(holder)
		LAZYADD(holder.rd_carried_lights, src)

/atom/movable/rd_remove_light()
	..()
	if(rd_light_holder)
		LAZYREMOVE(rd_light_holder.rd_carried_lights, src)
		rd_light_holder = null

/atom/proc/rd_light_offset_changed()
	if(rd_light_registered)
		rd_set_light()

/atom/movable/rd_light_offset_changed()
	..()
	for(var/atom/carried as anything in rd_carried_lights)
		carried.rd_set_light()

/// Individual setters also have callers outside set_light().
/atom/proc/rd_changed_light()
	if(SSlighting?.rd_native && !rd_setting_light && light_system == COMPLEX_LIGHT && (rd_light_registered || (light_range && light_on && light_power)))
		rd_set_light()

/turf/proc/rd_light_receiver()
	return SSlighting.rd_native ? RD_CALL("rd_light_receiver")(src) : !!lighting_object

/turf/proc/rd_lumcount(minlum, maxlum, dynamic)
	return RD_CALL("rd_light_lum")(src, minlum, maxlum, dynamic)

/turf/proc/rd_light_colors()
	return RD_CALL("rd_light_colors")(src)

/turf/proc/rd_set_receiver(enabled)
	RD_CALL("rd_light_region")(z, x, y, 1, 1, enabled)

/turf/proc/rd_wants_light_receiver()
	var/area/ground = loc
	return !space_lit && (ground.static_lighting || (ground.ambient_lighting && !skips_lighting_object()))

/// Rebind a holder that followed the coordinate, including nested mineral replacements.
/turf/proc/rd_adopt_turf_light(datum/lighting_object/previous)
	if(previous && !QDELETED(previous))
		if(lighting_object && lighting_object != previous)
			underlays -= previous.current_underlay
			previous.affected_turf = null
			qdel(previous, force = TRUE)
		else
			lighting_object = previous
			previous.affected_turf = src
	rd_light_links()
	rd_refresh_receiver()
	if(light_system == COMPLEX_LIGHT && light_range && light_on && light_power)
		update_light()

/// The engine clears per-coordinate overrides on replacement. Ordinary opaque turfs
/// inherit their level's links. Force a new row when a live trait or reservation ends.
/proc/rd_refresh_light_links(turf/tile)
	tile.rd_light_links(force = TRUE)

/turf/proc/rd_light_links(force = FALSE)
	if(!SSlighting?.rd_native || (!force && !(turf_flags & RESERVATION_TURF) && !istransparentturf(src)))
		return
	if(z > length(SSmapping.multiz_levels) || !SSmapping.multiz_levels[z])
		return
	RD_CALL("rd_light_links")(src, !!istransparentturf(src), GET_TURF_BELOW(src), GET_TURF_ABOVE(src))

/datum/controller/subsystem/mapping/proc/rd_light_stack(z)
	if(!SSlighting?.rd_native || z > world.maxz || z > length(z_level_to_lowest_plane_offset) || z > length(multiz_levels))
		return
	var/list/links = multiz_levels[z]
	if(links)
		RD_CALL("rd_light_stack")(z, !!GET_LOWEST_STACK_OFFSET(z), (links[Z_LEVEL_DOWN] && z > 1) ? z - 1 : 0, (links[Z_LEVEL_UP] && z < world.maxz) ? z + 1 : 0)

/turf/proc/rd_light_neighbors()
	for(var/turf/open/space/neighbor in RANGE_TURFS(1, src))
		neighbor.update_starlight()
	reconsider_ambient_bleed_neighbors()

/turf/proc/rd_refresh_receiver()
	if(rd_wants_light_receiver())
		if(!lighting_object)
			new /datum/lighting_object(src)
		else
			rd_set_receiver(TRUE)
			lighting_object.update()
	else if(lighting_object || rd_light_receiver())
		lighting_clear_overlay()

/datum/lighting_object/proc/rd_build(planned_interior)
	var/turf/tile = affected_turf
	tile.rd_light_links()
	tile.rd_set_receiver(TRUE)
	// The cursor supplies the published colors, including lights that predate this receiver.
	current_underlay.icon_state = "lighting_dark"
	tile.underlays += current_underlay
	var/area/ground = tile.loc
	tile.luminosity = !!ground.area_has_base_lighting
	if(!planned_interior)
		tile.rd_light_neighbors()

/// Accept either drain rows (lit at 2) or nondestructive color reads (lit at 1).
/datum/lighting_object/proc/rd_apply(list/row, i)
	var/turf/tile = affected_turf
	var/mutable_appearance/mask = current_underlay
	tile.underlays -= mask
	var/mutable_appearance/default_mask = GLOB.default_lighting_underlays_by_z[tile.z]
	mask.plane = default_mask.plane
	if(!row[i])
		mask.icon_state = "lighting_dark"
		mask.color = null
	else if((row[i+1] & row[i+4] & row[i+7] & row[i+10]) && (row[i+2] + row[i+5] + row[i+8] + row[i+11] + row[i+3] + row[i+6] + row[i+9] + row[i+12] == 8))
		mask.icon_state = "lighting_transparent"
		mask.color = null
	else
		mask.icon_state = null
		mask.color = list(
			row[i+1], row[i+2], row[i+3], 0,
			row[i+4], row[i+5], row[i+6], 0,
			row[i+7], row[i+8], row[i+9], 0,
			row[i+10], row[i+11], row[i+12], 0,
			0, 0, 0, 1)
	tile.underlays += mask
	var/area/ground = tile.loc
	tile.luminosity = row[i] || ground.area_has_base_lighting

/datum/controller/subsystem/lighting/proc/rd_render()
	if(rd_render_tick == world.time)
		return
	rd_render_tick = world.time
	// Never abandon a destructive read. Check the tick between small batches,
	// and cap total rows even during subsystem initialization.
	for(var/batch in 1 to 8)
		var/list/rows = RD_CALL("rd_light_drain")(16)
		for(var/list/row as anything in rows)
			var/turf/tile = row[1]
			if(length(row) == 1)
				if(tile.lighting_object)
					qdel(tile.lighting_object, force = TRUE)
				tile.luminosity = 1
			else
				tile.lighting_object?.rd_apply(row, 2)
		if(length(rows) < 16 || TICK_CHECK)
			break

/area/proc/rd_queue_area_light_refresh()
	if(SSlighting?.rd_native && SSlighting.initialized)
		addtimer(CALLBACK(src, PROC_REF(rd_refresh_area_light)), 0, TIMER_UNIQUE)

/// Reconcile the live occupants after a base color, alpha or static policy edit.
/area/proc/rd_refresh_area_light()
	for(var/list/level as anything in get_zlevel_turf_lists())
		for(var/turf/tile as anything in level)
			if(tile.loc == src)
				tile.rd_refresh_receiver()
				if(ambient_lighting || tile.light_range == AMBIENT_BLEED_RANGE)
					tile.update_ambient_bleed()
			CHECK_TICK
