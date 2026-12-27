class_name RacketPath
## Path of a racket in the game world, built from camera samples that arrive late and with holes.
## Seen samples form the measured path (Hermite between them); after the last one it is extrapolated.

const KEEP := 1.2           # s of history
const HORIZON := 0.10       # s, extrapolation saturates here
const MAX_BRIDGE := 0.40    # s, a longer hole is not bridged

class Pose:
	var p := Vector3.ZERO
	var v := Vector3.ZERO   # derivative of the path, m/s real time
	var hit_v := Vector3.ZERO  # velocity used for the impact, m/s real time
	var n := Vector3(0, 0, -1)
	var h := Vector3(0, -1, 0)
	var spin := Vector3.ZERO   # rad/s
	var conf := 0.0
	var t := 0.0
	var guess := false      # extrapolated, not measured
	var fresh := false      # first sample after a hole, its reported speed is not to be trusted
	var own_n := Vector3.ZERO  # tilt before it was leaned to a plausible one
	var own_h := Vector3.ZERO
	var sure := 1.0         # how much the tilt can be trusted

var seen: Array[Pose] = []
var latest: Pose = null     # newest sample of any kind
var latest_seen := false


func clear() -> void:
	seen.clear()
	latest = null


func add(s: Pose, tracked: bool) -> void:
	if latest and s.t <= latest.t:
		if s.t > latest.t - 0.5:
			return
		clear()  # the clock jumped back
	latest = s
	latest_seen = tracked
	if tracked:
		seen.append(s)
		while seen.size() > 2 and seen[1].t < s.t - KEEP:
			seen.pop_front()


func measured_until() -> float:
	return seen[-1].t if seen.size() else -INF


## Largest sideways or upward movement of the seen samples since time t. Depth is too noisy to count.
func spread(t: float) -> float:
	var lo := Vector2(INF, INF)
	var hi := -lo
	for i in range(seen.size() - 1, -1, -1):
		var s := seen[i]
		if s.t < t:
			break
		lo = lo.min(Vector2(s.p.x, s.p.y))
		hi = hi.max(Vector2(s.p.x, s.p.y))
	return maxf(hi.x - lo.x, hi.y - lo.y) if hi.x > -INF else INF


func at(t: float) -> Pose:
	if latest == null:
		return null
	if seen.size() >= 2 and t <= seen[-1].t:
		var i := seen.size() - 1
		while i > 0 and seen[i - 1].t > t:
			i -= 1
		if i == 0:
			return null
		return _between(seen[i - 1], seen[i], t)
	var from := latest if latest.t <= t or seen.is_empty() else seen[-1]
	return _ahead(from, t)


func _between(a: Pose, b: Pose, t: float) -> Pose:
	var dt := b.t - a.t
	if dt > MAX_BRIDGE:
		return null
	var o := Pose.new()
	var k := clampf((t - a.t) / dt, 0.0, 1.0)
	var k2 := k * k
	var k3 := k2 * k
	# Tangents are limited so that a noisy velocity cannot make the path overshoot.
	var chord := (b.p - a.p) / dt
	var lim := chord.length() * 2.0 + 0.3
	var va := a.v.limit_length(lim)
	var vb := b.v.limit_length(lim)
	o.p = a.p * (2 * k3 - 3 * k2 + 1) + va * dt * (k3 - 2 * k2 + k) + b.p * (3 * k2 - 2 * k3) + vb * dt * (k3 - k2)
	o.v = chord * 0.5 + va.lerp(vb, k) * 0.5
	var hc := chord
	if chord.length() > 0.001 and a.v.length() > 0.001:
		hc = chord * (a.hit_v.length() + b.hit_v.length()) / maxf(a.v.length() + b.v.length(), 0.05)
	o.hit_v = a.hit_v.lerp(b.hit_v, k)
	if hc.length() > o.hit_v.length():
		o.hit_v = o.hit_v * 0.5 + hc * 0.5
	o.n = _mix(a.n, b.n, k)
	o.h = _mix(a.h, b.h, k)
	o.own_n = _mix(a.own_n, b.own_n, k)
	o.sure = lerpf(a.sure, b.sure, k)
	o.spin = a.spin.lerp(b.spin, k)
	o.conf = lerpf(a.conf, b.conf, k)
	if dt > 0.08:
		o.conf *= 0.7
	o.t = t
	return o


func _ahead(s: Pose, t: float) -> Pose:
	var o := Pose.new()
	var ahead := maxf(t - s.t, 0.0)
	var e := HORIZON * (1.0 - exp(-ahead / HORIZON))
	var moving := smoothstep(0.15, 0.7, s.v.length())  # at rest noise must not be amplified
	o.p = s.p + s.v * e * moving
	o.v = s.v
	o.hit_v = s.hit_v
	var turn := s.spin * e * smoothstep(1.0, 4.0, s.spin.length())
	var angle := minf(turn.length(), 0.45)
	if angle > 0.001:
		var axis := turn.normalized()
		o.n = s.n.rotated(axis, angle)
		o.h = s.h.rotated(axis, angle)
	else:
		o.n = s.n
		o.h = s.h
	o.own_n = s.own_n
	o.sure = s.sure
	o.spin = s.spin
	o.conf = s.conf * clampf(1.0 - (ahead - 0.15) / 0.25, 0.0, 1.0)
	o.t = t
	o.guess = true
	return o


static func _mix(a: Vector3, b: Vector3, k: float) -> Vector3:
	var m := a.lerp(b, k)
	return m.normalized() if m.length() > 0.05 else b
