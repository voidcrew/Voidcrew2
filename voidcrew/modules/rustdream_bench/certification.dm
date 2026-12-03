#ifdef RUSTDREAM_BENCH
/// Use one DMB for both engines: the worker hash includes compiled type IDs.
/datum/controller/subsystem/rustdream_bench/proc/run_image_certification()
	var/list/report = list("mode" = mode, "level_certify" = rd_has("level_certify"), "classic_classes" = length(rd_local_image_classes()),
		"subsystem_init_total_ms" = subsystem_init_total_ms(collect_subsystem_init_times()))
	try
		if(mode == "certification_ice")
			measure_certification_ice(report)
		else
			probe_certification_classes(report)
	catch(var/exception/problem)
		report["error"] = "[problem]"
	rustg_file_write(json_encode(report), "[out_dir]/summary.json")
	rustg_file_write("done", "[out_dir]/done.txt")
	sleep(2)
	shutdown()

/datum/controller/subsystem/rustdream_bench/proc/measure_certification_ice(list/report)
	var/obj/structure/overmap/planet/contact = find_or_spawn_planet("ice")
	contact.zone_band = zone_band
	contact.preserve_level = TRUE
	rand_seed(base_seed)
	rustg_time_reset("bench_build")
	var/start = rustg_time_milliseconds("bench_build")
	var/datum/rd_planet_plan/plan = contact.rd_prepare_plan(base_seed)
	if(!plan?.await_worker())
		throw EXCEPTION("Ice worker unavailable")
	var/list/info = RD_CALL("rd_planet_info")(plan.job)
	report["job_hash"] = info["hash"]
	report["width"] = info["width"]
	report["height"] = info["height"]
	report["seed"] = plan.seed
	var/error = contact.load_level()
	report["dockable_ms"] = rustg_time_milliseconds("bench_build") - start
	report["slot"] = contact.footprint?.slot_index
	report["dockable"] = !!(!error && contact.loaded && contact.rd_native_ground && contact.footprint?.contains_turf(contact.reserve_dock?.loc) && contact.footprint.contains_turf(contact.reserve_dock_secondary?.loc))
	if(!report["dockable"] || !report["slot"])
		throw EXCEPTION("Ice landing did not reach both reserved docks in a packed slot")

/// A clean turf outside the legacy allowlist for bridge-row controls.
/turf/open/misc/dirt/dry/rd_probe_control

/datum/controller/subsystem/rustdream_bench/proc/probe_certification_classes(list/report)
	if(!rd_has("level_certify") || !rd_has("probe"))
		throw EXCEPTION("Certification probe requires both engine capabilities")
	var/list/fixtures = list()
	report["fixtures"] = fixtures
	var/turf/control = /turf/open/misc/dirt/dry/rd_probe_control
	// Deliberately optimistic verdict. Each raw row must independently fail in Rust.
	for(var/field in list("_listen_lookup", "light", "stray_fixture_var", "icon_state", "valid"))
		var/list/row = list("flags_1" = initial(control.flags_1) | INITIALIZED_1)
		if(field == "icon_state")
			row[field] = "undeclared"
		else if(field != "valid")
			row[field] = TRUE
		var/list/trace = list("type" = "[control]", "requested" = 2, "completed" = 2, "row" = row,
			"observed" = list(), "reasons" = list(), "other" = list(), "verdict" = "image")
		fixtures[field] = RD_CALL("rd_class_certify")(control, list("evidence" = "probe", "probe" = trace))
	var/list/paths = list(/turf/open/misc/mycelial/canopy_loam, /turf/open/misc/mycelial/canopy_moss,
		/turf/open/misc/mycelial/canopy_stone, /turf/open/misc/mycelial/amber_meadow, /turf/open/misc/mycelial/humus_loam,
		/turf/open/misc/mycelial/gloom_lichen, /turf/open/misc/mycelial/crystal_terrace, /turf/open/misc/mycelial/abyss_basalt,
		/turf/open/misc/mycelial/sanctum_floor, /turf/open/misc/mycelial/spore_carpet,
		/turf/closed/mineral/mycelial/terrace, /turf/closed/mineral/mycelial/abyss)
	var/datum/rd_certified_class/group = new(paths)
	var/list/classes = list()
	report["classes"] = classes
	for(var/turf/path as anything in paths)
		var/list/trace = rd_probe_class(path, 2, group)
		var/result = RD_CALL("rd_class_certify")(path, list("evidence" = group.evidence, "icon_states" = group.icon_states, "probe" = trace))
		var/list/row = list()
		for(var/field in trace["row"])
			row[field] = rd_probe_value(trace["row"][field])
		trace["row"] = row
		trace["certification"] = result
		classes["[path]"] = trace
		world.log << "Image certification [path]: [result]"
		rustg_file_write(json_encode(classes), "[out_dir]/classes.json")
#endif
