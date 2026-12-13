#ifdef RUSTDREAM_BENCH
// Freeze a key until "sun live". "cycle" retains the original six-second stress test.
/datum/controller/subsystem/rustdream_bench
	var/beach_fading = FALSE

/datum/controller/subsystem/rustdream_bench/proc/beach_sun(key)
	var/obj/structure/overmap/planet/beach/site = session_site
	if(!session_course || !istype(site) || !site.loaded || !site.surface_sky || beach_fading)
		return
	var/area/overmap_encounter/planetoid/tidal_isles/sky = site.surface_sky
	if(key == "live")
		site.hold_sun = FALSE
		site.update_sky(SSbeach_sky.elapsed(), TRUE)
	else if(key == "west" || key == "east")
		site.hold_sun = TRUE
		sky.beach_side = key == "west" ? -1 : 1
		sky.sun_revision++
	else if(sky.sun_keys[key])
		site.hold_sun = TRUE
		sky.blend_sun(key, key, 0, sky.beach_side, TRUE)
	else if(key == "cycle")
		site.hold_sun = TRUE
		beach_fading = TRUE
		var/list/keys = list("midday", "golden", "sunset", "dusk", "night", "midday")
		sky.blend_sun("midday", "midday", 0, sky.beach_side, TRUE)
		SSbeach_sky.refresh_views()
		for(var/i in 1 to 5)
			for(var/frame in 1 to 8)
				sleep(1.5)
				if(QDELETED(site) || QDELETED(sky) || site.surface_sky != sky)
					beach_fading = FALSE
					return
				sky.blend_sun(keys[i], keys[i + 1], frame / 8, sky.beach_side, !(frame % 2))
				SSbeach_sky.refresh_views()
		beach_fading = FALSE
		return
	SSbeach_sky.refresh_views()
#endif
