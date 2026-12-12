# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `rails
# db:schema:load`. When creating a new database, `rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema.define(version: 2026_12_11_120000) do

  # These are extensions that must be enabled in order to support this database
  enable_extension "plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.bigint "byte_size", null: false
    t.string "checksum", null: false
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "alignments", force: :cascade do |t|
    t.string "api_index", null: false
    t.string "name", null: false
    t.string "abbreviation"
    t.text "desc"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["api_index"], name: "index_alignments_on_api_index", unique: true
  end

  create_table "assistente_configuracoes", force: :cascade do |t|
    t.text "personalidade"
    t.bigint "updated_by_id"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
  end

  create_table "assistente_mensagens", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "role", null: false
    t.text "content", null: false
    t.string "assinatura"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["user_id", "id"], name: "index_assistente_mensagens_on_user_id_and_id"
  end

  create_table "assistente_usos", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "modelo", null: false
    t.integer "input_tokens", default: 0, null: false
    t.integer "output_tokens", default: 0, null: false
    t.integer "cache_read_tokens", default: 0, null: false
    t.integer "cache_creation_tokens", default: 0, null: false
    t.string "stop_reason"
    t.integer "tamanho_da_pergunta", default: 0, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "tipo", default: "chat", null: false
    t.index ["user_id", "created_at"], name: "index_assistente_usos_on_user_id_and_created_at"
    t.index ["user_id", "tipo", "created_at"], name: "index_assistente_usos_on_user_id_and_tipo_and_created_at"
  end

  create_table "backgrounds", force: :cascade do |t|
    t.string "api_index", null: false
    t.string "name", null: false
    t.string "feature_name"
    t.text "feature_desc"
    t.text "data_json"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.jsonb "rules", default: {}, null: false
    t.string "parent_api_index"
    t.boolean "published", default: true, null: false
    t.index ["api_index"], name: "index_backgrounds_on_api_index", unique: true
    t.index ["parent_api_index"], name: "index_backgrounds_on_parent_api_index"
    t.index ["published"], name: "index_backgrounds_on_published"
  end

  create_table "basic_npcs", force: :cascade do |t|
    t.string "slug", null: false
    t.string "name", null: false
    t.string "role"
    t.text "notes"
    t.integer "hp", default: 10, null: false
    t.integer "ac", default: 10, null: false
    t.integer "initiative_bonus", default: 0, null: false
    t.jsonb "speed_modes", default: {}
    t.jsonb "stats", default: {}
    t.jsonb "attacks", default: []
    t.bigint "token_map_asset_id"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.integer "token_size", default: 1, null: false
    t.index ["slug"], name: "index_basic_npcs_on_slug", unique: true
    t.index ["token_map_asset_id"], name: "index_basic_npcs_on_token_map_asset_id"
  end

  create_table "battle_maps", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "group_id"
    t.string "name", null: false
    t.integer "width", null: false
    t.integer "height", null: false
    t.integer "cell_size_px", default: 32, null: false
    t.jsonb "cells", default: [], null: false
    t.jsonb "tokens", default: [], null: false
    t.jsonb "fog"
    t.text "background_image_url"
    t.float "grid_opacity", default: 1.0
    t.integer "schema_version", default: 1, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.jsonb "walls", default: [], null: false
    t.string "fog_mode", default: "hidden_cells", null: false
    t.jsonb "measurements", default: [], null: false
    t.jsonb "drawings", default: [], null: false
    t.jsonb "player_permissions", default: {"pencil"=>false, "measure"=>true}, null: false
    t.float "background_image_offset_x", default: 0.0, null: false
    t.float "background_image_offset_y", default: 0.0, null: false
    t.string "distance_display_unit", default: "m", null: false
    t.decimal "cell_world_ft", precision: 6, scale: 2, default: "5.0", null: false
    t.jsonb "aoe_placements", default: [], null: false
    t.integer "background_image_pixel_width"
    t.integer "background_image_pixel_height"
    t.jsonb "layers", default: [], null: false
    t.jsonb "terrain_layers", default: [], null: false
    t.jsonb "stamps", default: [], null: false
    t.jsonb "paths", default: [], null: false
    t.jsonb "map_effects", default: {}, null: false
    t.string "map_kind", default: "battle", null: false
    t.jsonb "dropped_projectiles", default: [], null: false
    t.text "background_thumbnail"
    t.float "grid_lines_opacity", default: 1.0
    t.jsonb "regions", default: [], null: false
    t.boolean "public_listed", default: false, null: false
    t.boolean "public_main", default: false, null: false
    t.string "armazenamento", default: "inteiro", null: false
    t.bigint "semente"
    t.bigint "setor_id"
    t.integer "versao_do_gerador"
    t.integer "versao_dos_biomas"
    t.bigint "servidor_id"
    t.jsonb "recursos", default: {}, null: false
    t.index ["group_id", "updated_at"], name: "index_battle_maps_on_group_id_and_updated_at"
    t.index ["group_id"], name: "index_battle_maps_on_group_id"
    t.index ["public_listed"], name: "index_battle_maps_on_public_listed", where: "public_listed"
    t.index ["servidor_id"], name: "index_battle_maps_on_servidor_id", unique: true
    t.index ["setor_id"], name: "index_battle_maps_on_setor_id"
    t.index ["user_id", "updated_at"], name: "index_battle_maps_on_user_id_and_updated_at"
    t.index ["user_id"], name: "index_battle_maps_on_user_id"
  end

  create_table "bug_reports", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "title", null: false
    t.text "description", null: false
    t.text "steps_to_reproduce"
    t.integer "severity", default: 0, null: false
    t.integer "status", default: 0, null: false
    t.jsonb "context", default: {}, null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.integer "kind", default: 0, null: false
    t.index ["kind"], name: "index_bug_reports_on_kind"
    t.index ["severity"], name: "index_bug_reports_on_severity"
    t.index ["status"], name: "index_bug_reports_on_status"
    t.index ["user_id", "created_at"], name: "index_bug_reports_on_user_id_and_created_at"
    t.index ["user_id"], name: "index_bug_reports_on_user_id"
  end

  create_table "campaign_notes", force: :cascade do |t|
    t.bigint "group_id", null: false
    t.bigint "schedule_id"
    t.bigint "user_id", null: false
    t.string "title", default: "", null: false
    t.text "body", default: "", null: false
    t.integer "kind", default: 0, null: false
    t.integer "visibility", default: 0, null: false
    t.boolean "pinned", default: false, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["group_id", "kind"], name: "index_campaign_notes_on_group_id_and_kind"
    t.index ["group_id", "pinned"], name: "index_campaign_notes_on_group_id_and_pinned"
    t.index ["group_id", "updated_at"], name: "index_campaign_notes_on_group_id_and_updated_at"
    t.index ["group_id"], name: "index_campaign_notes_on_group_id"
    t.index ["schedule_id"], name: "index_campaign_notes_on_schedule_id"
    t.index ["user_id"], name: "index_campaign_notes_on_user_id"
  end

  create_table "campanhas", force: :cascade do |t|
    t.bigint "mundo_id", null: false
    t.bigint "regiao_id", null: false
    t.string "chave", null: false
    t.string "nome", null: false
    t.string "ameaca", null: false
    t.string "etapa", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["mundo_id", "chave"], name: "index_campanhas_on_mundo_id_and_chave", unique: true
    t.index ["regiao_id"], name: "index_campanhas_on_regiao_id"
  end

  create_table "channel_memberships", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "channel_id", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["channel_id"], name: "index_channel_memberships_on_channel_id"
    t.index ["user_id", "channel_id"], name: "idx_channel_memberships_unique", unique: true
    t.index ["user_id"], name: "index_channel_memberships_on_user_id"
  end

  create_table "channels", force: :cascade do |t|
    t.string "name", null: false
    t.string "slug", null: false
    t.integer "kind", default: 0, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["slug"], name: "index_channels_on_slug", unique: true
  end

  create_table "character_dm_level_unlocks", force: :cascade do |t|
    t.bigint "character_id", null: false
    t.bigint "unlocked_by_user_id", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["character_id"], name: "index_character_dm_level_unlocks_on_character_id", unique: true
    t.index ["unlocked_by_user_id"], name: "index_character_dm_level_unlocks_on_unlocked_by_user_id"
  end

  create_table "characters", force: :cascade do |t|
    t.string "name"
    t.text "background"
    t.bigint "user_id", null: false
    t.bigint "group_id"
    t.integer "status", default: 0, null: false
    t.integer "current_step"
    t.jsonb "draft_data", default: {}
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.text "dm_notes"
    t.index ["group_id"], name: "index_characters_on_group_id"
    t.index ["user_id"], name: "index_characters_on_user_id"
  end

  create_table "characters_features", force: :cascade do |t|
    t.bigint "character_id", null: false
    t.bigint "feature_id", null: false
    t.string "source"
    t.integer "level"
    t.string "source_type"
    t.bigint "source_id"
    t.integer "gained_at_level"
    t.boolean "show", default: true, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["character_id", "feature_id", "show"], name: "idx_char_features_show"
    t.index ["character_id", "feature_id"], name: "idx_char_features_unique", unique: true
    t.index ["character_id"], name: "index_characters_features_on_character_id"
    t.index ["feature_id"], name: "index_characters_features_on_feature_id"
    t.index ["source_type", "source_id"], name: "idx_char_features_source"
  end

  create_table "class_levels", force: :cascade do |t|
    t.bigint "klass_id", null: false
    t.integer "level"
    t.integer "prof_bonus"
    t.integer "ability_score_bonuses"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["klass_id", "level"], name: "index_class_levels_on_klass_id_and_level", unique: true
    t.index ["klass_id"], name: "index_class_levels_on_klass_id"
  end

  create_table "class_levels_features", id: false, force: :cascade do |t|
    t.bigint "class_level_id", null: false
    t.bigint "feature_id", null: false
    t.index ["class_level_id", "feature_id"], name: "index_class_levels_features_on_class_level_and_feature", unique: true
    t.index ["feature_id"], name: "index_class_levels_features_on_feature_id"
  end

  create_table "combat_combatants", force: :cascade do |t|
    t.bigint "combat_state_id", null: false
    t.string "combatable_type", null: false
    t.bigint "combatable_id", null: false
    t.string "name", null: false
    t.integer "initiative"
    t.integer "initiative_bonus", default: 0, null: false
    t.integer "position", null: false
    t.integer "hp_current", default: 0, null: false
    t.integer "hp_max", default: 0, null: false
    t.integer "ac", default: 10, null: false
    t.integer "temp_hp", default: 0, null: false
    t.boolean "is_delayed", default: false, null: false
    t.boolean "is_concentrating", default: false, null: false
    t.string "concentration_spell"
    t.boolean "is_stabilized", default: false, null: false
    t.boolean "is_dead", default: false, null: false
    t.jsonb "conditions", default: [], null: false
    t.jsonb "actions_used", default: {"action"=>false, "movement"=>false, "reaction"=>false, "bonus_action"=>false}, null: false
    t.jsonb "death_saves", default: {"failures"=>0, "successes"=>0}, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.integer "tie_break_dex", default: 10, null: false
    t.jsonb "turn_state", default: {}, null: false
    t.integer "turn_state_rev", default: 0, null: false
    t.index ["combat_state_id", "position"], name: "index_combat_combatants_on_state_and_position", unique: true
    t.index ["combat_state_id"], name: "index_combat_combatants_on_combat_state_id"
    t.index ["combatable_type", "combatable_id"], name: "index_combat_combatants_on_combatable"
    t.index ["combatable_type", "combatable_id"], name: "index_combat_combatants_on_combatable_type_and_combatable_id"
  end

  create_table "combat_npcs", force: :cascade do |t|
    t.bigint "schedule_id", null: false
    t.string "name", null: false
    t.integer "hp_current", default: 0, null: false
    t.integer "hp_max", default: 0, null: false
    t.integer "ac", default: 10, null: false
    t.integer "base_ac"
    t.integer "speed"
    t.string "cr"
    t.integer "proficiency_bonus"
    t.string "monster_id"
    t.jsonb "stats", default: {}, null: false
    t.jsonb "saving_throws", default: {}, null: false
    t.jsonb "skills", default: {}, null: false
    t.jsonb "attacks", default: [], null: false
    t.jsonb "equipment", default: {}, null: false
    t.text "notes", default: "", null: false
    t.datetime "defeated_at"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.jsonb "resistances", default: [], null: false
    t.jsonb "damage_immunities", default: [], null: false
    t.jsonb "damage_vulnerabilities", default: [], null: false
    t.jsonb "condition_immunities", default: [], null: false
    t.jsonb "legendary_actions", default: [], null: false
    t.jsonb "lair_actions", default: [], null: false
    t.bigint "owner_character_id"
    t.jsonb "speed_modes", default: {}, null: false
    t.string "token_image_url"
    t.jsonb "special_actions", default: []
    t.integer "token_size"
    t.bigint "basic_npc_id"
    t.bigint "source_npc_id"
    t.index ["basic_npc_id"], name: "index_combat_npcs_on_basic_npc_id"
    t.index ["owner_character_id"], name: "index_combat_npcs_on_owner_character_id"
    t.index ["schedule_id"], name: "index_combat_npcs_on_schedule_id"
    t.index ["schedule_id"], name: "index_combat_npcs_on_schedule_id_alive", where: "(defeated_at IS NULL)"
    t.index ["source_npc_id"], name: "index_combat_npcs_on_source_npc_id"
  end

  create_table "combat_states", force: :cascade do |t|
    t.bigint "schedule_id", null: false
    t.boolean "active", default: false, null: false
    t.integer "round", default: 0, null: false
    t.integer "current_turn_index", default: 0, null: false
    t.datetime "started_at"
    t.datetime "ended_at"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.jsonb "movement_ledger", default: [], null: false
    t.jsonb "active_interaction"
    t.index ["schedule_id"], name: "index_combat_states_on_schedule_id", unique: true
  end

  create_table "companion_templates", force: :cascade do |t|
    t.string "slug", null: false
    t.string "name", null: false
    t.string "companion_type", null: false
    t.string "origin", default: "purchased", null: false
    t.string "origin_spell_id"
    t.string "origin_class_feature"
    t.string "creature_type"
    t.string "size"
    t.integer "ac"
    t.integer "hp_max"
    t.string "speed"
    t.integer "prof_bonus", default: 2
    t.integer "carry_capacity"
    t.jsonb "stats", default: {}
    t.jsonb "attacks", default: []
    t.jsonb "special_actions", default: []
    t.jsonb "flags", default: {}
    t.text "description"
    t.string "source"
    t.text "tags", default: [], array: true
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.text "skill_proficiencies", default: [], array: true
    t.text "save_proficiencies", default: [], array: true
    t.jsonb "speed_modes", default: {}
    t.bigint "token_map_asset_id"
    t.index ["companion_type"], name: "index_companion_templates_on_companion_type"
    t.index ["slug"], name: "index_companion_templates_on_slug", unique: true
    t.index ["token_map_asset_id"], name: "index_companion_templates_on_token_map_asset_id"
  end

  create_table "crafting_recipe_ingredients", force: :cascade do |t|
    t.bigint "crafting_recipe_id", null: false
    t.bigint "ingredient_item_id"
    t.bigint "spell_id"
    t.string "raw_text"
    t.decimal "quantity", precision: 10, scale: 2, default: "1.0", null: false
    t.string "unit", default: "un", null: false
    t.integer "alternative_group"
    t.boolean "is_choice", default: false, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["crafting_recipe_id"], name: "index_crafting_recipe_ingredients_on_crafting_recipe_id"
    t.index ["ingredient_item_id"], name: "index_crafting_recipe_ingredients_on_ingredient_item_id"
    t.index ["spell_id"], name: "index_crafting_recipe_ingredients_on_spell_id"
  end

  create_table "crafting_recipes", force: :cascade do |t|
    t.bigint "result_item_id", null: false
    t.string "craft", default: "alchemy", null: false
    t.integer "dc"
    t.decimal "days", precision: 8, scale: 2
    t.decimal "craft_cost_gp", precision: 12, scale: 2
    t.string "processes", default: [], array: true
    t.jsonb "scaling", default: {}
    t.string "source"
    t.text "notes"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "tool_api_index"
    t.string "estacao"
    t.integer "tempo_s"
    t.index ["craft"], name: "index_crafting_recipes_on_craft"
    t.index ["estacao"], name: "index_crafting_recipes_on_estacao"
    t.index ["result_item_id"], name: "index_crafting_recipes_on_result_item_id", unique: true
  end

  create_table "date_dimensions", force: :cascade do |t|
    t.date "date"
    t.integer "year"
    t.integer "month"
    t.integer "day"
    t.integer "day_of_week"
    t.string "day_name"
    t.boolean "is_weekend"
    t.boolean "available"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["date"], name: "idx_date_dimensions_unique_date", unique: true
  end

  create_table "diary_entries", force: :cascade do |t|
    t.bigint "character_id", null: false
    t.bigint "schedule_id"
    t.string "title", default: "", null: false
    t.text "content", default: "", null: false
    t.string "font_family", default: "Caveat", null: false
    t.integer "font_size", default: 16, null: false
    t.string "text_color", default: "#3e2723", null: false
    t.string "page_color", default: "#f5e6d3", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["character_id", "updated_at"], name: "index_diary_entries_on_character_id_and_updated_at"
    t.index ["character_id"], name: "index_diary_entries_on_character_id"
    t.index ["schedule_id"], name: "index_diary_entries_on_schedule_id"
  end

  create_table "feats", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.text "prerequisites"
    t.text "ability_bonuses"
    t.text "proficiency_bonuses"
    t.text "features"
    t.string "api_index"
    t.json "special_rules"
    t.json "cantrips"
    t.json "spells"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["api_index"], name: "index_feats_on_api_index"
    t.index ["name"], name: "index_feats_on_name", unique: true
  end

  create_table "features", force: :cascade do |t|
    t.string "api_index", null: false
    t.string "name", null: false
    t.integer "category", default: 0, null: false
    t.text "description"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.boolean "dm_customized", default: false, null: false
    t.index ["api_index"], name: "index_features_on_api_index", unique: true
    t.index ["dm_customized"], name: "index_features_on_dm_customized"
  end

  create_table "features_sub_klass_levels", id: false, force: :cascade do |t|
    t.bigint "sub_klass_level_id", null: false
    t.bigint "feature_id", null: false
    t.index ["feature_id"], name: "index_features_sub_klass_levels_on_feature_id"
    t.index ["sub_klass_level_id", "feature_id"], name: "idx_subklass_levels_features_unique", unique: true
  end

  create_table "groups", force: :cascade do |t|
    t.string "name"
    t.integer "season", default: 0
    t.integer "day", null: false
    t.integer "year"
    t.text "description"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "cover_image_url"
    t.bigint "dm_user_id"
    t.jsonb "carts", default: [], null: false
    t.datetime "no_session_notified_at"
    t.index ["dm_user_id"], name: "index_groups_on_dm_user_id"
  end

  create_table "items", force: :cascade do |t|
    t.string "api_index", null: false
    t.string "name", null: false
    t.string "kind", null: false
    t.string "category"
    t.decimal "value_gp", precision: 10, scale: 2
    t.decimal "weight_kg", precision: 8, scale: 2
    t.string "rarity"
    t.boolean "requires_attunement", default: false, null: false
    t.string "attunement_note"
    t.string "sub_category"
    t.boolean "cursed", default: false
    t.text "curse_text"
    t.integer "charges"
    t.string "recharge"
    t.string "source"
    t.text "description"
    t.text "tags", default: [], array: true
    t.jsonb "props", default: {}
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.boolean "is_wondrous", default: false, null: false
    t.index ["api_index"], name: "index_items_on_api_index", unique: true
    t.index ["category"], name: "index_items_on_category"
    t.index ["kind"], name: "index_items_on_kind"
    t.index ["props"], name: "index_items_on_props", using: :gin
    t.index ["rarity"], name: "index_items_on_rarity"
    t.index ["tags"], name: "index_items_on_tags", using: :gin
  end

  create_table "klasses", force: :cascade do |t|
    t.string "name"
    t.string "api_index"
    t.integer "hit_die"
    t.string "spellcasting_ability"
    t.integer "subclass_level"
    t.jsonb "rules"
    t.text "description"
    t.string "primary_ability"
    t.jsonb "saving_throws", default: []
    t.string "short_description"
    t.text "progression_table"
    t.boolean "playable", default: true, null: false
    t.index ["api_index"], name: "index_klasses_on_api_index", unique: true
    t.index ["playable"], name: "index_klasses_on_playable"
  end

  create_table "magic_items", force: :cascade do |t|
    t.string "name", null: false
    t.string "slug", null: false
    t.string "rarity"
    t.string "category"
    t.string "sub_category"
    t.boolean "requires_attunement", default: false, null: false
    t.string "attunement_note"
    t.decimal "weight_kg", precision: 8, scale: 2
    t.decimal "value_gp", precision: 10, scale: 2
    t.string "source"
    t.boolean "cursed", default: false
    t.text "curse_text"
    t.integer "charges"
    t.string "recharge"
    t.jsonb "bonuses", default: {}
    t.jsonb "properties", default: {}
    t.text "description"
    t.text "tags", default: [], array: true
    t.jsonb "effects", default: []
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.boolean "is_wondrous", default: false, null: false
    t.index ["category"], name: "index_magic_items_on_category"
    t.index ["name"], name: "index_magic_items_on_name"
    t.index ["rarity"], name: "index_magic_items_on_rarity"
    t.index ["slug"], name: "index_magic_items_on_slug", unique: true
    t.index ["tags"], name: "index_magic_items_on_tags", using: :gin
  end

  create_table "map_assets", force: :cascade do |t|
    t.string "name", null: false
    t.string "kind", null: false
    t.string "category", default: "custom", null: false
    t.string "color"
    t.boolean "enabled", default: true, null: false
    t.bigint "user_id"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "group_name", limit: 60
    t.integer "variant_order", default: 0, null: false
    t.string "variant_group", limit: 80
    t.jsonb "meta", default: {}, null: false
    t.index ["category", "group_name", "variant_group"], name: "index_map_assets_on_cat_group_variant"
    t.index ["group_name"], name: "index_map_assets_on_group_name"
    t.index ["kind", "category"], name: "index_map_assets_on_kind_and_category"
    t.index ["kind", "enabled"], name: "index_map_assets_on_kind_and_enabled"
    t.index ["kind"], name: "index_map_assets_on_kind"
    t.index ["user_id"], name: "index_map_assets_on_user_id"
  end

  create_table "mapa_blocos", force: :cascade do |t|
    t.bigint "battle_map_id", null: false
    t.integer "bc", null: false
    t.integer "bl", null: false
    t.jsonb "terreno", default: {}, null: false
    t.jsonb "objetos", default: [], null: false
    t.integer "versao", default: 1, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.integer "recursos_versao"
    t.index ["battle_map_id", "bc", "bl"], name: "index_mapa_blocos_on_battle_map_id_and_bc_and_bl", unique: true
  end

  create_table "messages", force: :cascade do |t|
    t.bigint "channel_id", null: false
    t.bigint "user_id", null: false
    t.text "content", null: false
    t.integer "kind", default: 0, null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["channel_id"], name: "index_messages_on_channel_id"
    t.index ["created_at"], name: "index_messages_on_created_at"
    t.index ["user_id"], name: "index_messages_on_user_id"
  end

  create_table "monsters", force: :cascade do |t|
    t.string "slug", null: false
    t.string "name", null: false
    t.string "name_en"
    t.string "size"
    t.string "monster_type"
    t.string "alignment"
    t.string "cr", default: "0", null: false
    t.float "cr_numeric", default: 0.0, null: false
    t.integer "xp", default: 0, null: false
    t.integer "ac"
    t.integer "hp"
    t.string "source", default: "srd", null: false
    t.jsonb "payload", default: {}, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.bigint "token_map_asset_id"
    t.index ["cr_numeric"], name: "index_monsters_on_cr_numeric"
    t.index ["monster_type"], name: "index_monsters_on_monster_type"
    t.index ["name"], name: "index_monsters_on_name"
    t.index ["payload"], name: "index_monsters_on_payload", using: :gin
    t.index ["slug"], name: "index_monsters_on_slug", unique: true
    t.index ["source"], name: "index_monsters_on_source"
    t.index ["token_map_asset_id"], name: "index_monsters_on_token_map_asset_id"
  end

  create_table "mundo_agenda", force: :cascade do |t|
    t.bigint "mundo_id", null: false
    t.bigint "minuto", null: false
    t.string "tipo", null: false
    t.string "chave", null: false
    t.jsonb "dados", default: {}, null: false
    t.datetime "processado_em"
    t.jsonb "resultado"
    t.integer "tentativas", default: 0, null: false
    t.text "erro"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["mundo_id", "chave"], name: "index_mundo_agenda_on_mundo_id_and_chave", unique: true
    t.index ["mundo_id", "minuto", "id"], name: "index_mundo_agenda_pendentes", where: "(processado_em IS NULL)"
  end

  create_table "mundos", force: :cascade do |t|
    t.bigint "group_id"
    t.datetime "epoca_em", null: false
    t.bigint "minuto_na_epoca", default: 0, null: false
    t.integer "fator", default: 40, null: false
    t.datetime "pausado_desde"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.bigint "servidor_id"
    t.index ["group_id"], name: "index_mundos_on_group_id", unique: true
    t.index ["servidor_id"], name: "index_mundos_on_servidor_id", unique: true
  end

  create_table "presencas", force: :cascade do |t|
    t.bigint "character_id", null: false
    t.bigint "schedule_id", null: false
    t.bigint "battle_map_id"
    t.jsonb "pilha", default: [], null: false
    t.datetime "batimento_em", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["battle_map_id"], name: "index_presencas_on_battle_map_id"
    t.index ["character_id"], name: "index_presencas_on_character_id", unique: true
    t.index ["schedule_id"], name: "index_presencas_on_schedule_id"
  end

  create_table "proficiencies", force: :cascade do |t|
    t.string "api_index", null: false
    t.string "name", null: false
    t.string "category", null: false
    t.string "sub_category"
    t.jsonb "metadata", default: {}, null: false
    t.string "source", default: "PHB", null: false
    t.boolean "published", default: true, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["api_index"], name: "index_proficiencies_on_api_index", unique: true
    t.index ["category", "sub_category"], name: "index_proficiencies_on_category_and_sub_category"
  end

  create_table "proficiency_aliases", force: :cascade do |t|
    t.bigint "proficiency_id", null: false
    t.string "alias_key", null: false
    t.string "raw"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["alias_key"], name: "index_proficiency_aliases_on_alias_key", unique: true
    t.index ["proficiency_id"], name: "index_proficiency_aliases_on_proficiency_id"
  end

  create_table "proficiency_sources", force: :cascade do |t|
    t.bigint "proficiency_id", null: false
    t.string "source_type", null: false
    t.string "source_key", null: false
    t.string "source_name"
    t.string "origin", default: "derived", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "grant_mode", default: "fixed", null: false
    t.integer "choose_count"
    t.index ["proficiency_id", "source_type", "source_key"], name: "idx_prof_sources_unicidade", unique: true
    t.index ["proficiency_id"], name: "index_proficiency_sources_on_proficiency_id"
    t.index ["source_type", "source_key"], name: "index_proficiency_sources_on_source_type_and_source_key"
  end

  create_table "push_subscriptions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.text "endpoint", null: false
    t.string "p256dh_key", null: false
    t.string "auth_key", null: false
    t.string "user_agent"
    t.datetime "last_seen_at"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["endpoint"], name: "index_push_subscriptions_on_endpoint", unique: true
    t.index ["user_id"], name: "index_push_subscriptions_on_user_id"
  end

  create_table "race_traits", force: :cascade do |t|
    t.bigint "race_id", null: false
    t.bigint "trait_id", null: false
    t.bigint "sub_race_id"
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["race_id", "trait_id", "sub_race_id"], name: "idx_race_traits_unique", unique: true
    t.index ["race_id"], name: "index_race_traits_on_race_id"
    t.index ["sub_race_id"], name: "index_race_traits_on_sub_race_id"
    t.index ["trait_id"], name: "index_race_traits_on_trait_id"
  end

  create_table "races", force: :cascade do |t|
    t.string "name"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "api_index"
    t.boolean "playable", default: true, null: false
    t.jsonb "rules_json", default: {}, null: false
    t.index ["api_index"], name: "index_races_on_api_index", unique: true
    t.index ["playable"], name: "index_races_on_playable"
  end

  create_table "regioes", force: :cascade do |t|
    t.string "chave", null: false
    t.string "nome", null: false
    t.string "reino", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["chave"], name: "index_regioes_on_chave", unique: true
  end

  create_table "rolagens", force: :cascade do |t|
    t.string "chave", null: false
    t.string "fonte", null: false
    t.string "expressao", null: false
    t.jsonb "dados", default: [], null: false
    t.integer "total", null: false
    t.jsonb "detalhe", default: {}, null: false
    t.jsonb "contexto", default: {}, null: false
    t.string "selo", null: false
    t.datetime "created_at", null: false
    t.index ["chave"], name: "index_rolagens_on_chave", unique: true
  end

  create_table "roles", force: :cascade do |t|
    t.string "name"
    t.string "permissions", default: [], array: true
  end

  create_table "schedule_battle_maps", force: :cascade do |t|
    t.bigint "schedule_id", null: false
    t.bigint "battle_map_id", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.jsonb "tokens", default: [], null: false
    t.jsonb "fog"
    t.jsonb "measurements", default: [], null: false
    t.jsonb "drawings", default: [], null: false
    t.jsonb "aoe_placements", default: [], null: false
    t.jsonb "dropped_projectiles", default: [], null: false
    t.index ["battle_map_id"], name: "index_schedule_battle_maps_on_battle_map_id"
    t.index ["schedule_id", "battle_map_id"], name: "index_schedule_battle_maps_unique", unique: true
    t.index ["schedule_id"], name: "index_schedule_battle_maps_on_schedule_id"
  end

  create_table "schedule_characters", force: :cascade do |t|
    t.bigint "character_id", null: false
    t.bigint "schedule_id", null: false
    t.integer "status", default: 1, null: false
    t.index ["character_id", "schedule_id"], name: "idx_schedule_characters_unique_character_schedule", unique: true
    t.index ["character_id"], name: "index_schedule_characters_on_character_id"
    t.index ["schedule_id"], name: "index_schedule_characters_on_schedule_id"
  end

  create_table "schedules", force: :cascade do |t|
    t.integer "status", default: 1, null: false
    t.bigint "date_dimension_id", null: false
    t.bigint "group_id"
    t.string "title", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.text "description"
    t.text "summary"
    t.integer "xp_awarded", default: 0, null: false
    t.datetime "started_at"
    t.datetime "ended_at"
    t.jsonb "highlights", default: [], null: false
    t.string "scheduled_time"
    t.string "campaign_name"
    t.bigint "battle_map_id"
    t.text "dm_notes"
    t.jsonb "linked_npc_character_ids", default: [], null: false
    t.jsonb "dm_temp_npc_character_ids", default: [], null: false
    t.bigint "created_by_user_id"
    t.boolean "sandbox", default: false, null: false
    t.jsonb "combat_groups", default: {}, null: false
    t.jsonb "reminders_sent", default: {}, null: false
    t.string "modo", default: "campanha", null: false
    t.index ["battle_map_id"], name: "index_schedules_on_battle_map_id"
    t.index ["campaign_name"], name: "index_schedules_on_campaign_name"
    t.index ["created_by_user_id", "date_dimension_id"], name: "idx_schedules_open_per_creator_date", unique: true, where: "((created_by_user_id IS NOT NULL) AND (status = ANY (ARRAY[0, 1, 2])) AND (sandbox = false) AND ((modo)::text = 'campanha'::text))"
    t.index ["created_by_user_id"], name: "index_schedules_on_created_by_user_id"
    t.index ["group_id"], name: "idx_schedules_open_per_group", unique: true, where: "((group_id IS NOT NULL) AND (status = ANY (ARRAY[0, 1, 2])) AND (sandbox = false) AND ((modo)::text = 'campanha'::text))"
    t.index ["group_id"], name: "index_schedules_on_group_id"
    t.index ["highlights"], name: "index_schedules_on_highlights", using: :gin
    t.index ["sandbox"], name: "index_schedules_on_sandbox_true", where: "(sandbox = true)"
    t.index ["status"], name: "index_schedules_on_status"
  end

  create_table "servidor_mapas", force: :cascade do |t|
    t.bigint "servidor_id", null: false
    t.jsonb "document", default: {}, null: false
    t.integer "revision", default: 0, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["servidor_id"], name: "index_servidor_mapas_on_servidor_id", unique: true
  end

  create_table "servidor_participantes", force: :cascade do |t|
    t.bigint "servidor_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["servidor_id", "user_id"], name: "index_servidor_participantes_on_servidor_id_and_user_id", unique: true
    t.index ["servidor_id"], name: "index_servidor_participantes_on_servidor_id"
    t.index ["user_id"], name: "index_servidor_participantes_on_user_id"
  end

  create_table "servidores", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "nome", null: false
    t.string "codigo", null: false
    t.bigint "semente", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["codigo"], name: "index_servidores_on_codigo", unique: true
    t.index ["user_id"], name: "index_servidores_on_user_id"
  end

  create_table "session_feed_items", force: :cascade do |t|
    t.bigint "schedule_id", null: false
    t.string "kind", null: false
    t.string "client_id", null: false
    t.string "roll_group_id"
    t.jsonb "payload", default: {}, null: false
    t.datetime "posted_at", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "audience", default: "all", null: false
    t.index ["schedule_id", "audience", "posted_at"], name: "index_session_feed_items_on_schedule_audience_posted_at", order: { posted_at: :desc }
    t.index ["schedule_id", "client_id"], name: "index_session_feed_items_on_schedule_and_client_id_uniq", unique: true
    t.index ["schedule_id", "posted_at"], name: "index_session_feed_items_on_schedule_and_posted_at_desc", order: { posted_at: :desc }
    t.index ["schedule_id", "roll_group_id"], name: "index_session_feed_items_on_schedule_and_roll_group_id", where: "(roll_group_id IS NOT NULL)"
    t.index ["schedule_id"], name: "index_session_feed_items_on_schedule_id"
  end

  create_table "session_logs", force: :cascade do |t|
    t.bigint "schedule_id", null: false
    t.integer "kind", default: 0, null: false
    t.string "actor"
    t.text "message", default: "", null: false
    t.jsonb "roll_result"
    t.datetime "posted_at", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["schedule_id", "kind"], name: "index_session_logs_on_schedule_id_and_kind"
    t.index ["schedule_id", "posted_at"], name: "index_session_logs_on_schedule_and_posted_at_desc", order: { posted_at: :desc }
    t.index ["schedule_id"], name: "index_session_logs_on_schedule_id"
  end

  create_table "setores", force: :cascade do |t|
    t.bigint "campanha_id", null: false
    t.string "chave", null: false
    t.string "nome", null: false
    t.string "tipo", null: false
    t.string "bioma", null: false
    t.string "estado", null: false
    t.string "territorio", null: false
    t.integer "pressao_selvagem", default: 0, null: false
    t.integer "influencia", default: 0, null: false
    t.integer "ordem", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["campanha_id", "chave"], name: "index_setores_on_campanha_id_and_chave", unique: true
    t.index ["campanha_id", "ordem"], name: "index_setores_on_campanha_id_and_ordem", unique: true
  end

  create_table "sheet_crafts", force: :cascade do |t|
    t.bigint "sheet_id", null: false
    t.bigint "crafting_recipe_id"
    t.string "product_name", null: false
    t.integer "quantity", default: 1, null: false
    t.decimal "days_required", precision: 8, scale: 2, null: false
    t.decimal "days_worked", precision: 8, scale: 2, default: "0.0", null: false
    t.string "status", default: "in_progress", null: false
    t.jsonb "consumed", default: [], null: false
    t.bigint "product_sheet_item_id"
    t.datetime "completed_at"
    t.bigint "by_user_id"
    t.text "notes"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["crafting_recipe_id"], name: "index_sheet_crafts_on_crafting_recipe_id"
    t.index ["sheet_id", "status"], name: "index_sheet_crafts_on_sheet_id_and_status"
    t.index ["sheet_id"], name: "index_sheet_crafts_on_sheet_id"
  end

  create_table "sheet_feats", force: :cascade do |t|
    t.bigint "sheet_id", null: false
    t.bigint "feat_id", null: false
    t.integer "level_gained", null: false
    t.text "choices"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["feat_id"], name: "index_sheet_feats_on_feat_id"
    t.index ["level_gained"], name: "index_sheet_feats_on_level_gained"
    t.index ["sheet_id", "feat_id", "level_gained"], name: "index_sheet_feats_on_sheet_feat_level", unique: true
    t.index ["sheet_id"], name: "index_sheet_feats_on_sheet_id"
  end

  create_table "sheet_items", force: :cascade do |t|
    t.bigint "sheet_id", null: false
    t.string "item_index"
    t.string "item_name", null: false
    t.string "category"
    t.integer "quantity", default: 1, null: false
    t.boolean "equipped", default: false, null: false
    t.string "slot"
    t.string "source"
    t.jsonb "props_json"
    t.text "notes"
    t.bigint "item_id"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.integer "position"
    t.index ["item_id"], name: "index_sheet_items_on_item_id"
    t.index ["sheet_id", "item_index"], name: "index_sheet_items_on_sheet_id_and_item_index"
    t.index ["sheet_id", "position"], name: "index_sheet_items_on_sheet_id_and_position"
    t.index ["sheet_id"], name: "index_sheet_items_on_sheet_id"
  end

  create_table "sheet_klasses", force: :cascade do |t|
    t.bigint "sheet_id", null: false
    t.bigint "klass_id", null: false
    t.bigint "sub_klass_id"
    t.integer "level", limit: 2
    t.index ["klass_id"], name: "index_sheet_klasses_on_klass_id"
    t.index ["sheet_id", "klass_id"], name: "idx_sheet_klasses_unique_sheet_klass", unique: true
    t.index ["sheet_id"], name: "index_sheet_klasses_on_sheet_id"
    t.index ["sub_klass_id"], name: "index_sheet_klasses_on_sub_klass_id"
  end

  create_table "sheet_known_recipes", force: :cascade do |t|
    t.bigint "sheet_id", null: false
    t.bigint "crafting_recipe_id", null: false
    t.bigint "by_user_id"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["crafting_recipe_id"], name: "index_sheet_known_recipes_on_crafting_recipe_id"
    t.index ["sheet_id", "crafting_recipe_id"], name: "idx_known_recipes_sheet_recipe", unique: true
    t.index ["sheet_id"], name: "index_sheet_known_recipes_on_sheet_id"
  end

  create_table "sheet_known_spells", force: :cascade do |t|
    t.bigint "sheet_klass_id", null: false
    t.bigint "spell_id", null: false
    t.integer "gained_at_class_level"
    t.string "source"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "uses_per_rest"
    t.integer "uses_remaining", default: 0
    t.index ["sheet_klass_id", "spell_id"], name: "idx_known_spells_unique", unique: true
    t.index ["source"], name: "index_sheet_known_spells_on_source"
    t.index ["uses_per_rest"], name: "index_sheet_known_spells_on_uses_per_rest"
  end

  create_table "sheet_prepared_spells", force: :cascade do |t|
    t.bigint "sheet_id", null: false
    t.bigint "spell_id", null: false
    t.boolean "auto", default: false, null: false
    t.string "source"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["sheet_id", "spell_id"], name: "idx_prepared_spells_unique", unique: true
  end

  create_table "sheet_runtime_states", force: :cascade do |t|
    t.bigint "sheet_id", null: false
    t.jsonb "death_saves", default: {"stable"=>false, "failures"=>0, "successes"=>0}, null: false
    t.jsonb "hit_dice_used", default: {}, null: false
    t.integer "exhaustion", default: 0, null: false
    t.jsonb "conditions", default: [], null: false
    t.jsonb "concentration"
    t.jsonb "spell_slots_used", default: {}, null: false
    t.jsonb "class_resources_used", default: {}, null: false
    t.datetime "last_short_rest_at"
    t.datetime "last_long_rest_at"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["sheet_id"], name: "index_sheet_runtime_states_on_sheet_id", unique: true
  end

  create_table "sheets", force: :cascade do |t|
    t.bigint "character_id", null: false
    t.bigint "sub_race_id"
    t.bigint "race_id", null: false
    t.bigint "alignment_id"
    t.bigint "background_id"
    t.string "background_key"
    t.integer "current_level", default: 1, null: false
    t.jsonb "race_choices", default: {}, null: false
    t.jsonb "class_choices", default: {}, null: false
    t.jsonb "race_summary", default: {}, null: false
    t.jsonb "class_summary", default: {}, null: false
    t.jsonb "background_summary", default: {}, null: false
    t.jsonb "features_by_level", default: {}, null: false
    t.jsonb "race_bonuses_applied", default: {}, null: false
    t.jsonb "metadata", default: {}, null: false
    t.integer "str"
    t.integer "dex"
    t.integer "con"
    t.integer "int"
    t.integer "wis"
    t.integer "cha"
    t.integer "hp_max", default: 0, null: false
    t.integer "hp_current", default: 0, null: false
    t.integer "temp_hp", default: 0, null: false
    t.jsonb "avatar_customization", default: {}, null: false
    t.integer "experience_points", default: 0, null: false
    t.jsonb "coins", default: {"cp"=>0, "ep"=>0, "gp"=>0, "pp"=>0, "sp"=>0}, null: false
    t.jsonb "coin_pouches", default: [], null: false
    t.jsonb "companions", default: [], null: false
    t.jsonb "dm_overrides", default: {}, null: false
    t.jsonb "training", default: {}, null: false
    t.jsonb "dm_proficiencies", default: {}, null: false
    t.index ["alignment_id"], name: "index_sheets_on_alignment_id"
    t.index ["background_id"], name: "index_sheets_on_background_id"
    t.index ["background_key"], name: "index_sheets_on_background_key"
    t.index ["background_summary"], name: "index_sheets_on_background_summary", using: :gin
    t.index ["character_id"], name: "idx_sheets_unique_character", unique: true
    t.index ["character_id"], name: "index_sheets_on_character_id"
    t.index ["class_choices"], name: "index_sheets_on_class_choices", using: :gin
    t.index ["class_summary"], name: "index_sheets_on_class_summary", using: :gin
    t.index ["current_level"], name: "index_sheets_on_current_level"
    t.index ["experience_points"], name: "index_sheets_on_experience_points"
    t.index ["features_by_level"], name: "index_sheets_on_features_by_level", using: :gin
    t.index ["race_bonuses_applied"], name: "index_sheets_on_race_bonuses_applied", using: :gin
    t.index ["race_choices"], name: "index_sheets_on_race_choices", using: :gin
    t.index ["race_id"], name: "index_sheets_on_race_id"
    t.index ["race_summary"], name: "index_sheets_on_race_summary", using: :gin
    t.index ["sub_race_id"], name: "index_sheets_on_sub_race_id"
  end

  create_table "sobrevivente_equipados", force: :cascade do |t|
    t.bigint "sobrevivente_id", null: false
    t.bigint "item_id", null: false
    t.string "casa", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.bigint "queima_ate"
    t.index ["item_id"], name: "index_sobrevivente_equipados_on_item_id"
    t.index ["sobrevivente_id", "casa"], name: "index_sobrevivente_equipados_on_sobrevivente_id_and_casa", unique: true
    t.index ["sobrevivente_id"], name: "index_sobrevivente_equipados_on_sobrevivente_id"
  end

  create_table "sobrevivente_itens", force: :cascade do |t|
    t.bigint "sobrevivente_id", null: false
    t.bigint "item_id", null: false
    t.integer "quantidade", default: 1, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.integer "resto_min"
    t.jsonb "validades", default: [], null: false
    t.index ["item_id"], name: "index_sobrevivente_itens_on_item_id"
    t.index ["sobrevivente_id", "item_id"], name: "index_sobrevivente_itens_on_sobrevivente_id_and_item_id", unique: true
    t.index ["sobrevivente_id"], name: "index_sobrevivente_itens_on_sobrevivente_id"
  end

  create_table "sobreviventes", force: :cascade do |t|
    t.bigint "vila_id", null: false
    t.bigint "user_id", null: false
    t.string "nome", null: false
    t.jsonb "aparencia", default: {}, null: false
    t.string "raca", null: false
    t.string "sub_raca"
    t.jsonb "tracos", default: {}, null: false
    t.jsonb "atributos", default: {}, null: false
    t.jsonb "pericias", default: [], null: false
    t.integer "proficiencia", default: 2, null: false
    t.integer "pv", null: false
    t.integer "pv_max", null: false
    t.integer "dados_de_vida", default: 1, null: false
    t.integer "exaustao", default: 0, null: false
    t.integer "meios_dias_sem_comer", default: 0, null: false
    t.integer "agua_ml_hoje", default: 0, null: false
    t.integer "horas_vividas_sem_descanso", default: 0, null: false
    t.integer "periodos_seguidos", default: 0, null: false
    t.bigint "molhado_ate"
    t.bigint "deitado_em"
    t.bigint "caido_em"
    t.bigint "morto_em"
    t.integer "corpo_min_online", default: 0, null: false
    t.boolean "come_da_pilha", default: false, null: false
    t.datetime "protegido_ate"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.integer "comida_g_hoje", default: 0, null: false
    t.datetime "batimento_em"
    t.integer "sucessos_contra_a_morte", default: 0, null: false
    t.integer "falhas_contra_a_morte", default: 0, null: false
    t.bigint "estabilizado_em"
    t.jsonb "posicao"
    t.jsonb "abrigo"
    t.string "antecedente"
    t.jsonb "tracos_pessoais", default: {}, null: false
    t.jsonb "bonus_de_atributo", default: {}, null: false
    t.jsonb "pericias_mais_tarde", default: [], null: false
    t.jsonb "ferramentas", default: [], null: false
    t.jsonb "tutorial", default: {}, null: false
    t.jsonb "ultima_ausencia"
    t.integer "manha_vista_dia"
    t.string "classe"
    t.jsonb "pericias_da_classe", default: [], null: false
    t.string "estilo_de_luta"
    t.boolean "folego_gasto", default: false, null: false
    t.integer "folego_usos", default: 0, null: false
    t.datetime "nome_mudado_em"
    t.jsonb "fogueira_salva"
    t.index ["user_id"], name: "index_sobreviventes_on_user_id"
    t.index ["vila_id", "user_id"], name: "index_sobreviventes_on_vila_id_and_user_id", unique: true
    t.index ["vila_id"], name: "index_sobreviventes_on_vila_id"
  end

  create_table "spell_sources", force: :cascade do |t|
    t.string "source_type", null: false
    t.bigint "source_id", null: false
    t.bigint "spell_id", null: false
    t.integer "min_character_level"
    t.integer "min_class_level"
    t.boolean "always_prepared", default: false, null: false
    t.integer "uses_per_long_rest"
    t.integer "uses_per_short_rest"
    t.string "ability_override"
    t.text "notes"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "casting_mode", default: "with_slot", null: false
    t.string "resource_key"
    t.integer "resource_cost"
    t.string "grant_mode", default: "fixed", null: false
    t.integer "choose_count"
    t.string "origin", default: "derived", null: false
    t.index ["casting_mode"], name: "index_spell_sources_on_casting_mode"
    t.index ["source_type", "source_id", "spell_id"], name: "idx_spell_sources_unique", unique: true
    t.index ["source_type", "source_id"], name: "index_spell_sources_on_source_type_and_source_id"
  end

  create_table "spellcastings", force: :cascade do |t|
    t.bigint "class_level_id", null: false
    t.integer "level"
    t.integer "cantrips_known"
    t.integer "spells_known"
    t.text "spell_slots"
    t.integer "pact_slot_level"
    t.text "pact_slots"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["class_level_id"], name: "index_spellcastings_on_class_level_id"
  end

  create_table "spells", force: :cascade do |t|
    t.string "api_index", null: false
    t.string "name", null: false
    t.integer "level"
    t.string "school"
    t.string "range"
    t.text "components"
    t.text "material"
    t.boolean "ritual"
    t.string "duration"
    t.boolean "concentration"
    t.string "casting_time"
    t.text "desc"
    t.text "higher_level"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.jsonb "combat_data", default: {}, null: false
    t.index ["api_index"], name: "index_spells_on_api_index", unique: true
  end

  create_table "sub_klass_levels", force: :cascade do |t|
    t.bigint "sub_klass_id", null: false
    t.integer "level", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["sub_klass_id", "level"], name: "index_sub_klass_levels_on_sub_klass_id_and_level", unique: true
    t.index ["sub_klass_id"], name: "index_sub_klass_levels_on_sub_klass_id"
  end

  create_table "sub_klasses", force: :cascade do |t|
    t.string "name"
    t.bigint "klass_id", null: false
    t.string "api_index"
    t.string "subclass_flavor"
    t.text "description"
    t.jsonb "levels_json", default: [], null: false
    t.boolean "playable", default: true, null: false
    t.jsonb "terrain_spells"
    t.jsonb "bonus_spells"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.datetime "edited_at"
    t.index ["api_index"], name: "index_sub_klasses_on_api_index"
    t.index ["klass_id", "api_index"], name: "idx_sub_klasses_unique_klass_api", unique: true
    t.index ["klass_id"], name: "index_sub_klasses_on_klass_id"
    t.index ["playable"], name: "index_sub_klasses_on_playable"
  end

  create_table "sub_races", force: :cascade do |t|
    t.string "name"
    t.bigint "race_id", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "api_index"
    t.boolean "playable", default: true, null: false
    t.jsonb "rules_json", default: {}, null: false
    t.index ["playable"], name: "index_sub_races_on_playable"
    t.index ["race_id", "api_index"], name: "index_sub_races_on_race_id_and_api_index", unique: true
    t.index ["race_id"], name: "index_sub_races_on_race_id"
  end

  create_table "traits", force: :cascade do |t|
    t.string "api_index", null: false
    t.string "name", null: false
    t.text "description"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["api_index"], name: "index_traits_on_api_index", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.string "name"
    t.string "username"
    t.string "email"
    t.string "phone"
    t.string "password_digest"
    t.bigint "role_id"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.jsonb "progression_settings", default: {}, null: false
    t.datetime "password_changed_at"
    t.jsonb "ui_preferences", default: {}, null: false
    t.boolean "notify_session_reminders", default: true, null: false
    t.index ["role_id"], name: "index_users_on_role_id"
  end

  create_table "validate_jwt_tokens", force: :cascade do |t|
    t.string "token"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["token"], name: "index_validate_jwt_tokens_on_token"
  end

  create_table "vila_participantes", force: :cascade do |t|
    t.bigint "vila_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["user_id"], name: "index_vila_participantes_on_user_id"
    t.index ["vila_id", "user_id"], name: "index_vila_participantes_on_vila_id_and_user_id", unique: true
    t.index ["vila_id"], name: "index_vila_participantes_on_vila_id"
  end

  create_table "vila_telemetria", force: :cascade do |t|
    t.bigint "vila_id", null: false
    t.bigint "sobrevivente_id", null: false
    t.string "evento", null: false
    t.string "passo"
    t.bigint "minuto", null: false
    t.integer "t_real_s", null: false
    t.integer "online", null: false
    t.string "modo", null: false
    t.jsonb "dados", default: {}, null: false
    t.datetime "criado_em", null: false
    t.index ["sobrevivente_id", "criado_em"], name: "index_vila_telemetria_on_sobrevivente_id_and_criado_em"
    t.index ["sobrevivente_id"], name: "index_vila_telemetria_on_sobrevivente_id"
    t.index ["vila_id", "evento"], name: "index_vila_telemetria_on_vila_id_and_evento"
    t.index ["vila_id"], name: "index_vila_telemetria_on_vila_id"
  end

  create_table "vilas", force: :cascade do |t|
    t.bigint "group_id"
    t.string "nome", null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.jsonb "clima", default: {}, null: false
    t.integer "semente"
    t.integer "dia_da_chegada"
    t.bigint "servidor_id"
    t.index ["group_id"], name: "index_vilas_on_group_id", unique: true
    t.index ["servidor_id"], name: "index_vilas_on_servidor_id", unique: true
  end

  create_table "weapons", force: :cascade do |t|
    t.string "api_index", null: false
    t.string "name", null: false
    t.string "category"
    t.string "range_type"
    t.integer "hands"
    t.string "damage_die"
    t.string "versatile_die"
    t.string "range"
    t.jsonb "properties", default: []
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["api_index"], name: "index_weapons_on_api_index", unique: true
    t.index ["category"], name: "index_weapons_on_category"
    t.index ["range_type"], name: "index_weapons_on_range_type"
  end

  create_table "wiki_articles", force: :cascade do |t|
    t.string "section", null: false
    t.string "slug", null: false
    t.jsonb "data", default: {}, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["section", "position"], name: "index_wiki_articles_on_section_and_position"
    t.index ["section", "slug"], name: "index_wiki_articles_on_section_and_slug", unique: true
  end

  create_table "wiki_sections", force: :cascade do |t|
    t.string "slug", null: false
    t.string "label", null: false
    t.text "description"
    t.string "icon_name", default: "BookOpen", null: false
    t.integer "position", default: 0, null: false
    t.boolean "built_in", default: false, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["built_in", "position"], name: "index_wiki_sections_on_built_in_and_position"
    t.index ["slug"], name: "index_wiki_sections_on_slug", unique: true
  end

  create_table "world_edits", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "seed", null: false
    t.jsonb "document", default: {}, null: false
    t.integer "revision", default: 0, null: false
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["user_id", "seed"], name: "index_world_edits_on_user_id_and_seed", unique: true
    t.index ["user_id"], name: "index_world_edits_on_user_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "assistente_configuracoes", "users", column: "updated_by_id"
  add_foreign_key "assistente_mensagens", "users"
  add_foreign_key "assistente_usos", "users"
  add_foreign_key "battle_maps", "groups"
  add_foreign_key "battle_maps", "servidores"
  add_foreign_key "battle_maps", "setores"
  add_foreign_key "battle_maps", "users"
  add_foreign_key "bug_reports", "users"
  add_foreign_key "campaign_notes", "groups"
  add_foreign_key "campaign_notes", "schedules"
  add_foreign_key "campaign_notes", "users"
  add_foreign_key "campanhas", "mundos"
  add_foreign_key "campanhas", "regioes"
  add_foreign_key "channel_memberships", "channels"
  add_foreign_key "channel_memberships", "users"
  add_foreign_key "character_dm_level_unlocks", "characters"
  add_foreign_key "character_dm_level_unlocks", "users", column: "unlocked_by_user_id"
  add_foreign_key "characters", "groups"
  add_foreign_key "characters", "users"
  add_foreign_key "characters_features", "characters"
  add_foreign_key "characters_features", "features"
  add_foreign_key "class_levels", "klasses"
  add_foreign_key "combat_combatants", "combat_states"
  add_foreign_key "combat_npcs", "characters", column: "owner_character_id"
  add_foreign_key "combat_npcs", "schedules"
  add_foreign_key "combat_states", "schedules"
  add_foreign_key "crafting_recipe_ingredients", "crafting_recipes"
  add_foreign_key "crafting_recipe_ingredients", "items", column: "ingredient_item_id"
  add_foreign_key "crafting_recipe_ingredients", "spells"
  add_foreign_key "crafting_recipes", "items", column: "result_item_id"
  add_foreign_key "diary_entries", "characters"
  add_foreign_key "diary_entries", "schedules"
  add_foreign_key "groups", "users", column: "dm_user_id"
  add_foreign_key "map_assets", "users"
  add_foreign_key "mapa_blocos", "battle_maps"
  add_foreign_key "messages", "channels"
  add_foreign_key "messages", "users"
  add_foreign_key "mundo_agenda", "mundos"
  add_foreign_key "mundos", "groups"
  add_foreign_key "mundos", "servidores"
  add_foreign_key "presencas", "battle_maps"
  add_foreign_key "presencas", "characters"
  add_foreign_key "presencas", "schedules"
  add_foreign_key "proficiency_aliases", "proficiencies"
  add_foreign_key "proficiency_sources", "proficiencies"
  add_foreign_key "push_subscriptions", "users"
  add_foreign_key "race_traits", "races"
  add_foreign_key "race_traits", "sub_races"
  add_foreign_key "race_traits", "traits"
  add_foreign_key "schedule_battle_maps", "battle_maps"
  add_foreign_key "schedule_battle_maps", "schedules"
  add_foreign_key "schedule_characters", "characters"
  add_foreign_key "schedule_characters", "schedules"
  add_foreign_key "schedules", "battle_maps"
  add_foreign_key "schedules", "date_dimensions"
  add_foreign_key "schedules", "groups"
  add_foreign_key "schedules", "users", column: "created_by_user_id"
  add_foreign_key "servidor_mapas", "servidores"
  add_foreign_key "servidor_participantes", "servidores"
  add_foreign_key "servidor_participantes", "users"
  add_foreign_key "servidores", "users"
  add_foreign_key "session_feed_items", "schedules"
  add_foreign_key "session_logs", "schedules"
  add_foreign_key "setores", "campanhas"
  add_foreign_key "sheet_crafts", "crafting_recipes", on_delete: :nullify
  add_foreign_key "sheet_crafts", "sheets", on_delete: :cascade
  add_foreign_key "sheet_feats", "feats"
  add_foreign_key "sheet_feats", "sheets"
  add_foreign_key "sheet_items", "items"
  add_foreign_key "sheet_items", "sheets"
  add_foreign_key "sheet_klasses", "klasses"
  add_foreign_key "sheet_klasses", "sheets"
  add_foreign_key "sheet_klasses", "sub_klasses"
  add_foreign_key "sheet_known_recipes", "crafting_recipes", on_delete: :cascade
  add_foreign_key "sheet_known_recipes", "sheets", on_delete: :cascade
  add_foreign_key "sheet_known_spells", "sheet_klasses"
  add_foreign_key "sheet_known_spells", "spells"
  add_foreign_key "sheet_prepared_spells", "sheets"
  add_foreign_key "sheet_prepared_spells", "spells"
  add_foreign_key "sheet_runtime_states", "sheets"
  add_foreign_key "sheets", "characters"
  add_foreign_key "sheets", "races"
  add_foreign_key "sheets", "sub_races"
  add_foreign_key "sobrevivente_equipados", "items"
  add_foreign_key "sobrevivente_equipados", "sobreviventes"
  add_foreign_key "sobrevivente_itens", "items"
  add_foreign_key "sobrevivente_itens", "sobreviventes"
  add_foreign_key "sobreviventes", "users"
  add_foreign_key "sobreviventes", "vilas"
  add_foreign_key "spell_sources", "spells"
  add_foreign_key "spellcastings", "class_levels"
  add_foreign_key "sub_klass_levels", "sub_klasses"
  add_foreign_key "sub_klasses", "klasses"
  add_foreign_key "sub_races", "races"
  add_foreign_key "vila_participantes", "users"
  add_foreign_key "vila_participantes", "vilas"
  add_foreign_key "vila_telemetria", "sobreviventes"
  add_foreign_key "vila_telemetria", "vilas"
  add_foreign_key "vilas", "groups"
  add_foreign_key "vilas", "servidores"
  add_foreign_key "world_edits", "users"
end
