/// The subsystem used to tick [/datum/ai_controllers] instances. Handling the re-checking of plans.
SUBSYSTEM_DEF(ai_controllers)
	name = "AI Controller Ticker"
	flags = SS_POST_FIRE_TIMING|SS_BACKGROUND
	priority = FIRE_PRIORITY_NPC
	dependencies = list(
		/datum/controller/subsystem/movement/ai_movement,
	)
	wait = 0.5 SECONDS //Plan every half second if required, not great not terrible.
	runlevels = RUNLEVEL_GAME | RUNLEVEL_POSTGAME
	///type of status we are interested in running
	var/planning_status = AI_STATUS_ON
	/// The average tick cost of all active AI, calculated on fire.
	var/our_cost
	/// The tick cost of all currently processed AI, being summed together
	var/summing_cost
	// VOIDCREW EDIT ADDITION START - the planning pass keeps its place across MC pauses (see fire())
	/// Forward position in the planning pass, including across MC pauses.
	var/list/planning_run
	var/next_controller
	// VOIDCREW EDIT ADDITION END

/datum/controller/subsystem/ai_controllers/Initialize()
	setup_subtrees()
	return SS_INIT_SUCCESS

/datum/controller/subsystem/ai_controllers/stat_entry(msg)
	var/list/planning_list = GLOB.ai_controllers_by_status[planning_status]
	msg = "\n  Planning AIs:[length(planning_list)]/[round(our_cost,1)]%"
	return ..()

/datum/controller/subsystem/ai_controllers/fire(resumed)
	// VOIDCREW EDIT CHANGE START - a resumed pass continues from the controller it stopped at. Upstream restarted
	// at the first controller after every tick-budget pause, so under load the same AIs replanned over and over
	// and the ones at the end of the list starved.
	var/timer = TICK_USAGE_REAL
	if(!resumed)
		summing_cost = 0
		planning_run = GLOB.ai_controllers_by_status[planning_status].Copy()
		next_controller = 1

	var/list/controllers = planning_run
	var/count = length(controllers)
	while(next_controller <= count)
		var/datum/ai_controller/ai_controller = controllers[next_controller]
		controllers[next_controller++] = null
		if(!QDELETED(ai_controller) && ai_controller.ai_status == planning_status && ai_controller.able_to_plan)
			ai_controller.SelectBehaviors(wait * 0.1)
			if(!length(ai_controller.current_behaviors))
				ai_controller.planning_failed()

		if(next_controller <= count && MC_TICK_CHECK)
			summing_cost += TICK_DELTA_TO_MS(TICK_USAGE_REAL - timer)
			return

	planning_run = null
	summing_cost += TICK_DELTA_TO_MS(TICK_USAGE_REAL - timer)
	our_cost = MC_AVERAGE(our_cost, summing_cost)
	// VOIDCREW EDIT CHANGE END

///Creates all instances of ai_subtrees and assigns them to the ai_subtrees list.
/datum/controller/subsystem/ai_controllers/proc/setup_subtrees()
	if(length(GLOB.ai_subtrees))
		return
	for(var/subtree_type in subtypesof(/datum/ai_planning_subtree))
		var/datum/ai_planning_subtree/subtree = new subtree_type
		GLOB.ai_subtrees[subtree_type] = subtree

///Called when the max Z level was changed, updating our coverage.
/datum/controller/subsystem/ai_controllers/proc/on_max_z_changed()
	if(!length(GLOB.ai_controllers_by_zlevel))
		GLOB.ai_controllers_by_zlevel = new /list(world.maxz,0)
	while (GLOB.ai_controllers_by_zlevel.len < world.maxz)
		GLOB.ai_controllers_by_zlevel.len++
		GLOB.ai_controllers_by_zlevel[GLOB.ai_controllers_by_zlevel.len] = list()
