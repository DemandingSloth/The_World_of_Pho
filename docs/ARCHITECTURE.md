# The World of Pho — Architecture & Contributor Guide

Welcome to **The World of Pho** codebase! This guide explains how the project is organized, how the core systems fit together, and how to build new features using the **feature-first (vertical slice)** layout.

---

## 1. High-Level Overview & Tech Stack

- **Engine**: Godot Engine 4.x (GDScript, Forward Plus / Mobile render pipelines).
- **Target Platforms**: Mobile (Android portrait orientation: `420x900` viewport base), Desktop / Web.
- **Core Loop**:
  - Strategic tile/piece placement and movement battle system against AI or multiplayer opponents.
  - Idle/incremental town economy: Garden, Orchard, Mining, Deep Mine, Gold Panning, Workshop, Business District, Horse Racing, and Guilds.
  - Character progression, prestige, jewelry bonuses, equipment, and achievements.
  - Multiplayer battles and online market trading powered by WebSockets and Supabase.
- **Architectural Pattern**: **Feature-First Vertical Slices + Autoload State + Screen-per-Scene Navigation**.

---

## 2. Directory Layout

Every gameplay feature co-locates its `.tscn` scenes, `.gd` scripts, and local `.tres` resources in the same folder under `res://features/<feature>/`.

```text
WorldOfPho/
├── project.godot                # Godot project configuration and Autoload definitions
├── core/                        # Global infrastructure and core systems
│   ├── autoloads/               # Global singletons (game_manager, player_data, save_backup, trusted_clock, lazy_loader, etc.)
│   ├── ai/                      # AI opponents (ai_base, ai_random, ai_npc, ai_wolf, ai_bear)
│   ├── board/                   # Core board state, pieces, movement, scoring, terrain
│   └── progression/             # Core progression systems
├── features/                    # Co-located gameplay features (.tscn + .gd + .tres side by side)
│   ├── battle/                  # Grid combat screens (battle_screen, prep_screen, result_screen, setup_screen, campaign_manager)
│   ├── business/                # business_district_*, bank_investments_*, clam_market_*, smoothies, wood_splitting_screen
│   ├── garden/                  # garden_*, bouquets, fertilizer_*, farmers_screen, hare_chase_*
│   ├── guilds/                  # guild_manager, guild_* data/ui/screens
│   ├── horse_racing/            # horse_racing_data, equestrian_center_screen, pasture_screen, stable_screen, racetrack_screen, *_minigame, race_replay
│   ├── marketplace/             # marketplace_account, price_chart, supabase_*, marketplace_screen, online_marketplace_screen
│   ├── meta/                    # Cross-cutting progression (achievements, missions, inventory, money_gun, eggs)
│   ├── mining/                  # mining_game, deep_mine_*, ore_sprites, prospectors_screen
│   ├── multiplayer/             # Online multiplayer screens and networking
│   ├── orchard/                 # orchard_*, fruit_catch_screen
│   ├── profiles/                # profile_data, discord_badges, trade_data, profile_screen, trades_screen
│   └── town/                    # Town hub, town_screen, home_screen, houses_screen, population_data, crowd_screen, lucky_loot_*, gold_panning_*, workshop_*
├── shared/                      # Shared cross-feature utilities and UI
│   ├── debug/                   # Debug tools and cheat_codes
│   ├── mobile/                  # Android lifecycle, back button, touch input, responsive layout
│   ├── tutorial/                # Interactive tutorial system
│   ├── ui/                      # Shared HUD, modals, scroll containers, notifications, shared sprite helpers
│   └── utils/                   # General-purpose utilities
├── data/                        # Static game databases (e.g. data/pieces/)
├── theme/                       # Shared Godot Theme and StyleBox resources
├── Assets/                      # Art, audio, and fonts (preserve exact capitalization for Linux/Android CI builds)
├── tests/                       # Automated unit and integration tests (test_*.gd)
└── supabase/                    # Supabase backend migrations and configuration
```

> **Note:** Do not create top-level `scenes/` or `scripts/` folders. All new gameplay features belong in `res://features/<feature>/`.

---

## 3. Core Architecture & Navigation System

### 3.1 The Persistent Shell (`Main.tscn`)

Rather than switching scenes with `get_tree().change_scene_to_file()`, the game runs inside a persistent master shell:

1. **`Background`**: Global background texture that individual screens can override or leave default.
2. **`ScreenContainer`**: Container where the active screen scene is instantiated.
3. **`TopBar`**: Persistent header showing player coins, level, gems, back button, and notifications.
4. **`ScreenNavigator`**: Manages the active screen, navigation stack, and lifecycle.

### 3.2 The Screen System (`BaseScreen`)

Every screen script (e.g. `town_screen.gd`, `battle_screen.gd`, `garden_screen.gd`) inherits from `BaseScreen` using `class_name`:

```gdscript
class_name MyFeatureScreen
extends BaseScreen

func enter(params: Dictionary = {}) -> void: pass   # Setup UI & register signals
func exit() -> void: pass                          # Teardown & unregister signals
func get_screen_name() -> String: return ""        # Unique ID matching ScreenNavigator
func show_top_bar() -> bool: return true           # Hide top bar for full-screen views
func get_background_override() -> String: return ""
func allows_edge_swipe_back() -> bool: return true  # False if screen uses horizontal touch gestures
```

### 3.3 Navigation Hierarchy

`ScreenNavigator` maintains `SCREEN_PATHS` and `SCREEN_PARENTS` for hierarchical back navigation:

- `home` is the root screen.
- From `home`, you access `town`, `inventory`, `marketplace`, `workshop`, `guilds`, `achievements`, etc.
- From `town`, you access `games`, `garden`, `mining`, `school`, `business_district`, `equestrian`, `prestige`, etc.
- From `games`, you launch `setup` -> `prep` -> `battle` -> `result`.

Always navigate using `ScreenNavigator.navigate_to()` or `ScreenNavigator.navigate_back()`.

---

## 4. State Management & Autoload Singletons

Global state persists across screen swaps via Godot autoload singletons configured in `project.godot` (with core singletons in `res://core/autoloads/` and feature-specific data singletons in their respective `res://features/<feature>/` folders):

- **`PlayerData`**: Player profile, level, coins, tile inventory, active bonuses, save/load (`user://player_save.cfg`), backups, and offline progress.
- **`TrustedClock`**: Anti-tampering network/server clock for crop growth, offline yields, and timers.
- **`GameManager`**: Single-player battle loop state machine (phases, hand, placement, scoring).
- **`PieceRegistry` / `PieceSprites` / `TerrainSprites`**: Master piece/terrain databases and texture managers.
- **Feature Data Singletons**: e.g. `Garden`, `Orchard`, `DeepMine`, `Workshop`, `BusinessDistrict`, `HorseRacing`, `GuildManager`, `MoneyGun`, `JewelryBonus`.
- **`AndroidLifecycleManager`**: Android lifecycle, back button handling, suspend/resume, and idle recovery.
- **`SupabaseClient`**: REST & WebSocket connector for Supabase backend.

---

## 5. How to Build a New Feature

### Step 1: Create a Feature Folder

Create a folder under `res://features/<my_feature>/` and keep **everything** for that feature together:

- `my_feature_screen.tscn` (UI scene)
- `my_feature_screen.gd` (screen controller)
- `my_feature_data.gd` (optional state/logic/save data)
- Any sub-scenes, `.tres` resources, or helper scripts

### Step 2: Decouple Data from UI

- Put authoritative state, timers, and save serialization in `my_feature_data.gd` (or an existing autoload).
- Keep `my_feature_screen.gd` focused on UI updates, button handlers, and animations.
- Disconnect any dynamically connected signals in `exit()` to prevent memory leaks when screens unload.

### Step 3: Keep Scripts Modular

- Target **under ~250 lines** per script.
- If a screen script grows large, extract focused helper classes (`RefCounted` or child `Node` scripts) into the same `res://features/<my_feature>/` folder.

### Step 4: Register the Screen

1. Make sure your screen script uses `class_name` and `extends BaseScreen`.

2. Register it in `ScreenNavigator` (`SCREEN_PATHS` and `SCREEN_PARENTS`).

3. Navigate to it via:

   ```gdscript
   _get_navigator().navigate_to("my_feature", { "custom_param": 123 })
   ```

### Step 5: Write Tests

- Add automated tests in `res://tests/` following the `test_*.gd` naming convention.

---

## 6. Key Conventions & Godot 4 Safety Rules

- **Strict static typing**: Type all variables, parameters, and return types (`var speed: float = 10.0`, `func get_total() -> int:`).
- **Type-safe inheritance**: Always inherit via `class_name` (`extends BaseScreen`), never via string paths (`extends "res://..."`).
- **Avoid hardcoded `"res://"` strings in `.gd`**: Prefer `@export var scene: PackedScene` or `uid://` references.
- **Move/rename/delete in Godot Editor only**: Never use shell commands (`mv`, `rm`, `cp`) to move, rename, or delete `.tscn`, `.tres`, `.gd`, or `.uid` files—use the Godot Editor's FileSystem dock so `uid://` links update automatically.
- **Never hand-edit `.tscn` / `.tres` headers**: Do not manually alter `[ext_resource]` or `uid://` entries.
- **Case-sensitive paths**: Match exact file and folder capitalization (especially `res://Assets/`) so Linux/Android CI exports succeed.
- **Mobile-first UX**: Design for portrait orientation (`420x900` base) with touch targets at least `48x48 px`.
