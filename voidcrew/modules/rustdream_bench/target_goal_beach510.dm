#ifdef RUSTDREAM_BENCH
/**
 * Bench-only 510x510x3 classic beach target declaration for the measurement
 * branch, bound to the measurement branch's 510x510x3 /datum/planet/beach.
 */

/datum/overmap/planet/beach/rd_bench_510
	name = "Large Classic Beach"
	spawn_rate = -1
	planet_template = /datum/planet/beach

/obj/structure/overmap/planet/beach/rd_bench_510
	planet = /datum/overmap/planet/beach/rd_bench_510

/datum/controller/subsystem/rustdream_bench
	tg_extra_planet_types = list(
		"ice_big" = /obj/structure/overmap/planet/ice/big,
		"lava_big" = /obj/structure/overmap/planet/lava/big,
		"classic_beach_510" = /obj/structure/overmap/planet/beach/rd_bench_510,
	)
#endif
