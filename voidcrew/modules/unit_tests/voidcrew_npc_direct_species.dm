#define NPC_BUILDS_COMPARED 6

/**
 * A queued NPC of another species gets that species' limbs and organs at once instead of a human's first. Six of each
 * are built both ways and every value of their bodies, limbs, organs and species compared. A value the six ordinary
 * ones don't agree on is random, and one all six agree on must turn up among the six built directly.
 */
/datum/unit_test/voidcrew_npc_direct_species

/datum/unit_test/voidcrew_npc_direct_species/Run()
	var/list/looks = list(
		/obj/effect/mob_spawn/corpse/human/pirate/faction/lustrous,
		/obj/effect/mob_spawn/corpse/human/pirate/faction/silverscale,
		/obj/effect/mob_spawn/corpse/human/pirate/faction/skeleton,
		/obj/effect/mob_spawn/corpse/human/plasmaman,
		/obj/effect/mob_spawn/corpse/human/zombie,
	)
	for(var/species in list(/datum/species/ethereal, /datum/species/fly, /datum/species/human/felinid, /datum/species/jelly, /datum/species/lizard, /datum/species/moth, /datum/species/plasmaman, /datum/species/pod))
		looks += bounty_roll_look(species, MALE)
	for(var/look in looks)
		compare(look)
		CHECK_TICK

/datum/unit_test/voidcrew_npc_direct_species/proc/compare(look)
	var/label = "[look]"
	if(istype(look, /datum/bounty_look))
		var/datum/bounty_look/face = look
		label = "wanted [face.species]"
	var/list/ordinary = list()
	var/list/direct = list()
	for(var/i in 1 to NPC_BUILDS_COMPARED)
		ordinary += list(build(look, FALSE, label))
		direct += list(build(look, TRUE, label))
	var/list/first = ordinary[1]
	var/list/names = first.Copy()
	for(var/name in direct[1])
		names[name] = TRUE
	var/wrong = 0
	for(var/name in names)
		var/expected = first[name] || "nothing"
		var/constant = TRUE
		for(var/list/facts as anything in ordinary)
			if((facts[name] || "nothing") != expected)
				constant = FALSE
		if(!constant)
			continue
		var/found = FALSE
		var/seen
		for(var/list/facts as anything in direct)
			seen = facts[name] || "nothing"
			if(seen == expected)
				found = TRUE
		if(!found && ++wrong <= 30)
			TEST_FAIL("[label]: [name] is [seen], not [expected]")

/// Builds one NPC and returns everything known about its body, value by name.
/datum/unit_test/voidcrew_npc_direct_species/proc/build(look, direct, label)
	var/datum/human_npc_order/order = new /datum/human_npc_order(/mob/living/carbon/human/npc/sample/thug, run_loc_floor_bottom_left, null, look, /datum/outfit)
	if(direct)
		order.anatomy = order.new_anatomy()
		if(rd_feature_enabled("npc_direct_species"))
			TEST_ASSERT_NOTNULL(order.anatomy.final_species, "[label] is not built directly")
	else
		order.anatomy = new /datum/human_spawn_anatomy
	while(!order.anatomy.prepare_step())
		continue
	var/mob/living/carbon/human/npc/npc = order.fulfil()
	TEST_ASSERT_NOTNULL(npc, "[label] was not built")
	. = list()
	describe(., "mob", npc, npc)
	describe(., "dna", npc.dna, npc)
	describe(., "species", npc.dna.species, npc)
	describe(., "physiology", npc.physiology, npc)
	describe(., "language", npc.get_language_holder(), npc)
	for(var/obj/item/bodypart/limb as anything in npc.bodyparts)
		describe(., limb.body_zone, limb, npc)
	for(var/obj/item/organ/organ as anything in npc.organs)
		describe(., organ.slot, organ, npc)
	var/list/drawn = list()
	for(var/overlay in npc.overlays)
		var/mutable_appearance/part = overlay
		var/layer = "[part.layer]"
		drawn[layer] = drawn[layer] + 1
		.["drawn on layer [layer], #[drawn[layer]]"] = "[part.icon] [part.icon_state]"
	for(var/atom/movable/thing as anything in npc.contents)
		.["inside [thing.type]"] = "[.["inside [thing.type]"] + 1]"
	qdel(order)
	qdel(npc)

/datum/unit_test/voidcrew_npc_direct_species/proc/describe(list/facts, label, datum/thing, mob/living/carbon/body)
	var/static/list/skipped = list("vars", "tag", "gender", "physique", "limb_gender", "phomeme_type", "gc_destroyed", "cached_ref", "weak_reference")
	for(var/name in thing.vars)
		if(name in skipped)
			continue
		var/value = thing.vars[name]
		if(islist(value))
			var/list/entries = value
			switch(name)
				if("mutation_index", "default_mutation_genes")
					facts["[label] [name]"] = "[length(entries)] entries"
					var/datum/species/human/human = GLOB.species_prototypes[/datum/species/human]
					facts["[label] [name] human"] = "[human.inert_mutation in entries]"
				if("blood_dna_info")
					var/datum/blood_type/blood = entries[entries[1]]
					facts["[label] blood"] = "[blood.type]"
					if(entries[1] == "Unknown DNA")
						facts["[label] blood"] = "nobody's"
					else if(blood == body.get_bloodtype())
						facts["[label] blood"] = "the body's"
					else if(istype(blood, /datum/blood_type/human))
						facts["[label] blood"] = "a human's"
				if("_status_traits", "_listen_lookup", "filter_data", "faction", "_datum_components", "understood_languages", "spoken_languages", "blocked_languages", "actions")
					var/list/keys = list()
					for(var/entry in entries)
						var/datum/entry_datum = entry
						keys += istype(entry_datum) ? "[entry_datum.type]" : "[entry]"
					facts["[label] [name]"] = jointext(sort_list(keys), ", ")
				else
					facts["[label] [name]"] = "[length(entries)] entries"
		else if(isdatum(value))
			var/datum/held = value
			facts["[label] [name]"] = "[held.type]"
		else
			facts["[label] [name]"] = "[value]"

#undef NPC_BUILDS_COMPARED
