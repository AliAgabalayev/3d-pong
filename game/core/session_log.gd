extends RefCounted
## Writes what happened while playing to history/<date-time>-session/log.jsonl, for finding problems later.
## Lines wait in memory and a worker thread writes them every two seconds, so the game never waits for the disk.
## No camera pictures. Stops at 20 MB, or when less than 3 GB is free.

const MAX_BYTES := 20 * 1000 * 1000
const MIN_FREE := 3 * 1000 * 1000 * 1000
const EVERY := 2.0
const COLUMNS := ["p", "game_t", "capture_t", "age_ms", "state", "conf", "normal_conf", "face", "pos", "vel", "normal", "handle", "ang_vel", "light", "hint", "arrival_t"]

var root := ""              # empty: no log
var dir := ""
var bytes := 0
var stopped := ""           # why no more is written
var _lines: PackedStringArray = []
var _t := 0.0
var _task := -1
var _photos := {}
var _photo_tasks: Array[int] = []


func begin(info: Dictionary) -> void:
	if root == "" or stopped != "":
		return
	if dir == "":
		var stamp := Time.get_datetime_string_from_system().replace("T", "-").replace(":", "")
		dir = root.path_join(stamp + "-session")
		if DirAccess.make_dir_recursive_absolute(dir) != OK:
			stopped = "folder"
			return
		_lines.append(JSON.stringify({"k": "columns", "p": COLUMNS}))
	event("start", info)


func packet(game_t: float, d: Dictionary, arrival_t: float) -> void:
	if dir == "" or stopped != "":
		return
	_lines.append(JSON.stringify(["p", snappedf(game_t, 0.001), snappedf(d.t, 0.0001), snappedf(d.age_ms, 0.1), d.state,
		snappedf(d.get("conf", 0.0), 0.01), snappedf(d.get("normal_conf", 1.0), 0.01), d.get("face", ""), _short(d.pos), _short(d.vel),
		_short(d.normal), _short(d.handle), _short(d.ang_vel), int(d.get("light", 0)), d.get("hint", ""), snappedf(arrival_t, 0.001)]))


func event(name: String, d: Dictionary) -> void:
	if dir == "" or stopped != "":
		return
	var o := {"k": name, "at": snappedf(Time.get_ticks_usec() / 1e6, 0.001)}
	for key in d:
		o[key] = _plain(d[key])
	_lines.append(JSON.stringify(o))


## One picture per name and session.
func photo(name: String, image: Image) -> void:
	if not wants(name):
		return
	_photos[name] = true
	var file := dir.path_join(name + ".jpg")
	_photo_tasks.append(WorkerThreadPool.add_task(_save.bind(image, file)))


static func _save(image: Image, file: String) -> void:
	if _free(file.get_base_dir()) >= MIN_FREE:
		image.save_jpg(file, 0.88)


func wants(name: String) -> bool:
	return dir != "" and stopped == "" and not _photos.has(name)


func tick(dt: float) -> void:
	_t += dt
	if _t < EVERY or _lines.is_empty() or dir == "":
		return
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	_t = 0.0
	var text := "\n".join(_lines) + "\n"
	_lines = []
	_task = WorkerThreadPool.add_task(_write.bind(text))


func finish() -> void:
	# Godot crashes at exit when a task was never waited for.
	for t in _photo_tasks:
		WorkerThreadPool.wait_for_task_completion(t)
	_photo_tasks.clear()
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if dir != "" and _lines.size():
		_write("\n".join(_lines) + "\n")
		_lines = []


func _write(text: String) -> void:
	if stopped != "":
		return
	var size := text.to_utf8_buffer().size()
	if bytes + size > MAX_BYTES:
		stopped = "size"
		return
	if _free(dir) < MIN_FREE:
		stopped = "disk"
		return
	var file := dir.path_join("log.jsonl")
	var f := FileAccess.open(file, FileAccess.READ_WRITE if FileAccess.file_exists(file) else FileAccess.WRITE)
	if f == null:
		stopped = "file"
		return
	f.seek_end()
	f.store_string(text)
	f.close()
	bytes += size


static func _free(where: String) -> int:
	var d := DirAccess.open(where)
	return d.get_space_left() if d else 0


static func _short(a: Array) -> Array:
	return [snappedf(a[0], 0.0001), snappedf(a[1], 0.0001), snappedf(a[2], 0.0001)]


static func _plain(x: Variant) -> Variant:
	match typeof(x):
		TYPE_FLOAT:
			return snappedf(x, 0.0001) if is_finite(x) else str(x)
		TYPE_VECTOR3:
			return _short([x.x, x.y, x.z])
		TYPE_VECTOR2:
			return [snappedf(x.x, 0.001), snappedf(x.y, 0.001)]
		TYPE_QUATERNION:
			return [snappedf(x.x, 0.0001), snappedf(x.y, 0.0001), snappedf(x.z, 0.0001), snappedf(x.w, 0.0001)]
		TYPE_DICTIONARY:
			var o := {}
			for k in x:
				o[k] = _plain(x[k])
			return o
		TYPE_INT, TYPE_BOOL, TYPE_STRING, TYPE_ARRAY:
			return x
	return str(x) if not x is Object else null
