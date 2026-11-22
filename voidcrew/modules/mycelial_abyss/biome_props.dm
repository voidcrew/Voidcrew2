// =============================================================================
// MYCELIAL ABYSS — BIOME FLORA, Z2 BIOLUMINESCENCE, DECALS & AMBIENT SPORES
// =============================================================================

/obj/structure/flora/mycelial_decor
	name = "fungal undergrowth"
	desc = "Damp alien growth clinging to the mossy floor."
	icon = 'voidcrew/icons/obj/mycelial_abyss/biome_props.dmi'
	density = FALSE
	anchored = TRUE
	can_uproot = FALSE
	harvestable = FALSE
	max_integrity = 40
	var/emissive_alpha = 0

/obj/structure/flora/mycelial_decor/Initialize(mapload)
	. = ..()
	if(emissive_alpha > 0)
		add_overlay(emissive_appearance(icon, icon_state, offset_spokesman = src, alpha = emissive_alpha, effect_type = EMISSIVE_NO_BLOOM))

// --- Z3 CANOPY FOREST, AMBER MEADOW & HIGHLAND PROPS ---

/obj/structure/flora/mycelial_decor/spore_ferns
	name = "spore ferns"
	desc = "Arching teal fronds tipped with tiny luminous spores."
	icon_state = "spore_ferns_1"
	emissive_alpha = 55

/obj/structure/flora/mycelial_decor/spore_ferns/Initialize(mapload)
	icon_state = pick("spore_ferns_1", "spore_ferns_2")
	return ..()

/obj/structure/flora/mycelial_decor/toadstool_ring
	name = "toadstool ring"
	desc = "A tight cluster of spotted violet and teal caps."
	icon_state = "toadstool_ring"
	emissive_alpha = 70

/obj/structure/flora/mycelial_decor/amber_reeds
	name = "amber spore-reeds"
	desc = "Tall ochre stalks nodding with warm golden pollen heads."
	icon_state = "amber_reeds"
	emissive_alpha = 85

/obj/structure/flora/mycelial_decor/dew_caps
	name = "golden dew-caps"
	desc = "Plump warm-amber mushrooms glistening with canopy mist."
	icon_state = "dew_cap_cluster"
	emissive_alpha = 95
	light_range = 2
	light_power = 0.55
	light_color = "#FFD072"

/obj/structure/flora/mycelial_decor/mossy_boulder
	name = "mossy slate boulder"
	desc = "A weathered chunk of highland stone cushioned in thick moss."
	icon_state = "mossy_boulder"
	density = TRUE
	max_integrity = 140
	emissive_alpha = 40

/obj/structure/flora/mycelial_decor/fallen_log
	name = "fallen fungal log"
	desc = "The hollowed pale stem of an ancient mushroom lined with glowing shelf caps."
	icon_state = "fallen_fungal_log"
	density = FALSE
	max_integrity = 100
	emissive_alpha = 65

// --- Z2 ROOT TERRACES BIOLUMINESCENT CLUSTERS & FEN DECALS ---

/obj/structure/flora/mycelial_decor/cyan_glowshrooms
	name = "cyan glowshrooms"
	desc = "A bright cluster of turquoise caps washing the terrace in cool light."
	icon_state = "cyan_glowshrooms"
	emissive_alpha = 155
	light_range = 4
	light_power = 0.95
	light_color = "#54ECE4"

/obj/structure/flora/mycelial_decor/amber_lantern_caps
	name = "amber lantern-caps"
	desc = "Warm golden mushrooms that glow like oil lamps in the damp gloom."
	icon_state = "amber_lantern_caps"
	emissive_alpha = 160
	light_range = 4
	light_power = 0.95
	light_color = "#FFB858"

/obj/structure/flora/mycelial_decor/crystal_spire
	name = "mycelial quartz spire"
	desc = "Jagged mineral crystals fused with luminous turquoise filaments."
	icon_state = "crystal_spire"
	density = TRUE
	max_integrity = 160
	emissive_alpha = 155
	light_range = 4
	light_power = 0.95
	light_color = "#96C4FF"

/obj/structure/flora/mycelial_decor/glow_vine_mound
	name = "luminous root-mound"
	desc = "Twisted surface roots studded with bright emerald spore-bulbs."
	icon_state = "glow_vine_mound"
	emissive_alpha = 145
	light_range = 3
	light_power = 0.85
	light_color = "#66F0B4"

/obj/structure/flora/mycelial_decor/spore_puddle
	name = "luminous spore puddle"
	desc = "A shallow sheen of mineral water collecting in the damp humus."
	icon_state = "spore_puddle"
	layer = ABOVE_OPEN_TURF_LAYER
	plane = FLOOR_PLANE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	emissive_alpha = 90

/obj/structure/flora/mycelial_decor/root_gnarl
	name = "gnarled roots"
	desc = "Heavy surface roots knotting up through the soil."
	icon_state = "root_gnarl"
	layer = ABOVE_OPEN_TURF_LAYER
	plane = FLOOR_PLANE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT

// --- Z1 MYCELIAL ABYSS BIOLUMINESCENCE & STONE DECALS ---

/obj/structure/flora/mycelial_decor/violet_coral
	name = "abyssal coral-shroom"
	desc = "Branching magenta-violet fungal stalks tipped with bright spore beads."
	icon_state = "violet_coral_shroom"
	emissive_alpha = 155
	light_range = 3
	light_power = 0.9
	light_color = "#D87CFF"

/obj/structure/flora/mycelial_decor/obsidian_geode
	name = "glowing obsidian geode"
	desc = "Split dark volcanic rock exposing a bright cyan-crystal hollow."
	icon_state = "obsidian_geode"
	density = TRUE
	max_integrity = 160
	emissive_alpha = 145
	light_range = 3
	light_power = 0.85
	light_color = "#7CECE0"

/obj/structure/flora/mycelial_decor/abyss_rubble
	name = "obsidian rubble"
	desc = "Scattered volcanic shards dusted with violet spores."
	icon_state = "abyss_rubble"
	layer = ABOVE_OPEN_TURF_LAYER
	plane = FLOOR_PLANE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	emissive_alpha = 60

/obj/structure/flora/mycelial_decor/sanctum_ruin_tiles
	name = "broken sanctum ashlar"
	desc = "Cracked gold-inlaid stone slabs half-buried in the cavern floor."
	icon_state = "sanctum_ruin_tiles"
	layer = ABOVE_OPEN_TURF_LAYER
	plane = FLOOR_PLANE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT

// =============================================================================
// AMBIENT FLOATING BIOMES SPORE MOTES (Pure client-side 8f DMI drift, zero CPU)
// =============================================================================

/obj/effect/overlay/mycelial_ambient_spores
	name = "drifting spores"
	icon = 'voidcrew/icons/effects/mycelial_abyss/ambient_spores.dmi'
	icon_state = "spores_teal"
	anchored = TRUE
	mouse_opacity = MOUSE_OPACITY_TRANSPARENT
	plane = ABOVE_GAME_PLANE
	layer = ABOVE_ALL_MOB_LAYER
	alpha = 185

/obj/effect/overlay/mycelial_ambient_spores/Initialize(mapload)
	. = ..()
	add_overlay(emissive_appearance(icon, icon_state, offset_spokesman = src, alpha = 150, effect_type = EMISSIVE_NO_BLOOM))

/obj/effect/overlay/mycelial_ambient_spores/teal
	icon_state = "spores_teal"

/obj/effect/overlay/mycelial_ambient_spores/gold
	icon_state = "spores_gold"

/obj/effect/overlay/mycelial_ambient_spores/violet
	icon_state = "spores_violet"
