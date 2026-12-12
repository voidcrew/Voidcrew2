/// Read once at boot. Zero selects DM even when the engine advertises lighting.
/datum/config_entry/number/rustdream_native_lighting
	default = 0
	min_val = 0
	max_val = 1

/// The calculation backend owns live registrations for the lifetime of the world.
/datum/controller/subsystem/lighting
	var/static/rd_native = FALSE
	var/static/rd_publication_timing = FALSE
	var/static/rd_renderer_owned = FALSE
	var/static/rd_retire_plan = FALSE
	var/static/rd_publish_rects = FALSE
	var/static/rd_ambient_neighbors = FALSE
	/// Read-only queries over the live turf grid support either lighting backend.
	var/static/rd_fast_light_neighbors = FALSE
	var/static/rd_terrain_lighting_v2 = FALSE
	var/static/rd_configured = FALSE
	/// Last tick on which the renderer consumed rows. Initialize and the MC can overlap.
	var/static/rd_render_tick = -1
	/// Cells with active overlay lights whose view() can change.
	var/static/list/rd_overlay_watchers
	var/static/list/rd_dirty_overlay_cells
	var/static/list/rd_overlay_queue
	var/static/rd_overlay_poll_at = 0
	/// Legacy fixture views can be taken before the rest of their docked hull publishes luminosity.
	var/static/list/rd_docked_fixtures
	/// Last tick on which the native lighting drain queue emptied.
	var/static/rd_render_idle_tick = -1
#ifdef RUSTDREAM_BENCH
	var/static/rd_render_ms = 0
	var/static/rd_render_rows = 0
	var/static/rd_terrain_holder_ms = 0
	var/static/rd_terrain_holders = 0
	var/static/rd_receiver_run_ms = 0
#endif

/datum/controller/subsystem/lighting/OnConfigLoad()
	. = ..()
	if(rd_configured)
		return
	rd_configured = TRUE
	rd_fast_light_neighbors = rd_has("light_ambient_neighbors", 3)
	rd_native = CONFIG_GET(number/rustdream_native_lighting) && rd_has("lighting", 1)
	if(!rd_native)
		return
	rd_publication_timing = rd_has("lighting", 2)
	rd_renderer_owned = rd_has("renderer_owned_holders")
	rd_retire_plan = rd_has("light_retire_plan")
	rd_publish_rects = rd_has("light_publish_rects")
	rd_ambient_neighbors = rd_has("light_ambient_neighbors", 2)
	rd_terrain_lighting_v2 = rd_has("level_lighting", 2)
	wait = 1
	for(var/datum/component/overlay_lighting/glow)
		if(glow.current_holder?.affected_dynamic_lights?[glow])
			glow.rd_watch_overlay(get_turf(glow.current_holder))
	// Compiled map constructors can emit before world.New loads the configuration.
	// SSlighting has not fired yet. Transfer only live sources, before dropping the DM queues.
	for(var/datum/light_source/early as anything in sources_queue.Copy())
		var/atom/lamp = early.source_atom
		if(!QDELETED(lamp) && lamp.light == early)
			QDEL_NULL(lamp.light)
			lamp.rd_set_light()
	sources_queue = null
	current_sources = null
	corners_queue = null
	objects_queue = null

/atom
	/// The registered bit survives a direct edit of a light var until removal.
	var/tmp/rd_light_registered = FALSE
	var/tmp/rd_setting_light = FALSE

/atom/proc/rd_set_light(list/source_rows)
	if(!light_on || !light_range || !light_power || QDELETED(src))
		rd_remove_light()
		return
	var/atom/top = ismovable(loc) ? loc : src
	var/list/offset = calculate_light_offset(top)
	if(source_rows)
		source_rows += list(list(src, light_range, light_power, light_color, light_height, light_dir, light_angle, offset[1], offset[2]))
	else
		RD_CALL("rd_light_set")(src, light_range, light_power, light_color, light_height, light_dir, light_angle, offset[1], offset[2])
	var/was_registered = rd_light_registered
	rd_light_registered = TRUE
	if(!was_registered && GLOB.light_debug_enabled && ismovable(src))
		debug_lights()
	rd_light_changed_at = world.time
	return top

/turf/rd_set_light(list/source_rows)
	. = ..()
	// Image source rows have a matching lighting receipt, consumed after eager init.
	if(source_rows)
		return .
	var/area/ground = loc
	if(!QDELETED(src) && SSlighting.initialized && !space_lit && ground?.ambient_lighting && !ground.static_lighting && ground.base_lighting_alpha)
		if(!!lighting_object == skips_lighting_object())
			rd_refresh_receiver()

/atom/proc/rd_remove_light()
	if(rd_light_registered)
		rd_light_changed_at = world.time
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

/// Changes requested this tick are published at the next engine boundary.
/atom/proc/rd_light_waiting()
	return SSlighting.rd_native ? (rd_light_changed_at == world.time) : light?.needs_update

/atom/var/tmp/rd_light_changed_at = -1

/atom/proc/rd_light_offset_changed()
	if(rd_light_registered)
		rd_set_light()

/atom/movable/rd_light_offset_changed()
	..()
	for(var/atom/carried as anything in rd_carried_lights)
		carried.rd_set_light()

/// Pulling and riding change the final pixel position of the rider and its held lights.
/mob/living/update_offsets(animate = FALSE)
	. = ..()
	if(. && (rd_light_registered || rd_carried_lights))
		rd_light_offset_changed()

/mob/living/update_transform(resize = RESIZE_DEFAULT_SIZE)
	. = ..()
	if(. && (rd_light_registered || rd_carried_lights))
		rd_light_offset_changed()

/// A newly constructed alarm is lit before its frame applies its final wall offset.
/obj/item/wallframe/after_attach(obj/attached_to)
	. = ..()
	if(attached_to.rd_light_registered || attached_to.rd_carried_lights)
		attached_to.rd_light_offset_changed()

/obj/machinery/light/lateShuttleMove(turf/oldT, list/movement_force, move_dir)
	. = ..()
	if(light)
		LAZYSET(SSlighting.rd_docked_fixtures, WEAKREF(src), TRUE)

/// Once all moved lights and masks have published, a stationary floor tube can see the
/// final outer edge of its range. Only fixtures involved in the move need this second view.
/datum/controller/subsystem/lighting/proc/rd_finish_docked_fixtures()
	if(length(current_sources) || length(sources_queue) || length(corners_queue) || length(objects_queue))
		return
	var/list/fixtures = rd_docked_fixtures
	rd_docked_fixtures = null
	for(var/datum/weakref/fixture_ref as anything in fixtures)
		var/obj/machinery/light/fixture = fixture_ref.resolve()
		fixture?.light?.vis_update()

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

/// Skip-ChangeTurf and river swaps run no Destroy and retarget turf references in place.
/proc/rd_raw_lighting_swap(turf/old, path, release_legacy = TRUE)
	if(!SSlighting.initialized)
		return new path(old)
	if(!SSlighting.rd_native)
		if(release_legacy)
			old.release_light_for_raw_swap()
		return new path(old)
	var/old_type = old.type
	var/previous_lumcount = old.dynamic_lumcount
	var/old_flags = old.turf_flags & (RESERVATION_TURF | UNUSED_RESERVATION_TURF)
	if(isspaceturf(old) && old.light_on)
		GLOB.starlight -= old
	old.release_light_for_raw_swap()
	var/turf/tile = new path(old)
	tile.dynamic_lumcount = previous_lumcount
	tile.turf_flags |= old_flags
	tile.rd_adopt_turf_light()
	tile.rd_changed_sky_boundary(old_type)
	if(!isspaceturf(tile))
		tile.update_ambient_bleed()
	return tile

/// Rebind a holder that followed the coordinate, including nested mineral replacements.
/turf/proc/rd_adopt_turf_light(datum/lighting_object/previous)
	rd_dirty_overlay_cell()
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
	if(!SSlighting?.rd_native || (!force && !rd_explicit_light_links && !(turf_flags & RESERVATION_TURF) && !istransparentturf(src)))
		return
	if(z > length(SSmapping.multiz_levels) || !SSmapping.multiz_levels[z])
		return
	if(!rd_explicit_light_links && !(turf_flags & RESERVATION_TURF))
		var/vertical = SSrd_planet_tiles?.vertical_classes?[type]
		if(vertical && ((vertical != "solid") == !!istransparentturf(src)))
			return
	rd_explicit_light_links = TRUE
	RD_CALL("rd_light_links")(src, !!istransparentturf(src), GET_TURF_BELOW(src), GET_TURF_ABOVE(src))

/turf/var/tmp/rd_explicit_light_links = FALSE

/datum/controller/subsystem/mapping/var/list/rd_light_levels

/datum/controller/subsystem/mapping/proc/rd_light_stack(z)
	if(!SSlighting?.rd_native || z > world.maxz || z > length(z_level_to_lowest_plane_offset) || z > length(multiz_levels))
		return
	var/list/links = multiz_levels[z]
	if(!links)
		return
	var/below = (links[Z_LEVEL_DOWN] && z > 1) ? z - 1 : 0
	var/above = (links[Z_LEVEL_UP] && z < world.maxz) ? z + 1 : 0
	var/enabled = !!GET_LOWEST_STACK_OFFSET(z)
	RD_CALL("rd_light_stack")(z, enabled, below, above)
	var/key = "[z]"
	var/topology = "[enabled]|[below]|[above]"
	var/previous = rd_light_levels?[key]
	LAZYSET(rd_light_levels, key, topology)
	if(previous && previous != topology && SSlighting.initialized)
		addtimer(CALLBACK(src, PROC_REF(rd_refresh_level_links), z), 0, TIMER_UNIQUE)

/// Rows of a level asked about at once, one engine chunk high.
#define RD_LINK_BAND 16

/// Every turf in some whole rows of a level that rd_light_links() may act on without being forced: its own links,
/// a reservation, or transparency by trait or by type. Having any trait at all counts, and the turf checks itself.
/proc/rd_turfs_with_links(z, low_y, height)
	var/static/list/signs = list(
		"rd_explicit_light_links" = 0,
		"rd_see_through" = 0,
		"_status_traits" = 0,
		"turf_flags" = RESERVATION_TURF,
	)
	return RD_CALL("rd_region_turfs_with")(z, 1, low_y, world.maxx, height, signs)

/// Overrides include both destinations, so they also follow changes to ordinary neighbors.
/datum/controller/subsystem/mapping/proc/rd_refresh_level_links(z)
	var/datum/rd_planet_plan/recipe_budget = SSovermap?.worldgen_recipe_budget
	var/area/default_area = GLOB.areas_by_type[world.area]
	// A virgin basic-space row has no explicit link, reservation or transparency
	// trait. Those cells inherit the level links published by rd_light_stack.
	var/skip_virgin = recipe_budget && default_area && rd_has("level_pristine")
	// On a landed planet almost no turf has anything to refresh, and asking each of them in
	// turn took a third of a second a level. The engine lists the few that can.
	var/static/listed = rd_has("region_turfs_with") && rd_feature_enabled("level_links_list")
	if(listed)
		for(var/low_y in 1 to world.maxy step RD_LINK_BAND)
			if(recipe_budget && TICK_USAGE_REAL >= 60)
				sleep(world.tick_lag)
			CHECK_TICK
			for(var/turf/tile as anything in rd_turfs_with_links(z, low_y, min(RD_LINK_BAND, world.maxy - low_y + 1)))
				tile.rd_light_links()
				CHECK_TICK
		return
	for(var/y in 1 to world.maxy)
		// This timer can run before the authored planner resumes. Bound its own
		// turn without borrowing the planner's ticket or its ownership checks.
		if(recipe_budget && TICK_USAGE_REAL >= 60)
			sleep(world.tick_lag)
		if(skip_virgin && RD_CALL("rd_region_pristine")(z, 1, y, world.maxx, 1, /turf/open/space/basic, default_area))
			continue
		for(var/x in 1 to world.maxx)
			var/turf/tile = locate(x, y, z)
			tile.rd_light_links()
			CHECK_TICK

#undef RD_LINK_BAND

/turf/open/space/proc/rd_starlight_target_near()
	if(SSlighting?.rd_fast_light_neighbors)
		return RD_CALL("rd_light_sky_target_near")(src, /turf/open/space, /turf/cordon)
	for(var/turf/tile as anything in RANGE_TURFS(1, src))
		if(!isspaceturf(tile) && !istype(tile, /turf/cordon))
			return TRUE
	return FALSE

/// A sky tile sees any adjacent solid-world turf, even one without a lighting object.
/// A raw swap with no previous type must reconsider the entire one-tile neighborhood.
/turf/proc/rd_changed_sky_boundary(old_type)
	var/is_target = !isspaceturf(src) && !istype(src, /turf/cordon)
	if(isspaceturf(src))
		var/turf/open/space/sky = src
		sky.update_starlight()
	if(old_type && is_target == (!ispath(old_type, /turf/open/space) && !ispath(old_type, /turf/cordon)))
		return
	if(is_target && SSlighting.rd_ambient_neighbors && !RD_CALL("rd_light_boundary_work")(src, TRUE, FALSE))
		return
	for(var/turf/open/space/neighbor in RANGE_TURFS(1, src))
		if(is_target)
			neighbor.enable_starlight(TRUE)
		else if(neighbor != src)
			neighbor.update_starlight()

/turf/proc/rd_light_neighbors(added = FALSE)
	if(added)
		var/area/ground = loc
		if(isspaceturf(src) || istype(src, /turf/cordon))
			return
		var/check_ambient = !ground.ambient_lighting || ground.static_lighting || !ground.base_lighting_alpha
		if(SSlighting.rd_fast_light_neighbors)
			if(!RD_CALL("rd_light_boundary_work")(src, TRUE, check_ambient, AMBIENT_BLEED_RANGE, AMBIENT_BLEED_OVERLAP_FACTOR, COLOR_STARLIGHT, GLOB.starlight_color))
				return
		else if(SSlighting.rd_ambient_neighbors && !RD_CALL("rd_light_boundary_work")(src, TRUE, check_ambient))
			return
		// Membership is already known. Wake each neighbor directly instead of
		// asking every ambient neighbor to scan the same nine tiles again.
		for(var/turf/neighbor as anything in RANGE_TURFS(1, src))
			if(isspaceturf(neighbor))
				var/turf/open/space/sky = neighbor
				sky.enable_starlight(TRUE)
			else if(!ground.ambient_lighting || ground.static_lighting || !ground.base_lighting_alpha)
				var/area/edge = neighbor.loc
				if(edge.ambient_lighting && !edge.static_lighting && edge.base_lighting_alpha)
					neighbor.enable_ambient_bleed(edge)
		return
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

/datum/lighting_object/proc/rd_build(planned_interior, registered)
	var/turf/tile = affected_turf
	tile.rd_light_links()
	if(!registered)
		tile.rd_set_receiver(TRUE)
	// The cursor supplies the published colors, including lights that predate this receiver.
	current_underlay.icon_state = "lighting_dark"
	tile.underlays += current_underlay
	var/area/ground = tile.loc
	tile.rd_set_visible_luminosity(!!ground.area_has_base_lighting)
	if(!planned_interior)
		tile.rd_light_neighbors(added = TRUE)

/// Nondestructive reader for the landing camera's ground image.
/turf/proc/rd_daylit_corners(list/day)
	var/list/row = rd_light_colors()
	var/list/result = list()
	for(var/i in 2 to 11 step 3)
		result += list(list(row[i] + (day ? day[1] : 0), row[i+1] + (day ? day[2] : 0), row[i+2] + (day ? day[3] : 0)))
	return result

/// Paint a reviewed holder from its published cell, preserving the existing mask and underlay list.
/datum/lighting_object/proc/rd_paint_holder()
	var/painted = RD_CALL("rd_light_paint_holder")(src, GLOB.default_lighting_underlays_by_z)
	if(!painted)
		return FALSE
	var/turf/tile = affected_turf
	var/area/ground = tile.loc
	tile.rd_set_visible_luminosity(painted == 2 || ground.area_has_base_lighting)
	return TRUE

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
	tile.rd_set_visible_luminosity(row[i] || ground.area_has_base_lighting)

/// Both the ordinary drain and the synchronous hull publication use these rows.
/datum/controller/subsystem/lighting/proc/rd_apply_rows(list/rows)
	for(var/list/row as anything in rows)
		var/turf/tile = row[1]
		switch(length(row))
			if(1)
				if(tile.lighting_object)
					qdel(tile.lighting_object, force = TRUE)
				tile.rd_set_visible_luminosity(1)
			if(2)
				// The renderer updated the anonymous mask and its visible luminosity.
				tile.rd_dirty_overlay_cell()
			if(3)
				// The mask on a materialized holder was updated in place.
				var/area/ground = tile.loc
				tile.rd_set_visible_luminosity(row[3] || ground.area_has_base_lighting)
			else
				if(!tile.lighting_object)
					new /datum/lighting_object(tile, planned_interior = TRUE, registered = TRUE)
				tile.lighting_object.rd_apply(row, 2)

/datum/controller/subsystem/lighting/proc/rd_render()
	if(rd_render_tick == world.time)
		return
	rd_render_tick = world.time
#ifdef RUSTDREAM_BENCH
	var/render_start = TICK_USAGE_REAL
#endif
	// Never abandon a destructive read. Check the tick between small batches,
	// and cap total rows even during subsystem initialization.
	for(var/batch in 1 to 8)
		var/list/rows = rd_renderer_owned ? RD_CALL("rd_light_drain")(16, TRUE) : RD_CALL("rd_light_drain")(16)
		rd_apply_rows(rows)
#ifdef RUSTDREAM_BENCH
		rd_render_rows += length(rows)
#endif
		if(length(rows) < 16)
			rd_render_idle_tick = world.time
		if(length(rows) < 16 || TICK_CHECK)
			break
	rd_refresh_overlays()
#ifdef RUSTDREAM_BENCH
	rd_render_ms += (TICK_USAGE_REAL - render_start) * world.tick_lag
#endif

/// Discover movable emitters only when an admin opens the lighting editor.
/proc/rd_debug_lights(list/counts)
	. = 0
	for(var/atom/movable/lamp)
		CHECK_TICK
		if(!lamp.rd_light_registered || QDELETED(lamp))
			continue
		lamp.debug_lights()
		counts[lamp.type] += 1
		.++

/area/proc/rd_queue_area_light_refresh()
	if(SSlighting?.rd_native && SSlighting.initialized)
		addtimer(CALLBACK(src, PROC_REF(rd_refresh_area_light)), 0, TIMER_UNIQUE)

/// The v1 bridge publishes aggregate colors. Guard AI also needs the contribution of
/// its own torch. Cache the DM view for this tick and evaluate only the queried corners.
/obj/effect/abstract/stealth_torch
	var/tmp/list/rd_visible_tiles
	var/tmp/rd_view_tick = -1

/obj/effect/abstract/stealth_torch/rd_set_light()
	rd_view_tick = -1
	return ..()

/obj/effect/abstract/stealth_torch/proc/rd_torch_share(turf/tile)
	var/turf/origin = loc
	if(!rd_light_registered || !isturf(origin))
		return 0
	var/reach = CEILING(light_range + max(CEILING(abs(beam_x), 1), CEILING(abs(beam_y), 1)), 1)
	if(tile.z == origin.z && get_dist(origin, tile) > reach + 1)
		return 0
	if(rd_view_tick != world.time)
		rd_view_tick = world.time
		rd_visible_tiles = rd_light_visible_turfs(origin, reach)

	var/sum = 0
	for(var/dx in list(-1, 1))
		for(var/dy in list(-1, 1))
			if(!rd_visible_tiles[tile] && !rd_visible_tiles[locate(tile.x + dx, tile.y, tile.z)] && !rd_visible_tiles[locate(tile.x, tile.y + dy, tile.z)] && !rd_visible_tiles[locate(tile.x + dx, tile.y + dy, tile.z)])
				continue
			sum += lighting_falloff_at_coord(tile.x + dx * 0.5 - origin.x + beam_x, tile.y + dy * 0.5 - origin.y + beam_y, tile.z - origin.z, light_range, light_dir, light_angle, light_height)
	var/list/rgb = rgb2num(light_color || COLOR_WHITE)
	return sum * light_power * (rgb[1] + rgb[2] + rgb[3]) / (255 * 12)

/// The legacy source's view and transparent vertical links before its falloff is applied.
/proc/rd_light_visible_turfs(turf/origin, reach)
	var/list/visible_tiles = list()
	var/old_lum = origin.luminosity
	origin.luminosity = reach
	var/list/visible = view(reach, origin)
	origin.luminosity = old_lum
	for(var/turf/seen in visible)
		if(IS_OPAQUE_TURF(seen))
			continue
		visible_tiles[seen] = TRUE
		if(!GET_LOWEST_STACK_OFFSET(origin.z))
			continue
		// A shifted reservation can cycle. Stop at a repeated turf.
		var/list/chain = list(seen)
		var/turf/step = seen
		while(istransparentturf(step))
			step = GET_TURF_BELOW(step)
			if(!step || IS_OPAQUE_TURF(step) || (step in chain))
				break
			chain += step
			visible_tiles[step] = TRUE
		step = seen
		while(TRUE)
			step = GET_TURF_ABOVE(step)
			if(!step || !istransparentturf(step) || IS_OPAQUE_TURF(step) || (step in chain))
				break
			chain += step
			visible_tiles[step] = TRUE
	return visible_tiles

/// The editor's isolation command disables movables that illuminate at least one of the same vertices.
/proc/rd_editor_overlapping_lights(atom/selected)
	var/list/matches = list()
	var/list/vertices = list()
	if(!selected.rd_light_registered)
		return matches
	selected.rd_editor_light_vertices(vertices)
	if(!length(vertices))
		return matches
	var/atom/selected_top = ismovable(selected.loc) ? selected.loc : selected
	var/turf/center = isturf(selected_top) ? selected_top : selected_top.loc
	var/list/offset = calculate_light_offset(selected_top)
	var/radius = CEILING(selected.light_range + max(abs(offset[1]), abs(offset[2])), 1) + 1
	for(var/datum/weakref/lamp_ref as anything in GLOB.light_debugged_atoms.Copy())
		CHECK_TICK
		var/atom/movable/lamp = lamp_ref.resolve()
		if(!QDELETED(lamp) && lamp != selected && lamp.rd_light_registered && lamp.rd_editor_light_vertices(vertices, center, radius))
			matches[lamp] = TRUE
	return matches

/// Without a center, collect shared corner keys. With a center, stop at the first intersection.
/atom/proc/rd_editor_light_vertices(list/vertices, turf/center, radius)
	var/atom/top = ismovable(loc) ? loc : src
	var/turf/origin = isturf(top) ? top : top.loc
	if(!isturf(origin))
		return FALSE
	var/list/offset = calculate_light_offset(top)
	var/reach = CEILING(light_range + max(CEILING(abs(offset[1]), 1), CEILING(abs(offset[2]), 1)), 1)
	if(reach < 0 || (center && (abs(origin.x - center.x) > radius + reach + 1 || abs(origin.y - center.y) > radius + reach + 1)))
		return FALSE
	for(var/turf/tile as anything in rd_light_visible_turfs(origin, reach))
		for(var/dx in 0 to 1)
			for(var/dy in 0 to 1)
				var/x = tile.x - dx
				var/y = tile.y - dy
				var/key = "[x],[y],[tile.z]"
				if(center ? !vertices[key] : vertices[key])
					continue
				if(!lighting_falloff_at_coord(x + 0.5 - origin.x + offset[1], y + 0.5 - origin.y + offset[2], tile.z - origin.z, light_range, light_dir, light_angle, light_height))
					continue
				if(center)
					return TRUE
				vertices[key] = TRUE
	return FALSE

/// Reconcile the live occupants after a base color, alpha or static policy edit.
/area/proc/rd_refresh_area_light()
	for(var/list/level as anything in get_zlevel_turf_lists())
		for(var/turf/tile as anything in level)
			if(tile.loc == src)
				tile.rd_dirty_overlay_cell()
				tile.rd_refresh_receiver()
				if(ambient_lighting || tile.light_range == AMBIENT_BLEED_RANGE)
					tile.update_ambient_bleed()
				if(tile.lighting_object)
					tile.reconsider_ambient_bleed_neighbors()
			CHECK_TICK

/// view() tests both opacity and ordinary BYOND luminosity, including the lit
/// near side of an opaque face. A changed RGB value with identical luminosity
/// cannot change that view.
/turf/proc/rd_set_visible_luminosity(value)
	if(luminosity == value)
		return
	luminosity = value
	rd_dirty_overlay_cell()

/turf/proc/rd_dirty_overlay_cell()
	if(!SSlighting.rd_overlay_watchers)
		return
	var/turf/cell = locate(GRID_INDEX_TO_COORDS(GET_SPATIAL_INDEX(x)), GRID_INDEX_TO_COORDS(GET_SPATIAL_INDEX(y)), z)
	if(SSlighting.rd_overlay_watchers[cell])
		LAZYSET(SSlighting.rd_dirty_overlay_cells, cell, TRUE)

/datum/component/overlay_lighting
	var/tmp/turf/rd_overlay_origin
	var/tmp/rd_overlay_reach
	var/tmp/list/rd_watched_cells

/// Index the potential footprint, including currently invisible tiles behind a
/// closed door. Another overlay holder can illuminate a face from six tiles away.
/datum/component/overlay_lighting/proc/rd_watch_overlay(turf/origin)
	var/reach = max(lumcount_range + 6, directional ? cast_range : 0)
	if(origin == rd_overlay_origin && (!origin || reach == rd_overlay_reach))
		return
	rd_overlay_origin?.rd_dirty_overlay_cell()
	for(var/turf/cell as anything in rd_watched_cells)
		LAZYREMOVEASSOC(SSlighting.rd_overlay_watchers, cell, src)
	rd_watched_cells = null
	rd_overlay_origin = origin
	rd_overlay_reach = reach
	if(!origin)
		LAZYREMOVE(SSlighting.rd_overlay_queue, src)
		return
	rd_watched_cells = list()
	for(var/cell_y in GET_SPATIAL_INDEX(max(1, origin.y - reach)) to GET_SPATIAL_INDEX(min(world.maxy, origin.y + reach)))
		for(var/cell_x in GET_SPATIAL_INDEX(max(1, origin.x - reach)) to GET_SPATIAL_INDEX(min(world.maxx, origin.x + reach)))
			var/turf/cell = locate(GRID_INDEX_TO_COORDS(cell_x), GRID_INDEX_TO_COORDS(cell_y), origin.z)
			LAZYORASSOCLIST(SSlighting.rd_overlay_watchers, cell, src)
			rd_watched_cells += cell
	origin.rd_dirty_overlay_cell()

/// Coalesce a shuttle's moves and a renderer's row updates before asking for a
/// new view. Old memberships are removed and the directional cast is updated by
/// the component's ordinary move path. Refreshes do not dirty their own cell.
/datum/controller/subsystem/lighting/proc/rd_refresh_overlays()
	// Some effects write BYOND luminosity or opacity directly. A movable can
	// also carry more ordinary luminosity than its overlay radius. Recheck all
	// occupied cells occasionally for changes that have no lighting signal.
	if(rd_overlay_watchers && world.time >= rd_overlay_poll_at)
		rd_overlay_poll_at = world.time + 5 SECONDS
		for(var/turf/cell as anything in rd_overlay_watchers)
			LAZYSET(rd_dirty_overlay_cells, cell, TRUE)
	for(var/turf/cell as anything in rd_dirty_overlay_cells)
		var/list/watchers = rd_overlay_watchers?[cell]
		if(watchers)
			LAZYOR(rd_overlay_queue, watchers)
	rd_dirty_overlay_cells = null
	for(var/i in 1 to min(16, length(rd_overlay_queue)))
		var/datum/component/overlay_lighting/glow = rd_overlay_queue[1]
		rd_overlay_queue.Cut(1, 2)
		if(!QDELETED(glow) && glow.rd_overlay_origin)
			glow.make_luminosity_update()
		if(TICK_CHECK || !length(rd_overlay_queue))
			break

/// Only a holder explicitly retired by an exclusive planet teardown can skip its same-level neighbor refresh.
/datum/lighting_object/var/tmp/rd_releasing_plane = FALSE
