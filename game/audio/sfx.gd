class_name Sfx
extends Node

## Spatial and non-spatial table tennis audio manager.
## Loads 16-bit PCM WAVs directly (no editor .import dependency)
## with variation pooling, anti-repeat selection, and strength-dependent dynamics.
##
## API:
##   play(event: String, position: Vector3 = Vector3.ZERO, strength: float = 1.0)
## Events:
##   "racket", "smash", "table", "net", "floor",
##   "point_won", "point_lost", "ui_move", "ui_select", "ambience_start"

const POOL_3D_SIZE := 14
const POOL_2D_SIZE := 6
const WAV_DIR := "res://audio/wav/"

var _streams: Dictionary = {}  # event_name -> Array[AudioStreamWAV]
var _last_variant: Dictionary = {}  # event_name -> int
var _pool_3d: Array[AudioStreamPlayer3D] = []
var _pool_2d: Array[AudioStreamPlayer] = []
var _pool_3d_idx: int = 0
var _pool_2d_idx: int = 0
var _ambience_player: AudioStreamPlayer
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	_load_all_streams()
	_build_pools()


func play(event: String, position: Vector3 = Vector3.ZERO, strength: float = 1.0) -> void:
	var s := clampf(strength, 0.05, 1.5)

	if event == "ambience_start":
		_start_ambience(s)
		return

	if not _streams.has(event):
		return
	var bank: Array = _streams[event]
	if bank.is_empty():
		return

	var stream: AudioStreamWAV = _pick_variant(event, bank, s)

	match event:
		"racket":
			# Subtle strength-mapped pitch & loudness; harder hits sound slightly crisper/higher
			var vol_db := linear_to_db(clampf(0.24 + 0.72 * pow(s, 0.85), 0.10, 1.15))
			var pitch := lerpf(0.93, 1.06, clampf(s, 0.0, 1.2) / 1.2) + _rng.randf_range(-0.025, 0.025)
			_play_3d(stream, position, vol_db, pitch, 2.25, 21.0)
		"smash":
			var vol_db := linear_to_db(clampf(0.55 + 0.55 * s, 0.35, 1.35))
			var pitch := lerpf(0.96, 1.05, clampf(s, 0.0, 1.3) / 1.3) + _rng.randf_range(-0.02, 0.02)
			_play_3d(stream, position, vol_db, pitch, 2.2, 18.0)
		"table":
			var vol_db := linear_to_db(clampf(0.20 + 0.74 * pow(s, 0.85), 0.08, 1.15))
			var pitch := lerpf(0.94, 1.07, clampf(s, 0.0, 1.2) / 1.2) + _rng.randf_range(-0.025, 0.025)
			_play_3d(stream, position, vol_db, pitch, 2.25, 21.0)
		"net":
			var vol_db := linear_to_db(clampf(0.18 + 0.62 * s, 0.08, 0.95))
			var pitch := lerpf(0.95, 1.05, clampf(s, 0.0, 1.0)) + _rng.randf_range(-0.03, 0.03)
			_play_3d(stream, position, vol_db, pitch, 1.8, 15.0)
		"floor":
			var vol_db := linear_to_db(clampf(0.18 + 0.56 * s, 0.08, 0.90))
			var pitch := lerpf(0.92, 1.04, clampf(s, 0.0, 1.0)) + _rng.randf_range(-0.03, 0.03)
			_play_3d(stream, position, vol_db, pitch, 1.8, 15.0)
		"point_won":
			var vol_db := linear_to_db(clampf(0.20 + 0.25 * s, 0.22, 0.75))
			var pitch := 1.0 + _rng.randf_range(-0.025, 0.025)
			_play_2d(stream, vol_db, pitch)
		"point_lost":
			var vol_db := linear_to_db(clampf(0.17 + 0.20 * s, 0.18, 0.62))
			var pitch := 1.0 + _rng.randf_range(-0.025, 0.025)
			_play_2d(stream, vol_db, pitch)
		"ui_move":
			var vol_db := linear_to_db(clampf(0.32 * s, 0.12, 0.55))
			var pitch := 1.0 + _rng.randf_range(-0.02, 0.02)
			_play_2d(stream, vol_db, pitch)
		"ui_select":
			var vol_db := linear_to_db(clampf(0.45 * s, 0.18, 0.70))
			var pitch := 1.0 + _rng.randf_range(-0.015, 0.015)
			_play_2d(stream, vol_db, pitch)


func _start_ambience(strength: float) -> void:
	if not _ambience_player or not _streams.has("ambience_start"):
		return
	var bank: Array = _streams["ambience_start"]
	if bank.is_empty():
		return
	_ambience_player.volume_db = linear_to_db(clampf(0.16 * strength, 0.05, 0.45))
	if not _ambience_player.playing:
		_ambience_player.stream = bank[0]
		_ambience_player.play()


func _pick_variant(event: String, bank: Array, strength: float = 1.0) -> AudioStreamWAV:
	if bank.size() == 1:
		return bank[0]
	# Racket and table cuts progress from softer contacts to harder ones.
	# Slide a five-take window through the bank as impact speed increases.
	var first := 0
	var count := bank.size()
	if (event == "racket" or event == "table") and count > 5:
		first = roundi(clampf((strength - 0.25) / 0.65, 0.0, 1.0) * (count - 5))
		count = 5
	var last: int = _last_variant.get(event, -1)
	var idx := first + _rng.randi_range(0, count - 1)
	if idx == last:
		idx = first + (idx - first + _rng.randi_range(1, count - 1)) % count
	_last_variant[event] = idx
	return bank[idx]


func _play_3d(stream: AudioStreamWAV, pos: Vector3, vol_db: float, pitch: float, unit_size: float, max_dist: float) -> void:
	if _pool_3d.is_empty():
		return
	var p: AudioStreamPlayer3D = _pool_3d[_pool_3d_idx]
	_pool_3d_idx = (_pool_3d_idx + 1) % _pool_3d.size()
	p.stop()
	p.stream = stream
	p.global_position = pos
	p.volume_db = vol_db
	p.pitch_scale = clampf(pitch, 0.75, 1.35)
	p.unit_size = unit_size
	p.max_distance = max_dist
	p.play()


func _play_2d(stream: AudioStreamWAV, vol_db: float, pitch: float) -> void:
	if _pool_2d.is_empty():
		return
	var p: AudioStreamPlayer = _pool_2d[_pool_2d_idx]
	_pool_2d_idx = (_pool_2d_idx + 1) % _pool_2d.size()
	p.stop()
	p.stream = stream
	p.volume_db = vol_db
	p.pitch_scale = clampf(pitch, 0.80, 1.25)
	p.play()


func _build_pools() -> void:
	for i in range(POOL_3D_SIZE):
		var p3 := AudioStreamPlayer3D.new()
		p3.name = "Sfx3D_%d" % i
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p3.max_db = 0.0
		p3.panning_strength = 1.3
		add_child(p3)
		_pool_3d.append(p3)

	for i in range(POOL_2D_SIZE):
		var p2 := AudioStreamPlayer.new()
		p2.name = "Sfx2D_%d" % i
		add_child(p2)
		_pool_2d.append(p2)

	_ambience_player = AudioStreamPlayer.new()
	_ambience_player.name = "HallAmbience"
	add_child(_ambience_player)


func _load_all_streams() -> void:
	var manifest := {
		"table": ["table_01.wav", "table_02.wav", "table_03.wav", "table_04.wav", "table_05.wav", "table_06.wav", "table_07.wav", "table_08.wav"],
		"racket": ["racket_01.wav", "racket_02.wav", "racket_03.wav", "racket_04.wav", "racket_05.wav", "racket_06.wav", "racket_07.wav", "racket_08.wav"],
		"smash": ["smash_01.wav", "smash_02.wav", "smash_03.wav"],
		"net": ["net_01.wav", "net_02.wav", "net_03.wav"],
		"floor": ["floor_01.wav", "floor_02.wav", "floor_03.wav"],
		"point_won": ["point_won_01.wav", "point_won_02.wav"],
		"point_lost": ["point_lost_01.wav", "point_lost_02.wav"],
		"ui_move": ["ui_move.wav", "ui_move_alt.wav"],
		"ui_select": ["ui_select.wav", "ui_select_alt.wav"],
		"ambience_start": ["ambience_hall.wav"],
	}

	for event_name: String in manifest.keys():
		var arr: Array[AudioStreamWAV] = []
		var is_loop := (event_name == "ambience_start")
		for fname: String in manifest[event_name]:
			var wav := _load_wav_direct(WAV_DIR + fname, is_loop)
			if wav != null:
				arr.append(wav)
		_streams[event_name] = arr


## Parses a standard 16-bit PCM RIFF WAV directly from bytes so it works with zero .import files.
func _load_wav_direct(res_path: String, loop: bool = false) -> AudioStreamWAV:
	if not FileAccess.file_exists(res_path):
		push_warning("Sfx: missing wav file: " + res_path)
		return null
	var raw := FileAccess.get_file_as_bytes(res_path)
	if raw.size() < 44:
		push_warning("Sfx: invalid wav size: " + res_path)
		return null

	var channels := 1
	var sample_rate := 44100
	var bits_per_sample := 16
	var data_offset := -1
	var data_size := 0

	var offset := 12
	while offset + 8 <= raw.size():
		var chunk_id := raw.slice(offset, offset + 4).get_string_from_ascii()
		var chunk_size := raw.decode_u32(offset + 4)
		offset += 8
		if chunk_id == "fmt " and offset + 16 <= raw.size():
			channels = raw.decode_u16(offset + 2)
			sample_rate = raw.decode_u32(offset + 4)
			bits_per_sample = raw.decode_u16(offset + 14)
		elif chunk_id == "data":
			data_offset = offset
			data_size = mini(int(chunk_size), raw.size() - offset)
			break
		offset += int(chunk_size) + (int(chunk_size) & 1)

	if data_offset < 0 or data_size <= 0:
		push_warning("Sfx: no data chunk in wav: " + res_path)
		return null

	var stream := AudioStreamWAV.new()
	stream.data = raw.slice(data_offset, data_offset + data_size)
	stream.format = AudioStreamWAV.FORMAT_16_BITS if bits_per_sample == 16 else AudioStreamWAV.FORMAT_8_BITS
	stream.mix_rate = sample_rate
	stream.stereo = (channels == 2)
	if loop:
		var bytes_per_frame := (bits_per_sample / 8) * channels
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		stream.loop_begin = 0
		stream.loop_end = int(data_size / max(bytes_per_frame, 1))
	return stream
