/// Verifies all 5 Mycelial Abyss ecological fauna on /mob/living/basic:
/// faction unity, spore immunity, flying movement, defensive shell curl, burrow/lunge ambush,
/// ranged parriable blight spit, LOS-gated Weaver blink-strike, and wanted-ledger drops.
/datum/unit_test/voidcrew_mycelial_fauna/Run()
	var/turf/origin = run_loc_floor_bottom_left
	var/turf/far_turf = locate(origin.x + 3, origin.y, origin.z)
	var/mob/living/carbon/human/target = allocate(/mob/living/carbon/human/consistent, far_turf)

	// 1. Spore-Moth: flying peaceful pollinator with FACTION_MINING + spore immunity
	var/mob/living/basic/mycelial/spore_moth/moth = allocate(/mob/living/basic/mycelial/spore_moth, origin)
	TEST_ASSERT(moth.movement_type & FLYING, "Spore-Moth must fly over chasms and water")
	TEST_ASSERT(FACTION_MINING in moth.faction, "Spore-Moth must share FACTION_MINING")
	TEST_ASSERT(is_spore_protected_mob(moth), "Native mycelial fauna must be spore-immune")

	// 2. Lantern-Beetle: defensive curl reduces brute vulnerability and immobilizes cleanly
	var/mob/living/basic/mycelial/lantern_beetle/beetle = allocate(/mob/living/basic/mycelial/lantern_beetle, origin)
	TEST_ASSERT(beetle.curl_up(), "Lantern-Beetle should curl into its armored dome")
	TEST_ASSERT_EQUAL(beetle.icon_state, "lantern_beetle_curled", "Curled Lantern-Beetle must switch icon_state")
	TEST_ASSERT(beetle.damage_coeff[BRUTE] < 0.5, "Curled Lantern-Beetle must strongly reduce brute damage")
	beetle.uncurl()
	TEST_ASSERT(!beetle.curled, "Lantern-Beetle must uncurl cleanly")
	TEST_ASSERT_EQUAL(beetle.icon_state, "lantern_beetle", "Uncurled Lantern-Beetle must restore living state")

	// 3. Root-Stalker: starts burrowed, unburrows on damage, lunge ability grants & activates
	var/mob/living/basic/mycelial/root_stalker/stalker = allocate(/mob/living/basic/mycelial/root_stalker, origin)
	TEST_ASSERT(stalker.burrowed, "Root-Stalker should start camouflaged in burrowed ambush state")
	TEST_ASSERT_EQUAL(stalker.icon_state, "root_stalker_burrowed", "Burrowed Root-Stalker must use burrow sprite")
	stalker.adjustBruteLoss(5)
	TEST_ASSERT(!stalker.burrowed, "Taking damage must unburrow Root-Stalker")
	TEST_ASSERT_NOTNULL(stalker.lunge_ability, "Root-Stalker must grant root_stalker_lunge ability")
	TEST_ASSERT(stalker.lunge_ability.PreActivate(target), "Root-Stalker lunge must accept clear target at range 3")

	// 4. Blight-Spitter: flying ranged skirmisher firing parriable acid globs
	var/mob/living/basic/mycelial/blight_spitter/spitter = allocate(/mob/living/basic/mycelial/blight_spitter, origin)
	TEST_ASSERT(spitter.movement_type & FLYING, "Blight-Spitter must fly over chasms and water")
	var/obj/projectile/mycelial_blight_glob/glob = allocate(/obj/projectile/mycelial_blight_glob, origin)
	TEST_ASSERT(glob.GetComponent(/datum/component/parriable_projectile), "Blight-Spitter glob must be parriable")

	// 5. Abyssal Weaver: LOS-gated phase-blink ambush strike & wanted-ledger loot
	var/mob/living/basic/mycelial/abyssal_weaver/weaver = allocate(/mob/living/basic/mycelial/abyssal_weaver, origin)
	TEST_ASSERT_NOTNULL(weaver.blink_ability, "Abyssal Weaver must grant weaver_blink_strike ability")
	var/turf/blink_dest = weaver.blink_ability.pick_blink_turf(target)
	TEST_ASSERT_NOTNULL(blink_dest, "Abyssal Weaver should find a clear LOS blink turf beside target")
	TEST_ASSERT_EQUAL(blink_dest.z, weaver.z, "Abyssal Weaver blink must stay strictly on the same z-level")
	TEST_ASSERT(!isopenspaceturf(blink_dest), "Abyssal Weaver must never blink onto openspace")

	// Wanted-ledger buybacks for fauna drops pay credits only
	var/obj/item/stack/mycelial_beetle_carapace/carapace = allocate(/obj/item/stack/mycelial_beetle_carapace, origin)
	var/obj/item/mycelial_weaver_silk/silk = allocate(/obj/item/mycelial_weaver_silk, origin)
	var/datum/shop_buyback/general/beetle_carapace/carapace_ledger = new()
	var/datum/shop_buyback/general/weaver_silk_gland/silk_ledger = new()
	TEST_ASSERT(carapace_ledger.matches(carapace) && carapace_ledger.pay_credits > 0 && carapace_ledger.pay_vouchers == 0, "Beetle carapace buyback must pay credits only")
	TEST_ASSERT(silk_ledger.matches(silk) && silk_ledger.pay_credits > 0 && silk_ledger.pay_vouchers == 0, "Weaver silk buyback must pay credits only")
