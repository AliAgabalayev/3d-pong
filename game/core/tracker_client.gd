class_name TrackerClient
extends Node
## Receives comb packets and the camera preview. Capture times are turned into the clock of
## Time.get_ticks_usec(); the offset is the smallest one seen, so waiting in a queue does not count.

signal sample(d: Dictionary, t: float)   # t: capture time, s

const PORT := 47800

var _data := PacketPeerUDP.new()
var _picture := PacketPeerUDP.new()
var bound := false
var last := {}
var last_packet := -10.0   # local s
var last_tracked := -10.0
var preview: ImageTexture = null
var preview_t := -10.0
var fps := 0.0
var want_preview := true

var _offsets: Array[Vector2] = []  # local time, offset


static func clock() -> float:
	return Time.get_ticks_usec() / 1e6


func _ready() -> void:
	bound = _data.bind(PORT, "127.0.0.1") == OK
	_picture.bind(PORT + 1, "127.0.0.1", 1 << 20)
	if not bound:
		push_warning("UDP port %d is busy" % PORT)


func poll() -> void:
	var now := clock()
	while _data.get_available_packet_count() > 0:
		var d: Variant = JSON.parse_string(_data.get_packet().get_string_from_utf8())
		if d is Dictionary and _valid(d):
			_take(d, now)
	var jpeg := PackedByteArray()
	while _picture.get_available_packet_count() > 0:
		jpeg = _picture.get_packet()
	if want_preview and jpeg.size() > 100:
		var im := Image.new()
		if im.load_jpg_from_buffer(jpeg) == OK:
			if preview and Vector2i(preview.get_size()) == im.get_size() and preview.get_format() == im.get_format():
				preview.update(im)
			else:
				preview = ImageTexture.create_from_image(im)
			preview_t = now


static func _valid(d: Dictionary) -> bool:
	if d.get("v") != 1 or not d.has("t") or not d.has("age_ms") or not d.has("state"):
		return false
	for k in ["pos", "vel", "normal", "handle", "ang_vel"]:
		var a: Variant = d.get(k)
		if not a is Array or a.size() != 3:
			return false
		for x in a:
			if not (x is float or x is int) or not is_finite(x):
				return false
	return true


func _take(d: Dictionary, now: float) -> void:
	var off: float = now - (float(d.t) + float(d.age_ms) / 1000.0)
	if _offsets.size() and absf(off - _offsets[-1].y) > 0.5:
		_offsets.clear()
	_offsets.append(Vector2(now, off))
	while _offsets[0].x < now - 4.0:
		_offsets.pop_front()
	var best := INF
	for o in _offsets:
		best = minf(best, o.y)
	if now > last_packet:
		fps = lerpf(fps, 1.0 / maxf(now - last_packet, 0.001), 0.05)
	last_packet = now
	last = d
	if d.state == "tracked":
		last_tracked = now
	sample.emit(d, float(d.t) + best)


func alive() -> bool:
	return clock() - last_packet < 1.0


func lost_for() -> float:
	return clock() - last_tracked


static func vec(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])
