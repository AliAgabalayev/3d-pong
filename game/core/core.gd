class_name Core
extends RefCounted

const LatencyFit := preload("res://core/latency_fit.gd")
## The whole game without any picture or sound. The caller feeds comb samples and calls advance(dt).
##
## Fair contact with a slow camera:
## - The screen shows the ball at game time g. The player answers what he sees, so the comb position that
##   belongs to g is the one captured at g + latency (latency = picture delay, a setting).
## - That sample arrives late. The touch is found on the extrapolated path, which gives the sound at the right
##   moment. The ball then stays on the rubber for at most DWELL seconds, until the measured stroke is there, and
##   leaves with a velocity that is final: nothing changes in the air any more. A hit that only the measured path
##   shows is still given, up to LATE seconds later; the jump on the screen is hidden in `shown_ball()`.
## - The assist zone is an ellipsoid: small sideways, long in depth and in time.

signal event(name: String, data: Dictionary)

enum Phase { IDLE, READY, HOLD, TOSS, LIVE, AFTER, OVER }

const LATE := 0.26          # s, how late a measured contact may still be given (more when latency is above 50 ms)
const UNSEEN := 0.5         # s without the comb when the ball arrives: the point is played again
const STEP_ANGLE := 0.52    # rad between two frames without turning speed: the tracker changed its mind about the tilt
const STEP_TIME := 0.10     # s around such a step in which the tilt is not trusted
const DWELL := 0.09         # s, longest time the ball stays on the rubber while the measured stroke is on its way
const BRUSH_SPIN := 65.0    # rad/s for every m/s of brushing (ball time) above BRUSH_MIN; the rubber itself gives about 43
const BRUSH_MIN := 0.5           # m/s
const HOLD_TIME := 0.55
const RUBBER := 0.078
const TOSS_UP := 0.13       # m, the waiting ball is above the racket so that the player sees it
const SERVE_SWING := 0.7    # m/s forward, without it the tossed ball is not a serve
const MAX_OUT := 20.0

var now := 0.0
var time_scale := 0.75
var latency := 0.05
var assist := 1:
	set(x):
		assist = x
		space.angle_gain = Assist.LEVELS[x].angle_gain
		space.depth_comp = Assist.LEVELS[x].depth_comp
var hand := 1               # 1 right, -1 left
var mode := "match"
var drill := "free"

var space := PlayerSpace.new()
var path := RacketPath.new()
var ball := Phys.Ball.new(Vector3(0, 1, 0))
var ball_visible := false
var rally := Rules.Rally.new()
var score := Rules.Score.new()
var opp := Opponent.new()
var fit := LatencyFit.new()
var rng := RandomNumberGenerator.new()
var phase := Phase.IDLE
var phase_t := 0.0
var hold := 0.0             # 0..1, progress of the still comb before the serve
var zone := Vector2.ZERO    # target of the placement drill
var shot := {}              # the player's last shot
var near := {}              # closest approach in the current ball
var streak := 0
var rally_len := 0
var stats := {"hits": 0, "landed": 0, "late_hits": 0, "balls": 0, "best_rally": 0, "good": 0, "chances": 0}

var _raw: Array = []        # last seen samples: [t, pos, velocity]
var _acc := 0.0
var _flying := false        # the ball is simulated
var _dead := false          # the point is decided, the ball only rolls out
var _hist: Array = []       # [t, p, v, w, may the player hit it]
var _log: Array = []        # [t, rally state before it changed]
var _prev := {}
var _touch := {}            # the ball is on the rubber: {contact found on the extrapolated path, time, place}
var _timing_due := INF
var _pending := {}
var _judged_seen := -INF
var _shift := Vector3.ZERO
var _glide := Vector2.ZERO    # s left until the drawn ball is on its real path: sideways, height and depth
var _toss_y := 1.0
var _step_t := -INF         # capture time of the last jump of the reported tilt
var _last_n := Vector3.ZERO
var _arrival := -INF        # when the ball came to the player's end
var _low_t := -INF
var _launch := {}


func _init() -> void:
	rng.randomize()
	opp.rng.randomize()
	assist = 1


func set_seed(n: int) -> void:
	rng.seed = n
	opp.rng.seed = n + 1


func set_level(i: int) -> void:
	opp.level = Opponent.LEVELS[i]


func start_match(first_server := 1) -> void:
	mode = "match"
	opp.partner = false
	score = Rules.Score.new()
	score.first_server = first_server
	stats.best_rally = 0
	_next(0.8)


func start_practice(id: String) -> void:
	mode = "practice"
	drill = id
	opp.partner = id == "free"
	if opp.partner:
		opp.warmth = 0.0
		opp.follow(false)
	streak = 0
	stats.balls = 0
	stats.good = 0
	zone = Drills.pick_zone(rng)
	_next(0.8)


func stop() -> void:
	phase = Phase.IDLE
	ball_visible = false
	_flying = false
	opp.reset()


func feed(t: float, pos: Vector3, vel: Vector3, normal: Vector3, handle: Vector3, spin: Vector3, conf: float, tracked: bool, normal_conf := 1.0) -> void:
	if tracked:
		# The tracker's velocity is smooth but about 25 ms late and too small at the peak. Positions are not late,
		# so a fast comb takes its speed from them: backwards at once, centred when the next sample is there.
		var n := _raw.size()
		var after_gap: bool = n == 0 or t - _raw[-1][0] > 0.055
		normal_conf = _watch_tilt(t, normal, spin, normal_conf)
		if n and t - _raw[-1][0] < 0.35 and t > _raw[-1][0]:
			vel = _faster(vel, (pos - _raw[-1][1]) / (t - _raw[-1][0]), 1.0 if after_gap else 0.7)
			if n > 1 and t - _raw[-2][0] < 0.12 and path.seen.size() and is_equal_approx(path.seen[-1].t, _raw[-1][0]):
				var mid := _faster(_raw[-1][2], (pos - _raw[-2][1]) / (t - _raw[-2][0]), 1.0 if path.seen[-1].fresh else 0.7)
				path.seen[-1].hit_v = space.hit_velocity(mid)
			elif path.seen.size() and path.seen[-1].fresh and t - _raw[-1][0] < 0.12 and is_equal_approx(path.seen[-1].t, _raw[-1][0]):
				# The first speed after a hole reads far too small. The step to the next sample is the honest one.
				var next := _faster(_raw[-1][2], (pos - _raw[-1][1]) / (t - _raw[-1][0]), 1.0)
				path.seen[-1].hit_v = space.hit_velocity(next)
				path.seen[-1].v = space.to_world(pos) - space.to_world(_raw[-1][1])
				path.seen[-1].v /= t - _raw[-1][0]
		_raw.append([t, pos, vel])
		if _raw.size() > 3:
			_raw.pop_front()
		var s := space.sample(t, pos, vel, normal, handle, spin, conf, normal_conf)
		s.fresh = after_gap
		path.add(s, true)
		return
	path.add(space.sample(t, pos, vel, normal, handle, spin, conf, normal_conf), false)


## The tracker can swap a tilt for its mirror image between two frames. Which one is right is not known, so near
## such a step the tilt counts like one of low confidence: it leans to what the swing direction makes plausible.
## Nothing is ever derived from the step itself; the turning speed comes only from the tracker, which reports 0 then.
func _watch_tilt(t: float, normal: Vector3, spin: Vector3, normal_conf: float) -> float:
	var n := normal.normalized()
	if _raw.size() and _last_n != Vector3.ZERO and t - _raw[-1][0] < 0.12 and t > _raw[-1][0]:
		var a := _last_n.angle_to(n)
		# Turning the comb to the other face passes the edge, it is not a step of the same face.
		if a > STEP_ANGLE and spin.length() * (t - _raw[-1][0]) < a * 0.5:
			_step_t = t
			for s in path.seen:
				if s.t > t - STEP_TIME:
					space.doubt(s, 0.2)
	_last_n = n
	return minf(normal_conf, lerpf(0.2, 1.0, smoothstep(STEP_TIME * 0.6, STEP_TIME * 1.4, t - _step_t)))


## True shortly after the reported tilt has jumped: the picture then turns the racket softly.
func tilt_jumped() -> bool:
	return now + latency - _step_t < 0.16


## While the game stands still only the newest sample counts, so that no old path is left when it goes on.
func forget_path() -> void:
	path.clear()
	_raw.clear()


func late() -> float:
	return LATE + maxf(latency - 0.05, 0.0)


func comb_unseen(limit := UNSEEN) -> bool:
	return now - path.measured_until() > limit


static func _faster(smooth: Vector3, steps: Vector3, trust := 0.7) -> Vector3:
	if steps.length() < 0.6 or steps.length() > 8.0:
		return smooth
	return smooth.lerp(steps, trust)


func racket() -> RacketPath.Pose:
	return path.at(now + latency)


func shown_ball() -> Vector3:
	return ball.p + _shift


func server() -> int:
	return score.server() if mode == "match" else -1


func advance(dt: float) -> void:
	now += dt
	phase_t += dt
	_fade_shift(dt)
	_phase()
	if _touch.is_empty():
		_acc += dt * time_scale
	else:
		_on_rubber()
	while _acc >= Phys.STEP and _touch.is_empty():
		_acc -= Phys.STEP
		_step(now - _acc / time_scale)
	if _flying and _touch.is_empty():
		_judge_late()
	if path.measured_until() > _timing_due or now > _timing_due + 0.3:
		_timing_due = INF
		_timing()
	if fit.update(now, path, space):
		event.emit("stroke", {"offset": fit.strokes[-1]})
	if not _pending.is_empty() and now >= _pending.t:
		var r: Dictionary = _pending.result
		if r.winner < 0 and rally.hitter < 0:
			var hole := _hole_at(_arrival + latency if _arrival > -INF else now)
			if hole > UNSEEN:
				r = {"winner": 0, "reason": "unseen"}
			elif comb_unseen(0.2) and now - _pending.t < UNSEEN:
				return  # just lost: wait and see whether it was only a blink
		_finish(r)


## Length of the time without the comb around time t.
func _hole_at(t: float) -> float:
	var before := -INF
	for s in path.seen:
		if s.t > t:
			return s.t - before
		before = s.t
	return now - before


# --- phases ---------------------------------------------------------------------------------------

func _set_phase(p: Phase) -> void:
	phase = p
	phase_t = 0.0


func _next(wait: float) -> void:
	_set_phase(Phase.READY)
	phase_t = -wait
	_flying = false
	_dead = false
	ball_visible = false
	_pending = {}
	_clear_judge()
	opp.reset()


func _clear_judge() -> void:
	_hist.clear()
	_log.clear()
	_prev = {}
	_touch = {}


func _start_hold() -> void:
	hold = 0.0
	_hold_t = now
	_flying = false
	ball_visible = false
	_set_phase(Phase.HOLD)


func _phase() -> void:
	match phase:
		Phase.READY:
			if phase_t < 0.0 or comb_unseen():
				return  # no ball is played to a player whose comb is not seen
			shot = {}
			near = {}
			rally_len = 0
			if mode == "match" and score.server() > 0:
				_start_hold()
				event.emit("serve_wait", {})
			else:
				_launch_ball()
		Phase.HOLD:
			_hold()
		Phase.TOSS:
			if _low_t == -INF and ball.p.y < _toss_y - 0.40 and phase_t > 0.6:
				_low_t = now
				ball_visible = false
			# The samples of a swing that met the ball may still be on their way.
			if _touch.is_empty() and _low_t > -INF and now - _low_t > maxf(latency + 0.10 - 0.05, 0.0) and _pending.is_empty():
				_start_hold()
				event.emit("retoss", {})
		Phase.AFTER:
			if phase_t > (1.9 if mode == "match" else 0.55):
				if mode == "match" and score.winner() != 0:
					_flying = false
					ball_visible = false
					_set_phase(Phase.OVER)
					event.emit("match_over", {"winner": score.winner()})
				else:
					_next(0.35 if mode == "match" else 0.0)


func _hold() -> void:
	var r := racket()
	if r == null:
		hold = 0.0
		return
	var spot := Vector3(clampf(r.p.x, -0.7, 0.7), clampf(r.p.y, 0.92, 1.25) + TOSS_UP, clampf(r.p.z - 0.13, 1.43, 1.75))
	ball.p = ball.p.lerp(spot, 1.0 - exp(-(now - _hold_t) / 0.05)) if ball_visible else spot
	ball_visible = true
	_shift = Vector3.ZERO
	ball.v = Vector3.ZERO
	ball.w = Vector3.ZERO
	# A restless hand must not wait for ever: the longer it takes, the more movement is accepted.
	var calm := clampf(0.09 + 0.04 * (phase_t - 2.0), 0.09, 0.25)
	var still := now - path.measured_until() < 0.25 and path.spread(now - 0.45) < calm
	hold = clampf(hold + (1.0 if still else -2.0) * (now - _hold_t) / HOLD_TIME, 0.0, 1.0)
	_hold_t = now
	if hold >= 1.0:
		_toss_y = ball.p.y - TOSS_UP
		ball.v = Vector3(0, 2.4, 0)
		rally.start(1)
		_clear_judge()
		_flying = true
		_dead = false
		_low_t = -INF
		_set_phase(Phase.TOSS)
		event.emit("toss", {})

var _hold_t := 0.0


func _launch_ball() -> void:
	var from := Vector3(clampf(opp.p.x, -0.3, 0.3), 1.02, -1.62)
	var w := Vector3.ZERO
	var v := Vector3.ZERO
	if mode == "match":
		var hard: float = opp.level.x
		from.y = opp.level.serve_from
		w = Vector3(rng.randf_range(-10, 40), rng.randf_range(-30, 30) * hard, 0)
		v = Opponent.serve_velocity(from, Vector3(rng.randf_range(-hard, hard), 0, rng.randf_range(0.65, 0.95)), w, opp.level.pace, opp.level.serve_high)
	else:
		var d := Drills.by_id(drill)
		w = Vector3(d.top, 0, 0)
		from.y = d.get("from", from.y)
		v = Phys.aim(from, Vector3(d.x * hand + rng.randf_range(-0.07, 0.07), 0, d.z + rng.randf_range(-0.05, 0.05)), w, d.flight)
	opp.plan_launch(0.55, from, v)
	_launch = {"p": from, "v": v, "w": w}
	_set_phase(Phase.LIVE)
	stats.balls += 1
	event.emit("incoming", {})


# --- ball -----------------------------------------------------------------------------------------

func _step(t: float) -> void:
	opp.step(Phys.STEP)
	if not _launch.is_empty():
		if opp.plan.is_empty() or opp.time >= opp.plan.t:
			ball = Phys.Ball.new(_launch.p, _launch.v, _launch.w)
			_launch = {}
			_shift = Vector3.ZERO
			ball_visible = true
			_flying = true
			_dead = false
			_clear_judge()
			_arrival = -INF
			if mode == "match":
				rally.start(-1)
			else:
				rally.start_feed()
			fit.ball_comes(ball, rally.serving, t, time_scale)
			event.emit("opponent_hit", {"pos": ball.p, "speed": ball.v.length()})
		return
	if not _flying:
		return
	_ball_step(t)
	if _dead:
		return
	if rally.may_hit(-1) and _pending.is_empty() and opp.try_hit(ball):
		_log.append([t, rally.save()])
		rally.hit(-1)
		rally_len += 1
		_arrival = -INF
		_clear_judge()
		near = {}
		fit.ball_comes(ball, false, t, time_scale)
		event.emit("opponent_hit", {"pos": ball.p, "speed": ball.v.length()})
	_judge_now()


func _ball_step(t: float) -> void:
	var e := Phys.step(ball, Phys.STEP)
	if e != Phys.NONE:
		_ball_event(e, t)
	var out := ball.p.z > (3.4 if mode == "match" else 2.6) or ball.p.z < -5.0 or absf(ball.p.x) > 3.5
	if out and not _dead and _pending.is_empty() and phase == Phase.LIVE:
		_decide(rally.out(), t)
	var ok := not _dead and (rally.may_hit(1) if phase == Phase.LIVE else ball.v.y < 0.0 and ball.p.y < _toss_y + 0.10)
	_hist.append([t, ball.p, ball.v, ball.w, ok])
	if _arrival == -INF and phase == Phase.LIVE and rally.hitter < 0 and ball.p.z > 1.5:
		_arrival = t
	if _hist.size() > 400:
		_hist = _hist.slice(_hist.size() - 260)


func _ball_event(e: int, t: float) -> void:
	if phase == Phase.TOSS:
		return
	match e:
		Phys.BOUNCE:
			event.emit("bounce", {"pos": ball.p, "speed": ball.v.length()})
			if _dead or not _pending.is_empty():
				return
			_log.append([t, rally.save()])
			var side := 1 if ball.p.z > 0.0 else -1
			var was_serve := rally.serving
			var r := rally.bounce(side)
			if side < 0 and rally.hitter > 0 and r.is_empty() and not (was_serve and rally.serving):
				_landed()
			if not r.is_empty():
				_decide(r, t)
		Phys.NET, Phys.CORD:
			event.emit("net", {"pos": ball.p, "speed": ball.v.length()})
			if not _dead and _pending.is_empty():
				_log.append([t, rally.save()])
				rally.net()
		Phys.FLOOR:
			if absf(ball.v.y) > 0.4:
				event.emit("floor", {"pos": ball.p, "speed": ball.v.length()})
			if not _dead and _pending.is_empty():
				_decide(rally.out(), t)


func _landed() -> void:
	if shot.is_empty() or shot.get("landed", false):
		return
	shot.landed = true
	shot.land = ball.p
	stats.landed += 1
	if opp.partner:
		opp.follow(true)
	event.emit("landed", shot)
	if mode == "practice" and drill != "free":
		_report_shot()
		_decide({"winner": 1, "reason": "drill"}, now)


## The player may still get a late contact, so his loss waits for the camera.
func _decide(r: Dictionary, t: float) -> void:
	var wait := late() if r.winner < 0 and rally.hitter < 0 else 0.0
	_pending = {"result": r, "t": t + wait}


func _finish(r: Dictionary) -> void:
	_pending = {}
	_dead = true
	r = r.duplicate()
	r.rally = rally_len
	r.near = near
	stats.best_rally = maxi(stats.best_rally, rally_len)
	if not near.is_empty():
		near.timing = _swing_peak(near.t, -0.4)
	if mode == "match":
		score.add(r.winner)
	elif r.reason == "unseen":
		stats.balls -= 1
	elif r.reason != "drill":
		if r.winner > 0 and rally.hitter < 0:
			r.rival_fault = true
		elif shot.is_empty() or rally.hitter < 0:
			streak = 0
			r.miss = true
		elif not shot.get("landed", false):
			_report_shot(r.reason)
	if opp.partner and r.winner < 0:
		opp.follow(false)
	_set_phase(Phase.AFTER)
	event.emit("point", r)


func _report_shot(fail := "") -> void:
	shot.fail = fail
	shot.verdict = Drills.judge(drill, shot)
	shot.good = shot.verdict == ""
	if shot.good:
		streak += 1
		stats.good += 1
	else:
		streak = 0
	event.emit("shot", shot)
	if shot.good and drill == "placement":
		zone = Drills.pick_zone(rng)


# --- contact --------------------------------------------------------------------------------------

## How far the ball of a history entry is from a good contact, for comb offsets lo..hi around its time.
func _measure(h: Array, lo: float, hi: float, count: int) -> Dictionary:
	var a: Dictionary = Assist.LEVELS[assist]
	var best := {}
	var best_pick := INF
	for i in count:
		var s := lerpf(lo, hi, float(i) / maxi(count - 1, 1))
		var r := path.at(h[0] + latency + s)
		if r == null or r.conf < 0.12:
			continue
		var rel: Vector3 = h[1] - r.p
		var n := r.n if r.n.z < 0.0 else -r.n
		var along := rel.dot(n)
		var side := (rel - n * along).length()
		var reach: float = RUBBER + Phys.R * 0.5 + a.zone * (1.0 + 0.4 * (1.0 - r.conf))
		var c: float = (side / reach) ** 2 + (maxf(absf(along) - Phys.R, 0.0) / a.depth) ** 2
		var pick: float = c + 0.25 * (s / (a.early if s < 0.0 else a.timing)) ** 2 - 0.12 * clampf(-r.hit_v.z + 0.5 * absf(r.hit_v.y), 0.0, 3.0)
		if pick < best_pick:
			best_pick = pick
			best = {"c": c, "pick": pick, "s": s, "pose": r, "rel": rel, "h": h}
	return best


func _judge_now() -> void:
	if _hist.is_empty() or not _hist[-1][4] or _hist.size() % 2 == 1:
		return
	var b: Array = _hist[-1]
	if b[1].z < 0.95 or path.latest == null or now + latency - path.latest.t > maxf(0.22, latency + 0.14):
		_prev = {}
		return
	var m := _measure(b, -Assist.LEVELS[assist].early, 0.0, 6)
	if m.is_empty():
		return
	if not _prev.is_empty() and _prev.c <= 1.0 and m.c >= _prev.c and _good_contact(_prev):
		_touch_ball(_prev)
		return
	_prev = m


## Called every frame, works only when a new measured sample has come.
func _judge_late() -> void:
	var seen := path.measured_until()
	if seen <= _judged_seen:
		return
	# The first sample after a hole has a bad speed: the next one, a frame later, corrects it.
	if path.seen[-1].fresh and path.seen.size() > 1 and now - seen < 0.09:
		return
	_judged_seen = seen
	if _dead or _hist.is_empty():
		return
	var tau: float = Assist.LEVELS[assist].timing
	var best := {}
	var last := {}
	for i in range(0, _hist.size(), 3):
		var h: Array = _hist[i]
		if not h[4] or h[0] < now - late() - 0.05 or h[1].z < 0.95 or h[1].z > 2.5:
			continue
		var top := minf(tau, seen - latency - h[0])
		if top < -tau * 0.5:
			break
		var m := _measure(h, -Assist.LEVELS[assist].early, top, 7)
		if m.is_empty():
			continue
		last = m
		if best.is_empty() or m.c < best.c:
			best = m
	if best.is_empty():
		return
	if near.is_empty() or best.c < near.c:
		near = {"c": best.c, "rel": best.rel, "t": best.h[0], "swing": -best.pose.hit_v.z}
	if best != last and best.c <= 1.0 and _good_contact(best):
		stats.late_hits += 1
		_hit(best, false)


func _good_contact(m: Dictionary) -> bool:
	var r: RacketPath.Pose = m.pose
	var u: Vector3 = m.h[2] - r.hit_v / time_scale
	if phase == Phase.TOSS:
		return -r.hit_v.z / time_scale > SERVE_SWING
	return absf(u.dot(r.n)) > 0.3 * u.length() and u.z > 0.3  # not with the edge


## A comb is moved far more slowly than a real racket, so the brushing part of the stroke turns the ball more than the
## rubber alone would. Brushing is what the comb does up or down beyond the slight rise of an ordinary flat stroke;
## the tilt has no say in it, because the camera reads it badly. Less than BRUSH_MIN adds nothing.
static func brush(vr: Vector3) -> float:
	if vr.y < 0.0:
		return minf(vr.y + BRUSH_MIN, 0.0)
	return maxf(vr.y - maxf(-vr.z, 0.0) * tan(PlayerSpace.FLAT_RISE) - BRUSH_MIN, 0.0)


func _out_of(m: Dictionary) -> Array:
	var r: RacketPath.Pose = m.pose
	var h: Array = m.h
	var vr := r.hit_v / time_scale
	var raw := Phys.racket_hit(h[2], h[3], r.n, vr)
	var v: Vector3 = raw[0].limit_length(MAX_OUT)
	var w: Vector3 = (raw[1] + Vector3(-brush(vr) * BRUSH_SPIN, 0, 0)).limit_length(500.0)
	return [Assist.correct(h[1], v, w, Assist.LEVELS[assist], phase == Phase.TOSS or rally.serving), w, v]


## The touch is decided. On the screen the ball finishes its way to the rubber, and it leaves when the measured
## stroke is known.
func _touch_ball(m: Dictionary) -> void:
	_touch = {"m": m, "t": now, "last": now, "there": false}
	_pending = {}


func _on_rubber() -> void:
	var h: Array = _touch.m.h
	var r := racket()
	if r:
		var n := r.n if r.n.z < 0.0 else -r.n
		var side: Vector3 = ball.p - r.p
		side = (side - n * side.dot(n)).limit_length(RUBBER)
		var to := r.p + side + n * Phys.R
		ball.p = ball.p.move_toward(to, maxf(h[2].length() * time_scale, 1.0) * (now - _touch.last))
		if ball.p.distance_to(to) < 0.01:
			_feel()
	_touch.last = now
	if path.measured_until() < h[0] + latency and now - _touch.t < DWELL:
		return
	var a: Dictionary = Assist.LEVELS[assist]
	var best := _measure(h, -a.early, clampf(path.measured_until() - latency - h[0] + 0.03, 0.0, a.timing), 8)
	var m: Dictionary = _touch.m
	if not best.is_empty() and best.c <= 1.6 and _good_contact(best):
		m = best
	_feel()
	_touch = {}
	_hit(m, true)


## Sound and flash, once per touch.
func _feel() -> void:
	if not _touch.there:
		_touch.there = true
		event.emit("touch", {"pos": ball.p, "speed": _out_of(_touch.m)[0].length()})


func _hit(m: Dictionary, touched: bool) -> void:
	var h: Array = m.h
	var serve := phase == Phase.TOSS
	if not touched:
		_restore_rally(h[0])
	_pending = {}
	var out := _out_of(m)
	if serve:
		rally.start(1)
		_set_phase(Phase.LIVE)
	else:
		rally.hit(1)
	rally_len += 1
	stats.hits += 1
	var r: RacketPath.Pose = m.pose
	var facing := r.n if r.n.z < 0.0 else -r.n
	shot = {"serve": serve, "face": "front" if r.n.z < 0.0 else "back", "rel": m.rel, "landed": false,
		"late": not touched, "incoming": h[2], "w_in": h[3], "contact": h[1], "t": h[0], "zone": zone, "facing": facing,
		"swing": r.hit_v, "brush": brush(r.hit_v / time_scale), "own": r.own_n * (1.0 if r.own_n.z < 0.0 else -1.0), "sure": r.sure, "handle": r.h, "pose_dt": m.s, "wait": now - h[0], "jump": ball.p.distance_to(h[1]), "guess": r.guess,
		"speed": out[0].length(), "raw_speed": out[2].length(), "topspin": -out[1].x, "spin": out[1].length(),
		"out": out[0], "pull": rad_to_deg(out[2].angle_to(out[0]))}
	var was := shown_ball()
	ball = Phys.Ball.new(h[1], out[0], out[1])
	_shift = was - ball.p
	_glide = _glide_times() if touched else Vector2.ZERO
	_hist.clear()
	_log.clear()
	_prev = {}
	opp.react(ball)
	_timing_due = h[0] + latency + 0.2
	event.emit("player_hit", shot)


## The rubber has carried the drawn ball away from the point of contact. Taking that back at once drew the ball flying
## off to the wrong side, against the swing. So it is taken back evenly on the way: height and depth until the net or
## the first bounce, sideways until the ball lands. Only the picture; the real ball is not touched.
func _glide_times() -> Vector2:
	var b := ball.copy()
	var t := 0.0
	var first := 0.0
	while t < 2.2:
		var e := Phys.step(b, Phys.PREDICT_STEP)
		t += Phys.PREDICT_STEP
		if first == 0.0 and (e != Phys.NONE or b.p.z < 0.0):
			first = t
		if e == Phys.NET or e == Phys.FLOOR or (e == Phys.BOUNCE and b.p.z < 0.0):
			break
	return Vector2(t, first if first > 0.0 else t) / time_scale


func _fade_shift(dt: float) -> void:
	if _glide == Vector2.ZERO:
		_shift *= exp(-dt / 0.045)
		return
	_shift.x *= maxf(1.0 - dt / maxf(_glide.x, dt), 0.0)
	var k := maxf(1.0 - dt / maxf(_glide.y, dt), 0.0)
	_shift.y *= k
	_shift.z *= k
	_glide = (_glide - Vector2(dt, dt)).max(Vector2(0.0001, 0.0001))


func _restore_rally(t: float) -> void:
	for e in _log:
		if e[0] > t:
			rally.load_from(e[1])
			return


## Was the swing fastest before or after the contact? Positive: late.
func _timing() -> void:
	if shot.is_empty() or shot.has("timing"):
		return
	shot.timing = _swing_peak(shot.t, -0.3)


## When the comb moved forward fastest, s after the ball time t; 0 without a real stroke. The way back does not count.
func _swing_peak(t: float, from: float) -> float:
	var best := 1.0
	var at := 0.0
	var s := from
	while s <= 0.2 and t + latency + s <= path.measured_until():
		var r := path.at(t + latency + s)
		if r and -r.hit_v.z > best:
			best = -r.hit_v.z
			at = s
		s += 0.025
	return at
