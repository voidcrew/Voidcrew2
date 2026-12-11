/// The rows are needed before the worker resolves any image IDs. Do this at boot
/// after the shared gas tables exist, even when nobody plots a course.
SUBSYSTEM_DEF(rd_planet_tiles)
	name = "RustDream planet tiles"
	flags = SS_NO_FIRE
	init_stage = INITSTAGE_MAX
	dependencies = list(/datum/controller/subsystem/air, /datum/controller/subsystem/mapping)
	var/ready = FALSE
	var/list/certified_classes = list()
	/// Attempt each new terrain class once, including refusals.
	var/list/discovered_classes = list()
	/// Exact class tables for the DM portion of a native commit receipt.
	var/list/eager_image_classes
	var/list/horizontal_air_classes
	var/region_all_type = FALSE

/datum/controller/subsystem/rd_planet_tiles/Initialize()
	if(rd_ho_is_builder())
		return SS_INIT_NO_NEED
	. = register_tiles()
	rd_log_route_table()

/datum/controller/subsystem/rd_planet_tiles/proc/register_tiles()
	if(!rd_has("level", 2) || !rd_has("vars") || !rd_has("planet", 2) || !rd_has("job"))
		rd_route_decline("planet tile registration skipped: the engine lacks level 2, vars, planet 2 or job")
		return SS_INIT_SUCCESS
	try
		RD_CALL("rd_var_bind")(list( \
			list(/turf, "generating_biome", "tile", "palette8"), \
			list(/turf, "turf_flags", "tile", "u32"), \
			list(/turf, "planet_river", "tile", "bit"), \
			list(/turf/closed/mineral, "mineralType", "tile", "palette8"), \
			list(/turf/closed/mineral, "mineralAmt", "tile", "u8"), \
			list(/turf/closed/mineral, "scan_state", "tile", "palette16"), \
			list(/turf/closed/mineral, "turf_type", "tile", "palette8"), \
			list(/turf, "smoothing_junction", "tile", "u8"), \
			list(/turf, "atmos_adjacent_turfs", "tile", "val")))
	catch(var/exception/error)
		log_mapping("RustDream planet tile registration declined: [error]")
		rd_route_decline("planet tile registration declined, native planet commit disabled: [error]")
		return SS_INIT_SUCCESS
	if(rd_has("level_vertical"))
		if(!register_vertical_classes())
			return SS_INIT_SUCCESS
	if(rd_has("level_certify"))
		var/list/groups = rd_class_declarations()
		for(var/turf/path as anything in groups)
			var/datum/rd_certified_class/group = groups[path]
			var/result = group.certify(path)
			if(result == TRUE)
				certified_classes[path] = TRUE
			else
				log_mapping("RustDream terrain certification refused [path]: [result]")
				rd_route_decline("terrain class [path] not certified, initialised one at a time: [result]")
	for(var/turf/path as anything in rd_reviewed_turfs())
		rd_register_image_context(path, rd_tile_class_spec(path, null))
	// Older engines finish additional reviewed classes on the DM side.
	eager_image_classes = rd_local_image_classes().Copy()
	horizontal_air_classes = rd_simple_air_classes()
	region_all_type = rd_has("region_all_type")
	if(CONFIG_GET(flag/enable_stacked_planets))
		SSmapping.ensure_gas_plane_overlays(PLANET_STACK_DEPTH - 1)
	ready = TRUE
	return SS_INIT_SUCCESS

/proc/rd_can_commit_planet()
	return SSrd_planet_tiles?.ready && rd_has("level", 2) && rd_has("vars")
