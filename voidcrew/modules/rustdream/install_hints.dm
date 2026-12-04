/// RD_INSTALL_* hints for this turf's own initialization (voidcrew/_DEFINES/rustdream_install.dm).
/// A turf var belongs to one turf datum, so a turf created later on this coordinate starts with none.
/turf/var/rd_install = NONE

/// The one place install hints are set and cleared. Initializes `tile` with `hints` set and
/// clears them afterwards, also when an initializer throws part way through the install.
/// `prepared`: a reviewed row already installed the turf base fields, so call the leaf's
/// Initialize directly instead of going through SSatoms.
/proc/rd_install_turf(turf/tile, hints, prepared = FALSE)
	tile.rd_install = hints
	try
		if(prepared)
			tile.Initialize(FALSE)
		else
			SSatoms.InitAtom(tile, FALSE, list(FALSE))
		// The worker's junction is final: apply it now instead of queueing a neighbour scan.
		if((hints & RD_INSTALL_BAKED_JUNCTION) && !(tile.smoothing_flags & SMOOTH_QUEUED))
			tile.smooth_icon()
	catch(var/exception/error)
		tile.rd_install = NONE
		throw error
	tile.rd_install = NONE

/// A turf created by DM code (not by the engine) during an install initializes only after its
/// hints are on it: hold SSatoms while `place` creates it, then initialize it here.
/proc/rd_install_new_turf(datum/callback/place, hints)
	var/source = "rd install [REF(place)]"
	SSatoms.map_loader_begin(source)
	var/turf/tile
	try
		tile = place.Invoke()
	catch(var/exception/error)
		SSatoms.map_loader_stop(source)
		throw error
	SSatoms.map_loader_stop(source)
	if(!(tile.flags_1 & INITIALIZED_1))
		rd_install_turf(tile, hints)
	return tile

/// Smooth river lava with a final worker junction keeps its mask without the neighbourhood query.
/turf/open/lava/smooth/bitmask_smooth()
	if(rd_install & RD_INSTALL_BAKED_JUNCTION)
		return set_smoothed_icon_state(smoothing_junction)
	return ..()

/// Wide river lava reuses the three overlays of an identical river turf. They depend only on
/// the exact type and its mask state on an unstacked level (see rd_initial_mask_key()).
/turf/open/lava/update_overlays()
	if(!(rd_install & RD_INSTALL_WIDE_RIVER))
		return ..()
	var/static/list/river_overlays = list()
	var/key = rd_initial_mask_key()
	var/list/cached = key && river_overlays[key]
	if(cached)
		return cached.Copy()
	. = ..()
	var/list/made = .
	if(key && length(made) == 3)
		river_overlays[key] = made.Copy()
