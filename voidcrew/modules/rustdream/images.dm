/// Exact runtime Initialize chains reviewed for empty, unstacked surface turf.
/proc/rd_reviewed_turfs()
	var/static/list/reviewed = list(
		/turf/open/floor/plating/mossy_stone, /turf/open/floor/plating/rubble, /turf/open/floor/plating/tunnel,
		/turf/open/misc/asteroid/planetary_basalt/lava_land_surface, /turf/open/misc/asteroid/snow/breathable,
		/turf/open/misc/asteroid/sand/beach, /turf/open/misc/asteroid/sand/beach/dense,
		/turf/open/misc/dirt/dry, /turf/open/misc/dirt/jungle, /turf/open/misc/dirt/jungle/dark,
		/turf/open/misc/dirt/jungle/wasteland, /turf/open/misc/dirt/snow, /turf/open/misc/dust, /turf/open/misc/wasteland,
	)
	return reviewed

/// Same bottom-to-top chain and shared list identity as assemble_baseturfs().
/proc/rd_image_baseturfs(turf/path)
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

/proc/rd_register_image_context(turf/open/path, list/recipe)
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
	var/list/row = list("initial_gas_mix" = gas, "air" = shared, "flags_1" = initial(path.flags_1) | INITIALIZED_1,
		"baseturfs" = rd_image_baseturfs(path), "name" = initial(path.name))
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
