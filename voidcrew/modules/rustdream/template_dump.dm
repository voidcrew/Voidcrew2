#ifdef RD_TEMPLATE_DUMP
// Standalone map-reader oracle. Bypass game startup in this tool build.
/world/New()
	sleep_offline = FALSE
	var/list/paths = json_decode(file2text("data/rd-template-input.json"))
	var/output = "data/rd-template-cache.jsonl"
	fdel(output)
	var/list/type_names = list()
	for(var/path in typesof(/datum) | typesof(/atom))
		type_names += "[path]"
	fdel("data/rd-template-types.json")
	text2file(json_encode(type_names), "data/rd-template-types.json")
	for(var/map_path in paths)
		var/datum/parsed_map/parsed = new(file(map_path))
		var/list/cache = parsed.build_cache(FALSE)
		var/list/models = list()
		for(var/key in cache)
			var/list/model = cache[key]
			var/list/members = model[1]
			var/list/attributes = model[2]
			var/list/atoms = list()
			for(var/index in 1 to length(members))
				var/list/vars_for_atom = attributes[index]
				var/list/edits = list()
				for(var/var_name in vars_for_atom)
					edits += list(list(var_name, rd_template_dump_value(vars_for_atom[var_name])))
				atoms += list(list("[members[index]]", edits))
			models += list(list(key, atoms))
		text2file(json_encode(list(map_path, models)), output)
		world.log << "Template dump [map_path] ([length(models)] models)"
	world.log << "Template dump complete ([length(paths)] maps)"
	shutdown()

/proc/rd_template_dump_value(value)
	if(isnull(value))
		return list("null")
	if(isnum(value))
		return list("number", num2text(value, 20))
	if(ispath(value))
		return list("path", "[value]")
	if(isfile(value))
		return list("file", "[value]")
	if(istext(value))
		// JSON consumes BYOND text-macro bytes. Include the original digest as well.
		return list("text", value, md5(value))
	if(islist(value))
		var/list/items = list()
		for(var/item in value)
			var/assoc = isnum(item) ? null : value[item]
			items += list(list(rd_template_dump_value(item), rd_template_dump_value(assoc)))
		return list("list", items)
	CRASH("Unexpected value in parsed map: [value]")
#endif
