/datum/antagonist/crew
	name = "\improper Ship Crewmember"
	hud_icon = 'voidcrew/icons/mob/huds/faction_hud.dmi'
	antag_hud_name = "FRND"
	show_in_roundend = FALSE
	show_in_antagpanel = FALSE
	silent = TRUE
	/// This is a faction/HUD marker handed to every member of a ship team, not a real antag role.
	/// Without these flags every crewmember counts as an antagonist to is_antag() and the global antag lists.
	antag_flags = ANTAG_FAKE|ANTAG_SKIP_GLOBAL_LIST
	ui_name = null // No objectives button for regular crew
	/// The specific ship team this antagonist datum is for (supports multi-crew)
	var/datum/team/voidcrew/crew_team
	/// Per-member friendly marker image hosted on crew_team.crew_hud when shared team HUD is active.
	var/image/crew_marker_image
	/// Mob currently holding crew_marker_image in the shared team HUD.
	var/mob/crew_marker_mob
	/// Whether team_hud_ref points at crew_team.crew_hud (must not be qdeleted by /datum/antagonist/Destroy).
	var/shared_crew_hud = FALSE

/datum/antagonist/crew/get_team()
	return crew_team

/datum/antagonist/crew/Destroy()
	// Leaked crew datums otherwise pin their team: /datum/antagonist/Destroy knows
	// nothing about this var
	if(shared_crew_hud)
		remove_shared_crew_hud(owner?.current)
	crew_team = null
	return ..()

/datum/antagonist/crew/apply_innate_effects(mob/living/mob_override)
	var/mob/living/crew_mob = mob_override || owner.current
	add_team_hud(crew_mob)
	// override: a re-apply on the same body (mind transfer bookkeeping) must not runtime
	RegisterSignal(crew_mob, COMSIG_ATOM_EXAMINE, PROC_REF(on_examined), override = TRUE)

/datum/antagonist/crew/remove_innate_effects(mob/living/mob_override)
	var/mob/living/crew_mob = mob_override || owner?.current
	if(crew_mob)
		UnregisterSignal(crew_mob, COMSIG_ATOM_EXAMINE)
	if(shared_crew_hud)
		remove_shared_crew_hud(crew_mob)
	return ..()

/datum/antagonist/crew/proc/remove_shared_crew_hud(mob/target)
	var/mob/marker_mob = target || crew_marker_mob
	var/datum/atom_hud/alternate_appearance/crew_team/hud = team_hud_ref?.resolve()
	if(hud && !QDELETED(hud))
		if(marker_mob)
			hud.remove_crew_member(marker_mob, crew_marker_image)
			hud.hide_from(marker_mob, absolute = TRUE)
	else if(marker_mob && crew_marker_image)
		LAZYREMOVE(marker_mob.update_on_z, crew_marker_image)
	QDEL_NULL(crew_marker_image)
	crew_marker_mob = null
	team_hud_ref = null
	shared_crew_hud = FALSE

/// The green box the team HUD draws over crewmates has no explanation anywhere
/// in game - players repeatedly asked what it was. Spell it out on examine, only
/// to the people who can actually see the marker (fellow team members).
/datum/antagonist/crew/proc/on_examined(mob/living/source, mob/examiner, list/examine_list)
	SIGNAL_HANDLER
	if(examiner == source || !examiner?.mind || !crew_team)
		return
	if(!(examiner.mind in crew_team.members))
		return
	examine_list += span_notice("The green marker over [source.p_them()] means [source.p_they()] [source.p_are()] part of your ship's crew.")


GLOBAL_LIST_EMPTY_TYPED(voidcrew_crew_team_huds, /datum/atom_hud/alternate_appearance/crew_team)

/// Shared friendly-marker HUD for one /datum/team/voidcrew, replacing one
/// per-member /datum/atom_hud per crewmember (O(1) HUD z-level listeners per
/// ship instead of O(crew_size) per player).
/datum/atom_hud/alternate_appearance/crew_team
	uses_global_hud_category = FALSE
	var/datum/weakref/team_ref
	var/list/signals_registering = list(
		COMSIG_MOB_ANTAGONIST_REMOVED,
		COMSIG_MOB_GHOSTIZED,
		COMSIG_MOB_MIND_TRANSFERRED_INTO,
		COMSIG_MOB_MIND_TRANSFERRED_OUT_OF,
	)

/datum/atom_hud/alternate_appearance/crew_team/New(key, datum/weakref/team)
	team_ref = team
	GLOB.voidcrew_crew_team_huds += src
	return ..(key)

/datum/atom_hud/alternate_appearance/crew_team/Destroy()
	GLOB.voidcrew_crew_team_huds -= src
	team_ref = null
	return ..()

/datum/atom_hud/alternate_appearance/crew_team/mobShouldSee(mob/viewer)
	if(viewer.mind?.crew_markers_hidden)
		return FALSE
	var/datum/team/antag_team = team_ref?.resolve()
	if(isnull(antag_team))
		return FALSE
	return !!(viewer.mind in antag_team.members)

/datum/atom_hud/alternate_appearance/crew_team/track_mob(mob/new_viewer)
	RegisterSignals(new_viewer, signals_registering, PROC_REF(check_hud), override = TRUE)

/datum/atom_hud/alternate_appearance/crew_team/untrack_mob(mob/former_viewer)
	UnregisterSignal(former_viewer, signals_registering)

/datum/atom_hud/alternate_appearance/crew_team/proc/add_crew_member(mob/target, image/marker)
	if(!target || !marker)
		return
	LAZYADD(target.update_on_z, marker)
	LAZYINITLIST(target.hud_list)
	target.hud_list[appearance_key] = marker
	add_atom_to_hud(target)
	target.set_hud_image_active(appearance_key, exclusive_hud = src)

/datum/atom_hud/alternate_appearance/crew_team/proc/remove_crew_member(mob/target, image/marker)
	if(!target)
		return
	remove_atom_from_hud(target)
	LAZYREMOVE(target.hud_list, appearance_key)
	if(!QDELETED(target))
		target.set_hud_image_inactive(appearance_key)
	if(marker)
		LAZYREMOVE(target.update_on_z, marker)

/// The same marker, but each crewmember can turn it off for themselves (see toggle_crew_markers()).
/datum/antagonist/crew/add_team_hud(mob/target, antag_to_check)
	if(crew_team && rd_feature_enabled("fast_z_layer_move"))
		if(shared_crew_hud)
			remove_shared_crew_hud(crew_marker_mob)
		else
			QDEL_NULL(team_hud_ref)
		if(QDELETED(crew_team.crew_hud))
			crew_team.crew_hud = new /datum/atom_hud/alternate_appearance/crew_team("voidcrew_team_hud_[REF(crew_team)]", WEAKREF(crew_team))
		var/datum/atom_hud/alternate_appearance/crew_team/hud = crew_team.crew_hud
		crew_marker_image = hud_image_on(target)
		crew_marker_mob = target
		shared_crew_hud = TRUE
		hud.add_crew_member(target, crew_marker_image)
		team_hud_ref = WEAKREF(hud)
		hud.apply_to_new_mob(target)
		for(var/datum/mind/teammate as anything in crew_team.members)
			if(teammate.current)
				hud.apply_to_new_mob(teammate.current)
		for(var/datum/atom_hud/alternate_appearance/basic/has_antagonist/antag_hud as anything in GLOB.has_antagonist_huds)
			antag_hud.apply_to_new_mob(owner.current)
		return
	if(shared_crew_hud)
		remove_shared_crew_hud(crew_marker_mob)
	else
		QDEL_NULL(team_hud_ref)
	team_hud_ref = WEAKREF(target.add_alt_appearance(
		/datum/atom_hud/alternate_appearance/basic/has_antagonist/crew,
		"antag_team_hud_[REF(src)]",
		hud_image_on(target),
		antag_to_check || type,
		get_team() && WEAKREF(get_team()),
	))
	for(var/datum/atom_hud/alternate_appearance/basic/has_antagonist/antag_hud as anything in GLOB.has_antagonist_huds)
		antag_hud.apply_to_new_mob(owner.current)

/datum/atom_hud/alternate_appearance/basic/has_antagonist/crew

/datum/atom_hud/alternate_appearance/basic/has_antagonist/crew/mobShouldSee(mob/viewer)
	return !viewer.mind?.crew_markers_hidden && ..()

/datum/mind
	/// Whether this one's turned off the green markers over their crewmates.
	var/crew_markers_hidden = FALSE

/mob/living/verb/toggle_crew_markers()
	set name = "Toggle Crew Markers"
	set category = "IC"
	set desc = "Show or hide the green marker over your crewmates."
	if(!mind)
		return
	mind.crew_markers_hidden = !mind.crew_markers_hidden
	for(var/datum/atom_hud/alternate_appearance/basic/has_antagonist/crew/marker in GLOB.has_antagonist_huds)
		if(mind.crew_markers_hidden)
			marker.hide_from(src, absolute = TRUE)
		else
			marker.apply_to_new_mob(src)
	for(var/datum/atom_hud/alternate_appearance/crew_team/team_hud as anything in GLOB.voidcrew_crew_team_huds)
		if(mind.crew_markers_hidden)
			team_hud.hide_from(src, absolute = TRUE)
		else
			team_hud.apply_to_new_mob(src)
	to_chat(src, span_notice("Crew markers [mind.crew_markers_hidden ? "hidden" : "shown"]."))
