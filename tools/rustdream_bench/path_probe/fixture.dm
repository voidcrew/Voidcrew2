#define TRUE 1
#define FALSE 0
#define NONE 0
#define TICK_CHECK 0
#define QDELETED(value) isnull(value)
#define QDEL_NULL(value) value = null
#define TURF_PATHING_PASS_PROC 1
#define TURF_PATHING_PASS_NO 2
#define ISDIAGONALDIR(d) (((d) & 3) && ((d) & 12))
#define RD_CALL(name) call_ext("rustdream", "byond:" + name)

/world
	maxx = 15
	maxy = 13
	maxz = 2
	turf = /turf/open/floor

/datum/proc/Destroy(force)
/datum/callback
/proc/qdel(datum/thing)
	return
/proc/stack_trace(msg)
	CRASH(msg)
/proc/get_turf(atom/thing)
	return isturf(thing) ? thing : thing?.loc
/proc/reverseList(list/items)
	var/list/result = list()
	for(var/i in length(items) to 1 step -1)
		result += items[i]
	return result
/proc/is_type_in_list(atom/A, list/types)
	for(var/T in types)
		if(istype(A,T))
			return TRUE
	return FALSE
/proc/typecacheof(list/types)
	var/list/result = list()
	for(var/T in types)
		for(var/sub in typesof(T))
			result[sub] = TRUE
	return result
/datum/fixture
	var/list/cardinals = list(NORTH,SOUTH,EAST,WEST)
	var/list/space_type_cache = list(/turf/open/space = TRUE)
	var/rd_level_path = FALSE
var/global/datum/fixture/GLOB = new
var/global/datum/fixture/SSpathfinder = new
/turf
	var/pathing_pass_method = 0
/turf/open/floor
/turf/open/space
/obj/structure/window
/obj/machinery/door/window
/obj/structure/railing
/obj/machinery/door/firedoor/border_only
/obj/hook
	density = TRUE
/obj/hook/CanAStarPass(to_dir, datum/can_pass_info/pass_info)
	return TRUE
/atom
	var/can_astar_pass = 0
	var/pass_flags_self = 0
/atom/proc/CanPass(atom/source, direction)
	return !density
/datum/can_pass_info
	var/pass_flags = 0
/datum/pathfind
	var/turf/start
	var/max_distance
	var/simulated_only
	var/turf/avoid
	var/list/on_finish
	var/datum/can_pass_info/pass_info
	var/list/output
/datum/pathfind/proc/start()
	return !!start
/datum/pathfind/proc/search_step()
	return TRUE
/datum/pathfind/proc/finished()
	return
/datum/pathfind/proc/hand_back(list/value)
	output = value
