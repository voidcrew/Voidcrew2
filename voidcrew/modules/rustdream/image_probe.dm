/// Installation candidates are sampled on allocator-owned, disposable ground. The only
/// normal-world entry point is this proc. A request file opts a headless world into a batch.
/proc/rd_probe_class(atom/atom_type, samples, datum/rd_certified_class/claim)
	return rd_probe_class_at(atom_type, samples, /area/overmap_encounter/planetoid/beach, FALSE, claim)

/// Scope the constructor's image-only shortcut to the traced substrate. A second,
/// ordinary Initialize supplies the real appearance for independent comparison.
GLOBAL_VAR(rd_baked_appearance_target)
GLOBAL_VAR_INIT(rd_probing_class, FALSE)

/// Encode only for the evidence file. The live interface keeps the original DM values.
/proc/rd_probe_value(value)
	if(isnull(value))
		return "null"
	if(ispath(value))
		return "path:[value]"
	if(istext(value))
		return "text:[value]"
	if(isnum(value))
		return "number:[num2text(value, 20)]"
	if(isfile(value))
		return "file:[value]"
	if(islist(value))
		var/list/items = value
		if(length(items) && length(items) <= 10)
			var/list/paths = list()
			for(var/item in items)
				if(!ispath(item) || !isnull(items[item]))
					break
				paths += "[item]"
			if(length(paths) == length(items))
				return "list([paths.Join(",")])"
		return "list(len=[length(items)])"
	var/datum/instance = value
	if(istype(instance))
		return "ref:[instance.type]"
	return "non-scalar:[value]"

/// These exact field and list sites have native equivalents in the level commit.
/// Scratch lists can escape only through a retained value, which has its own write.
/proc/rd_probe_store_effect(list/entry, datum/rd_certified_class/claim)
	if(length(entry) != 4)
		return null
	var/target = entry[1]
	var/member = entry[2]
	var/site = entry[3]
	if(target == "/list (new)")
		return "temporary list"
	if(claim?.static_overlay)
		if(target == "/mutable_appearance" || findtext(target, "/mutable_appearance/") == 1)
			return "temporary mutable_appearance"
		if(target == "/list" && site == "/atom/proc/add_overlay")
			return "overlay stats"
	if(site == "/datum/controller/subsystem/icon_smooth/proc/add_to_queue")
		if(target == "/list" || (target == "/datum/controller/subsystem/icon_smooth" && (member in list("smooth_queue", "can_fire"))))
			return "native smoothing queue"
	return null

/// Only the first sample may intern its baseturf class/stack or (when not
/// already warmed) first-use canonical planetary air. The installed row must
/// point to that same canonical value. All subsequent writes fail.
/proc/rd_probe_cache_effect(list/entry, turf/open/subject, cold)
	if(!cold || length(entry) != 4 || !istype(subject))
		return null
	var/target = entry[1]
	var/field = entry[2]
	var/proc_path = entry[3]
	var/line = entry[4]
	var/list/cold_info = islist(cold) ? cold : null
	var/gas = subject.initial_gas_mix
	var/shared = cold_info && cold_info["gas"] == gas && cold_info["shared"] && istype(subject.air, /datum/gas_mixture/immutable/planetary/shared_turf) && subject.air == GLOB.planetary_shared_turf_air[gas]
	var/datum/gas_mixture/above = SSair.planetary[gas]
	var/above_new = cold_info && cold_info["gas"] == gas && cold_info["above"] && above?.type == /datum/gas_mixture/immutable/planetary
	if(target == "/list" && field == "list")
		if(shared && proc_path == "/turf/open/proc/planetary_shared_air" && line == 125)
			return "first use: intern shared planetary air"
		if(above_new && proc_path == "/turf/open/Initialize" && line == 79)
			return "first use: register planetary mix"
		var/list/stack = subject.baseturfs
		if(islist(stack) && GLOB.string_lists[stack.Join("-")] == stack)
			if((proc_path == "/proc/string_list" && line == 14) || (proc_path == "/turf/proc/assemble_baseturfs" && (line == 518 || line == 520)))
				return "first use: intern this baseturf stack"
		if(ispath(stack, /turf) && stack == initial(subject.baseturfs) && proc_path == "/turf/proc/assemble_baseturfs" && line == 501)
			return "first use: intern this baseturf path"
		return null
	if(!(shared && target == "/datum/gas_mixture/immutable/planetary/shared_turf") && !(above_new && target == "/datum/gas_mixture/immutable/planetary"))
		return null
	if(field == "<new>" || field == "type")
		if((target == "/datum/gas_mixture/immutable/planetary/shared_turf" && proc_path == "/turf/open/proc/planetary_shared_air" && line == 123) || (target == "/datum/gas_mixture/immutable/planetary" && proc_path == "/turf/open/Initialize" && line == 77))
			return "first use: construct canonical gas mixture"
	else if(!proc_path && field == "initial_gas" && line == 59)
		return "first use: construct canonical gas mixture"
	else if(proc_path == "/datum/gas_mixture/New" && ((line == 42 && field == "gases") || (line == 47 && field == "reaction_results")))
		return "first use: construct canonical gas mixture"
	else if(proc_path == "/datum/gas_mixture/immutable/garbage_collect" && ((line == 13 && field == "temperature") || (line == 14 && field == "temperature_archived")))
		return "first use: construct canonical gas mixture"
	else if(proc_path == "/datum/gas_mixture/immutable/planetary/proc/parse_string_immutable" && ((line == 75 && field == "initial_temperature") || (line == 76 && field == "temperature_archived") || (line == 77 && field == "temperature")))
		return "first use: parse canonical gas mixture"
	else if(proc_path == "/datum/gas_mixture/immutable/planetary/shared_turf/parse_string_immutable" && ((line == 71 && field == "initial_temperature") || (line == 72 && field == "temperature") || (line == 73 && field == "temperature_archived")))
		return "first use: initialize shared temperature"
	return null

/// Hold unique evidence rows, counts and actual row values independently. Serializing
/// mutable references during comparison would hide the distinction between two instances.
/datum/rd_probe_evidence
	var/list/row = list()
	var/list/writes = list()
	var/list/observed = list()
	var/list/other = list()
	var/list/reasons = list()
	var/list/times = list()
	var/list/clock_costs = list()
	var/list/hints = list()
	var/list/appearance_samples
	var/list/plane_samples
	var/completed = 0

/datum/rd_probe_evidence/proc/record(atom/subject, atom/atom_type, list/report, list/domain, cold, datum/rd_certified_class/claim)
	var/list/own = report?["self"]
	var/list/external = report?["other"]
	if(!islist(own) || !islist(external))
		reasons |= "missing or malformed write-barrier report"
		return
	completed++
	var/list/plane_write = report["plane_write"]
	if(islist(plane_write))
		LAZYADD(plane_samples, list(plane_write))
	if(!subject || subject.type != atom_type || QDELETED(subject))
		reasons |= "constructor deleted or replaced the subject"
	else if(!(subject.flags_1 & INITIALIZED_1))
		reasons |= "subject never reached initialized state"
	for(var/field in own)
		if(field == "loc" || field == "type")
			continue
		var/value = own[field]
		var/list/values = observed[field]
		if(!values)
			values = list()
			observed[field] = values
			row[field] = value
		writes[field]++
		values |= rd_probe_value(value)
		// Every tile gets its own lazily materialized empty vis_contents. It must never
		// be an entry containing one shared mutable list in an installed image.
		if(field == "vis_contents" && islist(value) && !length(value))
			row -= field
			continue
		if(field == "air" && istype(value, /datum/gas_mixture/immutable/planetary/shared_turf))
			if(value != row[field])
				reasons |= "shared planetary air differs across samples"
			continue
		if(islist(value) && (field == "smoothing_groups" || field == "canSmoothWith"))
			var/signature = field == "smoothing_groups" ? initial(atom_type.smoothing_groups) : initial(atom_type.canSmoothWith)
			if(value == GLOB.bitflag_lists[signature])
				if(value != row[field])
					reasons |= "interned self.[field] differs across samples"
				continue
		if(field == "baseturfs" && islist(value))
			var/list/stack = value
			if(GLOB.string_lists[stack.Join("-")] == stack)
				if(value != row[field])
					reasons |= "interned baseturf stack differs across samples"
				continue
		if(field == "overlays" && islist(value) && length(value) == 1 && claim?.static_overlay)
			var/list/overlay_items = value
			if(overlay_items[1] != claim.static_overlay.appearance)
				reasons |= "probe self.overlays differs from declared static_overlay"
			row[field] = overlay_items.Copy()
			continue
		if(!isnull(value) && !isnum(value) && !istext(value) && !ispath(value) && !isfile(value))
			reasons |= "per-instance self.[field] ([rd_probe_value(value)])"
		if(field == "icon_state" && length(domain))
			if(!(value in domain))
				reasons |= "icon_state outside reviewed Initialize domain"
		else if(value != row[field])
			reasons |= "unreviewed variation in self.[field]"
	var/list/seen_sites = list()
	for(var/list/entry as anything in external)
		var/key = json_encode(entry)
		var/effect = rd_probe_store_effect(entry, claim) || rd_probe_cache_effect(entry, subject, cold)
		if(!other[key])
			other[key] = list("site" = entry, "effect" = effect, "samples" = 0, "events" = 0)
		if(!effect)
			other[key]["effect"] = null
			reasons |= "external write: [key]"
		other[key]["events"]++
		if(!seen_sites[key])
			seen_sites[key] = TRUE
			other[key]["samples"]++

/datum/rd_probe_evidence/proc/finish(atom/atom_type, samples, area_type, mapload, list/domain)
	var/list/variants = list()
	if(length(domain))
		variants["icon_state"] = domain
		row -= "icon_state"
	for(var/field in writes)
		if(writes[field] != completed && !(field == "icon_state" && length(domain)) && field != "vis_contents")
			reasons |= "conditional self.[field] store outside a reviewed variant"
	if(!completed || completed != samples)
		reasons |= "incomplete sample coverage"
	if(length(times) != samples)
		reasons |= "incomplete hook-off Initialize timing coverage"
	var/list/sites = list()
	for(var/key in other)
		sites += list(other[key])
	var/list/result = list("type" = "[atom_type]", "area" = "[area_type]", "mapload" = mapload,
		"requested" = samples, "completed" = completed,
		"verdict" = length(reasons) ? "eager" : (length(variants) ? "variants" : "image"),
		"row" = row, "variants" = variants, "observed" = observed, "written_samples" = writes,
		"other" = sites, "reasons" = reasons, "initialize_us" = times,
		"clock_pair_us" = clock_costs, "initialize_hints" = hints)
	if(appearance_samples)
		result["appearance_samples"] = appearance_samples
	if(plane_samples)
		result["plane_samples"] = plane_samples
	return result

/proc/rd_probe_ground(turf/tile, is_turf)
	// ChangeTurf runs the old turf's Destroy. A raw swap from a lit space turf
	// must additionally detach the registrations that the generator itself clears.
	if(is_turf)
		tile.ChangeTurf(/turf/open/space, flags = CHANGETURF_IGNORE_AIR)
		if(tile.light_on)
			GLOB.starlight -= tile
		tile.scrub_lighting_for_teardown()
		tile.scrub_datum_state_for_raw_swap()
	else
		// Map helpers can leave a flag or decal on the ground after deleting
		// themselves. Use a new ground instance for the independent timing pass.
		tile.scrub_datum_state_for_raw_swap()
		tile.ChangeTurf(/turf/open/misc/dirt/dry, flags = CHANGETURF_IGNORE_AIR | CHANGETURF_FORCEOP)

/proc/rd_probe_clean(turf/tile)
	for(var/atom/movable/leftover in tile.contents.Copy())
		if(!QDELETED(leftover) && leftover != tile.lighting_object)
			qdel(leftover, force = TRUE)

/// Give this template's children their own late queue, as InitializeAtoms
/// does during nested real template loads. All queue bookkeeping is outside
/// the store observation and the Initialize stopwatch.
/proc/rd_probe_start_mapload(source)
	var/list/previous = SSatoms.late_loaders
	SSatoms.late_loaders = list()
	SSatoms.set_tracked_initalized(INITIALIZATION_INNEW_MAPLOAD, source)
	return previous

/proc/rd_probe_finish_mapload(source, list/previous)
	SSatoms.clear_tracked_initalize(source)
	SSicon_smooth.free_deferred(source)
	var/list/batch = SSatoms.late_loaders
	SSatoms.late_loaders = previous
	for(var/atom/target in batch)
		if(!QDELETED(target))
			target.LateInitialize()

/// Measure the direct subtype call on a second, uninitialized instance. The real New
/// observation above includes InitAtom, signal delivery and allocation. None of that
/// instrumentation, placement or teardown is in this stopwatch interval.
/proc/rd_probe_time(atom/atom_type, turf/tile, mapload, datum/rd_probe_evidence/evidence)
	// INITIALIZE_IMMEDIATE bypasses the map loader's deferral. For those exact
	// parent chains, preload its documented guard bit just for New, then restore
	// the normal initial flags immediately before dispatching the timed Initialize.
	var/immediate = ispath(atom_type, /obj/effect/mapping_helpers/no_lava) || ispath(atom_type, /obj/effect/mapping_helpers/no_atoms_ontop) || ispath(atom_type, /obj/effect/landmark) || ispath(atom_type, /obj/modular_map_root) || ispath(atom_type, /obj/item/organ)
	if(GLOB.use_preloader)
		evidence.reasons |= "another maploader owns the preloader during timing"
		return
	var/old_attributes = GLOB._preloader_attributes
	var/old_path = GLOB._preloader_path
	SSatoms.map_loader_begin("rd_probe_time")
	var/atom/created
	var/allocation_errors = GLOB.total_runtimes
	if(immediate)
		world.preloader_setup(list("flags_1" = (initial(atom_type.flags_1) | INITIALIZED_1)), atom_type)
	created = new atom_type(tile)
	SSatoms.map_loader_stop("rd_probe_time")
	if(immediate)
		GLOB.use_preloader = FALSE
		GLOB._preloader_attributes = old_attributes
		GLOB._preloader_path = old_path
		if(created && !QDELETED(created))
			created.flags_1 &= ~INITIALIZED_1
	if(GLOB.total_runtimes != allocation_errors || !created || QDELETED(created) || created.type != atom_type || (created.flags_1 & INITIALIZED_1))
		evidence.reasons |= "hook-off allocation could not isolate Initialize"
		return
	var/errors_before = GLOB.total_runtimes
	rustg_time_reset("rd_image_probe")
	var/start = rustg_time_microseconds("rd_image_probe")
	var/empty = rustg_time_microseconds("rd_image_probe") - start
	var/hint
	var/list/previous_late
	if(mapload)
		previous_late = rd_probe_start_mapload("rd_probe_timed_init")
	start = rustg_time_microseconds("rd_image_probe")
	hint = created.Initialize(mapload)
	var/elapsed = rustg_time_microseconds("rd_image_probe") - start
	if(evidence.appearance_samples)
		evidence.appearance_samples += list(list("icon" = created.icon, "icon_state" = created.icon_state,
			"transform" = created.transform, "overlays" = created.overlays.Copy(),
			"smoothing_flags" = created.smoothing_flags, "flags_1" = created.flags_1))
	if(!isnull(hint) && (hint in list(INITIALIZE_HINT_NORMAL, INITIALIZE_HINT_LATELOAD, INITIALIZE_HINT_QDEL)) && GLOB.total_runtimes == errors_before)
		evidence.times += elapsed
		evidence.clock_costs += empty
		evidence.hints["[hint]"]++
		if(hint != INITIALIZE_HINT_NORMAL)
			evidence.reasons |= hint == INITIALIZE_HINT_LATELOAD ? "Initialize requested LateInitialize" : "Initialize requested deletion"
	else
		evidence.reasons |= "Initialize timing sample signalled a runtime or returned no initialization hint"

	if(mapload)
		if(hint == INITIALIZE_HINT_LATELOAD && !QDELETED(created))
			SSatoms.late_loaders += created
		rd_probe_finish_mapload("rd_probe_timed_init", previous_late)
	else if(hint == INITIALIZE_HINT_LATELOAD && !QDELETED(created))
		created.LateInitialize()
	if(ismovable(created) && !QDELETED(created))
		qdel(created, force = TRUE)

/proc/rd_probe_warm_station_level(z_level)
	return is_station_level(z_level)

/proc/rd_probe_class_at(atom/atom_type, samples, area_type, mapload, datum/rd_certified_class/claim, turf/probe_corner)
	var/datum/rd_probe_evidence/evidence = new
	var/list/domain = list()
	if(!ispath(atom_type, /turf) && !ispath(atom_type, /atom/movable))
		evidence.reasons += "path is not a turf or movable"
	else if(!isnum(samples) || samples != round(samples) || samples < 2)
		evidence.reasons += "at least two whole samples are required"
	else if(!rd_has("probe"))
		evidence.reasons += "native probe unavailable"
	else if(!ispath(area_type, /area))
		evidence.reasons += "invalid scratch area"
	else if(SSatoms.initialized != INITIALIZATION_INNEW_REGULAR)
		evidence.reasons += "atom subsystem is not in regular runtime mode"
	if(length(evidence.reasons))
		return evidence.finish(atom_type, samples, area_type, mapload, domain)

	domain = claim ? claim.icon_states : rd_probe_icon_domain(atom_type)
	claim ||= rd_class_declarations()[atom_type]
	if(!claim || !(atom_type in claim.paths))
		evidence.reasons += "no reviewed image row for this exact constructor chain"
	if(mapload && ispath(atom_type, /turf/open/floor))
		evidence.reasons += "source: maploaded floors can call MakeDirty"
	if(ispath(atom_type, /turf/closed/mineral/random))
		evidence.reasons += "source: ore roll may replace this turf or spread to mineral neighbours"
	if(ispath(atom_type, /turf/open/misc/asteroid/basalt))
		evidence.reasons += "source: basalt icon rolls can construct a per-tile light"
	if(ispath(atom_type, /obj/effect/turf_decal))
		evidence.reasons += "source: attaches an element to the host turf and requests deletion"
	else if(ispath(atom_type, /obj/effect/decal/cleanable))
		evidence.reasons += "source: connects to host turf and can merge with existing decals"
	else if(ispath(atom_type, /obj/structure/flora))
		var/atom/movable/flora_type = atom_type
		if(initial(flora_type.blocks_emissive) == EMISSIVE_BLOCK_GENERIC)
			evidence.reasons += "source: movable Initialize writes a shared emissive blocker appearance"
	if(ispath(atom_type, /obj/machinery))
		evidence.reasons += "source: machine setup depends on subsystem registration and machine parts"
	if(ispath(atom_type, /turf/open/misc/grass) && initial(atom_type.smoothing_flags) && !claim?.smoothed_appearance(atom_type))
		evidence.reasons += "source: creates a translated matrix and copies it into this turf's transform"
	if(initial(atom_type.light_range) && initial(atom_type.light_power))
		evidence.reasons += "source: Initialize can construct a per-instance light"
	var/datum/turf_reservation/pad
	var/list/pad_turfs
	var/turf/corner = probe_corner
	if(corner)
		pad_turfs = block(corner.x, corner.y, corner.z, corner.x + 4, corner.y + 4, corner.z)
	else
		pad = SSmapping.request_turf_block_reservation(5, 5, turf_type_override = /turf/open/space/basic, requester = "RustDream image probe")
		if(!pad)
			evidence.reasons += "scratch reservation unavailable"
			return evidence.finish(atom_type, samples, area_type, mapload, domain)
		corner = pad.bottom_left_turfs[1]
		pad_turfs = pad.reserved_turfs
	var/list/prior_areas = list()
	var/area/scratch = new area_type
	var/is_turf = ispath(atom_type, /turf)
	var/can_prepare = claim && (atom_type in claim.paths) && ispath(atom_type, /turf/open)
	if(can_prepare)
		var/turf/open/open_path = atom_type
		// Each constructor in the chain can roll its own rule before its
		// child selects the final icon. These are immutable selector tables.
		var/turf/rule_owner = atom_type
		while(ispath(rule_owner, /turf))
			planet_icon_rule_for(initial(rule_owner.planet_icon_rule))
			rule_owner = initial(rule_owner.parent_type)
		var/area/overmap_encounter/planetoid/planet_area = scratch
		var/gas = istype(planet_area) ? planet_area.planet_environment?.atmosphere : null
		if(initial(open_path.planetary_atmos) || !isnull(gas))
			gas ||= initial(open_path.initial_gas_mix)
			rd_image_shared_air(gas)
			rd_prepare_image_atmosphere(gas)
	if(is_turf && can_prepare)
		// Installations require the same interned signatures and baseturf stacks.
		// Populate the tables outside the write barrier, without granting an exception for global writes.
		if(initial(atom_type.smoothing_groups) || initial(atom_type.canSmoothWith))
			rd_image_smoothing_groups(atom_type, list())
		var/turf/turf_type = atom_type
		var/previous_baseturfs = corner.baseturfs
		corner.assemble_baseturfs(initial(turf_type.baseturfs))
		corner.baseturfs = previous_baseturfs
	if(is_turf && claim?.smoothed_appearance(atom_type))
		evidence.appearance_samples = list()
		rd_image_smoothing_groups(atom_type, list())
		var/turf/turf_type = atom_type
		var/previous_baseturfs = corner.baseturfs
		corner.assemble_baseturfs(initial(turf_type.baseturfs))
		corner.baseturfs = previous_baseturfs
	for(var/turf/tile as anything in pad_turfs)
		prior_areas[tile] = tile.loc
		tile.change_area(tile.loc, scratch)
	var/previous_probing = GLOB.rd_probing_class
	GLOB.rd_probing_class = TRUE
	for(var/i in 1 to samples)
		// Cycle over the nine interior cells. Keep a one-tile neighbour ring.
		var/turf/tile = locate(corner.x + 1 + (i - 1) % 3, corner.y + 1 + FLOOR((i - 1) / 3, 1) % 3, corner.z)
		rd_probe_ground(tile, is_turf)
		var/list/cold
		if(i == 1 && can_prepare)
			var/turf/open/open_path = atom_type
			var/area/overmap_encounter/planetoid/planet_area = scratch
			var/gas = (istype(planet_area) ? planet_area.planet_environment?.atmosphere : null) || initial(open_path.initial_gas_mix)
			cold = list("gas" = gas, "shared" = (gas && isnull(GLOB.planetary_shared_turf_air[gas])), "above" = (gas && isnull(SSair.planetary[gas])))
		var/errors_before = GLOB.total_runtimes
		var/list/report
		var/atom/subject
		var/token
		var/list/previous_late
		if(mapload)
			previous_late = rd_probe_start_mapload("rd_probe_class")
		if(is_turf)
			// Warm is_station_level()'s scratch global and z-level cache outside
			// the write barrier so turfs checking is_station_level(z) (such as
			// /turf/open/misc/grass) do not trip a spurious station_level_z_scratch diff.
			rd_probe_warm_station_level(tile.z)
		var/turf/previous_target = GLOB.rd_baked_appearance_target
		if(evidence.appearance_samples)
			GLOB.rd_baked_appearance_target = tile
#ifdef RUSTDREAM_BENCH
		var/previous_counting = GLOB.rustdream_bench_counting
		GLOB.rustdream_bench_counting = FALSE
#endif
		try
			token = RD_CALL("rd_probe_begin")(atom_type)
		catch(var/exception/error)
			evidence.reasons |= "begin failed: [error]"
		if(token)
			subject = new atom_type(tile)
			try
				report = RD_CALL("rd_probe_end")(token)
			catch(var/exception/end_error)
				evidence.reasons |= "end failed: [end_error]"
#ifdef RUSTDREAM_BENCH
		GLOB.rustdream_bench_counting = previous_counting
#endif
		if(evidence.appearance_samples)
			GLOB.rd_baked_appearance_target = previous_target
		if(mapload)
			if(subject && subject in SSatoms.late_loaders)
				evidence.reasons |= "requested mapload LateInitialize"
			rd_probe_finish_mapload("rd_probe_class", previous_late)
		if(GLOB.total_runtimes != errors_before)
			evidence.reasons |= "runtime during traced creation"
		evidence.record(subject, atom_type, report, domain, cold, claim)
		if(ismovable(subject) && !QDELETED(subject))
			qdel(subject, force = TRUE)
		rd_probe_clean(tile)
		rd_probe_ground(tile, is_turf)
		rd_probe_time(atom_type, tile, mapload, evidence)
		rd_probe_clean(tile)
		CHECK_TICK
	GLOB.rd_probing_class = previous_probing
	for(var/turf/tile as anything in pad_turfs)
		rd_probe_clean(tile)
		tile.change_area(tile.loc, prior_areas[tile])
	if(pad)
		qdel(pad)
	qdel(scratch)
	return evidence.finish(atom_type, samples, area_type, mapload, domain)

/// A request file in the world's writable data directory opts this boot into the batch.
/datum/controller/subsystem/ticker/Initialize()
	. = ..()
	if(fexists("data/rd-image-probe.json") && rd_has("probe"))
		Master.sleep_offline_after_initializations = FALSE
		timeLeft = -1
		delay_end = TRUE
		roundend_check_paused = TRUE
		INVOKE_ASYNC(src, PROC_REF(rd_run_image_batch))

/datum/controller/subsystem/ticker/proc/rd_run_image_batch()
	UNTIL(Master.init_stage_completed >= INITSTAGE_MAX)
	var/list/request = json_decode(file2text("data/rd-image-probe.json"))
	var/count = 0
	var/output = "data/rd-image-results.jsonl"
	fdel(output)
	fdel("data/rd-image-complete.json")
	for(var/spec in request["classes"])
		var/list/options = islist(spec) ? spec : list("type" = spec)
		var/mapload = !!options["mapload"]
		var/path = text2path(options["type"])
		var/area_type = options["area"] ? text2path(options["area"]) : (mapload ? /area/ruin : /area/overmap_encounter/planetoid/beach)
		var/samples = isnull(options["samples"]) ? request["samples"] : options["samples"]
		world.log << "RD image probe [count + 1] starting [options["type"]]"
		var/list/result = rd_probe_class_at(path, samples, area_type, mapload)
		if(!islist(result))
			result = list("type" = options["type"], "verdict" = "eager", "completed" = 0, "reasons" = list("probe aborted before returning a report"))
		result["type"] = options["type"]
		var/list/display_row = list()
		var/list/live_row = result["row"]
		for(var/field in live_row)
			display_row[field] = rd_probe_value(live_row[field])
		result["row"] = display_row
		text2file(json_encode(result), output)
		count++
		world.log << "RD image probe [count] [options["type"]] [result["verdict"]]"
		CHECK_TICK
	text2file(json_encode(list("classes" = count)), "data/rd-image-complete.json")
	world.log << "RD image probe completed [count] classes"
	shutdown()
