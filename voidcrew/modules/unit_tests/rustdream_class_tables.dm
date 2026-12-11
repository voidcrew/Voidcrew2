/// The engine paints certified terrain from two hand-kept tables instead of running each turf's
/// Initialize: rd_class_declarations() (icon states and which states emit light) and
/// rd_icon_variants() (the states the worker draws from). Roll every certified turf for real and
/// check both tables against what Initialize actually produced, so editing a turf's icon roll or
/// its light cases without the tables fails here instead of silently on engine-built planets.
/// The engine's own copy of the historical classes (rd_legacy_class_table) must match too.
/datum/unit_test/rustdream_class_tables
	/// Rolls per class. The rarest state measured is about 1 in 87 (15% variance over 13 states).
	var/trials = 1000

/datum/unit_test/rustdream_class_tables/Run()
	var/turf/spot = run_loc_floor_bottom_left
	var/original_type = spot.type
	var/list/groups = rd_class_declarations()
	rand_seed(20261203)
	for(var/turf/path as anything in groups)
		var/datum/rd_certified_class/group = groups[path]
		var/default_state = initial(path.icon_state)
		var/list/declared = group.icon_states?.Copy() || list(default_state)
		var/list/emitting = group.emitting?.Copy() || list()

		// The two tables must name the same states.
		var/list/drawn = list()
		for(var/list/variant as anything in rd_icon_variants(path))
			drawn |= variant[2]
		if(!length(drawn))
			drawn += default_state
		if(length(declared ^ drawn))
			TEST_FAIL("[path]: rd_class_declarations() and rd_icon_variants() disagree on [jointext(declared ^ drawn, ", ")].")
		if(length(emitting - declared))
			TEST_FAIL("[path]: emitting states [jointext(emitting - declared, ", ")] are not declared icon states.")

		// Roll the real turf.
		var/smoothed = initial(path.smoothing_flags) & USES_SMOOTHING
		var/list/seen = list()
		var/list/lit = list()
		var/list/other_types = list()
		var/previous_probing = GLOB.rd_probing_class
		GLOB.rd_probing_class = TRUE
		for(var/i in 1 to trials)
			spot = spot.ChangeTurf(path)
			if(spot.type != path)
				other_types |= spot.type
				continue
			seen[spot.icon_state] = TRUE
			if(spot.light_range > 0 && spot.light_power)
				lit[spot.icon_state] = TRUE
		spot = spot.ChangeTurf(original_type)
		GLOB.rd_probing_class = previous_probing
		if(!length(seen))
			TEST_FAIL("[path] never stayed itself in [trials] rolls (became [jointext(other_types, ", ")]).")
			continue
		if(length(lit - emitting))
			TEST_FAIL("[path]: states [jointext(lit - emitting, ", ")] emit light but are not in the emitting table.")
		if(length(emitting - lit))
			TEST_FAIL("[path]: emitting table entries [jointext(emitting - lit, ", ")] never emitted light in [trials] rolls.")
		// Smoothed classes take their icon state from the junction, after Initialize.
		if(smoothed)
			continue
		if(length(seen - declared))
			TEST_FAIL("[path]: Initialize produced [jointext(seen - declared, ", ")], missing from the tables.")
		if(length(declared - seen))
			TEST_FAIL("[path]: table entries [jointext(declared - seen, ", ")] never appeared in [trials] rolls.")
	rand_seed(world.timeofday + REALTIMEOFDAY)
	if(rd_has("level_legacy_table"))
		check_engine_copy(groups)

/// The engine keeps its own copy of the historical classes for worlds that never certify
/// theirs. It must match rd_class_declarations() exactly.
/datum/unit_test/rustdream_class_tables/proc/check_engine_copy(list/groups)
	var/list/engine = RD_CALL("rd_legacy_class_table")()
	if(!islist(engine))
		TEST_FAIL("rd_legacy_class_table returned [engine].")
		return
	var/list/expected = list()
	for(var/turf/path as anything in groups)
		var/datum/rd_certified_class/group = groups[path]
		if(group.legacy_version)
			expected += "[path]"
	if(length(expected ^ engine))
		TEST_FAIL("The engine's legacy class list and rd_class_declarations() disagree on [jointext(expected ^ engine, ", ")].")
	for(var/path_text in engine)
		var/datum/rd_certified_class/group = groups[text2path(path_text)]
		if(!group)
			continue
		var/list/row = engine[path_text]
		var/list/states = row["states"]
		if(isnull(group.icon_states) != isnull(states))
			TEST_FAIL("[path_text]: the engine copy [states ? "lists icon states" : "accepts any icon state"], the game table [group.icon_states ? "lists them" : "does not"].")
		else if(states && length(states ^ group.icon_states))
			TEST_FAIL("[path_text]: engine copy and game table disagree on icon states [jointext(states ^ group.icon_states, ", ")].")
		var/list/emitting = group.emitting || list()
		var/list/engine_emitting = row["emitting"]
		if(length(engine_emitting ^ emitting))
			TEST_FAIL("[path_text]: engine copy and game table disagree on emitting states [jointext(engine_emitting ^ emitting, ", ")].")
