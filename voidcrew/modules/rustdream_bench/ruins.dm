#ifdef RUSTDREAM_BENCH
/// Same location and seed in two fresh processes. The template's full post-load work is timed.
/datum/controller/subsystem/rustdream_bench/proc/rd_compare_ruins(native)
	var/list/manifest = json_decode(file2text("data/rd-ruins.json"))
	var/list/by_file = list()
	var/list/inventory = list()
	for(var/key in SSmapping.ruins_templates)
		var/datum/map_template/ruin/ruin = SSmapping.ruins_templates[key]
		by_file[ruin.suffix] = ruin
		if(!isnull(ruin.rd_area_paths) || ruin.rd_fallback_reason)
			inventory += list(list(ruin.mappath, ruin.rd_fallback_reason))
	rustg_file_write(json_encode(inventory), "[out_dir]/inventory.json")
	var/list/registrations = list()
	for(var/theme in list(ZTRAIT_LAVA_RUINS, ZTRAIT_ICE_RUINS, ZTRAIT_JUNGLE_RUINS, ZTRAIT_BEACH_RUINS, ZTRAIT_WASTELAND_RUINS))
		var/list/themed = SSmapping.themed_ruins[theme]
		for(var/key in themed)
			var/datum/map_template/ruin/ruin = themed[key]
			registrations += list(list("[ruin.type]", ruin.mappath, ruin.rd_fallback_reason))
	rustg_file_write(json_encode(registrations), "[out_dir]/registrations.json")
	var/datum/planet/lava/definition = new
	var/list/recipe = definition.rd_spec(2)
	if(!recipe)
		CRASH("Could not export lava recipe")
	var/full_handle = RD_CALL("rd_planet_define")(recipe)
	var/full_job = RD_CALL("rd_planet_submit")(full_handle, list("seed"=42101, "width"=123, "height"=123, "band"=1, "deadline"=null))
	if(!full_job || rd_job_wait(full_job) != RD_JOB_DONE)
		CRASH("Full lava placement job failed")
	var/list/info = RD_CALL("rd_planet_info")(full_job)
	var/list/placements = RD_CALL("rd_planet_take")(full_job, "ruins", 10000)
	rustg_file_write(json_encode(list("count"=info["ruins"], "plan_ms"=info["ruin_plan_ms"], "gen_ms"=info["gen_ms"], "rows"=placements)), "[out_dir]/lava-plan.json")
	RD_CALL("rd_job_free")(full_job)
	recipe["dock_strip_rows"] = 0
	recipe["tile_classes"] = list()
	recipe["rivers"] = null
	var/pad_width = 24
	var/pad_height = 24
	for(var/name in manifest)
		var/datum/map_template/ruin/ruin = by_file[name]
		if(!ruin)
			CRASH("Missing real ruin [name]")
		pad_width += ruin.width + 2
		pad_height = max(pad_height, ruin.height + 24)
	var/datum/turf_reservation/pad = SSmapping.request_turf_block_reservation(pad_width, pad_height, turf_type_override = /turf/open/space/basic, requester = "Ruin comparison")
	if(!pad)
		CRASH("No comparison pad")
	var/turf/start = pad.bottom_left_turfs[1]
	var/x_offset = 0
	for(var/name in manifest)
		var/datum/map_template/ruin/ruin = by_file[name]
		var/turf/origin = locate(start.x + x_offset, start.y, start.z)
		x_offset += ruin.width + 2
		var/list/row_spec = list("type" = ruin.type, "id" = ruin.id, "width" = ruin.width, "height" = ruin.height,
			"cost" = 1, "mineral_cost" = 0, "weight" = 1, "duplicates" = FALSE, "forced" = TRUE,
			"unpickable" = FALSE, "exclude" = list(), "linked" = list())
		recipe["ruins"] = list("budget" = 1, "mineral_budget" = 0, "templates" = list(row_spec))
		var/handle = RD_CALL("rd_planet_define")(recipe)
		var/job = RD_CALL("rd_planet_submit")(handle, list("seed" = 7391, "width" = 45 + 2*round(ruin.width/2),
			"height" = 45 + 2*round(ruin.height/2), "band" = 0, "deadline" = null))
		if(!job || rd_job_wait(job) != RD_JOB_DONE)
			CRASH("Failed ruin plan for [name]")
		var/list/rows = RD_CALL("rd_planet_take")(job, "ruins", 2)
		if(length(rows) != 1)
			CRASH("Unexpected placement count for [name]")
		var/list/row = rows[1]
		var/turf/corner = locate(origin.x+row[1], origin.y+row[2], origin.z)
		var/turf/top = locate(corner.x+ruin.width-1, corner.y+ruin.height-1, corner.z)
		var/list/tiles = block(corner,top)
		// Start on initialized planetary ground with a one-tile neighbor ring.
		var/area/overmap_encounter/planetoid/lava/surface = new
		for(var/turf/tile as anything in CORNER_BLOCK_OFFSET(corner, ruin.width+2, ruin.height+2, -1,-1))
			tile.change_area(tile.loc,surface)
			tile.ChangeTurf(/turf/open/misc/asteroid/basalt/lava_land_surface, flags = CHANGETURF_IGNORE_AIR)
		log_world("Ruin comparison starting [name]")
		rand_seed(7401)
		planet_ruin_area_instancing_begin(corner.z)
		var/errors = GLOB.total_runtimes
		var/native_before = ruin.rd_native_loads
		var/reason = ruin.rd_fallback_reason
		if(mode == "ruin_trial" && !isnull(ruin.rd_area_paths))
			ruin.rd_fallback_reason = null
		var/began = rustg_time_milliseconds("ruin")
		var/list/bounds = native ? ruin.rd_load_planned(job, 1, origin, row) : ruin.load(corner)
		var/ms = rustg_time_milliseconds("ruin") - began
		ruin.rd_fallback_reason = reason
		planet_ruin_area_instancing_end(corner.z)
		if(!length(bounds))
			CRASH("No load bounds for [name]")
		var/list/cells = list()
		var/list/area_ids = list()
		var/objects = 0
		for(var/turf/tile as anything in tiles)
			var/area/a = tile.loc
			if(!(a in area_ids))
				area_ids[a] = length(area_ids)+1
			var/list/contents = list()
			for(var/atom/movable/item in tile)
				var/list/fields = list()
				for(var/field in item.vars)
					if(field != "vars")
						fields[field] = rd_ruin_dump_value(item.vars[field])
				contents += list(list("[item.type]", fields))
				objects++
			cells += list(list("[tile.type]", "[a.type]", area_ids[a], contents))
		rustg_file_write(json_encode(cells), "[out_dir]/[name].json")
		text2file(json_encode(list("file"=name, "native"=ruin.rd_native_loads > native_before,
			"ms"=ms, "tiles"=length(tiles), "objects"=objects, "errors"=GLOB.total_runtimes-errors)), "[out_dir]/times.jsonl")
		RD_CALL("rd_job_free")(job)
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()

/proc/rd_ruin_dump_value(v, depth = 0)
	if(isnull(v) || isnum(v))
		return v
	if(islist(v))
		var/list/items = list()
		if(depth >= 5)
			return list("list",length(v))
		for(var/key in v)
			var/assoc = isnum(key) || isnull(key) ? null : v[key]
			items += list(list(rd_ruin_dump_value(key,depth+1),rd_ruin_dump_value(assoc,depth+1)))
		return list("list",items)
	if(ispath(v))
		return list("path","[v]")
	if(isfile(v))
		return list("file","[v]")
	if(istext(v))
		return list("text",v)
	if(ismovable(v) || isturf(v))
		var/atom/a = v
		return list("atom","[a.type]",a.x,a.y,a.z)
	if(istype(v,/datum))
		var/datum/d = v
		return list("datum","[d.type]")
	return list("value","[v]")
#endif
