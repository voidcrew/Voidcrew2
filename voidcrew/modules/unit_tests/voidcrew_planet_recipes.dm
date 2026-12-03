/datum/unit_test/voidcrew_planet_recipes/Run()
	for(var/recipe_type in subtypesof(/datum/planet_recipe))
		var/datum/planet_recipe/definition = allocate(recipe_type)
		if(!definition.file)
			continue
		var/list/issues = definition.problems()
		if(length(issues))
			TEST_FAIL("[definition.type]: [issues.Join("; ")]")

	var/datum/planet_recipe/test_three_level/fixture = allocate(/datum/planet_recipe/test_three_level)
	var/list/spec = fixture.load()
	if(length(spec) != 4)
		return TEST_FAIL("The fixture must export four positional bridge arguments.")
	var/list/exported = spec[3]
	var/list/surface = exported["surface"]
	var/list/shelf = exported["shelf"]
	var/list/deep = exported["deep"]
	var/sand = fixture.palette["sand"]
	var/basalt = fixture.palette["basalt"]
	if(spec[1]["name"] != "test_three_level" || spec[2] != fixture.palette || spec[4] != fixture.game_params || exported[1] != "surface" || exported[3] != "deep")
		TEST_FAIL("The recipe bridge lost the document, bindings, params or depth order.")
	if(surface["baseturf"] != sand || !isnull(surface["air"]) || shelf["baseturf"] != basalt || shelf["air"] != OPENTURF_DEFAULT_ATMOS)
		TEST_FAIL("The fixture must use each layer's baseturf and gas.")
	if(length(surface["classes"]) != 2 || !surface["classes"][fixture.palette["shaft"]] || length(shelf["classes"]) != 2 || !shelf["classes"][basalt] || length(deep["classes"]) != 1 || !deep["classes"][basalt])
		TEST_FAIL("The fixture must export exactly the turf choices for each level.")
	if(shelf["classes"][sand]["gas"] != shelf["air"] || surface["classes"][sand]["gas"] != rd_tile_class_spec(sand, null)["gas"])
		TEST_FAIL("The same turf must get the correct gas in each level's class rows.")
	var/handle = rd_recipe_handle(fixture.type)
	if(rd_has("recipe"))
		if(!isnum(handle) || handle <= 0 || rd_recipe_handle(fixture.type) != handle)
			TEST_FAIL("Expected a reusable engine recipe handle.")
	else if(!isnull(handle))
		TEST_FAIL("Recipe handle must be null without the engine capability.")

	var/datum/planet_recipe/sample = allocate(/datum/planet_recipe)
	sample.levels = list("top" = /datum/planet_layer/recipe_fixture)
	sample.palette = list("sand" = sand)
	check_broken(sample, "syntax", "{", list("file is not valid JSON"))
	check_broken(sample, "version", @{"{
		"recipe": 2, "levels": ["top"], "kinds": {"top": ["ground"]},
		"palette": {"top": {"ground": {"turf": "sand" }}}, "stages": []
	}"}, list("recipe must be 1"))
	check_broken(sample, "levels", @{"{
		"recipe": 1, "levels": ["bottom"], "kinds": {"top": ["ground"]},
		"palette": {"top": {"ground": {"turf": "sand" }}}, "stages": []
	}"}, list("levels position 1"))
	check_broken(sample, "kinds", @{"{
		"recipe": 1, "levels": ["top"], "kinds": {"top": ["ground"]},
		"palette": {"top": {}}, "stages": []
	}"}, list("kinds.top.ground", "datum palette.sand is unused"))
	check_broken(sample, "bindings", @{"{
		"recipe": 1, "levels": ["top"], "kinds": {"top": ["ground"]},
		"palette": {"top": {"ground": {"turf": "unknown" }}},
		"areas": {"mine": "sand" }, "connectors": {"ramp": {"object": "sand" }},
		"stages": [
			{"stage": "landmarks", "pads": [{"prefab": "sand" }]},
			{"stage": "fauna", "tables": [{"default": "sand", "rows": [{"mob": "sand" }]}]},
			{"stage": "scatter", "rolls": [{"never": ["sand"], "hand_over": {"parent": "sand" }}]},
			{"stage": "fauna", "mode": "classic", "spawners": {"parent": "sand" }, "anomalies": {"list": [["sand", 1]]}}
		]
	}"}, list("palette.top.ground.turf", "areas.mine", "connectors.ramp.object", "stages.1.pads.1.prefab",
		"stages.2.tables.1.default", "stages.2.tables.1.rows.1.mob", "stages.3.rolls.1.never",
		"stages.3.rolls.1.hand_over.parent", "stages.4.spawners.parent", "stages.4.anomalies.list"))

/datum/unit_test/voidcrew_planet_recipes/proc/check_broken(datum/planet_recipe/sample, label, source_text, list/expected)
	sample.file = "inline/[label].recipe.json"
	var/list/issues = sample.problems(source_text)
	for(var/message in issues)
		log_test(message)
	for(var/key in expected)
		var/found = FALSE
		for(var/message in issues)
			if(findtextEx(message, sample.file) && findtextEx(message, key))
				found = TRUE
				break
		if(!found)
			TEST_FAIL("[sample.file] should report '[key]', got [issues.Join("; ")]")
