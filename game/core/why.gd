class_name Why
## Explains in plain words what went wrong.

const Lang := preload("res://core/lang.gd")
const SPIN_SEEN := 8     # turns per second, less looks flat
const EARLY := 0.11   # s, a stroke whose fastest moment was this long before the ball


static func miss(near: Dictionary) -> String:
	if near.is_empty() or not near.has("rel"):
		return "The ball passed far from the racket"
	var r: Vector3 = near.rel
	var t: float = near.get("timing", 0.0)
	if t < -EARLY and Vector2(r.x, r.y).length() < 0.2:
		return "Too early: wait for the ball a little"
	var side := Vector2(r.x, r.y)
	if side.length() > 0.13:
		var cm := int(round(side.length() * 100.0 / 5.0)) * 5
		if absf(r.x) > absf(r.y):
			return Lang.t("The ball passed %d cm %s the racket") % [cm, Lang.t("to the right of" if r.x > 0 else "to the left of")]
		return Lang.t("The ball passed %d cm %s the racket") % [cm, Lang.t("above" if r.y > 0 else "below")]
	if absf(r.z) > 0.12:
		return "Too late" if r.z > 0 else "You didn't reach the ball: stretch forward"
	return "It hit the edge of the racket"


static func fault(shot: Dictionary, reason: String, net: bool) -> String:
	var tilt := rad_to_deg(asin(clampf(shot.facing.y, -1.0, 1.0)))
	var swing: float = -shot.swing.z
	if reason == "short" or reason == "net" or reason == "serve_short":
		if shot.get("timing", 0.0) < -EARLY:
			return "Too early: wait for the ball a little"
		if swing < 0.9:
			return "Too soft: swing forward faster"
		if tilt < -3.0:
			return "The racket faced down: open it a little"
		return "Into the net: swing upwards" if net else "The ball fell short: hit a little harder"
	if reason == "serve_long":
		return "A serve must bounce on your side first: aim a little lower"
	if absf(shot.out.x) > 0.28 * absf(shot.out.z):
		return "It went wide: keep the racket straight"
	if tilt > 14.0:
		return "Too long: the racket faced up too much"
	return "Too long: hit a little softer"


static func spin(shot: Dictionary) -> String:
	var r := int(round(absf(shot.topspin) / TAU))
	if r < SPIN_SEEN:
		return "Flat shot"
	var kind := "topspin" if shot.topspin > 0 else "backspin"
	return Lang.t("%s: %d turns/s") % [Lang.t("Strong") + " " + kind if r >= 25 else kind.capitalize(), r]


static func timing(shot: Dictionary) -> String:
	var t: float = shot.get("timing", 0.0)
	if absf(t) < 0.045:
		return "On time"
	# timing > 0: the comb was fastest after the ball had already met it
	return "A little late" if t > 0 else "A little early"
