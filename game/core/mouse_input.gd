class_name MouseInput
## Fallback and test input: the mouse moves the racket, the left button swings, the right one turns the racket.

var _pos := Vector2.ZERO
var _p := Vector3.ZERO
var _swing := 10.0
var _next := 0.0
var back := false


func click() -> void:
	_swing = 0.0


func update(core: Core, at: Vector2, dt: float) -> void:
	# at: -1..1 on both axes, up positive
	_pos = at
	_swing += dt
	var z := 0.0
	if _swing < 0.10:
		z = 0.10 * _swing / 0.10
	elif _swing < 0.26:
		z = 0.10 - 0.30 * (_swing - 0.10) / 0.16
	elif _swing < 0.6:
		z = -0.20 * (0.6 - _swing) / 0.34
	var p := core.space.neutral + Vector3(at.x * 0.46, at.y * 0.30, z)
	if core.now < _next:
		return
	var span := maxf(core.now - _next + 1.0 / 60.0, 0.001)
	_next = core.now + 1.0 / 60.0
	var v := (p - _p) / span if _p != Vector3.ZERO else Vector3.ZERO
	_p = p
	v.z = -1.75 if _swing > 0.10 and _swing < 0.26 else 0.0
	var n := Vector3(-at.x * 0.25, 0.05, -1).normalized()
	n = core.space.fix.inverse() * n
	core.feed(core.now, p, v.limit_length(3.0), -n if back else n, Vector3(0.25, -0.96, 0).normalized(), Vector3.ZERO, 1.0, true)
