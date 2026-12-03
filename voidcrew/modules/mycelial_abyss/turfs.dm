// =============================================================================
// SHARED OPENSPACE & BIOLUMINESCENT SPORE WATER
// =============================================================================

/// Breathable multi-z openspace carrying the exact Mycelial Abyss shared gas mix.
/turf/open/openspace/mycelial
	name = "fungal chasm"
	desc = "A sheer drop into the glowing depths below."
	baseturfs = /turf/open/openspace/mycelial
	initial_gas_mix = MYCELIAL_ABYSS_ATMOS
	planetary_atmos = TRUE

/// Calm 64x64-periodic glowing turquoise spore water with safe waterfall splash landings.
/turf/open/water/mycelial
	name = "spore water"
	desc = "Cool, luminous water carrying drifts of pale bioluminescent silt."
	icon = 'voidcrew/icons/turf/mycelial_abyss/spore_water.dmi'
	icon_state = "spore_water"
	base_icon_state = "spore_water"
	layer = LOWER_FLOOR_LAYER
	baseturfs = /turf/open/water/mycelial
	initial_gas_mix = MYCELIAL_ABYSS_ATMOS
	planetary_atmos = TRUE
	immerse_overlay_color = "#3898A8"
	immerse_overlay_alpha = 165
	immerse_overlay = "immerse"
	light_range = 2
	light_power = 0.4
	light_color = "#4ED8E0"

/turf/open/water/mycelial/Initialize(mapload)
	. = ..()
	// Register one canonical immerse element BEFORE switching to 2x2 quadrant icon_states
	// (mirrors /turf/open/water/hot_spring so walking across quadrants never leaks vis_contents overlays!).
	if(!immerse_added)
		AddElement(/datum/element/immerse, icon, "spore_water", immerse_overlay, immerse_overlay_color, alpha = immerse_overlay_alpha)
		immerse_added = TRUE
	// 2x2 tile quadrant periodicity eliminates visible 32x32 caustic grid repetition.
	icon_state = "spore_water_[x % 2]_[y % 2]"

/turf/open/water/mycelial/make_immersed(atom/movable/triggering_atom)
	if(immerse_added || is_type_in_typecache(triggering_atom, GLOB.immerse_ignored_movable))
		return FALSE
	AddElement(/datum/element/immerse, icon, "spore_water", immerse_overlay, immerse_overlay_color, alpha = immerse_overlay_alpha)
	immerse_added = TRUE
	return TRUE

/turf/open/water/mycelial/Exited(atom/movable/gone, direction)
	. = ..()
	// Extra safety net for z-level falls or rapid transitions off spore water onto dry land
	if(QDELETED(gone) || istype(gone.loc, /turf/open/water))
		return
	for(var/atom/movable/immerse_overlay/stale in gone.vis_contents)
		gone.vis_contents -= stale
		if(HAS_TRAIT(gone, TRAIT_UNIQUE_IMMERSE) && !QDELETED(stale))
			qdel(stale)

/// Plunging one z-level down a waterfall into spore water breaks the fall cleanly.
/turf/open/water/mycelial/intercept_zImpact(list/falling_movables, levels = 1)
	. = ..()
	if(levels > 1)
		return
	for(var/atom/movable/fallen as anything in falling_movables)
		if(isliving(fallen))
			var/mob/living/swimmer = fallen
			to_chat(swimmer, span_notice("You splash safely into [src]."))
			playsound(src, 'sound/effects/splash.ogg', 60, TRUE)
	. |= FALL_INTERCEPTED | FALL_NO_MESSAGE | FALL_RETAIN_PULL

// =============================================================================
// BASE 50x50 OVERHANGING SMOOTH TURF (Matches /tg/ /turf/open/misc/grass)
// =============================================================================

/turf/open/misc/mycelial
	name = "fungal soil"
	desc = "Damp dark earth bound together by pale rootlets."
	icon = 'voidcrew/icons/turf/mycelial_abyss/canopy_loam.dmi'
	icon_state = "canopy_loam"
	base_icon_state = "canopy_loam"
	baseturfs = /turf/open/openspace/mycelial
	initial_gas_mix = MYCELIAL_ABYSS_ATMOS
	planetary_atmos = TRUE
	bullet_bounce_sound = null
	footstep = FOOTSTEP_GRASS
	barefootstep = FOOTSTEP_GRASS
	clawfootstep = FOOTSTEP_GRASS
	heavyfootstep = FOOTSTEP_GENERIC_HEAVY
	smoothing_flags = SMOOTH_BITMASK | SMOOTH_BORDER
	layer = MID_TURF_LAYER
	rust_resistance = RUST_RESISTANCE_ORGANIC
	turf_flags = NO_RUST
	var/smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/canopy_loam.dmi'

/turf/open/misc/mycelial/Initialize(mapload)
	. = ..()
	if(smoothing_flags && GLOB.rd_baked_appearance_target != src)
		var/matrix/translation = new
		translation.Translate(LARGE_TURF_SMOOTHING_X_OFFSET, LARGE_TURF_SMOOTHING_Y_OFFSET)
		transform = translation
		icon = smooth_icon

/turf/open/misc/mycelial/get_smooth_underlay_icon(mutable_appearance/underlay_appearance, turf/asking_turf, adjacency_dir)
	. = ..()
	if(!. || !smoothing_flags)
		return
	underlay_appearance.transform = transform

// =============================================================================
// Z3 CANOPY SHELF TURFS
// =============================================================================

/turf/open/misc/mycelial/canopy_loam
	name = "canopy loam"
	desc = "Rich highland loam woven with surface mycelium."
	icon = 'voidcrew/icons/turf/mycelial_abyss/canopy_loam.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/canopy_loam.dmi'
	icon_state = "canopy_loam"
	base_icon_state = "canopy_loam"
	baseturfs = /turf/open/openspace/mycelial
	layer = CULT_OVERLAY_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_LOAM
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_LOAM + SMOOTH_GROUP_MYCELIAL_STONE + SMOOTH_GROUP_MYCELIAL_MOSS + SMOOTH_GROUP_MYCELIAL_AMBER_MEADOW

/turf/open/misc/mycelial/canopy_stone
	name = "plateau stone"
	desc = "Weathered highland slate worn flat enough for landing gear."
	icon = 'voidcrew/icons/turf/mycelial_abyss/canopy_stone.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/canopy_stone.dmi'
	icon_state = "canopy_stone"
	base_icon_state = "canopy_stone"
	baseturfs = /turf/open/misc/mycelial/canopy_loam
	footstep = FOOTSTEP_SAND
	barefootstep = FOOTSTEP_SAND
	clawfootstep = FOOTSTEP_SAND
	layer = MID_TURF_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_STONE
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_STONE + SMOOTH_GROUP_MYCELIAL_MOSS + SMOOTH_GROUP_MYCELIAL_AMBER_MEADOW

/turf/open/misc/mycelial/canopy_moss
	name = "canopy moss"
	desc = "Thick emerald moss damp with mist from the canopy."
	icon = 'voidcrew/icons/turf/mycelial_abyss/canopy_moss.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/canopy_moss.dmi'
	icon_state = "canopy_moss"
	base_icon_state = "canopy_moss"
	baseturfs = /turf/open/misc/mycelial/canopy_loam
	layer = HIGH_TURF_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_MOSS
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_MOSS

/turf/open/misc/mycelial/amber_meadow
	name = "amber spore-meadow"
	desc = "Warm golden-ochre moss dusted with drifting canopy pollen."
	icon = 'voidcrew/icons/turf/mycelial_abyss/amber_meadow.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/amber_meadow.dmi'
	icon_state = "amber_meadow"
	base_icon_state = "amber_meadow"
	baseturfs = /turf/open/misc/mycelial/canopy_loam
	layer = HIGH_TURF_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_AMBER_MEADOW
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_AMBER_MEADOW

// =============================================================================
// Z2 ROOT TERRACES TURFS & AUTOMATIC DIRT-OVER-BRIDGE LAYERING
// =============================================================================

/turf/open/misc/mycelial/humus_loam
	name = "root humus"
	desc = "Dark umber compost packed tight between ancient roots."
	icon = 'voidcrew/icons/turf/mycelial_abyss/humus_loam.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/humus_loam.dmi'
	icon_state = "humus_loam"
	base_icon_state = "humus_loam"
	baseturfs = /turf/open/openspace/mycelial
	layer = MID_TURF_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_HUMUS
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_HUMUS + SMOOTH_GROUP_MYCELIAL_LICHEN + SMOOTH_GROUP_MYCELIAL_CRYSTAL_TERRACE

/turf/open/misc/mycelial/crystal_terrace
	name = "crystalline terrace slate"
	desc = "Cool terraced stone veined with glowing cyan and lavender mineral seams."
	icon = 'voidcrew/icons/turf/mycelial_abyss/crystal_terrace.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/crystal_terrace.dmi'
	icon_state = "crystal_terrace"
	base_icon_state = "crystal_terrace"
	baseturfs = /turf/open/openspace/mycelial
	footstep = FOOTSTEP_SAND
	barefootstep = FOOTSTEP_SAND
	clawfootstep = FOOTSTEP_SAND
	layer = MID_TURF_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_CRYSTAL_TERRACE
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_LICHEN + SMOOTH_GROUP_MYCELIAL_CRYSTAL_TERRACE

/turf/open/misc/mycelial/gloom_lichen
	name = "gloom lichen"
	desc = "Velvety olive-emerald lichen thriving in the damp shade."
	icon = 'voidcrew/icons/turf/mycelial_abyss/gloom_lichen.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/gloom_lichen.dmi'
	icon_state = "gloom_lichen"
	base_icon_state = "gloom_lichen"
	baseturfs = /turf/open/misc/mycelial/humus_loam
	layer = HIGH_TURF_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_LICHEN
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_LICHEN

/// Pale cross-planked fungal-wood bridge sitting strictly BELOW humus_loam (MID_TURF_LAYER)
/// and gloom_lichen (HIGH_TURF_LAYER) so overhanging soil and moss naturally lap over both ends.
/turf/open/misc/mycelial/root_bridge
	name = "root bridge"
	desc = "Pale cross-lashed fungal timber spanning a gap."
	icon = 'voidcrew/icons/turf/mycelial_abyss/root_bridge.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/root_bridge.dmi'
	icon_state = "root_bridge"
	base_icon_state = "root_bridge"
	footstep = FOOTSTEP_WOOD
	barefootstep = FOOTSTEP_WOOD_BAREFOOT
	clawfootstep = FOOTSTEP_WOOD_CLAW
	heavyfootstep = FOOTSTEP_GENERIC_HEAVY
	smoothing_flags = SMOOTH_BITMASK
	layer = TURF_PLATING_DECAL_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_BRIDGE
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_HUMUS + SMOOTH_GROUP_MYCELIAL_LICHEN + SMOOTH_GROUP_MYCELIAL_BRIDGE + SMOOTH_GROUP_MYCELIAL_CRYSTAL_TERRACE

/// River-crossing root bridge with live flowing spore water visible underneath the planks.
/turf/open/misc/mycelial/root_bridge/water
	baseturfs = /turf/open/water/mycelial

/turf/open/misc/mycelial/root_bridge/water/Initialize(mapload)
	. = ..()
	var/mutable_appearance/water_under = mutable_appearance(
		'voidcrew/icons/turf/mycelial_abyss/spore_water.dmi',
		"spore_water_[x % 2]_[y % 2]",
		layer = LOWER_FLOOR_LAYER,
		offset_spokesman = src,
		plane = FLOOR_PLANE,
		appearance_flags = RESET_TRANSFORM,
	)
	underlays += water_under

/// Chasm-spanning root bridge showing the glowing Z1 abyss directly beneath the planks.
/turf/open/misc/mycelial/root_bridge/chasm
	baseturfs = /turf/open/openspace/mycelial

/turf/open/misc/mycelial/root_bridge/chasm/Initialize(mapload)
	. = ..()
	return INITIALIZE_HINT_LATELOAD

/turf/open/misc/mycelial/root_bridge/chasm/LateInitialize()
	ADD_TURF_TRANSPARENCY(src, INNATE_TRAIT)

// =============================================================================
// Z1 MYCELIAL ABYSS TURFS
// =============================================================================

/turf/open/misc/mycelial/abyss_basalt
	name = "abyssal basalt"
	desc = "Cold dark volcanic bedrock veined with dormant spores."
	icon = 'voidcrew/icons/turf/mycelial_abyss/abyss_basalt.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/abyss_basalt.dmi'
	icon_state = "abyss_basalt"
	base_icon_state = "abyss_basalt"
	baseturfs = /turf/open/misc/mycelial/abyss_basalt
	footstep = FOOTSTEP_SAND
	barefootstep = FOOTSTEP_SAND
	clawfootstep = FOOTSTEP_SAND
	layer = CULT_OVERLAY_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_BASALT
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_BASALT + SMOOTH_GROUP_MYCELIAL_SANCTUM + SMOOTH_GROUP_MYCELIAL_CARPET

/turf/open/misc/mycelial/sanctum_floor
	name = "gilded obsidian ashlar"
	desc = "Dark carved slabs inlaid with warm amber-gold filigree."
	icon = 'voidcrew/icons/turf/mycelial_abyss/sanctum_floor.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/sanctum_floor.dmi'
	icon_state = "sanctum_floor"
	base_icon_state = "sanctum_floor"
	baseturfs = /turf/open/misc/mycelial/abyss_basalt
	footstep = FOOTSTEP_FLOOR
	barefootstep = FOOTSTEP_HARD_BAREFOOT
	clawfootstep = FOOTSTEP_HARD_CLAW
	layer = MID_TURF_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_SANCTUM
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_SANCTUM

/turf/open/misc/mycelial/spore_carpet
	name = "spore carpet"
	desc = "Plush plum-violet mycelium speckled with coral spore pins."
	icon = 'voidcrew/icons/turf/mycelial_abyss/spore_carpet.dmi'
	smooth_icon = 'voidcrew/icons/turf/mycelial_abyss/spore_carpet.dmi'
	icon_state = "spore_carpet"
	base_icon_state = "spore_carpet"
	baseturfs = /turf/open/misc/mycelial/abyss_basalt
	layer = HIGH_TURF_LAYER
	smoothing_groups = SMOOTH_GROUP_TURF_OPEN + SMOOTH_GROUP_MYCELIAL_CARPET
	canSmoothWith = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MYCELIAL_CARPET

// =============================================================================
// 3/4 NATURAL CAVERN & TERRACE WALLS (32x32 mineable mineral subtypes)
// =============================================================================

/turf/closed/mineral/mycelial
	name = "root-bound rock"
	desc = "Dense stone bound tightly in petrified fungal roots."
	icon = 'voidcrew/icons/turf/mycelial_abyss/terrace_wall.dmi'
	icon_state = "terrace_wall"
	base_icon_state = "terrace_wall"
	plane = WALL_PLANE
	layer = CLOSED_TURF_LAYER
	transform = matrix()
	initial_gas_mix = MYCELIAL_ABYSS_ATMOS
	temperature = 288.15
	baseturfs = /turf/open/misc/mycelial/humus_loam
	turf_type = /turf/open/misc/mycelial/humus_loam
	smoothing_flags = SMOOTH_BITMASK | SMOOTH_BORDER
	smoothing_groups = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MINERAL_WALLS + SMOOTH_GROUP_MYCELIAL_TERRACE_WALL
	canSmoothWith = SMOOTH_GROUP_MINERAL_WALLS + SMOOTH_GROUP_MYCELIAL_TERRACE_WALL

// Skip /turf/closed/mineral's 40x40 GAME_PLANE overlay hack since our walls are native 32x32 WALL_PLANE.
/turf/closed/mineral/mycelial/Initialize(mapload)
	. = ..()
	if(GLOB.rd_baked_appearance_target != src)
		overlays.Cut()

/turf/closed/mineral/mycelial/rd_add_wall_overlay()
	if(GLOB.rd_baked_appearance_target != src)
		return ..()

/turf/closed/mineral/mycelial/terrace
	name = "terrace cliff rock"
	desc = "Gnarled bark and basalt forming the underside of the canopy."
	icon = 'voidcrew/icons/turf/mycelial_abyss/terrace_wall.dmi'
	icon_state = "terrace_wall"
	base_icon_state = "terrace_wall"
	baseturfs = /turf/open/misc/mycelial/humus_loam
	turf_type = /turf/open/misc/mycelial/humus_loam

/turf/closed/mineral/mycelial/abyss
	name = "abyssal obsidian"
	desc = "Faceted dark volcanic stone cold to the touch."
	icon = 'voidcrew/icons/turf/mycelial_abyss/abyss_wall.dmi'
	icon_state = "abyss_wall"
	base_icon_state = "abyss_wall"
	baseturfs = /turf/open/misc/mycelial/abyss_basalt
	turf_type = /turf/open/misc/mycelial/abyss_basalt
	smoothing_groups = SMOOTH_GROUP_CLOSED_TURFS + SMOOTH_GROUP_MINERAL_WALLS + SMOOTH_GROUP_MYCELIAL_ABYSS_WALL
	canSmoothWith = SMOOTH_GROUP_MINERAL_WALLS + SMOOTH_GROUP_MYCELIAL_ABYSS_WALL

/turf/closed/mineral/mycelial/abyss/amethyst
	name = "amethyst-veined obsidian"
	icon = 'voidcrew/icons/turf/mycelial_abyss/abyss_wall_amethyst.dmi'
	icon_state = "abyss_wall_amethyst"
	base_icon_state = "abyss_wall_amethyst"
	mineralType = /obj/item/stack/ore/plasma
	mineralAmt = 3
	light_range = 2
	light_power = 0.65
	light_color = "#C878FF"

/turf/closed/mineral/mycelial/abyss/amber
	name = "heart-veined obsidian"
	icon = 'voidcrew/icons/turf/mycelial_abyss/abyss_wall_amber.dmi'
	icon_state = "abyss_wall_amber"
	base_icon_state = "abyss_wall_amber"
	mineralType = /obj/item/stack/ore/gold
	mineralAmt = 3
	light_range = 2
	light_power = 0.75
	light_color = "#FFB85C"

/turf/closed/mineral/mycelial/abyss/fungi
	name = "shelf-fungus obsidian"
	icon = 'voidcrew/icons/turf/mycelial_abyss/abyss_wall_fungi.dmi'
	icon_state = "abyss_wall_fungi"
	base_icon_state = "abyss_wall_fungi"
	mineralType = /obj/item/stack/ore/silver
	mineralAmt = 2
	light_range = 2
	light_power = 0.65
	light_color = "#68E8A8"

// =============================================================================
// VISUAL FEATURE OVERLAYS (Waterfalls + Audio + Silhouettes, Cliffs, Veins)
// =============================================================================

/// Spatial rushing waterfall soundloop anchored on waterfall plunge pools.
/datum/looping_sound/mycelial_waterfall
	mid_sounds = list('voidcrew/sound/mycelial_abyss/waterfall_loop.ogg')
	mid_length = 4 SECONDS
	volume = 36
	extra_range = 7
	falloff_exponent = 3
	falloff_distance = 2
	vary = TRUE

/// Real-time translucent dark-teal silhouette drawn over an opaque waterfall sheet
/// whenever a living mob steps behind the falling water.
/obj/effect/abstract/waterfall_silhouette
	name = ""
	anchored = TRUE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	plane = GAME_PLANE
	layer = ABOVE_ALL_MOB_LAYER + 0.1
	appearance_flags = KEEP_TOGETHER | RESET_COLOR | RESET_ALPHA
	color = list(
		0, 0, 0, 0,
		0, 0, 0, 0,
		0, 0, 0, 0,
		0, 0, 0, 0.50,
		0.05, 0.22, 0.30, 0,
	)

/obj/effect/overlay/mycelial_waterfall
	name = "waterfall"
	desc = "Luminous water pouring down into the chasm."
	icon = 'voidcrew/icons/turf/mycelial_abyss/waterfall.dmi'
	icon_state = "waterfall_curtain-single"
	anchored = TRUE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	// Unified GAME_PLANE above mobs keeps wall_entry + curtain + plunge on one render plate
	// with zero AO drop-shadow cut AND puts walking characters behind the opaque falling water.
	plane = GAME_PLANE
	layer = ABOVE_ALL_MOB_LAYER
	/// Soft no-bloom bioluminescent emissive alpha calibrated to match Z3 -> Z2 -> Z1 luminance smoothly.
	var/emissive_alpha = 148
	/// Tracks active mob -> /obj/effect/abstract/waterfall_silhouette mirrors when standing behind us.
	var/list/silhouettes

/obj/effect/overlay/mycelial_waterfall/Destroy()
	clear_all_silhouettes()
	return ..()

/obj/effect/overlay/mycelial_waterfall/proc/set_waterfall_state(new_state)
	icon_state = new_state
	overlays.Cut()
	if(emissive_alpha > 0)
		add_overlay(emissive_appearance(
			icon,
			icon_state,
			offset_spokesman = src,
			alpha = emissive_alpha,
			effect_type = EMISSIVE_NO_BLOOM,
		))

/obj/effect/overlay/mycelial_waterfall/proc/enable_silhouettes()
	var/static/list/loc_connections = list(
		COMSIG_ATOM_ENTERED = PROC_REF(on_mob_entered),
		COMSIG_ATOM_EXITED = PROC_REF(on_mob_exited),
	)
	AddElement(/datum/element/connect_loc, loc_connections)
	for(var/mob/living/standing in loc)
		attach_silhouette(standing)

/obj/effect/overlay/mycelial_waterfall/proc/on_mob_entered(datum/source, atom/movable/arrived)
	SIGNAL_HANDLER
	if(isliving(arrived))
		attach_silhouette(arrived)

/obj/effect/overlay/mycelial_waterfall/proc/on_mob_exited(datum/source, atom/movable/gone)
	SIGNAL_HANDLER
	if(isliving(gone))
		detach_silhouette(gone)

/obj/effect/overlay/mycelial_waterfall/proc/attach_silhouette(mob/living/target)
	if(QDELETED(target) || LAZYACCESS(silhouettes, target))
		return
	if(!target.render_target)
		target.render_target = ref(target)
	var/obj/effect/abstract/waterfall_silhouette/sil = new(loc)
	sil.render_source = target.render_target
	LAZYSET(silhouettes, target, sil)
	RegisterSignal(target, COMSIG_QDELETING, PROC_REF(on_target_qdel), override = TRUE)

/obj/effect/overlay/mycelial_waterfall/proc/on_target_qdel(mob/living/target)
	SIGNAL_HANDLER
	detach_silhouette(target)

/obj/effect/overlay/mycelial_waterfall/proc/detach_silhouette(mob/living/target)
	var/obj/effect/abstract/waterfall_silhouette/sil = LAZYACCESS(silhouettes, target)
	if(!sil)
		return
	LAZYREMOVE(silhouettes, target)
	UnregisterSignal(target, COMSIG_QDELETING)
	if(!QDELETED(sil))
		qdel(sil)

/obj/effect/overlay/mycelial_waterfall/proc/clear_all_silhouettes()
	if(!length(silhouettes))
		return
	for(var/mob/living/target as anything in silhouettes)
		detach_silhouette(target)

/obj/effect/overlay/mycelial_waterfall/lip
	name = "waterfall spillway"
	icon_state = "waterfall_lip-single"
	// Sits on FLOOR_PLANE below overhanging turf banks so moss/loam frame the spillway naturally.
	plane = FLOOR_PLANE
	layer = LOW_FLOOR_LAYER
	emissive_alpha = 165

/obj/effect/overlay/mycelial_waterfall/brink_mist
	name = "waterfall mist"
	icon_state = "waterfall_brink_mist-single"
	// Feathered curved crest spill-apron on upper openspace bridging Z3->Z2 cleanly.
	plane = FLOOR_PLANE
	layer = ABOVE_OPEN_TURF_LAYER
	emissive_alpha = 165

/obj/effect/overlay/mycelial_waterfall/wall_entry
	name = "waterfall spout"
	icon_state = "waterfall_wall_entry-single"
	emissive_alpha = 148

/obj/effect/overlay/mycelial_waterfall/curtain
	name = "falling water"
	icon_state = "waterfall_curtain-single"
	emissive_alpha = 148
	light_range = 3
	light_power = 0.85
	light_color = "#5CE4F5"

/obj/effect/overlay/mycelial_waterfall/curtain/Initialize(mapload)
	. = ..()
	enable_silhouettes()

/obj/effect/overlay/mycelial_waterfall/plunge
	name = "waterfall plunge"
	icon_state = "waterfall_plunge-single"
	emissive_alpha = 170
	light_range = 4
	light_power = 1.05
	light_color = "#7CF6FF"
	var/datum/looping_sound/mycelial_waterfall/soundloop

/obj/effect/overlay/mycelial_waterfall/plunge/Initialize(mapload)
	. = ..()
	enable_silhouettes()

/obj/effect/overlay/mycelial_waterfall/plunge/set_waterfall_state(new_state)
	. = ..()
	// Start one spatial audio emitter per waterfall cascade (on single/left plunge tile only)
	if(!soundloop && (findtext(new_state, "-left") || findtext(new_state, "-single")))
		soundloop = new(src, start_immediately = TRUE)

/obj/effect/overlay/mycelial_waterfall/plunge/Destroy()
	QDEL_NULL(soundloop)
	return ..()

/// 3/4 vertical chasm cliff wall overlay applied onto openspace tiles bordering dry land.
/obj/effect/overlay/mycelial_cliff
	name = "chasm cliff"
	icon = 'voidcrew/icons/turf/mycelial_abyss/chasm_cliffs.dmi'
	icon_state = "z3_cliff_n"
	anchored = TRUE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	plane = FLOOR_PLANE
	layer = ABOVE_OPEN_TURF_LAYER

/// Glowing 1-tile-wide branching Z1 mycelial vein filament overlay (47-state animated pulse).
/obj/effect/overlay/mycelial_vein
	name = "mycelial vein"
	desc = "A pulsing bioluminescent tendril embedded in the stone."
	icon = 'voidcrew/icons/turf/mycelial_abyss/mycelial_vein.dmi'
	icon_state = "mycelial_vein-0"
	anchored = TRUE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	plane = FLOOR_PLANE
	layer = CATWALK_LAYER
