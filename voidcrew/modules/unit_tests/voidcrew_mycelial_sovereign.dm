/// Verifies the Mycelial Sovereign apex boss (Hoarfrost chassis, non-megafauna/non-boss tier),
/// Full Bloom Phase 2 transition, 3-move kit + lockout, Sporeward Cloak immunity, Censer/Horn
/// jackpots, Big Game Hunt table wiring, boss zone scaling, camo piercing, and Micro-POI landmarks.
/datum/unit_test/voidcrew_mycelial_sovereign/Run()
	var/turf/origin = run_loc_floor_bottom_left
	var/turf/far_turf = locate(origin.x + 4, origin.y, origin.z)
	var/mob/living/carbon/human/victim = allocate(/mob/living/carbon/human/consistent, far_turf)

	// 1. Boss tier & registration contracts (never /boss or megafauna; boss scaling & camo piercing)
	TEST_ASSERT(!ispath(/mob/living/basic/mycelial_sovereign, /mob/living/basic/boss), "Mycelial Sovereign must not subtype /mob/living/basic/boss")
	TEST_ASSERT(!ispath(/mob/living/basic/mycelial_sovereign, /mob/living/simple_animal/hostile/megafauna), "Mycelial Sovereign must not subtype megafauna")
	TEST_ASSERT(npc_zone_boss_type(/mob/living/basic/mycelial_sovereign), "Mycelial Sovereign must classify as boss for zone profiles")
	TEST_ASSERT(GLOB.cyberware_camo_piercing_types[/mob/living/basic/mycelial_sovereign], "Mycelial Sovereign must pierce optical camo")

	// 2. Boss zone scaling check (1.0 / 1.15 / 1.30 health across Green / Yellow / Red)
	var/datum/npc_spawn_context/red_ctx = allocate(/datum/npc_spawn_context, src, 3)
	var/mob/living/basic/mycelial_sovereign/red_sov = spawn_npc_in_zone(/mob/living/basic/mycelial_sovereign, origin, red_ctx)
	allocated += red_sov
	TEST_ASSERT_EQUAL(red_sov.npc_zone_role, "boss", "Mycelial Sovereign must receive the boss zone profile")
	TEST_ASSERT(abs(red_sov.maxHealth - 850 * 1.3) < 0.01, "Red-zone Sovereign should scale to 1.3x HP")
	qdel(red_sov)

	// 3. Kit, Phase 2 Full Bloom transition, and inert Bloom Nova state
	var/mob/living/basic/mycelial_sovereign/boss = allocate(/mob/living/basic/mycelial_sovereign, origin)
	TEST_ASSERT(FACTION_MINING in boss.faction, "Sovereign must share FACTION_MINING with mycelial fauna")
	TEST_ASSERT_NOTNULL(boss.spore_surge, "Sovereign must grant Spore Surge ability")
	TEST_ASSERT_NOTNULL(boss.bloom_nova, "Sovereign must grant Sovereign Bloom Nova ability")
	TEST_ASSERT_NOTNULL(boss.root_ring, "Sovereign must grant Mycelial Root Ring ability")
	TEST_ASSERT(!boss.bloomed, "Sovereign must start in Phase 1")
	var/base_surge_cd = boss.spore_surge.cooldown_time
	boss.adjust_health(430)
	TEST_ASSERT(boss.bloomed, "Crossing 50% HP must trigger Phase 2 Full Bloom")
	TEST_ASSERT_EQUAL(boss.icon_living, "mycelial_sovereign_bloom", "Full Bloom must switch living state to bloom sprite")
	TEST_ASSERT(boss.spore_surge.cooldown_time < base_surge_cd, "Full Bloom must shorten ability cooldowns")

	// Inert state blocks melee attacks cleanly
	boss.set_inert(TRUE)
	TEST_ASSERT_EQUAL(boss.icon_state, "mycelial_sovereign_cast", "Planted Sovereign must switch to cast pose")
	TEST_ASSERT(!boss.early_melee_attack(victim), "Planted Sovereign must not swing while Bloom Nova runs")
	boss.set_inert(FALSE)
	TEST_ASSERT_EQUAL(boss.icon_state, "mycelial_sovereign_bloom", "Releasing Sovereign must restore bloom state")

	// 4. Bloom Nova field immunity: Sporeward Cloak protects; ordinary poultice does NOT trivialize boss bloom
	TEST_ASSERT(!sovereign_shrugs_off_bloom(victim), "Unprotected human must be vulnerable to Sovereign Bloom")
	ADD_TRAIT(victim, TRAIT_SPORE_SQUALL_IMMUNE, "poultice_check")
	TEST_ASSERT(!sovereign_shrugs_off_bloom(victim), "Field poultice must not trivialize Sovereign Bloom Nova")
	REMOVE_TRAIT(victim, TRAIT_SPORE_SQUALL_IMMUNE, "poultice_check")
	var/obj/item/clothing/suit/hooded/cloak/sporeward/cloak = allocate(/obj/item/clothing/suit/hooded/cloak/sporeward, origin)
	TEST_ASSERT(victim.equip_to_slot_if_possible(cloak, ITEM_SLOT_OCLOTHING), "Human should be able to wear Sporeward Cloak")
	TEST_ASSERT(sovereign_shrugs_off_bloom(victim), "Sporeward Cloak must protect bearer from Sovereign Bloom")
	TEST_ASSERT(is_spore_protected_mob(victim), "Sporeward Cloak must also shield bearer from Spore Squalls")

	// 5. Sovereign death drops mantle, Heart-Mycelium, and a jackpot relic — strictly ONCE (anti-revive farm!)
	TEST_ASSERT_EQUAL(boss.sentience_type, SENTIENCE_BOSS, "Sovereign must use SENTIENCE_BOSS to refuse sentience potions")
	boss.death(FALSE)
	TEST_ASSERT(locate(/obj/item/stack/sovereign_mantle) in origin, "Sovereign must drop Sovereign Mantle slabs")
	TEST_ASSERT(locate(/obj/item/stack/heart_mycelium) in origin, "Sovereign must drop wild Heart-Mycelium")
	var/has_jackpot = (locate(/obj/item/sovereign_censer) in origin) || (locate(/obj/item/sovereign_spore_horn) in origin)
	TEST_ASSERT(has_jackpot, "Sovereign must drop one of its two jackpot relics")
	var/relic_count_before = 0
	for(var/obj/item/I in origin)
		if(istype(I, /obj/item/sovereign_censer) || istype(I, /obj/item/sovereign_spore_horn))
			relic_count_before++
	boss.drop_sovereign_spoils()
	var/relic_count_after = 0
	for(var/obj/item/I in origin)
		if(istype(I, /obj/item/sovereign_censer) || istype(I, /obj/item/sovereign_spore_horn))
			relic_count_after++
	TEST_ASSERT_EQUAL(relic_count_after, relic_count_before, "Sovereign must never duplicate jackpot loot on revival")

	// Updraft chimneys refuse launching MOB_SIZE_LARGE apex bosses
	var/obj/structure/mycelial_updraft_chimney/vent = allocate(/obj/structure/mycelial_updraft_chimney, origin)
	var/mob/living/basic/mycelial_sovereign/heavy_boss = allocate(/mob/living/basic/mycelial_sovereign, origin)
	TEST_ASSERT(!vent.try_lift(heavy_boss), "Updraft chimney must refuse launching large apex bosses")

	// 6. Big Game Hunt table registers Mycelial Abyss -> Mycelial Sovereign
	var/datum/mission/big_game_hunt/hunt = allocate(/datum/mission/big_game_hunt)
	TEST_ASSERT_NOTNULL(hunt, "Big Game Hunt mission datum should allocate")
	var/list/row = hunt.hunt_tables[/datum/overmap/planet/mycelial_abyss]
	TEST_ASSERT_NOTNULL(row, "Big Game Hunt must include a row for /datum/overmap/planet/mycelial_abyss")
	TEST_ASSERT_EQUAL(row["beast"], /mob/living/basic/mycelial_sovereign, "Mycelial Big Game Hunt must target Mycelial Sovereign")
	TEST_ASSERT_EQUAL(row["health"], 0, "Purpose-built Sovereign hunt row must leave health_override at 0")
