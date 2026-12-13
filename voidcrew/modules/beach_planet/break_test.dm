// Ways to spoil the beach planet's ground, for looking at what is left afterwards. Test session builds only.

#ifdef RUSTDREAM_BENCH

/client/verb/rd_break(step as text)
	set name = "rdbreak"
	set hidden = TRUE
	if(!rd_load_slot || !SSrustdream_bench?.session_course || !mob)
		return
	// "<what> <x off> <y off> <w> <h>", counted from where the player stands
	var/list/words = splittext(step, " ")
	if(words[1] == "sun" && length(words) == 2)
		SSrustdream_bench.beach_sun(words[2])
		return
	var/turf/here = get_turf(mob)
	var/x = here.x + (length(words) > 1 ? text2num(words[2]) : 0)
	var/y = here.y + (length(words) > 2 ? text2num(words[3]) : 0)
	var/w = length(words) > 3 ? text2num(words[4]) : 5
	var/h = length(words) > 4 ? text2num(words[5]) : 4
	if(!(words[1] in list("who", "dive", "rise", "tire"))) // swimming is tried as a mortal
		ADD_TRAIT(mob, TRAIT_GODMODE, "rdbreak")
		ADD_TRAIT(mob, TRAIT_BOMBIMMUNE, "rdbreak")
	planet_break(words[1], locate(x, y, here.z), w, h, length(words) > 5 ? splittext(words[6], "|") : null)

/// Whether there's a wall of rock or otherwise beside this turf, and which way.
/proc/planet_break_wall(turf/spot)
	for(var/dir in GLOB.cardinals)
		if(isclosedturf(get_step(spot, dir)))
			return dir

/// things: type paths, dealt out in turn. "-" leaves a gap.
/proc/planet_break(what, turf/corner, w, h, list/things)
	if(!corner)
		return
	var/list/patch = block(corner, locate(min(world.maxx, corner.x + w - 1), min(world.maxy, corner.y + h - 1), corner.z))
	switch(what)
		if("who") // where the player is and what the water has done to them
			planet_break_who(usr)
		if("dive")
			INVOKE_ASYNC(usr, /mob/verb/down)
		if("rise")
			INVOKE_ASYNC(usr, /mob/verb/up)
		if("tire") // w: how worn out to be
			var/mob/living/tired = usr
			for(var/source in GET_TRAIT_SOURCES(tired, TRAIT_GODMODE))
				REMOVE_TRAIT(tired, TRAIT_GODMODE, source)
			tired.adjustStaminaLoss(w)
		if("off") // ground that never redraws, to compare with
			GLOB.ground_paintings.Cut()
		if("land")
			var/obj/structure/overmap/ship/ship = SSrustdream_bench.session_ship
			ship.forceMove(get_turf(SSrustdream_bench.session_site))
			ship.full_stop()
			ship.overmap_object_act(null, SSrustdream_bench.session_site)
		if("launch")
			var/obj/structure/overmap/ship/ship = SSrustdream_bench.session_ship
			COOLDOWN_RESET(ship, undock_cooldown)
			log_world("GROUND launch: [ship.undock() || "away"]")
		if("berth") // w picks a side of the ship, or of where it was
			var/static/list/hull
			var/obj/docking_port/mobile/port = SSrustdream_bench.session_ship.shuttle
			if(!hull)
				hull = list(INFINITY, INFINITY, 0, 0)
				for(var/area/room as anything in port.shuttle_areas)
					for(var/turf/spot as anything in room.get_turfs_from_all_zlevels())
						if(spot.z == corner.z)
							hull = list(min(hull[1], spot.x), min(hull[2], spot.y), max(hull[3], spot.x), max(hull[4], spot.y))
				log_world("GROUND hull: [hull.Join(" ")] at [port.x],[port.y],[port.z]")
			var/mid_x = round((hull[1] + hull[3]) / 2)
			var/mid_y = round((hull[2] + hull[4]) / 2)
			var/list/sides = list(list(hull[1] - 2, mid_y), list(hull[3] + 2, mid_y), list(mid_x, hull[2] - 2), list(mid_x, hull[4] + 2))
			usr.forceMove(locate(sides[w][1], sides[w][2], corner.z))
		if("check")
			for(var/list/level as anything in GLOB.ground_paintings)
				for(var/datum/ground_painting/painting as anything in level)
					painting.check_all()
		if("put", "edge", "build", "buildedge") // things, or turfs on top of what's there. Edge: only beside walls
			var/list/spots = list()
			for(var/turf/open/ground in patch)
				if((what == "put" || what == "build") || planet_break_wall(ground))
					spots += ground
			var/n = 0
			for(var/turf/ground as anything in spots)
				var/name = things[n++ % length(things) + 1]
				var/path = text2path(name)
				if(!path)
					if(name != "-")
						log_world("GROUND no such thing as [name]")
					continue
				if(ispath(path, /turf))
					ground.place_on_top(path)
				else
					new path(ground)
		if("mount") // hung on whatever wall is there
			var/n = 0
			for(var/turf/open/ground in patch)
				var/dir = planet_break_wall(ground)
				if(!dir)
					continue
				var/name = "[things[n++ % length(things) + 1]]/directional/[dir2text(dir)]"
				var/path = text2path(name)
				if(path)
					new path(ground)
				else
					log_world("GROUND no such thing as [name]")
		if("lie")
			for(var/turf/ground as anything in patch)
				for(var/mob/living/body in ground)
					if(!body.client)
						body.set_resting(TRUE, silent = TRUE, instant = TRUE)
		if("try") // the way a player would
			INVOKE_ASYNC(GLOBAL_PROC, GLOBAL_PROC_REF(planet_break_try), usr, things)
		if("scan")
			mineral_scan_pulse(get_turf(usr), 9)
		if("lamp")
			usr.put_in_hands(new /obj/item/flashlight/lantern/on(corner))
		if("dig")
			for(var/turf/open/misc/asteroid/sand in patch)
				sand.getDug()
		if("damage")
			for(var/turf/open/misc/ground in patch)
				if((ground.x + ground.y) % 2)
					ground.break_tile()
				else
					ground.burn_tile()
		if("floor")
			for(var/turf/ground as anything in patch)
				planet_pave(ground, /turf/open/floor/iron)
		if("plating")
			for(var/turf/ground as anything in patch)
				ground.place_on_top(/turf/open/floor/plating)
		if("glass")
			for(var/turf/ground as anything in patch)
				planet_pave(ground, /turf/open/floor/glass)
		if("hut")
			for(var/turf/ground as anything in patch)
				var/edge = ground.x == corner.x || ground.y == corner.y || ground.x == corner.x + w - 1 || ground.y == corner.y + h - 1
				var/turf/floor = planet_pave(ground, /turf/open/floor/iron)
				if(edge && !(ground.x == corner.x + 2 && ground.y == corner.y))
					floor.place_on_top(/turf/closed/wall)
		if("walls")
			for(var/turf/ground as anything in patch)
				ground.place_on_top(/turf/closed/wall)
		if("scrape")
			for(var/turf/ground as anything in patch)
				for(var/layer in 1 to 4)
					var/turf/now = locate(ground.x, ground.y, ground.z)
					if(!isfloorturf(now) && !istype(now, /turf/closed/wall))
						break
					now.ScrapeAway()
		if("gouge")
			for(var/turf/ground as anything in patch)
				ground.ScrapeAway()
		if("boom")
			explosion(corner, w, h, h + 2, adminlog = FALSE, ignorecap = TRUE)
		if("hole")
			for(var/turf/ground as anything in patch)
				ground.ChangeTurf(/turf/open/openspace/tidal_canyon)
		if("sand")
			for(var/turf/ground as anything in patch)
				ground.ChangeTurf(/turf/open/misc/asteroid/sand/beach)
		if("grass")
			for(var/turf/ground as anything in patch)
				ground.ChangeTurf(/turf/open/misc/grass/planet)
		if("water")
			for(var/turf/ground as anything in patch)
				ground.ChangeTurf(/turf/open/water/beach/tidal_pond)
		if("rock")
			for(var/turf/ground as anything in patch)
				ground.ChangeTurf(/turf/closed/mineral/random/beach)
		if("mix")
			var/list/kinds = list(/turf/open/misc/dirt, /turf/open/misc/asteroid/snow, /turf/open/misc/ice, /turf/open/lava/smooth,
				/turf/open/floor/engine/cult, /turf/open/misc/ashplanet, /turf/open/floor/wood, /turf/open/floor/mineral/gold)
			for(var/turf/ground as anything in patch)
				ground.ChangeTurf(kinds[(ground.x - corner.x) % length(kinds) + 1])
		if("mine")
			for(var/turf/closed/mineral/rock in patch)
				rock.gets_drilled()
		if("clutter")
			for(var/turf/ground as anything in patch)
				switch(ground.y - corner.y)
					if(0)
						new /obj/structure/cable(ground)
					if(1)
						new /obj/structure/lattice(ground)
					if(2)
						new /obj/structure/lattice/catwalk(ground)
					if(3)
						new /obj/effect/decal/cleanable/blood(ground)
					if(4)
						new /obj/effect/decal/cleanable/crayon(ground)
					if(5)
						new /obj/machinery/atmospherics/pipe/smart/manifold4w(ground)
					if(6)
						new /obj/structure/spacevine(ground)
					if(7)
						new /obj/item/stack/sheet/iron(ground)
		if("wet")
			for(var/turf/open/ground in patch)
				ground.MakeSlippery(TURF_WET_WATER, 2 MINUTES)
		if("foam")
			for(var/turf/open/ground in patch)
				new /obj/structure/foamedmetal(ground)
		if("fire")
			for(var/turf/open/ground in patch)
				new /obj/effect/hotspot(ground)
		if("clear")
			for(var/turf/ground as anything in patch)
				for(var/mob/living/body in ground)
					if(!body.client)
						qdel(body)
				for(var/obj/thing in ground)
					if(!istype(thing, /obj/effect/overlay/tidal_scenery) && !istype(thing, /obj/structure/flora))
						qdel(thing)

/proc/planet_break_who(mob/living/user)
	var/turf/open/spot = get_turf(user)
	var/datum/map_footprint/footprint = SSrustdream_bench.session_site?.footprint
	var/list/out = list("[spot.type] at [spot.x - footprint?.low_x + 1],[spot.y - footprint?.low_y + 1] z[spot.z]")
	out += "turf icon [spot.icon] [spot.icon_state]"
	out += "movetype [user.movement_type] immersed [HAS_TRAIT(user, TRAIT_IMMERSED) ? 1 : 0] lying [user.body_position == LYING_DOWN ? 1 : 0]"
	var/turf/open/water/wet = spot
	if(istype(wet))
		out += "added [wet.immerse_added]"
	var/list/listening = list()
	var/heard = spot._listen_lookup?[COMSIG_ATOM_ABSTRACT_ENTERED]
	for(var/datum/element/immerse/dip in (islist(heard) ? heard : list(heard)))
		listening += "[dip.icon_state]/[dip.mask_icon]:[(user in dip.immersed_movables) ? "has me" : "not me"]"
	out += "immerse on turf: [listening.Join(" ") || "none"]"
	var/list/worn = list()
	for(var/atom/movable/shown as anything in user.vis_contents)
		worn += "[shown.type]"
	out += "vis: [worn.Join(" ") || "none"]"
	var/list/effects = list()
	for(var/datum/status_effect/effect as anything in user.status_effects)
		effects += effect.id
	out += "effects: [effects.Join(" ") || "none"]"
	out += "stamina [user.getStaminaLoss()] oxy [user.getOxyLoss()] stat [user.stat]"
	log_world("WHO [out.Join("; ")]")

/proc/planet_break_try(mob/living/user, list/things)
	var/turf/here = get_turf(user)
	var/turf/rock
	for(var/dir in GLOB.cardinals)
		if(ismineralturf(get_step(here, dir)))
			rock = get_step(here, dir)
	for(var/name in things)
		var/path = text2path(name)
		if(!path || !rock)
			log_world("GROUND try [name]: [rock ? "no such thing" : "no rock here"]")
			continue
		user.drop_all_held_items()
		var/obj/item/held = new path(here)
		user.put_in_active_hand(held)
		held.melee_attack_chain(user, rock)
		sleep(6 SECONDS)
		var/list/hung = list()
		for(var/obj/thing in here.contents + rock.contents)
			if(thing != held)
				hung += "[thing.type]"
		log_world("GROUND try [name]: still in hand [user.is_holding(held) ? "yes" : "no"], now here: [hung.Join(" ") || "nothing"]")

/// Whether drawing the whole planet again would leave it as it was made.
/datum/ground_painting/proc/check_all()
	var/wrong = 0
	var/right = 0
	for(var/cy in 0 to size - 1 step 16)
		for(var/cx in 0 to size - 1 step 16)
			var/datum/ground_window/window = new(src, cx, cy)
			for(var/turf/spot as anything in block(off_x + cx + 1, off_y + cy + 1, z, min(off_x + size, off_x + cx + 16), min(off_y + size, off_y + cy + 16), z))
				var/place = place_of(spot)
				var/list/now = looks_for(spot, place, window)
				var/list/made = worn[place] || list()
				if(length(now) == length(made) && !length(now - made))
					right++
					continue
				if(wrong++ < 25)
					var/list/extra = list()
					for(var/mutable_appearance/look as anything in now - made)
						extra += "+[look.icon_state]"
					for(var/mutable_appearance/look as anything in made - now)
						extra += "-[look.icon_state]"
					log_world("GROUND CHECK [spot.x - off_x],[spot.y - off_y] [spot.type]: [extra.Join(" ")]")
			CHECK_TICK
	log_world("GROUND CHECK z[z]: [right] right, [wrong] wrong")

/proc/planet_pave(turf/ground, path)
	var/turf/plating = ground.place_on_top(/turf/open/floor/plating)
	return plating.place_on_top(path)

#endif
