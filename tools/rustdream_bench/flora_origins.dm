// This file is included only by the standalone audit DME. Each alias is a new
// direct child so structure-ancestry and the radius-seven checks still match.
/obj/effect/decal/cleanable/greenglow/rd_flora_origin
/obj/structure/flora/cactus/rd_flora_origin
/obj/structure/girder/rd_flora_origin

SUBSYSTEM_DEF(rd_flora_origins)
	name = "RustDream flora roll audit"
	flags = SS_NO_FIRE
	init_stage = INITSTAGE_MAX

/datum/controller/subsystem/rd_flora_origins/Initialize()
	Master.sleep_offline_after_initializations = FALSE
	SSticker.timeLeft = -1
	SSticker.delay_end = TRUE
	SSticker.roundend_check_paused = TRUE
	INVOKE_ASYNC(src, PROC_REF(run_trials))
	return SS_INIT_SUCCESS

/datum/controller/subsystem/rd_flora_origins/proc/run_trials()
	UNTIL(Master.init_stage_completed >= INITSTAGE_MAX && SSticker.current_state >= GAME_STATE_PREGAME)
	var/list/configuration = json_decode(rustg_file_read("data/rustdream_bench_job.json"))
	var/destination = configuration["out_dir"]
	rd_bench_write_mineral_defaults(destination)
	var/list/aliases = list(
		/obj/effect/decal/cleanable/greenglow = /obj/effect/decal/cleanable/greenglow/rd_flora_origin,
		/obj/structure/flora/cactus = /obj/structure/flora/cactus/rd_flora_origin,
		/obj/structure/girder = /obj/structure/girder/rd_flora_origin)
	var/job
	try
		var/datum/planet/wasteland/definition = new
		var/list/spec = definition.rd_spec(2)
		qdel(definition)
		for(var/list/biome as anything in spec["biomes"])
			var/list/original = biome["flora"]
			var/list/tagged = list()
			for(var/spawn_type in original)
				// Keep position and weight; only change the returned type for flora.
				var/result_type = aliases[spawn_type] || spawn_type
				tagged[result_type] = original[spawn_type]
			biome["flora"] = tagged
		var/handle = RD_CALL("rd_planet_define")(spec)
		if(!handle)
			throw EXCEPTION("Tagged recipe rejected")
		for(var/list/trial as anything in configuration["trials"])
			if(trial["planet"] != "wasteland" || trial["size"] != 123)
				throw EXCEPTION("Unexpected origin replay request")
			job = RD_CALL("rd_planet_submit")(handle, list("width" = 123, "height" = 123, "seed" = trial["seed"], "band" = ZONE_YELLOW - ZONE_GREEN, "deadline" = null))
			if(!job || rd_job_wait(job) != RD_JOB_DONE)
				throw EXCEPTION("Tagged generation failed")
			var/list/record = trial.Copy()
			var/list/placements = list()
			while(TRUE)
				var/list/batch = RD_CALL("rd_planet_take")(job, "objects", 256)
				if(!length(batch))
					break
				for(var/list/entry as anything in batch)
					placements += list(list(entry[1], entry[2], "[entry[4]]"))
			record["objects"] = placements
			var/list/info = RD_CALL("rd_planet_info")(job)
			record["gen_ms"] = info["gen_ms"]
			RD_CALL("rd_job_free")(job)
			job = null
			rustg_file_append("[json_encode(record)]\n", "[destination]/samples.ndjson")
		rustg_file_write("done", "[destination]/done.txt")
	catch(var/exception/problem)
		if(job)
			RD_CALL("rd_job_free")(job)
		rustg_file_write("[problem]", "[destination]/error.txt")
	shutdown()
