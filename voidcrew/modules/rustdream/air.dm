/// Opt into frozen worker proposals for ordinary isothermal deck air.
/datum/config_entry/number/rustdream_native_air
	default = 0
	min_val = 0
	max_val = 1

/datum/controller/subsystem/air
	var/rd_native_air = FALSE
	var/rd_air_ready = FALSE

/datum/controller/subsystem/air/Initialize()
	. = ..()
	rd_native_air = CONFIG_GET(number/rustdream_native_air) && rd_has("air")

/datum/controller/subsystem/air/proc/rd_begin_air_cycle()
	rd_air_ready = RD_CALL("rd_air_begin")()

/turf/open/proc/rd_share_air(turf/open/neighbor, our_coeff, neighbor_coeff)
	return RD_CALL("rd_air_share")(src, neighbor, our_coeff, neighbor_coeff)

/// Leave enough time for the normal end-of-tick frozen window. The next
/// LINDA cycle can use the results or run immediately on the serial path.
/datum/controller/subsystem/air/proc/rd_prepare_next_air_cycle()
	rd_air_ready = FALSE
	if(length(active_turfs))
		RD_CALL("rd_air_prepare")(active_turfs, MOLAR_ACCURACY, MINIMUM_MOLES_DELTA_TO_MOVE, R_IDEAL_GAS_EQUATION)
