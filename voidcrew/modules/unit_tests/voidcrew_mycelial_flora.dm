/// Verifies Step 3 interactive animated flora, chemistry, wild-only Heart-Mycelium trade,
/// Giant Canopy Trees, and Spore Squall weather mechanics on Mycelial Abyss.
/datum/unit_test/voidcrew_mycelial_flora/Run()
	var/turf/origin = run_loc_floor_bottom_left
	var/mob/living/carbon/human/explorer = allocate(/mob/living/carbon/human/consistent, origin)
	var/obj/item/knife/blade = allocate(/obj/item/knife/hunting, origin)

	// 1. Lantern Tendril: flare + sharp-tool pruning -> Luminous Spore-Sap sac (non-uprootable)
	var/obj/structure/flora/mycelial/lantern_tendril/tendril = allocate(/obj/structure/flora/mycelial/lantern_tendril, origin)
	TEST_ASSERT(!tendril.can_uproot, "Planetary flora must refuse uprooting to prevent shipboard farming")
	TEST_ASSERT(tendril.trigger_flare(), "Lantern tendril should flare when disturbed")
	TEST_ASSERT_EQUAL(tendril.icon_state, "lantern_tendril_flare", "Lantern tendril should switch to flare state")
	TEST_ASSERT(tendril.can_harvest(explorer, blade), "Sharp blade should be able to prune lantern tendril")
	var/list/sap_drops = tendril.harvest(explorer)
	TEST_ASSERT(length(sap_drops) == 1 && istype(sap_drops[1], /obj/item/reagent_containers/cup/mycelial_sap_sac), "Pruning lantern tendril must yield a luminous spore-sap sac")
	var/obj/item/reagent_containers/cup/mycelial_sap_sac/sap_sac = sap_drops[1]
	TEST_ASSERT(sap_sac.reagents.has_reagent(/datum/reagent/mycelial_spore_sap), "Sap sac must contain Luminous Spore-Sap reagent")

	// 2. Gloom-Lichen shearing + Spore-Filter Poultice immunity & spore-haze purge
	var/obj/structure/flora/mycelial/gloom_lichen_tuft/lichen = allocate(/obj/structure/flora/mycelial/gloom_lichen_tuft, origin)
	var/list/frond_drops = lichen.harvest(explorer)
	TEST_ASSERT(length(frond_drops) >= 1 && istype(frond_drops[1], /obj/item/stack/gloom_lichen_fronds), "Shearing gloom-lichen must drop gloom-lichen fronds")

	explorer.adjustToxLoss(10)
	explorer.reagents.add_reagent(/datum/reagent/mycelial_spore_haze, 5)
	TEST_ASSERT(!is_spore_protected_mob(explorer), "Unmasked human without poultice should not be spore-protected")
	var/obj/item/stack/spore_filter_poultice/poultice = allocate(/obj/item/stack/spore_filter_poultice, origin)
	explorer.apply_status_effect(/datum/status_effect/spore_filter_poultice)
	TEST_ASSERT(is_spore_protected_mob(explorer), "Spore-Filter Poultice must grant spore protection")
	TEST_ASSERT_NOTNULL(poultice, "Spore-Filter Poultice item should initialize cleanly")

	// 3. Blister-Pod swell telegraph + burst respects spore protection (and harms unprotected mobs)
	var/turf/pod_turf = get_step(origin, EAST)
	var/mob/living/carbon/human/unprotected = allocate(/mob/living/carbon/human/consistent, pod_turf)
	var/obj/structure/flora/mycelial/blister_pod/pod = allocate(/obj/structure/flora/mycelial/blister_pod, pod_turf)
	TEST_ASSERT(pod.start_swell(10 SECONDS), "Blister-pod should enter telegraphed swell state")
	TEST_ASSERT_EQUAL(pod.icon_state, "blister_pod_swell", "Blister-pod should display swell warning sprite")
	var/before_unprot = unprotected.getToxLoss()
	var/before_prot = explorer.getToxLoss()
	pod.detonate_pod()
	TEST_ASSERT(pod.burst, "Blister-pod should mark burst after detonation")
	TEST_ASSERT(unprotected.getToxLoss() > before_unprot, "Unprotected mob near bursting blister-pod should take spore toxin")
	TEST_ASSERT_EQUAL(explorer.getToxLoss(), before_prot, "Poultice-protected mob should shrug off blister-pod burst")

	// 4. Snap-Pitcher sharp slice -> Digestive Ichor gland
	var/obj/structure/flora/mycelial/snap_pitcher/pitcher = allocate(/obj/structure/flora/mycelial/snap_pitcher, origin)
	var/list/ichor_drops = pitcher.harvest(explorer)
	TEST_ASSERT(length(ichor_drops) == 1 && istype(ichor_drops[1], /obj/item/reagent_containers/cup/mycelial_ichor_gland), "Slicing snap-pitcher must yield digestive ichor gland")
	var/obj/item/reagent_containers/cup/mycelial_ichor_gland/gland = ichor_drops[1]
	TEST_ASSERT(gland.reagents.has_reagent(/datum/reagent/mycelial_digestive_ichor), "Gland must hold Digestive Ichor reagent")

	// 5. Tap-Root Light Wave along connected veins + finite wild-only Heart-Mycelium trade good
	var/turf/vein_t1 = get_step(origin, NORTH)
	var/turf/vein_t2 = get_step(vein_t1, NORTH)
	allocate(/obj/effect/overlay/mycelial_vein, vein_t1)
	allocate(/obj/effect/overlay/mycelial_vein, vein_t2)
	var/obj/structure/flora/mycelial/tap_root/tap = allocate(/obj/structure/flora/mycelial/tap_root, origin)
	TEST_ASSERT_EQUAL(tap.regrowth_time_high, 0, "Tap-root must never regrow so Heart-Mycelium stays finite per planet")
	TEST_ASSERT(tap.trigger_light_wave(explorer), "Touching a tap-root must launch a vein Light Wave")
	var/list/heart_drops = tap.harvest(explorer)
	TEST_ASSERT(length(heart_drops) >= 1 && istype(heart_drops[1], /obj/item/stack/heart_mycelium), "Excising a tap-root must drop Heart-Mycelium")

	var/datum/shop_buyback/general/heart_mycelium/ledger = new()
	TEST_ASSERT(ledger.matches(heart_drops[1]), "Barnaby's wanted ledger must buy Heart-Mycelium")
	TEST_ASSERT(ledger.pay_credits > 0 && ledger.pay_vouchers == 0, "Heart-Mycelium must pay credits only (vouchers stay exclusive to telecrystal)")

	// 6. Giant Canopy Mushroom Tree seethrough + custom fungal stump
	var/turf/tree_turf = get_step(origin, NORTHEAST)
	var/obj/structure/flora/tree/mycelial_canopy/tree = allocate(/obj/structure/flora/tree/mycelial_canopy, tree_turf)
	TEST_ASSERT(tree.GetComponent(/datum/component/seethrough), "Giant canopy mushroom tree must attach /datum/component/seethrough")
	TEST_ASSERT(!tree.can_uproot, "Giant canopy tree must not be uprootable")

	// 7. Spore Squall weather configuration & custom overlay cache
	var/datum/weather/spore_squall/squall = allocate(/datum/weather/spore_squall, list(origin.z))
	TEST_ASSERT_EQUAL(squall.target_trait, "Weather_SporeSquall", "Spore Squall must target ZTRAIT_SPORE_SQUALL")
	TEST_ASSERT(!(squall.weather_flags & WEATHER_INDOORS), "Spore Squall must stay outdoors-only so Z2 and Z1 shelter crews")
	TEST_ASSERT(squall.recursive_weather_protection_check(explorer), "Spore Squall protection check must honor Spore-Filter Poultice")
	TEST_ASSERT(!squall.recursive_weather_protection_check(unprotected), "Unprotected human must be exposed to Spore Squall")
	squall.stage = MAIN_STAGE
	var/list/squall_overlays = squall.generate_overlay_cache()
	TEST_ASSERT(length(squall_overlays) > 0, "Spore Squall must generate custom spore_squall.dmi overlays")
	squall.stage = END_STAGE

	// 8. Spore water immerse overlay must clean up cleanly after walking across all 4 2x2 quadrants to dry land
	var/turf/w00 = locate(origin.x + 1, origin.y + 2, origin.z)
	var/turf/w10 = locate(origin.x + 2, origin.y + 2, origin.z)
	var/turf/w11 = locate(origin.x + 2, origin.y + 3, origin.z)
	var/turf/w01 = locate(origin.x + 1, origin.y + 3, origin.z)
	var/turf/dry = locate(origin.x + 3, origin.y + 3, origin.z)
	w00.ChangeTurf(/turf/open/water/mycelial)
	w10.ChangeTurf(/turf/open/water/mycelial)
	w11.ChangeTurf(/turf/open/water/mycelial)
	w01.ChangeTurf(/turf/open/water/mycelial)
	var/mob/living/carbon/human/wader = allocate(/mob/living/carbon/human/consistent, dry)
	wader.forceMove(w00)
	wader.forceMove(w10)
	wader.forceMove(w11)
	wader.forceMove(w01)
	wader.forceMove(dry)
	TEST_ASSERT(!HAS_TRAIT(wader, TRAIT_IMMERSED), "Leaving spore water must clear TRAIT_IMMERSED")
	var/stale_immerse = 0
	for(var/atom/movable/immerse_overlay/ov in wader.vis_contents)
		stale_immerse++
	TEST_ASSERT_EQUAL(stale_immerse, 0, "Leaving spore water must not leave stuck immerse overlays in vis_contents")

	// 9. Waterfall looping sound & live character silhouette behind falling water
	var/obj/effect/overlay/mycelial_waterfall/plunge/wf = allocate(/obj/effect/overlay/mycelial_waterfall/plunge, w00)
	wf.set_waterfall_state("waterfall_plunge-left")
	TEST_ASSERT_NOTNULL(wf.soundloop, "Waterfall plunge must start spatial looping waterfall audio")
	wader.forceMove(w00)
	TEST_ASSERT(length(wf.silhouettes) == 1, "Mob standing behind waterfall must gain a live silhouette mirror")
	wader.forceMove(dry)
	TEST_ASSERT(!length(wf.silhouettes), "Mob stepping out from behind waterfall must clean up its silhouette mirror")
