# Project Architecture & Contributor Guide

## Overview

- **Engine:** Godot 4.x (GDScript)
- **Architecture:** Feature-first vertical slices. Every gameplay feature co-locates its `.tscn` scenes, `.gd` scripts, and local `.tres` resources in the same folder.

## Directory Map

- `res://core/` — Global infrastructure and core systems:
  - `autoloads/` — Global singletons (`game_manager`, `player_data`, `save_backup`, `trusted_clock`, `lazy_loader`, etc.)
  - `ai/` — AI logic
  - `board/` — Core board state, pieces, movement, scoring, terrain
  - `progression/` — Core progression systems
- `res://features/` — Co-located gameplay features (`.tscn` + `.gd` + `.tres` side by side):
  - `battle/` — Grid combat screens (`battle_screen`, `prep_screen`, `result_screen`, `setup_screen`, `campaign_manager`)
  - `business/` — `business_district_*`, `bank_investments_*`, `clam_market_*`, `smoothies`, `wood_splitting_screen`
  - `garden/` — `garden_*`, `bouquets`, `fertilizer_*`, `farmers_screen`, `hare_chase_*`
  - `guilds/` — `guild_manager`, `guild_*` data/ui/screens
  - `horse_racing/` — `horse_racing_data`, `equestrian_center_screen`, `pasture_screen`, `stable_screen`, `racetrack_screen`, `*_minigame`, `race_replay`
  - `marketplace/` — `marketplace_account`, `price_chart`, `supabase_*`, `marketplace_screen`, `online_marketplace_screen`
  - `meta/` — Cross-cutting progression (`achievements`, `missions`, `inventory`, `money_gun`, `eggs`)
  - `mining/` — `mining_game`, `deep_mine_*`, `ore_sprites`, `prospectors_screen`
  - `multiplayer/` — Online multiplayer screens and networking
  - `orchard/` — `orchard_*`, `fruit_catch_screen`
  - `profiles/` — `profile_data`, `discord_badges`, `trade_data`, `profile_screen`, `trades_screen`
  - `town/` — Town hub, `town_screen`, `home_screen`, `houses_screen`, `population_data`, `crowd_screen`, `lucky_loot_*`, `gold_panning_*`, `workshop_*`, etc.
- `res://shared/` — Shared cross-feature utilities and UI:
  - `debug/` — Debug tools and `cheat_codes`
  - `mobile/` — Mobile platform helpers
  - `tutorial/` — Tutorial system
  - `ui/` — Shared HUD, modals, scroll containers, notifications, and shared sprite helpers
  - `utils/` — General-purpose utilities
- `res://data/` — Static game databases (`data/pieces/`).
- `res://theme/` — Shared Godot `Theme` and `StyleBox` resources.
- `res://Assets/` — Art, audio, and fonts (preserve exact capitalization for Linux CI builds).
- `res://tests/` — Unit and integration tests.
- `res://supabase/` — Supabase backend migrations and configuration.

## Golden Rules (Humans & AI)

1. **No legacy `scenes/` or `scripts/` folders:** Never recreate top-level `scenes/` or `scripts/`. New features belong in `res://features/<feature>/`.
2. **Move/rename/delete in Godot Editor only:** Never move, rename, or delete `.tscn`, `.tres`, or `.uid` files via terminal or external file explorers—Godot's FileSystem dock must update `uid://` links automatically.
3. **Never hand-edit `.tscn` headers:** Do not manually alter `[ext_resource]` or `uid://` entries inside `.tscn` files.
4. **Type-safe inheritance:** Inherit via `class_name` (e.g., `extends BaseScreen`), never via string paths (`extends "res://..."`).
5. **Avoid hardcoded `"res://"` strings in `.gd`:** Prefer `@export` node/scene references or `uid://` paths when referencing scenes or scripts.
6. **Keep scripts modular:** Keep new scripts focused and under ~250 lines. When adding logic to a large legacy screen script, extract a helper `RefCounted` or child `Node` script in the same feature folder.
7. **Case-sensitive paths:** Always match exact file and folder capitalization (especially `res://Assets/`) so Linux/Android exports and CI builds succeed.
8. **Autoloads vs. lazy feature services (`ServiceHub`):** Do not add new feature services to `project.godot` `[autoload]`. Only promote a system to a true autoload if it must exist before the first scene renders (e.g., global infrastructure, lifecycle/input/clock hooks, core persistence, or shared UI hooks). Otherwise, implement it as a `RefCounted` (or on-demand `Node`) service inside `res://features/<feature>/` and register it lazily with `ServiceHub.register(&"FeatureName", factory)` / retrieve it with `ServiceHub.get_service(&"FeatureName")`.
