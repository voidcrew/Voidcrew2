/proc/rd_reviewed_turfs()
	return rd_has("level_image", 3) ? rd_local_image_classes() : rd_v2_image_classes()

/// The original registry accepts only these fourteen open classes.
/proc/rd_v2_image_classes()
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

/proc/rd_register_image_context(turf/path, list/recipe)
#ifdef PLANETARY_ATMOS_SHARED_MIX
	var/static/list/registered = list()
	var/is_wall = ispath(path, /turf/closed/mineral)
	var/gas = is_wall ? "" : recipe["gas"]
	var/list/gases = registered[path]
	if(!gases)
		registered[path] = gases = list()
	var/list/handles = gases[gas]
	if(!handles)
		// Keep other certified rows available if this engine declines a row.
		// An unresolved state receives a zero ticket and can initialize normally.
		try
			handles = rd_define_image_states(path, recipe, is_wall)
		catch(var/exception/error)
			log_mapping("RustDream terrain image declined for [path] (gas '[gas]'): [error]")
		handles ||= list()
		gases[gas] = handles
	// Preserve repeated tickets (their multiplicity encodes the original odds).
	if(length(recipe["icon_variants"]))
		for(var/list/ticket as anything in recipe["icon_variants"])
			ticket[1] = handles[ticket[2]] || 0
	else
		recipe["image"] = handles[recipe["base_icon_state"]] || 0
#endif

/proc/rd_define_image_states(turf/path, list/recipe, is_wall)
	var/list/row = list("flags_1" = initial(path.flags_1) | INITIALIZED_1, "baseturfs" = rd_image_baseturfs(path), "name" = initial(path.name))
	if(rd_has("level_image", 3))
		row["version"] = 3
	var/signature = initial(path.smoothing_groups)
	if(signature)
		SET_SMOOTHING_GROUPS(signature, row["smoothing_groups"])
	signature = initial(path.canSmoothWith)
	if(signature)
		SET_SMOOTHING_GROUPS(signature, row["canSmoothWith"])
	var/list/handles = list()
	if(is_wall)
		// The engine specializes the static rock mask and worker junction per plane.
		var/static/mutable_appearance/rock_mask
		if(!rock_mask)
			rock_mask = new
			rock_mask.icon = 'icons/turf/mining.dmi'
			rock_mask.icon_state = "rock"
			rock_mask.layer = FLOAT_LAYER
			rock_mask.plane = WALL_PLANE
			rock_mask.appearance_flags = RESET_TRANSFORM
		row["wall_overlay"] = rock_mask
		row["directional_opacity"] = ALL_CARDINALS
		row["flags_1"] |= HTML_USE_INITAL_ICON_1
		handles[recipe["base_icon_state"]] = RD_CALL("rd_image_define")(path, row)
		return handles
	var/gas = recipe["gas"]
	var/turf/open/open_path = path
	// A zero ticket may auto-resolve by gas and state. Never register the
	// default mix of a nonplanetary class: that recipe can require private air.
	if(!initial(open_path.planetary_atmos) && gas == initial(path.initial_gas_mix))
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
	row["initial_gas_mix"] = gas
	row["air"] = shared
	var/list/states = list()
	for(var/list/ticket as anything in recipe["icon_variants"])
		states |= ticket[2]
	if(!length(states))
		states += initial(path.icon_state)
	for(var/state in states)
		row["icon_state"] = state
		handles[state] = RD_CALL("rd_image_define")(path, row)
	return handles

/// The v2 native registry accepts fourteen exact open classes. For simple eager
/// terrain the same immutable values can be installed on the live turf in DM.
/// A key here certifies its complete Initialize chain on vacant unstacked ground.
/proc/rd_local_image_classes()
	var/static/list/classes
	if(!classes)
		classes = list(
			/turf/open/misc/asteroid/basalt = TRUE,
			/turf/open/misc/asteroid/basalt/lava_land_surface = TRUE,
			/turf/open/misc/asteroid/snow/icemoon/breathable = TRUE,
			/turf/closed/mineral/random/volcanic/voidcrew = TRUE,
			/turf/closed/mineral/random/high_chance/volcanic/voidcrew = TRUE,
			/turf/closed/mineral/random/snow = TRUE,
		)
		// Cave lighting and dock-strip placement also make otherwise certified
		// open cells eager. Their runtime floor initializers have identical rows.
		for(var/path in rd_v2_image_classes())
			classes[path] = TRUE
	return classes

GLOBAL_VAR(rd_materializing_ground)

/datum/rd_local_turf_image
	var/baseturfs
	var/list/groups
	var/list/smooth_with
	var/datum/gas_mixture/immutable/planetary/shared_turf/air
	var/gas

/datum/rd_local_turf_image/New(turf/path, atmosphere)
	baseturfs = rd_image_baseturfs(path)
	if(initial(path.smoothing_groups))
		SET_SMOOTHING_GROUPS(initial(path.smoothing_groups), groups)
	if(initial(path.canSmoothWith))
		SET_SMOOTHING_GROUPS(initial(path.canSmoothWith), smooth_with)
	if(ispath(path, /turf/open))
		var/turf/open/open_path = path
		if(isnull(atmosphere) && !initial(open_path.planetary_atmos))
			return
		gas = atmosphere || initial(path.initial_gas_mix)
		air = GLOB.planetary_shared_turf_air[gas]
		var/turf/parent = path.parent_type
		if(!SSair.planetary[gas] || (initial(path.temperature) != initial(parent.temperature) && initial(path.temperature) != air?.temperature))
			air = null

/// Preserve the sparse ore columns and the worker junction. The closed classes
/// above all use plain bitmask smoothing and the same wall-plane overlay.
/datum/rd_local_turf_image/proc/install(turf/tile)
	tile.baseturfs = baseturfs
	tile.smoothing_groups = groups
	tile.canSmoothWith = smooth_with
	tile.flags_1 |= INITIALIZED_1
	if(ismineralturf(tile))
		var/turf/closed/mineral/rock = tile
		rock.directional_opacity = ALL_CARDINALS
		rock.rd_add_wall_overlay()
		rock.flags_1 |= HTML_USE_INITAL_ICON_1
		rock.set_smoothed_icon_state(rock.smoothing_junction)
	else
		var/turf/open/ground = tile
		ground.initial_gas_mix = gas
		ground.planetary_atmos = TRUE
		ground.air = air
		// Execute the actual leaf's name/icon/light rolls in their original order.
		// The prepared row satisfies its open/turf ancestors. Only this turf may
		// consume the guard, before any signals or nested Initialize can run.
		GLOB.rd_materializing_ground = ground
		try
			ground.Initialize(FALSE)
		catch(var/exception/error)
			GLOB.rd_materializing_ground = null
			throw error
		GLOB.rd_materializing_ground = null
	rd_signal_initialized_turf(tile)

/proc/rd_signal_initialized_turf(turf/tile)
	SEND_SIGNAL(tile, COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZE)
	SEND_GLOBAL_SIGNAL(COMSIG_GLOB_ATOM_AFTER_POST_INIT, tile)
	var/area/home = tile.loc
	SEND_SIGNAL(home, COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON, tile, FALSE)

/// Only these exact open classes use the ordinary horizontal air passability
/// implementation here. Lava and ice still run their own gameplay initializers.
/proc/rd_simple_air_classes()
	var/static/list/classes
	if(!classes)
		classes = rd_local_image_classes().Copy()
		classes[/turf/open/lava/smooth/lava_land_surface/planetary] = TRUE
		classes[/turf/open/lava/plasma/planetary] = TRUE
		classes[/turf/open/misc/ice] = TRUE
	return classes

/// Join a fresh eager endpoint to its initialized neighbors. A later eager
/// endpoint creates the reverse edge when its shared gas becomes available.
/// The perimeter, vertical links, atmos listeners, machinery and different
/// mixtures retain the ordinary two-sided air rebuild.
/proc/rd_connect_planet_air(turf/open/ground, list/simple_air)
	if(!simple_air[ground.type] || !ground.has_shared_planet_air() || ground.blocks_air || length(ground.contents) || ground._listen_lookup?[COMSIG_TURF_CALCULATED_ADJACENT_ATMOS])
		return FALSE
	for(var/direction in GLOB.cardinals)
		var/turf/open/neighbor = get_step(ground, direction)
		if(!isopenturf(neighbor))
			continue
		if(!simple_air[neighbor.type] || neighbor.blocks_air || length(neighbor.contents) || neighbor._listen_lookup?[COMSIG_TURF_CALCULATED_ADJACENT_ATMOS])
			return FALSE
		if(!(neighbor.flags_1 & INITIALIZED_1))
			continue
		if(neighbor.air != ground.air)
			return FALSE
		LAZYSET(ground.atmos_adjacent_turfs, neighbor, TRUE)
		LAZYSET(neighbor.atmos_adjacent_turfs, ground, TRUE)
	return TRUE

GLOBAL_VAR(rd_baked_lava)

/// Keep ordinary lava's mask, emissive overlays, signals and appearance update.
/// Only the already-computed neighborhood query can be elided.
/turf/open/lava/smooth/bitmask_smooth()
	if(GLOB.rd_baked_lava == src)
		return set_smoothed_icon_state(smoothing_junction)
	return ..()

#if defined(UNIT_TESTS) && defined(PLANETARY_ATMOS_SHARED_MIX)
/datum/unit_test/rustdream_planet_v3_image_handles/Run()
	if(!rd_has("level_image", 3) || !rd_has("level", 2) || !rd_has("vars") || !rd_has("planet", 2) || !rd_has("job"))
		return
	if(!rd_can_commit_planet())
		return TEST_FAIL("The v3 world could not register its terrain rows at boot.")
	for(var/turf/path as anything in rd_reviewed_turfs())
		if(path in rd_v2_image_classes())
			continue
		// Plain basalt gets planetary air only when the area supplies it.
		var/atmosphere = path == /turf/open/misc/asteroid/basalt ? FROZEN_ATMOS : null
		var/list/recipe = rd_tile_class_spec(path, atmosphere)
		rd_register_image_context(path, recipe)
		if(ispath(path, /turf/closed/mineral))
			if(!recipe["image"])
				TEST_FAIL("No v3 mineral row for [path].")
			continue
		var/list/variants = recipe["icon_variants"]
		if(!length(variants))
			TEST_FAIL("Missing rolled states for [path].")
		var/list/states = list()
		for(var/list/ticket as anything in variants)
			if(!ticket[1] || (states[ticket[2]] && ticket[1] != states[ticket[2]]))
				return TEST_FAIL("Unbound or inconsistent image handle for [path] state [ticket[2]].")
			states[ticket[2]] = ticket[1]
	var/list/private_basalt = rd_tile_class_spec(/turf/open/misc/asteroid/basalt, null)
	rd_register_image_context(/turf/open/misc/asteroid/basalt, private_basalt)
	for(var/list/ticket as anything in private_basalt["icon_variants"])
		if(ticket[1])
			return TEST_FAIL("The default nonplanetary basalt mix must remain private.")
#endif
