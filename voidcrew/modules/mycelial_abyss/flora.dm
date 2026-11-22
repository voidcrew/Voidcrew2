// =============================================================================
// MYCELIAL ABYSS INTERACTIVE ANIMATED FLORA & 64x64 GIANT CANOPY TREES
// =============================================================================

/// Towering 64x64 bioluminescent canopy mushroom tree with /tg/ seethrough occlusion.
/obj/structure/flora/tree/mycelial_canopy
	name = "giant canopy mushroom"
	desc = "A towering mushroom with luminous gills arched high overhead."
	icon = 'voidcrew/icons/obj/mycelial_abyss/canopy_tree.dmi'
	icon_state = "canopy_tree_1"
	pixel_x = -16
	pixel_y = -4
	can_uproot = FALSE
	harvest_amount_low = 3
	harvest_amount_high = 5
	harvest_message_low = "You fell the giant mushroom and salvage a few pale timber logs."
	harvest_message_med = "You fell the giant mushroom and gather several dense fungal logs."
	harvest_message_high = "You fell the giant mushroom cleanly and collect a solid stack of logs."
	/// Variant index (1..3); set deterministically by worldgen or randomized on mapload.
	var/tree_variant = 0

/obj/structure/flora/tree/mycelial_canopy/Initialize(mapload, forced_variant = 0)
	. = ..()
	if(forced_variant)
		tree_variant = forced_variant
	else if(!tree_variant)
		tree_variant = rand(1, 3)
	icon_state = "canopy_tree_[clamp(tree_variant, 1, 3)]"
	add_overlay(emissive_appearance(icon, icon_state, offset_spokesman = src, alpha = 85, effect_type = EMISSIVE_NO_BLOOM))

/obj/structure/flora/tree/mycelial_canopy/get_seethrough_map()
	return SEE_THROUGH_MAP_THREE_X_THREE

/obj/structure/flora/tree/mycelial_canopy/harvest(mob/living/user, product_amount_multiplier)
	var/turf/my_turf = get_turf(src)
	. = ..()
	if(!. || !my_turf)
		return
	for(var/obj/structure/flora/tree/stump/old_stump in my_turf)
		if(!istype(old_stump, /obj/structure/flora/tree/stump/mycelial_canopy))
			qdel(old_stump)
	new /obj/structure/flora/tree/stump/mycelial_canopy(my_turf)

/obj/structure/flora/tree/stump/mycelial_canopy
	name = "giant mushroom stump"
	desc = "The broad rooted base of a felled canopy mushroom."
	icon = 'voidcrew/icons/obj/mycelial_abyss/canopy_tree.dmi'
	icon_state = "canopy_stump"
	pixel_x = -16
	pixel_y = -4
	can_uproot = FALSE

// =============================================================================
// BASE MYCELIAL FLORA (non-uprootable planetary ecology, sharp-tool pruning)
// =============================================================================

/obj/structure/flora/mycelial
	name = "mycelial flora"
	desc = "Damp glowing undergrowth rooted deep into the fungal soil."
	icon = 'voidcrew/icons/obj/mycelial_abyss/flora.dmi'
	density = FALSE
	anchored = TRUE
	can_uproot = FALSE
	max_integrity = 80
	harvest_time = 3 SECONDS
	regrowth_time_low = 10 MINUTES
	regrowth_time_high = 15 MINUTES
	flora_flags = FLORA_HERBAL
	/// Icon state used while regrowing or depleted.
	var/harvested_icon_state
	/// Soft no-bloom emissive intensity for idle state.
	var/emissive_alpha = 120

/obj/structure/flora/mycelial/Initialize(mapload)
	. = ..()
	refresh_flora_visuals()

/obj/structure/flora/mycelial/proc/refresh_flora_visuals()
	overlays.Cut()
	if(emissive_alpha > 0 && !harvested)
		add_overlay(emissive_appearance(icon, icon_state, offset_spokesman = src, alpha = emissive_alpha, effect_type = EMISSIVE_NO_BLOOM))

/obj/structure/flora/mycelial/can_harvest(mob/user, obj/item/harvesting_item)
	if(flags_1 & HOLOGRAM_1)
		return FALSE
	if(harvested || !harvestable)
		return null
	if(harvesting_item && (harvesting_item.get_sharpness() || harvesting_item.tool_behaviour == TOOL_WIRECUTTER))
		return TRUE
	return FALSE

/obj/structure/flora/mycelial/after_harvest(mob/living/user)
	. = ..()
	if(harvested_icon_state)
		icon_state = harvested_icon_state
	refresh_flora_visuals()

/obj/structure/flora/mycelial/regrow()
	. = ..()
	icon_state = initial(icon_state)
	refresh_flora_visuals()

// =============================================================================
// 1. LANTERN TENDRIL (6f pixel-sway branches, proximity flare, prune -> sap)
// =============================================================================

/obj/structure/flora/mycelial/lantern_tendril
	name = "lantern tendril"
	desc = "Slender arching stalks hung with warm amber spore-bells that sway softly."
	icon_state = "lantern_tendril"
	harvested_icon_state = "lantern_tendril_pruned"
	harvest_verb = "prune"
	harvest_verb_suffix = "s"
	harvested_name = "pruned lantern tendril"
	harvested_desc = "Bare emerald stalks slowly budding fresh spore-bells."
	product_types = list(/obj/item/reagent_containers/cup/mycelial_sap_sac = 1)
	harvest_amount_low = 1
	harvest_amount_high = 1
	harvest_message_med = "You carefully prune a glowing spore-sap sac from the tendril."
	light_range = 3
	light_power = 0.75
	light_color = "#FFD87A"
	emissive_alpha = 145
	var/flaring = FALSE
	COOLDOWN_DECLARE(flare_cooldown)

/obj/structure/flora/mycelial/lantern_tendril/Initialize(mapload)
	. = ..()
	var/static/list/loc_connections = list(
		COMSIG_ATOM_ENTERED = PROC_REF(on_entered),
	)
	AddElement(/datum/element/connect_loc, loc_connections)

/obj/structure/flora/mycelial/lantern_tendril/proc/on_entered(datum/source, atom/movable/arrived)
	SIGNAL_HANDLER
	if(isliving(arrived))
		trigger_flare()

/obj/structure/flora/mycelial/lantern_tendril/attack_hand(mob/living/user, list/modifiers)
	. = ..()
	if(.)
		return
	trigger_flare()

/obj/structure/flora/mycelial/lantern_tendril/proc/trigger_flare()
	if(harvested || flaring || !COOLDOWN_FINISHED(src, flare_cooldown))
		return FALSE
	flaring = TRUE
	COOLDOWN_START(src, flare_cooldown, 12 SECONDS)
	icon_state = "lantern_tendril_flare"
	set_light(5, 1.25, "#FFE28A")
	refresh_flora_visuals()
	playsound(src, 'voidcrew/sound/mycelial_abyss/lantern_chime.ogg', 42, TRUE)
	addtimer(CALLBACK(src, PROC_REF(end_flare)), 10 SECONDS, TIMER_UNIQUE | TIMER_OVERRIDE)
	return TRUE

/obj/structure/flora/mycelial/lantern_tendril/proc/end_flare()
	flaring = FALSE
	if(!harvested)
		icon_state = initial(icon_state)
		set_light(initial(light_range), initial(light_power), initial(light_color))
	refresh_flora_visuals()

/obj/structure/flora/mycelial/lantern_tendril/after_harvest(mob/living/user)
	flaring = FALSE
	set_light(0)
	return ..()

/obj/structure/flora/mycelial/lantern_tendril/regrow()
	. = ..()
	set_light(initial(light_range), initial(light_power), initial(light_color))

// =============================================================================
// 2. BLISTER-POD (telegraphed pressure swell -> spore burst, safe range poke)
// =============================================================================

/obj/structure/flora/mycelial/blister_pod
	name = "blister-pod"
	desc = "A cluster of swollen coral sacs stretched tight with pressurized spores."
	icon_state = "blister_pod"
	harvested_icon_state = "blister_pod_burst"
	harvestable = FALSE
	max_integrity = 40
	light_range = 2
	light_power = 0.55
	light_color = "#FF7A68"
	emissive_alpha = 125
	var/swelling = FALSE
	var/burst = FALSE

/obj/structure/flora/mycelial/blister_pod/Initialize(mapload)
	. = ..()
	var/static/list/loc_connections = list(
		COMSIG_ATOM_ENTERED = PROC_REF(on_entered),
	)
	AddElement(/datum/element/connect_loc, loc_connections)

/obj/structure/flora/mycelial/blister_pod/proc/on_entered(datum/source, atom/movable/arrived)
	SIGNAL_HANDLER
	if(isliving(arrived))
		start_swell()

/obj/structure/flora/mycelial/blister_pod/Bumped(atom/movable/bumper)
	. = ..()
	if(isliving(bumper))
		start_swell()

/obj/structure/flora/mycelial/blister_pod/attack_hand(mob/living/user, list/modifiers)
	. = ..()
	if(.)
		return
	start_swell()

/obj/structure/flora/mycelial/blister_pod/take_damage(damage_amount, damage_type = BRUTE, damage_flag = "", sound_effect = TRUE, attack_dir, armor_penetration = 0)
	if(!burst && !swelling && damage_amount >= 5)
		start_swell(0.4 SECONDS)
		return 0
	return ..()

/obj/structure/flora/mycelial/blister_pod/proc/start_swell(delay = 1.4 SECONDS)
	if(burst || swelling)
		return FALSE
	swelling = TRUE
	icon_state = "blister_pod_swell"
	set_light(3, 1.0, "#FF9466")
	refresh_flora_visuals()
	visible_message(span_warning("[src] swells taut with pressurized spores!"))
	playsound(src, 'voidcrew/sound/mycelial_abyss/blister_swell.ogg', 65, TRUE)
	addtimer(CALLBACK(src, PROC_REF(detonate_pod)), delay, TIMER_UNIQUE | TIMER_OVERRIDE)
	return TRUE

/obj/structure/flora/mycelial/blister_pod/proc/detonate_pod()
	if(QDELETED(src) || burst)
		return
	swelling = FALSE
	burst = TRUE
	harvested = TRUE
	icon_state = "blister_pod_burst"
	set_light(0)
	refresh_flora_visuals()
	playsound(src, 'voidcrew/sound/mycelial_abyss/blister_pop.ogg', 75, TRUE)
	visible_message(span_danger("[src] bursts in a choking cloud of glowing spores!"))

	var/turf/origin = get_turf(src)
	if(origin)
		for(var/mob/living/victim in range(1, origin))
			if(victim.stat == DEAD)
				continue
			if(is_spore_protected_mob(victim))
				continue
			victim.adjustToxLoss(8)
			if(iscarbon(victim))
				var/mob/living/carbon/carbon_victim = victim
				carbon_victim.reagents?.add_reagent(/datum/reagent/mycelial_spore_haze, 4)
				carbon_victim.set_eye_blur_if_lower(4 SECONDS)
				carbon_victim.emote("cough")
	addtimer(CALLBACK(src, PROC_REF(recharge_pod)), 3 MINUTES, TIMER_UNIQUE | TIMER_OVERRIDE)

/obj/structure/flora/mycelial/blister_pod/proc/recharge_pod()
	if(QDELETED(src))
		return
	burst = FALSE
	swelling = FALSE
	harvested = FALSE
	icon_state = initial(icon_state)
	set_light(initial(light_range), initial(light_power), initial(light_color))
	refresh_flora_visuals()

// =============================================================================
// 3. SNAP-PITCHER (brief step-in snare + sharp slice -> Digestive Ichor)
// =============================================================================

/obj/structure/flora/mycelial/snap_pitcher
	name = "snap-pitcher"
	desc = "A ribbed carnivorous pitcher plant brimming with glistening green fluid."
	icon_state = "snap_pitcher"
	harvested_icon_state = "snap_pitcher_sliced"
	harvest_verb = "slice"
	harvest_verb_suffix = "s"
	harvested_name = "sliced snap-pitcher"
	harvested_desc = "A split pitcher stalk oozing the last drops of digestive enzyme."
	product_types = list(/obj/item/reagent_containers/cup/mycelial_ichor_gland = 1)
	harvest_amount_low = 1
	harvest_amount_high = 1
	harvest_message_med = "You slice a plump digestive ichor gland free of the pitcher."
	emissive_alpha = 85
	var/clamped = FALSE
	COOLDOWN_DECLARE(snap_cooldown)

/obj/structure/flora/mycelial/snap_pitcher/Initialize(mapload)
	. = ..()
	var/static/list/loc_connections = list(
		COMSIG_ATOM_ENTERED = PROC_REF(on_entered),
	)
	AddElement(/datum/element/connect_loc, loc_connections)

/obj/structure/flora/mycelial/snap_pitcher/proc/on_entered(datum/source, atom/movable/arrived)
	SIGNAL_HANDLER
	if(!isliving(arrived) || harvested || clamped || !COOLDOWN_FINISHED(src, snap_cooldown))
		return
	var/mob/living/victim = arrived
	if(victim.stat == DEAD || victim.movement_type & FLYING)
		return
	clamped = TRUE
	COOLDOWN_START(src, snap_cooldown, 25 SECONDS)
	icon_state = "snap_pitcher_shut"
	refresh_flora_visuals()
	playsound(src, 'voidcrew/sound/mycelial_abyss/pitcher_snap.ogg', 70, TRUE)
	victim.Immobilize(3 SECONDS)
	victim.adjustBruteLoss(6)
	victim.adjustToxLoss(4)
	victim.visible_message(
		span_danger("[src] snaps shut around [victim]'s leg!"),
		span_userdanger("[src] clamps shut on your leg with stinging sap!"),
	)
	addtimer(CALLBACK(src, PROC_REF(release_claws)), 4 SECONDS, TIMER_UNIQUE | TIMER_OVERRIDE)

/obj/structure/flora/mycelial/snap_pitcher/proc/release_claws()
	if(QDELETED(src))
		return
	clamped = FALSE
	if(!harvested)
		icon_state = initial(icon_state)
		refresh_flora_visuals()

/obj/structure/flora/mycelial/snap_pitcher/after_harvest(mob/living/user)
	clamped = FALSE
	return ..()

// =============================================================================
// 4. GLOOM-LICHEN TUFT (shear -> Gloom-Lichen Fronds -> Spore-Filter Poultice)
// =============================================================================

/obj/structure/flora/mycelial/gloom_lichen_tuft
	name = "gloom-lichen tuft"
	desc = "A thick rosette of velvety emerald fronds damp with cavern mist."
	icon_state = "gloom_lichen_tuft"
	harvested_icon_state = "gloom_lichen_sheared"
	harvest_verb = "shear"
	harvest_verb_suffix = "s"
	harvested_name = "sheared gloom-lichen"
	harvested_desc = "Trimmed moss stubs slowly putting out new emerald shoots."
	product_types = list(/obj/item/stack/gloom_lichen_fronds = 1)
	harvest_amount_low = 2
	harvest_amount_high = 3
	harvest_message_med = "You shear a dense handful of gloom-lichen fronds."
	regrowth_time_low = 8 MINUTES
	regrowth_time_high = 12 MINUTES
	emissive_alpha = 95

// =============================================================================
// 5. TAP-ROOT (Z1 Vein Hub -> Rippling Light Wave + Finite Wild Heart-Mycelium)
// =============================================================================

/obj/effect/temp_visual/mycelial_vein_wave
	name = "bioluminescent wave"
	icon = 'voidcrew/icons/turf/mycelial_abyss/vein_wave.dmi'
	icon_state = "vein_wave"
	plane = FLOOR_PLANE
	layer = ABOVE_OPEN_TURF_LAYER
	duration = 0.7 SECONDS
	light_range = 3
	light_power = 1.05
	light_color = "#F4A4FF"

/obj/effect/temp_visual/mycelial_vein_wave/Initialize(mapload)
	. = ..()
	add_overlay(emissive_appearance(icon, icon_state, offset_spokesman = src, alpha = 220, effect_type = EMISSIVE_NO_BLOOM))

/obj/structure/flora/mycelial/tap_root
	name = "abyssal tap-root"
	desc = "A braided knot of pulsing violet roots anchored over a luminous vein junction."
	icon_state = "tap_root"
	harvested_icon_state = "tap_root_depleted"
	harvest_verb = "excise"
	harvest_verb_suffix = "s"
	harvest_time = 5 SECONDS
	harvested_name = "tapped root hub"
	harvested_desc = "A hollowed obsidian root knot still faintly thrumming along the veins."
	product_types = list(/obj/item/stack/heart_mycelium = 1)
	harvest_amount_low = 1
	harvest_amount_high = 2
	harvest_message_med = "You carve a glowing heart-mycelium cluster free from the tap-root."
	// Finite per planet: never regrows so expeditions cannot AFK-farm trade stock.
	regrowth_time_low = 0
	regrowth_time_high = 0
	max_integrity = 200
	light_range = 3
	light_power = 0.9
	light_color = "#E882FF"
	emissive_alpha = 180
	var/pulsing = FALSE
	COOLDOWN_DECLARE(wave_cooldown)

/obj/structure/flora/mycelial/tap_root/can_harvest(mob/user, obj/item/harvesting_item)
	if(flags_1 & HOLOGRAM_1)
		return FALSE
	if(harvested || !harvestable)
		return null
	if(harvesting_item && (harvesting_item.get_sharpness() || harvesting_item.tool_behaviour == TOOL_MINING))
		return TRUE
	return FALSE

/obj/structure/flora/mycelial/tap_root/attack_hand(mob/living/user, list/modifiers)
	. = ..()
	if(.)
		return
	trigger_light_wave(user)

/// Sends a rippling bioluminescent Light Wave along connected Z1 mycelial veins (capped at 22 hops / 80 tiles).
/obj/structure/flora/mycelial/tap_root/proc/trigger_light_wave(mob/living/user)
	if(!COOLDOWN_FINISHED(src, wave_cooldown))
		if(user)
			balloon_alert(user, "veins still settling")
		return FALSE
	var/turf/origin = get_turf(src)
	if(!origin)
		return FALSE

	COOLDOWN_START(src, wave_cooldown, 20 SECONDS)
	pulsing = TRUE
	if(!harvested)
		icon_state = "tap_root_active"
		refresh_flora_visuals()
	set_light(5, 1.35, "#FFB8FF")
	playsound(src, 'voidcrew/sound/mycelial_abyss/mycelial_pulse.ogg', 75, TRUE)
	visible_message(span_notice("A golden pulse surges outward from [src] along the glowing veins."))

	// BFS along adjacent /obj/effect/overlay/mycelial_vein turfs grouped by hop depth
	var/list/visited = list(origin = TRUE)
	var/list/frontier = list(origin)
	var/total_lit = 0
	for(var/hop in 1 to 22)
		var/list/next_frontier = list()
		for(var/turf/cur as anything in frontier)
			for(var/dir in GLOB.cardinals)
				var/turf/step_t = get_step(cur, dir)
				if(!step_t || visited[step_t])
					continue
				if(locate(/obj/effect/overlay/mycelial_vein) in step_t)
					visited[step_t] = TRUE
					next_frontier += step_t
					total_lit++
					if(total_lit >= 80)
						break
			if(total_lit >= 80)
				break
		if(!length(next_frontier))
			break
		addtimer(CALLBACK(src, PROC_REF(spawn_wave_ring), next_frontier), hop * 1.5 DECISECONDS)
		frontier = next_frontier
		if(total_lit >= 80)
			break

	addtimer(CALLBACK(src, PROC_REF(finish_pulse)), 3.5 SECONDS, TIMER_UNIQUE | TIMER_OVERRIDE)
	return TRUE

/obj/structure/flora/mycelial/tap_root/proc/spawn_wave_ring(list/turf/ring)
	for(var/turf/vein_turf as anything in ring)
		if(vein_turf)
			new /obj/effect/temp_visual/mycelial_vein_wave(vein_turf)

/obj/structure/flora/mycelial/tap_root/proc/finish_pulse()
	if(QDELETED(src))
		return
	pulsing = FALSE
	icon_state = harvested ? harvested_icon_state : initial(icon_state)
	set_light(harvested ? 2 : initial(light_range), harvested ? 0.5 : initial(light_power), initial(light_color))
	refresh_flora_visuals()

/obj/structure/flora/mycelial/tap_root/after_harvest(mob/living/user)
	. = ..()
	// Keep faint residual glow & allow ongoing Light Wave pulses for navigation even after harvesting!
	set_light(2, 0.5, initial(light_color))

/// Shared helper: returns TRUE if a living mob is protected against airborne mycelial spores.
/proc/is_spore_protected_mob(mob/living/target)
	if(!target)
		return TRUE
	if(HAS_TRAIT(target, TRAIT_SPORE_SQUALL_IMMUNE) || HAS_TRAIT(target, TRAIT_NOBREATH))
		return TRUE
	if(!(target.mob_biotypes & MOB_ORGANIC))
		return TRUE
	if(iscarbon(target))
		var/mob/living/carbon/carbon_target = target
		if(carbon_target.internal)
			return TRUE
		if(carbon_target.is_mouth_covered(ITEM_SLOT_MASK | ITEM_SLOT_HEAD))
			return TRUE
	return FALSE
