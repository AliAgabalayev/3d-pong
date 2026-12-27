class_name Drills
## Practice drills. x is for a right-handed player and is mirrored for a left-handed one.
## feed: where the ball lands (x, z), flight time in ball time, spin, height it starts from (1.02 when not given):
## lower gives the same pace with a lower bounce.

const LIST := [
	{"id": "free", "name": "Free play", "hint": "Keep the ball in play", "x": 0.05, "z": 0.75, "flight": 0.51, "top": 40.0, "from": 0.92},
	{"id": "forehand", "name": "Forehand", "hint": "Hit with the red (front) side", "x": 0.17, "z": 0.78, "flight": 0.51, "top": 40.0, "from": 0.92},
	{"id": "backhand", "name": "Backhand", "hint": "Hit with the black (back) side", "x": -0.15, "z": 0.78, "flight": 0.51, "top": 40.0, "from": 0.92},
	{"id": "topspin", "name": "Topspin", "hint": "Go low first, then brush up", "x": 0.06, "z": 0.78, "flight": 0.64, "top": 0.0},
	{"id": "backspin", "name": "Backspin", "hint": "Open the face, then cut down", "x": 0.0, "z": 0.72, "flight": 0.52, "top": 10.0},
	{"id": "smash", "name": "Smash", "hint": "Hit the high ball hard", "x": 0.15, "z": 0.70, "flight": 0.80, "top": 0.0},
	{"id": "placement", "name": "Placement", "hint": "Hit the lit zone", "x": 0.10, "z": 0.78, "flight": 0.51, "top": 40.0, "from": 0.92},
]

const TOPSPIN_MIN := 55.0    # rad/s
const BACKSPIN_MIN := 50.0
const SMASH_MIN := 7.0       # m/s, his hardest recorded swings give about 6-8
const ZONE := Vector2(0.26, 0.42)  # half size of the target on the table


static func by_id(id: String) -> Dictionary:
	for d in LIST:
		if d.id == id:
			return d
	return LIST[0]


static func pick_zone(rng: RandomNumberGenerator) -> Vector2:
	var spots := [Vector2(-0.46, -0.85), Vector2(0.46, -0.85), Vector2(0.0, -0.85)]
	return spots[rng.randi() % spots.size()]


## "" when the drill was done, otherwise a short reason.
static func judge(id: String, shot: Dictionary) -> String:
	if not shot.get("landed", false):
		return "miss"
	match id:
		"forehand":
			return "" if shot.face == "front" else "That was the black side. Use the red one"
		"backhand":
			return "" if shot.face == "back" else "That was the red side. Use the black one"
		"topspin":
			return "" if shot.topspin >= TOPSPIN_MIN else "Not enough spin. Brush up more"
		"backspin":
			return "" if shot.topspin <= -BACKSPIN_MIN else "Not enough spin. Cut under the ball"
		"smash":
			return "" if shot.speed >= SMASH_MIN else "Too soft. Hit harder"
		"placement":
			var d: Vector2 = (Vector2(shot.land.x, shot.land.z) - shot.zone).abs()
			return "" if d.x <= ZONE.x + 0.02 and d.y <= ZONE.y + 0.02 else "It missed the zone"
	return ""
