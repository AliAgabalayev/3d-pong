extends RefCounted
## Finds the value of "Delay" that suits the player from his own swings, hits and misses alike.
##
## For every ball: when (capture time) was the swing fastest, and when was the ball on the screen level with the
## comb at that moment? The difference of the two is one measurement. It does not depend on the present setting.
##
## What it can NOT do: tell the delay of screen and camera from the player's own habit of swinging early or late.
## Both shift the swing against the ball by a constant time, and swings alone hold nothing that separates them.
## So this is not a measurement of the hardware. It is the value with which his swings meet the ball, habit included.
## A player who has already got used to a wrong setting measures as that setting, and then nothing is offered.

const NEED := 8             # clear strokes before anything is said
const KEEP := 24
const WAIT := 0.62          # s after the ball's arrival, then the whole swing is there
const MIN_SPEED := 0.9      # m/s, forward speed of a clear stroke (already with the power gain)
const GRID := 0.008         # s
const SMOOTH := 0.045       # s, about the width of a swing
const NOISE := Vector3(0.003, 0.003, 0.012)  # m, camera noise per axis
const LOW := -0.12
const HIGH := 0.34
const MAX_ERROR := 0.014    # s, standard error that still counts as sure
const MAX_SPREAD := 0.075   # s, scatter of single strokes
const WORTH := 0.060        # s, smaller differences are left alone: the contact forgives them, a question would only disturb

var strokes: Array[float] = []
var last_reject := ""
var _fall: Array = []       # incoming ball at the player's end: [time, position]
var _due := INF


## Called when the opponent or the machine hits. t: game time of the hit.
func ball_comes(ball: Phys.Ball, serving: bool, t: float, time_scale: float) -> void:
	_fall.clear()
	_due = INF
	var b := ball.copy()
	var s := 0.0
	var bounces := 0
	var arrive := -1.0
	while s < 2.5:
		var e := Phys.step(b, Phys.PREDICT_STEP)
		s += Phys.PREDICT_STEP
		if e == Phys.NET or e == Phys.FLOOR or b.p.z > 2.6:
			break
		if e == Phys.BOUNCE:
			bounces += 1
			if bounces > (2 if serving else 1):
				break
		if b.p.z > 0.9 and bounces == (2 if serving else 1):
			_fall.append([t + s / time_scale, b.p])
			if arrive < 0.0 and b.p.z > 1.55:
				arrive = t + s / time_scale
	if arrive > 0.0:
		_due = arrive + WAIT


## True when a new stroke was measured.
func update(now: float, path: RacketPath, space: PlayerSpace) -> bool:
	if now < _due:
		return false
	_due = INF
	var x := _measure(path, space)
	_fall.clear()
	if is_nan(x):
		return false
	strokes.append(x)
	if strokes.size() > KEEP:
		strokes.pop_front()
	return true


func _measure(path: RacketPath, space: PlayerSpace) -> float:
	# Speeds only from positions: the tracker's own speed is late by a frame, which would count as latency.
	var t0: float = _fall[0][0] + LOW
	var t1: float = _fall[-1][0] + HIGH
	var n := int((t1 - t0) / GRID)
	var v: Array[Vector3] = []   # comb velocity on a regular grid, one value per step between two samples
	v.resize(n)
	var hole: Array[bool] = []
	hole.resize(n)
	var j := 1
	for i in n:
		var t := t0 + i * GRID
		while j < path.seen.size() and path.seen[j].t < t:
			j += 1
		if j >= path.seen.size() or path.seen[j - 1].t > t:
			hole[i] = true
			v[i] = Vector3.ZERO
			continue
		var dt := maxf(path.seen[j].t - path.seen[j - 1].t, 0.004)
		v[i] = (space.to_player(path.seen[j].p) - space.to_player(path.seen[j - 1].p)) / dt
		hole[i] = dt > 0.11
	v = _smooth(v)
	# First the forward swing, which nothing else in the movement looks like.
	var top := 0
	var fwd: Array[float] = []
	for i in n:
		fwd.append(-space.hit_velocity(v[i]).z)
		if fwd[i] > fwd[top]:
			top = i
	if fwd[top] < MIN_SPEED:
		return _no("slow")
	var near := int(0.10 / GRID)
	if top < near or top >= n - near:
		return _no("cut")
	for i in n:
		if absi(i - top) > near * 1.6 and fwd[i] > fwd[top] * 0.8:
			return _no("two swings")
		if absi(i - top) < near / 2 and hole[i]:
			return _no("hole")
	# Then its fastest moment along its own direction. Depth is the noisiest axis of the camera and gets less say.
	var w := v[top] / (NOISE * NOISE)
	var best := top
	for i in range(top - near, top + near + 1):
		if v[i].dot(w) > v[best].dot(w):
			best = i
	if absi(best - top) >= near:
		return _no("shape")
	var y0 := v[best - 1].dot(w)
	var y1 := v[best].dot(w)
	var y2 := v[best + 1].dot(w)
	var bend := y0 - 2.0 * y1 + y2
	var at := t0 + (best + (0.5 * (y0 - y2) / bend if bend < 0.0 else 0.0)) * GRID
	var pose := path.at(at)
	if pose == null:
		return _no("hole")
	for i in range(1, _fall.size()):
		if _fall[i][1].z >= pose.p.z:
			var k := inverse_lerp(_fall[i - 1][1].z, _fall[i][1].z, pose.p.z)
			var p: Vector3 = _fall[i - 1][1].lerp(_fall[i][1], clampf(k, 0.0, 1.0))
			if Vector2(p.x - pose.p.x, p.y - pose.p.y).length() > 0.40:
				return _no("far")
			var x: float = at - lerpf(_fall[i - 1][0], _fall[i][0], clampf(k, 0.0, 1.0))
			last_reject = ""
			return x if x > LOW and x < HIGH else _no("range")
	return _no("reach")


static func _smooth(v: Array[Vector3]) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var k: Array[float] = []
	var r := int(SMOOTH * 2.5 / GRID)
	for i in range(-r, r + 1):
		k.append(exp(-0.5 * (i * GRID / SMOOTH) ** 2) * GRID / (SMOOTH * 2.5066))
	for i in v.size():
		var sum := Vector3.ZERO
		for q in range(maxi(i - r, 0), mini(i + r, v.size() - 1) + 1):
			sum += v[q] * k[q - i + r]
		out.append(sum)
	return out


func _no(why: String) -> float:
	last_reject = why
	return NAN


## {"value": s, "error": s, "spread": s, "n": strokes, "sure": bool}
func result() -> Dictionary:
	var n := strokes.size()
	if n == 0:
		return {"value": 0.0, "error": INF, "spread": INF, "n": 0, "sure": false}
	var m := median(strokes)
	var away: Array[float] = []
	for x in strokes:
		away.append(absf(x - m))
	var spread := 1.4826 * median(away)
	# Outliers have no say, but too many of them mean that there is nothing steady to measure.
	var inside: Array[float] = []
	for x in strokes:
		if absf(x - m) <= maxf(2.5 * spread, 0.03):
			inside.append(x)
	var mean := 0.0
	for x in inside:
		mean += x / inside.size()
	var error := maxf(spread, 0.012) / sqrt(float(inside.size()))
	return {"value": mean, "error": error, "spread": spread, "n": n,
		"sure": n >= NEED and inside.size() >= NEED - 1 and inside.size() >= n * 0.7 and error <= MAX_ERROR and spread <= MAX_SPREAD}


## The setting (ms) worth offering, or -1.
func offer(current_ms: int, options: Array) -> int:
	var r := result()
	if not r.sure or strokes.size() % 4 != 0:  # few looks: every extra look is a chance to be fooled
		return -1
	# An offer is made when the value looks far off, so chance has pushed it outwards on average: take that back.
	var aim: float = r.value - signf(r.value - current_ms / 1000.0) * r.error
	var best: int = options[0]
	for o: int in options:
		if absf(o - aim * 1000.0) < absf(best - aim * 1000.0):
			best = o
	var gap := absf(r.value - current_ms / 1000.0)
	return best if best != current_ms and gap > maxf(WORTH, 2.2 * r.error) else -1


static func median(a: Array[float]) -> float:
	var s := a.duplicate()
	s.sort()
	var n := s.size()
	return s[n / 2] if n % 2 else (s[n / 2 - 1] + s[n / 2]) * 0.5
