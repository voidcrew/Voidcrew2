/// The engine edits the signal tables when a listener leaves them. "signals" in RUSTDREAM_DISABLE or
/// rustdream_disable goes back to the DM procs. A real global: UnregisterSignal() runs millions of times a round.
GLOBAL_REAL_VAR(rd_native_signals)

/datum/controller/subsystem/processing/dcs/OnConfigLoad()
	. = ..()
	rd_native_signals = rd_has("signals")
