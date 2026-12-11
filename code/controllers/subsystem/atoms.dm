SUBSYSTEM_DEF(atoms)
	name = "Atoms"
	dependencies = list(
		/datum/controller/subsystem/processing/reagents,
		/datum/controller/subsystem/fluids,
		/datum/controller/subsystem/mapping,
		/datum/controller/subsystem/job,
	)
	flags = SS_NO_FIRE

	/// A stack of list(source, desired initialized state)
	/// We read the source of init changes from the last entry, and assert that all changes will come with a reset
	var/list/initialized_state = list()
	var/base_initialized

	var/list/late_loaders = list()
	/// VOIDCREW EDIT: a sleeping planet initialization owns its late callbacks and returned atoms.
	var/list/rd_init_batches = list()

	var/list/BadInitializeCalls = list()

	///initAtom() adds the atom its creating to this list iff InitializeAtoms() has been given a list to populate as an argument
	var/list/created_atoms

	/// Atoms that will be deleted once the subsystem is initialized
	var/list/queued_deletions = list()

	var/init_start_time

	#ifdef PROFILE_MAPLOAD_INIT_ATOM
	var/list/mapload_init_times = list()
	#endif

	initialized = INITIALIZATION_INSSATOMS

/datum/controller/subsystem/atoms/Initialize()
	init_start_time = world.time
	setupGenetics() //to set the mutations' sequence

	initialized = INITIALIZATION_INNEW_MAPLOAD
	InitializeAtoms()
	initialized = INITIALIZATION_INNEW_REGULAR

	return SS_INIT_SUCCESS

// VOIDCREW EDIT START - PR #123: ship systems and overmap integration.
/datum/controller/subsystem/atoms/proc/InitializeAtoms(list/atoms, list/atoms_to_return, datum/rd_planet_plan/rd_budget, datum/rd_template_load/rd_receipt)
	if(initialized == INITIALIZATION_INSSATOMS)
		return

	// Generate a unique mapload source for this run of InitializeAtoms
	var/static/uid = 0
	uid = (uid + 1) % (SHORT_REAL_LIMIT - 1)
	var/source = "subsystem init [uid]"
	set_tracked_initalized(INITIALIZATION_INNEW_MAPLOAD, source)

	// This may look a bit odd, but if the actual atom creation runtimes for some reason, we absolutely need to set initialized BACK
	if(!rd_receipt && rd_budget)
		rd_receipt = new(atoms_to_return)
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("init_atoms")
	var/wp244_prev_tag = SSrustdream_bench?.wp244_init_tag
	if(SSrustdream_bench?.wp244_cur_ruin)
		SSrustdream_bench.wp244_init_tag = "ruin"
#endif
	if(rd_receipt)
		rd_init_batches[source] = rd_receipt
		CreateAtoms(atoms, null, source, rd_budget)
		rd_init_batches -= source
	else
		CreateAtoms(atoms, atoms_to_return, source)
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.wp244_cur_ruin)
		SSrustdream_bench.wp244_init_tag = wp244_prev_tag
	SSrustdream_bench?.wp244_ruin_step_end("init_atoms")
#endif
	clear_tracked_initalize(source)
	SSicon_smooth.free_deferred(source)

	// VOIDCREW EDIT START: Give nested live template loads separate late-initialization queues.
#ifdef RUSTDREAM_BENCH
	SSrustdream_bench?.wp244_ruin_step_begin("late_init")
	if(SSrustdream_bench?.wp244_cur_ruin)
		SSrustdream_bench.wp244_init_tag = "ruin_late"
#endif
	while(length(rd_receipt ? rd_receipt.late : late_loaders))
		// Late callbacks can load another map. Give that load its own queue so it
		// cannot repeat or clear the callbacks this invocation is still processing.
		var/list/current_late_loaders = rd_receipt ? rd_receipt.late : late_loaders
		if(rd_receipt)
			rd_receipt.late = null
		else
			late_loaders = list()
		for(var/atom/A as anything in current_late_loaders)
	// VOIDCREW EDIT END
			//I hate that we need this
			if(rd_budget && (!rd_budget.build_owner_valid() || !rd_budget.check_budget())) // VOIDCREW EDIT: release cancelled late callbacks.
				break
			if(QDELETED(A))
				continue
#ifdef RUSTDREAM_BENCH
			var/rd_start_tick = world.time
			var/rd_start_usage = TICK_USAGE_REAL
			var/wp244_late_type = A.type
			if(SSrustdream_bench?.wp244_cur_ruin)
				SSrustdream_bench.wp244_cur_ruin["atoms_late"]++
#endif
			// VOIDCREW EDIT ADDITION START: only the owning template may lend its plan to a yielding spawn.
			if(rd_budget && istype(A, /obj/effect/zone_mobs))
				var/obj/effect/zone_mobs/marker = A
				marker.spawn_for_plan(rd_budget)
			else
				A.LateInitialize()
			// VOIDCREW EDIT ADDITION END
#ifdef RUSTDREAM_BENCH
			rd_budget?.profile_eager_step("LateInitialize", A?.type, rd_start_tick, rd_start_usage)
			if(SSrustdream_bench?.wp244_detail_timers && SSrustdream_bench.wp244_active && world.time == rd_start_tick)
				SSrustdream_bench.wp244_record_late(wp244_late_type, (TICK_USAGE_REAL - rd_start_usage) * world.tick_lag)
#endif
		// VOIDCREW EDIT: Give nested live template loads separate late-initialization queues.
		testing("Late initialized [length(current_late_loaders)] atoms")
#ifdef RUSTDREAM_BENCH
	if(SSrustdream_bench?.wp244_cur_ruin)
		SSrustdream_bench.wp244_init_tag = wp244_prev_tag
	SSrustdream_bench?.wp244_ruin_step_end("late_init")
#endif

	if (!rd_receipt && created_atoms)
		atoms_to_return += created_atoms
		created_atoms = null

	// VOIDCREW EDIT START: isolate queued deletions per live template receipt across concurrent builds.
	if (rd_receipt)
		for (var/queued_deletion in rd_receipt.queued_deletions)
			qdel(queued_deletion)
		rd_receipt.queued_deletions = null
	else
		for (var/queued_deletion in queued_deletions)
			qdel(queued_deletion)

		testing("[queued_deletions.len] atoms were queued for deletion.")
		queued_deletions.Cut()
	// VOIDCREW EDIT END

	#ifdef PROFILE_MAPLOAD_INIT_ATOM
	rustg_file_write(json_encode(mapload_init_times), "[GLOB.log_directory]/init_times.json")
	#endif

/// Actually creates the list of atoms. Exists solely so a runtime in the creation logic doesn't cause initialized to totally break
// VOIDCREW EDIT END
/datum/controller/subsystem/atoms/proc/CreateAtoms(list/atoms, list/atoms_to_return = null, mapload_source = null, datum/rd_planet_plan/rd_budget)
	if (!rd_budget && atoms_to_return)
		LAZYINITLIST(created_atoms)

	#ifdef TESTING
	var/count
	#endif

	var/list/mapload_arg = list(TRUE)

	if(atoms)
		#ifdef TESTING
		count = atoms.len
		#endif

		var/rd_prev_drain = rd_budget?.draining_cancelled_init // VOIDCREW EDIT: keep cancelled-init drain active across yields until CreateAtoms exits.
		var/rd_draining = rd_prev_drain
		for(var/I in 1 to atoms.len)
			var/atom/A = atoms[I]
			// VOIDCREW EDIT: count already-initialized turfs too. Drop the mapload
			// source while asleep and re-read the atom afterwards.
			var/reserve_ms = rd_budget && isliving(A) && !(A.flags_1 & INITIALIZED_1) ? rd_budget.mob_reserve_ms : 0 // VOIDCREW EDIT: leave room for cold mob initializers.
			if(rd_budget && (reserve_ms ? rd_budget.budget_due(reserve_ms) : RD_BUDGET_DUE(rd_budget)))
				clear_tracked_initalize(mapload_source)
				var/can_continue = rd_draining ? rd_budget.yield_init_drain(reserve_ms) : rd_budget.yield_budget(reserve_ms)
				if(!can_continue && !rd_draining && rd_budget.can_drain_init())
					rd_draining = TRUE
					rd_budget.draining_cancelled_init = TRUE
					can_continue = rd_budget.yield_init_drain(reserve_ms)
				if(!can_continue) // VOIDCREW EDIT: the caller releases the receipt on cancellation.
					rd_budget.draining_cancelled_init = rd_prev_drain
					return
				set_tracked_initalized(INITIALIZATION_INNEW_MAPLOAD, mapload_source)
				A = atoms[I]
			if((!rd_budget || !QDELETED(A)) && !(A.flags_1 & INITIALIZED_1))
				// Unrolled CHECK_TICK setup to let us enable/disable mapload based off source
				if(!rd_budget && TICK_CHECK)
					clear_tracked_initalize(mapload_source)
					stoplag()
					if(mapload_source)
						set_tracked_initalized(INITIALIZATION_INNEW_MAPLOAD, mapload_source)
				PROFILE_INIT_ATOM_BEGIN()
#ifdef RUSTDREAM_BENCH
				var/rd_start_tick = world.time
				var/rd_start_usage = TICK_USAGE_REAL
#endif
				InitAtom(A, TRUE, mapload_arg)
#ifdef RUSTDREAM_BENCH
				rd_budget?.profile_eager_step("Initialize", A?.type, rd_start_tick, rd_start_usage)
#endif
				PROFILE_INIT_ATOM_END(A)
		if(rd_budget) // VOIDCREW EDIT: restore draining_cancelled_init on normal exit.
			rd_budget.draining_cancelled_init = rd_prev_drain
	else
		#ifdef TESTING
		count = 0
		#endif

		for(var/atom/A as anything in world)
			if(!(A.flags_1 & INITIALIZED_1))
				PROFILE_INIT_ATOM_BEGIN()
				InitAtom(A, FALSE, mapload_arg)
				PROFILE_INIT_ATOM_END(A)
				#ifdef TESTING
				++count
				#endif
				if(TICK_CHECK)
					clear_tracked_initalize(mapload_source)
					stoplag()
					if(mapload_source)
						set_tracked_initalized(INITIALIZATION_INNEW_MAPLOAD, mapload_source)

	testing("Initialized [count] atoms")

/datum/controller/subsystem/atoms/proc/map_loader_begin(source)
	set_tracked_initalized(INITIALIZATION_INSSATOMS, source)

/datum/controller/subsystem/atoms/proc/map_loader_stop(source)
	clear_tracked_initalize(source)

/// Returns the source currently modifying SSatom's init behavior
/datum/controller/subsystem/atoms/proc/get_initialized_source()
	var/state_length = length(initialized_state)
	if(!state_length)
		return null
	return initialized_state[state_length][1]

/// Use this to set initialized to prevent error states where the old initialized is overridden, and we end up losing all context
/// Accepts a state and a source, the most recent state is used, sources exist to prevent overriding old values accidentally
/datum/controller/subsystem/atoms/proc/set_tracked_initalized(state, source)
	if(!length(initialized_state))
		base_initialized = initialized
	initialized_state += list(list(source, state))
	initialized = state

/datum/controller/subsystem/atoms/proc/clear_tracked_initalize(source)
	if(!length(initialized_state))
		return
	for(var/i in length(initialized_state) to 1 step -1)
		if(initialized_state[i][1] == source)
			initialized_state.Cut(i, i+1)
			break

	if(!length(initialized_state))
		initialized = base_initialized
		base_initialized = INITIALIZATION_INNEW_REGULAR
		return

	initialized = initialized_state[length(initialized_state)][2]

/// Returns TRUE if anything is currently being initialized
/datum/controller/subsystem/atoms/proc/initializing_something()
	return length(initialized_state) > 1

/datum/controller/subsystem/atoms/Recover()
	initialized = SSatoms.initialized
	if(initialized == INITIALIZATION_INNEW_MAPLOAD)
		InitializeAtoms()
	initialized_state = SSatoms.initialized_state
	BadInitializeCalls = SSatoms.BadInitializeCalls

/datum/controller/subsystem/atoms/proc/setupGenetics()
	var/list/mutations = subtypesof(/datum/mutation)
	shuffle_inplace(mutations)
	for(var/i in 1 to LAZYLEN(mutations))
		var/path = mutations[i] //byond gets pissy when we do it in one line
		var/datum/mutation/B = new path ()
		B.alias = "Mutation [i]"
		GLOB.all_mutations[B.type] = B
		GLOB.full_sequences[B.type] = generate_gene_sequence(B.blocks)
		GLOB.alias_mutations[B.alias] = B.type
		if(B.locked)
			continue
		if(B.quality == POSITIVE)
			GLOB.good_mutations |= B
		else if(B.quality == NEGATIVE)
			GLOB.bad_mutations |= B
		else if(B.quality == MINOR_NEGATIVE)
			GLOB.not_good_mutations |= B
		CHECK_TICK

/datum/controller/subsystem/atoms/proc/InitLog()
	. = ""
	for(var/path in BadInitializeCalls)
		. += "Path : [path] \n"
		var/fails = BadInitializeCalls[path]
		if(fails & BAD_INIT_DIDNT_INIT)
			. += "- Didn't call atom/Initialize(mapload)\n"
		if(fails & BAD_INIT_NO_HINT)
			. += "- Didn't return an Initialize hint\n"
		if(fails & BAD_INIT_QDEL_BEFORE)
			. += "- Qdel'd before Initialize proc ran\n"
		if(fails & BAD_INIT_SLEPT)
			. += "- Slept during Initialize()\n"

/// Prepares an atom to be deleted once the atoms SS is initialized.
/datum/controller/subsystem/atoms/proc/prepare_deletion(atom/target)
	if (initialized == INITIALIZATION_INNEW_REGULAR)
		// Atoms SS has already completed, just kill it now.
		qdel(target)
	else
		// VOIDCREW EDIT START: keep live template deletions on the active receipt.
		var/datum/rd_template_load/batch = rd_init_batches[get_initialized_source()]
		if(batch)
			LAZYADD(batch.queued_deletions, WEAKREF(target))
		else
			queued_deletions += WEAKREF(target)
		// VOIDCREW EDIT END

/datum/controller/subsystem/atoms/Shutdown()
	var/initlog = InitLog()
	if(initlog)
		text2file(initlog, "[GLOB.log_directory]/initialize.log")
