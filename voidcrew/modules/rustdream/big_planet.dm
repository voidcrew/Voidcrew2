/// One chart contact gets a full physical plane. Other sites retain the legacy map geometry.
/proc/rd_large_planet_marker()
	switch(CONFIG_GET(string/rustdream_big_planet))
		if("lava", "lava_pair")
			return /obj/structure/overmap/planet/lava/big
		if("ice", "ice_pair")
			return /obj/structure/overmap/planet/ice/big
	return null

/datum/planet/lava/big
	whole_level = TRUE
	planet_size = PLANET_LARGE_SIZE

/datum/planet/snow/big
	whole_level = TRUE
	planet_size = PLANET_LARGE_SIZE

/datum/overmap/planet/lava/big
	name = "Greater Lava Planet"
	spawn_rate = -1
	planet_template = /datum/planet/lava/big

/datum/overmap/planet/ice/big
	name = "Greater Frozen Planet"
	spawn_rate = -1
	planet_template = /datum/planet/snow/big

/obj/structure/overmap/planet/lava/big
	planet = /datum/overmap/planet/lava/big

/obj/structure/overmap/planet/ice/big
	planet = /datum/overmap/planet/ice/big

/// Checked without yielding in the allocator. An uncertified release still occupies its lease.
/datum/controller/subsystem/overmap/proc/large_planet_leases()
	var/count = 0
	for(var/datum/map_zone/zone as anything in map_zones)
		if(zone.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET && zone.used_slot_count() && !zone.has_free_slot(MAP_TENANT_CLASS_LARGE_PLANET))
			count++
	return count

/datum/map_footprint/proc/is_exclusive_planet()
	return tenant_class == MAP_TENANT_CLASS_WHOLE_PLANET || tenant_class == MAP_TENANT_CLASS_LARGE_PLANET

/datum/controller/subsystem/machines
	var/list/rd_resetting_powernets
	var/rd_powernet_index

/// Complete the live snapshot in ordinary iteration order before starting machines.
/datum/controller/subsystem/machines/proc/rd_reset_planet_powernets()
	if(!rd_resetting_powernets)
		rd_resetting_powernets = powernets.Copy()
		rd_powernet_index = 1
	while(rd_powernet_index <= length(rd_resetting_powernets))
		var/datum/powernet/network = rd_resetting_powernets[rd_powernet_index++]
		if(!QDELETED(network))
			network.reset()
		if(MC_TICK_CHECK)
			return FALSE
	rd_resetting_powernets = null
	return TRUE

/// Snapshot the old edges without yielding. Avoid changing a 255-wide site's
/// physical extent beneath a build or an unload that already selected its rectangles.
/datum/controller/subsystem/mapping/proc/rd_occupied_edge_levels()
	var/list/levels = list()
	for(var/datum/space_level/level as anything in z_list)
		for(var/datum/map_footprint/site as anything in level.footprints)
			var/obj/structure/overmap/planet/owner = site.owner
			if(!istype(owner) || !site.is_whole_level() || !owner.is_terrain_planet())
				continue
			if(owner.loading || owner.unloading)
				return null
			levels += level
			break
	return levels

/// Called before the first expanded bounds can be observed by a player.
/// The added row and column are virgin basic space with no air links or occupants.
/datum/space_level/proc/rd_seal_exposed_edges(old_x, old_y)
	var/list/strips = list()
	if(world.maxx > old_x)
		strips += list(list(old_x + 1, 1, old_x + 1, old_y))
	if(world.maxy > old_y)
		strips += list(list(1, old_y + 1, world.maxx, old_y + 1))
	var/cordon = rd_cordon_plane_type()
	var/area/space_area = GLOB.areas_by_type[world.area]
	var/native = cordon && space_area?.area_has_base_lighting && !space_area._listen_lookup?[COMSIG_ATOM_AFTER_SUCCESSFUL_INITIALIZED_ON] && !SSdcs._listen_lookup?[COMSIG_GLOB_ATOM_AFTER_POST_INIT]
	for(var/list/strip as anything in strips)
		var/applied = FALSE
		if(native)
			try
				applied = RD_CALL("rd_level_release")(z_value, strip[1], strip[2], strip[3] - strip[1] + 1, strip[4] - strip[2] + 1, cordon, space_area)
			catch(var/exception/error)
				log_mapping("Falling back to ordinary cordon on expanded z[z_value]: [error.desc]")
		if(!applied)
			for(var/turf/tile as anything in block(strip[1], strip[2], z_value, strip[3], strip[4], z_value))
				place_cordon_turf(tile)
	cordon_placed = TRUE
	LAZYINITLIST(cordon_strips)
	cordon_strips += strips

/// A whole-level template at the large size. Any such template may chart, stacked or not.
/proc/rd_large_planet_template(datum/planet/template)
	return ispath(template, /datum/planet) && initial(template.whole_level) && initial(template.planet_size) == PLANET_LARGE_SIZE

/// Whether this round can chart a large planet: the configured contact, or a large family
/// in the ordinary dynamic rotation (spawn_rate -1 marks admin and test contacts).
/proc/rd_large_planets_charted()
	if(rd_large_planet_marker())
		return TRUE
	for(var/datum/overmap/planet/kind as anything in subtypesof(/datum/overmap/planet))
		if(initial(kind.spawn_rate) > 0 && rd_large_planet_template(initial(kind.planet_template)))
			return TRUE
	return FALSE
