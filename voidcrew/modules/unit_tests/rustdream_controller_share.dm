/// Waiting planet work may take a whole pass of the master controller's queue, but only when the queue itself
/// kept that work out, and never on two passes running: otherwise plans taking turns stop every subsystem.
/datum/unit_test/rd_controller_share

/datum/unit_test/rd_controller_share/Run()
	// At 20 fps, even an otherwise idle tick needs a window for movement.
	TEST_ASSERT_EQUAL(Master.rd_planet_spare_end_ms(50, 0, 98, TRUE), 22.5, "An authored build consumed the input window.")
	TEST_ASSERT_EQUAL(Master.rd_planet_spare_end_ms(50, 20, 75, TRUE), 17.5, "A busy map did not reduce spare time.")
	TEST_ASSERT_EQUAL(Master.rd_planet_spare_end_ms(50, 0, 98, FALSE), 45, "An empty world lost its fast build.")
	TEST_ASSERT_EQUAL(Master.rd_planet_spare_end_ms(50, 0, 75, FALSE), 37.5, "An empty world ignored its plan ceiling.")

	// Simulate a suspended maintenance pass whose clients have disconnected.
	// A resumed pass must consume its snapshot even on a headless server.
	var/list/old_run = SSserver_maint.currentrun
	var/list/disconnected = list(null, null)
	SSserver_maint.currentrun = disconnected
	SSserver_maint.fire(TRUE)
	SSserver_maint.currentrun = old_run
	TEST_ASSERT_EQUAL(length(disconnected), 0, "Server maintenance replayed its pending client list.")

	var/datum/rd_planet_plan/waiter = allocate(/datum/rd_planet_plan)
	var/list/old_waiters = Master.rd_budget_waiters
	var/list/old_queue = Master.rd_playing_queue
	var/old_served = Master.rd_served_tick
	var/old_pass = Master.rd_stood_down_pass
	var/old_pass_tick = Master.rd_pass_tick
	var/old_service_tick = Master.rd_service_tick
	var/old_service_ms = Master.rd_service_ms
	Master.rd_service_tick = -1
	Master.rd_service_ms = 0
	var/list/failures = list()
	for(var/in_turn_queue in list(FALSE, TRUE))
		var/where = in_turn_queue ? "turn queue" : "budget waiters"
		Master.rd_budget_waiters = in_turn_queue ? list() : list(waiter)
		Master.rd_playing_queue = in_turn_queue ? list(waiter) : list()
		waiter.waiting_since = world.time - 10 * world.tick_lag
		waiter.waiting_reserve_ms = 0

		// Kept out by the queue: no planet work has run for a while.
		Master.rd_served_tick = world.time - 10 * world.tick_lag
		Master.rd_stood_down_pass = -1
		if(Master.rd_queue_reserve() < TICK_LIMIT_RUNNING)
			failures += "[where]: an old waiter with no recent planet service did not get the pass"
		if(Master.rd_queue_reserve() >= TICK_LIMIT_MC)
			failures += "[where]: the controller gave up two passes running"
		if(Master.rd_queue_reserve() < TICK_LIMIT_RUNNING)
			failures += "[where]: the waiter did not get the pass after the controller had its own"

		// Waiting for a turn behind another plan: planet work ran in the last tick.
		Master.rd_served_tick = world.time - world.tick_lag
		Master.rd_stood_down_pass = -1
		if(Master.rd_queue_reserve() >= TICK_LIMIT_MC)
			failures += "[where]: the controller stood down for a plan that was only waiting its turn"

		// A step too large to start after a dispatch still gets the start of a tick.
		// The whole-level install reserve. The planet defines are included after the unit tests.
		waiter.waiting_reserve_ms = 68
		Master.rd_stood_down_pass = -1
		if(Master.rd_queue_reserve() < TICK_LIMIT_RUNNING)
			failures += "[where]: a large step waiting its turn did not get the pass"
		if(Master.rd_queue_reserve() >= TICK_LIMIT_MC)
			failures += "[where]: the controller gave up two passes running for a large step"

		// A young waiter only asks for the shared floor.
		waiter.waiting_since = world.time
		waiter.waiting_reserve_ms = 0
		Master.rd_stood_down_pass = -1
		var/floor_pct = Master.rd_busy_floor_ms() / world.tick_lag
		var/young = Master.rd_queue_reserve()
		if(young != floor_pct)
			failures += "[where]: a waiter that has just arrived reserved [young]% instead of the [floor_pct]% floor"
	Master.rd_budget_waiters = old_waiters
	Master.rd_playing_queue = old_queue
	Master.rd_served_tick = old_served
	Master.rd_stood_down_pass = old_pass
	Master.rd_pass_tick = old_pass_tick
	Master.rd_service_tick = old_service_tick
	Master.rd_service_ms = old_service_ms
	waiter.waiting_since = null
	if(length(failures))
		TEST_FAIL(failures.Join("; "))
