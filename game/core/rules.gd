class_name Rules
## Referee for one rally, and the score. side: +1 player (z > 0), -1 opponent.

class Rally:
	var server := 1
	var serving := true      # the serve has not yet landed on the other side
	var hitter := 1
	var since_hit: Array[int] = []   # sides of the bounces since the last hit
	var cord := false
	var hits := 0

	func start(who: int) -> void:
		server = who
		serving = true
		hitter = who
		since_hit = []
		cord = false
		hits = 0

	## In practice the ball machine does not serve: the ball flies straight to the player.
	func start_feed() -> void:
		start(-1)
		serving = false

	func hit(who: int) -> void:
		hitter = who
		since_hit = []
		hits += 1
		serving = false
		cord = false

	func net() -> void:
		cord = true

	func may_hit(who: int) -> bool:
		return hitter != who and since_hit.size() >= 1 and since_hit[-1] == who

	## Returns {} while the rally goes on, otherwise {"winner": side or 0, "reason": text id}.
	func bounce(side: int) -> Dictionary:
		since_hit.append(side)
		var n := since_hit.size()
		if serving:
			if n == 1:
				return {} if side == hitter else _lost(hitter, "serve_long")
			if n == 2:
				if side == hitter:
					return _lost(hitter, "serve_short")
				serving = false
				if cord:
					return {"winner": 0, "reason": "let"}
				since_hit = [side]
				return {}
		if n == 1:
			return {} if side == -hitter else _lost(hitter, "short")
		return {"winner": hitter, "reason": "double"}

	## The ball hit the floor or left the playing space.
	func out() -> Dictionary:
		if not serving and since_hit.size() >= 1 and since_hit[-1] == -hitter:
			return {"winner": hitter, "reason": "passed"}
		return _lost(hitter, "net" if cord else "long")

	func _lost(who: int, why: String) -> Dictionary:
		return {"winner": -who, "reason": why}

	func save() -> Array:
		return [server, serving, hitter, since_hit.duplicate(), cord, hits]

	func load_from(a: Array) -> void:
		server = a[0]
		serving = a[1]
		hitter = a[2]
		since_hit.assign(a[3])
		cord = a[4]
		hits = a[5]


class Score:
	var player := 0
	var opponent := 0
	var first_server := 1

	func add(side: int) -> void:
		if side > 0:
			player += 1
		elif side < 0:
			opponent += 1

	func server() -> int:
		var n := player + opponent
		var turn := n / 2 if n < 20 else 10 + (n - 20)
		return first_server if turn % 2 == 0 else -first_server

	func winner() -> int:
		if maxi(player, opponent) >= 11 and absi(player - opponent) >= 2:
			return 1 if player > opponent else -1
		return 0

	func game_point() -> int:
		for s in [1, -1]:
			var a := player if s > 0 else opponent
			var b := opponent if s > 0 else player
			if a >= 10 and a - b >= 1:
				return s
		return 0
