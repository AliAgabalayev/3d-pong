class_name Bot
extends RefCounted
## A scripted player for tests and for the menu picture. It does not touch the ball: it only sends comb samples
## like the camera would (30 per second, late, noisy, with holes), and does not know the perfect angle.

var skill := {"pos": 0.035, "time": 0.030, "angle": 7.0, "power": 0.15}   # standard deviations
var noise := 0.004          # m
var depth_noise := 0.015
var age := 0.05             # s from capture to arrival
var hole := 0.10            # chance that a hole starts at a sample while swinging fast
var swing := Vector3(0.0, 0.45, -1.35)   # comb speed at contact, m/s in player space
var tilt := 0.0             # degrees, + opens the racket
var yaw := 0.0
var enabled_swing := true
var time_shift := 0.0       # s, a systematic timing error
var back := false
var offset := Vector3.ZERO  # m in the game world, a systematic aiming error
var lose_after_hit := 0.0   # s without samples from the contact on
var rng := RandomNumberGenerator.new()

var _next := 0.0
var _queue: Array = []
var _hit_t := -10.0         # real time at which the comb meets the ball
var _hit_p := PlayerSpace.ANCHOR
var _n := Vector3(0, 0, -1)
var _v := Vector3.ZERO
var _p := PlayerSpace.ANCHOR
var _seen_hit := false
var _lost := 0
var _last := Vector3.ZERO


func watch(core: Core) -> void:
	core.event.connect(func(e: String, _d: Dictionary):
		if e == "opponent_hit":
			_plan(core)
		elif e == "toss":
			_plan_serve(core))


func _errors(core: Core, p: Vector3, t: float) -> void:
	_hit_t = core.now + t / core.time_scale + core.latency + rng.randfn() * skill.time + time_shift
	_hit_p = p + offset + Vector3(rng.randfn(), rng.randfn() * 0.7, 0) * skill.pos
	var a := deg_to_rad(tilt + rng.randfn() * skill.angle)
	var y := deg_to_rad(yaw - p.x * 18.0 + rng.randfn() * skill.angle)
	_n = Vector3(-sin(y) * cos(a), sin(a), -cos(y) * cos(a)).normalized()
	_v = swing * (1.0 + rng.randfn() * skill.power)


func _plan(core: Core) -> void:
	var b := core.ball.copy()
	var t := 0.0
	var bounced := 0
	var need := 2 if core.rally.serving else 1
	while t < 2.5:
		var e := Phys.step(b, Phys.PREDICT_STEP)
		t += Phys.PREDICT_STEP
		if e == Phys.BOUNCE:
			bounced += 1
			if bounced > need:
				return
		if e == Phys.NET or e == Phys.FLOOR:
			return
		if bounced == need and b.p.z > 1.55:
			_errors(core, b.p, t)
			return


func _plan_serve(core: Core) -> void:
	_errors(core, Vector3(core.ball.p.x, core._toss_y + 0.03, core.ball.p.z), (core.ball.v.y + sqrt(core.ball.v.y ** 2 + 2.0 * Phys.G * (Core.TOSS_UP - 0.03))) / Phys.G)
	_v = Vector3(0, 0.0, -0.95)


## Comb position in the game world at real time t. The stroke is planned in the player's own space, like a real one.
func _where(core: Core, t: float) -> Vector3:
	var d := t - _hit_t
	var span := 0.16
	if not enabled_swing:
		return _hit_p if d < 0.3 else PlayerSpace.ANCHOR
	if d > span and d > 0.45:
		return PlayerSpace.ANCHOR
	var way := clampf(d, -span, span)
	way *= 1.0 - 0.4 * absf(way) / span
	return core.space.to_world(core.space.to_player(_hit_p) + _v * way)


func update(core: Core) -> void:
	while core.now >= _next:
		var t := _next
		_next = maxf(_next + 1.0 / 30.0, core.now - 0.1)
		_p = _p.lerp(_where(core, t), 0.85)
		var q := core.space.to_player(_p)
		q += Vector3(rng.randfn() * noise, rng.randfn() * noise, rng.randfn() * depth_noise)
		var vel := (q - _last) * 30.0 if _last != Vector3.ZERO else Vector3.ZERO
		_last = q
		vel.z = clampf(vel.z, -2.5, 2.5)
		if t > _hit_t and t < _hit_t + lose_after_hit:
			_lost = 1
		if _lost > 0:
			_lost -= 1
		elif vel.length() > 0.9 and rng.randf() < hole:
			_lost = rng.randi_range(1, 3)
		var n := (core.space.fix.inverse() * _n).normalized()
		_queue.append([t + age, t, q, vel, -n if back else n, _lost == 0])
	while _queue.size() and _queue[0][0] <= core.now:
		var s: Array = _queue.pop_front()
		if s[5]:
			core.feed(s[1], s[2], s[3], s[4], Vector3(0.3, -0.95, 0).normalized(), Vector3.ZERO, 0.9, true)
