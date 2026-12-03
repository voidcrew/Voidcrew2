/// Z3 Canopy Shelf — twilight bioluminescent highland plateau (ambient lit, open sky).
/area/overmap_encounter/planetoid/mycelial_canopy
	name = "\improper Mycelial Canopy Shelf"
	sound_environment = SOUND_ENVIRONMENT_FOREST
	ambientsounds = PLANET_MYCELIAL_CANOPY_AMBIENCE
	planet_type = /datum/planet/multiz/mycelial_abyss
	outdoors = TRUE
	static_lighting = FALSE
	ambient_lighting = TRUE
	base_lighting_color = "#6E98A8"
	base_lighting_alpha = 185

/// Z2 Root Terraces — shaded subterranean terraces beneath the canopy overhangs (static lit).
/area/overmap_encounter/planetoid/mycelial_terraces
	name = "\improper Root Terraces"
	sound_environment = SOUND_ENVIRONMENT_CAVE
	ambientsounds = PLANET_MYCELIAL_TERRACES_AMBIENCE
	planet_type = /datum/planet/multiz/mycelial_abyss
	outdoors = FALSE
	project_shaft_wash = TRUE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#426270"
	base_lighting_alpha = 96

/// Z1 Mycelial Abyss — deep bioluminescent caverns woven with pulsing spore veins (static lit).
/area/overmap_encounter/planetoid/mycelial_abyss
	name = "\improper Mycelial Abyss"
	sound_environment = SOUND_ENVIRONMENT_CAVE
	ambientsounds = PLANET_MYCELIAL_ABYSS_AMBIENCE
	planet_type = /datum/planet/multiz/mycelial_abyss
	outdoors = FALSE
	project_shaft_wash = TRUE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#3A2C54"
	base_lighting_alpha = 60

/// Z1 Sovereign Sanctum — vaulted obsidian chamber at the heart of the Abyss (no teleport cheese).
/area/overmap_encounter/planetoid/mycelial_sanctum
	name = "\improper Sovereign Sanctum"
	area_flags = HIDDEN_AREA | NOTELEPORT | CAVES_ALLOWED | FLORA_ALLOWED | MOB_SPAWN_ALLOWED
	sound_environment = SOUND_ENVIRONMENT_AUDITORIUM
	ambientsounds = PLANET_MYCELIAL_ABYSS_AMBIENCE
	planet_type = /datum/planet/multiz/mycelial_abyss
	outdoors = FALSE
	project_shaft_wash = TRUE
	static_lighting = TRUE
	ambient_lighting = FALSE
	base_lighting_color = "#4A3660"
	base_lighting_alpha = 72

// Multi-z areas keep their authored lighting instead of letting prepare_planet_definition()
// overwrite Z2/Z1 static caves with the Z3 surface environment's ambient daylight.
/area/overmap_encounter/planetoid/mycelial_canopy/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/mycelial_terraces/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/mycelial_abyss/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null

/area/overmap_encounter/planetoid/mycelial_sanctum/prepare_planet_definition()
	default_gravity = STANDARD_GRAVITY
	map_generator = null
