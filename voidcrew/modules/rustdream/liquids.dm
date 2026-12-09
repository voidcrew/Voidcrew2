/// Thin DM bridge wrappers for the native liquid simulation (`liquids` v1).
/// Lazy: if no liquid kind is registered, the engine store stays uninitialized at zero cost.

/proc/rd_liquid_ensure_defaults()
	var/static/initialized = FALSE
	if(initialized || !rd_has("liquids", 1))
		return FALSE
	initialized = TRUE
	RD_CALL("rd_liquid_register_class")(/turf/closed, RD_LIQUID_TILE_SOLID, 0)
	RD_CALL("rd_liquid_register_class")(/turf/open/openspace, RD_LIQUID_TILE_OPEN_BELOW, 0)
	return TRUE

/proc/rd_liquid_register_kind(name, list/spec = null)
	if(!rd_has("liquids", 1))
		return FALSE
	rd_liquid_ensure_defaults()
	return RD_CALL("rd_liquid_register_kind")(name, spec)

/proc/rd_liquid_set_look(kind_name, band, look_spec)
	if(!rd_has("liquids", 1))
		return FALSE
	return RD_CALL("rd_liquid_set_look")(kind_name, band, look_spec)

/proc/rd_liquid_register_class(turf_path, flags, elevation = 0)
	if(!rd_has("liquids", 1))
		return FALSE
	rd_liquid_ensure_defaults()
	return RD_CALL("rd_liquid_register_class")(turf_path, flags, elevation)

/proc/rd_liquid_set_config(list/spec)
	if(!rd_has("liquids", 1))
		return FALSE
	return RD_CALL("rd_liquid_set_config")(spec)

/proc/rd_liquid_set_stack(z, below_z, above_z, plane_offset = null)
	if(!rd_has("liquids", 1))
		return FALSE
	return RD_CALL("rd_liquid_set_stack")(z, below_z, above_z, plane_offset)

/proc/rd_liquid_set_block(turf/tile, dir_mask)
	if(!rd_has("liquids", 1) || !tile)
		return FALSE
	return RD_CALL("rd_liquid_set_block")(tile, dir_mask)

/proc/rd_liquid_set_tile(turf/tile, flags, elevation = null)
	if(!rd_has("liquids", 1) || !tile)
		return FALSE
	return RD_CALL("rd_liquid_set_tile")(tile, flags, elevation)

/proc/rd_liquid_set_region(z, x, y, w, h, flags, elevation = null)
	if(!rd_has("liquids", 1))
		return FALSE
	return RD_CALL("rd_liquid_set_region")(z, x, y, w, h, flags, elevation)

/proc/rd_liquid_set_sea(z, kind_name, height)
	if(!rd_has("liquids", 1))
		return FALSE
	return RD_CALL("rd_liquid_set_sea")(z, kind_name, height)

/proc/rd_liquid_set_source(turf/tile, kind_name, rate, max_height = null)
	if(!rd_has("liquids", 1) || !tile)
		return FALSE
	return RD_CALL("rd_liquid_set_source")(tile, kind_name, rate, max_height)

/proc/rd_liquid_set_sink(turf/tile, rate)
	if(!rd_has("liquids", 1) || !tile)
		return FALSE
	return RD_CALL("rd_liquid_set_sink")(tile, rate)

/proc/rd_liquid_add(turf/tile, kind_name, amount)
	if(!rd_has("liquids", 1) || !tile)
		return 0
	return RD_CALL("rd_liquid_add")(tile, kind_name, amount)

/proc/rd_liquid_remove(turf/tile, amount, kind_name = null)
	if(!rd_has("liquids", 1) || !tile)
		return 0
	return RD_CALL("rd_liquid_remove")(tile, amount, kind_name)

/proc/rd_liquid_get(turf/tile)
	if(!rd_has("liquids", 1) || !tile)
		return null
	return RD_CALL("rd_liquid_get")(tile)

/proc/rd_liquid_get_band(turf/tile)
	if(!rd_has("liquids", 1) || !tile)
		return RD_LIQUID_BAND_DRY
	return RD_CALL("rd_liquid_get_band")(tile)

/proc/rd_liquid_clear_region(z, x, y, w, h)
	if(!rd_has("liquids", 1))
		return FALSE
	return RD_CALL("rd_liquid_clear_region")(z, x, y, w, h)

/proc/rd_liquid_clear_level(z)
	if(!rd_has("liquids", 1))
		return FALSE
	return RD_CALL("rd_liquid_clear_level")(z)

/proc/rd_liquid_watch_classes(list/class_list)
	if(!rd_has("liquids", 1))
		return FALSE
	return RD_CALL("rd_liquid_watch_classes")(class_list)

/proc/rd_liquid_watch_tile(turf/tile, enabled)
	if(!rd_has("liquids", 1) || !tile)
		return FALSE
	return RD_CALL("rd_liquid_watch_tile")(tile, enabled)

/proc/rd_liquid_watch_region(z, x, y, w, h, enabled)
	if(!rd_has("liquids", 1))
		return FALSE
	return RD_CALL("rd_liquid_watch_region")(z, x, y, w, h, enabled)

/proc/rd_liquid_drain_events(limit = 256)
	if(!rd_has("liquids", 1))
		return list()
	return RD_CALL("rd_liquid_drain_events")(limit)

/proc/rd_liquid_settle_begin(levels, max_steps, list/options = null)
	if(!rd_has("liquids", 1))
		return null
	return RD_CALL("rd_liquid_settle_begin")(levels, max_steps, options)

/proc/rd_liquid_settle_commit(job)
	if(!rd_has("liquids", 1))
		return null
	return RD_CALL("rd_liquid_settle_commit")(job)

/proc/rd_liquid_stats()
	if(!rd_has("liquids", 1))
		return null
	return RD_CALL("rd_liquid_stats")()
