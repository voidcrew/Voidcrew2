#ifdef RUSTDREAM_BENCH
// Headless full-planet visual dump for offline real-sprite rendering (tools/planet_preview).
// Compiled only when RUSTDREAM_BENCH is defined; never exposed to players.

/datum/controller/master/OnConfigLoad()
	var/job_path = "data/rustdream_bench_job.json"
	if(fexists(job_path))
		var/list/job = json_decode(file2text(job_path))
		if(islist(job) && job["mode"] == "planet_dump")
			var/want_recipe = job["recipe_planets"]
			if(isnull(want_recipe) && islist(job["planets"]))
				for(var/entry in job["planets"])
					var/text_entry = lowertext("[entry]")
					if(findtext(text_entry, "mycelial") || findtext(text_entry, "/multiz"))
						want_recipe = TRUE
						break
			if(want_recipe)
				CONFIG_SET(flag/rustdream_recipe_planets, TRUE)
				CONFIG_SET(number/rustdream_native_lighting, 1)
				CONFIG_SET(flag/rustdream_checked_unload, TRUE)
			if(job["rustdream_big_planet"])
				CONFIG_SET(string/rustdream_big_planet, "[job["rustdream_big_planet"]]")
				CONFIG_SET(number/rustdream_native_lighting, 1)
				CONFIG_SET(flag/rustdream_checked_unload, TRUE)
			if(job["native_lighting"])
				CONFIG_SET(number/rustdream_native_lighting, 1)
			if(job["checked_unload"])
				CONFIG_SET(flag/rustdream_checked_unload, TRUE)
	return ..()

/datum/controller/subsystem/rustdream_bench
	var/dump_verify_images = TRUE
	var/dump_unload = TRUE
	var/dump_tile_parity = FALSE

/// True if `plane` (shifted by `plane_offset * PLANE_RANGE` on lower stacked z-levels)
/// belongs to fullbright game visuals rather than lighting, emissive, mask, weather or HUD planes.
/proc/rd_dump_is_visual_plane(plane, plane_offset)
	if(isnull(plane) || plane == FLOAT_PLANE)
		return TRUE
	var/base_plane = plane + plane_offset * PLANE_RANGE
	if(base_plane == HIGH_GAME_PLANE || base_plane == ABOVE_LIGHTING_PLANE)
		return TRUE
	if(base_plane >= LIGHTING_PLANE)
		return FALSE
	switch(base_plane)
		if(FIELD_OF_VISION_BLOCKER_PLANE, CLICKCATCHER_PLANE, PLANE_SPACE_PARALLAX, DISPLACEMENT_PLANE, RENDER_PLANE_TRANSPARENT, RENDER_PLANE_GAME_WORLD, WEATHER_PLANE, GHOST_PLANE, POINT_PLANE)
			return FALSE
	return TRUE

/// Encode an icon reference as a repo-relative .dmi path, or store dynamic /icon or runtime tmp/data DMI payloads inline.
/proc/rd_dump_icon(value, list/inline_icons)
	if(isnull(value))
		return null
	if(isfile(value))
		var/text_path = replacetext("[value]", "\\", "/")
		if(length(text_path) && text_path != "/icon")
			if(islist(inline_icons) && !inline_icons[text_path] && (findtext(text_path, "tmp/") == 1 || findtext(text_path, "data/") == 1))
				var/b64 = icon2base64(isicon(value) ? value : icon(value))
				if(istext(b64) && length(b64))
					inline_icons[text_path] = b64
			return text_path
	if(isicon(value))
		var/b64 = icon2base64(value)
		var/key = "icon-md5:[md5(b64)]"
		if(islist(inline_icons) && !inline_icons[key])
			inline_icons[key] = b64
		return key
	var/fallback = "[value]"
	return length(fallback) ? replacetext(fallback, "\\", "/") : null

/proc/rd_dump_matrix(matrix/value)
	if(isnull(value))
		return null
	return list(value.a, value.b, value.c, value.d, value.e, value.f)

/proc/rd_dump_appearances(list/appearances, plane_offset, list/inline_icons, depth = 0)
	if(!length(appearances) || depth > 5)
		return null
	var/list/rows = list()
	for(var/mutable_appearance/look as anything in appearances)
		if(!look)
			continue
		if(look.invisibility >= INVISIBILITY_LIGHTING)
			continue
		if(!rd_dump_is_visual_plane(look.plane, plane_offset))
			continue
		var/list/entry = list(
			"icon" = rd_dump_icon(look.icon, inline_icons),
			"icon_state" = look.icon_state,
			"dir" = look.dir,
			"color" = look.color,
			"alpha" = look.alpha,
			"layer" = look.layer,
			"plane" = look.plane,
			"px" = look.pixel_x,
			"py" = look.pixel_y,
			"pw" = look.pixel_w,
			"pz" = look.pixel_z,
			"transform" = rd_dump_matrix(look.transform),
			"af" = look.appearance_flags,
			"bm" = look.blend_mode,
		)
		var/list/sub_over = rd_dump_appearances(look.overlays, plane_offset, inline_icons, depth + 1)
		if(length(sub_over))
			entry["overlays"] = sub_over
		var/list/sub_under = rd_dump_appearances(look.underlays, plane_offset, inline_icons, depth + 1)
		if(length(sub_under))
			entry["underlays"] = sub_under
		rows += list(entry)
	return length(rows) ? rows : null

/proc/rd_dump_turf_entry(turf/tile, area/region, plane_offset, list/inline_icons)
	var/list/entry = list(
		"type" = "[tile.type]",
		"area" = region ? "[region.type]" : null,
		"icon" = rd_dump_icon(tile.icon, inline_icons),
		"icon_state" = tile.icon_state,
		"dir" = tile.dir,
		"color" = tile.color,
		"alpha" = tile.alpha,
		"layer" = tile.layer,
		"plane" = tile.plane,
		"px" = tile.pixel_x,
		"py" = tile.pixel_y,
		"pw" = tile.pixel_w,
		"pz" = tile.pixel_z,
		"transform" = rd_dump_matrix(tile.transform),
		"af" = tile.appearance_flags,
		"bm" = tile.blend_mode,
		"junction" = tile.smoothing_junction,
		"openspace" = isopenspaceturf(tile),
	)
	var/list/over = rd_dump_appearances(tile.overlays, plane_offset, inline_icons, 0)
	if(length(over))
		entry["overlays"] = over
	var/list/under = rd_dump_appearances(tile.underlays, plane_offset, inline_icons, 0)
	if(length(under))
		entry["underlays"] = under
	return entry

/proc/rd_dump_movable_entry(atom/movable/thing, rel_x, rel_y, plane_offset, list/inline_icons, vis_depth = 0)
	var/list/entry = list(
		"x" = rel_x,
		"y" = rel_y,
		"type" = "[thing.type]",
		"name" = thing.name,
		"is_mob" = ismob(thing),
		"icon" = rd_dump_icon(thing.icon, inline_icons),
		"icon_state" = thing.icon_state,
		"dir" = thing.dir,
		"color" = thing.color,
		"alpha" = thing.alpha,
		"layer" = thing.layer,
		"plane" = thing.plane,
		"px" = thing.pixel_x,
		"py" = thing.pixel_y,
		"pw" = thing.pixel_w,
		"pz" = thing.pixel_z,
		"transform" = rd_dump_matrix(thing.transform),
		"af" = thing.appearance_flags,
		"bm" = thing.blend_mode,
		"invis" = thing.invisibility,
	)
	var/list/over = rd_dump_appearances(thing.overlays, plane_offset, inline_icons, 0)
	if(length(over))
		entry["overlays"] = over
	var/list/under = rd_dump_appearances(thing.underlays, plane_offset, inline_icons, 0)
	if(length(under))
		entry["underlays"] = under
	if(vis_depth < 2 && length(thing.vis_contents))
		var/list/vis_rows = list()
		for(var/atom/movable/child in thing.vis_contents)
			if(QDELETED(child) || istype(child, /obj/effect/abstract) || istype(child, /atom/movable/immerse_overlay) || child.invisibility >= INVISIBILITY_LIGHTING)
				continue
			if(!rd_dump_is_visual_plane(child.plane, plane_offset))
				continue
			var/list/child_row = rd_dump_movable_entry(child, rel_x, rel_y, plane_offset, inline_icons, vis_depth + 1)
			child_row["vis_flags"] = child.vis_flags
			vis_rows += list(child_row)
		if(length(vis_rows))
			entry["vis_contents"] = vis_rows
	return entry

/proc/rd_dump_slug(raw_name)
	var/slug = "[raw_name]"
	for(var/prefix in list("/obj/structure/overmap/planet/", "/datum/overmap/planet/", "/datum/planet/"))
		if(findtext(slug, prefix) == 1)
			slug = copytext(slug, length(prefix) + 1)
			break
	slug = replacetext(slug, "/", "_")
	slug = replacetext(slug, " ", "_")
	slug = replacetext(slug, "\\", "_")
	return lowertext(slug)

/// Resolve any short key, /datum/planet path, /datum/overmap/planet path or /obj/structure/overmap/planet path.
/// Returns list("contact_type", "overmap_type", "planet_type", "slug") or list("error" = ...).
/proc/rd_dump_resolve_planet(spec_name)
	var/static/list/aliases = list(
		"lava" = /datum/planet/lava,
		"lava_big" = /datum/planet/lava/big,
		"ice" = /datum/planet/snow,
		"snow" = /datum/planet/snow,
		"ice_deep" = /datum/planet/snow/deep,
		"snow_deep" = /datum/planet/snow/deep,
		"ice_deep_full" = /datum/planet/snow/deep/full,
		"snow_deep_full" = /datum/planet/snow/deep/full,
		"ice_big" = /datum/planet/snow/big,
		"snow_big" = /datum/planet/snow/big,
		"beach" = /datum/planet/beach,
		"ocean" = /datum/planet/beach,
		"jungle" = /datum/planet/jungle,
		"wasteland" = /datum/planet/wasteland,
		"mycelial" = /datum/planet/multiz/mycelial_abyss,
		"mycelial_abyss" = /datum/planet/multiz/mycelial_abyss,
	)
	var/key = lowertext(trim("[spec_name]"))
	var/target_path = aliases[key]
	if(!target_path)
		target_path = text2path("[spec_name]")
	if(!target_path && !findtext("[spec_name]", "/"))
		target_path = text2path("/datum/planet/[spec_name]")
	else if(!target_path && copytext("[spec_name]", 1, 2) != "/")
		target_path = text2path("/datum/planet/[spec_name]")
	if(!target_path)
		return list("error" = "Unknown planet specification '[spec_name]'")

	var/obj/structure/overmap/planet/contact_type
	var/datum/overmap/planet/overmap_type
	var/datum/planet/planet_type

	if(ispath(target_path, /obj/structure/overmap/planet))
		contact_type = target_path
		overmap_type = initial(contact_type.planet)
		if(ispath(overmap_type, /datum/overmap/planet))
			planet_type = initial(overmap_type.planet_template)
	else if(ispath(target_path, /datum/overmap/planet))
		overmap_type = target_path
		planet_type = initial(overmap_type.planet_template)
		for(var/obj/structure/overmap/planet/cand as anything in subtypesof(/obj/structure/overmap/planet))
			if(initial(cand.planet) == overmap_type)
				contact_type = cand
				break
		if(!contact_type)
			contact_type = /obj/structure/overmap/planet
	else if(ispath(target_path, /datum/planet))
		planet_type = target_path
		for(var/obj/structure/overmap/planet/cand as anything in subtypesof(/obj/structure/overmap/planet))
			var/datum/overmap/planet/om = initial(cand.planet)
			if(ispath(om, /datum/overmap/planet) && initial(om.planet_template) == planet_type)
				contact_type = cand
				overmap_type = om
				break
		if(!overmap_type)
			for(var/datum/overmap/planet/om as anything in subtypesof(/datum/overmap/planet))
				if(initial(om.planet_template) == planet_type)
					overmap_type = om
					contact_type = /obj/structure/overmap/planet
					break
	else
		return list("error" = "Path '[spec_name]' is not a /datum/planet, /datum/overmap/planet or /obj/structure/overmap/planet")

	if(!ispath(planet_type, /datum/planet) || !ispath(overmap_type, /datum/overmap/planet))
		return list("error" = "No overmap planet definition references '[spec_name]'")

	return list(
		"contact_type" = contact_type,
		"overmap_type" = overmap_type,
		"planet_type" = planet_type,
		"slug" = rd_dump_slug(spec_name),
	)

/proc/rd_dump_parity_entry(turf/tile, area/region, plane_offset, list/inline_icons)
	var/baseturfs_out
	if(islist(tile.baseturfs))
		var/list/bstack = list()
		for(var/p in tile.baseturfs)
			bstack += "[p]"
		baseturfs_out = bstack
	else
		baseturfs_out = isnull(tile.baseturfs) ? null : "[tile.baseturfs]"
	var/has_dm_holder = SSlighting.rd_native ? !!RD_CALL("rd_light_dm_holder")(tile) : !!tile.lighting_object
	var/light_mask_state = null
	var/light_mask_color = null
	var/light_plane_target = LIGHTING_PLANE - plane_offset * PLANE_RANGE
	for(var/mutable_appearance/under as anything in tile.underlays)
		if(under && under.plane == light_plane_target)
			light_mask_state = under.icon_state
			light_mask_color = under.color
			break
	var/list/entry = list(
		"type" = "[tile.type]",
		"area" = region ? "[region.type]" : null,
		"icon" = rd_dump_icon(tile.icon, inline_icons),
		"icon_state" = tile.icon_state,
		"junction" = tile.smoothing_junction,
		"dir" = tile.dir,
		"layer" = tile.layer,
		"plane" = tile.plane,
		"color" = tile.color,
		"transform" = rd_dump_matrix(tile.transform),
		"overlays_count" = length(tile.overlays),
		"baseturfs" = baseturfs_out,
		"opacity" = !!tile.opacity,
		"directional_opacity" = tile.directional_opacity,
		"density" = !!tile.density,
		"luminosity" = tile.luminosity,
		"light_range" = tile.light_range,
		"light_power" = tile.light_power,
		"light_color" = tile.light_color,
		"space_lit" = !!tile.space_lit,
		"receiver" = !!tile.rd_light_receiver(),
		"dm_holder" = has_dm_holder,
		"lumcount" = round(tile.get_lumcount(), 0.0001),
		"light_colors" = SSlighting.rd_native ? tile.rd_light_colors() : null,
		"light_mask_state" = light_mask_state,
		"light_mask_color" = light_mask_color,
	)
	if(ismineralturf(tile))
		var/turf/closed/mineral/rock = tile
		entry["mineralType"] = rock.mineralType ? "[rock.mineralType]" : null
		entry["spawned_boulder"] = rock.spawned_boulder ? "[rock.spawned_boulder]" : null
		entry["mineralAmt"] = rock.mineralAmt
		entry["scan_state"] = rock.scan_state
		entry["turf_type"] = rock.turf_type ? "[rock.turf_type]" : null
	else if(isopenturf(tile))
		var/turf/open/open_tile = tile
		entry["planetary_atmos"] = !!open_tile.planetary_atmos
		entry["initial_gas_mix"] = open_tile.initial_gas_mix
		var/datum/gas_mixture/mix = open_tile.air
		if(mix)
			entry["air_type"] = "[mix.type]"
			entry["air_temp"] = round(mix.temperature, 0.01)
			entry["air_pressure"] = round(mix.return_pressure(), 0.01)
			var/list/gases_out = list()
			var/list/mix_gases = mix.gases
			for(var/gas_id in mix_gases)
				var/moles = round(mix_gases[gas_id][MOLES], 0.0001)
				if(moles > 0)
					gases_out["[gas_id]"] = moles
			entry["air_gases"] = gases_out
		else
			entry["air_type"] = null
	return entry

/datum/controller/subsystem/rustdream_bench/proc/dump_planet_parity_level(datum/map_footprint/layer, depth, list/inline_icons, slug)
	var/plane_offset = GET_Z_PLANE_OFFSET(layer.z_value)
	var/width = layer.get_width()
	var/height = layer.get_height()
	var/list/palette = list()
	var/list/palette_by_key = list()
	var/list/cells = new /list(width * height)
	var/cell_index = 0
	var/dm_holders_total = 0
	var/dm_holders_border = 0
	for(var/y in layer.low_y to layer.high_y)
		for(var/x in layer.low_x to layer.high_x)
			var/turf/tile = locate(x, y, layer.z_value)
			var/list/entry = rd_dump_parity_entry(tile, tile.loc, plane_offset, inline_icons)
			if(entry["dm_holder"])
				dm_holders_total++
				if(x == layer.low_x || x == layer.high_x || y == layer.low_y || y == layer.high_y)
					dm_holders_border++
			var/pal_key = json_encode(entry)
			var/pal_id = palette_by_key[pal_key]
			if(!pal_id)
				palette += list(entry)
				pal_id = length(palette)
				palette_by_key[pal_key] = pal_id
			cells[++cell_index] = pal_id - 1
		CHECK_TICK
	var/file_name = "dump_[slug]_parity_depth-[depth].json"
	var/list/doc = list(
		"depth" = depth,
		"z" = layer.z_value,
		"plane_offset" = plane_offset,
		"origin" = list(layer.low_x, layer.low_y, layer.z_value),
		"width" = width,
		"height" = height,
		"dm_holders_total" = dm_holders_total,
		"dm_holders_border" = dm_holders_border,
		"palette" = palette,
		"cells" = cells,
	)
	rustg_file_write(json_encode(doc), "[out_dir]/[file_name]")
	return list("file" = file_name, "palette_size" = length(palette), "dm_holders_total" = dm_holders_total, "dm_holders_border" = dm_holders_border)

/datum/controller/subsystem/rustdream_bench/proc/dump_planet_level(datum/map_footprint/layer, depth, datum/planet_mob_tracker/tracker, list/inline_icons, slug, list/distinct_states_by_type)
	var/plane_offset = GET_Z_PLANE_OFFSET(layer.z_value)
	var/width = layer.get_width()
	var/height = layer.get_height()
	var/list/tile_palette = list()
	var/list/palette_by_key = list()
	var/list/cells = new /list(width * height)
	var/list/objects = list()
	var/list/spawns = list()
	var/list/links = list()
	var/list/turf_counts = list()
	var/list/area_counts = list()
	var/openspace_count = 0
	var/cell_index = 0

	for(var/y in layer.low_y to layer.high_y)
		var/rel_y = y - layer.low_y
		for(var/x in layer.low_x to layer.high_x)
			var/rel_x = x - layer.low_x
			var/turf/tile = locate(x, y, layer.z_value)
			var/area/region = tile.loc
			var/tkey = "[tile.type]"
			turf_counts[tkey] = (turf_counts[tkey] || 0) + 1
			if(region)
				var/akey = "[region.type]"
				area_counts[akey] = (area_counts[akey] || 0) + 1
			if(isopenspaceturf(tile))
				openspace_count++
			if(islist(distinct_states_by_type))
				var/list/seen_states = distinct_states_by_type[tkey]
				if(!seen_states)
					seen_states = list()
					distinct_states_by_type[tkey] = seen_states
				seen_states["[tile.icon_state]"] = TRUE

			var/list/tile_entry = rd_dump_turf_entry(tile, region, plane_offset, inline_icons)
			var/pal_key = json_encode(tile_entry)
			var/pal_id = palette_by_key[pal_key]
			if(!pal_id)
				tile_palette += list(tile_entry)
				pal_id = length(tile_palette)
				palette_by_key[pal_key] = pal_id
			cells[++cell_index] = pal_id - 1

			if(tracker?.surface_spawn_turfs?[tile])
				var/mob_path = tracker.surface_spawn_turfs[tile]
				var/list/spawn_row = list("x" = rel_x, "y" = rel_y, "type" = "[mob_path]")
				if(ispath(mob_path, /atom))
					var/atom/proto = mob_path
					spawn_row["icon"] = rd_dump_icon(initial(proto.icon), inline_icons)
					spawn_row["icon_state"] = initial(proto.icon_state)
					spawn_row["color"] = initial(proto.color)
				spawns += list(spawn_row)

			for(var/atom/movable/thing as anything in tile.contents)
				if(QDELETED(thing) || thing == tile.lighting_object || isobserver(thing))
					continue
				if(istype(thing, /obj/effect/abstract) || istype(thing, /obj/effect/dummy/lighting_obj) || istype(thing, /obj/docking_port))
					continue
				if(thing.invisibility >= INVISIBILITY_LIGHTING)
					continue
				if(!rd_dump_is_visual_plane(thing.plane, plane_offset))
					continue
				if(thing.alpha <= 0 && !length(thing.overlays) && !length(thing.underlays))
					continue
				objects += list(rd_dump_movable_entry(thing, rel_x, rel_y, plane_offset, inline_icons, 0))

				if(istype(thing, /obj/structure/stairs))
					links += list(list("depth" = depth, "x" = rel_x, "y" = rel_y, "z" = layer.z_value, "kind" = "stairs", "dir" = thing.dir, "type" = "[thing.type]"))
				else if(istype(thing, /obj/structure/ladder))
					var/obj/structure/ladder/rung = thing
					links += list(list("depth" = depth, "x" = rel_x, "y" = rel_y, "z" = layer.z_value, "kind" = "ladder", "dir" = thing.dir, "type" = "[thing.type]", "has_up" = !!rung.up, "has_down" = !!rung.down))
				else if(istype(thing, /obj/structure/mycelial_updraft_chimney) || istype(thing, /obj/structure/mycelial_cushion_cap) || istype(thing, /obj/effect/overlay/mycelial_waterfall))
					links += list(list("depth" = depth, "x" = rel_x, "y" = rel_y, "z" = layer.z_value, "kind" = "mycelial_link", "dir" = thing.dir, "type" = "[thing.type]"))
		CHECK_TICK

	var/file_name = "dump_[slug]_depth-[depth].json"
	var/list/doc = list(
		"depth" = depth,
		"z" = layer.z_value,
		"plane_offset" = plane_offset,
		"origin" = list(layer.low_x, layer.low_y, layer.z_value),
		"width" = width,
		"height" = height,
		"tile_palette" = tile_palette,
		"cells" = cells,
		"objects" = objects,
		"spawns" = spawns,
		"links" = links,
	)
	rustg_file_write(json_encode(doc), "[out_dir]/[file_name]")

	return list(
		"depth" = depth,
		"z" = layer.z_value,
		"plane_offset" = plane_offset,
		"origin" = list(layer.low_x, layer.low_y, layer.z_value),
		"width" = width,
		"height" = height,
		"file" = file_name,
		"palette_size" = length(tile_palette),
		"turf_counts" = turf_counts,
		"area_counts" = area_counts,
		"openspace_count" = openspace_count,
		"object_count" = length(objects),
		"spawn_count" = length(spawns),
		"link_count" = length(links),
		"links" = links,
	)

/// Strip random-roll icon_state from comparison when comparing a random-variant floor class.
/proc/rd_dump_appearance_for_compare(list/entry, ignore_icon_state = FALSE)
	var/list/copy = entry.Copy()
	copy -= "area"
	copy -= "junction"
	if(ignore_icon_state)
		copy -= "icon_state"
	return copy

/// Verify that engine-installed image tiles dump the same visual look as tiles forced to initialize.
/// Runs AFTER the dump files are written and BEFORE unload_level().
/datum/controller/subsystem/rustdream_bench/proc/verify_dumped_image_tiles(datum/map_footprint/root, list/distinct_states_by_type)
	var/list/certified = SSrd_planet_tiles.certified_classes
	var/list/declarations = rd_class_declarations()
	var/list/samples = list()
	var/checked = 0
	var/mismatches = 0
	var/list/dummy_icons = list()
	var/depth = 0
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		depth++
		var/plane_offset = GET_Z_PLANE_OFFSET(layer.z_value)
		var/list/picked_by_key = list()
		// Collect up to 1 interior tile per certified floor type, and up to 3 distinct junctions per smoothed/mineral class.
		for(var/y in (layer.low_y + 2) to (layer.high_y - 2))
			for(var/x in (layer.low_x + 2) to (layer.high_x - 2))
				var/turf/tile = locate(x, y, layer.z_value)
				if(!certified[tile.type])
					continue
				if(length(tile.contents) > (tile.lighting_object ? 1 : 0))
					continue
				var/datum/rd_certified_class/decl = declarations[tile.type]
				var/is_smoothed = ispath(tile.type, /turf/closed/mineral) || !!(decl?.smoothed_appearance(tile.type))
				var/sample_key = is_smoothed ? "[tile.type]|j=[tile.smoothing_junction]" : "[tile.type]"
				if(picked_by_key[sample_key])
					continue
				if(is_smoothed)
					var/type_count = 0
					for(var/k in picked_by_key)
						if(findtext(k, "[tile.type]|") == 1)
							type_count++
					if(type_count >= 3)
						continue
				picked_by_key[sample_key] = tile
			CHECK_TICK

		for(var/sample_key in picked_by_key)
			var/turf/tile = picked_by_key[sample_key]
			var/orig_type = tile.type
			var/orig_x = tile.x
			var/orig_y = tile.y
			var/orig_z = tile.z
			var/datum/rd_certified_class/decl = declarations[orig_type]
			var/list/allowed_states = decl?.icon_states
			var/has_random_states = length(allowed_states) > 1
			var/list/before = rd_dump_turf_entry(tile, tile.loc, plane_offset, dummy_icons)

			// Force ordinary DM initialization on this tile. Retry if a random mineral rolls a
			// different turf path (e.g. gibtonite) or if /turf/closed/mineral/random/snow rolls
			// an ore (Change_Ore swaps mountain_wall.dmi to icerock_wall.dmi randomly).
			var/turf/forced = tile
			for(var/attempt in 1 to 8)
				forced = forced.ChangeTurf(orig_type, flags = CHANGETURF_FORCEOP | CHANGETURF_IGNORE_AIR)
				var/turf/closed/mineral/random/snow/snow_wall = forced
				if(forced.type == orig_type && (!istype(snow_wall) || !snow_wall.mineralType))
					break
			var/smooth_deadline = world.time + 5 SECONDS
			while(rd_census_smoothing_pending() && world.time < smooth_deadline)
				sleep(world.tick_lag)
			forced = locate(orig_x, orig_y, orig_z)

			var/list/after = rd_dump_turf_entry(forced, forced.loc, plane_offset, dummy_icons)
			var/ok = TRUE
			var/list/diffs = list()
			if(forced.type != orig_type)
				ok = FALSE
				diffs += "forced init replaced type with [forced.type]"
			else
				var/before_cmp = json_encode(rd_dump_appearance_for_compare(before, has_random_states))
				var/after_cmp = json_encode(rd_dump_appearance_for_compare(after, has_random_states))
				if(before_cmp != after_cmp)
					ok = FALSE
					diffs += "appearance differs"
				if(has_random_states)
					if(!(before["icon_state"] in allowed_states))
						ok = FALSE
						diffs += "before icon_state '[before["icon_state"]]' outside allowed domain"
					if(!(after["icon_state"] in allowed_states))
						ok = FALSE
						diffs += "after icon_state '[after["icon_state"]]' outside allowed domain"
				else if(before["icon_state"] != after["icon_state"])
					ok = FALSE
					diffs += "icon_state '[before["icon_state"]]' != '[after["icon_state"]]'"

			checked++
			if(!ok)
				mismatches++
			var/list/seen_states = distinct_states_by_type["[orig_type]"]
			samples += list(list(
				"depth" = depth,
				"coord" = list(orig_x - layer.low_x, orig_y - layer.low_y),
				"type" = "[orig_type]",
				"junction" = before["junction"],
				"before_state" = before["icon_state"],
				"after_state" = after["icon_state"],
				"before_overlays" = length(before["overlays"]),
				"after_overlays" = length(after["overlays"]),
				"distinct_states_on_planet" = length(seen_states),
				"ok" = ok,
				"diffs" = diffs,
				"before" = ok ? null : before,
				"after" = ok ? null : after,
			))
	return list("checked" = checked, "mismatches" = mismatches, "samples" = samples)

/datum/controller/subsystem/rustdream_bench/proc/dump_one_planet(spec_name, list/errors)
	var/list/resolved = rd_dump_resolve_planet(spec_name)
	if(resolved["error"])
		errors += resolved["error"]
		return list("requested" = spec_name, "error" = resolved["error"])

	var/obj/structure/overmap/planet/contact_type = resolved["contact_type"]
	var/datum/overmap/planet/overmap_type = resolved["overmap_type"]
	var/datum/planet/planet_type = resolved["planet_type"]
	var/slug = resolved["slug"]
	var/list/route = rd_planet_route(planet_type)

	var/turf/spot = SSovermap.get_unused_overmap_square()
	if(!spot)
		var/msg = "No free overmap square for [spec_name]"
		errors += msg
		return list("requested" = spec_name, "slug" = slug, "error" = msg)

	var/obj/structure/overmap/planet/contact = new contact_type(spot)
	if(contact_type == /obj/structure/overmap/planet)
		contact.planet = overmap_type
	contact.zone_band = zone_band
	contact.apply_planet_identity()
	contact.preserve_level = FALSE
	contact.worldgen_seed = base_seed

	rand_seed(base_seed)
	var/t_start = rustg_time_milliseconds("planet_dump")
	var/before_runtimes = GLOB.total_runtimes
	if(!ispath(planet_type, /datum/planet/multiz))
		contact.rd_prepare_plan(base_seed)
	var/failure = contact.load_level()
	var/t_after_load = rustg_time_milliseconds("planet_dump")

	if(failure || !contact.loaded || !contact.footprint)
		var/msg = "Planet [spec_name] failed to build: [failure || "no footprint"]"
		errors += msg
		qdel(contact)
		return list("requested" = spec_name, "slug" = slug, "planet_type" = "[planet_type]", "route" = route, "error" = msg)

	contact.cancel_despawn_timer()
	var/settle_deadline = world.time + 5 MINUTES
	while(contact.rd_build && world.time < settle_deadline)
		sleep(world.tick_lag)
	var/t_after_settle = rustg_time_milliseconds("planet_dump")

	var/smooth_deadline = world.time + 2 MINUTES
	while(rd_census_smoothing_pending() && world.time < smooth_deadline)
		sleep(world.tick_lag)
	var/light_deadline = world.time + 60 SECONDS
	while(SSlighting.rd_native && (RD_CALL("rd_light_pending")() || length(SSlighting.rd_overlay_queue)) && world.time < light_deadline)
		sleep(world.tick_lag)
	var/t_after_smooth = rustg_time_milliseconds("planet_dump")

	var/datum/map_footprint/root = contact.footprint
	var/datum/planet_mob_tracker/tracker = SSplanet_mobs.tracked_planets[contact.planet_key]
	var/list/inline_icons = list()
	var/list/distinct_states_by_type = list()
	var/list/levels = list()
	var/list/all_links = list()
	var/list/parity_by_depth = list()
	var/depth = 0
	if(dump_tile_parity)
		for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
			depth++
			parity_by_depth += list(dump_planet_parity_level(layer, depth, inline_icons, slug))
		depth = 0
	for(var/datum/map_footprint/layer as anything in root.get_stack_footprints())
		depth++
		var/list/level_info = dump_planet_level(layer, depth, tracker, inline_icons, slug, distinct_states_by_type)
		if(dump_tile_parity && depth <= length(parity_by_depth))
			level_info["parity"] = parity_by_depth[depth]
		for(var/list/lnk as anything in level_info["links"])
			all_links += list(lnk)
		level_info -= "links"
		levels += list(level_info)

	var/list/docks = list()
	for(var/obj/docking_port/stationary/port in list(contact.reserve_dock, contact.reserve_dock_secondary))
		docks += list(list(
			"name" = port == contact.reserve_dock ? "primary" : "secondary",
			"depth" = 1,
			"x" = port.x - root.low_x,
			"y" = port.y - root.low_y,
			"width" = port.width,
			"height" = port.height,
			"dir" = port.dir,
		))

	var/list/stack_links = islist(contact.rd_stack_last_metrics) ? contact.rd_stack_last_metrics["links"] : null
	var/t_after_dump = rustg_time_milliseconds("planet_dump")

	var/was_name = contact.name
	var/was_rd_built = !!contact.rd_built
	var/was_rd_native_ground = !!contact.rd_native_ground
	var/was_classic_recipe = !!contact.rd_last_classic_recipe
	var/was_authored_ground = !!contact.rd_authored_recipe_ground

	var/list/image_check = null
	if(dump_verify_images && was_rd_native_ground)
		image_check = verify_dumped_image_tiles(root, distinct_states_by_type)
		if(image_check["mismatches"])
			errors += "[slug]: [image_check["mismatches"]] image-tile appearance mismatch(es)"
	var/t_after_check = rustg_time_milliseconds("planet_dump")

	var/unloaded = FALSE
	if(dump_unload)
		contact.cancel_despawn_timer()
		contact.preserve_level = FALSE
		contact.unload_level()
		var/unload_deadline = world.time + 2 MINUTES
		while((contact.unloading || contact.mapzone) && world.time < unload_deadline)
			sleep(world.tick_lag)
		unloaded = !contact.loaded && !contact.unloading && !contact.mapzone && !contact.footprint
		if(!unloaded)
			errors += "[slug]: planet did not unload cleanly"
	var/t_after_unload = rustg_time_milliseconds("planet_dump")

	var/list/manifest = list(
		"version" = 1,
		"slug" = slug,
		"requested" = "[spec_name]",
		"planet_type" = "[planet_type]",
		"overmap_type" = "[overmap_type]",
		"contact_type" = "[contact_type]",
		"name" = was_name,
		"seed" = base_seed,
		"zone_band" = zone_band,
		"route" = list("route" = route["route"], "why" = route["why"]),
		"rd_built" = was_rd_built,
		"rd_native_ground" = was_rd_native_ground,
		"classic_recipe" = was_classic_recipe,
		"authored_ground" = was_authored_ground,
		"build_runtimes" = GLOB.total_runtimes - before_runtimes,
		"levels" = levels,
		"docks" = docks,
		"links" = all_links,
		"stack_links" = stack_links,
		"inline_icons" = inline_icons,
		"image_tile_check" = image_check,
		"unloaded" = unloaded,
		"timings_ms" = list(
			"build_ms" = round(t_after_load - t_start, 0.1),
			"settle_ms" = round(t_after_settle - t_after_load, 0.1),
			"smooth_ms" = round(t_after_smooth - t_after_settle, 0.1),
			"dump_ms" = round(t_after_dump - t_after_smooth, 0.1),
			"image_check_ms" = round(t_after_check - t_after_dump, 0.1),
			"unload_ms" = round(t_after_unload - t_after_check, 0.1),
			"total_ms" = round(t_after_unload - t_start, 0.1),
		),
	)
	var/manifest_file = "dump_[slug]_manifest.json"
	rustg_file_write(json_encode(manifest), "[out_dir]/[manifest_file]")
	qdel(contact)

	return list(
		"requested" = "[spec_name]",
		"slug" = slug,
		"planet_type" = "[planet_type]",
		"manifest_file" = manifest_file,
		"route" = manifest["route"],
		"rd_built" = manifest["rd_built"],
		"rd_native_ground" = manifest["rd_native_ground"],
		"classic_recipe" = manifest["classic_recipe"],
		"authored_ground" = manifest["authored_ground"],
		"level_count" = length(levels),
		"build_runtimes" = manifest["build_runtimes"],
		"image_tile_check" = image_check ? list("checked" = image_check["checked"], "mismatches" = image_check["mismatches"]) : null,
		"unloaded" = unloaded,
		"timings_ms" = manifest["timings_ms"],
	)

/datum/controller/subsystem/rustdream_bench/proc/run_planet_dump()
	rustg_time_reset("planet_dump")
	var/list/errors = list()
	var/list/results = list()
	var/list/ss_init_ms = collect_subsystem_init_times()
	var/list/report = list(
		"mode" = mode,
		"seed" = base_seed,
		"zone_band" = zone_band,
		"log_directory" = GLOB.log_directory,
		"subsystem_init_total_ms" = subsystem_init_total_ms(ss_init_ms),
		"boot_runtimes" = GLOB.total_runtimes,
		"recipe_planets" = CONFIG_GET(flag/rustdream_recipe_planets),
		"classic_recipes" = CONFIG_GET(flag/rustdream_classic_recipes),
		"native_lighting" = CONFIG_GET(number/rustdream_native_lighting),
		"planets" = results,
		"errors" = errors,
	)
	for(var/spec_name in planets)
		results += list(dump_one_planet(spec_name, errors))
		rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	report["total_runtimes"] = GLOB.total_runtimes
	report["passed"] = !length(errors)
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	log_world("rustdream_bench: planet_dump complete ([length(results)] planet(s), [length(errors)] error(s))")
	sleep(2)
	shutdown()
#endif
