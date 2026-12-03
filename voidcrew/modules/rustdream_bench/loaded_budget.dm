// A separate benchmark DMB uses fixed MC budget checkpoints. The tick monitor
// samples real world.tick_usage and rust-g wall time directly in both builds.
#ifdef RUSTDREAM_LOADED_REPLAY
#define RUSTDREAM_BENCH
#undef TICK_USAGE
#undef TICK_USAGE_REAL
#undef MAPTICK_LAST_INTERNAL_TICK_USAGE
#define TICK_USAGE (rd_loaded_budget_usage())
#define TICK_USAGE_REAL (rd_loaded_budget_usage())
#define MAPTICK_LAST_INTERNAL_TICK_USAGE 0

/proc/rd_loaded_budget_usage()
	var/static/last_tick
	var/static/reads
	if(last_tick != world.time)
		last_tick = world.time
		reads = 0
	return ++reads * (100 / 8192)
#endif
