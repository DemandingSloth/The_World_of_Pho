class_name HomeScreen
extends BaseScreen
## Home screen — displays player info, navigation buttons, and dynamic elements
## (XP bar, daily bonus, win streak). Reads all data from autoload singletons.
##
## Requirements: 1.2, 1.3, 1.5, 1.6, 8.1, 9.1, 9.3


@export var multiplayer_menu_scene: PackedScene

@onready var vbox: VBoxContainer = $CenterWrapper/VBox
@onready var player_info_label: Label = $CenterWrapper/VBox/PlayerInfoLabel
@onready var coin_label: Label = $CenterWrapper/VBox/CoinLabel
@onready var town_btn: Button = $CenterWrapper/VBox/TownBtn
@onready var inventory_btn: Button = $CenterWrapper/VBox/InventoryBtn
@onready var marketplace_btn: Button = $CenterWrapper/VBox/MarketplaceBtn
@onready var achievements_btn: Button = $CenterWrapper/VBox/AchievementsBtn
@onready var settings_btn: Button = $CenterWrapper/VBox/SettingsBtn
@onready var guilds_btn: Button = $CenterWrapper/VBox/GuildsBtn

@onready var play_game_btn: Button = $CenterWrapper/VBox/PlayGameBtn
# @onready var online_battle_btn: Button = $CenterWrapper/VBox/OnlineBattleBtn
@onready var inventory_label: Label = $CenterWrapper/VBox/InventoryLabel


func _ready() -> void:
	# Cap the nav column to 400 px on wide screens (web / desktop).
	# CenterContainer centres the child but won't cap its width on its own;
	# we clamp it here and re-apply whenever the viewport resizes.
	_clamp_vbox_width()
	get_viewport().size_changed.connect(_clamp_vbox_width)


func _clamp_vbox_width() -> void:
	const MAX_W := 400.0
	var vp_w: float = get_viewport_rect().size.x
	var target_w: float = min(vp_w - 24.0, MAX_W)
	vbox.custom_minimum_size.x = target_w
	vbox.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	# Force the actual size so the layout engine doesn't expand beyond target_w.
	vbox.set_deferred("size", Vector2(target_w, vbox.size.y))


func enter(params: Dictionary = {}) -> void:
	# Connect buttons with connection guards to prevent signal stacking
	if town_btn and not town_btn.pressed.is_connected(_on_town_pressed):
		town_btn.pressed.connect(_on_town_pressed)
	if inventory_btn and not inventory_btn.pressed.is_connected(_on_inventory_pressed):
		inventory_btn.pressed.connect(_on_inventory_pressed)
	if marketplace_btn and not marketplace_btn.pressed.is_connected(_on_marketplace_pressed):
		marketplace_btn.pressed.connect(_on_marketplace_pressed)
	if achievements_btn and not achievements_btn.pressed.is_connected(_on_achievements_pressed):
		achievements_btn.pressed.connect(_on_achievements_pressed)
	if settings_btn and not settings_btn.pressed.is_connected(_on_settings_pressed):
		settings_btn.pressed.connect(_on_settings_pressed)
	if guilds_btn and not guilds_btn.pressed.is_connected(_on_guilds_pressed):
		guilds_btn.pressed.connect(_on_guilds_pressed)
	if play_game_btn and not play_game_btn.pressed.is_connected(_on_play_game_pressed):
		play_game_btn.pressed.connect(_on_play_game_pressed)
#	if online_battle_btn and not online_battle_btn.pressed.is_connected(_on_online_battle_pressed):
#		online_battle_btn.pressed.connect(_on_online_battle_pressed)

	# Connect to PlayerData for live updates (Req 1.5)
	if not PlayerData.data_changed.is_connected(_refresh_display):
		PlayerData.data_changed.connect(_refresh_display)

	# Pre-fetch guild membership after initial render so tapping Guilds goes straight to guild_detail
	if get_node_or_null("/root/Guilds") != null and PlayerData.guild_id != "":
		LazyLoader.schedule_deferred("GuildRefresh", func() -> void:
			if get_node_or_null("/root/Guilds") == null:
				return
			var gm: Node = Guilds.manager
			if is_instance_valid(gm) and not gm.is_in_guild():
				gm.refresh_all()
		)

	# Workshop entry — built dynamically to avoid editing the home scene.
	_build_workshop_button()

	# Active Bonuses overview — built dynamically (no scene edit).
	_build_active_bonuses_button()

	# Pending-trades icon (shown to both players while a trade is open).
	_build_trades_button()

	# Build dynamic UI elements safely
	_build_xp_bar()
	_build_daily_bonus_section()
	_build_streak_label()
	_build_tutorial_button()

	# Populate all displayed values from current state (Req 9.3)
	_refresh_display()

	# Apply cohesive card/grid layout and visual polish
	_apply_home_redesign()

	# Show name prompt on first launch
	if not PlayerData.has_set_name:
		call_deferred("_show_name_prompt")
	elif get_node_or_null("/root/MarketplaceAccount") != null:
		## Link the in-game name with the online account (retries each time the
		## home screen opens until it succeeds — covers players who were offline).
		if not MarketplaceAccount.name_needs_change.is_connected(_on_name_needs_change):
			MarketplaceAccount.name_needs_change.connect(_on_name_needs_change)
		if MarketplaceAccount.pending_name_change_reason != "":
			call_deferred("_show_name_prompt", MarketplaceAccount.pending_name_change_reason)
		else:
			MarketplaceAccount.sync_identity()


func exit() -> void:
	# Disconnect all autoload signals (Req 1.6, 10.2)
	if PlayerData.data_changed.is_connected(_refresh_display):
		PlayerData.data_changed.disconnect(_refresh_display)
	if get_node_or_null("/root/Social") != null and Social.is_trades_loaded() \
			and Social.trades.trades_changed.is_connected(_update_trades_button):
		Social.trades.trades_changed.disconnect(_update_trades_button)
	if get_node_or_null("/root/MarketplaceAccount") != null \
			and MarketplaceAccount.name_needs_change.is_connected(_on_name_needs_change):
		MarketplaceAccount.name_needs_change.disconnect(_on_name_needs_change)


## The local name couldn't be claimed online (taken / no longer allowed) — ask
## the player for a new one. Free, and can't be skipped.
func _on_name_needs_change(reason: String) -> void:
	_show_name_prompt(reason)


func get_screen_name() -> String:
	return "home"


## Adds a Workshop button (matches the Town button's look) below Town.
func _build_workshop_button() -> void:
	var existing := vbox.get_node_or_null("WorkshopBtn")
	if existing != null:
		return
	var btn := Button.new()
	btn.name = "WorkshopBtn"
	btn.text = "Workshop"
	if town_btn:
		btn.size_flags_horizontal = town_btn.size_flags_horizontal
		btn.custom_minimum_size = town_btn.custom_minimum_size
		var fs := town_btn.get_theme_font_size("font_size")
		if fs > 0:
			btn.add_theme_font_size_override("font_size", fs)
	btn.pressed.connect(_on_workshop_pressed)
	vbox.add_child(btn)
	if town_btn:
		vbox.move_child(btn, town_btn.get_index() + 1)


func _on_workshop_pressed() -> void:
	_get_navigator().navigate_to("workshop")


## Adds an "Active Bonuses" button (matches the other nav buttons) that opens a
## read-only overview of every active bonus and the combined totals.
func _build_active_bonuses_button() -> void:
	if vbox.has_node("ActiveBonusesBtn"):
		return
	var btn := Button.new()
	btn.name = "ActiveBonusesBtn"
	btn.text = "📊 Active Bonuses"
	if town_btn:
		btn.size_flags_horizontal = town_btn.size_flags_horizontal
		btn.custom_minimum_size = town_btn.custom_minimum_size
		var fs := town_btn.get_theme_font_size("font_size")
		if fs > 0:
			btn.add_theme_font_size_override("font_size", fs)
	btn.pressed.connect(_on_active_bonuses_pressed)
	vbox.add_child(btn)
	## Place it just below the Workshop button if present, else below Town.
	var anchor := vbox.get_node_or_null("WorkshopBtn")
	if anchor == null:
		anchor = town_btn
	if anchor:
		vbox.move_child(btn, anchor.get_index() + 1)


func _on_active_bonuses_pressed() -> void:
	_get_navigator().navigate_to("active_bonuses")


## "🤝 Trades" button at the top of the home column. Visible only while you have
## an open trade (started by you OR by another player); highlights when the
## other player has accepted and it's your turn.
func _build_trades_button() -> void:
	if get_node_or_null("/root/Social") == null:
		return
	var btn := vbox.get_node_or_null("TradesBtn") as Button
	if btn == null:
		btn = Button.new()
		btn.name = "TradesBtn"
		btn.visible = false
		if town_btn:
			btn.size_flags_horizontal = town_btn.size_flags_horizontal
			btn.custom_minimum_size = town_btn.custom_minimum_size
		btn.pressed.connect(func(): _get_navigator().navigate_to("trades"))
		vbox.add_child(btn)
		vbox.move_child(btn, 0)
	if Social.is_trades_loaded():
		if not Social.trades.trades_changed.is_connected(_update_trades_button):
			Social.trades.trades_changed.connect(_update_trades_button)
		_update_trades_button()
		Social.trades.refresh()
	else:
		LazyLoader.schedule_deferred("HomeTradesInit", func() -> void:
			if not is_instance_valid(self) or get_node_or_null("/root/Social") == null:
				return
			if not Social.trades.trades_changed.is_connected(_update_trades_button):
				Social.trades.trades_changed.connect(_update_trades_button)
			_update_trades_button()
			Social.trades.refresh()
		)


func _update_trades_button() -> void:
	if not is_instance_valid(vbox):
		return
	var btn := vbox.get_node_or_null("TradesBtn") as Button
	if btn == null:
		return
	var n: int = Social.trades.open_count()
	btn.visible = n > 0
	var waiting: int = Social.trades.waiting_on_me_count()
	btn.text = "🤝 Trades (%d open)%s" % [n, "  •  %d waiting for you!" % waiting if waiting > 0 else ""]
	btn.add_theme_color_override("font_color", Color(0.5, 1.0, 0.5) if waiting > 0 else Color(1.0, 0.9, 0.5))


## Adds a Guilds button below Settings (matches the other nav buttons' look).
func _build_guilds_button() -> void:
	if vbox.has_node("GuildsBtn"):
		return
	var btn := Button.new()
	btn.name = "GuildsBtn"
	btn.text = "⚔️ Guilds"
	if settings_btn:
		btn.size_flags_horizontal = settings_btn.size_flags_horizontal
		btn.custom_minimum_size = settings_btn.custom_minimum_size
		var fs := settings_btn.get_theme_font_size("font_size")
		if fs > 0:
			btn.add_theme_font_size_override("font_size", fs)
	btn.pressed.connect(_on_guilds_pressed)
	vbox.add_child(btn)
	if settings_btn:
		vbox.move_child(btn, settings_btn.get_index() + 1)


func _on_guilds_pressed() -> void:
	if get_node_or_null("/root/Guilds") != null and Guilds.manager.is_in_guild():
		_get_navigator().navigate_to("guild_detail")
	else:
		_get_navigator().navigate_to("guilds")


## Adds a one-time "Start Guided Tutorial" button above Town, visible only until
## the player has started (or completed) the tutorial. Disappears after tapping.
func _build_tutorial_button() -> void:
	## Already shown or already used — don't show again.
	if PlayerData.tutorial_completed or PlayerData.tutorial_step_index >= 0 or PlayerData.tutorial_home_dismissed:
		return
	## Only build once per enter().
	if vbox.has_node("TutorialStartBtn"):
		return

	var btn := Button.new()
	btn.name = "TutorialStartBtn"
	btn.text = "📖 Start Guided Tutorial"
	if town_btn:
		btn.size_flags_horizontal = town_btn.size_flags_horizontal
		btn.custom_minimum_size = town_btn.custom_minimum_size
		var fs := town_btn.get_theme_font_size("font_size")
		if fs > 0:
			btn.add_theme_font_size_override("font_size", fs)
	btn.add_theme_color_override("font_color", Color(0.4, 1.0, 0.6))
	btn.pressed.connect(func():
		PlayerData.tutorial_home_dismissed = true
		PlayerData.save_data()
		var ts := get_node_or_null("/root/TutorialSystem")
		if ts != null and ts.has_method("start_tutorial"):
			ts.start_tutorial()
		btn.queue_free())
	vbox.add_child(btn)
	## Place it at the very top of vbox (index 0) so it's easy to spot.
	vbox.move_child(btn, 0)


func _on_settings_pressed() -> void:
	SettingsScreen.show_popup(self)


## ── Private: Refresh display from autoload data ──────────────────


func _refresh_display() -> void:
	player_info_label.text = "   %s  —  Level %d/%d" % [PlayerData.player_name, PlayerData.level, PlayerData.peak_level]
	coin_label.text = "   Coins: %s" % PlayerData.format_number(PlayerData.coins)
	## Population: prospectors + farmers / what your houses allow.
	if get_node_or_null("/root/Population") != null:
		coin_label.text += "     👥 Population: %s" % Population.display_text()

	if inventory_label:
		inventory_label.visible = false

	if PlayerData.level < 4:
		play_game_btn.text = "🔒 Play Game of Pho — Lv.4"
		play_game_btn.modulate = Color(0.7, 0.7, 0.7)
	else:
		play_game_btn.text = "Play Game of Pho"
		play_game_btn.modulate = Color.WHITE

	_update_xp_bar()
	_update_daily_bonus_ui()
	_update_streak_label()


## ── Private: XP Bar ──────────────────────────────────────────────


func _build_xp_bar() -> void:
	if vbox.has_node("XPBar"):
		return
		
	var xp_container := HBoxContainer.new()
	xp_container.name = "XPBar"
	xp_container.add_theme_constant_override("separation", 6)

	var xp_label := Label.new()
	xp_label.name = "XPLabel"
	xp_label.theme_type_variation = &"HudLabel"
	xp_label.add_theme_font_size_override("font_size", 11)
	xp_container.add_child(xp_label)

	var bar := ProgressBar.new()
	bar.name = "XPProgress"
	bar.custom_minimum_size = Vector2(150, 16)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.max_value = PlayerData.xp_for_next_level()
	bar.show_percentage = false
	xp_container.add_child(bar)

	var insert_idx := coin_label.get_index() + 1
	vbox.add_child(xp_container)
	vbox.move_child(xp_container, insert_idx)


func _update_xp_bar() -> void:
	var xp_bar_node: Node = vbox.find_child("XPBar", true, false)
	if xp_bar_node == null:
		return
	var xp_label: Label = xp_bar_node.get_node("XPLabel")
	var bar: ProgressBar = xp_bar_node.get_node("XPProgress")
	var current_lvl_start: int = PlayerData.cumulative_xp_for_level(PlayerData.level)
	var next_lvl_start: int = PlayerData.cumulative_xp_for_level(PlayerData.level + 1)
	if PlayerData.level >= PlayerData.MAX_LEVEL:
		## Level capped: XP still accumulates (and can be spent); show a full bar.
		xp_label.text = "   XP: %s (MAX LEVEL)" % PlayerData.format_number(PlayerData.xp)
		bar.min_value = 0
		bar.max_value = 1
		bar.value = 1
		return
	xp_label.text = "   XP: %s / %s" % [PlayerData.format_number(PlayerData.xp), PlayerData.format_number(next_lvl_start)]
	bar.min_value = current_lvl_start
	bar.max_value = next_lvl_start
	bar.value = PlayerData.xp


## ── Private: Daily Bonus ─────────────────────────────────────────


func _build_daily_bonus_section() -> void:
	if vbox.has_node("DailyBonusSection"):
		return

	var section := VBoxContainer.new()
	section.name = "DailyBonusSection"
	section.add_theme_constant_override("separation", 4)

	var title_label := Label.new()
	title_label.name = "DailyTitle"
	title_label.text = "── Bonuses ──"
	title_label.theme_type_variation = &"HudGoldLabel"
	title_label.add_theme_font_size_override("font_size", 12)
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	section.add_child(title_label)

	var btn_row := HBoxContainer.new()
	btn_row.name = "DailyRow"
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_row.add_theme_constant_override("separation", 10)

	var daily_btn := Button.new()
	daily_btn.name = "DailyBtn"
	daily_btn.custom_minimum_size = Vector2(64, 64)
	daily_btn.focus_mode = Control.FOCUS_NONE
	daily_btn.pressed.connect(_on_claim_daily_bonus)

	var tex := load("res://Assets/daily_bonus.png")
	if tex:
		var sprite := TextureRect.new()
		sprite.texture = tex
		sprite.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		sprite.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		sprite.set_anchors_preset(Control.PRESET_FULL_RECT)
		sprite.mouse_filter = Control.MOUSE_FILTER_IGNORE
		daily_btn.add_child(sprite)

	btn_row.add_child(daily_btn)

	var info_label := Label.new()
	info_label.name = "DailyInfo"
	info_label.theme_type_variation = &"HudLabel"
	info_label.add_theme_font_size_override("font_size", 11)
	btn_row.add_child(info_label)

	section.add_child(btn_row)

	var insert_idx := inventory_label.get_index()
	vbox.add_child(section)
	vbox.move_child(section, insert_idx)


func _update_daily_bonus_ui() -> void:
	var section_node: VBoxContainer = vbox.find_child("DailyBonusSection", true, false) as VBoxContainer
	if section_node == null:
		return
	var daily_btn: Button = section_node.get_node("DailyRow/DailyBtn")
	var info_label: Label = section_node.get_node("DailyRow/DailyInfo")

	if PlayerData.can_claim_daily():
		daily_btn.disabled = false
		daily_btn.modulate = Color.WHITE
		var next_reward := PlayerData.get_daily_bonus_amount()
		info_label.text = "Daily Bonus: +%s\nStreak: %d days\nClick to claim!" % [
			PlayerData.format_number(next_reward), PlayerData.get_daily_streak()]
	else:
		daily_btn.disabled = true
		daily_btn.modulate = Color(0.5, 0.5, 0.5)
		var cooldown := PlayerData.get_daily_cooldown_remaining()
		info_label.text = "Daily Bonus: claimed!\nStreak: %d days\nNext in: %s" % [
			PlayerData.get_daily_streak(), FormatUtils.format_duration(cooldown)]


func _on_claim_daily_bonus() -> void:
	var reward := PlayerData.claim_daily_bonus()
	if reward > 0:
		var popup := AcceptDialog.new()
		popup.title = "Daily Bonus!"
		popup.dialog_text = "Day %d streak! +%s coins!" % [PlayerData.get_daily_streak(), PlayerData.format_number(reward)]
		popup.get_label().add_theme_color_override("font_color", Color(0.96, 0.93, 0.82))
		popup.confirmed.connect(func():
			popup.queue_free()
			_refresh_display()
		)
		add_child(popup)
		popup.popup_centered()
		_refresh_display()


## ── Private: Streak Label ────────────────────────────────────────


func _build_streak_label() -> void:
	if vbox.has_node("StreakLabel"):
		return

	var streak_lbl := Label.new()
	streak_lbl.name = "StreakLabel"
	streak_lbl.theme_type_variation = &"HudLabel"
	streak_lbl.add_theme_font_size_override("font_size", 11)

	var insert_idx := inventory_label.get_index() + 1
	vbox.add_child(streak_lbl)
	vbox.move_child(streak_lbl, insert_idx)


func _update_streak_label() -> void:
	var streak_lbl: Label = vbox.find_child("StreakLabel", true, false) as Label
	if streak_lbl == null:
		return
	streak_lbl.text = "   🔥 Win Streak: %d (Best: %d)  |  Mining: %d (Best: %d)" % [
		Achievements._current_streak, Achievements.best_win_streak,
		Achievements._current_mining_streak, Achievements.best_mining_streak]


## ── Private: Home Screen Visual Redesign ──────────────────────────


func _make_card_style(
		bg: Color = Color(0.06, 0.12, 0.08, 0.45),
		border: Color = Color(0.38, 0.72, 0.42, 0.45),
		radius: int = 10,
		pad_x: int = 12,
		pad_y: int = 8
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.22)
	sb.shadow_size = 4
	sb.shadow_offset = Vector2(0, 2)
	return sb


func _style_nav_button(btn: Button, accent: bool = false) -> void:
	if btn == null:
		return
	var base_bg := Color(0.32, 0.80, 0.44, 0.95) if accent else Color(0.38, 0.78, 0.48, 0.92)
	var hover_bg := Color(0.40, 0.86, 0.52, 0.98) if accent else Color(0.45, 0.84, 0.55, 0.98)
	var press_bg := Color(0.26, 0.66, 0.36, 0.98) if accent else Color(0.30, 0.66, 0.39, 0.98)
	var border_col := Color(0.14, 0.36, 0.19, 0.85)

	var normal := _make_card_style(base_bg, border_col, 10, 10, 8)
	normal.border_width_bottom = 3
	var hover := _make_card_style(hover_bg, border_col, 10, 10, 8)
	hover.border_width_bottom = 3
	var pressed := _make_card_style(press_bg, border_col, 10, 10, 10)
	pressed.border_width_bottom = 1
	pressed.content_margin_top = 10
	pressed.content_margin_bottom = 6

	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("focus", hover)
	btn.add_theme_color_override("font_color", UIColors.TEXT_DARK)
	btn.add_theme_color_override("font_hover_color", UIColors.TEXT_DARK)
	btn.add_theme_color_override("font_pressed_color", UIColors.TEXT_DARK)
	btn.custom_minimum_size.y = 44
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _apply_home_redesign() -> void:
	if vbox == null:
		return
	vbox.add_theme_constant_override("separation", 12)

	# 1. Profile Card (Player info + Coins/Pop + XP Bar)
	if not vbox.has_node("ProfileCard"):
		var profile_card := PanelContainer.new()
		profile_card.name = "ProfileCard"
		profile_card.add_theme_stylebox_override("panel", _make_card_style())
		var profile_vb := VBoxContainer.new()
		profile_vb.add_theme_constant_override("separation", 6)
		profile_card.add_child(profile_vb)
		vbox.add_child(profile_card)
		vbox.move_child(profile_card, 0)

		for node in [player_info_label, coin_label, vbox.get_node_or_null("XPBar")]:
			if node != null:
				node.reparent(profile_vb)

		UIColors.apply_hud_text(player_info_label, UIColors.TEXT_GOLD, 2)
		UIColors.apply_hud_text(coin_label, UIColors.TEXT_LIGHT, 2)
		var xp_progress := profile_card.find_child("XPProgress", true, false) as ProgressBar
		if xp_progress != null:
			var bg_sb := StyleBoxFlat.new()
			bg_sb.bg_color = Color(0.05, 0.06, 0.08, 0.9)
			bg_sb.set_corner_radius_all(6)
			var fill_sb := StyleBoxFlat.new()
			fill_sb.bg_color = Color(0.32, 0.78, 0.42, 1.0)
			fill_sb.set_corner_radius_all(6)
			xp_progress.add_theme_stylebox_override("background", bg_sb)
			xp_progress.add_theme_stylebox_override("fill", fill_sb)

	# 2. 2-Column Navigation Grid
	if not vbox.has_node("NavGrid"):
		var nav_grid := GridContainer.new()
		nav_grid.name = "NavGrid"
		nav_grid.columns = 2
		nav_grid.add_theme_constant_override("h_separation", 10)
		nav_grid.add_theme_constant_override("v_separation", 10)
		nav_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbox.add_child(nav_grid)
		var profile_card := vbox.get_node_or_null("ProfileCard")
		if profile_card != null:
			vbox.move_child(nav_grid, profile_card.get_index() + 1)

		var nav_buttons: Array[Node] = [
			town_btn,
			vbox.get_node_or_null("WorkshopBtn"),
			vbox.get_node_or_null("ActiveBonusesBtn"),
			inventory_btn,
			marketplace_btn,
			achievements_btn,
			guilds_btn,
			settings_btn,
		]
		for b in nav_buttons:
			if b != null and b is Button:
				b.reparent(nav_grid)
				_style_nav_button(b as Button, false)

	# Style prominent action buttons (Play Game / Trades)
	if play_game_btn != null:
		_style_nav_button(play_game_btn, true)
	var trades_btn := vbox.get_node_or_null("TradesBtn") as Button
	if trades_btn != null:
		_style_nav_button(trades_btn, true)

	# 3. Daily Bonus & Streak Card
	if not vbox.has_node("BonusCard"):
		var daily_sec := vbox.get_node_or_null("DailyBonusSection")
		var streak_lbl := vbox.get_node_or_null("StreakLabel")
		if daily_sec != null or streak_lbl != null:
			var bonus_card := PanelContainer.new()
			bonus_card.name = "BonusCard"
			bonus_card.add_theme_stylebox_override("panel", _make_card_style())
			var bonus_vb := VBoxContainer.new()
			bonus_vb.add_theme_constant_override("separation", 8)
			bonus_card.add_child(bonus_vb)
			var bonus_spacer := Control.new()
			bonus_spacer.name = "BonusSpacer"
			bonus_spacer.custom_minimum_size = Vector2(0, 20)
			vbox.add_child(bonus_spacer)
			vbox.add_child(bonus_card)
			if daily_sec != null:
				daily_sec.reparent(bonus_vb)
				var daily_btn := daily_sec.find_child("DailyBtn", true, false) as Button
				if daily_btn != null:
					_style_nav_button(daily_btn, true)
					daily_btn.custom_minimum_size = Vector2(64, 64)
					daily_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
				var daily_title := daily_sec.find_child("DailyTitle", true, false) as Label
				if daily_title != null:
					UIColors.apply_hud_text(daily_title, UIColors.TEXT_GOLD, 2)
				var daily_info := daily_sec.find_child("DailyInfo", true, false) as Label
				if daily_info != null:
					UIColors.apply_hud_text(daily_info, UIColors.TEXT_LIGHT, 2)
			if streak_lbl != null:
				streak_lbl.reparent(bonus_vb)
				UIColors.apply_hud_text(streak_lbl as Label, UIColors.TEXT_MUTED_LIGHT, 2)


## ── Private: Button handlers ─────────────────────────────────────


func _on_town_pressed() -> void:
	_get_navigator().navigate_to("town")


func _on_inventory_pressed() -> void:
	_get_navigator().navigate_to("inventory")


func _on_marketplace_pressed() -> void:
	_get_navigator().navigate_to("marketplace")


func _on_achievements_pressed() -> void:
	_get_navigator().navigate_to("achievements")


func _on_play_game_pressed() -> void:
	if PlayerData.level < 4:
		coin_label.text = "Coins: %s  (Unlocks at Lv.4!)" % PlayerData.format_number(PlayerData.coins)
		return
	if PlayerData.get_inventory_size() == 0:
		coin_label.text = "Coins: %s  (Buy tiles first!)" % PlayerData.format_number(PlayerData.coins)
		return
	_get_navigator().navigate_to("setup")


func _on_online_battle_pressed() -> void:
	if multiplayer_menu_scene:
		get_tree().change_scene_to_packed(multiplayer_menu_scene)
	else:
		push_warning("HomeScreen: multiplayer_menu_scene is not assigned")


## ── Name prompt (first launch) ───────────────────────────────────


## Shows the name prompt. `reason` empty = first launch (then starts the
## tutorial). Non-empty = the current name can't be claimed online and the
## player must pick a new one (free). Only one prompt is shown at a time.
func _show_name_prompt(reason: String = "") -> void:
	if get_node_or_null("NamePrompt") != null:
		return
	var is_repick := reason != ""
	var popup := Window.new()
	popup.name = "NamePrompt"
	popup.title = "Choose a New Name" if is_repick else "Welcome!"
	popup.size = Vector2i(360, 350)
	popup.unresizable = true
	popup.always_on_top = true

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	popup.add_child(panel)

	var vbox_prompt := VBoxContainer.new()
	vbox_prompt.add_theme_constant_override("separation", 10)
	panel.add_child(vbox_prompt)

	var title_lbl := Label.new()
	title_lbl.text = "Choose Your Name"
	title_lbl.add_theme_font_size_override("font_size", 16)
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_prompt.add_child(title_lbl)

	var info_lbl := Label.new()
	if is_repick:
		info_lbl.text = "Your name \"%s\" can't be used online:\n%s\nPick a new one — it's free." % [
			PlayerData.player_name, reason]
	else:
		info_lbl.text = "This is your name in the game and the online market.\nPlease keep it friendly — no profanity!"
	info_lbl.add_theme_font_size_override("font_size", 11)
	info_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox_prompt.add_child(info_lbl)

	var name_input := LineEdit.new()
	name_input.placeholder_text = "Enter your name (2-16 characters)"
	name_input.max_length = 16
	name_input.add_theme_font_size_override("font_size", 14)
	name_input.custom_minimum_size.y = 40
	vbox_prompt.add_child(name_input)

	var error_lbl := Label.new()
	error_lbl.name = "ErrorLabel"
	error_lbl.add_theme_font_size_override("font_size", 11)
	error_lbl.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
	error_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_prompt.add_child(error_lbl)

	var confirm_btn := Button.new()
	confirm_btn.text = "Confirm"
	confirm_btn.add_theme_font_size_override("font_size", 14)
	confirm_btn.custom_minimum_size.y = 40
	vbox_prompt.add_child(confirm_btn)

	confirm_btn.pressed.connect(func():
		## Checks the name online (unique + rules) and reserves it. Offline:
		## saved locally and reserved the next time the game is online.
		confirm_btn.disabled = true
		error_lbl.text = "Checking name…"
		var result: String = await PlayerData.claim_initial_name(name_input.text)
		if not is_instance_valid(popup):
			return
		confirm_btn.disabled = false
		if result != "":
			error_lbl.text = result
			return
		popup.queue_free()
		_refresh_display()
		if is_repick:
			return
		PlayerData.tutorial_home_dismissed = true
		PlayerData.save_data()
		## Start the tutorial after the popup fully closes (deferred so the
		## Window is out of the tree before the overlay is added).
		var ts := get_node_or_null("/root/TutorialSystem")
		if ts != null and ts.has_method("start_tutorial"):
			ts.call_deferred("start_tutorial")
	)

	## Returning player (lost phone / reinstall)? Restore instead of starting a
	## new account — the restored account's name becomes their name.
	var account_restore_btn := Button.new()
	account_restore_btn.text = "🔑 I have a recovery code"
	account_restore_btn.add_theme_font_size_override("font_size", 12)
	account_restore_btn.custom_minimum_size.y = 34
	vbox_prompt.add_child(account_restore_btn)
	account_restore_btn.pressed.connect(func():
		show_restore_account_popup(self, func(_name: String):
			if is_instance_valid(popup):
				popup.queue_free()
			_refresh_display()
			## Returning player: skip the new-player tutorial prompt.
			PlayerData.tutorial_home_dismissed = true
			PlayerData.save_data()))

	popup.close_requested.connect(func():
		error_lbl.text = "Please enter a name to continue."
	)

	add_child(popup)
	popup.popup_centered()


## ── Restore account (recovery code) ──────────────────────────────

## Popup where a player enters a save backup code (PHO-XXXX-XXXX or offline
## PHO3:...) or a legacy account recovery code to restore their progress and
## online account onto this device. `on_restored(name)` runs after success.
static func show_restore_account_popup(host: Node, on_restored: Callable = Callable()) -> void:
	if host.get_node_or_null("RestorePopup") != null:
		return
	var popup := Window.new()
	popup.name = "RestorePopup"
	popup.title = "Restore Account"
	popup.size = Vector2i(360, 320)
	popup.unresizable = true
	popup.always_on_top = true

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	popup.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)

	var info := Label.new()
	info.text = "Enter your backup code (PHO-XXXX-XXXX) or account recovery code.\nThis restores your saved progress and online account onto this device."
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info.add_theme_font_size_override("font_size", 11)
	box.add_child(info)

	var code_input := LineEdit.new()
	code_input.placeholder_text = "PHO-XXXX-XXXX or recovery code"
	code_input.max_length = 0
	code_input.add_theme_font_size_override("font_size", 14)
	code_input.custom_minimum_size.y = 40
	box.add_child(code_input)

	var status := Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.add_theme_font_size_override("font_size", 11)
	status.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
	box.add_child(status)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	var cancel_btn := Button.new()
	cancel_btn.text = "Cancel"
	cancel_btn.custom_minimum_size = Vector2(0, 40)
	cancel_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel_btn.pressed.connect(popup.queue_free)
	row.add_child(cancel_btn)
	var go_btn := Button.new()
	go_btn.text = "Restore"
	go_btn.custom_minimum_size = Vector2(0, 40)
	go_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(go_btn)

	go_btn.pressed.connect(func():
		var raw_code := code_input.text.strip_edges()
		if raw_code.is_empty():
			status.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			status.text = "Enter your backup or recovery code."
			return

		var is_cloud_backup := SaveBackup.is_short_cloud_code(raw_code)
		var is_offline_backup := raw_code.to_upper().begins_with(SaveBackup.COMPRESSED_PREFIX)

		if is_cloud_backup or is_offline_backup:
			go_btn.disabled = true
			status.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
			status.text = "Downloading cloud backup…" if is_cloud_backup else "Restoring backup…"
			var err := ""
			if is_cloud_backup:
				var cloud_res: Dictionary = await SaveBackup.download_cloud_backup(raw_code)
				if not is_instance_valid(popup):
					return
				if not cloud_res.get("ok", false):
					err = str(cloud_res.get("error", "Cloud restore failed."))
			else:
				err = SaveBackup.import_code(raw_code)
			go_btn.disabled = false
			if err != "":
				status.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
				status.text = err
				return
			SaveBackup.reload_all_autoloads()
			PlayerData.data_changed.emit()
			if host.get_node_or_null("/root/Guilds") != null and Guilds.manager.has_method("refresh_all"):
				Guilds.manager.refresh_all()
			var restored_name := PlayerData.player_name
			if restored_name == "" and host.get_node_or_null("/root/MarketplaceAccount") != null:
				restored_name = MarketplaceAccount.username
			popup.queue_free()
			if host.get_node_or_null("/root/GameNotification") != null:
				var body := "Welcome back, %s!" % restored_name if restored_name != "" else "Your saved progress has been restored."
				GameNotification.show_message("Progress restored ✅", body)
			if on_restored.is_valid():
				on_restored.call(restored_name)
			return

		if host.get_node_or_null("/root/MarketplaceAccount") == null:
			status.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			status.text = "Online accounts are unavailable."
			return
		go_btn.disabled = true
		status.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
		status.text = "Restoring…"
		var res: Dictionary = await MarketplaceAccount.restore_from_code(raw_code)
		if not is_instance_valid(popup):
			return
		go_btn.disabled = false
		if not res.get("ok", false):
			status.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			status.text = str(res.get("error", "Restore failed."))
			return
		popup.queue_free()
		if host.get_node_or_null("/root/GameNotification") != null:
			GameNotification.show_message("Account restored ✅",
				"Welcome back, %s! (%s tokens)" % [str(res.get("username", "")),
				PlayerData.format_number(int(res.get("token_balance", 0)))])
		if on_restored.is_valid():
			on_restored.call(str(res.get("username", ""))))
	popup.close_requested.connect(popup.queue_free)

	host.add_child(popup)
	popup.popup_centered()
