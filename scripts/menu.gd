extends Control
## Main menu controller featuring the 1991 borders map of Ukraine,
## mission details, persistent best record, car selector, and track preview.

@onready var ukraine_map: UkraineMapControl = %UkraineMap
@onready var track_preview: TrackPreviewControl = %TrackPreview

@onready var mission_title: Label = %MissionTitle
@onready var mission_region: Label = %MissionRegion
@onready var mission_desc: Label = %MissionDesc
@onready var stat_length: Label = %StatLength
@onready var stat_turns: Label = %StatTurns
@onready var stat_elev: Label = %StatElev
@onready var stat_difficulty: Label = %StatDifficulty
@onready var best_time_value: Label = %BestTimeValue

@onready var car_swatch: ColorRect = %CarSwatch
@onready var car_name_label: Label = %CarName
@onready var car_subtitle_label: Label = %CarSubtitle
@onready var power_bar: ProgressBar = %PowerBar
@onready var grip_bar: ProgressBar = %GripBar
@onready var speed_bar: ProgressBar = %SpeedBar
@onready var prev_car_btn: Button = %PrevCarButton
@onready var next_car_btn: Button = %NextCarButton
@onready var prev_laps_btn: Button = %PrevLapsButton
@onready var next_laps_btn: Button = %NextLapsButton
@onready var laps_value_label: Label = %LapsValue
@onready var start_btn: Button = %StartButton

var _car_index: int = 0


func _ready() -> void:
	if ukraine_map != null:
		ukraine_map.mission_selected.connect(_on_mission_selected)
		ukraine_map.set_missions(GameState.MISSIONS, GameState.selected_mission_id)

	if prev_car_btn != null:
		prev_car_btn.pressed.connect(func() -> void: _cycle_car(-1))
	if next_car_btn != null:
		next_car_btn.pressed.connect(func() -> void: _cycle_car(1))
	if prev_laps_btn != null:
		prev_laps_btn.pressed.connect(func() -> void: _adjust_laps(-1))
	if next_laps_btn != null:
		next_laps_btn.pressed.connect(func() -> void: _adjust_laps(1))
	if start_btn != null:
		start_btn.pressed.connect(_on_start_pressed)

	_car_index = GameState.get_car_index(GameState.selected_car_id)
	_refresh_mission_ui()
	_refresh_car_ui()
	_refresh_laps_ui()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var ke: InputEventKey = event
		if ke.keycode == KEY_ENTER or ke.keycode == KEY_KP_ENTER:
			_on_start_pressed()
		elif ke.keycode == KEY_LEFT:
			_cycle_car(-1)
		elif ke.keycode == KEY_RIGHT:
			_cycle_car(1)


func _on_mission_selected(mission_id: String) -> void:
	GameState.select_mission(mission_id)
	_refresh_mission_ui()


func _cycle_car(step: int) -> void:
	var count: int = GameState.CARS.size()
	if count == 0:
		return
	_car_index = (_car_index + step + count) % count
	var car: Dictionary = GameState.CARS[_car_index]
	GameState.select_car(str(car["id"]))
	_refresh_car_ui()


func _refresh_mission_ui() -> void:
	var m: Dictionary = GameState.get_selected_mission()
	var m_id: String = str(m["id"])

	if mission_title != null:
		mission_title.text = str(m["name"])
	if mission_region != null:
		mission_region.text = str(m["region"])
	if mission_desc != null:
		mission_desc.text = str(m["description"])
	if stat_length != null:
		stat_length.text = "%.1f км" % float(m["length_km"])
	if stat_turns != null:
		stat_turns.text = "%d" % int(m["turns"])
	if stat_elev != null:
		stat_elev.text = "%d м" % int(m["elevation_m"])
	if stat_difficulty != null:
		stat_difficulty.text = str(m["difficulty"])

	var best: float = GameState.get_best_time(m_id)
	if best_time_value != null:
		best_time_value.text = GameState.format_time(best)
		best_time_value.add_theme_color_override(
			"font_color",
			Color(0.54, 0.94, 0.62, 1.0) if best > 0.0 else Color(0.72, 0.78, 0.84, 0.85)
		)

	if track_preview != null:
		track_preview.set_tunnel_range(float(m["tunnel_start_ratio"]), float(m["tunnel_end_ratio"]))


func _refresh_car_ui() -> void:
	var c: Dictionary = GameState.get_selected_car()
	if car_swatch != null:
		car_swatch.color = c["body_color"]
	if car_name_label != null:
		car_name_label.text = "%s (%s)" % [str(c["name"]), str(c["year"])]
	if car_subtitle_label != null:
		car_subtitle_label.text = str(c["subtitle"])
	if power_bar != null:
		power_bar.value = float(c["stat_power"]) * 100.0
	if grip_bar != null:
		grip_bar.value = float(c["stat_grip"]) * 100.0
	if speed_bar != null:
		speed_bar.value = float(c["stat_speed"]) * 100.0


func _adjust_laps(delta_laps: int) -> void:
	GameState.set_selected_laps(GameState.selected_laps + delta_laps)
	_refresh_laps_ui()


func _refresh_laps_ui() -> void:
	if laps_value_label != null:
		laps_value_label.text = str(GameState.selected_laps)
	if prev_laps_btn != null:
		prev_laps_btn.disabled = (GameState.selected_laps <= GameState.MIN_LAPS)
	if next_laps_btn != null:
		next_laps_btn.disabled = (GameState.selected_laps >= GameState.MAX_LAPS)


func _on_start_pressed() -> void:
	var m: Dictionary = GameState.get_selected_mission()
	var scene_path: String = str(m["scene_path"])
	get_tree().change_scene_to_file(scene_path)
