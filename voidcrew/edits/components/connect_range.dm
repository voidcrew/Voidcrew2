// An earlier listener in the movement signal snapshot can delete the component or its parent.
/datum/component/connect_range/update_signals(atom/target, atom/old_loc)
	if(QDELETED(src) || QDELETED(parent))
		return
	return ..()
