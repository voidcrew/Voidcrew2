/// One chart contact gets a full physical plane. Other sites retain the legacy map geometry.
/proc/rd_large_planet_marker()
	switch(CONFIG_GET(string/rustdream_big_planet))
		if("lava")
			return /obj/structure/overmap/planet/lava/big
		if("ice")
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
/datum/controller/subsystem/overmap/proc/has_large_planet_lease()
	for(var/datum/map_zone/zone as anything in map_zones)
		if(zone.tenant_class == MAP_TENANT_CLASS_LARGE_PLANET && zone.used_slot_count() && !zone.has_free_slot(MAP_TENANT_CLASS_LARGE_PLANET))
			return TRUE
	return FALSE

/datum/map_footprint/proc/is_exclusive_planet()
	return tenant_class == MAP_TENANT_CLASS_WHOLE_PLANET || tenant_class == MAP_TENANT_CLASS_LARGE_PLANET
