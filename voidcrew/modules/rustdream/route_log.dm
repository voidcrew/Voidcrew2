/// Why the last planet export (rd_spec) returned null. Read only right after a failed export.
GLOBAL_VAR(rd_export_reason)

/// Record why a planet cannot be exported to the engine and return null, for `return rd_export_fail(...)`.
/proc/rd_export_fail(reason)
	GLOB.rd_export_reason = reason
	return null

/// Every place the game turns down the engine route says so in worldgen.log, so a planet that
/// quietly builds on the DM generator can be traced to the table entry that sent it there.
/proc/rd_route_log(text)
	WRITE_LOG(GLOB.worldgen_log, "RD-ROUTE [text]")

/// Log a decline once per distinct message. Planet contacts prepare plans repeatedly.
/proc/rd_route_decline(text)
	var/static/list/seen = list()
	if(seen[text])
		return
	seen[text] = TRUE
	rd_route_log("declined: [text]")

/// Accepted stock surveys use the normal route. Report each actual fallback or refusal.
/obj/structure/overmap/planet/proc/rd_report_survey_route(action, reason)
	var/message = "Planet [display_name || name] ([initial(planet.planet_template)]) [action]: [reason || "worker unavailable"]."
	log_admin(message)
	message_admins(message)

/// Null when the authored recipe route is open, otherwise why it is not.
/proc/rd_recipe_route_block(datum/planet_recipe/definition)
	if(!CONFIG_GET(flag/rustdream_recipe_planets))
		return "config rustdream_recipe_planets is off"
	for(var/system in list("recipe_perimeter", "recipe", "level_commit_bands", "level_cleanup"))
		if(!rd_has(system))
			return "engine system [system] unavailable"
	if(!rd_can_commit_planet())
		return "native level commit unavailable"
	if(initial(definition.queues_terrain_air) && (!rd_has("recipe_ordered_air") || !rd_has("level_vertical", 2)))
		return "recipe queues terrain air and the engine lacks recipe_ordered_air or level_vertical 2"
	return null

/// Null when the general terrain-table route is open for this generator, otherwise why not.
/proc/rd_table_route_block(datum/worldgen_v2/generator_type)
	if(!ispath(generator_type, /datum/worldgen_v2) || !initial(generator_type.uses_terrain_table))
		return "no recipe or terrain table"
	var/switch_name = initial(generator_type.rd_table_switch)
	if(switch_name && !rd_feature_enabled(switch_name))
		return "disabled by [switch_name]"
	if(!CONFIG_GET(flag/rustdream_recipe_planets))
		return "config rustdream_recipe_planets is off"
	for(var/system in list("planet_table", "recipe_perimeter", "level_commit_bands", "level_cleanup"))
		if(!rd_has(system))
			return "engine system [system] unavailable"
	if(!rd_can_commit_planet())
		return "native level commit unavailable"
	return null

/// Route an ordinary approach of this planet template takes, and why. Contact-specific limits
/// (large planet leases, slot size) are checked and logged when a contact prepares its plan.
/// Returns list("route" = "recipe" | "table" | "engine" | "dm" | "none", "why" = text, "classes" = list or null).
/proc/rd_planet_route(datum/planet/template_type)
	var/list/route = list("route" = "dm", "why" = "", "classes" = null)
	if(!rd_has("planet", 2) || !rd_has("job"))
		route["why"] = "native planet bridge unavailable"
		return route
	if(ispath(template_type, /datum/planet/multiz))
		var/datum/planet_recipe/definition = initial(template_type.recipe_type)
		if(definition)
			var/block = rd_recipe_route_block(definition)
			if(block)
				route["why"] = block
				return route
			route["route"] = "recipe"
			route["why"] = "authored recipe [definition]"
			return route
		var/datum/planet/multiz/multiz_template = template_type
		var/datum/worldgen_v2/worldgen_type = initial(multiz_template.worldgen_type)
		var/table_block = rd_table_route_block(worldgen_type)
		if(table_block)
			route["why"] = table_block
			return route
		route["route"] = "table"
		route["why"] = "terrain table [worldgen_type]"
		return route
	var/levels = initial(template_type.planet_levels)
	if(levels > 1 && !rd_can_commit_planet())
		route["route"] = "none"
		route["why"] = "[levels]-level planet needs native level commit; the deep survey is refused"
		return route
	if(initial(template_type.whole_level) && initial(template_type.planet_size) == PLANET_LARGE_SIZE && !rd_large_planet_marker())
		route["route"] = "none"
		route["why"] = "large planet not enabled (rustdream_big_planet); the wide survey is refused"
		return route
	var/datum/planet/definition = new template_type
	var/list/spec = definition.rd_spec(2)
	var/reason = GLOB.rd_export_reason
	if(isnull(spec))
		qdel(definition)
		route["route"] = levels > 1 ? "none" : "dm"
		route["why"] = "cannot export: [reason || "unknown reason"]"
		return route
	var/list/classes = spec["tile_classes"]
	route["classes"] = classes
	if(CONFIG_GET(flag/rustdream_classic_recipes) && rd_has("recipe") && rd_planet_classic_recipe_supported(template_type))
		if(definition.rd_classic_recipe_handle())
			route["route"] = "recipe"
			route["why"] = "classic recipe"
		else
			var/recipe_error = GLOB.rd_export_reason || "classic recipe rejected by the engine"
			route["route"] = (!spec["requires_level_recipe"] && definition.rd_type_handle(2)) ? "engine" : (levels > 1 ? "none" : "dm")
			route["why"] = recipe_error
	else if(spec["requires_level_recipe"])
		route["route"] = levels > 1 ? "none" : "dm"
		route["why"] = "per-level terrain settings require an enabled classic recipe"
	else
		route["route"] = definition.rd_type_handle(2) ? "engine" : (levels > 1 ? "none" : "dm")
		route["why"] = GLOB.rd_export_reason || "engine generator[CONFIG_GET(flag/rustdream_classic_recipes) ? "" : "; rustdream_classic_recipes is off"]"
	qdel(definition)
	return route

/// One table at boot: every planet template with the route it will take, then every biome turf
/// class those planets use and whether the native build certifies it.
/proc/rd_log_route_table()
	var/list/templates = list()
	for(var/datum/overmap/planet/planet_type as anything in subtypesof(/datum/overmap/planet))
		var/datum/planet/template = initial(planet_type.planet_template)
		if(!template)
			continue
		if(!templates[template])
			templates[template] = list()
		templates[template] += "[planet_type]"
	rd_route_log("table begin: [length(templates)] planet templates, bridge [rd_api() ? "API [rd_api()]" : "off"]")
	var/list/class_users = list()
	for(var/datum/planet/template as anything in templates)
		var/list/route = rd_planet_route(template)
		var/list/contacts = templates[template]
		rd_route_log("planet [template] route=[route["route"]] why=\"[route["why"]]\" contacts=[contacts.Join(",")]")
		var/list/classes = route["classes"]
		for(var/path in classes)
			if(!class_users[path])
				class_users[path] = list()
			class_users[path] += "[template]"
	var/list/certified = rd_local_image_classes()
	for(var/path in class_users)
		var/list/users = class_users[path]
		var/why = SSrd_planet_tiles.discovered_classes[path]
		var/status = (path in certified) ? "certified" : "not certified (initialised one at a time)"
		rd_route_log("class [path] [status] planets=[users.Join(",")][why && !(path in certified) ? " why=[why]" : ""]")
	rd_route_log("table end")
