class_name Phys
## Table tennis physics in SI units. Everything is static, deterministic and independent of frame rate.
## Spin vector w: ball moving to -z with topspin has w.x < 0.

const G := 9.81
const R := 0.02
const M := 0.0027
const TABLE_Y := 0.76
const HALF_W := 0.7625
const HALF_L := 1.37
const NET_TOP := TABLE_Y + 0.1525
const NET_HALF_W := 0.915

const K_AIR := 0.5 * 1.2 * PI * R * R / M  # 1/m, multiplied by the drag or lift coefficient
const CD := 0.45
const SPIN_DECAY := 0.12  # 1/s

const TABLE_E := 0.90
const TABLE_MU := 0.25
const RUBBER_E := 0.82      # at low speed, falls a little with speed
const RUBBER_ET := 0.45     # the rubber gives back part of the tangential stretch
const RUBBER_MU := 1.1

const STEP := 1.0 / 480.0   # s of ball time
const PREDICT_STEP := 1.0 / 120.0

enum { NONE, BOUNCE, NET, CORD, FLOOR }


class Ball:
	var p := Vector3.ZERO
	var v := Vector3.ZERO
	var w := Vector3.ZERO

	func _init(pos := Vector3.ZERO, vel := Vector3.ZERO, spin := Vector3.ZERO) -> void:
		p = pos
		v = vel
		w = spin

	func copy() -> Ball:
		return Ball.new(p, v, w)


static func accel(v: Vector3, w: Vector3) -> Vector3:
	var s := v.length()
	if s < 0.001:
		return Vector3(0, -G, 0)
	var a := v * (-K_AIR * CD * s)
	a.y -= G
	var ws := w.length()
	if ws > 1.0:
		a += w.cross(v) * (K_AIR * s / (ws * (2.0 + s / (R * ws))))
	return a


## Impact of the ball on a surface with normal n moving at vs. Returns [v, w].
static func impact(v: Vector3, w: Vector3, n: Vector3, vs: Vector3, en: float, et: float, mu: float) -> Array:
	var u := v - vs
	var un := u.dot(n)
	if un >= 0.0:
		return [v, w]
	var jn := -(1.0 + en) * un
	var slip := u - n * un + w.cross(n * -R)
	var jt := slip * (-0.4 * (1.0 + et))  # thin hollow sphere
	var limit := mu * jn
	if jt.length() > limit:
		jt = jt.normalized() * limit
	return [v + n * jn + jt, w - n.cross(jt) * (1.5 / R)]


static func rubber_e(un: float) -> float:
	return clampf(RUBBER_E - 0.012 * absf(un), 0.55, RUBBER_E)


## Ball against the rubber. The normal may point out of either face.
static func racket_hit(v: Vector3, w: Vector3, n: Vector3, vr: Vector3) -> Array:
	var un := (v - vr).dot(n)
	if un > 0.0:
		n = -n
	return impact(v, w, n, vr, rubber_e(un), RUBBER_ET, RUBBER_MU)


## One step with table, net and floor. Returns the event of the step.
static func step(b: Ball, h: float) -> int:
	var p0 := b.p
	var v0 := b.v
	var vm := v0 + accel(v0, b.w) * (h * 0.5)
	var a := accel(vm, b.w)
	var p1 := p0 + vm * h
	b.v = v0 + a * h
	b.w *= 1.0 - SPIN_DECAY * h
	# Net: swept crossing of the plane z = 0.
	if p0.z * p1.z <= 0.0 and p0.z != p1.z and p0.z != 0.0:
		var k := p0.z / (p0.z - p1.z)
		var c := p0.lerp(p1, k)
		if absf(c.x) < NET_HALF_W + R and c.y > TABLE_Y - 0.02 and c.y < NET_TOP + R:
			var side := signf(p0.z)
			if c.y > NET_TOP - 0.006:  # clips the cord and goes over
				b.v = Vector3(b.v.x * 0.8, absf(b.v.y) * 0.35 + 0.55, b.v.z * 0.62)
				b.w *= 0.5
				b.p = Vector3(c.x, NET_TOP + R, -side * 0.002)
				return CORD
			b.v = Vector3(b.v.x * 0.25, b.v.y * 0.3, side * absf(b.v.z) * 0.08)
			b.w *= 0.2
			b.p = Vector3(c.x, c.y, side * (R + 0.002))
			return NET
	# Table top.
	var top := TABLE_Y + R
	if p0.y >= top and p1.y < top:
		var k := (p0.y - top) / (p0.y - p1.y)
		var c := p0.lerp(p1, k)
		if absf(c.x) <= HALF_W + R * 0.5 and absf(c.z) <= HALF_L + R * 0.5:
			var r := impact(v0.lerp(b.v, k), b.w, Vector3.UP, Vector3.ZERO, TABLE_E, 0.0, TABLE_MU)
			b.v = r[0]
			b.w = r[1]
			b.p = c + b.v * (h * (1.0 - k))
			b.p.y = maxf(b.p.y, top + 0.00001)
			return BOUNCE
	# Edge and body of the table, seen from the side.
	if p1.y < top and p1.y > TABLE_Y - 0.06 and absf(p1.x) < HALF_W + R and absf(p1.z) < HALF_L + R:
		if absf(p0.z) >= HALF_L + R:
			b.v.z = signf(p0.z) * absf(b.v.z) * 0.4
			p1.z = p0.z
		elif absf(p0.x) >= HALF_W + R:
			b.v.x = signf(p0.x) * absf(b.v.x) * 0.4
			p1.x = p0.x
	b.p = p1
	if p1.y < R:
		b.p.y = R
		var r := impact(b.v, b.w, Vector3.UP, Vector3.ZERO, 0.7, 0.0, 0.3)
		b.v = r[0]
		b.w = r[1]
		return FLOOR
	return NONE


## Flight until the second bounce, the floor or tmax: bounces, net contact and times.
static func flight(p: Vector3, v: Vector3, w: Vector3, tmax := 2.0, max_bounces := 1) -> Dictionary:
	var b := Ball.new(p, v, w)
	var out := {"bounces": [], "times": [], "net": false, "cord": false, "clear": 1.0, "end": p, "t": 0.0}
	var t := 0.0
	while t < tmax:
		var z0 := b.p.z
		var y0 := b.p.y
		var e := step(b, PREDICT_STEP)
		t += PREDICT_STEP
		if z0 * b.p.z < 0.0:
			out.clear = lerpf(y0, b.p.y, z0 / (z0 - b.p.z)) - NET_TOP - R
		if e == BOUNCE:
			out.bounces.append(b.p)
			out.times.append(t)
			if out.bounces.size() >= max_bounces:
				break
		elif e == NET:
			out.net = true
			break
		elif e == CORD:
			out.cord = true
		elif e == FLOOR:
			break
	out.end = b.p
	out.t = t
	return out


## Launch velocity that brings a ball from p to target (on the table plane) in about t seconds.
static func aim(p: Vector3, target: Vector3, w: Vector3, t: float) -> Vector3:
	var y1 := TABLE_Y + R
	var v := Vector3((target.x - p.x) / t, (y1 - p.y) / t + 0.5 * G * t, (target.z - p.z) / t)
	for i in 5:
		var q := p
		var u := v
		var n := int(ceil(t / PREDICT_STEP))
		var h := t / n
		for k in n:
			var um := u + accel(u, w) * (h * 0.5)
			q += um * h
			u += accel(um, w) * h
		v += (Vector3(target.x, y1, target.z) - q) / t
	return v


## Racket velocity that turns (v, w) into v_out with a racket whose normal is n.
static func racket_velocity_for(v: Vector3, w: Vector3, v_out: Vector3, n: Vector3) -> Vector3:
	if n.dot(v_out - v) < 0.0:
		n = -n
	var vr := Vector3.ZERO
	for i in 8:
		var r := racket_hit(v, w, n, vr)
		var err: Vector3 = v_out - r[0]
		var en := err.dot(n)
		vr += n * (en / 1.75) + (err - n * en) * (0.8 / (0.4 * (1.0 + RUBBER_ET)))
	return vr
