/// Every engine-route decline carries a reason, and the boot route table covers every planet template.
/datum/unit_test/rustdream_route_log

/datum/unit_test/rustdream_route_log/Run()
	// A fractional weight is named in the reason.
	if(!isnull(rd_pick_weights(list(/turf/open/space = 1.5), /turf)))
		return TEST_FAIL("A fractional weight must decline export.")
	if(!findtext(GLOB.rd_export_reason, "1.5"))
		TEST_FAIL("A fractional weight decline must name the weight, got: [GLOB.rd_export_reason]")

	// An ore wall missing from rd_planet_ore() is named in the reason.
	if(!isnull(rd_planet_ore(list(/turf/closed/mineral/random))))
		return TEST_FAIL("An unlisted random mineral wall must decline export.")
	if(!findtext(GLOB.rd_export_reason, "[/turf/closed/mineral/random]"))
		TEST_FAIL("An unlisted mineral wall decline must name the wall, got: [GLOB.rd_export_reason]")

	// A broken climate table says which matrix failed, and a good export clears the reason.
	var/datum/planet/incomplete = allocate(/datum/planet/beach)
	incomplete.cave_biomes = list("missing bands")
	if(!isnull(incomplete.rd_spec(2)))
		return TEST_FAIL("An incomplete climate table must decline export.")
	if(findtext(GLOB.rd_export_reason, "cave biomes:") != 1)
		TEST_FAIL("An incomplete cave table must be reported as such, got: [GLOB.rd_export_reason]")
	var/datum/planet/beach = allocate(/datum/planet/beach)
	if(isnull(beach.rd_spec(2)) || !isnull(GLOB.rd_export_reason))
		TEST_FAIL("A good export must leave no decline reason, got: [GLOB.rd_export_reason]")

	// The boot table has a route and a reason for every planet template.
	for(var/datum/overmap/planet/planet_type as anything in subtypesof(/datum/overmap/planet))
		var/datum/planet/template = initial(planet_type.planet_template)
		if(!template)
			continue
		var/list/route = rd_planet_route(template)
		if(!(route["route"] in list("recipe", "table", "engine", "dm", "none")) || !length(route["why"]))
			TEST_FAIL("[template] has no route or no reason: [json_encode(route)]")
		if(!rd_has("planet", 2) && route["route"] != "dm")
			TEST_FAIL("[template] cannot take [route["route"]] without the native planet bridge.")

	// Declines reach worldgen.log once per distinct message.
	var/marker = "route log unit test [world.time] [rand(1, 1000000)]"
	rd_route_decline(marker)
	rd_route_decline(marker)
	var/log_text = file2text(GLOB.worldgen_log)
	var/first = findtext(log_text, marker)
	if(!first)
		return TEST_FAIL("rd_route_decline did not write to worldgen.log.")
	if(findtext(log_text, marker, first + length(marker)))
		TEST_FAIL("rd_route_decline must log a repeated message once.")
	if(!findtext(log_text, "RD-ROUTE table begin"))
		TEST_FAIL("The boot route table is missing from worldgen.log.")


/datum/unit_test/rustdream_route_log/fast_routes/Run()
	if(!rd_api())
		if(world.GetConfig("env", "RUSTYOND_BRIDGE") == "1" || world.GetConfig("env", "RUSTDREAM_TEST_PLANET") == "1")
			TEST_FAIL("The fast route check requires the RustDream bridge.")
		return
	var/list/exceptions = list(
		/datum/planet/multiz/mycelial_abyss = "The authored recipe is opt-in.",
		/datum/planet/multiz/rd_table_test = "The terrain-table unit test fixture is opt-in.",
		/datum/planet/multiz/rd_cw_light_test = "The cold/warm lighting unit test fixture is opt-in.",
		/datum/planet/lava/big = "Wide planetary surveys are opt-in.",
		/datum/planet/snow/big = "Wide planetary surveys are opt-in.",
	)
	var/list/seen = list()
	var/list/failures = list()
	for(var/datum/overmap/planet/contact as anything in subtypesof(/datum/overmap/planet))
		var/datum/planet/template = initial(contact.planet_template)
		if(!template || seen[template] || exceptions[template])
			continue
		seen[template] = TRUE
		var/list/route = rd_planet_route(template)
		if(route["route"] != "recipe")
			failures += "[template] => [route["route"]] ([route["why"]])"
	if(length(failures))
		TEST_FAIL("Planet fast routes failed:\n[failures.Join("\n")]")
