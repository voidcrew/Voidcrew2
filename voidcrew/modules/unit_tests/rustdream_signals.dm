/datum/rd_signal_dummy
	var/index = 0

/datum/rd_signal_dummy/proc/heard(datum/source)
	SIGNAL_HANDLER
	return NONE

/// The engine's signal removal leaves the same tables as the DM procs, entry for entry and in the same order.
/datum/unit_test/rustdream_signals
	var/static/list/signal_names = list("rd_test_a", "rd_test_b", "rd_test_c", "rd_test_d")

/datum/unit_test/rustdream_signals/Run()
	if(!rd_has("signals"))
		return
	var/was_native = rd_native_signals
	for(var/round in 1 to 150)
		if(!compare_round(round))
			break
	range_detector()
	rd_native_signals = was_native

/// Two copies of the same datums take the same random calls, one through the engine.
/datum/unit_test/rustdream_signals/proc/compare_round(round)
	var/list/by_dm = list()
	var/list/by_engine = list()
	for(var/i in 1 to 7)
		for(var/list/side in list(by_dm, by_engine))
			var/datum/rd_signal_dummy/dummy = new
			dummy.index = i
			side += dummy
	var/list/log = list()
	for(var/step in 1 to 90)
		var/listener = rand(1, 7)
		var/target = rand(1, 7)
		var/list/names = list(pick(signal_names))
		var/choice = rand(1, 12)
		if(choice >= 11)
			names |= pick(signal_names)
			names |= pick(signal_names)
		var/list/targets = list(target, rand(1, 7), rand(1, 7))
		log += "[choice]:[listener]>[choice == 10 ? targets.Join("+") : target]:[names.Join("+")]"
		for(var/list/side in list(by_dm, by_engine))
			rd_native_signals = (side == by_engine)
			var/datum/rd_signal_dummy/hearer = side[listener]
			var/datum/rd_signal_dummy/sender = side[target]
			switch(choice)
				if(1 to 7)
					hearer.RegisterSignal(sender, names[1], TYPE_PROC_REF(/datum/rd_signal_dummy, heard), override = TRUE)
				if(8)
					hearer.UnregisterSignal(sender, names[1])
				if(9)
					if(step % 3 == 0)
						hearer._clear_signal_refs()
				if(10)
					var/done = RD_SIGNAL_UNREGISTER(hearer, list(side[targets[1]], side[targets[2]], side[targets[3]]), names)
					for(var/i in done + 1 to 3)
						hearer.UnregisterSignal(side[targets[i]], names)
				else
					hearer.UnregisterSignal(sender, names)
		var/expected = describe(by_dm)
		var/found = describe(by_engine)
		if(expected != found)
			TEST_FAIL("Round [round] step [step] ([log.Join(" ")]): DM left [expected], the engine left [found].")
			return FALSE
	return TRUE

/datum/unit_test/rustdream_signals/proc/describe(list/side)
	var/list/out = list()
	for(var/datum/rd_signal_dummy/dummy as anything in side)
		var/list/heard = list()
		for(var/name in dummy._listen_lookup)
			var/listeners = dummy._listen_lookup[name]
			var/list/who = list()
			for(var/datum/rd_signal_dummy/listener as anything in (islist(listeners) ? listeners : list(listeners)))
				who += listener.index
			heard += "[name]=[islist(listeners) ? "list" : "one"]([who.Join(",")])"
		var/list/mine = list()
		for(var/datum/rd_signal_dummy/target as anything in dummy._signal_procs)
			var/list/row = dummy._signal_procs[target]
			mine += "[target.index]=([row.Join(",")])"
		out += "[dummy.index]{[isnull(dummy._listen_lookup) ? "null" : heard.Join(" ")]|[isnull(dummy._signal_procs) ? "null" : mine.Join(" ")]}"
	return out.Join(" ")

/// A range detector leaves nothing behind on its turfs, and another detector over the same turfs still works.
/datum/unit_test/rustdream_signals/proc/range_detector()
	var/turf/center = run_loc_floor_bottom_left
	for(var/native in list(FALSE, TRUE))
		rd_native_signals = native
		var/obj/item/pen/first = allocate(/obj/item/pen, center)
		var/obj/item/pen/second = allocate(/obj/item/pen, center)
		var/list/connections = list(COMSIG_ATOM_ENTERED = TYPE_PROC_REF(/atom, update_appearance), COMSIG_ATOM_EXITED = TYPE_PROC_REF(/atom, update_appearance))
		first.AddComponent(/datum/component/connect_range, first, connections, 2)
		second.AddComponent(/datum/component/connect_range, second, connections, 2)
		qdel(first)
		for(var/turf/tile as anything in RANGE_TURFS(2, center))
			for(var/name in connections)
				var/heard = tile._listen_lookup?[name]
				if(islist(heard) ? (first in heard) : heard == first)
					TEST_FAIL("[native ? "Engine" : "DM"]: a deleted detector still listens for [name] on [tile.x],[tile.y].")
				if(islist(heard) ? !(second in heard) : heard != second)
					TEST_FAIL("[native ? "Engine" : "DM"]: the other detector lost [name] on [tile.x],[tile.y].")
		qdel(second)
