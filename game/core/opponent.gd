class_name Opponent
## A racket that flies by itself. It uses the same ball physics and the same rubber as the player,
## sees the shot after a reaction time, moves with limited speed and makes errors.
## Works in ball time (seconds of the simulation).

const HOME := Vector3(0.0, 1.05, -1.75)
const REACH := 0.105
const SWING := 0.17   # s before contact in which the stroke accelerates
const FOLLOW := 0.16

const NAMES := ["Easy", "Medium", "Hard"]
## serve_from: height at which it hits its serve; from higher up the ball comes slower and bounces higher.
## serve_high: wanted height of the serve at the player's hitting place, 0 = any.
## miss: chance of a bad stroke on an easy ball. press: how much each unit of difficulty adds to it.
const LEVELS := [
	{"react": 0.20, "speed": 2.6, "accel": 16.0, "aim": 0.16, "angle": 1.8, "power": 0.04, "see": 0.030, "miss": 0.22, "press": 0.05, "pace": 4.4,
		"flight": [0.56, 0.66], "x": 0.26, "z": [0.72, 1.0], "tilt": [2.0, 10.0], "low": 0.93, "serve_from": 1.15, "serve_high": 1.06},
	{"react": 0.16, "speed": 3.8, "accel": 26.0, "aim": 0.12, "angle": 1.8, "power": 0.04, "see": 0.026, "miss": 0.12, "press": 0.045, "pace": 5.4,
		"flight": [0.46, 0.56], "x": 0.42, "z": [0.75, 1.10], "tilt": [-6.0, 14.0], "low": 0.89, "serve_from": 1.15, "serve_high": 0.97},
	{"react": 0.12, "speed": 5.6, "accel": 45.0, "aim": 0.08, "angle": 1.5, "power": 0.035, "see": 0.018, "miss": 0.06, "press": 0.03, "pace": 6.6,
		"flight": [0.37, 0.47], "x": 0.56, "z": [0.80, 1.20], "tilt": [-10.0, 20.0], "low": 0.85, "serve_from": 1.02, "serve_high": 0.0},
]

## The partner of the free practice is no rival: calm balls near the player, no errors of its own. Only a shot that is
## too fast and too wide to reach beats it. EASY is how it starts, BRISK how it plays in a long rally.
const EASY := {"react": 0.10, "speed": 7.0, "accel": 70.0, "aim": 0.05, "angle": 0.5, "power": 0.01, "see": 0.006, "miss": 0.0, "press": 0.0, "pace": 4.4,
	"flight": [0.62, 0.66], "x": 0.10, "z": [0.76, 0.86], "tilt": [2.0, 8.0], "low": 0.98}
const BRISK := {"flight": [0.50, 0.56], "x": 0.32, "z": [0.76, 1.0], "tilt": [0.0, 12.0], "low": 0.94}

var partner := false
var warmth := 0.0           # partner only: 0 easy .. 1 brisk


## The partner follows the player: a little quicker with every ball he returns, easier after a lost one.
func follow(good: bool) -> void:
	warmth = clampf(warmth + (0.05 if good else -0.30), 0.0, 1.0)
	level = EASY.duplicate()
	for k in BRISK:
		if BRISK[k] is Array:
			level[k] = [lerpf(EASY[k][0], BRISK[k][0], warmth), lerpf(EASY[k][1], BRISK[k][1], warmth)]
		else:
			level[k] = lerpf(EASY[k], BRISK[k], warmth)


var level: Dictionary = LEVELS[0]
var rng := RandomNumberGenerator.new()
var p := HOME
var v := Vector3.ZERO
var n := Vector3(0, 0, 1)
var time := 0.0

var plan := {}
var _offset := Vector3.ZERO   # what is left of the way when the stroke starts
var _swinging := false


func reset() -> void:
	plan = {}
	_swinging = false


## The player has hit the ball: plan the answer.
func react(b: Phys.Ball, already := 0.0) -> void:
	plan = {}
	_swinging = false
	var f := b.copy()
	var t := 0.0
	var landed := false
	var best := {}
	var best_cost := INF
	while t < 2.5:
		var e := Phys.step(f, Phys.PREDICT_STEP)
		t += Phys.PREDICT_STEP
		if e == Phys.NET or e == Phys.FLOOR:
			break
		if e == Phys.BOUNCE and f.p.z < 0.0:
			if landed:
				break
			landed = true
		if landed and f.p.y > (0.80 if partner else 0.84) and f.p.z > (-3.6 if partner else -2.7):
			var c := absf(f.p.y - 1.02) * 1.2 + absf(f.p.z + 1.62) * 0.7 + (0.4 if f.v.y > 1.5 else 0.0)
			if c < best_cost:
				best_cost = c
				best = {"t": t, "b": f.copy()}
	if best.is_empty():
		return
	var ball: Phys.Ball = best.b
	if partner:
		_partner_stroke(ball, best.t, already)
		return
	var target := Vector3(rng.randfn(0.0, 1.0) * level.x * 0.6, 0, rng.randf_range(level.z[0], level.z[1]))
	target.x = clampf(target.x, -level.x, level.x) + rng.randfn(0.0, level.aim) * 0.5
	target.z += rng.randfn(0.0, level.aim)
	var flight := rng.randf_range(level.flight[0], level.flight[1])
	var tilt := rng.randf_range(level.tilt[0], level.tilt[1])
	var stroke := {}
	for i in 5:  # a ball that would die before it reaches the player is played deeper
		stroke = _stroke(ball, target, flight, tilt)
		var y := arrival(ball.p, stroke.out, stroke.w)
		if y > level.low:
			break
		target.z = minf(target.z + 0.12, 1.15)
		tilt = minf(tilt + 3.0, 22.0)
		flight = maxf(flight - 0.03, 0.40)
	# Hand errors: always small ones, and now and then a bad stroke. A fast, wide or spinning ball makes it likelier.
	var press: float = maxf(ball.v.length() - 3.0, 0.0) + absf(ball.p.x) * 2.0 + ball.w.length() / 60.0
	stroke.n = stroke.n.rotated(Vector3.RIGHT, deg_to_rad(rng.randfn() * level.angle)) \
		.rotated(Vector3.UP, deg_to_rad(rng.randfn() * level.angle))
	stroke.vr *= 1.0 + rng.randfn() * level.power
	if rng.randf() < level.miss + level.press * press:
		# Too long or into the net. Never an accidental drop shot, which the player could not reach.
		var long := rng.randf() < 0.5
		stroke.n = stroke.n.rotated(Vector3.RIGHT, deg_to_rad(-11.0 if long else 20.0))
		stroke.vr *= 1.40 if long else 0.75
	stroke.t = time - already + best.t
	stroke.start = time - already + level.react * rng.randf_range(0.85, 1.25)
	stroke.p = ball.p + Vector3(rng.randfn(), rng.randfn(), 0) * level.see
	plan = stroke


## Tries strokes, small hand errors included, until one lands well and comes up high enough for the player.
func _partner_stroke(ball: Phys.Ball, t: float, already: float) -> void:
	var pick := {}
	var pick_y := -1.0
	for i in 8:
		var target := Vector3(clampf(rng.randfn(0.04, level.x * 0.6), 0.04 - level.x, 0.04 + level.x), 0, rng.randf_range(level.z[0], level.z[1]))
		var s := _stroke(ball, target, rng.randf_range(level.flight[0], level.flight[1]) + 0.02 * i, rng.randf_range(level.tilt[0], level.tilt[1]))
		s.n = s.n.rotated(Vector3.RIGHT, deg_to_rad(rng.randfn() * level.angle)).rotated(Vector3.UP, deg_to_rad(rng.randfn() * level.angle))
		s.vr *= 1.0 + rng.randfn() * level.power
		var r := Phys.racket_hit(ball.v, ball.w, s.n, s.vr)
		var f := Phys.flight(ball.p, r[0], r[1])
		if f.net or f.cord or f.bounces.size() != 1 or f.bounces[0].z < 0.45 or f.bounces[0].z > 1.2 or absf(f.bounces[0].x) > 0.6:
			continue
		var y := arrival(ball.p, r[0], r[1])
		if y > pick_y:
			pick_y = y
			pick = s
		if y > level.low:
			break
	if pick.is_empty():
		return
	pick.t = time - already + t
	pick.start = time - already + level.react
	pick.p = ball.p + Vector3(rng.randfn(), rng.randfn(), 0) * level.see
	plan = pick


func _stroke(ball: Phys.Ball, target: Vector3, flight: float, tilt: float) -> Dictionary:
	var w := Vector3.ZERO
	var vr := Vector3.ZERO
	var normal := Vector3(0, 0, 1)
	var out := Vector3.ZERO
	for i in 4:
		out = Phys.aim(ball.p, target, w, flight)
		for k in 6:  # higher arc until it clears the net
			var y := _height_at_net(ball.p, out, w)
			if y > Phys.NET_TOP + 0.05:
				break
			flight += 0.03
			out = Phys.aim(ball.p, target, w, flight)
		normal = (out - ball.v).normalized().rotated(Vector3.RIGHT, deg_to_rad(tilt))
		vr = Phys.racket_velocity_for(ball.v, ball.w, out, normal)
		w = Phys.racket_hit(ball.v, ball.w, normal, vr)[1]
	return {"n": normal, "vr": vr, "out": out, "w": w}


## Height of the ball at the player's hitting place after one bounce (a serve needs two), 0 if it does not get there.
static func arrival(pos: Vector3, vel: Vector3, w: Vector3, need := 1) -> float:
	var b := Phys.Ball.new(pos, vel, w)
	var bounces := 0
	for i in 300:
		var e := Phys.step(b, Phys.PREDICT_STEP)
		if e == Phys.NET or e == Phys.FLOOR:
			return 0.0
		if e == Phys.BOUNCE:
			bounces += 1
			if bounces > need:
				return 0.0
		if b.p.z > 1.5:
			return b.p.y if bounces == need else 0.0
	return 0.0


func _height_at_net(pos: Vector3, vel: Vector3, w: Vector3) -> float:
	var q := pos
	var u := vel
	for i in 200:
		u += Phys.accel(u, w) * Phys.PREDICT_STEP
		var q1 := q + u * Phys.PREDICT_STEP
		if q1.z >= 0.0:
			return q1.y
		q = q1
	return 0.0


## A stroke that launches a ball from the hand: serve and ball machine. The game starts the ball at plan.t.
func plan_launch(delay: float, from: Vector3, out: Vector3) -> void:
	plan = {"t": time + delay, "start": time, "p": from, "n": out.normalized(), "vr": out * 0.45, "launch": true}
	_swinging = false


func step(h: float) -> void:
	time += h
	if plan.is_empty() or time < plan.start:
		_go(HOME + Vector3(sin(time * 0.9) * 0.05, sin(time * 1.7) * 0.02, 0), h, 2.0)
		_turn(Vector3(0, 0.05, 1), h, 6.0)
		return
	var left: float = plan.t - time
	var vr: Vector3 = plan.vr.limit_length(5.0)
	if left > SWING:
		_go(plan.p - vr * SWING * 0.5, h, level.speed)
		_turn(plan.n, h, 9.0)
	elif left > -FOLLOW:
		if not _swinging:
			_swinging = true
			_offset = p - (plan.p - vr * SWING * 0.5)
		_offset = _offset.move_toward(Vector3.ZERO, level.speed * h)
		var q := Vector3.ZERO
		if left > 0.0:
			q = plan.p - vr * left * (1.0 - 0.5 * left / SWING)
			v = vr * (1.0 - left / SWING)
		else:
			q = plan.p + vr * -left * (1.0 + 0.5 * left / FOLLOW)
			v = vr * (1.0 + left / FOLLOW)
		p = q + _offset
		_turn(plan.n, h, 30.0)
	else:
		plan = {}
		_swinging = false


func _go(to: Vector3, h: float, vmax: float) -> void:
	var want := ((to - p) * 9.0).limit_length(vmax)
	v = v.move_toward(want, float(level.accel) * h)
	p += v * h


func _turn(to: Vector3, h: float, rate: float) -> void:
	var m := n.lerp(to.normalized(), 1.0 - exp(-rate * h))
	if m.length() > 0.05:
		n = m.normalized()


## Contact at the planned moment, if the racket is really there.
func try_hit(b: Phys.Ball) -> bool:
	if plan.is_empty() or plan.has("launch") or plan.has("done") or time < plan.t:
		return false
	plan.done = true
	if (b.p - p).length() > REACH + Phys.R:
		return false
	var r := Phys.racket_hit(b.v, b.w, plan.n, plan.vr)
	b.v = r[0]
	b.w = r[1]
	return true


## pace: speed the serve should not exceed, m/s. high: wanted height at the player, 0 = any.
## Serve velocity: first bounce on its own side, second at the target on the player's side.
static func serve_velocity(from: Vector3, target: Vector3, w: Vector3, pace := 5.0, high := 0.0) -> Vector3:
	var best := Vector3(0, 0, 3.5)
	var best_cost := INF
	for i in 10:
		for first_z: float in [-1.2, -1.0, -0.8]:
			var t := 0.10 + (0.02 if high > 0.0 else 0.035) * i  # a wanted height needs finer steps
			var k := (first_z - from.z) / (target.z - from.z)
			var first := Vector3(lerpf(from.x, target.x, k), 0, first_z)
			var u := Phys.aim(from, first, w, t)
			var f := Phys.flight(from, u, w, 2.0, 2)
			if f.net or f.cord or f.clear < 0.025 or f.bounces.size() < 2 or f.bounces[1].z < 0.15:
				continue
			if f.bounces[1].z > 1.25:
				continue
			var c: float = absf(f.bounces[1].z - target.z) + absf(f.bounces[1].x - target.x) * 0.5 + maxf(u.length() - pace, 0.0) * 0.4
			if high > 0.0:
				c += absf(arrival(from, u, w, 2) - high) * 4.0
			if c < best_cost:
				best_cost = c
				best = u
	return best
