extends Node3D
## Main race controller for the Carpathian MVP.
## Manages spawning, lap timing with anti-cheat sector checkpoints,
## restart input (R), and connecting the vehicle, camera, and HUD.

@onready var track: TrackGenerator = $Track
@onready var car: CarController = $Car
@onready var chase_camera: CameraFollow = $ChaseCamera
@onready var hud: GameHUD = $HUD

var current_lap: int = 1
var current_lap_time: float = 0.0
var best_lap_time: float = -1.0
var _race_started: bool = false
var _checkpoint_0_passed: bool = false
var _checkpoint_1_passed: bool = false


func _ready() -> void:
	if track != null:
		track.start_finish_crossed.connect(_on_start_finish_crossed)
		track.checkpoint_crossed.connect(_on_checkpoint_crossed)

	if hud != null:
		hud.restart_requested.connect(restart_race)

	if car != null and has_node("/root/GameState"):
		var preset: Dictionary = GameState.get_selected_car()
		car.apply_car_preset(preset)

	if has_node("/root/GameState"):
		var m_id: String = str(GameState.get_selected_mission()["id"])
		best_lap_time = GameState.get_best_time(m_id)

	_place_car_at_start()
	if chase_camera != null and car != null:
		chase_camera.set_target(car)
		car.hard_impact.connect(chase_camera.add_shake)

	_update_hud()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var ke: InputEventKey = event
		if ke.keycode == KEY_ESCAPE:
			get_tree().change_scene_to_file("res://scenes/menu.tscn")


func _process(delta: float) -> void:
	if Input.is_action_just_pressed("restart"):
		restart_race()
		return

	if car == null:
		return

	# Start the lap clock as soon as the player begins moving.
	if not _race_started and car.get_speed_kmh() > 2.0:
		_race_started = true

	if _race_started:
		current_lap_time += delta

	_update_hud()


func restart_race() -> void:
	current_lap = 1
	current_lap_time = 0.0
	_race_started = false
	_checkpoint_0_passed = false
	_checkpoint_1_passed = false
	_place_car_at_start()
	if chase_camera != null:
		chase_camera.snap_to_target()
	_update_hud()


func _place_car_at_start() -> void:
	if car == null or track == null:
		return
	var spawn_tf: Transform3D = track.get_spawn_transform()
	car.set_spawn_transform(spawn_tf)
	car.reset_to_transform(spawn_tf)


func _on_checkpoint_crossed(index: int, body: Node3D) -> void:
	if body != car:
		return
	if index == 0:
		_checkpoint_0_passed = true
	elif index == 1 and _checkpoint_0_passed:
		_checkpoint_1_passed = true


func _on_start_finish_crossed(body: Node3D) -> void:
	if body != car:
		return
	if _race_started and _checkpoint_0_passed and _checkpoint_1_passed:
		if best_lap_time < 0.0 or current_lap_time < best_lap_time:
			best_lap_time = current_lap_time
		if has_node("/root/GameState"):
			var m_id: String = str(GameState.get_selected_mission()["id"])
			GameState.submit_lap_time(m_id, current_lap_time)
		current_lap += 1
		current_lap_time = 0.0
		_checkpoint_0_passed = false
		_checkpoint_1_passed = false
		_update_hud()


func _update_hud() -> void:
	if hud == null:
		return
	if car != null:
		hud.update_speed(car.get_speed_kmh())
		hud.update_gear(car.get_gear_label())
	hud.update_lap_info(current_lap, current_lap_time, best_lap_time)
