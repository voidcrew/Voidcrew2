// Compiled with the existing headless benchmark. Each line is one independent build.
#if defined(RUSTDREAM_BENCH) || defined(RUSTDREAM_FLORA_ORIGINS)
/// Special veins carry their ore in the replacement class rather than the worker column.
/proc/rd_bench_write_mineral_defaults(destination)
	var/list/minerals = list()
	for(var/turf/closed/mineral/rock as anything in subtypesof(/turf/closed/mineral))
		var/mineral = initial(rock.mineralType)
		if(mineral)
			minerals["[rock]"] = "[mineral]"
	rustg_file_write(json_encode(minerals), "[destination]/mineral_defaults.json")
#endif

#ifdef RUSTDREAM_BENCH

/datum/controller/subsystem/rustdream_bench/proc/distribution_site(kind, turf/site, spawn_type)
	if(isnull(distribution_sites) || !distribution_contact?.footprint?.contains_turf(site))
		return
	var/list/sites = distribution_sites[kind]
	sites += list(list(site.x, site.y, "[spawn_type]"))

/// Snapshot the same cells just before each subsequent materialized stage. Ruins,
/// rivers and object initializers can each consume rock and change final turf classes.
/datum/controller/subsystem/rustdream_bench/proc/distribution_counts(datum/map_footprint/fp)
	var/list/turfs = list()
	var/list/ore = list()
	var/rivers = 0
	for(var/turf/tile as anything in fp.get_block())
		var/path = "[tile.type]"
		turfs[path] = (turfs[path] || 0) + 1
		if(ismineralturf(tile))
			var/turf/closed/mineral/rock = tile
			if(rock.mineralType)
				var/ore_path = "[rock.mineralType]"
				ore[ore_path] = (ore[ore_path] || 0) + 1
		if(tile.planet_river)
			rivers++
	return list("turf" = turfs, "ore" = ore, "river" = rivers)

/datum/controller/subsystem/rustdream_bench/proc/distribution_plan(datum/planet/definition, size, seed)
	var/handle = definition.rd_type_handle(2)
	if(!handle)
		throw EXCEPTION("Could not define v2 for [definition.type]")
	var/job = RD_CALL("rd_planet_submit")(handle, list("width" = size, "height" = size, "seed" = seed, "band" = zone_band - ZONE_GREEN, "deadline" = null))
	if(!job)
		throw EXCEPTION("Could not submit [definition.type] [size] seed [seed]")
	var/list/record
	try
		if(rd_job_wait(job) != RD_JOB_DONE)
			throw EXCEPTION("Generation failed for [definition.type] [size] seed [seed]")
		var/list/info = RD_CALL("rd_planet_info")(job)
		if(info["width"] != size || info["height"] != size || info["levels"] != 1 || isnull(info["objects"]))
			throw EXCEPTION("Invalid v2 info for [definition.type]")
		record = list("gen_ms" = info["gen_ms"], "hash" = info["hash"])
		if(size == 123)
			record["dump"] = RD_CALL("rd_planet_dump")(job)
			var/list/sites = list()
			for(var/kind in list("objects", "mobs", "spawners", "megafauna", "anomalies"))
				var/list/points = list()
				while(TRUE)
					var/list/batch = RD_CALL("rd_planet_take")(job, kind, 256)
					if(!length(batch))
						break
					for(var/list/entry as anything in batch)
						if(length(entry) != 4 || entry[3] != 1 || !ispath(entry[4]))
							throw EXCEPTION("Invalid [kind] entry for [definition.type]")
						points += list(list(entry[1], entry[2], "[entry[4]]"))
				sites[kind] = points
			record["sites"] = sites
	catch(var/exception/problem)
		RD_CALL("rd_job_free")(job)
		throw problem
	RD_CALL("rd_job_free")(job)
	return record

/datum/controller/subsystem/rustdream_bench/proc/distribution_live(planet_key, seed)
	var/obj/structure/overmap/planet/target = find_or_spawn_planet(planet_key)
	if(!target)
		return list("error" = "Missing [planet_key] contact")
	target.zone_band = zone_band
	target.preserve_level = FALSE
	target.cancel_despawn_timer()
	distribution_sites = list("flora" = list(), "features" = list(), "mobs" = list(), "spawners" = list(), "megafauna" = list(), "anomalies" = list())
	distribution_installs = 0
	distribution_terrain_seed = null
	distribution_contact = target
	distribution_stages = list()
	var/runtimes_before = GLOB.total_runtimes
	// A fresh RustDream world otherwise starts its VM RNG at the same default.
	// WP-09 draws its terrain seed and the subsequent game code makes its own rolls.
	rand_seed(seed)
	var/load_result = target.load_level()
	distribution_contact = null
	if(load_result || !target.footprint || distribution_installs != 1)
		return list("error" = "[planet_key] load result [load_result], native terrain installs [distribution_installs]")
	var/datum/map_footprint/fp = target.footprint
	if(fp.get_width() != 123 || fp.get_height() != 123)
		return list("error" = "Unexpected footprint for [planet_key]")
	var/list/audit = audit_footprint(fp)
	var/list/record = list("turf" = audit["turf_types"], "ore" = audit["ore_walls_by_type"],
		"special" = audit["special_mineral_turfs"], "river" = audit["river_turfs"],
		"sites" = distribution_sites, "native_installs" = distribution_installs,
		"build_runtimes" = GLOB.total_runtimes - runtimes_before, "terrain_seed" = distribution_terrain_seed)
	// Include noop micro-ruins. Their area can still be the generated planet surface.
	var/list/ruin_cells = list()
	var/list/ruin_turfs = list()
	for(var/obj/effect/landmark/ruin/mark as anything in GLOB.ruin_landmarks)
		var/turf/center = get_turf(mark)
		if(!fp.contains_turf(center) || !mark.ruin_template)
			continue
		for(var/turf/tile as anything in mark.ruin_template.get_affected_turfs(center, centered = TRUE))
			if(!fp.contains_turf(tile) || ruin_cells[tile])
				continue
			ruin_cells[tile] = TRUE
			var/path = "[tile.type]"
			ruin_turfs[path] = (ruin_turfs[path] || 0) + 1
	record["ruin_turfs"] = ruin_turfs
	record["before_stage"] = distribution_stages
	distribution_stages = null
	distribution_sites = null
	target.cancel_despawn_timer()
	if(!target.unload_level())
		return list("error" = "Could not unload [planet_key]")
	return record

/// Diagnostic only. Reuse the actual native terrain seed to separate differences in the
/// initial class mix from later ruin, ore, river and population effects.
/datum/controller/subsystem/rustdream_bench/proc/distribution_seed_dump(datum/planet/definition, version, seed)
	var/handle = definition.rd_type_handle(version)
	var/job = RD_CALL("rd_planet_submit")(handle, list("width" = 123, "height" = 123, "seed" = seed, "band" = zone_band - ZONE_GREEN, "deadline" = null))
	if(!job)
		return null
	var/summary
	try
		if(rd_job_wait(job) == RD_JOB_DONE)
			summary = RD_CALL("rd_planet_dump")(job)
	catch(var/exception/problem)
		log_world("rustdream distributions: paired v[version] dump failed: [problem]")
	RD_CALL("rd_job_free")(job)
	return summary

/datum/controller/subsystem/rustdream_bench/proc/run_planet_distributions()
	var/list/definitions = list("lava" = /datum/planet/lava, "ice" = /datum/planet/snow, "beach" = /datum/planet/beach, "jungle" = /datum/planet/jungle, "wasteland" = /datum/planet/wasteland)
	if(!rd_has("job") || !rd_has("planet"))
		rustg_file_write("The native terrain and job bridges must be active", "[out_dir]/error.txt")
		shutdown()
		return
	var/list/request = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
	rd_bench_write_mineral_defaults(out_dir)
	for(var/list/trial as anything in request["trials"])
		var/key = trial["planet"]
		var/size = trial["size"]
		var/seed = trial["seed"]
		var/rep = trial["rep"]
		var/list/record
		var/def_type = definitions[key]
		var/datum/planet/definition = new def_type
		if(mode == "compare_dm")
			// A catch around load_level would intercept ordinary nested ruin Initialize runtimes.
			record = distribution_live(key, seed)
			if(islist(record) && !record["error"])
				record["terrain_dump"] = distribution_seed_dump(definition, 1, record["terrain_seed"])
				record["paired_dump"] = distribution_seed_dump(definition, 2, record["terrain_seed"])
		else
			try
				record = distribution_plan(definition, size, seed)
			catch(var/exception/problem)
				record = list("error" = "[problem]")
			if(size == 123 && !record["error"])
				var/list/sets = list("flora" = list(), "features" = list())
				var/list/recipe = definition.rd_spec()
				for(var/list/biome_row as anything in recipe["biomes"])
					var/datum/biome/biome = SSmapping.biomes[biome_row["key"]]
					for(var/t in biome.flora_spawn_list)
						sets["flora"] |= "[t]"
					for(var/t in biome.feature_spawn_list)
						sets["features"] |= "[t]"
				record["object_tables"] = sets
		qdel(definition)
		if(!islist(record) || record["error"])
			rustg_file_write(record?["error"] || "Missing result for [key] trial [rep]", "[out_dir]/error.txt")
			shutdown()
			return
		record["mode"] = mode
		record["planet"] = key
		record["size"] = size
		record["rep"] = rep
		record["band"] = zone_band
		record["seed"] = seed
		rustg_file_append("[json_encode(record)]\n", "[out_dir]/samples.ndjson")
		log_world("rustdream distributions: [mode] [key] [size] rep [rep] completed")
	rustg_file_write("done", "[out_dir]/done.txt")
	shutdown()

#endif
