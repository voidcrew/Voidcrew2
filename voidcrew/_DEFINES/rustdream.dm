#define RD_LIB "rustdream"
#define RD_CALL(name) call_ext(RD_LIB, "byond:" + name)

#define RD_JOB_QUEUED 0
#define RD_JOB_RUNNING 1
#define RD_JOB_DONE 2
#define RD_JOB_FAILED 3
#define RD_JOB_CANCELLED 4

// Stable engine error codes (RustDream src/engine/error_codes.rs). Test them with rd_error_code(),
// never by matching the wording of the message after them.
/// A checked rectangle still holds a movable. Retry the admission after it leaves.
#define RD_ERR_RECT_MOVABLE "RD_E_RECT_MOVABLE"
/// Ruin reservations isolated open space from every level link. Retry the layout with a new seed.
#define RD_ERR_RUINS_ISOLATE "RD_E_RUINS_ISOLATE"

/// Percent of a populated tick for a build or for removing an existing level.
/// Concurrent continuations share the same fraction of their respective allowances.
#define RD_PLANET_BUILD_SHARE 10
#define RD_PLANET_RELEASE_SHARE 12
/// Combined build/unload service reserved inside the master controller's allowance, in milliseconds.
#define RD_PLANET_GUARANTEE_MS 10
/// Shared busy-tick game-thread floor across all active builds and unloads, in milliseconds.
/// Keeps 510x510x3 builds moving under 60-player load without stacking floors or blowing ticks.
#define RD_PLANET_BUSY_FLOOR_MS 12
/// After this many ticks waiting, give the continuation first claim on a fresh tick.
#define RD_PLANET_SKIP_LIMIT 2
/// The master controller is still to run in this tick, or is part-way through its queue, so planet work
/// must let it go first. False once a continuation has yielded to every task due this tick and the
/// controller has still not started: it is sleeping through the tick and nothing done now can delay it.
#define RD_BEFORE_MASTER (RUNNING_BEFORE_MASTER && (Master.rd_master_absent_tick != world.time || Master.rd_pass_tick == world.time))
/// The controller ran this tick and left work queued, so it has no time to spare. A queue left behind by a
/// controller that is sleeping through this tick claims nothing from it.
#define RD_QUEUE_BACKLOG (Master.queue_head && Master.last_run == world.time)
/// Soft ceiling for spending spare time, as a percentage of the whole tick including other work.
#define RD_PLANET_TICK_CEILING 75
/// Leave room below a 100 ms tick for an indivisible step and the remaining server work.
#define RD_PLANET_WALL_CEILING_MS 75
/// Contending plans offer their continuation to other ready work after this much service.
#define RD_PLANET_QUANTUM_MS 6
/// Shared progress on a busy tick with a backlog, capped at half a nominal tick.
#define RD_PLANET_BACKLOG_MS 25
/// Native whole-footprint commit and release take about 14-15 ms on a cold lava landing.
#define RD_PLANET_NATIVE_RESERVE_MS 16
/// Reserve admission plus a monolithic 255-square install until banded commits are available.
#define RD_PLANET_FULL_INSTALL_RESERVE_MS 68
/// NPC controllers switched off per tick on a level its last player left, in milliseconds.
#define RD_IDLE_CONTROLLERS_MS 2
/// Removing a derelict's hull, in milliseconds per tick.
#define RD_HULL_BREAKUP_MS 8
/// Moving an empty hull to another dock, in milliseconds per tick, and the tiles handed over at a time.
#define RD_HULL_MOVE_MS 25
#define RD_HULL_MOVE_ROWS 4
/// Throwing what is loose aboard an empty hull that crashed, in milliseconds per tick.
#define RD_HULL_THROW_MS 15
/// How far past a hull's edge a player counts as near it, in tiles. Wider than a screen, and more than a run while the hull goes.
#define RD_HULL_SIGHT_RANGE 20
/// Deleting one dressed person while a planet unloads.
#define RD_TEARDOWN_PERSON_MS 16
/// A synchronous ruin mob constructor has taken 70 ms. Start it before 25 ms of tick use.
#define RD_PLANET_MOB_RESERVE_MS 50

// Native liquids (system "liquids", version 1). See planets/liquids-api.md.
#define RD_LIQUID_BAND_DRY 0
#define RD_LIQUID_BAND_PUDDLE 1
#define RD_LIQUID_BAND_WADING 2
#define RD_LIQUID_BAND_DEEP 3
#define RD_LIQUID_BAND_FULL 4

#define RD_LIQUID_TILE_NONE 0
#define RD_LIQUID_TILE_SOLID (1<<0)
#define RD_LIQUID_TILE_OPEN_BELOW (1<<1)
#define RD_LIQUID_TILE_SEA (1<<2)
#define RD_LIQUID_TILE_NO_OVERLAY (1<<3)

#define RD_LIQUID_BLOCK_CARDINALS (NORTH|SOUTH|EAST|WEST)
#define RD_LIQUID_BLOCK_ALL (NORTH|SOUTH|EAST|WEST|UP|DOWN)

#define RD_LIQUID_EVENT_BAND 1
#define RD_LIQUID_EVENT_MIX 2
