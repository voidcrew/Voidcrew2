/// Until rd_region_contents is available, take a coordinate-scoped snapshot in
/// slices. Recheck location when consuming it: an item may have left on a ship.
/// The per-turf empty() and final uninitialized-space sweep reconcile late drops.
/datum/space_level/proc/rd_delete_contents(list/turfs, datum/rd_planet_plan/budget)
	var/list/members = list()
	var/list/region = list()
	for(var/turf/tile as anything in turfs)
		region[tile] = TRUE
		for(var/atom/movable/member as anything in tile.contents.Copy())
			if(member != tile.lighting_object && !isobserver(member))
				members += member
			budget.check_budget()
		budget.check_budget()
	ghostize_teardown_mobs(turfs)
	for(var/atom/movable/member as anything in members)
		if(!QDELETED(member) && region[member.loc] && !istype(member, /mob/dead))
			if(istype(member, /obj/machinery/duct))
				var/obj/machinery/duct/duct = member
				duct.drop_on_wrench = null
			qdel(member)
		budget.check_budget()

/// Keep normal turf Destroy hooks until a region release can retire the
/// remaining per-tile state. Both sweeps are scoped to the departing footprint.
/obj/structure/overmap/planet/proc/rd_teardown()
	var/datum/rd_planet_plan/budget = new
	budget.work_left = footprint.get_width() * footprint.get_height() * 4
	budget.deadline = world.time + 10 SECONDS
	remove_mapzone(throttled = budget)
	qdel(budget)
