/**
 * # Making human NPCs, and clearing their bodies away
 *
 * Queued humans prepare their detached anatomy over budgeted fires. The final constructor runs
 * at the destination with the usual gear, zone and AI setup before any caller receives the mob.
 *
 * The same subsystem cleans up corpses so they don't pile up over a 6 hour round: a body dead for
 * its npc_corpse_lifetime is deleted the first time a sweep finds no player near it, with the limbs
 * and organs it lost that lie unwatched on the floor. Bodies being dragged, carried or watched stay.
 * An NPC whose own system cleans it up sets npc_corpse_lifetime = 0. It also deletes living NPCs that
 * are walking out (npc_walk_out(), human_npc_states.dm) once they may go.
 *
 * An order dressed by an outfit table (human_npc_outfits.dm) needs its zone. While its spawn context
 * is still resolving the zone (a planet level registering late), the order waits in the queue, up to
 * HUMAN_NPC_ZONE_WAIT, and is then dressed for green.
 */

/mob/living/carbon/human
	/// While putting on a complete outfit, its obscured-slot changes can share a body redraw.
	var/batching_outfit_body = FALSE
	/// A prepared NPC is given its actual face before any outfit can take a portrait.
	var/preparing_spawn_look = FALSE
	var/outfit_body_dirty = FALSE
	var/outfit_body_creating = FALSE

/mob/living/carbon/human/update_body(is_creating = FALSE)
	if(preparing_spawn_look)
		// Limbs can be transferred or replaced during species selection. Keep their actual
		// gender, colors and features current even while the provisional sprite is hidden.
		if(is_creating)
			sync_spawn_limbs()
		return
	if(batching_outfit_body)
		outfit_body_dirty = TRUE
		outfit_body_creating ||= is_creating
		return
	return ..()

/mob/living/carbon/human/proc/sync_spawn_limbs()
	for(var/obj/item/bodypart/limb in bodyparts)
		limb.update_limb(is_creating = TRUE)

/mob/living/carbon/human/proc/finish_spawn_look()
	if(!preparing_spawn_look)
		return
	preparing_spawn_look = FALSE
	update_body(is_creating = TRUE)

/mob/living/carbon/human/proc/finish_outfit_body()
	if(!batching_outfit_body)
		return
	batching_outfit_body = FALSE
	if(!outfit_body_dirty)
		return
	var/is_creating = outfit_body_creating
	outfit_body_dirty = FALSE
	outfit_body_creating = FALSE
	update_body(is_creating)

/// Only spawn outfits opt in. Equipment hooks, forensics, IDs and slot overlays run normally.
/mob/living/carbon/human/proc/equip_spawn_outfit(outfit)
	var/was_batching = batching_outfit_body
	batching_outfit_body = TRUE
	try
		. = equipOutfit(outfit)
	catch(var/exception/error)
		finish_outfit_body()
		batching_outfit_body = was_batching
		throw error
	finish_outfit_body()
	batching_outfit_body = was_batching

/// Filled only across a single non-sleeping constructor. Its first matching human takes ownership.
GLOBAL_DATUM(human_spawn_anatomy, /datum/human_spawn_anatomy)

/mob/living/carbon
	var/datum/human_spawn_anatomy/spawn_anatomy

/mob/living/carbon/human/New()
	var/datum/human_spawn_anatomy/anatomy = GLOB.human_spawn_anatomy
	if(anatomy && anatomy.constructing_type == type)
		spawn_anatomy = anatomy
		preparing_spawn_look = ishumannpc(src) || anatomy.defer_spawn_look
		GLOB.human_spawn_anatomy = null
	. = ..()
	if(spawn_anatomy?.final_species)
		stack_trace("[type] was prepared as [spawn_anatomy.final_species], but its look never made it one")
		spawn_anatomy.final_species = null
		dna.species.replace_body(src)
		set_species(dna.species.type)
	if(!spawn_anatomy?.defer_spawn_look)
		finish_spawn_look()
	spawn_anatomy = null

/mob/living/carbon/human/create_dna()
	. = ..()
	if(spawn_anatomy?.initial_species)
		QDEL_NULL(dna.species)
		dna.species = new spawn_anatomy.initial_species
	else if(spawn_anatomy?.final_species)
		spawn_anatomy.human_species = dna.species
		dna.species = new spawn_anatomy.final_species

/mob/living/carbon/human/setup_human_dna()
	// The limbs are on. Until the look sets the species, it is a human like any other fresh body.
	if(spawn_anatomy?.human_species)
		qdel(dna.species)
		dna.species = spawn_anatomy.human_species
		spawn_anatomy.human_species = null
	return ..()

/mob/living/carbon/human/set_species(datum/species/mrace, icon_update = TRUE, pref_load = FALSE, replace_missing = TRUE)
	if(!spawn_anatomy?.final_species)
		return ..()
	if(!spawn_anatomy.human_passed)
		// Initialize() makes it a whole human here. All that would be left of that is the blood on some organs.
		spawn_anatomy.human_passed = TRUE
		dna.species.properly_gained = TRUE
		return
	spawn_anatomy.human_blood = get_blood_dna_list()
	spawn_anatomy.body = src
	. = ..()
	for(var/obj/item/organ/organ as anything in spawn_anatomy.shared_organs)
		if(!QDELETED(organ))
			organ.stain_from_limb(spawn_anatomy.shared_organs[organ])
	spawn_anatomy.shared_organs = null
	spawn_anatomy.body = null
	spawn_anatomy.final_species = null

/mob/living/carbon/update_cached_blood_dna_info()
	. = ..()
	if(spawn_anatomy?.body)
		spawn_anatomy.blood_changed = TRUE

/datum/species/replace_body(mob/living/carbon/target, datum/species/new_species)
	if(!target.spawn_anatomy?.body)
		return ..()
	new_species ||= target.dna.species
	if(new_species.digitigrade_customization == DIGITIGRADE_FORCED || target.dna.features[FEATURE_LEGS] == DIGITIGRADE_LEGS)
		return ..()
	for(var/obj/item/bodypart/limb as anything in target.bodyparts)
		if(limb.type != new_species.bodypart_overrides[limb.body_zone])
			return ..()
	// Prepared as this species, so these are the limbs it would get.
	for(var/obj/item/bodypart/limb as anything in target.bodyparts)
		limb.update_limb(is_creating = TRUE)
	for(var/obj/item/organ/organ as anything in target.organs)
		organ.stain_from_limb(organ.blood_dna_info)

/// The ordinary fresh human body starts with these limbs and organs before any species change.
/// Stage only the detached parts. There is no mob, AI or destination-turf content between steps.
/datum/human_spawn_anatomy
	var/list/limb_types
	var/list/organ_types
	var/list/limbs = list()
	var/list/organs = list()
	var/list/resume_organs = list()
	var/next_part = 1
	var/constructing_type
	var/initial_species
	/// The species an NPC's look will give it. Its body gets these limbs at once and never has a human's, and its organs
	/// go in with the species.
	var/final_species
	/// The fresh body's own species, set aside while the limbs of final_species go on
	var/datum/species/human_species
	/// TRUE once the body has skipped becoming a whole human
	var/human_passed = FALSE
	/// The body while it gets final_species, and the blood it had as a human. Organs both species share would have been
	/// in it already and been taken out of one set of limbs and into the other.
	var/mob/living/carbon/human/body
	var/list/human_blood
	/// TRUE once the species has given the body a blood of its own
	var/blood_changed = FALSE
	/// Those organs, and the blood each would have had when it was taken out
	var/list/obj/item/organ/shared_organs
	var/defer_spawn_look = FALSE

/datum/human_spawn_anatomy/New(replacement_species, direct_species, defer_look = FALSE)
	defer_spawn_look = defer_look
	if(direct_species)
		initial_species = direct_species
		var/datum/species/direct = GLOB.species_prototypes[direct_species]
		limb_types = list()
		for(var/zone in direct.bodypart_overrides)
			limb_types += direct.bodypart_overrides[zone]
		organ_types = list()
		for(var/slot in get_all_slots())
			var/organ_type = direct.get_mutant_organ_type_for_slot(slot)
			if(organ_type)
				organ_types += organ_type
		return
	var/static/list/fresh_limbs
	if(isnull(fresh_limbs))
		var/datum/species/human/species = GLOB.species_prototypes[/datum/species/human]
		fresh_limbs = list()
		for(var/zone in species.bodypart_overrides)
			fresh_limbs += species.bodypart_overrides[zone]
	var/list/fresh_organs = fresh_organ_types()
	limb_types = fresh_limbs
	organ_types = fresh_organs
	// These two ruin crews switch whole species during npc_dress. The other recipes
	// continue to choose their own organs and limbs during the normal species change.
	if(replacement_species != /datum/species/skeleton && replacement_species != /datum/species/lizard/silverscale)
		return
	var/datum/species/replacement = GLOB.species_prototypes[replacement_species]
	// A known spawner look may replace the human limbs again. Prepare the changed types
	// too; DNA-dependent legs and any subtype-specific substitutions still use tg's choice.
	limb_types = fresh_limbs.Copy()
	for(var/zone in replacement.bodypart_overrides)
		if((zone == BODY_ZONE_L_LEG || zone == BODY_ZONE_R_LEG) && replacement.digitigrade_customization != DIGITIGRADE_NEVER)
			continue
		limb_types |= replacement.bodypart_overrides[zone]
	organ_types = fresh_organs.Copy()
	for(var/slot in get_all_slots())
		var/organ_type = replacement.get_mutant_organ_type_for_slot(slot)
		if(organ_type)
			organ_types |= organ_type

/// The organs of a fresh human.
/datum/human_spawn_anatomy/proc/fresh_organ_types()
	var/static/list/fresh_organs
	if(isnull(fresh_organs))
		var/datum/species/human/species = GLOB.species_prototypes[/datum/species/human]
		fresh_organs = list()
		for(var/slot in get_all_slots())
			var/organ_type = species.get_mutant_organ_type_for_slot(slot)
			if(organ_type)
				fresh_organs += organ_type
	return fresh_organs

/datum/human_spawn_anatomy/Destroy()
	QDEL_NULL(human_species)
	body = null
	shared_organs = null
	QDEL_LIST_ASSOC_VAL(limbs)
	QDEL_LIST_ASSOC_VAL(organs)
	return ..()

/// Each step creates one real bodypart or draws one real organ from wardrobe stock.
/datum/human_spawn_anatomy/proc/prepare_step()
	if(next_part <= length(limb_types))
		var/limb_type = limb_types[next_part++]
		limbs[limb_type] = new limb_type()
	else if(next_part <= length(limb_types) + length(organ_types))
		var/organ_type = organ_types[next_part++ - length(limb_types)]
		var/obj/item/organ/organ = SSwardrobe.provide_type(organ_type)
		// Detached organs normally decay. Pause the same processing that wardrobe pauses.
		if(organ.datum_flags & DF_ISPROCESSING)
			STOP_PROCESSING(SSobj, organ)
			resume_organs[organ_type] = TRUE
		organs[organ_type] = organ
	return next_part > length(limb_types) + length(organ_types)

/datum/human_spawn_anatomy/proc/take_limb(path)
	var/obj/item/bodypart/limb = limbs[path]
	limbs -= path
	return limb

/datum/human_spawn_anatomy/proc/take_organ(path)
	var/obj/item/organ/organ = organs[path]
	if(organ)
		organs -= path
		if(body && (path in fresh_organ_types()))
			if(!IS_ROBOTIC_ORGAN(organ) && (organ.organ_flags & ORGAN_VIRGIN))
				// As in mob_insert()
				organ.blood_dna_info = human_blood
				organ.wash(CLEAN_TYPE_BLOOD)
				organ.organ_flags &= ~ORGAN_VIRGIN
			LAZYSET(shared_organs, organ, organ.blood_dna_info)
			if(blood_changed)
				organ.blood_dna_info = body.get_blood_dna_list()
		if(resume_organs[path])
			START_PROCESSING(SSobj, organ)
			resume_organs -= path
	return organ

/// The blood left on an organ when the limb it was in is swapped for another (on_bodypart_remove()).
/obj/item/organ/proc/stain_from_limb(list/blood)
	if(IS_ROBOTIC_ORGAN(src) || (item_flags & NO_BLOOD_ON_ITEM))
		return
	var/blood_color = get_color_from_blood_list(blood)
	if(blood_color)
		AddElement(/datum/element/decal/blood, _color = blood_color)

/// Reenter the original constructor at the real destination, including its nested zone hooks.
/datum/human_spawn_anatomy/proc/construct(mob_type, atom/where, list/constructor_args, datum/npc_spawn_context/context)
	var/datum/human_spawn_anatomy/previous = GLOB.human_spawn_anatomy
	constructing_type = mob_type
	GLOB.human_spawn_anatomy = src
	try
		if(context)
			. = spawn_npc_in_zone(mob_type, where, context, finalize = FALSE, constructor_args = constructor_args)
		else
			var/list/spawn_args = list(where)
			spawn_args += constructor_args || list()
			. = new mob_type(arglist(spawn_args))
	catch(var/exception/error)
		GLOB.human_spawn_anatomy = previous
		constructing_type = null
		throw error
	GLOB.human_spawn_anatomy = previous
	constructing_type = null

/**
 * Queues a human NPC to be built at `where`. Returns the order; qdel() it to cancel.
 *
 * * npc_type - a /mob/living/carbon/human/npc typepath
 * * where - where it appears (its turf is used)
 * * on_spawned - called with the new mob straight after it is built, the same tick
 * * look - overrides the type's npc_look: a /obj/effect/mob_spawn typepath, a /datum/bounty_look or a
 *   /datum/bounty_record
 * * outfit - overrides the type's npc_outfit: an outfit typepath, or a /datum/human_npc_outfit_table
 *   typepath to pick one by zone and rank
 * * name - overrides the type's npc_name
 * * faction - overrides the type's faction list
 * * context - a /datum/npc_spawn_context (voidcrew/modules/npc_scaling/); the body is built through
 *   spawn_npc_in_zone() and the context finalised after on_spawned
 * * immediate - build it now instead of queueing it (admin tools, tests)
 * * dir - the way it faces when it appears (a mapped spawner's dir), or NONE for its own
 */
/proc/spawn_human_npc(npc_type, atom/where, datum/callback/on_spawned, look, outfit, name, list/faction, datum/npc_spawn_context/context, immediate = FALSE, dir = NONE)
	var/datum/human_npc_order/order = new(npc_type, where, on_spawned, look, outfit, name, faction, context)
	order.dir = dir
	if(immediate)
		order.fulfil()
	else
		SShuman_npcs.queue += order
	return order

/// One queued human NPC. Holds what spawn_human_npc() was given until the body is built.
/datum/human_npc_order
	var/npc_type
	var/datum/human_spawn_anatomy/anatomy
	var/anatomy_ready = FALSE
	var/turf/where
	var/datum/callback/on_spawned
	var/look
	var/datum/outfit/outfit
	var/name
	var/list/faction
	var/datum/npc_spawn_context/context
	/// The way it faces when built, or NONE
	var/dir = NONE
	/// The area its spot was in when queued: the order is dropped if the spot has been reused since
	var/area/where_area
	/// Weakref to the map region its spot was in when queued (a packed encounter's footprint or a
	/// reservation), for the same check; null on a level that isn't packed
	var/datum/weakref/where_region
	/// The ZONE_* it is dressed for, once known (resolve_zone())
	var/zone
	/// world.time it was queued
	var/queued_at = 0
	/// world.time it may next look up a zone it is waiting for
	var/next_zone_check = 0
	/// Weakref to the mob once it is built
	var/datum/weakref/spawned_ref
	/// Set once fulfil() has run, whether or not it made a mob
	var/done = FALSE

/datum/human_npc_order/New(npc_type, atom/where, datum/callback/on_spawned, look, outfit, name, list/faction, datum/npc_spawn_context/context)
	if(!ispath(npc_type, /mob/living/carbon/human/npc))
		CRASH("spawn_human_npc() was given [npc_type], which is not a human NPC type")
	src.npc_type = npc_type
	src.where = get_turf(where)
	src.where_area = src.where?.loc
	var/datum/region = map_region_for_turf(src.where)
	src.where_region = region ? WEAKREF(region) : null
	src.on_spawned = on_spawned
	src.look = look
	src.outfit = outfit
	src.name = name
	src.faction = faction?.Copy()
	src.context = context
	queued_at = world.time

/datum/human_npc_order/Destroy(force)
	SShuman_npcs.queue -= src
	release()
	return ..()

/// Drops what the order held, so a fulfilled order keeps nothing alive.
/datum/human_npc_order/proc/release()
	QDEL_NULL(anatomy)
	where = null
	where_area = null
	where_region = null
	on_spawned = null
	look = null
	outfit = null
	faction = null
	context = null

/// Whether its body is dressed from an outfit table, and so needs to know its zone first.
/datum/human_npc_order/proc/needs_zone()
	if(ispath(outfit, /datum/human_npc_outfit_table))
		return TRUE
	if(outfit)
		return FALSE
	var/mob/living/carbon/human/npc/npc_path = npc_type
	return !initial(npc_path.npc_outfit) && ispath(initial(npc_path.npc_outfit_table), /datum/human_npc_outfit_table)

/**
 * The zone to dress it for, or null while it is still unknown and worth waiting for: its context's
 * zone, else the zone of its spawn turf (a ship's overmap tile when aboard one). `now` settles for
 * green instead of waiting, as does an order that has waited HUMAN_NPC_ZONE_WAIT.
 */
/datum/human_npc_order/proc/resolve_zone(now = TRUE)
	if(!isnull(zone))
		return zone
	zone = context?.zone_type || get_zone_type_for_player_turf(where)
	if(isnull(zone) && (now || isnull(context) || world.time >= queued_at + HUMAN_NPC_ZONE_WAIT))
		zone = ZONE_GREEN
	return zone

/// Whether it can be built now: it doesn't need a zone, or its zone is known. A waiting order looks
/// its zone up at most once a second.
/datum/human_npc_order/proc/ready()
	if(!isnull(zone) || !needs_zone())
		return TRUE
	if(world.time < next_zone_check)
		return FALSE
	next_zone_check = world.time + 1 SECONDS
	return !isnull(resolve_zone(now = FALSE))

/**
 * Whether the spot it was queued for is still the same place. An order can wait in the queue (up to
 * HUMAN_NPC_ZONE_WAIT for its zone); by then the ruin or planet it was for may have unloaded and its
 * turfs been reused by something else. The spot must still exist, be in the same area and the same
 * packed map region, and not have become a wall.
 */
/datum/human_npc_order/proc/spot_still_valid()
	if(isnull(where) || QDELETED(where))
		return FALSE
	if(where.loc != where_area)
		return FALSE
	// A region that registers after the spot was queued (a planet level coming up late) is fine; one
	// that has gone, or been replaced by another, means the ground was recycled.
	if(where_region)
		var/datum/region = where_region.resolve()
		if(!region || map_region_for_turf(where) != region)
			return FALSE
	return !isclosedturf(where)

/// Builds the NPC now. Returns it, or null if it couldn't be built.
/datum/human_npc_order/proc/fulfil()
	if(done)
		return spawned_ref?.resolve()
	done = TRUE
	SShuman_npcs.queue -= src
	var/mob/living/carbon/human/npc/npc
	if(spot_still_valid())
		if(anatomy)
			npc = anatomy.construct(npc_type, where, list(src), context)
		else if(context)
			npc = spawn_npc_in_zone(npc_type, where, context, finalize = FALSE, constructor_args = list(src))
		else
			npc = new npc_type(where, src)
	if(QDELETED(npc))
		release()
		return null
	spawned_ref = WEAKREF(npc)
	if(dir)
		npc.setDir(dir)
	SShuman_npcs.spawned_total++
	on_spawned?.Invoke(npc)
	context?.finalize(npc)
	release()
	return npc

/// Executes one budgeted turn, leaving a pending order at the front for the next fire.
/datum/human_npc_order/proc/advance()
	if(done)
		return spawned_ref?.resolve()
	if(anatomy_ready)
		return fulfil()
	if(!anatomy)
		anatomy = new_anatomy()
	var/started = TICK_USAGE_REAL
	while(!anatomy.prepare_step())
		if(SShuman_npcs.spawn_budget_due(started))
			return null
	// Start the final constructor with a fresh dispatch budget.
	anatomy_ready = TRUE
	return null

/**
 * The body parts to prepare. Species in the list below get their own limbs and organs at once. Making a whole human
 * first, throwing its limbs and organs away and putting in others is about half of what such an NPC costs.
 * A species may be listed if its on_species_gain() doesn't look at the organs the body had before; the unit test
 * voidcrew_npc_direct_species compares both ways of building each one. "npc_direct_species" in RUSTDREAM_DISABLE or
 * rustdream_disable turns it off.
 */
/datum/human_npc_order/proc/new_anatomy()
	var/static/list/direct_species = list(
		/datum/species/ethereal = TRUE,
		/datum/species/ethereal/lustrous = TRUE,
		/datum/species/fly = TRUE,
		/datum/species/human/felinid = TRUE,
		/datum/species/jelly = TRUE,
		/datum/species/lizard = TRUE,
		/datum/species/lizard/silverscale = TRUE,
		/datum/species/moth = TRUE,
		/datum/species/plasmaman = TRUE,
		/datum/species/pod = TRUE,
		/datum/species/skeleton = TRUE,
		/datum/species/zombie = TRUE,
	)
	var/mob/living/carbon/human/npc/path = npc_type
	var/wanted = look || initial(path.npc_look)
	var/species
	var/datum/bounty_look/face
	if(ispath(wanted, /obj/effect/mob_spawn))
		var/obj/effect/mob_spawn/spawner = wanted
		species = initial(spawner.mob_species)
	else if(istype(wanted, /datum/bounty_record))
		face = bounty_ensure_look(wanted)
	else if(istype(wanted, /datum/bounty_look))
		face = wanted
	if(!direct_species[face?.species || species] || face?.features?[FEATURE_LEGS] == DIGITIGRADE_LEGS || !rd_feature_enabled("npc_direct_species"))
		return new /datum/human_spawn_anatomy(species)
	var/datum/human_spawn_anatomy/parts = new(null, face?.species || species)
	parts.final_species = parts.initial_species
	parts.initial_species = null
	return parts

/// Marks a human NPC as admin-spawned (spawn_human_npcs verb).
/proc/human_npc_mark_admin_spawned(mob/living/carbon/human/npc/npc)
	npc.flags_1 |= ADMIN_SPAWNED_1

SUBSYSTEM_DEF(human_npcs)
	name = "Human NPCs"
	flags = SS_NO_INIT
	wait = 1
	runlevels = RUNLEVEL_LOBBY | RUNLEVELS_DEFAULT
	/// Orders waiting to be built, oldest first
	var/list/datum/human_npc_order/queue = list()
	/// Dead human NPCs whose corpses may be cleaned up
	var/list/mob/living/carbon/human/npc/corpses = list()
	/// The corpses this sweep still has to look at
	var/list/mob/living/carbon/human/npc/corpse_run = list()
	/// world.time of the next corpse sweep
	var/next_sweep = 0
	/// Human NPCs built this round
	var/spawned_total = 0
	/// Corpses cleaned up this round
	var/faded_total = 0
	/// Living NPCs walking out (npc_walk_out())
	var/list/mob/living/carbon/human/npc/leavers = list()
	/// world.time of the next check of the leavers
	var/next_leaver_sweep = 0
	/// NPCs that walked out this round
	var/left_total = 0
	/// Coloured clothes NPCs may wear whose sprites aren't made yet, each list(greyscale config, colours). Null until listed.
	var/list/clothes_to_colour

/datum/controller/subsystem/human_npcs/stat_entry(msg)
	msg = "Q:[length(queue)]|Made:[spawned_total]|Bodies:[length(corpses)]|Faded:[faded_total]|Leaving:[length(leavers)]|Left:[left_total]"
	return ..()

/datum/controller/subsystem/human_npcs/fire(resumed = FALSE)
	if(length(queue))
		process_spawns(HUMAN_NPC_SPAWNS_PER_FIRE, sliced = TRUE)
		if(MC_TICK_CHECK)
			return
	else
		colour_clothes_ahead()
		if(MC_TICK_CHECK)
			return
	if(length(leavers) && world.time >= next_leaver_sweep)
		next_leaver_sweep = world.time + HUMAN_NPC_LEAVER_SWEEP_INTERVAL
		sweep_leavers()
		if(MC_TICK_CHECK)
			return
	if(!length(corpse_run))
		if(world.time < next_sweep || !length(corpses))
			return
		next_sweep = world.time + HUMAN_NPC_CORPSE_SWEEP_INTERVAL
		corpse_run = corpses.Copy()
	var/deleted = 0
	while(length(corpse_run))
		var/mob/living/carbon/human/npc/body = corpse_run[length(corpse_run)]
		corpse_run.len--
		if(QDELETED(body))
			corpses -= body
			continue
		if(body.npc_corpse_expired())
			body.npc_fade()
			faded_total++
			deleted++
		if(deleted >= HUMAN_NPC_CORPSE_DELETES_PER_FIRE || MC_TICK_CHECK)
			return

/// Both the MC allocation and the local preparation slice apply to this dispatch.
/datum/controller/subsystem/human_npcs/proc/spawn_budget_due(started)
	return MC_TICK_CHECK || TICK_USAGE_TO_MS(started) >= 10

/// Builds up to `budget` queued NPCs, oldest first, passing over orders still waiting for their zone.
/// Returns how many it built.
/datum/controller/subsystem/human_npcs/proc/process_spawns(budget = HUMAN_NPC_SPAWNS_PER_FIRE, sliced = FALSE)
	. = 0
	var/index = 1
	while(index <= length(queue) && . < budget)
		var/datum/human_npc_order/order = queue[index]
		if(QDELETED(order) || order.done)
			queue.Cut(index, index + 1)
			continue
		if(!order.ready())
			index++
			continue
		if(sliced)
			if(order.advance())
				.++
			// The core constructor publishes one complete mob or leaves the order pending.
			return
		if(order.fulfil())
			.++

/// Deletes the NPCs walking out that may go now (npc_may_vanish()).
/datum/controller/subsystem/human_npcs/proc/sweep_leavers()
	for(var/mob/living/carbon/human/npc/leaver as anything in leavers.Copy())
		if(QDELETED(leaver) || leaver.stat == DEAD)
			leavers -= leaver
			continue
		if(leaver.npc_may_vanish())
			leaver.npc_vanish()
			left_total++

/datum/controller/subsystem/human_npcs/proc/track_corpse(mob/living/carbon/human/npc/body)
	corpses |= body

/datum/controller/subsystem/human_npcs/proc/forget_corpse(mob/living/carbon/human/npc/body)
	corpses -= body
	corpse_run -= body

/**
 * Map placement for a human NPC: queues `npc_type` here when the map loads, so a ruin full of them
 * builds over several ticks.
 */
/obj/effect/spawner/human_npc
	name = "human NPC spawner"
	icon = 'icons/effects/mapping_helpers.dmi'
	icon_state = "mobspawner"
	/// The /mob/living/carbon/human/npc typepath to spawn
	var/npc_type
	/// A name for this one NPC (a mapped character), or null for its type's
	var/npc_name
	/// Factions for this one NPC (a mapped camp's own side), or null for its type's
	var/list/npc_faction
	/// The family root this type is: never mapped and places nothing, so it may have no npc_type. A
	/// family's own root subtype sets this to itself (tests make one of every type).
	var/abstract_spawner_type = /obj/effect/spawner/human_npc

/// Called with the NPC once it is built, or null. Must not hold a ref to the spawner: it is gone by then.
/obj/effect/spawner/human_npc/proc/npc_spawned_callback()
	return null

/obj/effect/spawner/human_npc/Initialize(mapload)
	. = ..()
	if(!ispath(npc_type, /mob/living/carbon/human/npc))
		if(type != abstract_spawner_type)
			stack_trace("[type] at [AREACOORD(src)] has no human NPC type to spawn")
		return
#ifdef UNIT_TESTS
	// The create-and-destroy test makes one of every type on one tile; it isn't a map, so place nothing.
	if(GLOB.running_create_and_destroy)
		return
#endif
	// The mapped spawner's dir is the way the NPC faces.
	spawn_human_npc(npc_type, get_turf(src), npc_spawned_callback(), name = npc_name, faction = npc_faction, context = get_npc_spawn_context(), dir = dir)
