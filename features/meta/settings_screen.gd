class_name SettingsScreen
extends RefCounted
## Relocated settings popup: name change, account restore, hotbar customization,
## notification preferences, cheat codes, save backup/restore, and progress wipe.

const _PromoAdminModal := preload("uid://dkgbruccuy1nd")
const _DebugOverlay := preload("uid://bruqrgkjte7k1")


static func show_popup(host: Node) -> void:
	var vbox_settings := VBoxContainer.new()
	vbox_settings.add_theme_constant_override("separation", 10)
	vbox_settings.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# Current name display
	var current_lbl := Label.new()
	current_lbl.text = "Current Name: %s" % PlayerData.player_name
	current_lbl.add_theme_font_size_override("font_size", 12)
	current_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_settings.add_child(current_lbl)

	# Name change section — ONE name for the game and the online market.
	var free_rename := host.get_node_or_null("/root/MarketplaceAccount") != null \
		and bool(MarketplaceAccount.free_name_change)
	var cost := 0 if free_rename else PlayerData.get_name_change_cost()
	var cost_lbl := Label.new()
	cost_lbl.text = ("Change name: FREE (one-time)" if free_rename
		else "Change name: %s coins" % PlayerData.format_number(cost)) \
		+ "\nUpdates your in-game and online market name. Needs internet."
	cost_lbl.add_theme_font_size_override("font_size", 11)
	cost_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cost_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox_settings.add_child(cost_lbl)

	var name_input := LineEdit.new()
	name_input.placeholder_text = "New name (2-16 characters)"
	name_input.max_length = 16
	name_input.add_theme_font_size_override("font_size", 14)
	name_input.custom_minimum_size.y = 40
	vbox_settings.add_child(name_input)

	var error_lbl := Label.new()
	error_lbl.add_theme_font_size_override("font_size", 11)
	error_lbl.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
	error_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_settings.add_child(error_lbl)

	var change_btn := Button.new()
	change_btn.text = "Change Name (Free)" if free_rename \
		else "Change Name (%s)" % PlayerData.format_number(cost)
	change_btn.add_theme_font_size_override("font_size", 13)
	change_btn.custom_minimum_size.y = 36
	change_btn.disabled = PlayerData.coins < cost
	vbox_settings.add_child(change_btn)

	change_btn.pressed.connect(func():
		## Server first (uniqueness), then coins are charged + local name updated.
		change_btn.disabled = true
		error_lbl.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
		error_lbl.text = "Checking name…"
		var result: String = await PlayerData.change_name(name_input.text)
		if not is_instance_valid(change_btn):
			return
		if result != "":
			error_lbl.text = result
			change_btn.disabled = PlayerData.coins < cost
			return
		current_lbl.text = "Current Name: %s" % PlayerData.player_name
		var new_cost := PlayerData.get_name_change_cost()
		cost_lbl.text = "Change name: %s coins\nUpdates your in-game and online market name. Needs internet." % \
			PlayerData.format_number(new_cost)
		change_btn.text = "Change Name (%s)" % PlayerData.format_number(new_cost)
		change_btn.disabled = PlayerData.coins < new_cost
		error_lbl.text = "Name changed!"
		error_lbl.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3))
	)

	## Pick which 5 screens fill the hotbar after Home.
	var hotbar_btn := Button.new()
	hotbar_btn.text = "🔧 Customise Hotbar"
	hotbar_btn.add_theme_font_size_override("font_size", 12)
	hotbar_btn.custom_minimum_size.y = 36
	hotbar_btn.pressed.connect(func(): HotbarConfig.open_picker(host))
	vbox_settings.add_child(hotbar_btn)

	# ── Notifications Section ────────────────────────────────────────
	var notif_sep := HSeparator.new()
	vbox_settings.add_child(notif_sep)

	var notif_title := Label.new()
	notif_title.text = "Notifications"
	notif_title.add_theme_font_size_override("font_size", 13)
	notif_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_settings.add_child(notif_title)

	var daily_cb := CheckBox.new()
	daily_cb.text = "Daily bonus ready"
	daily_cb.add_theme_font_size_override("font_size", 12)
	daily_cb.button_pressed = PlayerData.is_notification_enabled("daily_bonus")
	daily_cb.toggled.connect(func(on): PlayerData.set_notification_enabled("daily_bonus", on))
	vbox_settings.add_child(daily_cb)

	## Garden / Orchard / Saw / Foundry: alert when 1/2, 3/4 or all of it is
	## ready (values are percents; see PlayerData.NOTIFY_PCT_OPTIONS).
	var pct_options := [["1/2", 50], ["3/4", 75], ["Max", 100]]
	vbox_settings.add_child(_build_notif_threshold_row(
		"garden", "Garden ready to harvest", pct_options))

	## Orchard: a reminder every 3 hr / 6 hr / day since the last harvest
	## while fruit is ready (values are hours).
	vbox_settings.add_child(_build_notif_threshold_row(
		"orchard", "Orchard fruit to pick",
		[["3 hr", 3], ["6 hr", 6], ["Daily", 24]]))

	vbox_settings.add_child(_build_notif_threshold_row(
		"workshop", "Saw gems polished", pct_options))

	vbox_settings.add_child(_build_notif_threshold_row(
		"foundry", "Foundry bars ready", pct_options))

	var missions_cb := CheckBox.new()
	missions_cb.text = "Missions ready to claim"
	missions_cb.add_theme_font_size_override("font_size", 12)
	missions_cb.button_pressed = PlayerData.is_notification_enabled("missions")
	missions_cb.toggled.connect(func(on): PlayerData.set_notification_enabled("missions", on))
	vbox_settings.add_child(missions_cb)

	_build_discord_link_section(vbox_settings, host)

	# ── Cheat Code Section ──────────────────────────────────────────
	var cheat_sep := HSeparator.new()
	vbox_settings.add_child(cheat_sep)

	var cheat_title := Label.new()
	cheat_title.text = "Cheat Code"
	cheat_title.add_theme_font_size_override("font_size", 13)
	cheat_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_settings.add_child(cheat_title)

	var cheat_input := LineEdit.new()
	cheat_input.placeholder_text = "Enter code..."
	cheat_input.add_theme_font_size_override("font_size", 14)
	cheat_input.custom_minimum_size.y = 40
	vbox_settings.add_child(cheat_input)

	var cheat_msg := Label.new()
	cheat_msg.add_theme_font_size_override("font_size", 11)
	cheat_msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_settings.add_child(cheat_msg)

	var redeem_btn := Button.new()
	redeem_btn.text = "Redeem"
	redeem_btn.add_theme_font_size_override("font_size", 13)
	redeem_btn.custom_minimum_size.y = 36
	vbox_settings.add_child(redeem_btn)

	## Admin-only Cheat Code Manager (shown only when Supabase confirms game_admins).
	var admin_cheats_btn := Button.new()
	admin_cheats_btn.text = "🛠 Manage Cheat Codes"
	admin_cheats_btn.add_theme_font_size_override("font_size", 12)
	admin_cheats_btn.custom_minimum_size.y = 34
	admin_cheats_btn.visible = _PromoAdminModal.is_cached_admin(host)
	admin_cheats_btn.pressed.connect(func(): _PromoAdminModal.open(host))
	vbox_settings.add_child(admin_cheats_btn)
	if not admin_cheats_btn.visible:
		_reveal_if_promo_admin(host, admin_cheats_btn)

	redeem_btn.pressed.connect(func():
		var code := cheat_input.text.strip_edges()
		if code == "SlothsCashStash":
			if PlayerData.cash_stash_lifetime_granted >= PlayerData.CASH_STASH_LIFETIME_CAP:
				cheat_msg.text = "Code has reached its lifetime limit."
				cheat_msg.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
				return
			_show_cash_stash_popup(host, cheat_input, cheat_msg)
			return
		redeem_btn.disabled = true
		cheat_msg.text = "Checking code…"
		cheat_msg.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
		var result: Dictionary = await PlayerData.redeem_code_async(code)
		if not is_instance_valid(redeem_btn):
			return
		redeem_btn.disabled = false
		if bool(result.get("ok", false)):
			cheat_msg.text = str(result.get("message", "✅ Code redeemed!"))
			var msg_color := Color(0.95, 0.85, 0.45) if bool(result.get("queued", false)) else Color(0.3, 1.0, 0.3)
			cheat_msg.add_theme_color_override("font_color", msg_color)
			cheat_input.text = ""
		else:
			cheat_msg.text = str(result.get("message", "Invalid code."))
			cheat_msg.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
	)

	# ── Backup / Restore Section ─────────────────────────────────────
	var backup_sep := HSeparator.new()
	vbox_settings.add_child(backup_sep)

	var backup_title := Label.new()
	backup_title.text = "Backup / Restore Progress"
	backup_title.add_theme_font_size_override("font_size", 13)
	backup_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_settings.add_child(backup_title)

	var backup_hint := Label.new()
	backup_hint.text = "Export a code to save your progress. Paste a code and Restore to load it (overwrites current progress)."
	backup_hint.add_theme_font_size_override("font_size", 10)
	backup_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	backup_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_settings.add_child(backup_hint)

	# Multi-line field holding the backup code (used for both export display and import input)
	var backup_field := TextEdit.new()
	backup_field.placeholder_text = "Export shows your code here. Use the Paste button to load a code to Restore."
	backup_field.custom_minimum_size = Vector2(0, 90)
	backup_field.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	backup_field.add_theme_font_size_override("font_size", 9)
	## Dark grey code text so it reads against the light panel background.
	backup_field.add_theme_color_override("font_color", Color(0.92, 0.92, 0.95))
	backup_field.add_theme_color_override("font_readonly_color", Color(0.92, 0.92, 0.95))
	## Hide the caret and its current-line highlight — in this read-only field
	## they render as a horizontal bar striking through the code text.
	backup_field.caret_type = TextEdit.CARET_TYPE_LINE
	backup_field.caret_blink = false
	backup_field.caret_draw_when_editable_disabled = false
	backup_field.highlight_current_line = false
	backup_field.add_theme_color_override("current_line_color", Color(0, 0, 0, 0))
	backup_field.add_theme_color_override("caret_color", Color(0, 0, 0, 0))
	## Read-only: on Android, pasting directly into a TextEdit can freeze the app.
	## The code is set programmatically via Export / the Paste button instead.
	backup_field.editable = false
	backup_field.context_menu_enabled = false
	backup_field.selecting_enabled = true  ## still allow selecting to copy manually
	vbox_settings.add_child(backup_field)

	var backup_msg := Label.new()
	backup_msg.add_theme_font_size_override("font_size", 11)
	backup_msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	backup_msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox_settings.add_child(backup_msg)

	var backup_btn_row := HBoxContainer.new()
	backup_btn_row.add_theme_constant_override("separation", 6)
	backup_btn_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox_settings.add_child(backup_btn_row)

	var export_btn := Button.new()
	export_btn.text = "Export"
	export_btn.add_theme_font_size_override("font_size", 12)
	export_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	export_btn.custom_minimum_size = Vector2(0, 36)
	backup_btn_row.add_child(export_btn)

	var copy_btn := Button.new()
	copy_btn.text = "Copy"
	copy_btn.add_theme_font_size_override("font_size", 12)
	copy_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy_btn.custom_minimum_size = Vector2(0, 36)
	backup_btn_row.add_child(copy_btn)

	var paste_btn := Button.new()
	paste_btn.text = "Paste"
	paste_btn.add_theme_font_size_override("font_size", 12)
	paste_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	paste_btn.custom_minimum_size = Vector2(0, 36)
	backup_btn_row.add_child(paste_btn)

	var restore_btn := Button.new()
	restore_btn.text = "Restore"
	restore_btn.add_theme_font_size_override("font_size", 12)
	restore_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	restore_btn.custom_minimum_size = Vector2(0, 36)
	backup_btn_row.add_child(restore_btn)

	export_btn.pressed.connect(func():
		## Disable the button immediately to prevent double-taps.
		export_btn.disabled = true
		backup_msg.text = "⏳ Saving…"
		backup_msg.add_theme_color_override("font_color", Color(0.9, 0.9, 0.6))
		## Yield a frame so the label paints before the heavy work starts.
		await host.get_tree().process_frame

		## Flush every save to disk. Each save_data() is a disk write; spread
		## them across frames so the main thread doesn't stall for seconds.
		PlayerData.save_data()
		await host.get_tree().process_frame
		World.garden.save_data()
		await host.get_tree().process_frame
		if host.get_node_or_null("/root/World") != null:
			World.orchard.save_data()
		if host.get_node_or_null("/root/World") != null:
			World.workshop.save_data()
		await host.get_tree().process_frame
		MissionBoard.save_data()
		Achievements.save_data()
		await host.get_tree().process_frame

		backup_msg.text = "⏳ Creating backup…"
		await host.get_tree().process_frame

		if SaveBackup.is_cloud_available():
			var cloud_res: Dictionary = await SaveBackup.upload_cloud_backup()
			if cloud_res.get("ok", false):
				export_btn.disabled = false
				backup_field.text = str(cloud_res.get("code", ""))
				backup_msg.text = "✅ Cloud backup ready — save this short code."
				backup_msg.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3))
				return

		## Fallback to offline compressed code when cloud is unavailable.
		var code := SaveBackup.export_code()
		export_btn.disabled = false
		if code == "":
			backup_msg.text = "Nothing to export yet."
			backup_msg.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			return
		backup_field.text = code
		backup_msg.text = "✅ Offline backup code ready — copy and keep it safe."
		backup_msg.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3))
	)

	copy_btn.pressed.connect(func():
		if backup_field.text.strip_edges().is_empty():
			backup_msg.text = "Nothing to copy — Export first."
			backup_msg.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			return
		copy_btn.disabled = true
		backup_msg.text = "⏳ Copying…"
		backup_msg.add_theme_color_override("font_color", Color(0.9, 0.9, 0.6))
		## Yield so the label paints before the clipboard write (which can stall
		## for a moment on Android with a large string).
		await host.get_tree().process_frame
		DisplayServer.clipboard_set(backup_field.text)
		copy_btn.disabled = false
		backup_msg.text = "📋 Copied to clipboard."
		backup_msg.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3))
	)

	paste_btn.pressed.connect(func():
		## Pull the code from the clipboard programmatically (avoids the native
		## TextEdit paste that freezes on Android).
		var clip := ""
		if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
			clip = DisplayServer.clipboard_get()
		if clip.strip_edges().is_empty():
			backup_msg.text = "Clipboard is empty — copy your backup code first."
			backup_msg.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			return
		backup_field.text = clip
		backup_msg.text = "📋 Pasted from clipboard — tap Restore to load it."
		backup_msg.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3))
	)

	restore_btn.pressed.connect(func():
		var code := backup_field.text
		if code.strip_edges().is_empty():
			backup_msg.text = "Paste a backup code to restore."
			backup_msg.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			return
		# Confirm — restore overwrites all current progress.
		var confirm := ConfirmationDialog.new()
		confirm.title = "⚠️ Restore Progress"
		confirm.dialog_text = "This will overwrite ALL current progress with the backup. This cannot be undone.\n\nContinue?"
		confirm.ok_button_text = "Restore"
		host.add_child(confirm)
		_style_warning_dialog(host, confirm)
		# Pass state explicitly via bind() — nested lambdas don't reliably
		# capture the outer function's locals (backup_msg, code).
		confirm.confirmed.connect(_on_restore_confirmed.bind(code, backup_msg, confirm))
		confirm.canceled.connect(confirm.queue_free)
		confirm.popup_centered()
	)

	# ── Danger Zone: Delete All Progress ─────────────────────────────
	var danger_sep := HSeparator.new()
	vbox_settings.add_child(danger_sep)

	var delete_btn := Button.new()
	delete_btn.text = "🗑 Delete All Progress"
	delete_btn.add_theme_font_size_override("font_size", 13)
	delete_btn.add_theme_color_override("font_color", Color(1.0, 0.4, 0.4))
	delete_btn.custom_minimum_size = Vector2(0, 40)
	delete_btn.pressed.connect(_on_delete_all_pressed.bind(host, backup_msg))
	vbox_settings.add_child(delete_btn)

	var modal_layer := ModalHelper.show_modal(host, "Settings", vbox_settings, Vector2(380, 560))
	var title_lbl := modal_layer.find_child("ModalTitleLabel", true, false) as Label
	if title_lbl != null:
		title_lbl.mouse_filter = Control.MOUSE_FILTER_STOP
		var tap_state := {"count": 0, "last_ms": 0}
		title_lbl.gui_input.connect(func(event: InputEvent) -> void:
			var pressed := false
			if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
				pressed = true
			elif event is InputEventScreenTouch and event.pressed:
				pressed = true
			if not pressed:
				return
			var now := Time.get_ticks_msec()
			if now - int(tap_state["last_ms"]) > 1500:
				tap_state["count"] = 0
			tap_state["last_ms"] = now
			tap_state["count"] = int(tap_state["count"]) + 1
			if int(tap_state["count"]) >= 7:
				tap_state["count"] = 0
				_DebugOverlay.open(host)
		)


## Builds a notification row: an on/off checkbox plus a set of "threshold"
## toggle buttons (radio-style) that pick how many items/rows must be ready
## before the alert fires. `options` is an array of [label, value] pairs.
## category is the PlayerData notification key (workshop/foundry/garden/orchard).
static func _build_notif_threshold_row(category: String, label_text: String, options: Array) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)

	var cb := CheckBox.new()
	cb.text = label_text
	cb.add_theme_font_size_override("font_size", 12)
	cb.button_pressed = PlayerData.is_notification_enabled(category)
	cb.toggled.connect(func(on): PlayerData.set_notification_enabled(category, on))
	box.add_child(cb)

	## Threshold buttons on their own row, indented under the checkbox.
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)

	var indent := Control.new()
	indent.custom_minimum_size = Vector2(24, 0)
	row.add_child(indent)

	var prefix := Label.new()
	prefix.text = "Alert at:"
	prefix.add_theme_font_size_override("font_size", 11)
	prefix.add_theme_color_override("font_color", Color(0.8, 0.8, 0.75))
	row.add_child(prefix)

	var group := ButtonGroup.new()
	var current: int = PlayerData.get_notification_threshold(category)
	for opt in options:
		var opt_label: String = str(opt[0])
		var opt_value: int = int(opt[1])
		var btn := Button.new()
		btn.text = opt_label
		btn.toggle_mode = true
		btn.button_group = group
		btn.focus_mode = Control.FOCUS_NONE
		btn.add_theme_font_size_override("font_size", 11)
		btn.custom_minimum_size = Vector2(44, 30)
		btn.button_pressed = (opt_value == current)
		btn.pressed.connect(func(): PlayerData.set_notification_threshold(category, opt_value))
		row.add_child(btn)

	box.add_child(row)
	return box


## Applies cream-on-dark styling to a dialog so its text is legible on the
## game's dark theme, and sizes it to fit within the current viewport.
static func _style_warning_dialog(host: Node, dialog: AcceptDialog) -> void:
	const CREAM := Color(0.96, 0.93, 0.82)
	var lbl := dialog.get_label()
	if lbl:
		lbl.add_theme_color_override("font_color", CREAM)
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	## Keep warnings above the settings window so they can't hide behind it.
	dialog.always_on_top = true
	## Constrain the dialog to the viewport so it never spills off-screen.
	var vp := host.get_viewport().get_visible_rect().size
	var target_w: int = int(min(vp.x - 40.0, 320.0))
	dialog.max_size = Vector2i(int(vp.x - 20.0), int(vp.y - 40.0))
	dialog.size = Vector2i(target_w, 0)  ## height auto-fits the wrapped text
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.12, 0.10, 0.10, 0.98)
	bg.border_color = Color(0.8, 0.3, 0.3, 0.8)
	bg.set_border_width_all(2)
	bg.set_corner_radius_all(8)
	bg.content_margin_left = 16
	bg.content_margin_right = 16
	bg.content_margin_top = 14
	bg.content_margin_bottom = 14
	dialog.add_theme_stylebox_override("panel", bg)


## First warning: no backup / corrupted backup means progress is gone forever.
static func _on_delete_all_pressed(host: Node, backup_msg: Label) -> void:
	var warn1 := ConfirmationDialog.new()
	warn1.title = "⚠️ Delete ALL Progress?"
	warn1.dialog_text = "This permanently deletes ALL your local progress (game, garden, orchard, workshop, missions, achievements).\n\nYour online marketplace account — tokens and active listings — is NOT affected. Contact the developer if you need that erased.\n\nIf you do NOT have a backup code — or your backup is corrupted — you will have to RESTART from scratch.\n\nAre you absolutely sure?"
	warn1.ok_button_text = "Yes, continue"
	host.add_child(warn1)
	_style_warning_dialog(host, warn1)
	warn1.confirmed.connect(_on_delete_all_warn2.bind(host, backup_msg, warn1))
	warn1.canceled.connect(warn1.queue_free)
	warn1.popup_centered()


## Second warning: this is irreversible and the developer cannot recover it.
## Deferred so it shows AFTER the first dialog finishes closing this frame,
## otherwise the new popup can be suppressed by the closing one.
static func _on_delete_all_warn2(host: Node, backup_msg: Label, warn1: ConfirmationDialog) -> void:
	if is_instance_valid(warn1):
		warn1.queue_free()
	Callable(SettingsScreen, "_show_delete_warn2").call_deferred(host, backup_msg)


static func _show_delete_warn2(host: Node, backup_msg: Label) -> void:
	var warn2 := ConfirmationDialog.new()
	warn2.title = "⚠️ Final Warning"
	warn2.dialog_text = "This action CANNOT be undone.\n\nThe developer CANNOT override this or recover your data if something goes wrong. Once deleted, your progress is gone for good.\n\nDelete everything now?"
	warn2.ok_button_text = "Delete Everything"
	host.add_child(warn2)
	_style_warning_dialog(host, warn2)
	warn2.confirmed.connect(_on_delete_all_confirmed.bind(backup_msg, warn2))
	warn2.canceled.connect(warn2.queue_free)
	warn2.popup_centered()


## Both warnings accepted — wipe everything and refresh the UI.
static func _on_delete_all_confirmed(backup_msg: Label, warn2: ConfirmationDialog) -> void:
	SaveBackup.delete_all_progress()
	PlayerData.data_changed.emit()
	if is_instance_valid(backup_msg):
		backup_msg.text = "Local progress deleted. Your online marketplace account was left intact."
		backup_msg.add_theme_color_override("font_color", Color(0.96, 0.93, 0.82))
	if is_instance_valid(warn2):
		warn2.queue_free()


## Handles the confirmed "Restore" action. Receives references explicitly via
## bind() so it doesn't depend on lambda capture of the settings locals.
static func _on_restore_confirmed(code: String, backup_msg: Label, confirm: ConfirmationDialog) -> void:
	if is_instance_valid(confirm):
		confirm.queue_free()
	var err := ""
	if SaveBackup.is_short_cloud_code(code):
		if is_instance_valid(backup_msg):
			backup_msg.text = "⏳ Downloading cloud backup…"
			backup_msg.add_theme_color_override("font_color", Color(0.9, 0.9, 0.6))
		var res: Dictionary = await SaveBackup.download_cloud_backup(code)
		if not res.get("ok", false):
			err = str(res.get("error", "Cloud restore failed."))
	else:
		err = SaveBackup.import_code(code)

	if is_instance_valid(backup_msg):
		if err != "":
			backup_msg.text = err
			backup_msg.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
		else:
			backup_msg.text = "✅ Progress restored!"
			backup_msg.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3))
	if err == "":
		SaveBackup.reload_all_autoloads()
		PlayerData.data_changed.emit()


static func _show_cash_stash_popup(host: Node, cheat_input: LineEdit, cheat_msg: Label) -> void:
	var remaining := PlayerData.CASH_STASH_LIFETIME_CAP - PlayerData.cash_stash_lifetime_granted
	var popup := Window.new()
	popup.title = "💰 Sloth's Cash Stash"
	popup.size = Vector2i(340, 240)
	popup.unresizable = true
	popup.always_on_top = true

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	popup.add_child(panel)

	var vbox_stash := VBoxContainer.new()
	vbox_stash.add_theme_constant_override("separation", 10)
	panel.add_child(vbox_stash)

	var info_lbl := Label.new()
	info_lbl.text = "Enter an amount between 1 and 5,000,000.\n(Lifetime remaining: %s coins)" % PlayerData.format_number(remaining)
	info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info_lbl.add_theme_font_size_override("font_size", 12)
	vbox_stash.add_child(info_lbl)

	var amount_input := LineEdit.new()
	amount_input.placeholder_text = "e.g. 500k, 2.5m, 1000000"
	amount_input.max_length = 10
	amount_input.add_theme_font_size_override("font_size", 14)
	amount_input.custom_minimum_size.y = 40
	vbox_stash.add_child(amount_input)

	var error_lbl := Label.new()
	error_lbl.add_theme_font_size_override("font_size", 11)
	error_lbl.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
	error_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_stash.add_child(error_lbl)

	var btn_row := HBoxContainer.new()
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_row.add_theme_constant_override("separation", 12)
	vbox_stash.add_child(btn_row)

	var confirm_btn := Button.new()
	confirm_btn.text = "Confirm"
	confirm_btn.custom_minimum_size = Vector2(110, 36)
	confirm_btn.add_theme_font_size_override("font_size", 13)
	btn_row.add_child(confirm_btn)

	var cancel_btn := Button.new()
	cancel_btn.text = "Cancel"
	cancel_btn.custom_minimum_size = Vector2(110, 36)
	cancel_btn.add_theme_font_size_override("font_size", 13)
	btn_row.add_child(cancel_btn)

	confirm_btn.pressed.connect(func():
		var text := amount_input.text.strip_edges()
		var amount := _parse_shorthand_number(text)
		if amount < 0:
			error_lbl.text = "Invalid format. Try: 500k, 2.5m, 1000000"
			return
		var granted := PlayerData.redeem_cash_stash("SlothsCashStash", amount)
		if granted < 0:
			error_lbl.text = "Amount must be between 1 and 5,000,000."
			return
		cheat_input.text = ""
		if granted < amount:
			cheat_msg.text = "You requested more than you had available.\nGranted remaining balance: %s" % PlayerData.format_number(granted)
		else:
			cheat_msg.text = "✅ %s coins granted!" % PlayerData.format_number(granted)
		cheat_msg.add_theme_color_override("font_color", Color(0.0, 0.213, 0.006, 1.0))
		popup.queue_free()
	)

	cancel_btn.pressed.connect(popup.queue_free)
	popup.close_requested.connect(popup.queue_free)

	host.add_child(popup)
	popup.popup_centered()


## ── Shorthand Number Parser ──────────────────────────────────────


static func _parse_shorthand_number(text: String) -> int:
	if text.is_empty():
		return -1
	var lower := text.to_lower().strip_edges()
	var multiplier := 1
	var numeric := lower
	if lower.ends_with("m"):
		multiplier = 1_000_000
		numeric = lower.left(lower.length() - 1)
	elif lower.ends_with("k"):
		multiplier = 1_000
		numeric = lower.left(lower.length() - 1)
	if not numeric.is_valid_float():
		return -1
	var value := int(numeric.to_float() * multiplier)
	return value


static func _reveal_if_promo_admin(host: Node, btn: Button) -> void:
	var is_admin: bool = await _PromoAdminModal.is_current_user_admin(host)
	if is_admin and is_instance_valid(btn):
		btn.visible = true


static func _build_discord_link_section(vbox_settings: VBoxContainer, host: Node) -> void:
	# ── Link Discord Account Section ─────────────────────────────────
	var discord_sep := HSeparator.new()
	vbox_settings.add_child(discord_sep)

	var discord_title := Label.new()
	discord_title.text = "Link Discord Account"
	discord_title.add_theme_font_size_override("font_size", 13)
	discord_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox_settings.add_child(discord_title)

	var status_row := HBoxContainer.new()
	status_row.alignment = BoxContainer.ALIGNMENT_CENTER
	status_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_row.add_theme_constant_override("separation", 6)
	vbox_settings.add_child(status_row)

	var badge_icon := TextureRect.new()
	badge_icon.custom_minimum_size = Vector2(20, 20)
	badge_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	badge_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	badge_icon.visible = false
	status_row.add_child(badge_icon)

	var status_lbl := Label.new()
	status_lbl.add_theme_font_size_override("font_size", 11)
	status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_row.add_child(status_lbl)

	var update_status := func() -> void:
		if not is_instance_valid(status_lbl):
			return
		var has_badges_node := host.get_node_or_null("/root/Social") != null
		var known: Array[String] = Social.discord_badges.owned_known() if has_badges_node else []
		if has_badges_node and Social.discord_badges.has_badge("pho"):
			var def: Dictionary = Social.discord_badges.badge_def("pho")
			var tex: Texture2D = Social.discord_badges.badge_texture("pho")
			if tex != null:
				badge_icon.texture = tex
				badge_icon.visible = true
			else:
				badge_icon.visible = false
			status_lbl.text = "✅ Linked (%s: %s)" % [
				str(def.get("name", "Pho Discord")),
				str(def.get("bonus", "+3% XP"))
			]
			status_lbl.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3))
		elif not known.is_empty():
			var first_id := known[0]
			var def: Dictionary = Social.discord_badges.badge_def(first_id)
			var tex: Texture2D = Social.discord_badges.badge_texture(first_id)
			if tex != null:
				badge_icon.texture = tex
				badge_icon.visible = true
			else:
				badge_icon.visible = false
			status_lbl.text = "✅ Linked (%s: %s)" % [
				str(def.get("name", first_id)),
				str(def.get("bonus", "Badge active"))
			]
			status_lbl.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3))
		else:
			badge_icon.visible = false
			status_lbl.text = "Not linked yet"
			status_lbl.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))

	update_status.call()

	if host.get_node_or_null("/root/Social") != null:
		Social.discord_badges.badges_changed.connect(update_status)
		vbox_settings.tree_exited.connect(func():
			if Social.discord_badges.badges_changed.is_connected(update_status):
				Social.discord_badges.badges_changed.disconnect(update_status)
		)

	var code_box := VBoxContainer.new()
	code_box.add_theme_constant_override("separation", 4)
	code_box.visible = false
	vbox_settings.add_child(code_box)

	var code_lbl := Label.new()
	code_lbl.add_theme_font_size_override("font_size", 18)
	code_lbl.add_theme_color_override("font_color", Color(1.0, 0.9, 0.4))
	code_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	code_box.add_child(code_lbl)

	var instructions_lbl := Label.new()
	instructions_lbl.add_theme_font_size_override("font_size", 11)
	instructions_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	instructions_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	code_box.add_child(instructions_lbl)

	var copy_btn := Button.new()
	copy_btn.text = "Copy Code"
	copy_btn.add_theme_font_size_override("font_size", 12)
	copy_btn.custom_minimum_size.y = 32
	code_box.add_child(copy_btn)

	var discord_msg := Label.new()
	discord_msg.add_theme_font_size_override("font_size", 11)
	discord_msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	discord_msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox_settings.add_child(discord_msg)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 6)
	btn_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox_settings.add_child(btn_row)

	var gen_btn := Button.new()
	gen_btn.text = "Generate Link Code"
	gen_btn.add_theme_font_size_override("font_size", 12)
	gen_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gen_btn.custom_minimum_size.y = 36
	btn_row.add_child(gen_btn)

	var refresh_btn := Button.new()
	refresh_btn.text = "Refresh Status"
	refresh_btn.add_theme_font_size_override("font_size", 12)
	refresh_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	refresh_btn.custom_minimum_size.y = 36
	btn_row.add_child(refresh_btn)

	var has_acct := host.get_node_or_null("/root/MarketplaceAccount") != null and MarketplaceAccount.has_account()
	var has_supa := host.get_node_or_null("/root/SupabaseClient") != null and SupabaseClient.is_configured()
	if not has_supa:
		gen_btn.disabled = true
		refresh_btn.disabled = true
		discord_msg.text = "Online features are not configured."
		discord_msg.add_theme_color_override("font_color", Color(0.85, 0.75, 0.45))
	elif not has_acct:
		gen_btn.disabled = true
		refresh_btn.disabled = true
		discord_msg.text = "Online account not ready yet. Check your connection and try again."
		discord_msg.add_theme_color_override("font_color", Color(0.85, 0.75, 0.45))

	var current_code := {"value": ""}
	copy_btn.pressed.connect(func():
		if current_code["value"] == "":
			return
		DisplayServer.clipboard_set(current_code["value"])
		discord_msg.text = "Code copied to clipboard!"
		discord_msg.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3))
	)

	gen_btn.pressed.connect(func():
		gen_btn.disabled = true
		discord_msg.text = "Generating link code…"
		discord_msg.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
		var res: Dictionary = await SupabaseClient.request_json(
			"POST",
			"/rest/v1/rpc/create_discord_link_code",
			{"p_device_hash": MarketplaceAccount._device_hash()}
		)
		if not is_instance_valid(gen_btn):
			return
		gen_btn.disabled = false
		if not res.get("ok", false):
			discord_msg.text = str(res.get("error", "Failed to generate link code. Check your connection."))
			discord_msg.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			return
		var data = res.get("data", null)
		if data is Dictionary and bool(data.get("ok", false)):
			var code := str(data.get("code", ""))
			current_code["value"] = code
			code_lbl.text = code
			instructions_lbl.text = "Run /link %s in Discord\n(Expires in 10 minutes)" % code
			code_box.visible = true
			discord_msg.text = ""
		else:
			var err_text := "Failed to generate link code."
			if data is Dictionary and data.has("error"):
				err_text = str(data["error"])
			discord_msg.text = err_text
			discord_msg.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
	)

	refresh_btn.pressed.connect(func():
		if host.get_node_or_null("/root/Social") == null:
			return
		refresh_btn.disabled = true
		discord_msg.text = "Refreshing Discord status…"
		discord_msg.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
		await Social.discord_badges.refresh()
		if not is_instance_valid(refresh_btn):
			return
		refresh_btn.disabled = false
		update_status.call()
		discord_msg.text = "Status updated."
		discord_msg.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	)
