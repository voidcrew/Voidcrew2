/// Breathable cool twilight fungal cavern atmosphere shared uniformly across Z3, Z2, Z1,
/// openspace shafts, and spore water so zero gas-mix boundary churn occurs across chasms.
#define MYCELIAL_ABYSS_ATMOS (GAS_O2 + "=22;" + GAS_N2 + "=82;TEMP=288.15")

// Worldgen v2 symbolic plan cell IDs (shared by /datum/worldgen_v2 and unit tests)
#define WG2_OPEN 0

#define WG2_Z3_LOAM 1
#define WG2_Z3_MOSS 2
#define WG2_Z3_STONE 3
#define WG2_Z3_WATER 4
#define WG2_Z3_AMBER 5

#define WG2_Z2_HUMUS 10
#define WG2_Z2_LICHEN 11
#define WG2_Z2_WATER 12
#define WG2_Z2_WALL 13
#define WG2_Z2_BRIDGE_WATER 14
#define WG2_Z2_BRIDGE_OPEN 15
#define WG2_Z2_CRYSTAL 16

#define WG2_Z1_BASALT 20
#define WG2_Z1_CARPET 21
#define WG2_Z1_SANCTUM 22
#define WG2_Z1_WATER 23
#define WG2_Z1_WALL 24

// Waterfall overlay kinds stored per plan tile
#define WG2_WF_NONE 0
#define WG2_WF_LIP 1
#define WG2_WF_CURTAIN 2
#define WG2_WF_PLUNGE 3
#define WG2_WF_WALL_ENTRY 4
#define WG2_WF_BRINK_MIST 5

// Weather & spore immunity traits for Mycelial Abyss
#define TRAIT_SPORE_SQUALL_IMMUNE "spore_squall_immune"
#define TRAIT_SOVEREIGN_BLOOM_IMMUNE "sovereign_bloom_immune"
#define MYCELIAL_POULTICE_TRAIT "mycelial_poultice"
