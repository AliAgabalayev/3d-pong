extends Node3D
## Puts the parts together: input -> Core -> arena, sound and UI.
## Options after "--": --mouse, --bot (scripted player, for tests), --start match|practice:<id>|menu,
## --shots <folder> --every <s> --for <s> (screenshots, then quit), --no-save,
## --log <folder> (where the session log goes), --no-log

const Lang := preload("res://core/lang.gd")
const SessionLog := preload("res://core/session_log.gd")

var core: Core
var cfg := Settings.new()
var client := TrackerClient.new()
var mouse_in := MouseInput.new()
var bot: Bot = null
var ui := UI.new()
var sfx: Node = null

var arena: Node3D
var me: Node3D
var rival: Node3D
var ball: Node3D
var cam := Camera3D.new()
var guide: MeshInstance3D
var target: MeshInstance3D

var use_mouse := false
var use_bot := false
var attract := true
var paused := true
var back_to := "menu"          # screen after calibration or settings
var resume_in := -1.0
var calib: Array = []          # [t, pos, normal]
var guide_t := 0.0             # core time at which the ball is at the ring
var guide_p := Vector3.INF
var guide_early := false        # an easy serve: the ring is clear from the start, so that he can choose the height in time
var _last := 0.0
var _racket_p := PlayerSpace.ANCHOR
var _racket_b := Basis.IDENTITY
var _kick := 0.0
var _eye := Vector3(0, 1.50, 2.42)
var _look := Vector3(0, 0.80, -0.35)
var _shots := ""
var _every := 1.0
var _for := 20.0
var _shot_n := 0
var _run := 0.0
var _frames := 0
var _worst: Array[float] = []
var _point := Vector2(960, 540)
var _setup_t := 0.0
var _bad_t := {}               # setup: how long each kind of trouble has lasted
var _offer_t := 0.0            # setup: time since "go on anyway" was offered
var _seen_since := -1.0        # mouse mode: since when a comb has been in the picture
var _mouse_moved := -100.0
var log_ := SessionLog.new()
var ears := AudioListener3D.new()
var fit: RefCounted = null     # latency measurement of this session, lives longer than one game
var _felt := false             # the sound of the next hit was already given
const GOALS := [3, 5, 8, 12, 16, 20, 30, 40, 60, 100]
var _goal := 3                 # free practice: length of the rally to reach next
var _asked := 0                # how often the latency offer was shown
var _offer_ms := -1
var _see_through := 0.0
var _racket_meshes: Array[GeometryInstance3D] = []


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var start := ""
	log_.root = ProjectSettings.globalize_path("res://").path_join("../history").simplify_path()
	for i in args.size():
		var next := args[i + 1] if i + 1 < args.size() else ""
		match args[i]:
			"--mouse": use_mouse = true
			"--bot": use_bot = true
			"--no-save": cfg.save_to_disk = false
			"--start": start = next
			"--log": log_.root = next
			"--no-log": log_.root = ""
			"--shots": _shots = next
			"--every": _every = float(next)
			"--for": _for = float(next)
	cfg.load_file()
	add_child(client)
	client.sample.connect(_on_sample)
	arena = load("res://arena/arena.tscn").instantiate()
	add_child(arena)
	me = load("res://arena/racket.tscn").instantiate()
	add_child(me)
	me.set_style("player")
	for m in me.find_children("*", "GeometryInstance3D", true, false):
		_racket_meshes.append(m)
	rival = load("res://arena/racket.tscn").instantiate()
	add_child(rival)
	rival.set_style("opponent")
	ball = load("res://arena/ball.tscn").instantiate()
	add_child(ball)
	if ResourceLoader.exists("res://audio/sfx.gd"):
		sfx = load("res://audio/sfx.gd").new()
		add_child(sfx)
	cam.fov = 58.0
	cam.near = 0.04
	add_child(cam)
	cam.current = true
	cam.add_child(ears)
	ears.make_current()
	guide = _ring_mesh()
	target = _zone_mesh()
	add_child(ui)
	ui.action.connect(_on_action)
	_apply()
	_sound("ambience_start", Vector3.ZERO, 1.0)
	_last = TrackerClient.clock()
	_begin_attract()
	if start.begins_with("match"):
		_play_match()
	elif start.begins_with("practice:"):
		_play_practice(start.get_slice(":", 1))
	elif start != "":
		_screen(start)
	elif use_mouse or use_bot:
		_screen("menu")
	else:
		_screen("setup")


# --- game -----------------------------------------------------------------------------------------

func _new_core() -> void:
	core = Core.new()
	core.event.connect(_on_event)
	if not attract:
		if fit == null:
			fit = core.fit
		core.fit = fit
	guide_p = Vector3.INF
	_apply()


func _apply() -> void:
	var d := cfg.data
	if core:
		var s := PlayerSpace.new()
		s.neutral = d.neutral
		s.fix = d.fix
		s.reach = d.reach
		s.lift = d.height / 100.0
		core.space = s
		core.assist = 1 if attract else d.assist
		core.time_scale = d.speed / 100.0
		core.latency = 0.0 if use_mouse or attract else d.latency / 1000.0
		core.hand = d.hand
	Lang.az = d.lang == "az"
	get_window().title = Lang.t("3D Pong")
	arena.set_quality(d.quality)
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(d.volume, 0.0001)))
	AudioServer.set_bus_mute(0, d.volume <= 0.0)


func _begin_attract() -> void:
	attract = true
	_new_core()
	bot = Bot.new()
	bot.skill = {"pos": 0.015, "time": 0.012, "angle": 3.0, "power": 0.1}
	bot.watch(core)
	core.set_level(1)
	core.start_practice("free")
	ui.hud.mode = ""


func _begin_game() -> void:
	attract = false
	bot = null
	_new_core()
	if use_bot:
		bot = Bot.new()
		bot.watch(core)
	paused = false
	resume_in = -1.0
	ui.close()
	ui.hud.prompt = ""
	ui.hud.message_t = 0.0
	ui.hud.shot_t = 0.0


func _play_match() -> void:
	_begin_game()
	core.set_level(cfg.data.level)
	core.start_match(1 if randf() < 0.5 else -1)
	_log_start("match")
	ui.hud.mode = "match"


func _play_practice(id: String) -> void:
	_begin_game()
	core.set_level(0)
	if id == "free":
		_goal = GOALS[0]
	core.start_practice(id)
	_log_start("practice:" + id)
	ui.hud.mode = "practice"
	var d := Drills.by_id(id)
	ui.hud.drill = d.name
	ui.hud.drill_hint = d.hint
	ui.hud.card_left = (cfg.data.hand > 0) != (id == "backhand")  # not where the ball comes


func _log_start(what: String) -> void:
	if use_mouse or use_bot:
		return
	var s := {"what": what, "version": 2, "refresh": DisplayServer.screen_get_refresh_rate(), "vsync": DisplayServer.window_get_vsync_mode()}
	for k in cfg.data:
		s[k] = cfg.data[k]
	log_.begin(s)



func _screen(id: String) -> void:
	var saved := ui.screen
	match id:
		"setup":
			calib.clear()
			_setup_t = 0.0
			_offer_t = 0.0
			_bad_t.clear()
			ui.show_screen("setup", "Get ready", [], [["mouse", "Use the mouse"]], 1, Rect2(120, 940, 460, 96))
			ui.ring = 0.0
		"menu":
			if not attract:
				_begin_attract()
			paused = false
			ui.show_screen("menu", "3D Pong", ["Point the comb at a button and hold it there for a second", "To pause a game, hide the comb for 3 seconds"] if not use_mouse else ["Mouse: move to aim, left button swings, right button turns the racket"],
				[["match", "Match", "First to 11"], ["practice", "Practice", "Learn the strokes"], ["settings", "Settings"], ["setup", "Calibrate"], ["quit", "Quit"]],
				1, Rect2(120, 370, 640, 650), "match" if use_mouse else "")
		"level":
			var items := []
			for i in 3:
				items.append(["level%d" % i, Opponent.NAMES[i], ["Slow balls, makes many mistakes", "Fast balls with spin", "Hits hard and into the corners"][i]])
			items.append(["menu", "Back"])
			ui.show_screen("level", "Opponent", ["Who do you want to play?"], items, 1, Rect2(120, 350, 760, 650), "level%d" % cfg.data.level if use_mouse else "")
		"practice":
			var items := []
			for d in Drills.LIST:
				items.append(["drill:" + d.id, d.name, d.hint])
			items.append(["menu", "Back"])
			ui.show_screen("practice", "Practice", ["Choose a stroke"], items, 2, Rect2(120, 340, 1680, 660))
		"settings":
			var items := []
			for k in Settings.ITEMS:
				items.append(["set:" + k, Settings.ITEMS[k][0], "", cfg.text(k)])
			items.append(["back", "Back"])
			ui.show_screen("settings", "Settings", [_settings_line()], items, 2, Rect2(120, 320, 1680, 720))
		"pause":
			paused = true
			ui.show_screen("pause", "Paused", [], [["resume", "Continue"], ["setup", "Calibrate"], ["settings", "Settings"], ["menu", "Menu"]], 1, Rect2(120, 300, 640, 620), "resume" if use_mouse else "")
		"quit":
			ui.show_screen("quit", "Quit the game?", [], [["menu", "No, stay"], ["quit_yes", "Yes, quit"]], 1, Rect2(120, 330, 640, 330), "menu" if use_mouse else "")
		"latency":
			paused = true
			ui.show_screen("latency", "Adjust to your timing?", [Lang.t("The delay is %d ms now. %d ms fits your last strokes better.") % [cfg.data.latency, _offer_ms], "With the change, more of your shots should land on the table."],
				[["lat_yes", Lang.t("Yes, use %d ms") % _offer_ms], ["lat_no", "No, keep it"]], 1, Rect2(120, 430, 760, 330), "lat_yes" if use_mouse else "")
		"lost":
			paused = true
			ui.cursor = Vector2(960, 540)
			_point = ui.cursor
			ui.show_screen("lost", "I can't see the comb", ["Show the comb to the camera and the game will continue"], [["settings", "Settings"], ["setup", "Calibrate"], ["menu", "Menu"]], 1, Rect2(120, 560, 640, 440))
		"over":
			var won := core.score.winner() > 0
			ui.show_screen("over", "You won!" if won else "Your opponent won this time",
				[Lang.t("Score %d : %d") % [core.score.player, core.score.opponent], Lang.t("Longest rally: %d hits") % core.stats.best_rally],
				[["match_again", "Play again"], ["level", "Change opponent"], ["menu", "Menu"]], 1, Rect2(120, 370, 640, 520), "match_again" if use_mouse else "")
	log_.event("screen", {"id": id})
	if id in ["settings", "setup"] and saved in ["menu", "pause", "lost"]:
		back_to = saved if saved != "lost" else "pause"


func _on_action(id: String) -> void:
	_sound("ui_select", cam.position, 0.6)
	if id.begins_with("set:"):
		var key := id.substr(4)
		cfg.cycle(key)
		log_.event("setting", {"key": key, "value": cfg.data[key]})
		_apply()
		var i := ui.ids.find(id)
		ui.tiles[i].value = cfg.text(key)
		if key == "lang":
			ui.lines.assign([_settings_line()])
	elif id.begins_with("drill:"):
		_play_practice(id.substr(6))
	elif id.begins_with("level") and id != "level":
		cfg.data.level = int(id.substr(5))
		cfg.save_file()
		_play_match()
	else:
		match id:
			"match": _screen("level")
			"match_again": _play_match()
			"resume": _resume()
			"back": _screen(back_to)
			"quit_yes": _quit()
			"lat_yes":
				cfg.data.latency = _offer_ms
				cfg.save_file()
				_apply()
				log_.event("setting", {"key": "latency", "value": _offer_ms, "from": "offer"})
				fit.strokes.clear()
				_resume()
			"lat_no":
				_asked = 99
				log_.event("latency_refused", {})
				_resume()
			"mouse":
				use_mouse = true
				_apply()
				_screen(back_to)
			_: _screen(id)


func _resume() -> void:
	ui.close()
	resume_in = 1.2
	log_.event("resume", {})
	ui.hud.say("Get ready!", "", UI.INK, 1.2)


func _settings_line() -> String:
	var tip := _latency_tip()
	return tip if tip != "" else "Hold the pointer on an item to change it"


## A steady timing error over many shots means that the latency setting is wrong.
func _latency_tip() -> String:
	if fit == null or use_mouse:
		return ""
	var ms: int = fit.offer(cfg.data.latency, Settings.ITEMS.latency[1])
	return Lang.t("The delay that fits your strokes: %d ms") % ms if ms >= 0 else ""


## Between two balls of the practice: offer the latency that fits his swings, if it is clearly another one.
func _offer_latency() -> void:
	if use_mouse or use_bot or attract or paused or _asked >= 3 or core.mode != "practice" or ui.screen != "":
		return
	if core.phase != Core.Phase.AFTER or core.phase_t < 0.3 or client.lost_for() > 0.3:
		return
	_offer_ms = fit.offer(cfg.data.latency, Settings.ITEMS.latency[1])
	if _offer_ms >= 0:
		_asked += 1
		log_.event("latency_offer", fit.result())
		_screen("latency")


func _quit() -> void:
	log_.finish()
	get_tree().quit()


func _exit_tree() -> void:
	log_.finish()


func _photo(name_: String) -> void:
	if use_mouse or use_bot or not log_.wants(name_):
		return
	await RenderingServer.frame_post_draw
	log_.photo(name_, get_viewport().get_texture().get_image())


# --- events of the game ---------------------------------------------------------------------------

func _on_event(e: String, d: Dictionary) -> void:
	if not attract:
		if e == "opponent_hit":
			log_.event(e, {"t": core.now, "p": core.ball.p, "v": core.ball.v, "w": core.ball.w})
		else:
			var o := d.duplicate()
			o["t"] = core.now if not d.has("t") else d.t
			if e == "point":
				o["score"] = [core.score.player, core.score.opponent]
			log_.event(e, o)
		if e == "landed":
			_photo("first-landed-hit")
		elif core.rally_len == 5 and e in ["player_hit", "opponent_hit"]:
			_photo("first-rally-of-5")
	match e:
		"touch":
			_felt = true
			_feel(d.pos, d.speed)
		"player_hit":
			if not _felt:  # found late, there was no touch before it
				_feel(d.contact, d.speed)
			_felt = false
			guide_p = Vector3.INF
			if core.rally_len >= 4:
				arena.react("rally", minf(core.rally_len / 12.0, 1.0))
			if not attract:
				ui.hud.show_shot(d)
		"opponent_hit":
			rival.flash(0.6)
			arena.react("hit", 0.4)
			_sound("racket", d.pos, clampf(d.speed / 9.0, 0.2, 1.0))
			_predict()
		"bounce":
			arena.bounce_at(core.shown_ball())  # under the ball he sees
			arena.react("bounce", clampf(d.speed / 7.0, 0.2, 1.0))
			_sound("table", d.pos, clampf(d.speed / 7.0, 0.2, 1.0))
		"net":
			if core.phase == Core.Phase.LIVE:
				arena.net_at(core.shown_ball().x)
				arena.react("net", clampf(d.speed / 6.0, 0.2, 1.0))
			_sound("net", d.pos, clampf(d.speed / 6.0, 0.2, 1.0))
		"floor":
			_sound("floor", d.pos, clampf(d.speed / 6.0, 0.1, 1.0))
		"point":
			guide_p = Vector3.INF
			if not attract:
				_on_point(d)
		"shot":
			if attract:
				return
			ui.hud.show_shot(d)
			if d.good:
				arena.react("point_won", 0.4)
				ui.hud.say(["Great!", "That's it!", "Beautiful!"][randi() % 3], Why.spin(d) if core.drill in ["topspin", "backspin"] else "", UI.GOOD, 1.1)
			elif d.verdict == "miss":
				ui.hud.say("Missed", Why.fault(d, d.fail, core.rally.cord), UI.INK, 1.4)
			else:
				ui.hud.say("It landed, but...", d.verdict, UI.ACCENT, 1.4)
		"match_over":
			_sound("point_won" if d.winner > 0 else "point_lost", Vector3.ZERO, 1.0)
			_screen("over")


func _feel(pos: Vector3, speed: float) -> void:
	var k := clampf(speed / 9.0, 0.25, 1.3)
	me.flash(k)
	arena.react("hit", k)
	_kick = 0.010 * k
	_sound("smash" if speed > 8.0 else "racket", pos, k)


func _on_point(d: Dictionary) -> void:
	var hud := ui.hud
	if d.get("winner", 0) == 0 or d.reason == "unseen":
		hud.scored(0)
	if d.reason == "unseen":
		hud.say("Replay the point" if core.mode == "match" else "This ball doesn't count", "The comb was out of sight when the ball came", UI.ACCENT, 1.9)
		return
	if core.mode == "practice":
		if core.drill == "free" and d.rally >= _goal:
			var next: Array = GOALS.filter(func(g): return g > d.rally)
			_goal = next[0] if next.size() else d.rally + 20
			arena.react("point_won", 0.6)
			_sound("point_won", Vector3.ZERO, 0.5)
			hud.say(Lang.t("%d hits! Goal reached") % d.rally, Lang.t("Next goal: %d") % _goal, UI.GOOD, 1.4)
			return
		if d.get("rival_fault", false):
			hud.say("Well done!", "Your opponent made a mistake", UI.GOOD, 1.5)
		elif d.get("miss", false):
			hud.say("You missed it", Why.miss(d.near), UI.INK, 1.4)
		return
	if d.winner == 0:
		hud.say("Serve again", "The ball touched the net", UI.INK, 1.7)
		return
	hud.scored(d.winner)
	var gp := core.score.game_point()
	if d.winner > 0:
		arena.react("point_won", 1.0)
		_sound("point_won", Vector3.ZERO, 0.7)
		hud.say("Your point!", Lang.t("A rally of %d hits!") % d.rally if d.rally >= 8 else "", UI.GOOD, 1.7)
	else:
		arena.react("point_lost", 1.0)
		_sound("point_lost", Vector3.ZERO, 0.6)
		var why := ""
		if core.rally.hitter > 0 and not core.shot.is_empty():
			why = Why.fault(core.shot, d.reason, core.rally.cord)
		else:
			why = Why.miss(d.near)
		hud.say("Opponent's point", why, UI.INK, 1.9)
	if gp != 0 and core.score.winner() == 0:
		hud.detail = Lang.t("Game point!") if hud.detail == "" else hud.detail


## Where and when the ball will come to the racket.
func _predict() -> void:
	guide_p = Vector3.INF
	var b := core.ball.copy()
	var t := 0.0
	var landed := false
	while t < 2.5:
		var e := Phys.step(b, Phys.PREDICT_STEP)
		t += Phys.PREDICT_STEP
		if e == Phys.NET or e == Phys.FLOOR:
			return
		if e == Phys.BOUNCE and b.p.z > 0.0:
			if landed:
				return
			landed = true
		if landed and b.p.z > PlayerSpace.ANCHOR.z - 0.07:
			guide_p = b.p
			guide_early = core.rally.serving and core.opp.level.get("serve_high", 0.0) > 0.0
			guide_t = core.now + t / core.time_scale
			return


func _sound(event: String, pos: Vector3, strength: float) -> void:
	if sfx and (not attract or event.begins_with("ui") or event.begins_with("amb")):
		sfx.play(event, pos, strength)


# --- input ----------------------------------------------------------------------------------------

func _on_sample(d: Dictionary, t: float) -> void:
	var pos := TrackerClient.vec(d.pos)
	var normal := TrackerClient.vec(d.normal)
	if ui.screen == "setup":
		if d.state == "tracked":
			calib.append([t, pos, normal, d.get("hint", "ok") in GOOD_HINTS])
	elif ui.screen != "" and d.state != "lost":
		var o: Vector3 = pos - (cfg.data.neutral as Vector3)
		_point = Vector2(960, 540) + Vector2(o.x / 0.24 * 900.0, -o.y / 0.15 * 480.0)
	if d.state == "lost" and not (use_mouse or use_bot or attract or paused):
		log_.packet(core.now, d, core.now)
	if use_mouse or use_bot or attract or d.state == "lost":
		return
	var age := TrackerClient.clock() - t
	var at := core.now + (TrackerClient.clock() - _last) - age
	if paused:
		core.forget_path()  # the game clock stands still, old samples would pile up on one moment
	elif ui.screen == "":
		log_.packet(at, d, at + age)
	core.feed(at, pos, TrackerClient.vec(d.vel), normal,
		TrackerClient.vec(d.handle), TrackerClient.vec(d.ang_vel), d.conf, d.state == "tracked", float(d.get("normal_conf", 1.0)))


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if ui.screen != "" and ui.key(event):
			_sound("ui_move", cam.position, 0.4)
			return
		match event.keycode:
			KEY_ESCAPE, KEY_P:
				match ui.screen:
					"": _screen("pause")
					"pause": _resume()
					"menu": pass
					"settings", "setup": _screen(back_to)
					"latency": _on_action("lat_no")
					"quit": _screen("menu")
					"over", "level", "practice", "lost": _screen("menu")
			KEY_C:
				if not use_mouse and ui.screen != "setup":
					if ui.screen == "":
						_screen("pause")
					_screen("setup")
			KEY_M:
				use_mouse = not use_mouse
				_apply()
				if ui.screen == "setup":
					_screen(back_to)
			KEY_F11:
				var w := get_window()
				w.mode = Window.MODE_WINDOWED if w.mode == Window.MODE_FULLSCREEN else Window.MODE_FULLSCREEN
	elif event is InputEventMouseMotion:
		if event.relative.length() > 2.0:
			_mouse_moved = TrackerClient.clock()
		if ui.screen != "":
			ui.mouse(event.position, false)
	elif event is InputEventMouseButton and event.pressed:
		if ui.screen != "":
			if event.button_index == MOUSE_BUTTON_LEFT:
				ui.mouse(event.position, true)
		elif use_mouse:
			if event.button_index == MOUSE_BUTTON_LEFT:
				mouse_in.click()
			elif event.button_index == MOUSE_BUTTON_RIGHT:
				mouse_in.back = not mouse_in.back


const HINTS := {
	"dark": "Too dark: point a lamp at the comb",
	"too_close": "Take a step back",
	"too_far": "Come a little closer",
	"edge": "Move the comb to the middle of the picture",
	"camera_error": "The camera won't open: close any other program that uses it",
	"no_marker": "Show the comb to the camera",
}
const GOOD_HINTS := ["ok", "dark", "no_marker"]
## What exactly is wrong when the calibration does not come to an end.
const TROUBLE := {
	"too_close": "The comb is too close: %.1f m",
	"too_far": "The comb is too far away: %.1f m",
	"edge": "The comb is at the edge of the picture",
	"moving": "Your hand is moving",
	"blinking": "The comb keeps disappearing: too little light",
}
const STILL := 0.05            # m, movement that counts as still
const STILL_LOOSE := 0.15      # m, after "go on anyway" was offered
const OFFER_AFTER := 12.0      # s of the same trouble until "go on anyway" is offered


func _setup(dt: float) -> void:
	ui.preview = client.preview if TrackerClient.clock() - client.preview_t < 2.0 else null
	var now := TrackerClient.clock()
	if not client.alive():
		calib.clear()
		ui.ring = 0.0
		ui.offer = false
		_offer_t = 0.0
		ui.preview_ok = false
		ui.light = ""
		_setup_t += dt
		ui.lines.assign(["Opening the camera..." if _setup_t < 9.0 else "The camera did not open: close any other program that uses it",
			"Press M to play with the mouse"] if client.bound else ["The game is already open.", "Close the other window, then start again"])
		return
	_setup_t += dt
	var d := client.last
	var far := Vector3(d.pos[0], d.pos[1], d.pos[2]).length()
	ui.light = Lang.t("Distance %.1f m     Light %d%%") % [far, int(clampf(float(d.get("light", 0)) / 2.2, 0, 100))]
	var seen := client.lost_for() < 0.25
	ui.preview_ok = seen
	var hint: String = d.get("hint", "ok")
	while calib.size() and calib[0][0] < now - 3.6:
		calib.pop_front()
	var trouble := ""
	if hint in ["too_close", "too_far", "edge"]:
		trouble = hint
	elif seen:
		trouble = "blinking" if calib.size() < 30 and _setup_t > 4.0 else "moving"
	# Time counts only for the trouble he has now: walking back from the laptop must not use it up.
	for k in TROUBLE:
		_bad_t[k] = maxf(_bad_t.get(k, 0.0) + (dt if k == trouble and client.lost_for() < 1.0 else -dt * 0.4), 0.0)
	if trouble != "" and _bad_t[trouble] > OFFER_AFTER and not ui.offer:
		ui.offer = true
		_offer_t = 0.0
	if ui.offer:
		_offer_t += dt
		if client.lost_for() > 2.0:
			ui.offer = false
	if ui.offer:
		var text: String = TROUBLE.get(trouble if trouble != "" else "moving")
		ui.lines.assign([Lang.t(text) % far if "%" in text else text, "Fix it, or hold still for 3 seconds to go on anyway"])
	elif HINTS.has(hint) and not (seen and hint == "no_marker"):
		ui.lines.assign([HINTS[hint], "Stand 1 to 1.4 m from the camera"])
	else:
		ui.lines.assign(["Hold the comb in the middle, in front of your chest,", "and keep it still for two seconds"])
	# In a good place two still seconds are enough. In a bad one nothing happens until he was told and holds on purpose.
	var good := _still_for(STILL, true) if seen else 0.0
	var anyway := minf(_still_for(STILL_LOOSE, false), _offer_t - 1.0) if seen and ui.offer else 0.0
	ui.ring = move_toward(ui.ring, clampf(maxf(good / 1.9, anyway / 3.0), 0.0, 1.0), dt * 3.0)
	if ui.ring >= 0.999 and (good >= 1.9 or anyway >= 3.0):
		log_.event("calibrated", {"trouble": "" if good >= 1.9 else trouble})
		_calibrate(1.9 if good >= 1.9 else 3.0)


## How long the comb has been seen without moving more than the limit, up to now.
func _still_for(limit: float, good_place: bool) -> float:
	if calib.size() < 6:
		return 0.0
	var lo := Vector2(INF, INF)
	var hi := -lo
	var prev: float = calib[-1][0]
	for i in range(calib.size() - 1, -1, -1):
		var p: Vector3 = calib[i][1]
		lo = lo.min(Vector2(p.x, p.y))
		hi = hi.max(Vector2(p.x, p.y))
		if (hi - lo).length() > limit or prev - calib[i][0] > (0.35 if good_place else 0.6) or (good_place and not calib[i][3]):
			break
		prev = calib[i][0]
	return calib[-1][0] - prev


func _calibrate(span: float) -> void:
	var xs: Array[float] = []
	var ys: Array[float] = []
	var zs: Array[float] = []
	var n := Vector3.ZERO
	calib = calib.filter(func(c): return c[0] >= calib[-1][0] - span - 0.05)
	for c in calib:
		xs.append(c[1].x)
		ys.append(c[1].y)
		zs.append(c[1].z)
		n += c[2] if c[2].z < 0.0 else -c[2]
	xs.sort()
	ys.sort()
	zs.sort()
	var m := calib.size() / 2
	var s := PlayerSpace.new()
	s.calibrate(Vector3(xs[m], ys[m], zs[m]), n.normalized())
	cfg.data.neutral = s.neutral
	cfg.data.fix = s.fix
	cfg.data.calibrated = true
	cfg.save_file()
	use_mouse = false  # who calibrates wants to play with the comb
	_apply()
	_sound("ui_select", cam.position, 1.0)
	_screen(back_to)


# --- every frame ----------------------------------------------------------------------------------

func _process(_delta: float) -> void:
	var t := TrackerClient.clock()
	var was := _last
	var dt := clampf(t - _last, 0.0, 0.1)
	client.want_preview = ui.screen == "setup"
	client.poll()
	_last = t
	if ui.screen == "setup":
		_setup(dt)
	ui.cursor_on = not use_mouse and ui.screen != "setup" and client.lost_for() < 0.5 and client.alive()
	ui.cursor = ui.cursor.lerp(_point.clamp(Vector2(20, 20), Vector2(1900, 1060)), 1.0 - exp(-dt / 0.07))
	_watch_tracking(dt)
	_offer_latency()
	log_.tick(dt)
	if t - was > 0.05 and ui.screen == "" and not paused:
		log_.event("slow_frame", {"t": core.now, "ms": (t - was) * 1000.0})
	if resume_in > 0.0:
		resume_in -= dt
		if resume_in <= 0.0:
			paused = false
	if not paused:
		if bot:
			bot.update(core)
		elif use_mouse:
			var s := get_viewport().get_visible_rect().size
			var m := get_viewport().get_mouse_position() / s * 2.0 - Vector2.ONE
			mouse_in.update(core, Vector2(m.x, -m.y), dt)
		core.advance(dt)
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN if ui.screen == "" or not use_mouse else Input.MOUSE_MODE_VISIBLE
	_show(dt)
	_hud()
	ui.tick(dt)
	_capture(dt)


func _watch_tracking(_dt: float) -> void:
	_back_to_comb()
	if use_mouse or use_bot or attract:
		return
	if ui.screen == "" and client.lost_for() > 3.0:
		_screen("lost")
	elif ui.screen == "lost" and client.alive() and client.lost_for() < 0.1:
		var pointing := false
		for tile in ui.tiles:
			pointing = pointing or tile.on
		if ui.arm < -1.0 and not pointing:
			_resume()
	elif ui.screen == "lost" and client.lost_for() > 0.5:  # a short blink must not start the waiting again
		ui.arm = 0.4
		var h: String = client.last.get("hint", "no_marker")
		if not client.alive():
			ui.lines.assign(["The camera stopped, opening it again...", "The game will continue by itself"])
			return
		if HINTS.has(h):
			ui.lines.assign([HINTS[h], "The game will continue by itself"])


## Mouse mode chosen by accident must not lock the comb out: a comb held in the picture takes over in the menus.
func _back_to_comb() -> void:
	var t := TrackerClient.clock()
	if not use_mouse or not client.alive() or client.lost_for() > 0.3 or ui.screen in ["", "setup"] or t - _mouse_moved < 6.0:
		_seen_since = -1.0
		return
	if _seen_since < 0.0:
		_seen_since = t
	elif t - _seen_since > 2.0:
		_seen_since = -1.0
		use_mouse = false
		_apply()
		ui.focus = -1
		_screen(ui.screen if cfg.data.calibrated else "setup")


## The racket turns to glass when it covers the ball, or the place where the ball is about to come.
func _glass(dt: float) -> void:
	var want := 0.0
	if ball.visible and me.visible and not attract:
		var b := ball.global_position
		var from := cam.global_position
		if not cam.is_position_behind(b) and from.distance_to(b) > from.distance_to(_racket_p) + 0.02:
			var gap := cam.unproject_position(b).distance_to(cam.unproject_position(_racket_p))
			var size := cam.unproject_position(_racket_p).distance_to(cam.unproject_position(_racket_p + cam.global_basis.x * 0.085))
			want = 1.0 - smoothstep(1.0, 1.7, gap / maxf(size, 1.0))
	_see_through = lerpf(_see_through, want, 1.0 - exp(-dt / (0.04 if want > _see_through else 0.12)))
	for m in _racket_meshes:
		m.transparency = 0.0 if _see_through < 0.02 else 0.72 * _see_through


func _show(dt: float) -> void:
	var r := core.racket()
	if r:
		var up := -r.h
		var b := Basis(up.cross(r.n).normalized(), up, r.n).orthonormalized()
		# The path is already predicted; this only hides the small jump when a new sample corrects it.
		var k := 1.0 - exp(-dt / 0.018)
		_racket_p = _racket_p.lerp(r.p, k)
		# A jump of the reported tilt is not a movement: it is turned in over about 80 ms.
		var turn := 1.0 - exp(-dt / 0.040) if core.tilt_jumped() else k
		_racket_b = Basis(_racket_b.get_rotation_quaternion().slerp(b.get_rotation_quaternion(), turn))
	me.visible = r != null
	me.global_transform = Transform3D(_racket_b, _racket_p)
	var n := core.opp.n
	var side := Vector3.UP.cross(n).normalized()
	rival.global_transform = Transform3D(rival.stroke_basis(Basis(side, n.cross(side), n), core.opp, core.time_scale), core.opp.p)
	var was := ball.visible
	ball.visible = core.ball_visible
	ball.global_position = core.shown_ball()
	if ball.visible and not was:
		ball.teleport()
	ball.set_motion(core.ball.v, core.ball.w)
	_glass(dt)
	_show_guide()
	target.visible = not attract and core.mode == "practice" and core.drill == "placement"
	target.position = Vector3(core.zone.x, Phys.TABLE_Y + 0.004, core.zone.y)
	# Camera: the player's eye, following the racket a little for depth. In menus it circles slowly.
	_kick = move_toward(_kick, 0.0, dt * 0.09)
	var eye := _eye + Vector3(clampf(_racket_p.x, -0.8, 0.8) * 0.14, _kick, 0)
	var look := _look + Vector3(_racket_p.x * 0.05, 0, 0)
	if attract:
		var a := _run * 0.05
		eye = Vector3(1.9 * sin(a) + 0.5, 1.75 + 0.15 * sin(a * 1.7), 2.6 + 0.3 * cos(a))
		look = Vector3(-0.45, 0.85, 0.0)
	cam.position = cam.position.lerp(eye, 1.0 - exp(-dt / 0.12)) if _frames > 2 else eye
	cam.look_at(look)
	ui.hud.protect_ball(cam, ball)


func _show_guide() -> void:
	var left := guide_t - core.now
	guide.visible = guide_p.is_finite() and not attract and cfg.data.guide and left > -0.08
	if guide.visible:
		guide.position = guide_p
		var k := clampf(left / 0.9, 0.0, 1.0)
		var s := lerpf(0.085, 0.24, k)
		guide.scale = Vector3(s, s, s)
		var m := guide.material_override as StandardMaterial3D
		m.albedo_color = Color(UI.ACCENT, clampf(1.15 - k, 0.5 if guide_early else 0.0, 1.0) * 0.75)


func _ring_mesh() -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var t := TorusMesh.new()
	t.inner_radius = 0.965
	t.outer_radius = 1.0
	t.rings = 64
	t.ring_segments = 6
	m.mesh = t
	m.rotation.x = PI / 2
	m.material_override = _flat(UI.ACCENT)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.visible = false
	add_child(m)
	return m


func _zone_mesh() -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var p := PlaneMesh.new()
	p.size = Drills.ZONE * 2.0
	m.mesh = p
	m.material_override = _flat(Color(UI.ACCENT, 0.38))
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.visible = false
	add_child(m)
	return m


func _flat(c: Color) -> StandardMaterial3D:
	var s := StandardMaterial3D.new()
	s.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	s.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	s.albedo_color = c
	return s


func _hud() -> void:
	var h := ui.hud
	h.me = core.score.player
	h.rival = core.score.opponent
	h.server = core.server()
	# Keep the winning rally count off until the next ball, even as the card fades.
	if core.phase == Core.Phase.LIVE or core.phase == Core.Phase.HOLD:
		h.scorer = 0
	h.serve_pulse = 0.0
	if core.phase == Core.Phase.READY and core.mode == "match" and h.scorer != 0:
		h.serve_pulse = smoothstep(-0.25, -0.08, core.phase_t) * (1.0 - smoothstep(-0.08, 0.0, core.phase_t))
	h.rally = core.rally_len
	h.streak = core.streak
	h.goods = core.stats.good
	h.balls = core.stats.balls
	if attract:
		return
	h.prompt = ""
	if core.drill == "free" and core.mode == "practice":
		h.streak = core.rally_len
		h.goods = core.stats.best_rally
		h.balls = -1
		h.goal = _goal
	if core.phase == Core.Phase.HOLD:
		h.prompt = "Your serve: hold the comb still"
		h.prompt_ring = core.hold
	elif core.phase == Core.Phase.TOSS:
		h.prompt = "Hit!"
		h.prompt_ring = 0.0
	if not (use_mouse or use_bot) and client.lost_for() > 0.7 and ui.screen == "":
		h.prompt = "Comb not visible"
		h.prompt_ring = 0.0
	if use_mouse or use_bot:
		h.track = 2
		h.fps_text = ""
	else:
		h.track = 2 if client.lost_for() < 0.1 else 1 if client.lost_for() < 0.3 else 0
		h.fps_text = "" if client.fps > 24.0 or not client.alive() else Lang.t("   camera %d fps") % int(client.fps)


func _capture(dt: float) -> void:
	_run += dt
	_frames += 1
	if _shots == "":
		return
	if _frames > 60:
		_worst.append(dt * 1000.0)
	if _run >= _shot_n * _every + 0.5:
		_shot_n += 1
		get_viewport().get_texture().get_image().save_jpg("%s/%03d.jpg" % [_shots, _shot_n], 0.85)
	if _run > _for:
		_worst.sort()
		print("GPU %s, %d frames, mean %.1f fps, frame p50 %.1f p95 %.1f p99 %.1f ms" % [RenderingServer.get_video_adapter_name(),
			_frames, _frames / _run, _worst[_worst.size() / 2], _worst[_worst.size() * 95 / 100], _worst[_worst.size() * 99 / 100]])
		print("stats ", core.stats, " score ", core.score.player, ":", core.score.opponent, " tracker fps %.0f" % client.fps)
		_quit()
