class_name UI
extends CanvasLayer
## Everything drawn over the arena. Readable from 1.2 m, usable with the comb alone.

const Lang := preload("res://core/lang.gd")

signal action(id: String)

const INK := Color("f3f5f8")
const DIM := Color("a9b4c4")
const ACCENT := Color("ffb340")
const GOOD := Color("7fe0a2")
const BAD := Color("ff7a66")
const PANEL := Color(0.035, 0.05, 0.08, 0.80)
const PANEL_ON := Color(0.10, 0.12, 0.17, 0.92)
static var BOLD: Font = preload("res://ui/fonts/InterDisplay-Bold.ttf")
static var TEXT: Font = preload("res://ui/fonts/InterDisplay-Medium.ttf")

const SIZE := Vector2(1920, 1080)

var root := Control.new()
var screen := ""
var tiles: Array[Tile] = []
var ids: Array[String] = []
var focus := -1             # keyboard or mouse
var cursor := Vector2(960, 540)
var cursor_on := false      # the comb steers the cursor
var stuck := false          # the cursor is still on the tile it was on when the screen changed
var arm := 0.0              # wait after a new screen or a choice
var hud: Hud
var _stuck_tile := -1        # -2: not looked yet
var _stuck_t := 0.0
var _entry := 0.0
var _shade := ColorRect.new()
var _canvas := Control.new()   # titles, preview and cursor
var _over := Control.new()
var title := ""
var lines: Array[String] = []
var preview: Texture2D = null
var ring := -1.0
var offer := false          # setup: the ring means "go on although something is wrong"
var light := ""
var preview_ok := false


func _ready() -> void:
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	hud = Hud.new()
	for c: Control in [hud, _shade, _canvas, _over]:
		c.set_anchors_preset(Control.PRESET_FULL_RECT)
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(c)
	_shade.color = Color(0.01, 0.015, 0.03, 0.0)
	_canvas.draw.connect(_draw_canvas)
	_over.draw.connect(_draw_cursor)


## items: [id, title, sub, value]
func show_screen(id: String, heading: String, text: Array, items: Array, columns := 1, rect := Rect2(120, 330, 820, 640), focus_id := "") -> void:
	screen = id
	_entry = 0.0
	title = heading
	lines.assign(text)
	for t in tiles:
		t.queue_free()
	tiles.clear()
	ids.clear()
	focus = -1
	arm = 0.7
	ring = -1.0
	offer = false
	_stuck_tile = -2
	_stuck_t = 0.0
	var rows := ceili(float(items.size()) / columns)
	var gap := 24.0
	var aisle := 160.0  # between columns: the resting comb points at the middle of the screen, nothing may lie there
	var w := (rect.size.x - aisle * (columns - 1)) / columns
	var h := minf((rect.size.y - gap * (rows - 1)) / maxi(rows, 1), 170.0)
	for i in items.size():
		var it: Array = items[i]
		var t := Tile.new().setup(it[1], it[2] if it.size() > 2 else "", it[3] if it.size() > 3 else "")
		t.big = h > 135 and columns == 1
		t.size = Vector2(w, h)
		t.position = rect.position + Vector2((i % columns) * (w + aisle), (i / columns) * (h + gap))
		t.chosen.connect(_chosen.bind(it[0]))
		root.add_child(t)
		root.move_child(t, _canvas.get_index())
		tiles.append(t)
		ids.append(it[0])
		if it[0] == focus_id:
			focus = i


func _chosen(id: String) -> void:
	arm = 0.8
	action.emit(id)


func close() -> void:
	show_screen("", "", [], [])


func tick(dt: float) -> void:
	arm -= dt
	if screen != "" and _entry < 0.15:
		_entry = minf(_entry + dt, 0.15)
		var alpha: float = 1.0 - 0.35 * pow(1.0 - _entry / 0.15, 3)
		_canvas.modulate.a = alpha
		for tile in tiles:
			tile.modulate.a = alpha
	var shade := 0.0
	if screen != "":
		shade = 0.62 if screen in ["settings", "setup", "practice"] else 0.42
	_shade.color.a = move_toward(_shade.color.a, shade, dt * 2.5)
	var at := -1
	if cursor_on and screen != "":
		for i in tiles.size():
			if tiles[i].get_rect().grow(14).has_point(cursor):
				at = i
		if at >= 0:
			focus = -1
		# Whatever lies under the comb when a screen opens was not chosen by the player. He must leave it first.
		if _stuck_tile == -2:
			_stuck_tile = at
		if _stuck_tile >= 0 and (_stuck_tile >= tiles.size() or not tiles[_stuck_tile].get_rect().grow(40).has_point(cursor)):
			_stuck_tile = -1
	stuck = cursor_on and screen != "" and _stuck_tile >= 0
	_stuck_t = _stuck_t + dt if stuck else 0.0
	for i in tiles.size():
		# choosing can replace the list
		if i < tiles.size():
			tiles[i].tick(dt, i == at or (at < 0 and i == focus), i == at and arm <= 0.0 and not stuck)
	_canvas.queue_redraw()
	_over.queue_redraw()
	hud.tick(dt, screen)


func key(event: InputEventKey) -> bool:
	if tiles.is_empty():
		return false
	var step := 0
	var cols := 1
	if tiles.size() > 1 and is_equal_approx(tiles[0].position.y, tiles[1].position.y):
		cols = 2
		if tiles.size() > 2 and is_equal_approx(tiles[0].position.y, tiles[2].position.y):
			cols = 3
	match event.keycode:
		KEY_DOWN: step = cols
		KEY_UP: step = -cols
		KEY_RIGHT: step = 1
		KEY_LEFT: step = -1
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if focus >= 0:
				tiles[focus].choose()
				return true
	if step == 0:
		return false
	focus = 0 if focus < 0 else clampi(focus + step, 0, tiles.size() - 1)
	return true


func mouse(pos: Vector2, click: bool) -> void:
	for i in tiles.size():
		if tiles[i].get_rect().has_point(pos):
			focus = i
			if click:
				tiles[i].choose()
			return


func _draw_canvas() -> void:
	if screen == "":
		return
	var c := _canvas
	c.draw_string(BOLD, Vector2(120, 190), Lang.t(title), HORIZONTAL_ALIGNMENT_LEFT, 1700, 92, INK)
	c.draw_rect(Rect2(124, 222, 84, 7), ACCENT)
	if screen == "over":
		c.draw_string(BOLD, Vector2(120, 310), Lang.t(lines[0]), HORIZONTAL_ALIGNMENT_LEFT, 420, 64, INK)
		c.draw_string(TEXT, Vector2(560, 304), Lang.t(lines[1]), HORIZONTAL_ALIGNMENT_LEFT, 1000, 36, DIM)
		return
	for i in lines.size():
		if screen == "setup":
			c.draw_string(BOLD, Vector2(120, 306 + i * 70), Lang.t(lines[i]), HORIZONTAL_ALIGNMENT_LEFT, 1700, 56, Color.WHITE)
		else:
			c.draw_string(TEXT, Vector2(120, 290 + i * 50), Lang.t(lines[i]), HORIZONTAL_ALIGNMENT_LEFT, 1700, 40, INK)
	if screen == "setup":
		_draw_setup(c)


func _draw_setup(c: Control) -> void:
	var r := Rect2(1000, 430, 800, 450)
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color(0, 0, 0, 0.85)
	frame.set_corner_radius_all(18)
	frame.set_border_width_all(4)
	frame.border_color = GOOD if preview_ok else Color(1, 1, 1, 0.15)
	c.draw_style_box(frame, r.grow(8))
	if preview:
		c.draw_texture_rect(preview, r, false)
	else:
		c.draw_string(TEXT, Vector2(r.position.x, r.get_center().y), Lang.t("Opening the camera..."), HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 40, INK)
	c.draw_string(TEXT, Vector2(r.position.x, r.end.y + 70), light, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 40, INK)
	if ring >= 0.0:
		var m := Vector2(480, 640)
		c.draw_arc(m, 120, 0, TAU, 96, Color(1, 1, 1, 0.12), 20, true)
		if ring > 0.005:
			c.draw_arc(m, 120, -PI / 2, -PI / 2 + TAU * ring, 96, ACCENT, 20, true)
		c.draw_string(BOLD, m + Vector2(-120, 22), "%d%%" % int(ring * 100), HORIZONTAL_ALIGNMENT_CENTER, 240, 60, INK)
		if offer:
			c.draw_string(BOLD, Vector2(120, 840), Lang.t("Go on anyway"), HORIZONTAL_ALIGNMENT_CENTER, 720, 50, ACCENT)


func _draw_cursor() -> void:
	if screen == "" or not cursor_on or screen == "setup":
		return
	_over.draw_circle(cursor, 13, ACCENT)
	_over.draw_arc(cursor, 27, 0, TAU, 48, Color(INK, 0.8), 4, true)
	if _stuck_t > 1.6:
		var text := Lang.t("First move off the button")
		var w := BOLD.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 40).x + 56
		var at := Vector2(clampf(cursor.x + 50, 20, SIZE.x - w - 20), clampf(cursor.y - 36, 20, SIZE.y - 92))
		_over.draw_rect(Rect2(at, Vector2(w, 72)), Color(0, 0, 0, 0.85))
		_over.draw_string(BOLD, at + Vector2(28, 50), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 40, ACCENT)
