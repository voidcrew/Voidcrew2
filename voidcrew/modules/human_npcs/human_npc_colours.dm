/**
 * # Colouring NPC clothes before anyone wears them
 *
 * The first person of the round in a new colour of cloth waits for its sprites to be made, 2 to 3 ms each and up to
 * eight for one outfit. SShuman_npcs makes the ones human NPCs can wear while it has nobody to build, one a tick.
 * "npc_clothes_ahead" in RUSTDREAM_DISABLE or rustdream_disable turns it off.
 */

/// Makes one set of sprites an NPC's clothes will need.
/datum/controller/subsystem/human_npcs/proc/colour_clothes_ahead()
	if(isnull(clothes_to_colour))
		clothes_to_colour = list()
		if(rd_feature_enabled("npc_clothes_ahead"))
			clothes_to_colour = human_npc_coloured_clothes()
		return
	if(!length(clothes_to_colour))
		return
	var/list/wanted = clothes_to_colour[length(clothes_to_colour)]
	clothes_to_colour.len--
	SSgreyscale.GetColoredIconByType(wanted[1], wanted[2])

/// Every coloured sprite set the clothes of human NPCs use, each list(greyscale config, colours).
/proc/human_npc_coloured_clothes()
	var/list/outfits = list()
	var/list/items = list()
	for(var/table_type in typesof(/datum/human_npc_outfit_table))
		var/datum/human_npc_outfit_table/table = human_npc_singleton(table_type)
		for(var/name in table.vars - "vars")
			var/value = table.vars[name]
			for(var/choice in (islist(value) ? value : list(value)))
				if(ispath(choice, /datum/outfit))
					outfits[choice] = TRUE
				else if(ispath(choice, /datum/human_npc_layer))
					var/datum/human_npc_layer/layer = human_npc_singleton(choice)
					items |= list(layer.suit, layer.head, layer.mask, layer.gloves, layer.shoes, layer.neck)
	for(var/mob/living/carbon/human/npc/npc_type as anything in subtypesof(/mob/living/carbon/human/npc))
		var/outfit = initial(npc_type.npc_outfit)
		if(ispath(outfit, /datum/outfit))
			outfits[outfit] = TRUE
	for(var/datum/outfit/outfit as anything in outfits)
		items |= list(
			initial(outfit.uniform), initial(outfit.suit), initial(outfit.back), initial(outfit.belt), initial(outfit.ears),
			initial(outfit.glasses), initial(outfit.gloves), initial(outfit.head), initial(outfit.mask), initial(outfit.neck),
			initial(outfit.shoes), initial(outfit.l_hand), initial(outfit.r_hand), initial(outfit.suit_store), initial(outfit.accessory),
		)
	. = list()
	var/list/listed = list()
	for(var/obj/item/item as anything in items)
		if(!ispath(item, /obj/item))
			continue
		var/colours = initial(item.greyscale_colors)
		if(!colours)
			continue
		// What update_greyscale() makes for any item of this type
		for(var/config in list(initial(item.greyscale_config), initial(item.greyscale_config_worn), initial(item.greyscale_config_inhand_left), initial(item.greyscale_config_inhand_right)))
			if(!config || listed["[config][colours]"])
				continue
			listed["[config][colours]"] = TRUE
			. += list(list(config, colours))
