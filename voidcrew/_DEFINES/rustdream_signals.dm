// The engine can take a listener out of the signal tables for UnregisterSignal() and _clear_signal_refs().
// It makes the same edits in the same order. See voidcrew/modules/rustdream/signals.dm.

/// How many of these targets (one, or the first of a list) the engine has finished. The DM proc does the rest.
#define RD_SIGNAL_UNREGISTER(listener, targets, signals) (rd_native_signals ? call_ext("rustdream", "byond:rd_signal_unregister")(listener, targets, signals) : 0)
/// TRUE when the engine dropped every registration to and by this datum.
#define RD_SIGNAL_CLEAR(datum) (rd_native_signals && call_ext("rustdream", "byond:rd_signal_clear")(datum))
