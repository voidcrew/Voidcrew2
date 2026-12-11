/// Exact eager turf classes can declare a floor aperture independently of an image row.
/datum/rd_vertical_class
	var/turf/path
	var/vertical
	var/see_through = FALSE

/datum/rd_vertical_class/planet_shaft
	path = /turf/open/openspace/planet_stack
	vertical = "open"

/datum/rd_vertical_class/fungal_shaft
	path = /turf/open/openspace/mycelial
	vertical = "open"

/datum/rd_vertical_class/root_bridge
	path = /turf/open/misc/mycelial/root_bridge/chasm
	vertical = "window"

/datum/controller/subsystem/rd_planet_tiles/var/list/vertical_classes
/datum/controller/subsystem/rd_planet_tiles/var/list/see_through_classes

/datum/controller/subsystem/rd_planet_tiles/proc/register_vertical_classes()
	var/list/rows = list()
	var/list/see_through = list()
	var/list/groups = rd_class_declarations()
	for(var/path in groups)
		var/datum/rd_certified_class/group = groups[path]
		rows[path] = group.vertical
		if(group.see_through)
			see_through[path] = TRUE
	for(var/type in subtypesof(/datum/rd_vertical_class))
		var/datum/rd_vertical_class/row = type
		var/path = initial(row.path)
		var/vertical = initial(row.vertical)
		if(rows[path] && rows[path] != vertical)
			throw EXCEPTION("Conflicting RustDream vertical declarations for [path]")
		rows[path] = vertical
		if(initial(row.see_through))
			see_through[path] = TRUE
	for(var/path in rows)
		RD_CALL("rd_class_vertical")(path, rows[path])
	if(rd_has("level_see_through"))
		for(var/turf/path as anything in see_through)
			if(!rows[path] || rows[path] == "solid")
				throw EXCEPTION("RustDream see-through class [path] must declare a non-solid vertical mode")
			if(!initial(path.rd_see_through))
				throw EXCEPTION("RustDream see-through class [path] must set rd_see_through = TRUE")
			RD_CALL("rd_class_see_through")(path, TRUE)
	vertical_classes = rows
	see_through_classes = see_through
	return TRUE
