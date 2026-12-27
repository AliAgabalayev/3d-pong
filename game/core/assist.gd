class_name Assist
## Every number of the light assist lives here. It only corrects; it never creates a swing.

const NAMES := ["Light", "Normal", "Strong"]

## zone: extra contact radius sideways, m (the rubber itself is 0.078 m)
## depth: how far in front of / behind the rubber still counts, m
## timing: how much too early / late still counts, s
## early: how long before the ball the stroke may come, s. More than timing: the ball seems to arrive sooner than it
##   does, and the past of the comb is measured, while its future would have to be guessed
## yaw, pitch: largest correction of the outgoing direction, degrees
## speed: largest correction of the outgoing speed, fraction
## angle_gain: how strongly a small tilt of the comb turns the racket
## depth_comp: forward speed taken from sideways/upward speed, because the camera sees depth badly
const LEVELS := [
	{"zone": 0.020, "depth": 0.06, "timing": 0.025, "early": 0.050, "yaw": 5.0, "pitch": 8.0, "speed": 0.15, "angle_gain": 0.9, "depth_comp": 0.2},
	{"zone": 0.045, "depth": 0.14, "timing": 0.055, "early": 0.080, "yaw": 12.0, "pitch": 16.0, "speed": 0.30, "angle_gain": 0.6, "depth_comp": 0.4},
	{"zone": 0.080, "depth": 0.20, "timing": 0.090, "early": 0.090, "yaw": 16.0, "pitch": 22.0, "speed": 0.45, "angle_gain": 0.5, "depth_comp": 0.55},
]

const SAFE_X := 0.70          # landing further out than this is pulled in
const FRACTIONS := [0.0, -0.2, 0.2, -0.4, 0.4, -0.6, 0.6, -0.8, 0.8, -1.0, 1.0]
const SPEED_FRACTIONS := [0.0, -0.33, 0.33, -0.66, 0.66, -1.0, 1.0]

static var _order: Array = []


static func order() -> Array:
	if _order.is_empty():
		for a in FRACTIONS:
			for s in SPEED_FRACTIONS:
				_order.append(Vector2(a, s))
		_order.sort_custom(func(x, y): return x.length_squared() < y.length_squared())
	return _order


static func legal(p: Vector3, v: Vector3, w: Vector3, serve: bool, deep := 0.06, clear := 0.0) -> bool:
	var f := Phys.flight(p, v, w, 2.2, 2 if serve else 1)
	if f.net or f.cord or f.clear < clear:
		return false
	var b: Array = f.bounces
	if serve:
		return b.size() == 2 and b[0].z > 0.0 and b[1].z < -deep \
			and absf(b[1].x) <= SAFE_X and absf(b[0].x) <= Phys.HALF_W
	return b.size() == 1 and b[0].z < -deep and absf(b[0].x) <= Phys.HALF_W


## Smallest correction inside the limits that makes the shot land. Without one the shot stays as it was hit.
static func correct(p: Vector3, v: Vector3, w: Vector3, level: Dictionary, serve := false) -> Vector3:
	if v.z > -0.8:  # not going forward at all
		return v
	var yaw := atan2(v.x, -v.z)
	var reach := p.z + (0.55 if serve else 0.85)
	var x := clampf(p.x + tan(yaw) * reach, -SAFE_X + 0.08, SAFE_X - 0.08)
	var dyaw := clampf(atan2(x - p.x, reach) - yaw, -deg_to_rad(level.yaw), deg_to_rad(level.yaw))
	var flat := Vector2(v.x, v.z).length()
	var pitch := atan2(v.y, flat)
	var speed := v.length()
	var grow := 2.2 if serve else 1.0  # a serve has two bounces to get right
	for k: Vector2 in order():
		var a: float = pitch + deg_to_rad(level.pitch) * k.x * grow
		var s: float = speed * (1.0 + level.speed * k.y * grow)
		var c := cos(a) * s
		var u := Vector3(sin(yaw + dyaw) * c, sin(a) * s, -cos(yaw + dyaw) * c)
		# A corrected shot must be a decent one, not one that just creeps over the net.
		if legal(p, u, w, serve, 0.06 if k == Vector2.ZERO else 0.30, 0.008 if k == Vector2.ZERO else 0.025):
			return u
	return v
