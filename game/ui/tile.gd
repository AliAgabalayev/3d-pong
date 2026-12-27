class_name Tile
extends Control
## A big button that can be chosen by pointing the comb at it and waiting, by mouse or by keyboard.

const Lang := preload("res://core/lang.gd")

signal chosen

const DWELL := 1.0

var title := ""
var sub := ""
var value := ""
var big := false
var on := false            # pointed at
var progress := 0.0
var _glow := 0.0
var _flash := 0.0


func setup(t: String, s := "", v := "") -> Tile:
	title = t
	sub = s
	value = v
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	return self


func tick(dt: float, pointed: bool, dwell: bool) -> void:
	on = pointed
	_glow = move_toward(_glow, 1.0 if on else 0.0, dt * 7.0)
	_flash = move_toward(_flash, 0.0, dt * 3.0)
	if on and dwell:
		progress += dt / DWELL
		if progress >= 1.0:
			choose()
	else:
		progress = move_toward(progress, 0.0, dt * 4.0)
	queue_redraw()


func choose() -> void:
	progress = 0.0
	_flash = 1.0
	chosen.emit()


func _draw() -> void:
	var box := StyleBoxFlat.new()
	box.set_corner_radius_all(22)
	box.bg_color = UI.PANEL.lerp(UI.PANEL_ON, _glow)
	box.set_border_width_all(3)
	box.border_color = Color(1, 1, 1, 0.09).lerp(UI.ACCENT, _glow)
	var r := Rect2(Vector2.ZERO, size).grow(5.0 * _glow)
	draw_style_box(box, r)
	if progress > 0.01:
		var fill := StyleBoxFlat.new()
		fill.set_corner_radius_all(22)
		fill.bg_color = Color(UI.ACCENT, 0.32)
		draw_style_box(fill, Rect2(r.position, Vector2(maxf(r.size.x * progress, 44.0), r.size.y)))
	if _flash > 0.0:
		box.bg_color = Color(UI.ACCENT, 0.5 * _flash)
		draw_style_box(box, r)
	var x := 40.0
	var ts := 58 if big else 46
	var mid := size.y * 0.5
	var ty := mid + ts * 0.35
	if sub != "":
		ty = mid + 0.0 if not big else mid + 2.0
		draw_string(UI.TEXT, Vector2(x, ty + (50 if big else 42)), Lang.t(sub), HORIZONTAL_ALIGNMENT_LEFT, size.x - x * 2, 36 if big else 34, UI.DIM)
	draw_string(UI.BOLD, Vector2(x, ty), Lang.t(title), HORIZONTAL_ALIGNMENT_LEFT, size.x - x * 2, ts, UI.INK)
	if value != "":
		draw_string(UI.BOLD, Vector2(x, ty), Lang.t(value), HORIZONTAL_ALIGNMENT_RIGHT, size.x - x * 2, ts, UI.ACCENT)
