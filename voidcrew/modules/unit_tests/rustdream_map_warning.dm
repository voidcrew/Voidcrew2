/// Exercise both the map reader (New) and the separate template initialization pass.
/obj/effect/rd_map_warning_new/New()
	. = ..()
	var/datum/unit_test/rd_map_warning/test = GLOB.current_test
	if(istype(test))
		var/atom/missing
		test.new_line = __LINE__ + 1
		name = missing.name

/obj/effect/rd_map_warning_init/Initialize(mapload)
	. = ..()
	var/datum/unit_test/rd_map_warning/test = GLOB.current_test
	if(istype(test))
		test.init_line = __LINE__ + 1
		stack_trace("Expected map warning fixture")

/datum/unit_test/rd_map_warning
	var/new_line
	var/init_line

/// The runner counts every reported runtime. Excuse only these fixture source lines.
/datum/unit_test/rd_map_warning/Fail(reason, file, line)
	if(findtext(reason, "Runtime in ") && findtext(file, "rustdream_map_warning.dm") && (line == new_line || line == init_line))
		GLOB.total_runtimes--
		return
	return ..()

/datum/unit_test/rd_map_warning/Run()
	var/turf/origin = get_step(run_loc_floor_bottom_left, NORTHEAST)
	run_stamp(origin)

	// Give a second rectangle an actual planet budget, including pipe and smoothing holds.
	origin = get_step(origin, NORTH)
	var/obj/structure/overmap/planet/jungle/contact = allocate(/obj/structure/overmap/planet/jungle, SSovermap.get_unused_overmap_square())
	var/datum/map_footprint/site = allocate(/datum/map_footprint, null, null, 1, contact)
	site.z_value = origin.z
	site.set_rect(origin.x, origin.y, 4, 1)
	site.level = SSmapping.z_list[origin.z]
	site.level.add_footprint(site)
	contact.footprint = site
	var/datum/rd_planet_plan/budget = contact.rd_begin_ruins()
	budget.ruin_smoothing = list()
	run_stamp(origin, budget)
	var/left_receipts = length(budget.template_loads) + length(budget.ruin_smoothing)
	contact.rd_end_ruins()
	contact.footprint = null
	site.detach_level()
	TEST_ASSERT_EQUAL(left_receipts, 0, "The stamp kept its deferred or smoothing receipt.")
	TEST_ASSERT_NULL(rd_template_budget(origin), "The planet's budget survived the stamp.")

/datum/unit_test/rd_map_warning/proc/run_stamp(turf/origin, datum/rd_planet_plan/budget)
	var/datum/map_template/template = allocate(/datum/map_template)
	var/pipe_type = /obj/machinery/atmospherics/components/unary/vent_scrubber
	var/marker_type = /obj/item/crowbar
	var/map_text = {"\"a\" = ([marker_type],/turf/template_noop,/area/template_noop)
\"b\" = (/obj/effect/rd_map_warning_new,/turf/template_noop,/area/template_noop)
\"c\" = ([pipe_type],/obj/effect/rd_map_warning_init,/turf/template_noop,/area/template_noop)
\"d\" = ([marker_type],/turf/template_noop,/area/template_noop)

(1,1,1) = {\"
abcd
\"}
"}
	var/datum/parsed_map/reader = new(map_text)
	template.cached_map = reader
	template.width = 4
	template.height = 1
	template.returns_created_atoms = TRUE
	var/loading_before = Master.map_loading
	var/source_before = SSatoms.get_initialized_source()
	var/batches_before = length(SSatoms.rd_init_batches)
	new_line = null
	init_line = null
	var/list/bounds = template.load(origin)
	TEST_ASSERT_EQUAL(Master.map_loading, loading_before, "Master retained the map loader.")
	TEST_ASSERT_NULL(Master.rd_map_reader, "The map reader still owns the preloader.")
	TEST_ASSERT_NULL(reader.rd_budget, "Reader retained its planet budget.")
	TEST_ASSERT_EQUAL(SSatoms.get_initialized_source(), source_before, "Leaked atom initialization source.")
	TEST_ASSERT_EQUAL(length(SSatoms.rd_init_batches), batches_before, "Leaked atom initialization receipt.")
	TEST_ASSERT_NOTNULL(bounds, "A warning aborted the load.")
	TEST_ASSERT(new_line && init_line, "Both the constructor and initializer must have run.")
	var/turf/pipe_tile = locate(origin.x + 2, origin.y, origin.z)
	var/obj/machinery/atmospherics/pipe = locate(pipe_type) in pipe_tile
	TEST_ASSERT_NOTNULL(pipe, "Missing mapped scrubber.")
	TEST_ASSERT_EQUAL(pipe.rd_template_atmos_pending, 0, "The scrubber still holds a template pipe reservation.")
	for(var/turf/tile as anything in list(origin, locate(origin.x + 3, origin.y, origin.z)))
		var/obj/item/crowbar/marker = locate() in tile
		TEST_ASSERT(marker && (marker.flags_1 & INITIALIZED_1) && (marker in template.created_atoms), "Missing initialized marker at [tile.x],[tile.y].")
