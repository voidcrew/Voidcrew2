/// Returns the four positional arguments shared by rd_recipe_check and rd_recipe_define.
/datum/planet_recipe/proc/load()
	var/list/issues = list()
	var/list/spec = prepare(issues)
	if(length(issues))
		log_mapping("Planet recipe rejected: [issues.Join("; ")]")
		return null
	return spec

/// Both entry points use the same decoded document and class rows. Tests can supply JSON in memory.
/datum/planet_recipe/proc/prepare(list/issues, source_text)
	if(isnull(source_text))
		if(!file || !fexists(file))
			issues += "[file || type]: file is missing"
			return null
		source_text = file2text(file)
	var/list/doc
	try
		doc = json_decode(source_text)
	catch
		issues += "[file]: file is not valid JSON"
		return null
	if(!islist(doc))
		issues += "[file]: expected a recipe object"
		return null

	var/list/level_specs = list()
	validate_document(doc, issues, level_specs)
	if(rd_has("recipe"))
		var/result = RD_CALL("rd_recipe_check")(doc, palette, level_specs, game_params)
		if(islist(result))
			for(var/message in result)
				issues += "[file]: [message]"
		else
			issues += "[file]: rd_recipe_check returned [result]"
	return list(doc, palette, level_specs, game_params)

/proc/rd_recipe_handle(recipe_type)
	if(!ispath(recipe_type, /datum/planet_recipe) || !rd_has("recipe"))
		return null
	var/static/list/handles = list()
	if(recipe_type in handles)
		return handles[recipe_type]
	var/datum/planet_recipe/definition = new recipe_type
	var/list/spec = definition.load()
	var/handle
	if(spec)
		var/result = RD_CALL("rd_recipe_define")(spec[1], spec[2], spec[3], spec[4])
		if(isnum(result) && result > 0)
			handle = result
		else
			log_mapping("[definition.file]: rd_recipe_define returned [result]")
	qdel(definition)
	// Remember rejections too, so repeated approaches do not reparse and relog a bad definition.
	handles[recipe_type] = handle
	return handle
