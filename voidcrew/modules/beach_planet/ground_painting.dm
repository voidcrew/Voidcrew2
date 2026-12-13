/*
 * The looks drawn over a beach planet's ground: grass fading into sand, river banks, shorelines, bare rock.
 *
 * Whenever a turf changes, the ones round it are drawn again to suit what is there now, so a crater, a hull or a
 * stripped floor sits in the ground like it belongs. A turf somebody built has none of these looks.
 */

/// Ground paintings by z-level.
GLOBAL_LIST_EMPTY(ground_paintings)

#define GROUND_NONE -1
#define GROUND_SAND 0
#define GROUND_PALE 1
#define GROUND_MUD 2
#define GROUND_GRASS 3
#define GROUND_JUNGLE 4

/// How far a change reaches.
#define GROUND_REACH 2
/// Turfs are redrawn in squares this big.
#define GROUND_CHUNK 16
/// How far past a square to look. GROUND_REACH, and the turfs a lake or a floor takes its ground from.
#define GROUND_MARGIN 8

/// Which kind of ground a turf counts as.
/proc/ground_kind(path)
	var/static/list/kinds = list()
	var/kind = kinds[path]
	if(isnull(kind))
		kind = GROUND_NONE
		// The regional silt and salt sheets have their own quarter tiles.
		if(ispath(path, /turf/open/misc/tidal_mud) || ispath(path, /turf/open/misc/saltpan))
			kind = GROUND_NONE
		else if(ispath(path, /turf/open/misc/grass/jungle))
			kind = GROUND_JUNGLE
		else if(ispath(path, /turf/open/misc/grass))
			kind = GROUND_GRASS
		else if(ispath(path, /turf/open/misc/dirt))
			kind = GROUND_MUD
		else if(ispath(path, /turf/open/misc/asteroid/sand/beach/dense))
			kind = GROUND_PALE
		else if(ispath(path, /turf/open/misc/asteroid/sand) || ispath(path, /turf/open/misc/beach))
			kind = GROUND_SAND
		kinds[path] = kind
	return kind

/// Sprite sheets, by the names the generator uses for them.
/proc/ground_sheet(name)
	var/static/list/sheets = list(
		"arch2" = 'voidcrew/icons/beach_planet/arch2.dmi',
		"base" = 'voidcrew/icons/beach_planet/base.dmi',
		"blacksand" = 'voidcrew/icons/beach_planet/blacksand.dmi',
		"blacksand_bits" = 'voidcrew/icons/beach_planet/blacksand_bits.dmi',
		"blacksand_drift" = 'voidcrew/icons/beach_planet/blacksand_drift.dmi',
		"blacksand_drip" = 'voidcrew/icons/beach_planet/blacksand_drip.dmi',
		"blacksand_pits" = 'voidcrew/icons/beach_planet/blacksand_pits.dmi',
		"blacksand_rocks" = 'voidcrew/icons/beach_planet/blacksand_rocks.dmi',
		"blacksand_tube" = 'voidcrew/icons/beach_planet/blacksand_tube.dmi',
		"blacksand_wash" = 'voidcrew/icons/beach_planet/blacksand_wash.dmi',
		"breakers" = 'voidcrew/icons/beach_planet/breakers.dmi',
		"cavemouth" = 'voidcrew/icons/beach_planet/cavemouth.dmi',
		"cliffs" = 'voidcrew/icons/beach_planet/cliffs.dmi',
		"cloudforest_bits" = 'voidcrew/icons/beach_planet/cloudforest_bits.dmi',
		"cloudforest_detail" = 'voidcrew/icons/beach_planet/cloudforest_detail.dmi',
		"cloudforest_fern_low" = 'voidcrew/icons/beach_planet/cloudforest_fern_low.dmi',
		"cloudforest_fx" = 'voidcrew/icons/beach_planet/cloudforest_fx.dmi',
		"cloudforest_ground" = 'voidcrew/icons/beach_planet/cloudforest_ground.dmi',
		"cloudforest_log" = 'voidcrew/icons/beach_planet/cloudforest_log.dmi',
		"cloudforest_mist_e" = 'voidcrew/icons/beach_planet/cloudforest_mist_e.dmi',
		"cloudforest_mist_n" = 'voidcrew/icons/beach_planet/cloudforest_mist_n.dmi',
		"cloudforest_mist_ne" = 'voidcrew/icons/beach_planet/cloudforest_mist_ne.dmi',
		"cloudforest_rock" = 'voidcrew/icons/beach_planet/cloudforest_rock.dmi',
		"cloudforest_rock_small" = 'voidcrew/icons/beach_planet/cloudforest_rock_small.dmi',
		"cloudforest_skimmer" = 'voidcrew/icons/beach_planet/cloudforest_skimmer.dmi',
		"cloudforest_tree" = 'voidcrew/icons/beach_planet/cloudforest_tree.dmi',
		"cluster" = 'voidcrew/icons/beach_planet/cluster.dmi',
		"coast" = 'voidcrew/icons/beach_planet/coast.dmi',
		"columns" = 'voidcrew/icons/beach_planet/columns.dmi',
		"columns_low" = 'voidcrew/icons/beach_planet/columns_low.dmi',
		"coral" = 'voidcrew/icons/beach_planet/coral.dmi',
		"depth" = 'voidcrew/icons/beach_planet/depth.dmi',
		"dune_flora" = 'voidcrew/icons/beach_planet/dune_flora.dmi',
		"dune_ground" = 'voidcrew/icons/beach_planet/dune_ground.dmi',
		"dune_pool" = 'voidcrew/icons/beach_planet/dune_pool.dmi',
		"dune_relief" = 'voidcrew/icons/beach_planet/dune_relief.dmi',
		"dune_ripple" = 'voidcrew/icons/beach_planet/dune_ripple.dmi',
		"dune_veil" = 'voidcrew/icons/beach_planet/dune_veil.dmi',
		"dunes" = 'voidcrew/icons/beach_planet/dunes.dmi',
		"edges" = 'voidcrew/icons/beach_planet/edges.dmi',
		"fall_cave" = 'voidcrew/icons/beach_planet/fall_cave.dmi',
		"fall_cave_pool" = 'voidcrew/icons/beach_planet/fall_cave_pool.dmi',
		"fall_cliff2" = 'voidcrew/icons/beach_planet/fall_cliff2.dmi',
		"fall_cliff3" = 'voidcrew/icons/beach_planet/fall_cliff3.dmi',
		"fall_foot" = 'voidcrew/icons/beach_planet/fall_foot.dmi',
		"fall_gorge" = 'voidcrew/icons/beach_planet/fall_gorge.dmi',
		"fresh" = 'voidcrew/icons/beach_planet/fresh.dmi',
		"ground" = 'voidcrew/icons/beach_planet/ground.dmi',
		"hero_fern" = 'voidcrew/icons/beach_planet/hero_fern.dmi',
		"hero_glasswort" = 'voidcrew/icons/beach_planet/hero_glasswort.dmi',
		"hero_mangrove" = 'voidcrew/icons/beach_planet/hero_mangrove.dmi',
		"hero_marram_sway" = 'voidcrew/icons/beach_planet/hero_marram_sway.dmi',
		"hero_obsidian" = 'voidcrew/icons/beach_planet/hero_obsidian.dmi',
		"hero_pumice" = 'voidcrew/icons/beach_planet/hero_pumice.dmi',
		"hero_tree" = 'voidcrew/icons/beach_planet/hero_tree.dmi',
		"hexground" = 'voidcrew/icons/beach_planet/hexground.dmi',
		"kelp" = 'voidcrew/icons/beach_planet/kelp.dmi',
		"kelpbed" = 'voidcrew/icons/beach_planet/kelpbed.dmi',
		"lightshaft" = 'voidcrew/icons/beach_planet/lightshaft.dmi',
		"mangrove_bits" = 'voidcrew/icons/beach_planet/mangrove_bits.dmi',
		"mangrove_glints" = 'voidcrew/icons/beach_planet/mangrove_glints.dmi',
		"mangrove_leaf" = 'voidcrew/icons/beach_planet/mangrove_leaf.dmi',
		"mangrove_mud" = 'voidcrew/icons/beach_planet/mangrove_mud.dmi',
		"mangrove_reflect" = 'voidcrew/icons/beach_planet/mangrove_reflect.dmi',
		"mangrove_tide" = 'voidcrew/icons/beach_planet/mangrove_tide.dmi',
		"mangrove_water" = 'voidcrew/icons/beach_planet/mangrove_water.dmi',
		"mangroves" = 'voidcrew/icons/beach_planet/mangroves.dmi',
		"marks" = 'voidcrew/icons/beach_planet/marks.dmi',
		"mountain_brush" = 'voidcrew/icons/beach_planet/mountain_brush.dmi',
		"mountain_fall" = 'voidcrew/icons/beach_planet/mountain_fall.dmi',
		"mountain_shade" = 'voidcrew/icons/beach_planet/mountain_shade.dmi',
		"mountain_wind" = 'voidcrew/icons/beach_planet/mountain_wind.dmi',
		"palms" = 'voidcrew/icons/beach_planet/palms.dmi',
		"pools" = 'voidcrew/icons/beach_planet/pools.dmi',
		"reef" = 'voidcrew/icons/beach_planet/reef.dmi',
		"rims" = 'voidcrew/icons/beach_planet/rims.dmi',
		"rockground" = 'voidcrew/icons/beach_planet/rockground.dmi',
		"rocks" = 'voidcrew/icons/beach_planet/rocks.dmi',
		"saltpan_bits" = 'voidcrew/icons/beach_planet/saltpan_bits.dmi',
		"saltpan_brine" = 'voidcrew/icons/beach_planet/saltpan_brine.dmi',
		"saltpan_fx" = 'voidcrew/icons/beach_planet/saltpan_fx.dmi',
		"saltpan_ground" = 'voidcrew/icons/beach_planet/saltpan_ground.dmi',
		"saltpan_nodes" = 'voidcrew/icons/beach_planet/saltpan_nodes.dmi',
		"saltpan_tufa" = 'voidcrew/icons/beach_planet/saltpan_tufa.dmi',
		"saltpan_tufa_tops" = 'voidcrew/icons/beach_planet/saltpan_tufa_tops.dmi',
		"sandbar" = 'voidcrew/icons/beach_planet/sandbar.dmi',
		"school" = 'voidcrew/icons/beach_planet/school.dmi',
		"sea" = 'voidcrew/icons/beach_planet/sea.dmi',
		"seagrass" = 'voidcrew/icons/beach_planet/seagrass.dmi',
		"seastack" = 'voidcrew/icons/beach_planet/seastack.dmi',
		"seastack_small" = 'voidcrew/icons/beach_planet/seastack_small.dmi',
		"slab" = 'voidcrew/icons/beach_planet/slab.dmi',
		"slabs" = 'voidcrew/icons/beach_planet/slabs.dmi',
		"spire" = 'voidcrew/icons/beach_planet/spire.dmi',
		"stack" = 'voidcrew/icons/beach_planet/stack.dmi',
		"surf_seastack" = 'voidcrew/icons/beach_planet/surf_seastack.dmi',
		"surf_seastack_small" = 'voidcrew/icons/beach_planet/surf_seastack_small.dmi',
		"travertine" = 'voidcrew/icons/beach_planet/travertine.dmi',
		"trees" = 'voidcrew/icons/beach_planet/trees.dmi',
		"twin" = 'voidcrew/icons/beach_planet/twin.dmi',
		"walls" = 'voidcrew/icons/beach_planet/walls.dmi',
		"waves" = 'voidcrew/icons/beach_planet/waves.dmi',
	)
	return sheets[name]

/datum/ground_painting
	/// The planet's rectangle on this level.
	var/datum/map_footprint/footprint
	var/z
	/// One less than the world x and y of the planet's southwest turf.
	var/off_x
	var/off_y
	var/size
	/// By place: the turf type the planet was made with, the looks that go with it for good, and the looks on it now.
	var/list/native
	var/list/fixed
	var/list/worn
	/// By place: the state the sea's own sprite is in.
	var/list/sea_state
	/// Sparse by place. All four quarters of a bank use the same tint or phase prefix.
	var/list/water_tints = list()
	var/list/dune_banks = list()
	/// By place: rock drawn down the walls of a hole.
	var/list/scenery
	/// By piece of scenery: the places it covers.
	var/list/scenery_places = list()
	/// Exit turf to daylight effect, only until both lanes have been painted.
	var/list/obj/effect/tidal_cave_exit/cave_exits
	/// By place: whether banks treat it as water, and whether it is fresh water.
	var/list/wet
	var/list/fresh
	/// By square: what kind of ground each place in and round it was made as.
	var/list/made_kinds = list()
	/// Turfs changed since the last redraw.
	var/list/dirty = list()
	var/redraw_timer

/datum/ground_painting/New(datum/map_footprint/footprint, z, off_x, off_y, size)
	src.footprint = footprint
	src.z = z
	src.off_x = off_x
	src.off_y = off_y
	src.size = size
	var/places = size * size
	native = new(places)
	fixed = new(places)
	worn = new(places)
	sea_state = new(places)
	scenery = new(places)
	wet = new(places)
	fresh = new(places)
	RegisterSignal(footprint, COMSIG_QDELETING, PROC_REF(on_footprint_gone))

/datum/ground_painting/Destroy()
	deltimer(redraw_timer)
	if(length(GLOB.ground_paintings) >= z && GLOB.ground_paintings[z])
		GLOB.ground_paintings[z] -= src
		if(!length(GLOB.ground_paintings[z]))
			GLOB.ground_paintings[z] = null
	footprint = null
	dirty = null
	scenery = null
	scenery_places = null
	return ..()

/datum/ground_painting/proc/on_footprint_gone(datum/source)
	SIGNAL_HANDLER
	qdel(src)

/// Everything so far was the planet being made. From here on, keep up with it.
/datum/ground_painting/proc/watch()
	// Work east from the start of each run, regardless of the order the library sent the exits.
	for(var/turf/start as anything in cave_exits)
		if(cave_exits[get_step(start, WEST)])
			continue
		var/turf/lane = start
		while(cave_exits[lane])
			var/turf/beside = get_step(lane, EAST)
			var/obj/effect/tidal_cave_exit/other = cave_exits[beside]
			cave_exits[lane].draw_arch(other ? "west" : "single")
			if(!other)
				break
			other.draw_arch("east")
			lane = get_step(beside, EAST)
	cave_exits = null
	if(length(GLOB.ground_paintings) < z)
		GLOB.ground_paintings.len = z
	LAZYADD(GLOB.ground_paintings[z], src)

/datum/ground_painting/proc/place_of(turf/spot)
	var/x = spot.x - off_x
	var/y = spot.y - off_y
	if(x < 1 || y < 1 || x > size || y > size)
		return 0
	return (y - 1) * size + x

/// Record the palette once, whether it arrived on a whole sea tile or a bank quarter.
/datum/ground_painting/proc/note_water(turf/spot, place, tint, dune_prefix)
	if(dune_prefix)
		if(dune_banks["[place]"])
			return
		dune_banks["[place]"] = dune_prefix
	else
		if(water_tints["[place]"])
			return
		water_tints["[place]"] = tint
	paint_wader(spot, place)

/datum/ground_painting/proc/paint_wader(turf/spot, place)
	if(!istype(spot, /turf/open/water/beach))
		return
	var/turf/open/water/beach/water = spot
	if(dune_banks["[place]"])
		// The three dune_pool phases share a turquoise centre.
		water.set_wading_tint("#199AA5", "white")
	else if(water_tints["[place]"])
		water.set_wading_tint(water_tints["[place]"])

/// A look, shared between every turf that has it.
/datum/ground_painting/proc/look(sheet, state, px, py, layer, turf/spot, color, alpha = 255)
	// Each 96px contact shadow overlaps up to eight neighbours. Preserve the
	// lighter saddle, but let the slabs show through even in the narrow cut.
	if(sheet == "mountain_shade")
		alpha = min(alpha, 58)
	var/static/list/looks = list()
	// A color matrix must be keyed by its coefficients.
	var/tint_key = islist(color) ? json_encode(color) : color
	var/key = "[spot.z] [sheet] [state] [px] [py] [num2text(layer, 9)] [tint_key] [alpha]"
	. = looks[key]
	if(.)
		return
	var/mutable_appearance/made = mutable_appearance(ground_sheet(sheet), state, layer, spot, FLOOR_PLANE, alpha, RESET_COLOR|RESET_ALPHA|RESET_TRANSFORM)
	made.pixel_x = px
	made.pixel_y = py
	made.color = color
	if((sheet == "walls" || sheet == "blacksand_tube" || sheet == "blacksand_pits") && !GET_Z_PLANE_OFFSET(spot.z))
		beach_mark_cliff(made)
	return looks[key] = made.appearance

/turf/proc/ground_changed()
	if(z > length(GLOB.ground_paintings))
		return
	for(var/datum/ground_painting/painting as anything in GLOB.ground_paintings[z])
		painting.changed(src)

/turf/open/break_tile()
	. = ..()
	if(.)
		ground_changed()

/turf/open/burn_tile()
	. = ..()
	if(.)
		ground_changed()

/turf/open/misc/asteroid/getDug()
	. = ..()
	ground_changed()

/turf/open/misc/asteroid/refill_dug()
	. = ..()
	ground_changed()

/datum/ground_painting/proc/changed(turf/spot)
	if(!place_of(spot))
		return
	if(!footprint?.z_value)
		qdel(src)
		return
	dirty[spot] = TRUE
	if(!redraw_timer)
		redraw_timer = addtimer(CALLBACK(src, PROC_REF(redraw)), 0.1 SECONDS, TIMER_STOPPABLE)

/datum/ground_painting/proc/redraw()
	set waitfor = FALSE
	redraw_timer = null
	var/list/changed = dirty
	dirty = list()
	var/list/chunks = list()
	var/list/seen = list()
	for(var/turf/spot as anything in changed)
		for(var/turf/beside as anything in RANGE_TURFS(GROUND_REACH, spot))
			if(seen[beside] || !place_of(beside))
				continue
			seen[beside] = TRUE
			LAZYADD(chunks["[round((beside.x - off_x - 1) / GROUND_CHUNK)] [round((beside.y - off_y - 1) / GROUND_CHUNK)]"], beside)
	for(var/key in chunks)
		var/list/corner = splittext(key, " ")
		var/datum/ground_window/window = new(src, text2num(corner[1]) * GROUND_CHUNK, text2num(corner[2]) * GROUND_CHUNK)
		for(var/turf/spot as anything in chunks[key])
			repaint(spot, window)
		CHECK_TICK
		if(QDELETED(src))
			return

/// Draws one turf's looks again.
/datum/ground_painting/proc/repaint(turf/spot, datum/ground_window/window)
	var/place = place_of(spot)
	var/list/looks = looks_for(spot, place, window)
	var/list/was = worn[place]
	if(length(was))
		spot.cut_overlay(was)
	if(length(looks))
		spot.add_overlay(looks)
	worn[place] = length(looks) ? looks : null
	var/same = spot.type == native[place]
	if(same && (water_tints["[place]"] || dune_banks["[place]"]))
		paint_wader(spot, place)
	if(same && sea_state[place])
		spot.icon = ground_sheet("sea")
		spot.icon_state = sea_state[place]
		spot.alpha = 255
		if(sea_state[place] != "none")
			spot.color = water_tints["[place]"]
	if(istype(spot, /turf/open/openspace/tidal_water))
		tidal_seal(spot)
	if(!same && (isclosedturf(spot) || isfloorturf(spot)))
		clear_growth(spot)
	for(var/obj/rock as anything in scenery[place])
		rock.invisibility = untouched(scenery_places[rock]) ? INVISIBILITY_NONE : INVISIBILITY_ABSTRACT

/// Plants and loose stones don't come up through a floor, and nothing does through a wall.
/datum/ground_painting/proc/clear_growth(turf/spot)
	for(var/obj/structure/flora/growth in spot)
		if(!growth.density || isclosedturf(spot))
			qdel(growth)

/// Whether these places are all as the planet was made.
/datum/ground_painting/proc/untouched(list/places)
	for(var/place in places)
		var/turf/spot = turf_at(place)
		if(spot.type != native[place])
			return FALSE
	return TRUE

/datum/ground_painting/proc/turf_at(place)
	return locate(off_x + (place - 1) % size + 1, off_y + round((place - 1) / size) + 1, z)

/// Scenery that goes away when somebody builds where it is.
/datum/ground_painting/proc/add_scenery(obj/rock, turf/spot, wide = 1, tall = 1)
	var/list/places = list()
	for(var/turf/covered as anything in block(spot.x, spot.y, spot.z, spot.x + wide - 1, spot.y + tall - 1, spot.z))
		var/place = place_of(covered)
		if(!place)
			continue
		places += place
		LAZYADD(scenery[place], rock)
	scenery_places[rock] = places

/// Whether a fixed look still suits a turf. The edge of a pool or the sea goes when the water does.
/datum/ground_painting/proc/still_suits(image/look, turf/spot, place)
	if(look.icon != ground_sheet("pools") && look.icon != ground_sheet("coast") && look.icon != ground_sheet("waves"))
		return TRUE
	if(ispath(native[place], /turf/open/water))
		return TRUE
	var/low_x = spot.x - off_x - (look.pixel_x ? 0 : 1)
	var/low_y = spot.y - off_y - (look.pixel_y ? 0 : 1)
	var/was_water = FALSE
	for(var/y in max(1, low_y) to min(size, low_y + 1))
		for(var/x in max(1, low_x) to min(size, low_x + 1))
			var/beside = (y - 1) * size + x
			if(!ispath(native[beside], /turf/open/water))
				continue
			was_water = TRUE
			if(turf_at(beside).type == native[beside])
				return TRUE
	return !was_water

/datum/ground_painting/proc/looks_for(turf/spot, place, datum/ground_window/window)
	. = list()
	if(!istype(spot.loc, /area/overmap_encounter/planetoid))
		return
	var/same = spot.type == native[place]
	var/kind = ground_kind(spot.type)
	if(kind != GROUND_NONE || window.is_shore(spot))
		window.ground_looks(spot, ., kind == GROUND_NONE)
	bank_looks(spot, place, .)
	if(fixed[place] && (same || (kind != GROUND_NONE && native_kind(place) != GROUND_NONE)))
		for(var/look in fixed[place])
			if(still_suits(look, spot, place))
				. += look
	if(kind == GROUND_NONE)
		return
	var/turf/open/ground = spot
	if(!ground.broken && !ground.burnt)
		return
	if(istype(ground, /turf/open/misc/asteroid))
		. += look("marks", kind == GROUND_PALE ? "dug_light_sand" : "dug_sand", 0, 0, 10007.6, spot)
	else
		. += look("marks", "scorch[(spot.x * 7 + spot.y * 3) % 3]", 0, 0, 10007.6, spot)

/datum/ground_painting/proc/native_kind(place)
	var/static/list/kinds = list()
	var/path = native[place]
	. = kinds[path]
	if(isnull(.))
		if(ispath(path, /turf/open/misc/grass) || ispath(path, /turf/open/misc/dirt) || ispath(path, /turf/open/misc/asteroid/sand) || ispath(path, /turf/open/misc/beach) || ispath(path, /turf/closed/mineral/random/beach/tidal))
			. = GROUND_SAND
		else
			. = GROUND_NONE
		kinds[path] = .

/// Whether there's water here as far as a bank goes. x and y count from 0, and past the edge is the same as at it.
/datum/ground_painting/proc/is_wet(x, y, only_fresh)
	x = clamp(x, 0, size - 1)
	y = clamp(y, 0, size - 1)
	var/place = y * size + x + 1
	var/turf/spot = locate(off_x + x + 1, off_y + y + 1, z)
	if(spot.type == native[place])
		return only_fresh ? fresh[place] : wet[place]
	if(only_fresh)
		return istype(spot, /turf/open/water/beach/tidal_stream) || istype(spot, /turf/open/water/beach/tidal_pond)
	return istype(spot, /turf/open/water)

/// The banks of streams and ponds.
/datum/ground_painting/proc/bank_looks(turf/spot, place, list/looks)
	var/x = spot.x - off_x - 1
	var/y = spot.y - off_y - 1
	if(!is_wet(x, y, TRUE))
		if(spot.type != native[place] && ground_kind(spot.type) == GROUND_NONE)
			return
		if(is_wet(x, y) && !istype(spot, /turf/open/openspace/tidal_water))
			return
	var/shore = FALSE
	for(var/near_y in y - 1 to y + 1)
		for(var/near_x in x - 1 to x + 1)
			if(!is_wet(near_x, near_y))
				shore = TRUE
	if(!shore)
		return
	var/prefix = dune_banks["[place]"]
	var/sheet = prefix ? "dune_pool" : "fresh"
	var/tint = water_tints["[place]"]
	for(var/q in 0 to 3)
		var/dx = (q % 2) ? 0 : 1
		var/dy = (q < 2) ? 1 : 0
		var/cx = x - dx
		var/cy = y - dy
		if(!is_wet(cx, cy, TRUE) && !is_wet(cx + 1, cy, TRUE) && !is_wet(cx, cy + 1, TRUE) && !is_wet(cx + 1, cy + 1, TRUE) && !is_new_shore(cx, cy))
			continue
		var/corners = "[is_wet(cx, cy) ? 1 : 0][is_wet(cx + 1, cy) ? 1 : 0][is_wet(cx, cy + 1) ? 1 : 0][is_wet(cx + 1, cy + 1) ? 1 : 0]"
		if(corners == "0000")
			continue
		looks += look(sheet, "[prefix][corners]-[(cx + 2) % 2][(cy + 2) % 2][3 - q]", (q % 2) * 16, (q < 2) ? 0 : 16, 10007.3, spot, tint)

/// Whether somebody has dug through to the sea at this corner.
/datum/ground_painting/proc/is_new_shore(x, y)
	var/sea = FALSE
	var/dug = FALSE
	for(var/turf/spot as anything in block(off_x + max(x, 0) + 1, off_y + max(y, 0) + 1, z, off_x + min(x + 1, size - 1) + 1, off_y + min(y + 1, size - 1) + 1, z))
		if(istype(spot, /turf/open/openspace/tidal_water))
			sea = TRUE
		else if(isopenturf(spot) && spot.type != native[place_of(spot)])
			dug = TRUE
	return sea && dug

/// The kinds of ground in one square of a planet and some way round it.
/datum/ground_window
	var/datum/ground_painting/painting
	/// The southwest place in it, from 0, and how many across and up.
	var/low_x
	var/low_y
	var/w
	var/h
	/// Kinds of ground. Anything else has the kind of whatever was beside it when the planet was made.
	var/list/kinds
	/// The same, with anything else left out.
	var/list/ground
	/// By kind, then place: how deep in it.
	var/list/depths = list()

/datum/ground_window/New(datum/ground_painting/painting, x, y)
	src.painting = painting
	low_x = max(0, x - GROUND_MARGIN)
	low_y = max(0, y - GROUND_MARGIN)
	w = min(painting.size, x + GROUND_CHUNK + GROUND_MARGIN) - low_x
	h = min(painting.size, y + GROUND_CHUNK + GROUND_MARGIN) - low_y
	ground = list()
	var/corner_x = painting.off_x + low_x + 1
	var/corner_y = painting.off_y + low_y + 1
	for(var/turf/spot as anything in block(corner_x, corner_y, painting.z, corner_x + w - 1, corner_y + h - 1, painting.z))
		ground += ground_kind(spot.type)
	var/list/made = made_kinds(x, y)
	kinds = ground.Copy()
	for(var/i in 1 to length(kinds))
		if(kinds[i] < 0)
			kinds[i] = made[i]
	for(var/kind in GROUND_PALE to GROUND_JUNGLE)
		var/list/blank = new(w * h)
		depths += list(blank)

/// What each place counted as when the planet was made.
/datum/ground_window/proc/made_kinds(x, y)
	. = painting.made_kinds["[x] [y]"]
	if(.)
		return
	kinds = list()
	for(var/near_y in low_y to low_y + h - 1)
		for(var/near_x in low_x to low_x + w - 1)
			kinds += ground_kind(painting.native[near_y * painting.size + near_x + 1])
	for(var/pass in 1 to 4)
		spread(0, -1)
		spread(0, 1)
		spread(-1, 0)
		spread(1, 0)
	for(var/i in 1 to length(kinds))
		if(kinds[i] < 0)
			kinds[i] = GROUND_SAND
	return painting.made_kinds["[x] [y]"] = kinds

/// Fills places that aren't ground from the place (dx, dy) away.
/datum/ground_window/proc/spread(dx, dy)
	var/list/old = kinds.Copy()
	for(var/i in 1 to length(old))
		if(old[i] >= 0)
			continue
		var/x = (i - 1) % w + dx
		var/y = round((i - 1) / w) + dy
		if(x >= 0 && y >= 0 && x < w && y < h)
			kinds[i] = old[y * w + x + 1]

/// Whether this is water with ground beside it, which shows past the curve of the bank.
/datum/ground_window/proc/is_shore(turf/spot)
	if(!istype(spot, /turf/open/water/beach) || istype(spot, /turf/open/water/beach/tidal_pond/spring) || istype(spot, /turf/open/water/beach/saltpan_brine))
		return FALSE
	var/x = spot.x - painting.off_x - 1 - low_x
	var/y = spot.y - painting.off_y - 1 - low_y
	for(var/near_y in max(0, y - 1) to min(h - 1, y + 1))
		for(var/near_x in max(0, x - 1) to min(w - 1, x + 1))
			if(ground[near_y * w + near_x + 1] >= 0)
				return TRUE
	return FALSE

/// 0 clear of a kind of ground, 1 just outside, 2 just inside, 3 well inside.
/datum/ground_window/proc/depth(kind, x, y)
	x -= low_x
	y -= low_y
	var/list/known = depths[kind]
	var/i = (x >= 0 && y >= 0 && x < w && y < h) ? y * w + x + 1 : 0 // past the planet's edge is like the edge
	if(i && !isnull(known[i]))
		return known[i]
	var/count = 0
	for(var/dy in -1 to 1)
		var/row = clamp(y + dy, 0, h - 1) * w + 1
		for(var/dx in -1 to 1)
			if(kinds[row + clamp(x + dx, 0, w - 1)] >= kind)
				count++
	if(kinds[clamp(y, 0, h - 1) * w + clamp(x, 0, w - 1) + 1] >= kind)
		. = count == 9 ? 3 : 2
	else
		. = count ? 1 : 0
	if(i)
		known[i] = .

/// One kind of ground fading into the next.
/datum/ground_window/proc/ground_looks(turf/spot, list/looks, shore)
	var/x = spot.x - painting.off_x - 1
	var/y = spot.y - painting.off_y - 1
	var/low = GROUND_JUNGLE
	var/high = GROUND_SAND
	var/list/there = list(FALSE, FALSE, FALSE, FALSE)
	for(var/near_y in max(0, y - low_y - 2) to min(h - 1, y - low_y + 2))
		for(var/near_x in max(0, x - low_x - 2) to min(w - 1, x - low_x + 2))
			var/kind = kinds[near_y * w + near_x + 1]
			low = min(low, kind)
			high = max(high, kind)
			if(kind)
				there[kind] = TRUE
	if(low >= high && !shore)
		return
	there[GROUND_GRASS] = there[GROUND_GRASS] || there[GROUND_JUNGLE] // jungle always has a fringe of grass
	looks += painting.look("base", "[low]", 0, 0, 10007.02, spot)
	for(var/kind in low + 1 to high)
		if(!there[kind])
			continue
		for(var/q in 0 to 3)
			var/dx = (q % 2) ? 0 : 1
			var/dy = (q < 2) ? 1 : 0
			var/cx = x - dx
			var/cy = y - dy
			var/sw = depth(kind, cx, cy)
			var/se = depth(kind, cx + 1, cy)
			var/nw = depth(kind, cx, cy + 1)
			var/ne = depth(kind, cx + 1, cy + 1)
			if(sw || se || nw || ne)
				looks += painting.look("ground", "[kind][sw][se][nw][ne]-[(cx + 3) % 3][(painting.size - 1 - cy) % 3][3 - q]", (q % 2) * 16, (q < 2) ? 0 : 16, 10007.02 + kind * 0.01, spot)

#undef GROUND_NONE
#undef GROUND_SAND
#undef GROUND_PALE
#undef GROUND_MUD
#undef GROUND_GRASS
#undef GROUND_JUNGLE
#undef GROUND_REACH
#undef GROUND_CHUNK
#undef GROUND_MARGIN
