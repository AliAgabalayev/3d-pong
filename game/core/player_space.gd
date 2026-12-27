class_name PlayerSpace
## Maps the player's small real space (origin = camera) to the player's end of the table.

const ANCHOR := Vector3(0.0, 1.00, 1.62)   # where the racket is in the neutral pose: as high as most balls come
const GAIN := Vector3(1.65, 1.35, 0.55)    # position gain; depth is small because the camera sees it badly
const FORWARD := 0.8                  # depth gain in front of the neutral pose: a stroke must really reach forward
const POWER := Vector3(1.05, 1.35, 1.40)   # velocity gain for the impact
const OPEN_DEG := 8.0                      # the neutral hold is a slightly open racket
const MAX_FIX := 0.6                       # rad, largest correction of a crooked neutral hold

const FLAT_RISE := 0.26                    # rad, his ordinary strokes rise by about 15 degrees; that is no brushing
const CLOSE := 0.25                         # rad of tilt per rad of steeper or flatter swing

var neutral := Vector3(0, -0.05, 1.1)
var fix := Quaternion.IDENTITY
var lift := 0.0                            # user setting, m: the racket is this much higher for the same hand
var reach := 1.0                           # user setting, multiplies the sideways and upward gain
var angle_gain := 0.7
var depth_comp := 0.4


func calibrate(pos: Vector3, normal: Vector3) -> void:
	neutral = pos
	var f := normal if normal.z < 0.0 else -normal
	var want := Vector3(0, sin(deg_to_rad(OPEN_DEG)), -cos(deg_to_rad(OPEN_DEG)))
	var q := Quaternion(f.normalized(), want)
	var a := q.get_angle()
	if a > MAX_FIX:
		q = Quaternion(q.get_axis(), MAX_FIX)
	fix = q


func to_world(p: Vector3) -> Vector3:
	var d := p - neutral
	var w := ANCHOR + Vector3(d.x * GAIN.x * reach, d.y * GAIN.y * reach + lift, d.z * depth_gain(d.z))
	return w.clamp(Vector3(-1.25, 0.55, 1.05), Vector3(1.25, 1.85, 2.05))


static func depth_gain(dz: float) -> float:
	return FORWARD if dz < 0.0 else GAIN.z


func to_player(w: Vector3) -> Vector3:
	var d := w - ANCHOR
	return neutral + Vector3(d.x / (GAIN.x * reach), (d.y - lift) / (GAIN.y * reach), d.z / depth_gain(d.z))


func sample(t: float, pos: Vector3, vel: Vector3, normal: Vector3, handle: Vector3, spin: Vector3, conf: float, normal_conf := 1.0) -> RacketPath.Pose:
	var s := RacketPath.Pose.new()
	s.t = t
	s.conf = conf
	s.p = to_world(pos)
	s.v = Vector3(vel.x * GAIN.x * reach, vel.y * GAIN.y * reach, vel.z * depth_gain(pos.z - neutral.z))
	s.hit_v = hit_velocity(vel)
	s.own_n = (fix * normal).normalized()
	s.own_h = fix * handle
	s.spin = spin
	doubt(s, normal_conf)
	return s


## Sets the tilt of a sample for a given confidence in it.
func doubt(s: RacketPath.Pose, normal_conf: float) -> void:
	var before := s.own_n
	s.sure = normal_conf
	s.n = _soften(before)
	if normal_conf < 1.0:
		# The camera cannot tell the tilt from its mirror image, and the two give opposite spin. So an unsure tilt leans
		# to the face that belongs to the stroke: closed when the comb brushes up, open when it cuts down.
		var face := 1.0 if s.n.z < 0.0 else -1.0
		var tilt := deg_to_rad(OPEN_DEG)
		var speed := Vector2(s.hit_v.y, s.hit_v.z).length()
		var rise := atan2(s.hit_v.y, maxf(-s.hit_v.z, 0.3)) - FLAT_RISE
		tilt -= clampf(rise * CLOSE, -0.3, 0.2) * smoothstep(1.0, 2.2, speed)
		var sane := Vector3(0, sin(tilt), -cos(tilt))
		s.n = (s.n * face).slerp(sane, (1.0 - smoothstep(0.3, 1.0, normal_conf)) * 0.85).normalized() * face
	var q := Quaternion(before, s.n)
	s.h = q * s.own_h
	s.h = (s.h - s.n * s.h.dot(s.n)).normalized()


## Racket velocity for the impact, m/s real time.
func hit_velocity(vel: Vector3) -> Vector3:
	var fwd := -vel.z
	if fwd > -0.5:
		fwd = maxf(fwd, Vector2(vel.x, vel.y).length() * depth_comp)
	return Vector3(vel.x * POWER.x, vel.y * POWER.y, -fwd * POWER.z)


## Small tilts are reduced, large ones stay large: a clearly wrong angle must still miss.
func _soften(n: Vector3) -> Vector3:
	var face := 1.0 if n.z < 0.0 else -1.0
	var f := n * face
	var a := acos(clampf(-f.z, -1.0, 1.0))
	if a < 0.001:
		return n
	var soft := deg_to_rad(25.0)
	var full := deg_to_rad(60.0)
	var b := a
	if a < soft:
		b = a * angle_gain
	elif a < full:
		b = remap(a, soft, full, soft * angle_gain, full)
	var side := Vector3(f.x, f.y, 0).normalized()
	return (side * sin(b) + Vector3(0, 0, -cos(b))) * face
