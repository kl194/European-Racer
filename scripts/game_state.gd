extends Node
## Global game state, mission catalog, car presets, and persistent lap records.
## Registered as the `GameState` autoload in project.godot.

const RECORDS_PATH: String = "user://records.cfg"

const MISSIONS: Array[Dictionary] = [
	{
		"id": "carpathian_pass",
		"name": "Карпатский перевал",
		"region": "Ивано-Франковская область",
		"map_pos": Vector2(0.175, 0.56),
		"length_km": 2.2,
		"turns": 14,
		"elevation_m": 31,
		"difficulty": "Средняя",
		"surface": "Асфальт / туннель",
		"description": "Замкнутый горный серпантин между вершинами Карпат: скоростные прямые, две затяжные шпильки, техничная связка и освещённый горный туннель.",
		"scene_path": "res://scenes/main.tscn",
		"tunnel_start_ratio": 0.14,
		"tunnel_end_ratio": 0.21,
		"unlocked": true,
	},
]

const CARS: Array[Dictionary] = [
	{
		"id": "tavria_stock",
		"name": "ЗАЗ-1102 «Таврия»",
		"year": "1987",
		"subtitle": "Заводской сток • передний привод",
		"body_color": Color(0.76, 0.24, 0.18, 1.0),
		"trim_color": Color(0.14, 0.14, 0.16, 1.0),
		"max_engine_force": 2100.0,
		"max_reverse_force": 1100.0,
		"max_brake_force": 42.0,
		"handbrake_force": 75.0,
		"front_grip": 2.9,
		"normal_rear_grip": 2.6,
		"handbrake_rear_grip": 0.95,
		"gear_max_speeds": [26.0, 48.0, 74.0, 102.0, 140.0],
		"stat_power": 0.62,
		"stat_grip": 0.72,
		"stat_speed": 0.68,
	},
	{
		"id": "tavria_rally",
		"name": "Таврия «Карпаты-Ралли»",
		"year": "1991",
		"subtitle": "Тюнинг-версия • усиленное сцепление",
		"body_color": Color(0.11, 0.36, 0.72, 1.0),
		"trim_color": Color(0.95, 0.78, 0.14, 1.0),
		"max_engine_force": 2480.0,
		"max_reverse_force": 1220.0,
		"max_brake_force": 48.0,
		"handbrake_force": 82.0,
		"front_grip": 3.2,
		"normal_rear_grip": 2.85,
		"handbrake_rear_grip": 0.92,
		"gear_max_speeds": [29.0, 54.0, 82.0, 114.0, 156.0],
		"stat_power": 0.88,
		"stat_grip": 0.88,
		"stat_speed": 0.90,
	},
	{
		"id": "tavria_drift",
		"name": "Таврия «Серпантин»",
		"year": "1989",
		"subtitle": "Для шпилек • лёгкий занос задней оси",
		"body_color": Color(0.86, 0.62, 0.14, 1.0),
		"trim_color": Color(0.12, 0.12, 0.14, 1.0),
		"max_engine_force": 2320.0,
		"max_reverse_force": 1150.0,
		"max_brake_force": 44.0,
		"handbrake_force": 84.0,
		"front_grip": 3.05,
		"normal_rear_grip": 2.22,
		"handbrake_rear_grip": 0.72,
		"gear_max_speeds": [28.0, 51.0, 78.0, 108.0, 148.0],
		"stat_power": 0.76,
		"stat_grip": 0.62,
		"stat_speed": 0.78,
	},
]

const MIN_LAPS: int = 1
const MAX_LAPS: int = 10

var selected_mission_id: String = "carpathian_pass"
var selected_car_id: String = "tavria_stock"
var selected_laps: int = 3

var _best_times: Dictionary = {}


func set_selected_laps(laps: int) -> void:
	selected_laps = clampi(laps, MIN_LAPS, MAX_LAPS)


func _ready() -> void:
	_load_records()


func get_selected_mission() -> Dictionary:
	for m in MISSIONS:
		if str(m["id"]) == selected_mission_id:
			return m
	return MISSIONS[0]


func get_selected_car() -> Dictionary:
	for c in CARS:
		if str(c["id"]) == selected_car_id:
			return c
	return CARS[0]


func get_car_index(car_id: String) -> int:
	for i in range(CARS.size()):
		if str(CARS[i]["id"]) == car_id:
			return i
	return 0


func select_mission(mission_id: String) -> void:
	for m in MISSIONS:
		if str(m["id"]) == mission_id:
			selected_mission_id = mission_id
			return


func select_car(car_id: String) -> void:
	for c in CARS:
		if str(c["id"]) == car_id:
			selected_car_id = car_id
			return


func get_best_time(mission_id: String) -> float:
	if _best_times.has(mission_id):
		return float(_best_times[mission_id])
	return -1.0


func submit_lap_time(mission_id: String, lap_time: float) -> bool:
	if lap_time <= 0.0:
		return false
	var current_best: float = get_best_time(mission_id)
	if current_best < 0.0 or lap_time < current_best:
		_best_times[mission_id] = lap_time
		_save_records()
		return true
	return false


static func format_time(seconds: float) -> String:
	if seconds <= 0.0:
		return "--:--.---"
	var total_ms: int = int(floor(seconds * 1000.0))
	var mins: int = total_ms / 60000
	var secs: int = (total_ms % 60000) / 1000
	var ms: int = total_ms % 1000
	return "%02d:%02d.%03d" % [mins, secs, ms]


func _load_records() -> void:
	_best_times.clear()
	var cfg := ConfigFile.new()
	if cfg.load(RECORDS_PATH) != OK:
		return
	for key in cfg.get_section_keys("best_times"):
		var val: float = float(cfg.get_value("best_times", key, -1.0))
		if val > 0.0:
			_best_times[str(key)] = val


func _save_records() -> void:
	var cfg := ConfigFile.new()
	for key in _best_times.keys():
		cfg.set_value("best_times", str(key), float(_best_times[key]))
	cfg.save(RECORDS_PATH)
