/**
 * Reusable ruin hand-over helpers (WP-256).
 *
 * Keeps the rule table, builder counter offsetting, template no-op mask extraction,
 * pre-install DM singleton creation, post-install semantic joins (timers, spatial grid,
 * AI cell trackers, cameras, telecomms, areas, shared particles), and border work in one
 * place. Nothing here runs in live gameplay unless explicitly called.
 */

/// When TRUE (builder world only during ruin build), every /area/ruin is instanced via
/// new_planet_ruin_area(), matching live recipe planets so ruin areas never collide in
/// GLOB.areas_by_type across repeated templates.
GLOBAL_VAR_INIT(rd_force_ruin_area_instancing, FALSE)

/// Move builder world numeric ID/counter globals (including proc-local statics) into a
/// range disjoint from the live world so builder-issued IDs never collide with live IDs.
/proc/rd_ho_init_builder_counters(base = 500000)
	if(!rd_has("handover", 3))
		return null
	var/list/counters = list(
		"next_mob_id" = base,
		"nextid" = base,
		"gl_uid" = base,
		"uid" = base,
		"uuid" = base,
		"global_id" = base,
		"file_uid" = base,
		"next_id" = base,
		"arena_serial" = base,
		"personal_uid" = base,
		"id_counter" = base,
		"unique_id" = base,
		"camera_id" = base,
		"next_area_id" = base,
		"uid_counter" = base,
		"process_id" = base,
		"jumpsuit_number" = base,
		"mission_work_serial" = base,
	)
	return RD_CALL("rd_ho_offset_counters")(counters)

/// Prepare a builder world for clean ruin captures: offset numeric counters into a disjoint range
/// and disable SSwardrobe pre-boot pooling so every built item has fresh post-mark sub-datums.
/proc/rd_ho_prepare_builder(base = 500000)
	if(SSwardrobe)
		SSwardrobe.preloaded_stock?.Cut()
		SSwardrobe.order_list?.Cut()
		SSwardrobe.canon_minimum?.Cut()
		SSwardrobe.can_fire = FALSE
		SSwardrobe.flags |= SS_NO_FIRE
	// Reserve 3-digit MODlink IDs ("000".."999") in the builder world so builder MODlinks
	// allocate 4-digit IDs disjoint from live roundstart MODlinks.
	if(islist(GLOB.mod_link_ids))
		for(var/a in 0 to 9)
			for(var/b in 0 to 9)
				for(var/c in 0 to 9)
					var/mkey = "[a][b][c]"
					if(!GLOB.mod_link_ids[mkey])
						GLOB.mod_link_ids[mkey] = TRUE
	// Pre-seed deterministic lazy static singleton tables before rd_ho_mark() so captures
	// reference them as pre-mark singletons (resolved on demand via COA on a cold live world)
	// instead of capturing post-mark copies inside in_globals/in_lists.
	var/obj/machinery/computer/arcade/orion_trail/tmp_orion = new(null)
	qdel(tmp_orion)
	var/datum/action/chameleon_outfit/tmp_cham = new()
	qdel(tmp_cham)
	return rd_ho_init_builder_counters(base)

/// Extract 0-based list(dx, dy) offsets of every /turf/template_noop tile inside a ruin.
/proc/rd_ho_template_noop_offsets(datum/map_template/ruin/ruin)
	var/list/offsets = list()
	var/datum/parsed_map/parsed = ruin.cached_map
	var/owned = FALSE
	if(!parsed)
		parsed = new(file(ruin.mappath))
		owned = TRUE
	var/list/noop_keys = list()
	for(var/key in parsed.grid_models)
		var/model = parsed.grid_models[key]
		if(findtext(model, "/turf/template_noop"))
			noop_keys[key] = TRUE
	if(length(noop_keys))
		var/key_len = parsed.key_len
		for(var/datum/grid_set/gset as anything in parsed.gridSets)
			var/ycrd = gset.ycrd
			for(var/line in gset.gridLines)
				var/xcrd = gset.xcrd
				for(var/j in 1 to length(line) step key_len)
					var/k = copytext(line, j, j + key_len)
					if(noop_keys[k])
						offsets += list(list(xcrd - 1, ycrd - 1))
					xcrd++
				ycrd--
	if(owned)
		qdel(parsed)
	return offsets

/// Default capture options shared by all ruin captures.
/proc/rd_ho_capture_defaults()
	return list(
		"no_follow" = list("next", "prev"),
		"strip_fields" = list(
			"/datum/timedevent.next",
			"/datum/timedevent.prev",
			"/datum/timedevent.bucket_pos",
			"/datum/timedevent.bucket_joined",
			"/datum/cell_tracker.member_cells",
			"/datum/alarm_listener.allowed_areas",
			"/obj/machinery/telecomms.links",
			"/obj/machinery/telecomms.links_by_telecomms_type",
			"/datum/component/overlay_lighting.rd_watched_cells",
			"/datum/component/overlay_lighting.rd_overlay_origin",
			"/datum/component/overlay_lighting.rd_overlay_reach",
			"/area.turfs_by_zlevel",
			"/area.turfs_to_uncontain_by_zlevel",
			"/turf/open.excited_group",
		),
		"strip_out_classes" = list("/datum/spatial_grid_cell", "/datum/turf_reservation", "/datum/excited_group"),
		"exclude_singletons" = TRUE,
		"border_radius" = 12,
	)

/// Timestamp / cooldown fields shifted by (live world.time - capture world.time) on install.
/proc/rd_ho_time_fields()
	return list(
		"timeToRun",
		"rd_light_changed_at",
		"corruption_cooldown",
		"last_heal_effect_time",
		"last_fire",
		"last_process",
		"next_move",
		"last_move",
		"creation_time",
		"spawn_time",
		"last_update",
		"next_update",
		"last_use",
		"last_sound",
		"next_sound",
		"next_use",
		"cooldown",
		"last_change",
		"last_ping",
		"last_check",
		"last_damage",
		"next_tick",
		"last_tick",
		"time_created",
		"malf_ai_pt_generation",
		"disabled_time",
		"last_nightshift_switch",
		"last_act",
		"last_event",
		"last_active",
		"last_spawn",
		"next_spawn",
		"next_process",
		"timer",
		"queued_time",
	)

/// Positional paths explicitly permitted because their indices are fixed boot-time singleton tables
/// or fixed structural tuple slots identical in every world.
/proc/rd_ho_allow_positional()
	return list(
		"g:shared_particles/k/i/i",
		"g:simple_animals/i",
		"g:SSmaterials/f:base_stack_recipes/i",
		"g:SSmaterials/f:rigid_stack_recipes/i",
		"g:SSeconomy/f:departmental_accounts/i",
		"g:SSresearch/f:techwebs/i",
		"g:orion_events/i",
		"g:paintable_decals/i",
		"g:metal_recipes/i",
		"g:plasteel_recipes/i",
		"g:glass_recipes/i",
		"g:pglass_recipes/i",
		"g:reinforced_glass_recipes/i",
		"g:prglass_recipes/i",
		"g:titaniumglass_recipes/i",
		"g:plastitaniumglass_recipes/i",
		"g:rod_recipes/i",
		"g:wood_recipes/i",
		"g:bamboo_recipes/i",
		"g:cloth_recipes/i",
		"g:durathread_recipes/i",
		"g:cardboard_recipes/i",
		"g:bronze_recipes/i",
		"g:plastic_recipes/i",
		"g:paperframe_recipes/i",
		"g:pizza_sheet_recipes/i",
		"g:sandstone_recipes/i",
		"g:sandbag_recipes/i",
		"g:diamond_recipes/i",
		"g:uranium_recipes/i",
		"g:plasma_recipes/i",
		"g:gold_recipes/i",
		"g:silver_recipes/i",
		"g:bananium_recipes/i",
		"g:titanium_recipes/i",
		"g:plastitanium_recipes/i",
		"g:snow_recipes/i",
		"g:adamantine_recipes/i",
		"g:abductor_recipes/i",
		"g:metalhydrogen_recipes/i",
		"g:zaukerite_recipes/i",
		"g:runed_metal_recipes/i",
		"g:sand_recipes/i",
		"g:cargo_shelf_recipes/i",
		"g:human_recipes/i",
		"g:gondola_recipes/i",
		"g:corgi_recipes/i",
		"g:monkey_recipes/i",
		"g:xeno_recipes/i",
		"g:carp_recipes/i",
		"g:leather_recipes/i",
		"g:sinew_recipes/i",
		"g:bear_pelt_recipes/i",
		"g:atmos_pipe_recipes/i",
		"g:disposal_pipe_recipes/i",
		"g:transit_tube_recipes/i",
		"g:meta_gas_info/k/i/i/i",
		"g:affixListing/i",
	)

/// Complete fail-closed rule table for planet ruin hand-over.
/// Any tie not matching an explicit rule here causes rd_ho_prepare / rd_ho_install to refuse
/// BEFORE mutating any live state.
/proc/rd_ho_ruin_rules()
	return list(
		// --- 1. Signal tables (_listen_lookup and _signal_procs) ---
		// Spatial grid cell signals on AI controllers are rebuilt by ai_controller.set_new_cells().
		list("name" = "skip_spatial_cell_listen", "kind" = "listen", "holder_class" = "/datum/spatial_grid_cell", "action" = "skip_semantic"),
		list("name" = "skip_spatial_cell_sig", "kind" = "sig_procs", "holder_class" = "/datum/spatial_grid_cell", "action" = "skip_semantic"),
		// Merge signals onto subsystems (SSdcs, SSmapping, SSweather, SSair, SSmachines, etc.),
		// singleton /datum/element flyweights, border/noop /turfs (e.g. tree seethrough), and /areas.
		list("name" = "merge_subsystem_listen", "kind" = "listen", "holder_class" = "/datum/controller/subsystem", "action" = "signal_merge"),
		list("name" = "merge_subsystem_sig", "kind" = "sig_procs", "holder_class" = "/datum/controller/subsystem", "action" = "signal_merge"),
		list("name" = "merge_element_listen", "kind" = "listen", "holder_class" = "/datum/element", "action" = "signal_merge"),
		list("name" = "merge_element_sig", "kind" = "sig_procs", "holder_class" = "/datum/element", "action" = "signal_merge"),
		list("name" = "merge_turf_listen", "kind" = "listen", "holder_class" = "/turf", "action" = "signal_merge"),
		list("name" = "merge_turf_sig", "kind" = "sig_procs", "holder_class" = "/turf", "action" = "signal_merge"),
		list("name" = "merge_area_listen", "kind" = "listen", "holder_class" = "/area", "action" = "signal_merge"),
		list("name" = "merge_area_sig", "kind" = "sig_procs", "holder_class" = "/area", "action" = "signal_merge"),
		list("name" = "merge_hud_listen", "kind" = "listen", "holder_class" = "/datum/atom_hud", "action" = "signal_merge"),
		list("name" = "merge_hud_sig", "kind" = "sig_procs", "holder_class" = "/datum/atom_hud", "action" = "signal_merge"),
		list("name" = "merge_outpost_pvp_listen", "kind" = "listen", "holder_class" = "/datum/outpost_pvp_enforcement", "action" = "signal_merge"),
		list("name" = "merge_outpost_pvp_sig", "kind" = "sig_procs", "holder_class" = "/datum/outpost_pvp_enforcement", "action" = "signal_merge"),
		list("name" = "merge_obj_item_handler_listen", "kind" = "listen", "holder_class" = "/datum/objective_item_handler", "action" = "signal_merge"),
		list("name" = "merge_obj_item_handler_sig", "kind" = "sig_procs", "holder_class" = "/datum/objective_item_handler", "action" = "signal_merge"),
		list("name" = "merge_fish_trait_listen", "kind" = "listen", "holder_class" = "/datum/fish_trait", "action" = "signal_merge"),
		list("name" = "merge_fish_trait_sig", "kind" = "sig_procs", "holder_class" = "/datum/fish_trait", "action" = "signal_merge"),
		list("name" = "merge_scanner_ctrl_listen", "kind" = "listen", "holder_class" = "/datum/scanner_controller", "action" = "signal_merge"),
		list("name" = "merge_scanner_ctrl_sig", "kind" = "sig_procs", "holder_class" = "/datum/scanner_controller", "action" = "signal_merge"),

		// --- 2. Semantic joins handled in DM after install (skip raw replay) ---
		list("name" = "skip_timer_ss", "kind" = "any", "holder_class" = "/datum/controller/subsystem/timer", "action" = "skip_semantic"),
		list("name" = "skip_timedevent_links", "kind" = "any", "holder_class" = "/datum/timedevent", "action" = "skip_semantic"),
		list("name" = "skip_movement_ss", "kind" = "any", "holder_class" = "/datum/controller/subsystem/movement", "action" = "skip_semantic"),
		list("name" = "skip_spatial_grid_ss", "kind" = "any", "path_prefix" = "g:SSspatial_grid", "action" = "skip_semantic"),
		list("name" = "skip_spatial_cell", "kind" = "any", "holder_class" = "/datum/spatial_grid_cell", "action" = "skip_semantic"),
		list("name" = "skip_cameranet", "kind" = "any", "path_prefix" = "g:cameranet", "action" = "skip_semantic"),
		list("name" = "skip_camerachunk", "kind" = "any", "holder_class" = "/datum/camerachunk", "action" = "skip_semantic"),
		list("name" = "skip_telecomms_links", "kind" = "list", "holder_class" = "/obj/machinery/telecomms", "field" = "links", "action" = "skip_semantic"),
		list("name" = "skip_telecomms_links_by_type", "kind" = "list", "holder_class" = "/obj/machinery/telecomms", "field" = "links_by_telecomms_type", "action" = "skip_semantic"),
		list("name" = "skip_shared_particles", "kind" = "any", "path_prefix" = "g:shared_particles", "action" = "skip_semantic"),
		list("name" = "skip_vis_locs", "kind" = "list", "field" = "vis_locs", "action" = "skip_semantic"),
		list("name" = "skip_alarm_listener", "kind" = "list", "holder_class" = "/datum/alarm_listener", "field" = "alarms", "action" = "skip_semantic"),

		// Mapping reservation bookkeeping and area z-level turf/area tables (rebuilt by semantic join).
		list("name" = "skip_turf_reservations", "kind" = "any", "path_prefix" = "g:SSmapping/f:turf_reservations", "action" = "skip_semantic"),
		list("name" = "skip_unused_turfs", "kind" = "any", "path_prefix" = "g:SSmapping/f:unused_turfs", "action" = "skip_semantic"),
		list("name" = "skip_used_turfs", "kind" = "any", "path_prefix" = "g:SSmapping/f:used_turfs", "action" = "skip_semantic"),
		list("name" = "skip_areas_in_z", "kind" = "any", "path_prefix" = "g:SSmapping/f:areas_in_z", "action" = "skip_semantic"),
		list("name" = "skip_turfs_by_zlevel", "kind" = "any", "holder_class" = "/area", "field" = "turfs_by_zlevel", "action" = "skip_semantic"),
		list("name" = "skip_turfs_to_uncontain", "kind" = "any", "holder_class" = "/area", "field" = "turfs_to_uncontain_by_zlevel", "action" = "skip_semantic"),

		// Air, smoothing, lighting, cleanup, garbage, atoms, wardrobe queues (rebuilt by border work).
		list("name" = "skip_turf_atmos_adj", "kind" = "any", "holder_class" = "/turf", "field" = "atmos_adjacent_turfs", "action" = "skip_semantic"),
		list("name" = "turf_noop_air", "kind" = "field", "holder_class" = "/turf", "field" = "air", "action" = "skip_semantic"),
		list("name" = "turf_excited_group", "kind" = "field", "holder_class" = "/turf", "field" = "excited_group", "action" = "skip_semantic"),
		list("name" = "turf_opacity_sources_f", "kind" = "field", "holder_class" = "/turf", "field" = "opacity_sources", "action" = "set_or_merge_list"),
		list("name" = "turf_opacity_sources_l", "kind" = "list", "holder_class" = "/turf", "field" = "opacity_sources", "action" = "append_unique"),
		list("name" = "ss_air_active", "kind" = "list", "path_prefix" = "g:SSair/f:active_turfs", "action" = "append_unique"),
		list("name" = "skip_air_adj_rebuild", "kind" = "list", "path_prefix" = "g:SSair/f:adjacent_rebuild", "action" = "skip_semantic"),
		list("name" = "skip_air_rebuild_q", "kind" = "list", "path_prefix" = "g:SSair/f:rebuild_queue", "action" = "skip_semantic"),
		list("name" = "skip_air_expand_q", "kind" = "list", "path_prefix" = "g:SSair/f:expansion_queue", "action" = "skip_semantic"),
		list("name" = "skip_air_hotspots", "kind" = "list", "path_prefix" = "g:SSair/f:hotspots", "action" = "skip_semantic"),
		list("name" = "skip_air_hpd", "kind" = "list", "path_prefix" = "g:SSair/f:high_pressure_delta", "action" = "skip_semantic"),
		list("name" = "ss_air_excited", "kind" = "list", "path_prefix" = "g:SSair/f:excited_groups", "action" = "skip_semantic"),
		list("name" = "skip_icon_smooth", "kind" = "any", "path_prefix" = "g:SSicon_smooth", "action" = "skip_semantic"),
		list("name" = "skip_lighting_ss", "kind" = "any", "path_prefix" = "g:SSlighting", "action" = "skip_semantic"),
		list("name" = "skip_rd_cleanup", "kind" = "any", "path_prefix" = "g:SSrd_cleanup", "action" = "skip_semantic"),
		list("name" = "skip_atoms_ss", "kind" = "any", "path_prefix" = "g:SSatoms", "action" = "skip_semantic"),
		list("name" = "skip_garbage_ss", "kind" = "any", "holder_class" = "/datum/controller/subsystem/garbage", "action" = "skip_semantic"),
		list("name" = "skip_wardrobe_ss", "kind" = "any", "path_prefix" = "g:SSwardrobe", "action" = "skip_semantic"),
		list("name" = "skip_dcs_test_lists1", "kind" = "any", "path_prefix" = "g:SSdcs/f:arguments_that_are_lists_by_element", "action" = "skip_semantic"),
		list("name" = "skip_dcs_test_lists2", "kind" = "any", "path_prefix" = "g:SSdcs/f:sorted_arguments_that_are_lists", "action" = "skip_semantic"),
		list("name" = "skip_limb_icon_cache", "kind" = "any", "path_prefix" = "g:limb_icon_cache", "action" = "skip_semantic"),
		list("name" = "skip_stale_effect_loc", "kind" = "field", "holder_class" = "/datum/effect_system", "field" = "location", "action" = "skip_semantic"),
		list("name" = "skip_sort_instance", "kind" = "field", "holder_class" = "/datum/sort_instance", "action" = "skip_semantic"),

		// --- 3. Z-level indexed registries (rewritten from builder z to live target z) ---
		list("name" = "z_ai_controllers", "kind" = "list", "path_prefix" = "g:ai_controllers_by_zlevel", "action" = "z_indexed_append_unique"),
		list("name" = "z_hud_atoms", "kind" = "list", "holder_class" = "/datum/atom_hud", "field" = "hud_atoms", "action" = "z_indexed_append_unique"),
		list("name" = "z_hud_users", "kind" = "list", "holder_class" = "/datum/atom_hud", "field" = "hud_users", "action" = "z_indexed_append_unique"),

		// --- 4. Processing lists & subsystem registries ---
		list("name" = "ss_currentrun_skip", "kind" = "list", "holder_class" = "/datum/controller/subsystem", "field" = "currentrun", "action" = "skip_semantic"),
		list("name" = "ss_processing", "kind" = "list", "holder_class" = "/datum/controller/subsystem", "field" = "processing", "action" = "append_unique"),
		list("name" = "ss_processing_early", "kind" = "list", "path_prefix" = "g:SSmachines/f:processing_early", "action" = "append_unique"),
		list("name" = "ss_processing_late", "kind" = "list", "path_prefix" = "g:SSmachines/f:processing_late", "action" = "append_unique"),
		list("name" = "ss_processing_apcs", "kind" = "list", "path_prefix" = "g:SSmachines/f:processing_apcs", "action" = "append_unique"),
		list("name" = "ss_powernets", "kind" = "list", "path_prefix" = "g:SSmachines/f:powernets", "action" = "append_unique"),
		list("name" = "ss_machines_all", "kind" = "list", "path_prefix" = "g:SSmachines/f:all_machines", "action" = "append_unique"),
		list("name" = "ss_machines_by_type_k", "kind" = "list", "path_prefix" = "g:SSmachines/f:machines_by_type/k", "action" = "append_unique"),
		list("name" = "ss_machines_by_type", "kind" = "list", "path_prefix" = "g:SSmachines/f:machines_by_type", "action" = "merge_assoc_list"),
		list("name" = "ss_air_machines", "kind" = "list", "path_prefix" = "g:SSair/f:atmos_machinery", "action" = "append_unique"),
		list("name" = "ss_air_networks", "kind" = "list", "path_prefix" = "g:SSair/f:networks", "action" = "append_unique"),
		list("name" = "ss_air_pipenets", "kind" = "list", "path_prefix" = "g:SSair/f:pipenets", "action" = "append_unique"),
		list("name" = "ss_ai_active", "kind" = "list", "path_prefix" = "g:SSai_controllers/f:active_ai_controllers", "action" = "append_unique"),
		list("name" = "ss_ai_idle", "kind" = "list", "path_prefix" = "g:SSai_controllers/f:idle_ai_controllers", "action" = "append_unique"),
		list("name" = "ss_human_npcs_corpses", "kind" = "list", "path_prefix" = "g:SShuman_npcs/f:corpses", "action" = "append_unique"),
		list("name" = "ss_human_npcs_leavers", "kind" = "list", "path_prefix" = "g:SShuman_npcs/f:leavers", "action" = "append_unique"),
		list("name" = "ss_human_npcs_queue", "kind" = "list", "path_prefix" = "g:SShuman_npcs/f:queue", "action" = "append_unique"),
		list("name" = "ss_research_techwebs", "kind" = "list", "path_prefix" = "g:SSresearch/f:techwebs", "action" = "append_unique"),
		list("name" = "ss_mapping_nuke_tiles", "kind" = "list", "path_prefix" = "g:SSmapping/f:nuke_tiles", "action" = "append_unique"),
		list("name" = "ss_vis_overlay_cache", "kind" = "list", "path_prefix" = "g:SSvis_overlays/f:vis_overlay_cache", "action" = "keep_if_present"),
		list("name" = "ss_radio_devices_k", "kind" = "list", "path_prefix" = "g:SSradio/f:frequencies/k/f:devices/k", "action" = "append_unique"),
		list("name" = "ss_radio_devices", "kind" = "list", "holder_class" = "/datum/radio_frequency", "field" = "devices", "action" = "merge_assoc_list"),
		list("name" = "ss_radio_devices_f", "kind" = "field", "holder_class" = "/datum/radio_frequency", "field" = "devices", "action" = "merge_assoc_list"),
		list("name" = "ss_radio_frequencies", "kind" = "list", "path_prefix" = "g:SSradio/f:frequencies", "action" = "set_if_empty"),
		list("name" = "ss_ore_possible_vents", "kind" = "list", "path_prefix" = "g:SSore_generation/f:possible_vents", "action" = "append_unique"),
		list("name" = "ss_pai_card_list", "kind" = "list", "path_prefix" = "g:SSpai/f:pai_card_list", "action" = "append_unique"),
		list("name" = "ss_ticker_round_end", "kind" = "list", "path_prefix" = "g:SSticker/f:round_end_events", "action" = "append_unique"),
		list("name" = "ss_shuttle_stat_ports", "kind" = "list", "path_prefix" = "g:SSshuttle/f:stationary_docking_ports", "action" = "append_unique"),
		list("name" = "ss_augury_doombringers", "kind" = "list", "path_prefix" = "g:SSaugury/f:doombringers", "action" = "set_if_empty"),
		list("name" = "instrument_songs_using", "kind" = "list", "holder_class" = "/datum/instrument", "field" = "songs_using", "action" = "append_unique"),
		list("name" = "steal_item_obj_k", "kind" = "list", "path_prefix" = "g:steal_item_handler/f:objectives_by_path/k", "action" = "append_unique"),
		list("name" = "steal_item_obj", "kind" = "list", "holder_class" = "/datum/objective_item_handler", "field" = "objectives_by_path", "action" = "merge_assoc_list"),
		list("name" = "ss_poi_list", "kind" = "list", "path_prefix" = "g:SSpoints_of_interest/f:points_of_interest", "action" = "append_unique"),
		list("name" = "ss_poi_by_ref", "kind" = "list", "path_prefix" = "g:SSpoints_of_interest/f:points_of_interest_by_target_ref", "action" = "set_if_empty"),
		list("name" = "ss_poi_mob", "kind" = "list", "path_prefix" = "g:SSpoints_of_interest/f:mob_points_of_interest", "action" = "append_unique"),
		list("name" = "ss_poi_other", "kind" = "list", "path_prefix" = "g:SSpoints_of_interest/f:other_points_of_interest", "action" = "append_unique"),

		// --- 5. Materials (bespoke materials created for this ruin's mobs/corpses) ---
		list("name" = "ssmat_materials", "kind" = "list", "path_prefix" = "g:SSmaterials/f:materials", "action" = "set_if_empty"),
		list("name" = "ssmat_combos", "kind" = "list", "path_prefix" = "g:SSmaterials/f:material_combos", "action" = "keep_if_present"),
		list("name" = "ssmat_by_type", "kind" = "list", "path_prefix" = "g:SSmaterials/f:materials_by_type", "action" = "merge_assoc_list"),
		list("name" = "ssmat_ids_by_type", "kind" = "list", "path_prefix" = "g:SSmaterials/f:materialids_by_type", "action" = "merge_assoc_list"),
		list("name" = "ssmat_by_cat", "kind" = "list", "path_prefix" = "g:SSmaterials/f:materials_by_category", "action" = "merge_assoc_list"),
		list("name" = "ssmat_ids_by_cat", "kind" = "list", "path_prefix" = "g:SSmaterials/f:materialids_by_category", "action" = "merge_assoc_list"),

		// --- 6. Element & HUD tracking lists ---
		list("name" = "elem_radioactive", "kind" = "list", "holder_class" = "/datum/element/radioactive", "field" = "radioactive_objects", "action" = "set_if_empty", "shift_time_value" = TRUE),
		list("name" = "elem_fish_safe", "kind" = "list", "holder_class" = "/datum/element/fish_safe_storage", "field" = "tracked_fish", "action" = "append_unique"),
		list("name" = "elem_digitalcamo", "kind" = "list", "holder_class" = "/datum/element/digitalcamo", "field" = "attached_mobs", "action" = "set_if_empty"),
		list("name" = "elem_beauty_counter", "kind" = "list", "holder_class" = "/datum/element/beauty", "field" = "beauty_counter", "action" = "set_if_empty"),
		list("name" = "elem_footstep_steps", "kind" = "list", "holder_class" = "/datum/element/footstep", "field" = "steps_for_living", "action" = "set_if_empty"),
		list("name" = "elem_footstep_override", "kind" = "list", "holder_class" = "/datum/element/footstep_override", "field" = "occupied_turfs", "action" = "merge_assoc_list"),
		list("name" = "elem_give_turf_traits", "kind" = "list", "holder_class" = "/datum/element/give_turf_traits", "field" = "trait_sources", "action" = "merge_assoc_list"),
		list("name" = "elem_movetype_attached", "kind" = "list", "holder_class" = "/datum/element/movetype_handler", "field" = "attached_atoms", "action" = "set_if_empty"),
		list("name" = "elem_immerse_attached", "kind" = "list", "holder_class" = "/datum/element/immerse", "field" = "attached_turfs_and_movables", "action" = "merge_assoc_list"),
		list("name" = "elem_immerse_overlays", "kind" = "list", "holder_class" = "/datum/element/immerse", "field" = "generated_visual_overlays", "action" = "keep_if_present"),
		list("name" = "elem_immerse_overlay_app", "kind" = "field", "holder_class" = "/atom/movable/immerse_overlay", "field" = "overlay_appearance", "action" = "skip_semantic"),
		list("name" = "elem_immerse_movables", "kind" = "list", "holder_class" = "/datum/element/immerse", "field" = "immersed_movables", "action" = "set_if_empty"),
		list("name" = "hud_atoms_all_z", "kind" = "list", "holder_class" = "/datum/atom_hud", "field" = "hud_atoms_all_z_levels", "action" = "append_unique"),
		list("name" = "hud_users_all_z", "kind" = "list", "holder_class" = "/datum/atom_hud", "field" = "hud_users_all_z_levels", "action" = "append_unique"),
		list("name" = "hud_next_time", "kind" = "list", "holder_class" = "/datum/atom_hud", "field" = "next_time_allowed", "action" = "set_if_empty", "shift_time_value" = TRUE),

		// --- 7. Global entity registries ---
		list("name" = "glob_machines", "kind" = "list", "global" = "machines", "action" = "append_unique"),
		list("name" = "glob_apcs", "kind" = "list", "global" = "apcs_list", "action" = "append_unique"),
		list("name" = "glob_air_alarms", "kind" = "list", "global" = "air_alarms", "action" = "append_unique"),
		list("name" = "glob_telecomm", "kind" = "list", "global" = "telecomm_machines", "action" = "append_unique"),
		list("name" = "glob_cameras", "kind" = "list", "global" = "cameras", "action" = "append_unique"),
		list("name" = "glob_mob_list", "kind" = "list", "global" = "mob_list", "action" = "append_unique"),
		list("name" = "glob_mob_living_list", "kind" = "list", "global" = "mob_living_list", "action" = "append_unique"),
		list("name" = "glob_alive_mobs", "kind" = "list", "global" = "alive_mob_list", "action" = "append_unique"),
		list("name" = "glob_dead_mobs", "kind" = "list", "global" = "dead_mob_list", "action" = "append_unique"),
		list("name" = "glob_carbon_list", "kind" = "list", "global" = "carbon_list", "action" = "append_unique"),
		list("name" = "glob_human_list", "kind" = "list", "global" = "human_list", "action" = "append_unique"),
		list("name" = "glob_simple_animals_i", "kind" = "list", "path_prefix" = "g:simple_animals/i", "action" = "append_unique"),
		list("name" = "glob_simple_animals", "kind" = "list", "global" = "simple_animals", "action" = "append_unique"),
		list("name" = "glob_basic_mobs", "kind" = "list", "global" = "basic_mobs", "action" = "append_unique"),
		list("name" = "glob_ai_controllers", "kind" = "list", "global" = "ai_controllers", "action" = "append_unique"),
		list("name" = "glob_ai_by_status_k", "kind" = "list", "path_prefix" = "g:ai_controllers_by_status/k", "action" = "append_unique"),
		list("name" = "glob_ai_by_status", "kind" = "list", "global" = "ai_controllers_by_status", "action" = "merge_assoc_list"),
		list("name" = "glob_mob_spawners_k", "kind" = "list", "path_prefix" = "g:mob_spawners/k", "action" = "append_unique"),
		list("name" = "glob_mob_spawners", "kind" = "list", "global" = "mob_spawners", "action" = "merge_assoc_list"),
		list("name" = "glob_all_huds", "kind" = "list", "global" = "all_huds", "action" = "append_unique"),
		list("name" = "glob_active_alt_app", "kind" = "list", "global" = "active_alternate_appearances", "action" = "append_unique"),
		list("name" = "glob_station_closets", "kind" = "list", "global" = "roundstart_station_closets", "action" = "append_unique"),
		list("name" = "glob_tutorial_caches", "kind" = "list", "global" = "tutorial_ruin_caches", "action" = "append_unique"),
		list("name" = "glob_all_areas", "kind" = "list", "global" = "all_areas", "action" = "append_unique"),
		list("name" = "glob_sorted_areas", "kind" = "list", "global" = "sortedAreas", "action" = "append_unique"),
		list("name" = "glob_areas", "kind" = "list", "global" = "areas", "action" = "append_unique"),
		list("name" = "glob_poi_list", "kind" = "list", "global" = "poi_list", "action" = "append_unique"),
		list("name" = "glob_cable_list", "kind" = "list", "global" = "cable_list", "action" = "append_unique"),
		list("name" = "glob_mechas", "kind" = "list", "global" = "mechas_list", "action" = "append_unique"),
		list("name" = "glob_airlocks", "kind" = "list", "global" = "airlocks", "action" = "append_unique"),
		list("name" = "glob_firedoors", "kind" = "list", "global" = "firedoors", "action" = "append_unique"),
		list("name" = "glob_id_tag", "kind" = "list", "global" = "objects_by_id_tag", "action" = "set_if_empty"),
		list("name" = "glob_pipe_list", "kind" = "list", "global" = "pipe_list", "action" = "append_unique"),
		list("name" = "glob_ventcrawlers", "kind" = "list", "global" = "ventcrawlers", "action" = "append_unique"),
		list("name" = "glob_landmarks", "kind" = "list", "global" = "landmarks_list", "action" = "append_unique"),
		list("name" = "glob_teleporters", "kind" = "list", "global" = "teleporters", "action" = "append_unique"),
		list("name" = "glob_beacons", "kind" = "list", "global" = "teleportbeacons", "action" = "append_unique"),
		list("name" = "glob_telecomms_list", "kind" = "list", "global" = "telecomms_list", "action" = "append_unique"),
		list("name" = "glob_turrets", "kind" = "list", "global" = "turrets_list", "action" = "append_unique"),
		list("name" = "glob_machinery_power", "kind" = "list", "global" = "apcs", "action" = "append_unique"),
		list("name" = "glob_sniffable_sheets", "kind" = "list", "global" = "sniffable_sheets", "action" = "append_unique"),
		list("name" = "glob_vending_restock", "kind" = "list", "global" = "vending_machines_to_restock", "action" = "append_unique"),
		list("name" = "glob_janitor_devices", "kind" = "list", "global" = "janitor_devices", "action" = "append_unique"),
		list("name" = "glob_starlight", "kind" = "list", "global" = "starlight", "action" = "append_unique"),
		list("name" = "glob_hostile_machines", "kind" = "list", "global" = "hostile_machines", "action" = "append_unique"),
		list("name" = "glob_intercoms", "kind" = "list", "global" = "intercoms_list", "action" = "append_unique"),
		list("name" = "glob_bots", "kind" = "list", "global" = "bots_list", "action" = "append_unique"),
		list("name" = "glob_autounlock_techwebs", "kind" = "list", "global" = "autounlock_techwebs", "action" = "keep_if_present"),
		list("name" = "glob_allCasters", "kind" = "list", "global" = "allCasters", "action" = "append_unique"),
		list("name" = "glob_allbountyboards", "kind" = "list", "global" = "allbountyboards", "action" = "append_unique"),
		list("name" = "glob_pda_messengers", "kind" = "list", "global" = "pda_messengers", "action" = "set_if_empty"),
		list("name" = "glob_mod_link_ids", "kind" = "list", "global" = "mod_link_ids", "action" = "set_if_empty"),
		list("name" = "glob_human_npc_singletons", "kind" = "list", "global" = "human_npc_singletons", "action" = "keep_if_present"),
		list("name" = "glob_scanned_fish", "kind" = "list", "global" = "scanned_fish_by_techweb", "action" = "set_if_empty"),
		list("name" = "glob_rd_overlay_watchers", "kind" = "list", "global" = "rd_overlay_watchers", "action" = "skip_semantic"),
		list("name" = "glob_all_radios_k", "kind" = "list", "path_prefix" = "g:all_radios/k", "action" = "append_unique"),
		list("name" = "glob_all_radios", "kind" = "list", "global" = "all_radios", "action" = "merge_assoc_list"),
		list("name" = "glob_conveyors_k", "kind" = "list", "path_prefix" = "g:conveyors_by_id/k", "action" = "append_unique"),
		list("name" = "glob_conveyors", "kind" = "list", "global" = "conveyors_by_id", "action" = "merge_assoc_list"),
		list("name" = "glob_navbeacons_k", "kind" = "list", "path_prefix" = "g:navbeacons/k", "action" = "append_unique"),
		list("name" = "glob_navbeacons", "kind" = "list", "global" = "navbeacons", "action" = "merge_assoc_list"),
		list("name" = "glob_gps_list", "kind" = "list", "global" = "GPS_list", "action" = "append_unique"),
		list("name" = "glob_songs", "kind" = "list", "global" = "songs", "action" = "append_unique"),
		list("name" = "glob_rcd_list", "kind" = "list", "global" = "rcd_list", "action" = "append_unique"),
		list("name" = "glob_holopads", "kind" = "list", "global" = "holopads", "action" = "append_unique"),
		list("name" = "glob_string_cache", "kind" = "list", "global" = "string_cache", "action" = "keep_if_present"),
		list("name" = "glob_experiment_handlers", "kind" = "list", "global" = "experiment_handlers", "action" = "append_unique"),
		list("name" = "glob_portals", "kind" = "list", "global" = "portals", "action" = "append_unique"),
		list("name" = "glob_cheeserats", "kind" = "list", "global" = "cheeserats", "action" = "append_unique"),
		list("name" = "glob_ladders", "kind" = "list", "global" = "ladders", "action" = "append_unique"),
		list("name" = "glob_planetary_shared_air", "kind" = "list", "global" = "planetary_shared_turf_air", "action" = "keep_if_present"),
		list("name" = "glob_bodycontainers", "kind" = "list", "global" = "bodycontainers", "action" = "append_unique"),
		list("name" = "glob_curtains", "kind" = "list", "global" = "curtains", "action" = "append_unique"),
		list("name" = "glob_frost_miner_prisms", "kind" = "list", "global" = "frost_miner_prisms", "action" = "append_unique"),
		list("name" = "glob_crematoriums", "kind" = "list", "global" = "crematoriums", "action" = "append_unique"),
		list("name" = "glob_stairs", "kind" = "list", "global" = "stairs", "action" = "append_unique"),
		list("name" = "glob_latejoin_ai_cores", "kind" = "list", "global" = "latejoin_ai_cores", "action" = "append_unique"),
		list("name" = "glob_antagonist_teams", "kind" = "list", "global" = "antagonist_teams", "action" = "append_unique"),
		list("name" = "glob_shuttle_caller_list", "kind" = "list", "global" = "shuttle_caller_list", "action" = "append_unique"),
		list("name" = "glob_tendrils", "kind" = "list", "global" = "tendrils", "action" = "append_unique"),
		list("name" = "glob_tile_reskin_lists", "kind" = "list", "global" = "tile_reskin_lists", "action" = "keep_if_present"),
		list("name" = "glob_tile_dir_lists", "kind" = "list", "global" = "tile_dir_lists", "action" = "keep_if_present"),
		list("name" = "glob_autonames_in_areas", "kind" = "list", "global" = "autonames_in_areas", "action" = "keep_if_present"),
		list("name" = "glob_vc_autonames_in_areas", "kind" = "list", "global" = "voidcrew_autonames_in_areas", "action" = "keep_if_present"),
		list("name" = "glob_blob_telepathy_mobs", "kind" = "list", "global" = "blob_telepathy_mobs", "action" = "append_unique"),
		list("name" = "glob_employment_cabinets", "kind" = "list", "global" = "employmentCabinets", "action" = "append_unique"),
		list("name" = "glob_joinable_mobs", "kind" = "list", "global" = "joinable_mobs", "action" = "append_unique"),
		list("name" = "glob_suit_sensors_list", "kind" = "list", "global" = "suit_sensors_list", "action" = "append_unique"),
		list("name" = "glob_tracked_implants", "kind" = "list", "global" = "tracked_implants", "action" = "append_unique"),
		list("name" = "glob_movespeed_cache", "kind" = "list", "global" = "movespeed_modification_cache", "action" = "keep_if_present"),
		list("name" = "glob_punpun_singleton", "kind" = "global", "global" = "the_one_and_only_punpun", "action" = "keep_if_present"),
		list("name" = "glob_cargo_ripley_singleton", "kind" = "global", "global" = "cargo_ripley", "action" = "keep_if_present"),
		list("name" = "glob_config_songs", "kind" = "list", "global" = "config_songs", "action" = "keep_if_present"),
		list("name" = "glob_standard_outfit_options_g", "kind" = "global", "global" = "standard_outfit_options", "action" = "keep_if_present"),
		list("name" = "glob_standard_outfit_options_l", "kind" = "list", "global" = "standard_outfit_options", "action" = "keep_if_present"),
		list("name" = "glob_orion_events_g", "kind" = "global", "global" = "orion_events", "action" = "keep_if_present"),
		list("name" = "glob_orion_events_l", "kind" = "list", "global" = "orion_events", "action" = "keep_if_present"),
		list("name" = "glob_rpd_first_atmos", "kind" = "global", "global" = "first_atmos", "action" = "keep_if_present"),
		list("name" = "glob_rpd_first_disposal", "kind" = "global", "global" = "first_disposal", "action" = "keep_if_present"),
		list("name" = "glob_rpd_first_transit", "kind" = "global", "global" = "first_transit", "action" = "keep_if_present"),

		// --- 8. Area-owned lists when ruin atoms live inside an existing singleton area ---
		// Match both `list` (warm area) and `field` (cold area created during build with new lists).
		list("name" = "area_vents", "kind" = "list", "holder_class" = "/area", "field" = "air_vents", "action" = "set_if_empty"),
		list("name" = "area_vents_f", "kind" = "field", "holder_class" = "/area", "field" = "air_vents", "action" = "set_or_merge_list"),
		list("name" = "area_scrubbers", "kind" = "list", "holder_class" = "/area", "field" = "air_scrubbers", "action" = "set_if_empty"),
		list("name" = "area_scrubbers_f", "kind" = "field", "holder_class" = "/area", "field" = "air_scrubbers", "action" = "set_or_merge_list"),
		list("name" = "area_firedoors", "kind" = "list", "holder_class" = "/area", "field" = "firedoors", "action" = "append_unique"),
		list("name" = "area_firedoors_f", "kind" = "field", "holder_class" = "/area", "field" = "firedoors", "action" = "set_or_merge_list"),
		list("name" = "area_active_firelocks", "kind" = "list", "holder_class" = "/area", "field" = "active_firelocks", "action" = "append_unique"),
		list("name" = "area_active_firelocks_f", "kind" = "field", "holder_class" = "/area", "field" = "active_firelocks", "action" = "set_or_merge_list"),
		list("name" = "area_firealarms", "kind" = "list", "holder_class" = "/area", "field" = "firealarms", "action" = "append_unique"),
		list("name" = "area_firealarms_f", "kind" = "field", "holder_class" = "/area", "field" = "firealarms", "action" = "set_or_merge_list"),
		list("name" = "area_cameras", "kind" = "list", "holder_class" = "/area", "field" = "cameras", "action" = "append_unique"),
		list("name" = "area_cameras_f", "kind" = "field", "holder_class" = "/area", "field" = "cameras", "action" = "set_or_merge_list"),
		list("name" = "area_apc_field", "kind" = "field", "holder_class" = "/area", "field" = "apc", "action" = "set_if_empty"),
	)

/// Materialize a cached /atom/movable/immerse_overlay flyweight on an existing /datum/element/immerse
/// during handover COA (blending the element's static immerse icon first if the live world is cold).
/datum/element/immerse/proc/rd_ho_ensure_vis_overlay(overlay_key)
	if(!istext(overlay_key))
		return null
	if(generated_visual_overlays[overlay_key])
		return generated_visual_overlays[overlay_key]
	if(!icon || !icon_state || !mask_icon)
		return null
	var/icon_key = "[icon]-[icon_state]-[mask_icon]"
	var/icon/immerse_icon = generated_immerse_icons[icon_key]
	if(!immerse_icon)
		immerse_icon = icon(icon, icon_state)
		var/icon/sub_mask = icon('icons/effects/effects.dmi', mask_icon)
		immerse_icon.Blend(sub_mask, ICON_MULTIPLY)
		immerse_icon = fcopy_rsc(immerse_icon)
		generated_immerse_icons[icon_key] = immerse_icon
	var/is_below_water = ""
	var/dims_text = overlay_key
	if(findtext(overlay_key, "underwater-") == 1)
		is_below_water = "underwater-"
		dims_text = copytext(overlay_key, length("underwater-") + 1)
	var/list/parts = splittext(dims_text, "x")
	if(length(parts) != 2)
		return null
	var/width = text2num(parts[1]) || ICON_SIZE_X
	var/height = text2num(parts[2]) || ICON_SIZE_Y
	return generate_vis_overlay(width, height, is_below_water)

/// Create any missing DM-constructed world singletons requested by rd_ho_prepare before install.
/// Returns list of freshly constructed /datum/element instances so install can copy their config fields.
/proc/rd_ho_prepare_singletons(list/missing)
	var/list/created_elements = list()
	if(!islist(missing))
		return created_elements

	for(var/area_text in missing["areas"])
		var/area_type = text2path(area_text)
		if(ispath(area_type, /area) && !GLOB.areas_by_type[area_type])
			new area_type(null)

	for(var/mat_text in missing["materials"])
		var/mat_type = text2path(mat_text)
		if(ispath(mat_type, /datum/material) && !SSmaterials.materials[mat_type])
			SSmaterials._GetMaterialRef(list(mat_type))

	for(var/list/mc as anything in missing["material_combos"])
		var/list/decl = list()
		for(var/list/pair as anything in mc["entries"])
			var/mtype = text2path(pair[1])
			var/mid = pair[2]
			var/amt = pair[3]
			var/datum/material/mat = (mid && SSmaterials.materials?[mid]) || (ispath(mtype, /datum/material) ? SSmaterials._GetMaterialRef(list(mtype)) : null)
			if(mat)
				decl[mat] = amt
		if(length(decl))
			SSmaterials.FindOrCreateMaterialCombo(decl)

	if(missing["fantasy_affixes"])
		var/obj/item/tmp_item = new()
		tmp_item.AddComponent(/datum/component/fantasy, 1, list())
		qdel(tmp_item)

	if(missing["orion_events"])
		var/obj/machinery/computer/arcade/orion_trail/tmp_orion = new(null)
		qdel(tmp_orion)

	if(missing["chameleon_outfits"])
		var/datum/action/chameleon_outfit/tmp_cham = new()
		qdel(tmp_cham)

	if(missing["rpd_pipe_recipes"])
		var/obj/item/pipe_dispenser/tmp_rpd = new(null)
		qdel(tmp_rpd)

	for(var/freq_text in missing["radio_frequencies"])
		var/freq_num = text2num("[freq_text]")
		if(isnum(freq_num))
			SSradio.return_frequency(freq_num)

	for(var/hns_text in missing["human_npc_singletons"])
		var/hns_type = text2path(hns_text)
		if(ispath(hns_type, /datum) && !GLOB.human_npc_singletons[hns_type])
			human_npc_singleton(hns_type)

	for(var/list/sp as anything in missing["shared_particles"])
		var/key = sp["key"]
		var/ptype = text2path(sp["particle_type"])
		var/pflags = sp["particle_flags"] || NONE
		var/need_pool = max(1, text2num("[sp["pool_size"]]") || 1)
		if(!key || !ispath(ptype, /particles))
			continue
		if(!GLOB.shared_particles[key])
			var/list/holders = list()
			for(var/i in 1 to need_pool)
				holders += new /obj/effect/abstract/shared_particle_holder(null, ptype, pflags)
			GLOB.shared_particles[key] = list(holders, 0)
		else
			var/list/holders = GLOB.shared_particles[key][1]
			while(length(holders) < need_pool)
				holders += new /obj/effect/abstract/shared_particle_holder(null, ptype, pflags)

	for(var/list/el as anything in missing["elements"])
		var/elem_type = text2path(el["class"])
		var/raw_key = el["key"]
		if(!ispath(elem_type, /datum/element) || isnull(raw_key))
			continue
		var/actual_key = raw_key
		if(islist(raw_key) && raw_key["type"])
			actual_key = text2path(raw_key["type"])
		if(!actual_key || SSdcs.elements_by_type[actual_key])
			continue
		var/datum/element/created = new elem_type()
		SSdcs.elements_by_type[actual_key] = created
		created_elements += created

	for(var/list/io as anything in missing["immerse_overlays"])
		var/datum/element/immerse/elem = io["element"]
		if(!istype(elem) && io["element_key"])
			var/ekey = io["element_key"]
			if(islist(ekey) && ekey["type"])
				ekey = text2path(ekey["type"])
			if(ekey)
				elem = SSdcs.elements_by_type[ekey]
		var/okey = io["overlay_key"]
		if(istype(elem) && istext(okey))
			elem.rd_ho_ensure_vis_overlay(okey)

	return created_elements

/// Re-join installed /datum/timedevent timers through SStimer's real bucketJoin() API.
/proc/rd_ho_join_timers(list/timers, datum/rd_planet_plan/budget)
	var/joined = 0
	var/stride = 0
	for(var/datum/timedevent/timer as anything in timers)
		if(!(++stride & 31))
			budget?.check_budget()
		if(QDELETED(timer) || timer.spent || !timer.callBack)
			continue
		var/datum/controller/subsystem/timer/ss = timer.timer_subsystem || SStimer
		timer.timer_subsystem = ss
		timer.next = null
		timer.prev = null
		timer.bucket_pos = -1
		timer.bucket_joined = FALSE
		if(!(timer.flags & TIMER_CLIENT_TIME))
			var/floor_time = max(world.time, ss.head_offset)
			if(timer.timeToRun < floor_time)
				timer.timeToRun = floor_time + world.tick_lag
		if((timer.flags & TIMER_UNIQUE) && timer.hash)
			ss.hashes[timer.hash] = timer
		if((timer.flags & TIMER_STOPPABLE) && timer.id)
			ss.timer_id_dict[timer.id] = timer
		timer.bucketJoin()
		joined++
	return joined

/// Re-join installed /datum/move_loop loops through their movement subsystem's queue_loop() API.
/proc/rd_ho_join_move_loops(list/loops, datum/rd_planet_plan/budget)
	var/joined = 0
	var/stride = 0
	for(var/datum/move_loop/loop as anything in loops)
		if(!(++stride & 31))
			budget?.check_budget()
		if(QDELETED(loop))
			continue
		if(!(loop.status & MOVELOOP_STATUS_QUEUED))
			continue
		var/datum/controller/subsystem/movement/ss = loop.controller || SSmovement
		loop.controller = ss
		loop.status &= ~MOVELOOP_STATUS_QUEUED
		loop.queued_time = null
		if(loop.timer < world.time + world.tick_lag)
			loop.timer = world.time + world.tick_lag
		ss.queue_loop(loop)
		joined++
	return joined

/// Re-join installed movables into SSspatial_grid and rebuild AI controller spatial cell trackers.
/proc/rd_ho_join_spatial(list/movables, list/ai_controllers, datum/rd_planet_plan/budget)
	var/entered = 0
	var/stride = 0
	for(var/atom/movable/thing as anything in movables)
		if(!(++stride & 31))
			budget?.check_budget()
		if(QDELETED(thing) || !thing.spatial_grid_key)
			continue
		if(!SSspatial_grid.spatial_grid_categories[thing.spatial_grid_key])
			SSspatial_grid.spatial_grid_categories[thing.spatial_grid_key] = splittext(thing.spatial_grid_key, "-")
		var/turf/where = get_turf(thing)
		if(where)
			SSspatial_grid.enter_cell(thing, where)
			entered++
	var/ai_bound = 0
	stride = 0
	for(var/datum/ai_controller/ai as anything in ai_controllers)
		if(!(++stride & 15))
			budget?.check_budget()
		if(QDELETED(ai))
			continue
		if(ai.our_cells)
			ai.our_cells.member_cells = list()
		ai.set_new_cells()
		ai_bound++
	return list("entered" = entered, "ai_controllers" = ai_bound)

/// Full fail-closed ruin install: prepare -> DM singletons -> border air detach -> native install
/// -> DM semantic joins -> border air/smoothing/lighting/ceiling finish.
/// If refused at prepare or install, returns list("ok" = FALSE, "refused" = TRUE, ...) without
/// leaving partial ruin state in the live world.
/proc/rd_ho_install_ruin(file, turf/corner, datum/map_template/ruin/ruin, list/anchors, list/extra_spec)
	var/list/rect = list(corner.x, corner.y, corner.z, ruin.width, ruin.height)
	var/list/rules = extra_spec?["rules"] || rd_ho_ruin_rules()
	var/list/allow_pos = extra_spec?["allow_positional"] || rd_ho_allow_positional()
	var/list/prep_spec = list(
		"rects" = list(rect),
		"file" = file,
		"rules" = rules,
		"allow_positional" = allow_pos,
		"anchors" = anchors,
	)
	var/prep_txt = RD_CALL("rd_ho_prepare")(prep_spec)
	var/list/prep = istext(prep_txt) ? json_decode(prep_txt) : null
	if(!islist(prep) || prep["refused"])
		return list("ok" = FALSE, "refused" = TRUE, "stage" = "prepare", "prepare" = prep)

	var/list/created_elements = list()
	for(var/coa_round in 1 to 3)
		if(!prep["needs_dm_singletons"])
			break
		var/list/newly_created = rd_ho_prepare_singletons(prep["missing_singletons"])
		created_elements += newly_created
		var/list/prep2_spec = prep_spec.Copy()
		prep2_spec["coa_new_elements"] = newly_created
		prep_txt = RD_CALL("rd_ho_prepare")(prep2_spec)
		prep = istext(prep_txt) ? json_decode(prep_txt) : null
		if(!islist(prep) || prep["refused"])
			return list("ok" = FALSE, "refused" = TRUE, "stage" = "prepare_post_coa", "prepare" = prep)
		if(!length(newly_created) && !length(prep["missing_singletons"]?["areas"]) && !length(prep["missing_singletons"]?["materials"]) && !length(prep["missing_singletons"]?["material_combos"]) && !prep["missing_singletons"]?["fantasy_affixes"] && !prep["missing_singletons"]?["orion_events"] && !prep["missing_singletons"]?["chameleon_outfits"] && !prep["missing_singletons"]?["rpd_pipe_recipes"] && !length(prep["missing_singletons"]?["radio_frequencies"]) && !length(prep["missing_singletons"]?["immerse_overlays"]) && !length(prep["missing_singletons"]?["human_npc_singletons"]) && !length(prep["missing_singletons"]?["shared_particles"]))
			break

	// Pre-install border air detach on perimeter + noop turfs (leaving already-exact interior turfs intact).
	var/list/to_rebuild = SSair.adjacent_rebuild
	var/list/border_turfs = CORNER_BLOCK_OFFSET(corner, ruin.width + 2, ruin.height + 2, -1, -1)
	var/minx = corner.x
	var/miny = corner.y
	var/maxx = corner.x + ruin.width - 1
	var/maxy = corner.y + ruin.height - 1
	var/list/noop_offsets = rd_ho_template_noop_offsets(ruin)
	var/list/noop_set = list()
	for(var/list/no as anything in noop_offsets)
		var/turf/nt = locate(minx + no[1], miny + no[2], corner.z)
		if(nt)
			noop_set[nt] = TRUE
	var/list/edge_turfs = list()
	for(var/turf/border_turf as anything in border_turfs)
		var/is_edge = (border_turf.x <= minx || border_turf.x >= maxx || border_turf.y <= miny || border_turf.y >= maxy || noop_set[border_turf])
		if(!is_edge)
			for(var/turf/adj as anything in RANGE_TURFS(1, border_turf))
				if(noop_set[adj])
					is_edge = TRUE
					break
		if(!is_edge)
			continue
		edge_turfs += border_turf
		SSair.remove_from_active(border_turf)
		to_rebuild -= border_turf
		for(var/turf/sub_turf as anything in border_turf.atmos_adjacent_turfs)
			sub_turf.atmos_adjacent_turfs?.Remove(border_turf)
		border_turf.atmos_adjacent_turfs?.Cut()

	var/native_light = !!SSlighting.rd_native
	var/renderer_owned = native_light && !!SSlighting.rd_renderer_owned
	for(var/turf/old_tile as anything in block(corner, locate(maxx, maxy, corner.z)))
		if(!noop_set[old_tile])
			rd_ho_scrub_replaced_turf(old_tile, native_light, renderer_owned)

	var/list/inst_spec = list(
		"rects" = list(rect),
		"file" = file,
		"time" = world.time,
		"time_fields" = rd_ho_time_fields(),
		"rules" = rules,
		"allow_positional" = allow_pos,
		"anchors" = anchors,
		"return_assoc" = TRUE,
		"coa_new_elements" = created_elements,
	)
	if(extra_spec)
		for(var/k in extra_spec)
			if(!(k in inst_spec))
				inst_spec[k] = extra_spec[k]

	var/list/res = RD_CALL("rd_ho_install")(inst_spec)
	if(!islist(res) || !res["ok"])
		// Pre-flight refusal before any live mutation: restore detached border air.
		for(var/turf/border_turf as anything in edge_turfs)
			border_turf.air_update_turf(TRUE, TRUE)
		return list(
			"ok" = FALSE,
			"refused" = TRUE,
			"stage" = "install",
			"prepare" = prep,
			"install" = islist(res) && istext(res["report"]) ? json_decode(res["report"]) : res,
		)

	var/list/install_report = json_decode(res["report"])

	// --- Semantic joins ---
	var/list/replaced_set = list()
	for(var/turf/rt as anything in res["replaced_turfs"])
		replaced_set[rt] = TRUE

	var/list/touched_areas = list()
	for(var/area/A as anything in res["areas"])
		A.turfs_by_zlevel = list()
		A.turfs_to_uncontain_by_zlevel = list()
		touched_areas |= A
	for(var/list/ov as anything in res["area_overrides"])
		var/turf/tile = ov[1]
		var/area/old_area = ov[2]
		var/area/new_area = ov[3]
		if(old_area && new_area && old_area != new_area)
			LISTASSERTLEN(old_area.turfs_to_uncontain_by_zlevel, tile.z, list())
			LISTASSERTLEN(new_area.turfs_by_zlevel, tile.z, list())
			old_area.turfs_to_uncontain_by_zlevel[tile.z] += tile
			new_area.turfs_by_zlevel[tile.z] += tile
			if(!replaced_set[tile])
				tile.on_change_area(old_area, new_area)
			touched_areas |= new_area
			touched_areas |= old_area
	if(length(touched_areas))
		SSmapping.reg_in_areas_in_z(touched_areas)
		require_area_resort()

	var/timers_joined = rd_ho_join_timers(res["timers"])
	var/move_loops_joined = rd_ho_join_move_loops(res["move_loops"])
	var/list/spatial_joined = rd_ho_join_spatial(res["spatial_movables"], res["ai_controllers"])

	for(var/datum/alarm_listener/al as anything in res["alarm_listeners"])
		if(QDELETED(al))
			continue
		if(islist(al.allowed_z_levels))
			al.allowed_z_levels = list(corner.z)
		else
			al.allowed_areas = GLOB.the_station_areas + typesof(/area/mine)

	var/cameras_joined = 0
	for(var/obj/machinery/camera/cam as anything in res["cameras"])
		if(!QDELETED(cam))
			GLOB.cameranet.addCamera(cam)
			cameras_joined++

	var/telecomms_joined = 0
	for(var/obj/machinery/telecomms/tc as anything in res["telecomms"])
		if(!QDELETED(tc))
			if(!islist(tc.links))
				tc.links = list()
			if(length(tc.autolinkers))
				var/list/connected_zs = SSmapping.get_connected_levels(get_turf(tc))
				for(var/obj/machinery/telecomms/other_tc as anything in GLOB.telecomm_machines)
					if(other_tc == tc)
						continue
					var/turf/their_home = get_turf(other_tc)
					if(!their_home)
						continue
					if(!(tc.long_range_link && other_tc.long_range_link) && !(GET_CARDINAL_DIST(tc, other_tc) <= 20 || (their_home.z in connected_zs)))
						continue
					if(!length(other_tc.autolinkers & tc.autolinkers))
						continue
					tc.add_new_link(other_tc)
				telecomms_joined++

	var/list/sp_uses = res["shared_particle_uses"]
	if(islist(sp_uses))
		for(var/key in sp_uses)
			if(GLOB.shared_particles[key])
				GLOB.shared_particles[key][2] += sp_uses[key]

	for(var/datum/material/mat as anything in res["bespoke_materials"])
		if(!QDELETED(mat))
			SEND_SIGNAL(SSmaterials, COMSIG_MATERIALS_INIT_MAT, mat)

	for(var/datum/component/material_container/mc as anything in res["material_containers"])
		if(!QDELETED(mc) && islist(mc.materials) && islist(mc.allowed_materials))
			for(var/datum/material/mat as anything in mc.allowed_materials)
				if(istype(mat) && isnull(mc.materials[mat]))
					mc.materials[mat] = 0

	for(var/obj/machinery/air_sensor/sensor as anything in res["air_sensors"])
		if(!QDELETED(sensor) && sensor.chamber_id && sensor.id_tag && !GLOB.map_loaded_sensors[sensor.chamber_id])
			GLOB.map_loaded_sensors[sensor.chamber_id] = sensor.id_tag

	if(SSlighting.rd_native)
		for(var/datum/component/overlay_lighting/glow as anything in res["overlay_lights"])
			if(QDELETED(glow))
				continue
			glow.rd_overlay_origin = null
			glow.rd_overlay_reach = null
			if(glow.current_holder?.affected_dynamic_lights?[glow])
				var/turf/glow_origin = get_turf(glow.current_holder)
				if(glow_origin)
					glow.rd_watch_overlay(glow_origin)

	// --- Post-install border work (air, smoothing, lighting edge wakeups, levelupdate, ceiling) ---
	var/list/reused_lights = list()
	for(var/turf/rt as anything in res["replaced_turfs"])
		if(renderer_owned)
			if(rt.rd_light_receiver())
				reused_lights[rt] = TRUE
		else
			var/datum/lighting_object/light = rt.lighting_object
			if(!QDELETED(light) && light.affected_turf == rt)
				reused_lights[rt] = TRUE
				if(!SSlighting.rd_native && !light.needs_update)
					light.update()

	for(var/turf/affected_turf as anything in edge_turfs)
		if(SSair.initialized && SSair.adjacent_rebuild[affected_turf] == NORMAL_TURF)
			SSair.adjacent_rebuild -= affected_turf
		if(length(reused_lights))
			if(isspaceturf(affected_turf) || affected_turf.ambient_bleed_area())
				affected_turf.rd_wake_ruin_edge_light(reused_lights)
		var/on_outer_ring = affected_turf.x < minx || affected_turf.x > maxx || affected_turf.y < miny || affected_turf.y > maxy
		if(on_outer_ring || !replaced_set[affected_turf])
			QUEUE_SMOOTH(affected_turf)
			affected_turf.levelupdate()
			if(!replaced_set[affected_turf] && length(affected_turf.opacity_sources))
				affected_turf.recalculate_directional_opacity()
		else if(!isnull(affected_turf.smoothing_junction) && (affected_turf.x == minx || affected_turf.x == maxx || affected_turf.y == miny || affected_turf.y == maxy))
			QUEUE_SMOOTH(affected_turf)
		if(SSlighting.rd_native && isspaceturf(affected_turf))
			var/turf/open/space/sky = affected_turf
			sky.update_starlight()
		affected_turf.immediate_calculate_adjacent_turfs()
		if(isopenturf(affected_turf))
			var/turf/open/ot = affected_turf
			if(ot.excited)
				SSair.active_turfs |= ot
			else if(on_outer_ring)
				SSair.add_to_active(ot)

	if(ruin.has_ceiling)
		ruin.generate_ceiling(ruin.get_affected_turfs(corner, FALSE))

	return list(
		"ok" = TRUE,
		"refused" = FALSE,
		"prepare" = prep,
		"install" = install_report,
		"joins" = list(
			"timers" = timers_joined,
			"move_loops" = move_loops_joined,
			"spatial_entered" = spatial_joined["entered"],
			"ai_controllers" = spatial_joined["ai_controllers"],
			"cameras" = cameras_joined,
			"telecomms" = telecomms_joined,
			"areas" = length(touched_areas),
			"area_overrides" = length(res["area_overrides"]),
		),
	)
