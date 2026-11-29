extends RefCounted

const RADIO_LOG_HUD_SCENE_PATH := "res://scenes/ui/RadioLogHUD.tscn"


func test_all_four_radio_commands_and_signals(check: Callable) -> void:
	var sys := RadioCommandSystem.new()
	var issued_orders: Array[Dictionary] = []
	var added_logs: Array[Dictionary] = []

	sys.radio_command_issued.connect(func(order: Dictionary) -> void:
		issued_orders.append(order)
	)
	sys.radio_log_added.connect(func(entry: Dictionary) -> void:
		added_logs.append(entry)
	)

	var commands: Array[Array] = [
		[RadioCommandSystem.CMD_ATTACK, "攻撃/制圧", Vector3(0.0, 0.0, 10.0), Vector3(0.0, 0.0, -50.0)],
		[RadioCommandSystem.CMD_REGROUP, "集合/援護", Vector3(5.0, 0.0, 20.0), Vector3(5.0, 0.0, 20.0)],
		[RadioCommandSystem.CMD_REPAIR, "修理要請", Vector3(-12.0, 0.0, 30.0), Vector3(-12.0, 0.0, 30.0)],
		[RadioCommandSystem.CMD_DEFEND, "防衛", Vector3(18.0, 0.0, 40.0), Vector3(18.0, 0.0, 40.0)],
	]

	for i in range(commands.size()):
		var spec: Array = commands[i]
		var cmd_id: String = str(spec[0])
		var expected_label: String = str(spec[1])
		var issuer_pos: Vector3 = spec[2]
		var target_pos: Vector3 = spec[3]

		var order: Dictionary = sys.issue_command(cmd_id, issuer_pos, target_pos, 0)
		check.call(not order.is_empty(), "Command %s succeeds when off cooldown" % cmd_id)
		check.call(str(order.get("command_id", "")) == cmd_id, "Order command_id matches %s" % cmd_id)
		check.call(str(order.get("label", "")) == expected_label, "Order label matches %s" % expected_label)
		check.call(order.get("issuer_pos", Vector3.ZERO) == issuer_pos, "Order issuer_pos preserved for %s" % cmd_id)
		check.call(order.get("target_pos", Vector3.ZERO) == target_pos, "Order target_pos preserved for %s" % cmd_id)
		check.call(int(order.get("team_id", -1)) == 0, "Order team_id is 0")

		var active: Dictionary = sys.get_active_order(0)
		check.call(str(active.get("command_id", "")) == cmd_id, "Active order updated to %s" % cmd_id)

		sys.step_time(sys.command_cooldown)

	check.call(issued_orders.size() == 4, "radio_command_issued emitted 4 times")
	check.call(added_logs.size() == 4, "radio_log_added emitted 4 times")

	var invalid: Dictionary = sys.issue_command("INVALID_CMD", Vector3.ZERO, Vector3.ZERO, 0)
	check.call(invalid.is_empty(), "Invalid command returns empty dictionary")

	sys.free()


func test_cooldown_enforcement_and_order_expiration(check: Callable) -> void:
	var sys := RadioCommandSystem.new()
	check.call(is_equal_approx(sys.command_cooldown, 1.5), "Default command_cooldown is 1.5s")
	check.call(is_equal_approx(sys.order_duration, 20.0), "Default order_duration is 20.0s")

	var emit_count: Array = [0]
	sys.radio_command_issued.connect(func(_order: Dictionary) -> void:
		emit_count[0] = int(emit_count[0]) + 1
	)

	var first: Dictionary = sys.issue_command(RadioCommandSystem.CMD_ATTACK, Vector3.ZERO, Vector3(10.0, 0.0, -20.0), 0)
	check.call(not first.is_empty(), "First command issued")
	check.call(sys.is_on_cooldown(0), "Team 0 is on cooldown immediately after issuing")

	var blocked: Dictionary = sys.issue_command(RadioCommandSystem.CMD_DEFEND, Vector3.ZERO, Vector3.ZERO, 0)
	check.call(blocked.is_empty(), "Second command blocked while on cooldown")
	check.call(int(emit_count[0]) == 1, "Blocked command does not emit radio_command_issued")

	# Partial cooldown step still blocks
	sys.step_time(1.0)
	var still_blocked: Dictionary = sys.issue_command(RadioCommandSystem.CMD_DEFEND, Vector3.ZERO, Vector3.ZERO, 0)
	check.call(still_blocked.is_empty(), "Command still blocked at 1.0s / 1.5s cooldown")

	# Team 1 has independent cooldown
	var enemy_order: Dictionary = sys.issue_command(RadioCommandSystem.CMD_ATTACK, Vector3.ZERO, Vector3(0.0, 0.0, 50.0), 1)
	check.call(not enemy_order.is_empty(), "Team 1 command is independent of Team 0 cooldown")

	# Finish Team 0 cooldown (remaining 0.5s)
	sys.step_time(0.5)
	check.call(not sys.is_on_cooldown(0), "Team 0 cooldown cleared at 1.5s")

	var second: Dictionary = sys.issue_command(RadioCommandSystem.CMD_REPAIR, Vector3(1.0, 0.0, 2.0), Vector3(1.0, 0.0, 2.0), 0)
	check.call(not second.is_empty(), "Team 0 command succeeds after cooldown expires")
	check.call(str(sys.get_active_order(0).get("command_id", "")) == RadioCommandSystem.CMD_REPAIR, "Active order replaced by REPAIR")

	# Advance 19.5s -> still active with ~0.5s left
	sys.step_time(19.5)
	var active_before_expiry: Dictionary = sys.get_active_order(0)
	check.call(not active_before_expiry.is_empty(), "Order still active at 19.5s / 20.0s")
	check.call(is_equal_approx(float(active_before_expiry.get("remaining_time", -1.0)), 0.5), "Remaining time is 0.5s")

	# Advance another 0.5s -> expired
	sys.step_time(0.5)
	check.call(sys.get_active_order(0).is_empty(), "Order expires at 20.0s")

	# Verify reset clears active order and cooldown
	var third: Dictionary = sys.issue_command(RadioCommandSystem.CMD_REGROUP, Vector3.ZERO, Vector3.ZERO, 0)
	check.call(not third.is_empty(), "Command issued before reset")
	sys.reset()
	check.call(sys.get_active_order(0).is_empty(), "reset() clears active orders")
	check.call(not sys.is_on_cooldown(0), "reset() clears cooldown")
	check.call(sys.get_log_history().is_empty(), "reset() clears log history")

	sys.free()


func test_ai_ack_messages_by_role(check: Callable) -> void:
	var sys := RadioCommandSystem.new()
	var logs: Array[Dictionary] = []
	sys.radio_log_added.connect(func(entry: Dictionary) -> void:
		logs.append(entry)
	)

	var assault_ack: Dictionary = sys.post_ai_ack("ALLY-02", "assault", RadioCommandSystem.CMD_ATTACK)
	var heavy_ack: Dictionary = sys.post_ai_ack("ALLY-03", "heavy", RadioCommandSystem.CMD_DEFEND)
	var support_ack: Dictionary = sys.post_ai_ack("ALLY-04", "support", RadioCommandSystem.CMD_REPAIR)

	check.call(logs.size() == 3, "post_ai_ack emits radio_log_added for each ack")
	check.call(str(assault_ack.get("callsign", "")) == "ALLY-02", "Assault ack preserves callsign")
	check.call(bool(assault_ack.get("is_ack", false)), "Ack entry marks is_ack = true")
	check.call(str(assault_ack.get("message", "")).contains("了解"), "Assault ack contains Japanese military confirmation")
	check.call(str(heavy_ack.get("message", "")).contains("アンカー"), "Heavy DEFEND ack has role-flavored response")
	check.call(str(support_ack.get("message", "")).contains("リペアトーチ"), "Support REPAIR ack has role-flavored response")
	check.call(str(assault_ack.get("message", "")) != str(heavy_ack.get("message", "")), "Different roles produce distinct radio lines")

	sys.free()


func test_radio_log_hud_instantiation_capping_and_binding(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(RADIO_LOG_HUD_SCENE_PATH) as PackedScene
	check.call(packed != null, "RadioLogHUD.tscn loads")
	if packed == null:
		return

	var hud := packed.instantiate() as RadioLogHUD
	check.call(hud != null, "RadioLogHUD instantiates as RadioLogHUD")
	if hud == null:
		return

	tree.root.add_child(hud)
	await tree.process_frame

	check.call(hud.mouse_filter == Control.MOUSE_FILTER_IGNORE, "RadioLogHUD uses mouse_filter = IGNORE (2)")
	check.call(hud.get_log_count() == 0, "RadioLogHUD starts with 0 logs")
	check.call(hud.get_latest_text() == "", "RadioLogHUD latest text starts empty")

	# Verify layout stays cleanly between StatusBackdrop (bottom=54) and PartStatusWidget (top=456 at 720p)
	var width: float = hud.offset_right - hud.offset_left
	var height: float = hud.offset_bottom - hud.offset_top
	check.call(width >= 300.0 and width <= 340.0, "RadioLogHUD width is ~320px (actual: %.1f)" % width)
	var top_at_720: float = 720.0 * hud.anchor_top + hud.offset_top
	var bottom_at_720: float = 720.0 * hud.anchor_bottom + hud.offset_bottom
	check.call(top_at_720 > 54.0 and bottom_at_720 < 456.0, "RadioLogHUD fits cleanly between StatusBackdrop and PartStatusWidget at 1280x720 (%.1f..%.1f, h=%.1f)" % [top_at_720, bottom_at_720, height])

	var footer := hud.get_node_or_null("Panel/VBox/FooterHintLabel") as Label
	check.call(footer != null and footer.text == "[1]攻撃 [2]集合 [3]修理 [4]防衛", "Footer hint matches radio shortcut labels")

	# Add 7 entries -> capped at 5
	for i in range(1, 8):
		hud.add_log_entry({
			"callsign": "UNIT-%02d" % i,
			"role_id": "assault",
			"message": "テスト通信 %d" % i,
			"is_ack": true,
		})

	check.call(hud.get_log_count() == 5, "RadioLogHUD caps displayed logs at 5 entries")
	check.call(hud.get_latest_text() == "[UNIT-07] テスト通信 7", "get_latest_text returns newest entry")

	var first_line := hud.get_node_or_null("Panel/VBox/LogList/LogLine1") as Label
	var fifth_line := hud.get_node_or_null("Panel/VBox/LogList/LogLine5") as Label
	check.call(first_line != null and first_line.text == "[UNIT-03] テスト通信 3", "Oldest retained line is entry #3")
	check.call(fifth_line != null and fifth_line.text == "[UNIT-07] テスト通信 7", "Newest line is entry #7")

	hud.clear_logs()
	check.call(hud.get_log_count() == 0, "clear_logs resets count to 0")
	check.call(hud.get_latest_text() == "", "clear_logs resets latest text to empty")
	check.call(first_line != null and first_line.text == "", "clear_logs clears label text")

	# End-to-end signal binding with RadioCommandSystem
	var sys := RadioCommandSystem.new()
	tree.root.add_child(sys)
	hud.bind_radio_system(sys)
	sys.issue_command(RadioCommandSystem.CMD_ATTACK, Vector3.ZERO, Vector3(0.0, 0.0, -30.0), 0)
	sys.post_ai_ack("ALLY-02", "support", RadioCommandSystem.CMD_ATTACK)
	check.call(hud.get_log_count() == 2, "Bound RadioLogHUD receives command and AI ack logs")
	check.call(hud.get_latest_text().begins_with("[ALLY-02]"), "Latest bound log is AI ack from ALLY-02")

	sys.queue_free()
	hud.queue_free()
	await tree.process_frame
