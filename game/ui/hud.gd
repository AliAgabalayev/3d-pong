class_name Hud
extends Control
## Score, messages and the shot card.

const Lang := preload("res://core/lang.gd")

var mode := ""              # "", "match", "practice"
var me := 0
var rival := 0
var server := 0
var rally := 0
var scorer := 0
var _scored_at := -10.0
var serve_pulse := 0.0
var drill := ""
var drill_hint := ""
var streak := 0
var goods := 0
var balls := 0
var goal := 0               # free practice: rally length to reach
var message := ""
var detail := ""
var message_color := Color.WHITE
var message_t := 0.0
var prompt := ""            # steady text while something is awaited
var prompt_ring := 0.0
var shot := {}
var shot_t := 0.0
var track := 0              # 0 none, 1 predicted, 2 seen
var fps_text := ""
var visible_now := false
var card_left := true       # away from the side where the player usually swings
var _t := 0.0


var _clearance := ShaderMaterial.new()


func _ready() -> void:
	_clearance.shader = preload("res://ui/ball_clearance.gdshader")
	resized.connect(func(): _clearance.set_shader_parameter("viewport_size", size))
	_clearance.set_shader_parameter("viewport_size", size)


func protect_ball(cam: Camera3D, ball: Node3D) -> void:
	var p := ball.global_position
	if ball.visible and not cam.is_position_behind(p):
		var centre := cam.unproject_position(p)
		var radius := centre.distance_to(cam.unproject_position(p + cam.global_basis.x * Phys.R))
		var margin := radius + 21.0
		# Leave normal HUD draws on the stock canvas pipeline.
		var above := centre.y - margin < 352.0
		var status := centre.y + margin > 990.0 and centre.x - margin < 800.0
		var card := mode == "practice" and shot_t > 0.0 and centre.y - margin < 714.0
		if (above or status or card) and Rect2(Vector2.ZERO, size).grow(margin).has_point(centre):
			_clearance.set_shader_parameter("ball", Vector3(centre.x, centre.y, radius))
			if material == null:
				material = _clearance
			return
	if material != null:
		material = null


func say(text: String, more := "", color := UI.INK, time := 2.0) -> void:
	message = Lang.t(text)
	detail = Lang.t(more)
	message_color = color
	message_t = time


func show_shot(s: Dictionary) -> void:
	shot = s
	shot_t = 4.0


func tick(dt: float, screen: String) -> void:
	_t += dt
	message_t -= dt
	shot_t -= dt
	visible_now = mode != "" and screen == ""
	queue_redraw()


func _panel(r: Rect2, alpha := 0.72) -> void:
	var b := StyleBoxFlat.new()
	b.bg_color = Color(0.03, 0.045, 0.075, alpha)
	b.set_corner_radius_all(20)
	b.set_border_width_all(2)
	b.border_color = Color(1, 1, 1, 0.08)
	draw_style_box(b, r)


func _draw() -> void:
	if not visible_now:
		return
	if mode == "match":
		_draw_score()
	else:
		_draw_drill()
	var c := [UI.BAD, UI.ACCENT, UI.GOOD][track] as Color
	draw_circle(Vector2(58, 1030), 11, c)
	draw_string(UI.TEXT, Vector2(82, 1040), Lang.t(["Comb not visible", "Comb", "Comb"][track]) + fps_text, HORIZONTAL_ALIGNMENT_LEFT, 700, 34, UI.INK)
	if message_t > 0.0:
		var a := clampf(message_t * 3.0, 0.0, 1.0)
		var w := maxf(UI.BOLD.get_string_size(message, HORIZONTAL_ALIGNMENT_LEFT, -1, 72).x, UI.TEXT.get_string_size(detail, HORIZONTAL_ALIGNMENT_LEFT, -1, 44).x) + 110
		var h := 172.0 if detail != "" else 112.0
		_panel(Rect2(960 - w / 2, 180, w, h), 0.72 * a)
		draw_string(UI.BOLD, Vector2(0, 262), message, HORIZONTAL_ALIGNMENT_CENTER, 1920, 72, Color(message_color, a))
		if detail != "":
			draw_string(UI.TEXT, Vector2(0, 322), detail, HORIZONTAL_ALIGNMENT_CENTER, 1920, 44, Color(UI.INK, a))
	elif prompt != "":
		var ask := Lang.t(prompt)
		var w := UI.BOLD.get_string_size(ask, HORIZONTAL_ALIGNMENT_LEFT, -1, 50).x + 100
		_panel(Rect2(960 - w / 2, 216, w, 100))
		draw_string(UI.BOLD, Vector2(0, 283), ask, HORIZONTAL_ALIGNMENT_CENTER, 1920, 50, UI.INK)
		if prompt_ring > 0.0:
			draw_rect(Rect2(960 - w / 2 + 24, 302, (w - 48) * prompt_ring, 6), UI.ACCENT)
	if shot_t > 0.0 and not shot.is_empty() and mode == "practice":
		_draw_shot(clampf(shot_t * 2.0, 0.0, 1.0))


func scored(winner: int) -> void:
	scorer = winner
	_scored_at = _t


func _draw_score() -> void:
	var elapsed := _t - _scored_at
	var tint := UI.GOOD if scorer > 0 else UI.ACCENT
	var digit := tint.lerp(UI.INK, smoothstep(0.0, 0.32, elapsed))
	var r := Rect2(610, 36, 700, 128)
	_panel(r)
	draw_string(UI.TEXT, Vector2(646, 112), Lang.t("YOU"), HORIZONTAL_ALIGNMENT_LEFT, 140, 36, UI.DIM)
	draw_string(UI.TEXT, Vector2(1134, 112), Lang.t("RIVAL"), HORIZONTAL_ALIGNMENT_RIGHT, 140, 36, UI.DIM)
	draw_string(UI.BOLD, Vector2(780, 134), str(me), HORIZONTAL_ALIGNMENT_RIGHT, 140, 100, digit if scorer > 0 else UI.INK)
	draw_string(UI.BOLD, Vector2(1000, 134), str(rival), HORIZONTAL_ALIGNMENT_LEFT, 140, 100, digit if scorer < 0 else UI.INK)
	draw_string(UI.BOLD, Vector2(910, 122), ":", HORIZONTAL_ALIGNMENT_CENTER, 100, 72, UI.DIM)
	if server != 0:
		draw_circle(Vector2(678 if server > 0 else 1226, 138), 8 + 3 * serve_pulse, UI.ACCENT)
	if rally >= 4 and not (scorer > 0 and rally >= 8):
		draw_string(UI.BOLD, Vector2(1340, 118), Lang.t("%d hits") % rally, HORIZONTAL_ALIGNMENT_LEFT, 400, 44, UI.ACCENT)


func _draw_drill() -> void:
	_panel(Rect2(48, 36, 620, 150))
	draw_string(UI.BOLD, Vector2(80, 104), Lang.t(drill), HORIZONTAL_ALIGNMENT_LEFT, 500, 54, UI.INK)
	draw_string(UI.TEXT, Vector2(80, 156), Lang.t(drill_hint), HORIZONTAL_ALIGNMENT_LEFT, 560, 40, UI.INK)
	_panel(Rect2(1452, 36, 420, 150))
	draw_string(UI.BOLD, Vector2(1484, 112), "%d / %d" % [goods, balls] if balls >= 0 else Lang.t("%d hits") % streak, HORIZONTAL_ALIGNMENT_LEFT, 380, 74, UI.INK)
	draw_string(UI.TEXT, Vector2(1484, 166), Lang.t("In a row: %d") % streak if balls >= 0 else Lang.t("Goal: %d   Best: %d") % [goal, goods], HORIZONTAL_ALIGNMENT_LEFT, 380, 36, UI.ACCENT if streak >= 3 else UI.DIM)


func _draw_shot(a: float) -> void:
	var r := Rect2(48 if card_left else 1392, 214, 480, 500)
	_panel(r, 0.78 * a)
	var x := r.position.x + 32
	var ink := Color(UI.INK, a)
	var dim := Color(UI.DIM, a)
	draw_string(UI.BOLD, Vector2(x, 290), Lang.t("%d km/h") % int(round(shot.speed * 3.6)), HORIZONTAL_ALIGNMENT_LEFT, 360, 54, ink)
	var turns := absf(shot.topspin) / TAU
	var spun := turns >= Why.SPIN_SEEN
	var tint := Color(UI.ACCENT if spun else UI.INK, a)
	draw_string(UI.BOLD if spun else UI.TEXT, Vector2(x, 338), Lang.t(Why.spin(shot)), HORIZONTAL_ALIGNMENT_LEFT, 430, 30 if spun else 34, tint)
	# Contact point on the racket, seen from behind.
	var m := Vector2(x + 90, 460)
	draw_circle(m, 84, Color(Color("b3202c") if shot.face == "front" else Color("20242c"), a))
	draw_arc(m, 84, 0, TAU, 64, Color(1, 1, 1, 0.3 * a), 3, true)
	var grip := Vector2(shot.handle.x, -shot.handle.y).normalized()
	draw_line(m + grip * 84, m + grip * 118, Color(0.6, 0.42, 0.25, a), 18)
	var off := Vector2(shot.rel.x, -shot.rel.y) / 0.078 * 84.0
	draw_circle(m + off.limit_length(100), 14, Color(1, 1, 1, a))
	if spun:  # how the rubber pulled the ball: up is topspin
		var dir := -signf(shot.topspin)
		var long := clampf(turns * 4.0, 40.0, 150.0)
		var tip := Vector2(m.x, m.y + dir * long * 0.5)
		draw_line(Vector2(m.x, m.y - dir * long * 0.5), tip, tint, 9)
		draw_colored_polygon(PackedVector2Array([tip + Vector2(0, dir * 24), tip + Vector2(-20, -dir * 4), tip + Vector2(20, -dir * 4)]), tint)
	draw_string(UI.TEXT, Vector2(x + 210, 440), "Forehand" if shot.face == "front" else "Backhand", HORIZONTAL_ALIGNMENT_LEFT, 230, 38, ink)
	draw_string(UI.TEXT, Vector2(x + 210, 492), Lang.t(Why.timing(shot)), HORIZONTAL_ALIGNMENT_LEFT, 230, 38, ink)
	# Timing bar: middle is right on time.
	var bar := Rect2(x, 632, 416, 10)
	draw_rect(bar, Color(1, 1, 1, 0.14 * a))
	draw_rect(Rect2(x + 163, 632, 90, 10), Color(UI.GOOD, 0.45 * a))
	var k := clampf(float(shot.get("timing", 0.0)) / 0.2, -1.0, 1.0)
	draw_circle(Vector2(x + 208 + 208 * k, 637), 12, Color(UI.ACCENT, a))
	draw_string(UI.TEXT, Vector2(x, 688), Lang.t("early"), HORIZONTAL_ALIGNMENT_LEFT, 100, 34, dim)
	draw_string(UI.TEXT, Vector2(x + 316, 688), Lang.t("late"), HORIZONTAL_ALIGNMENT_RIGHT, 100, 34, dim)
