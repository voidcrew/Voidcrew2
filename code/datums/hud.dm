/* HUD DATUMS */

GLOBAL_LIST_EMPTY(all_huds)

///gets filled by each /datum/atom_hud/New().
///associative list of the form: list(hud category = list(all global atom huds that use that category))
GLOBAL_LIST_EMPTY(huds_by_category)

//GLOBAL HUD LIST
GLOBAL_ALIST_INIT(huds, alist( // VOIDCREW EDIT CHANGE - BYOND 516.1670+ rejects number keys in list() (tg #93801)
	DATA_HUD_SECURITY_BASIC = new /datum/atom_hud/data/human/security/basic(),
	DATA_HUD_SECURITY_ADVANCED = new /datum/atom_hud/data/human/security/advanced(),
	DATA_HUD_MEDICAL_BASIC = new /datum/atom_hud/data/human/medical/basic(),
	DATA_HUD_MEDICAL_ADVANCED = new /datum/atom_hud/data/human/medical/advanced(),
	DATA_HUD_DIAGNOSTIC = new /datum/atom_hud/data/diagnostic(),
	DATA_HUD_BOT_PATH = new /datum/atom_hud/data/bot_path(),
	DATA_HUD_ABDUCTOR = new /datum/atom_hud/abductor(),
	DATA_HUD_AI_DETECT = new /datum/atom_hud/ai_detector(),
	DATA_HUD_FAN = new /datum/atom_hud/data/human/fan_hud(),
	DATA_HUD_MALF_APC = new /datum/atom_hud/data/malf_apc(),
))

GLOBAL_LIST_INIT(trait_to_hud, list(
	TRAIT_SECURITY_HUD = DATA_HUD_SECURITY_ADVANCED,
	TRAIT_MEDICAL_HUD = DATA_HUD_MEDICAL_ADVANCED,
	TRAIT_DIAGNOSTIC_HUD = DATA_HUD_DIAGNOSTIC,
	TRAIT_BOT_PATH_HUD = DATA_HUD_BOT_PATH,
))

/datum/atom_hud
	///associative list of the form: list(z level = list(hud atom)).
	///tracks what hud atoms for this hud exists in what z level so we can only give users
	///the hud images that they can actually see.
	var/list/atom/hud_atoms = list()

	///associative list of the form: list(z level = list(hud user client mobs)).
	///tracks mobs that can "see" us
	// by z level so when they change z's we can adjust what images they see from this hud.
	var/list/hud_users = list()

	///used for signal tracking purposes, associative list of the form: list(hud atom = TRUE) that isn't separated by z level
	var/list/atom/hud_atoms_all_z_levels = list()

	///used for signal tracking purposes, associative list of the form: list(hud user = number of times this hud was added to this user).
	///that isn't separated by z level
	var/list/mob/hud_users_all_z_levels = list()

	///these will be the indexes for the atom's hud_list
	var/list/hud_icons = list()

	///mobs associated with the next time this hud can be added to them
	var/list/next_time_allowed = list()
	///mobs that have triggered the cooldown and are queued to see the hud, but do not yet
	var/list/queued_to_see = list()
	/// huduser = list(atoms with their hud hidden) - aka everyone hates targeted invisibility
	var/list/hud_exceptions = list()
	///whether or not this atom_hud type updates the global huds_by_category list.
	///some subtypes can't work like this since they're supposed to "belong" to
	///one target atom each. it will still go in the other global hud lists.
	var/uses_global_hud_category = TRUE

/datum/atom_hud/New()
	GLOB.all_huds += src
	for(var/z_level in 1 to world.maxz)
		hud_atoms += list(list())
		hud_users += list(list())

	RegisterSignal(SSdcs, COMSIG_GLOB_NEW_Z, PROC_REF(add_z_level_huds))

	if(uses_global_hud_category)
		for(var/hud_icon in hud_icons)
			GLOB.huds_by_category[hud_icon] += list(src)

/datum/atom_hud/Destroy()
	for(var/mob/mob as anything in hud_users_all_z_levels)
		hide_from(mob)

	for(var/atom/atom as anything in hud_atoms_all_z_levels)
		remove_atom_from_hud(atom)

	if(uses_global_hud_category)
		for(var/hud_icon in hud_icons)
			LAZYREMOVEASSOC(GLOB.huds_by_category, hud_icon, src)

	GLOB.all_huds -= src
	return ..()

/datum/atom_hud/proc/add_z_level_huds()
	SIGNAL_HANDLER
	hud_atoms += list(list())
	hud_users += list(list())

///returns a list of all hud atoms in the given z level and linked lower z levels (because hud users in higher z levels can see below)
/datum/atom_hud/proc/get_hud_atoms_for_z_level(z_level)
	if(z_level <= 0)
		return FALSE
	if(z_level > length(hud_atoms))
		stack_trace("get_hud_atoms_for_z_level() was given a z level index out of bounds of hud_atoms!")
		return FALSE

	// VOIDCREW EDIT START: avoid list allocations and level_trait calls when empty or only one connected z-level has atoms.
	if(rd_feature_enabled("fast_z_layer_move"))
		if(!length(hud_atoms_all_z_levels))
			return null
		var/list/first = hud_atoms[z_level]
		var/list/merged
		var/list/mz = SSmapping.multiz_levels
		var/mz_len = length(mz)
		var/max_links = 10
		while(max_links && z_level <= mz_len && mz[z_level]?[Z_LEVEL_DOWN])
			z_level--
			max_links--
			var/list/lower = hud_atoms[z_level]
			if(!length(lower))
				continue
			if(!length(first))
				first = lower
			else if(!merged)
				merged = first + lower
			else
				merged += lower
		return merged || (length(first) ? first : null)
	// VOIDCREW EDIT END

	. = list()
	. += hud_atoms[z_level]

	var/max_number_of_linked_z_levels_i_care_to_support_here = 10

	while(max_number_of_linked_z_levels_i_care_to_support_here)
		var/lower_z_level_exists = SSmapping.level_trait(z_level, ZTRAIT_DOWN)

		if(lower_z_level_exists)
			z_level--
			. += hud_atoms[z_level]
			max_number_of_linked_z_levels_i_care_to_support_here--
			continue

		else
			break

///returns a list of all hud users in the given z level and linked upper z levels (because hud users in higher z levels can see below)
/datum/atom_hud/proc/get_hud_users_for_z_level(z_level)
	if(z_level > length(hud_users) || z_level <= 0)
		stack_trace("get_hud_atoms_for_z_level() was given a z level index [z_level] out of bounds 1->[length(hud_users)] of hud_atoms!")
		return FALSE

	// VOIDCREW EDIT START: avoid list allocations and level_trait calls when empty or only one connected z-level has users.
	if(rd_feature_enabled("fast_z_layer_move"))
		if(!length(hud_users_all_z_levels))
			return null
		var/list/first = hud_users[z_level]
		var/list/merged
		var/list/mz = SSmapping.multiz_levels
		var/mz_len = length(mz)
		var/max_links = 10
		while(max_links && z_level <= mz_len && mz[z_level]?[Z_LEVEL_UP])
			z_level++
			max_links--
			var/list/upper = hud_users[z_level]
			if(!length(upper))
				continue
			if(!length(first))
				first = upper
			else if(!merged)
				merged = first + upper
			else
				merged += upper
		return merged || (length(first) ? first : null)
	// VOIDCREW EDIT END

	. = list()
	. += hud_users[z_level]

	var/max_number_of_linked_z_levels_i_care_to_support_here = 10

	while(max_number_of_linked_z_levels_i_care_to_support_here)
		var/upper_level_exists = SSmapping.level_trait(z_level, ZTRAIT_UP)

		if(upper_level_exists)
			z_level++
			. += hud_users[z_level]
			max_number_of_linked_z_levels_i_care_to_support_here--
			continue

		else
			break

///show this hud to the passed in user
/datum/atom_hud/proc/show_to(mob/new_viewer)
	if(!new_viewer)
		return

	if(!hud_users_all_z_levels[new_viewer])
		hud_users_all_z_levels[new_viewer] = 1

		RegisterSignal(new_viewer, COMSIG_QDELETING, PROC_REF(unregister_atom), override = TRUE) //both hud users and hud atoms use these signals
		RegisterSignal(new_viewer, COMSIG_MOVABLE_Z_CHANGED, PROC_REF(on_atom_or_user_z_level_changed), override = TRUE)

		var/turf/their_turf = get_turf(new_viewer)
		if(!their_turf)
			return
		hud_users[their_turf.z][new_viewer] = TRUE

		if(next_time_allowed[new_viewer] > world.time)
			if(!queued_to_see[new_viewer])
				addtimer(CALLBACK(src, PROC_REF(show_hud_images_after_cooldown), new_viewer), next_time_allowed[new_viewer] - world.time)
				queued_to_see[new_viewer] = TRUE

		else
			next_time_allowed[new_viewer] = world.time + ADD_HUD_TO_COOLDOWN
			for(var/atom/hud_atom_to_add as anything in get_hud_atoms_for_z_level(their_turf.z))
				add_atom_to_single_mob_hud(new_viewer, hud_atom_to_add)
	else
		hud_users_all_z_levels[new_viewer] += 1 //increment the number of times this hud has been added to this hud user

///Hides the images in this hud from former_viewer
///If absolute is set to true, this will forcefully remove the hud, even if sources in theory remain
/datum/atom_hud/proc/hide_from(mob/former_viewer, absolute = FALSE)
	if(!former_viewer || !hud_users_all_z_levels[former_viewer])
		return

	hud_users_all_z_levels[former_viewer] -= 1//decrement number of sources for this hud on this user (bad way to track i know)

	if (absolute || hud_users_all_z_levels[former_viewer] <= 0)//if forced or there aren't any sources left, remove the user

		if(!hud_atoms_all_z_levels[former_viewer])//make sure we aren't unregistering changes on a mob that's also a hud atom for this hud
			UnregisterSignal(former_viewer, COMSIG_MOVABLE_Z_CHANGED)
			UnregisterSignal(former_viewer, COMSIG_QDELETING)

		hud_users_all_z_levels -= former_viewer

		if(next_time_allowed[former_viewer])
			next_time_allowed -= former_viewer

		var/turf/their_turf = get_turf(former_viewer)
		if(their_turf)
			hud_users[their_turf.z] -= former_viewer

		if(queued_to_see[former_viewer])
			queued_to_see -= former_viewer
		else if (their_turf)
			for(var/atom/hud_atom as anything in get_hud_atoms_for_z_level(their_turf.z))
				remove_atom_from_single_hud(former_viewer, hud_atom)

/// add new_hud_atom to this hud
/datum/atom_hud/proc/add_atom_to_hud(atom/new_hud_atom)
	if(!new_hud_atom)
		return FALSE

	// No matter where or who you are, you matter to me :)
	RegisterSignal(new_hud_atom, COMSIG_MOVABLE_Z_CHANGED, PROC_REF(on_atom_or_user_z_level_changed), override = TRUE)
	RegisterSignal(new_hud_atom, COMSIG_QDELETING, PROC_REF(unregister_atom), override = TRUE) //both hud atoms and hud users use these signals
	hud_atoms_all_z_levels[new_hud_atom] = TRUE

	var/turf/atom_turf = get_turf(new_hud_atom)
	if(!atom_turf)
		return TRUE

	hud_atoms[atom_turf.z] |= new_hud_atom

	for(var/mob/mob_to_show as anything in get_hud_users_for_z_level(atom_turf.z))
		if(!queued_to_see[mob_to_show])
			add_atom_to_single_mob_hud(mob_to_show, new_hud_atom)
	return TRUE

/// remove this atom from this hud completely
/datum/atom_hud/proc/remove_atom_from_hud(atom/hud_atom_to_remove)
	if(!hud_atom_to_remove || !hud_atoms_all_z_levels[hud_atom_to_remove])
		return FALSE

	//make sure we aren't unregistering a hud atom that's also a hud user mob
	if(!hud_users_all_z_levels[hud_atom_to_remove])
		UnregisterSignal(hud_atom_to_remove, COMSIG_MOVABLE_Z_CHANGED)
		UnregisterSignal(hud_atom_to_remove, COMSIG_QDELETING)

	var/turf/atom_turf = get_turf(hud_atom_to_remove)
	// VOIDCREW EDIT START: only hud users on z-levels that can see atom_turf hold its images.
	if(atom_turf && rd_feature_enabled("fast_human_destroy"))
		var/list/z_users = get_hud_users_for_z_level(atom_turf.z)
		if(length(z_users))
			remove_atom_from_all_huds(z_users, hud_atom_to_remove)
	else
		for(var/mob/mob_to_remove as anything in hud_users_all_z_levels)
			remove_atom_from_single_hud(mob_to_remove, hud_atom_to_remove)
	// VOIDCREW EDIT END

	hud_atoms_all_z_levels -= hud_atom_to_remove

	if(!atom_turf)
		return TRUE

	hud_atoms[atom_turf.z] -= hud_atom_to_remove

	return TRUE

///adds a newly active hud category's image on a hud atom to every mob that could see it
/datum/atom_hud/proc/add_single_hud_category_on_atom(atom/hud_atom, hud_category_to_add)
	if(!hud_atom?.active_hud_list?[hud_category_to_add] || QDELING(hud_atom) || !(hud_category_to_add in hud_icons))
		return FALSE

	if(!hud_atoms_all_z_levels[hud_atom])
		add_atom_to_hud(hud_atom)
		return TRUE

	var/turf/atom_turf = get_turf(hud_atom)
	if(!atom_turf)
		return FALSE

	for(var/mob/hud_user as anything in get_hud_users_for_z_level(atom_turf.z))
		if(!hud_user.client)
			continue
		if(!hud_exceptions[hud_user] || !(hud_atom in hud_exceptions[hud_user]))
			hud_user.client.images |= hud_atom.active_hud_list[hud_category_to_add]

	return TRUE

///removes the image or images in hud_atom.hud_list[hud_category_to_remove] from every mob that can see it but leaves every other image
///from that atom there.
/datum/atom_hud/proc/remove_single_hud_category_on_atom(atom/hud_atom, hud_category_to_remove)
	if(QDELETED(hud_atom) || !(hud_category_to_remove in hud_icons) || !hud_atoms_all_z_levels[hud_atom])
		return FALSE

	if(!hud_atom.active_hud_list)
		remove_atom_from_hud(hud_atom)
		return TRUE

	var/turf/atom_turf = get_turf(hud_atom)
	if(!atom_turf)
		return FALSE

	for(var/mob/hud_user as anything in get_hud_users_for_z_level(atom_turf.z))
		if(!hud_user.client)
			continue
		hud_user.client.images -= hud_atom.active_hud_list[hud_category_to_remove]//by this point it shouldn't be in active_hud_list

	return TRUE

///when a hud atom or hud user changes z levels this makes sure it gets the images it needs and removes the images it doesn't need.
///because of how signals work we need the same proc to handle both use cases because being a hud atom and being a hud user aren't mutually exclusive
/datum/atom_hud/proc/on_atom_or_user_z_level_changed(atom/movable/moved_atom, turf/old_turf, turf/new_turf)
	SIGNAL_HANDLER
	// VOIDCREW EDIT START: avoid redundant lookups and empty-list calls on z transitions.
	var/fast = rd_feature_enabled("fast_z_layer_move")
	var/is_user = hud_users_all_z_levels[moved_atom]
	var/is_atom = hud_atoms_all_z_levels[moved_atom]
	var/mob/moved_mob = ismob(moved_atom) ? moved_atom : null
	var/list/mz = fast ? SSmapping.multiz_levels : null
	var/mz_len = length(mz)
	if(old_turf)
		var/old_z = old_turf.z
		if(is_user)
			hud_users[old_z] -= moved_atom
			if(!fast || (moved_mob?.client && length(hud_atoms_all_z_levels)))
				var/list/old_atoms = (fast && (old_z > mz_len || !mz[old_z]?[Z_LEVEL_DOWN])) ? hud_atoms[old_z] : get_hud_atoms_for_z_level(old_z)
				if(!fast || length(old_atoms))
					remove_all_atoms_from_single_hud(moved_atom, old_atoms)

		if(is_atom)
			hud_atoms[old_z] -= moved_atom
			//this wont include moved_atom since its removed
			if(!fast || (moved_atom.active_hud_list && length(hud_users_all_z_levels)))
				var/list/old_users = (fast && (old_z > mz_len || !mz[old_z]?[Z_LEVEL_UP])) ? hud_users[old_z] : get_hud_users_for_z_level(old_z)
				if(!fast || length(old_users))
					remove_atom_from_all_huds(old_users, moved_atom)

	if(new_turf)
		var/new_z = new_turf.z
		if(is_user)
			hud_users[new_z][moved_atom] = TRUE //hud users is associative, hud atoms isn't
			if(!fast || (moved_mob?.client && length(hud_atoms_all_z_levels)))
				var/list/new_atoms = (fast && (new_z > mz_len || !mz[new_z]?[Z_LEVEL_DOWN])) ? hud_atoms[new_z] : get_hud_atoms_for_z_level(new_z)
				if(!fast || length(new_atoms))
					add_all_atoms_to_single_mob_hud(moved_atom, new_atoms)

		if(is_atom)
			hud_atoms[new_z] |= moved_atom
			if(!fast || (moved_atom.active_hud_list && length(hud_users_all_z_levels)))
				var/list/new_users = (fast && (new_z > mz_len || !mz[new_z]?[Z_LEVEL_UP])) ? hud_users[new_z] : get_hud_users_for_z_level(new_z)
				if(!fast || length(new_users))
					add_atom_to_all_mob_huds(new_users, moved_atom)
	// VOIDCREW EDIT END

/// add just hud_atom's hud images (that are part of this atom_hud) to requesting_mob's client.images list
/datum/atom_hud/proc/add_atom_to_single_mob_hud(mob/requesting_mob, atom/hud_atom) //unsafe, no sanity apart from client
	if(!requesting_mob || !requesting_mob.client || !hud_atom)
		return

	for(var/hud_category in (hud_icons & hud_atom.active_hud_list))
		if(!hud_exceptions[requesting_mob] || !(hud_atom in hud_exceptions[requesting_mob]))
			requesting_mob.client.images |= hud_atom.active_hud_list[hud_category]

/// all passed in hud_atoms's hud images (that are part of this atom_hud) to requesting_mob's client.images list
/// optimization of [/datum/atom_hud/proc/add_atom_to_single_mob_hud] for hot cases, we assert that no nulls will be passed in via the list
/datum/atom_hud/proc/add_all_atoms_to_single_mob_hud(mob/requesting_mob, list/atom/hud_atoms) //unsafe, no sanity apart from client
	if(!requesting_mob || !requesting_mob.client)
		return

	// Hud entries this mob ignores
	var/list/mob_exceptions = hud_exceptions[requesting_mob]

	// VOIDCREW EDIT START: batch client.images additions during z-level transitions.
	if(rd_feature_enabled("fast_z_layer_move"))
		var/atom_count = length(hud_atoms)
		var/icon_count = length(hud_icons)
		if(!atom_count || !icon_count)
			return
		if(atom_count == 1 && icon_count == 1)
			var/atom/only_atom = hud_atoms[1]
			if(!mob_exceptions || !(only_atom in mob_exceptions))
				var/output = only_atom.active_hud_list?[hud_icons[1]]
				if(output)
					requesting_mob.client.images |= output
			return
		var/list/images_to_add = list()
		for(var/hud_category in hud_icons)
			for(var/atom/hud_atom as anything in hud_atoms)
				if(mob_exceptions && (hud_atom in mob_exceptions))
					continue
				var/image/output = hud_atom.active_hud_list?[hud_category]
				if(!output)
					continue
				images_to_add += output
		if(length(images_to_add))
			requesting_mob.client.images |= images_to_add
		return
	// VOIDCREW EDIT END

	for(var/hud_category in hud_icons)
		for(var/atom/hud_atom as anything in hud_atoms)
			if(mob_exceptions && (hud_atom in hud_exceptions[requesting_mob]))
				continue
			var/image/output = hud_atom.active_hud_list?[hud_category]
			// byond throws a fit if you try to add null to the images list
			if(!output)
				continue
			requesting_mob.client.images |= output

/// add just hud_atom's hud images (that are part of this atom_hud) to all the requesting_mobs's client.images list
/// optimization of [/datum/atom_hud/proc/add_atom_to_single_mob_hud] for hot cases, we assert that no nulls will be passed in via the list
/datum/atom_hud/proc/add_atom_to_all_mob_huds(list/mob/requesting_mobs, atom/hud_atom) //unsafe, no sanity apart from client
	if(!hud_atom?.active_hud_list)
		return

	// VOIDCREW EDIT START: skip empty user lists and single-icon list allocations during z transitions.
	if(rd_feature_enabled("fast_z_layer_move"))
		if(!length(requesting_mobs) || !length(hud_icons))
			return
		if(length(hud_icons) == 1)
			var/output = hud_atom.active_hud_list[hud_icons[1]]
			if(!output)
				return
			var/list/single_exceptions = hud_exceptions
			for(var/mob/requesting_mob as anything in requesting_mobs)
				if(!requesting_mob.client)
					continue
				if(!single_exceptions[requesting_mob] || !(hud_atom in single_exceptions[requesting_mob]))
					requesting_mob.client.images |= output
			return
	// VOIDCREW EDIT END

	var/list/images_to_add = list()
	for(var/hud_category in (hud_icons & hud_atom.active_hud_list))
		images_to_add |= hud_atom.active_hud_list[hud_category]
	if(!length(images_to_add) && rd_feature_enabled("fast_z_layer_move")) // VOIDCREW EDIT: skip empty image broadcast.
		return

	// Cache for sonic speed, lists are structs
	var/list/exceptions = hud_exceptions
	for(var/mob/requesting_mob as anything in requesting_mobs)
		if(!requesting_mob.client)
			continue
		if(!exceptions[requesting_mob] || !(hud_atom in exceptions[requesting_mob]))
			requesting_mob.client.images |= images_to_add

/// remove every hud image for this hud on atom_to_remove from client_mob's client.images list
/datum/atom_hud/proc/remove_atom_from_single_hud(mob/client_mob, atom/atom_to_remove)
	if(!client_mob || !client_mob.client || !atom_to_remove?.active_hud_list)
		return
	for(var/hud_image in hud_icons)
		client_mob.client.images -= atom_to_remove.active_hud_list[hud_image]

/// remove every hud image for this hud pulled from atoms_to_remove from client_mob's client.images list
/// optimization of [/datum/atom_hud/proc/remove_atom_from_single_hud] for hot cases, we assert that no nulls will be passed in via the list
/datum/atom_hud/proc/remove_all_atoms_from_single_hud(mob/client_mob, list/atom/atoms_to_remove)
	if(!client_mob || !client_mob.client)
		return
	// VOIDCREW EDIT START: batch client.images removals during z-level transitions.
	if(rd_feature_enabled("fast_z_layer_move"))
		var/atom_count = length(atoms_to_remove)
		var/icon_count = length(hud_icons)
		if(!atom_count || !icon_count)
			return
		if(atom_count == 1 && icon_count == 1)
			var/atom/only_atom = atoms_to_remove[1]
			var/output = only_atom.active_hud_list?[hud_icons[1]]
			if(output)
				client_mob.client.images -= output
			return
		var/list/images_to_remove = list()
		for(var/hud_image in hud_icons)
			for(var/atom/atom_to_remove as anything in atoms_to_remove)
				var/image/output = atom_to_remove.active_hud_list?[hud_image]
				if(output)
					images_to_remove += output
		if(length(images_to_remove))
			client_mob.client.images -= images_to_remove
		return
	// VOIDCREW EDIT END
	for(var/hud_image in hud_icons)
		for(var/atom/atom_to_remove as anything in atoms_to_remove)
			client_mob.client.images -= atom_to_remove.active_hud_list?[hud_image]

/// remove every hud image for this hud on atom_to_remove from client_mobs's client.images list
/// optimization of [/datum/atom_hud/proc/remove_atom_from_single_hud] for hot cases, we assert that no nulls will be passed in via the list
/datum/atom_hud/proc/remove_atom_from_all_huds(list/mob/client_mobs, atom/atom_to_remove)
	if(!atom_to_remove?.active_hud_list)
		return

	// VOIDCREW EDIT START: skip empty user lists and single-icon list allocations during z transitions.
	if(rd_feature_enabled("fast_z_layer_move"))
		if(!length(client_mobs) || !length(hud_icons))
			return
		if(length(hud_icons) == 1)
			var/output = atom_to_remove.active_hud_list[hud_icons[1]]
			if(!output)
				return
			for(var/mob/client_mob as anything in client_mobs)
				if(!client_mob.client)
					continue
				client_mob.client.images -= output
			return
	// VOIDCREW EDIT END

	var/list/images_to_remove = list()
	for(var/hud_image in hud_icons)
		images_to_remove |= atom_to_remove.active_hud_list[hud_image]
	if(!length(images_to_remove) && rd_feature_enabled("fast_z_layer_move")) // VOIDCREW EDIT: skip empty image broadcast.
		return

	for(var/mob/client_mob as anything in client_mobs)
		if(!client_mob.client)
			continue
		client_mob.client.images -= images_to_remove

/datum/atom_hud/proc/unregister_atom(datum/source, force)
	SIGNAL_HANDLER
	hide_from(source, TRUE)
	remove_atom_from_hud(source)

/datum/atom_hud/proc/hide_single_atomhud_from(mob/hud_user, atom/hidden_atom)

	if(hud_users_all_z_levels[hud_user])
		remove_atom_from_single_hud(hud_user, hidden_atom)

	if(!hud_exceptions[hud_user])
		hud_exceptions[hud_user] = list(hidden_atom)
	else
		hud_exceptions[hud_user] += hidden_atom

/datum/atom_hud/proc/unhide_single_atomhud_from(mob/hud_user, atom/hidden_atom)
	hud_exceptions[hud_user] -= hidden_atom

	var/turf/hud_atom_turf = get_turf(hidden_atom)

	if(!hud_atom_turf)
		return

	if(hud_users[hud_atom_turf.z][hud_user])
		add_atom_to_single_mob_hud(hud_user, hidden_atom)

/datum/atom_hud/proc/show_hud_images_after_cooldown(mob/queued_hud_user)
	if(!queued_to_see[queued_hud_user])
		return

	queued_to_see -= queued_hud_user
	next_time_allowed[queued_hud_user] = world.time + ADD_HUD_TO_COOLDOWN

	var/turf/user_turf = get_turf(queued_hud_user)
	if(!user_turf)
		return

	for(var/atom/hud_atom_to_show as anything in get_hud_atoms_for_z_level(user_turf.z))
		add_atom_to_single_mob_hud(queued_hud_user, hud_atom_to_show)

//MOB PROCS
/mob/proc/reload_huds()
	var/turf/our_turf = get_turf(src)
	if(!our_turf)
		return

	for(var/datum/atom_hud/hud in GLOB.all_huds)
		if(hud?.hud_users_all_z_levels[src])
			for(var/atom/hud_atom as anything in hud.get_hud_atoms_for_z_level(our_turf.z))
				hud.add_atom_to_single_mob_hud(src, hud_atom)

/mob/dead/new_player/reload_huds()
	return

/mob/proc/add_click_catcher()
	client.screen += client.void

/mob/dead/new_player/add_click_catcher()
	return
