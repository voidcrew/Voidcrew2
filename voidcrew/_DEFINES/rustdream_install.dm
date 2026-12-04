// Install hints: what the RustDream planet worker already prepared for one turf.
// Set and cleared only by rd_install_turf() (voidcrew/modules/rustdream/install_hints.dm),
// for the length of that turf's own initialization. Read by upstream turf code.

/// The worker already chose this mineral wall's ore: skip the random ore roll.
#define RD_INSTALL_WORKER_ORE (1<<0)
/// The worker supplies special veins: a random mineral wall must not turn into another turf.
#define RD_INSTALL_WORKER_VEINS (1<<1)
/// A reviewed terrain row already installed the open turf and turf base fields.
#define RD_INSTALL_PREPARED_ROW (1<<2)
/// Lava may test its eight live neighbours for lava with one engine call.
#define RD_INSTALL_REGION_LIGHT (1<<3)
/// Interior river lava: the worker's junction is final, so skip the neighbour scan and the smoothing queue.
#define RD_INSTALL_BAKED_JUNCTION (1<<4)
/// Wide river lava: reuse the overlays of an identical river turf.
#define RD_INSTALL_WIDE_RIVER (1<<5)
