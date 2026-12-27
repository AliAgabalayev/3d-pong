class_name Settings
## Player settings and the last calibration, kept in user://settings.cfg.

const VERSION := 2   # 2: the delay is measured another way, an old value of "latency" means nothing
const FILE := "user://settings.cfg"

## key: [label, values, value names]
const ITEMS := {
	"assist": ["Assist", [0, 1, 2], ["A little", "Normal", "A lot"]],
	"speed": ["Ball speed", [60, 70, 75, 80, 90, 100], ["60%", "70%", "75%", "80%", "90%", "100%"]],
	"latency": ["Delay", [0, 20, 40, 60, 80, 100, 120, 150, 180, 210], ["0 ms", "20 ms", "40 ms", "60 ms", "80 ms", "100 ms", "120 ms", "150 ms", "180 ms", "210 ms"]],
	"reach": ["Movement range", [0.8, 1.0, 1.25, 1.5], ["Small", "Normal", "Large", "Very large"]],
	"height": ["Racket height", [-8, -4, 0, 4, 8], ["Very low", "Low", "Normal", "High", "Very high"]],   # cm
	"hand": ["Hand", [1, -1], ["Right", "Left"]],
	"guide": ["Guide ring", [true, false], ["On", "Off"]],
	"volume": ["Sound", [0.0, 0.4, 0.7, 1.0], ["Off", "Quiet", "Medium", "Loud"]],
	"quality": ["Graphics", [1, 0], ["Beautiful", "Fast"]],
	"lang": ["Language", ["en", "az"], ["English", "Azərbaycanca"]],
}

var data := {"assist": 1, "speed": 75, "latency": 20, "reach": 1.0, "height": 0, "hand": 1, "guide": true, "volume": 0.7,
	"quality": 1, "lang": "en", "level": 0, "neutral": Vector3(0, -0.05, 1.1), "fix": Quaternion.IDENTITY, "calibrated": false}
var save_to_disk := true


func load_file() -> void:
	var c := ConfigFile.new()
	if c.load(FILE) == OK:
		take(c)


func take(c: ConfigFile) -> void:
	for k in data:
		var v: Variant = c.get_value("game", k, data[k])
		if typeof(v) == typeof(data[k]) and (not ITEMS.has(k) or v in ITEMS[k][1]):
			data[k] = v
	if c.get_value("game", "version", 1) < VERSION:
		data.latency = Settings.new().data.latency


func save_file() -> void:
	if not save_to_disk:
		return
	var c := ConfigFile.new()
	for k in data:
		c.set_value("game", k, data[k])
	c.set_value("game", "version", VERSION)
	c.save(FILE)


func text(key: String) -> String:
	return ITEMS[key][2][maxi(ITEMS[key][1].find(data[key]), 0)]


func cycle(key: String, dir := 1) -> void:
	var v: Array = ITEMS[key][1]
	data[key] = v[posmod(v.find(data[key]) + dir, v.size())]
	save_file()
