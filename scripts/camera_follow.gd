extends Camera3D
class_name CameraFollow
## Smooth third-person chase camera with subtle speed-based pullback and FOV boost.

@export var target_path: NodePath
@export var base_distance: float = 6.2
@export var max_extra_distance: float = 2.4
@export var height: float = 2.75
@export var look_ahead_height: float = 0.95
@export var look_ahead_distance: float = 2.2
@export var position_smoothing: float = 6.5
@export var look_smoothing: float = 10.0
@export var base_fov: float = 66.0
@export var max_fov: float = 78.0
@export var speed_for_max_effect: float = 120.0 # km/h
@export var shake_decay: float = 3.2
@export var max_shake_offset: float = 0.28

var _target: Node3D
var _current_look_at: Vector3 = Vector3.ZERO
var _initialized: bool = false
var _shake_trauma: float = 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	fov = base_fov
	_rng.randomize()
	if not target_path.is_empty():
		_target = get_node_or_null(target_path) as Node3D
	snap_to_target()


func add_shake(strength: float) -> void:
	_shake_trauma = clampf(_shake_trauma + strength * 0.85, 0.0, 1.0)


func set_target(new_target: Node3D) -> void:
	_target = new_target
	snap_to_target()


func snap_to_target() -> void:
	if _target == null:
		return
	var desired_pos: Vector3 = _compute_desired_position(0.0)
	global_position = desired_pos
	_current_look_at = _compute_desired_look_at()
	look_at(_current_look_at, Vector3.UP)
	_initialized = true


func _physics_process(delta: float) -> void:
	if _target == null:
		return
	if not _initialized:
		snap_to_target()
		return

	var speed_kmh: float = 0.0
	if _target.has_method("get_speed_kmh"):
		speed_kmh = _target.get_speed_kmh()
	elif _target is RigidBody3D:
		speed_kmh = (_target as RigidBody3D).linear_velocity.length() * 3.6

	var speed_ratio: float = clampf(speed_kmh / speed_for_max_effect, 0.0, 1.0)
	var desired_pos: Vector3 = _compute_desired_position(speed_ratio)
	var desired_look: Vector3 = _compute_desired_look_at()

	var pos_t: float = 1.0 - exp(-position_smoothing * delta)
	var look_t: float = 1.0 - exp(-look_smoothing * delta)

	global_position = global_position.lerp(desired_pos, pos_t)
	_current_look_at = _current_look_at.lerp(desired_look, look_t)
	look_at(_current_look_at, Vector3.UP)

	if _shake_trauma > 0.0:
		var mag: float = _shake_trauma * _shake_trauma * max_shake_offset
		h_offset = _rng.randf_range(-mag, mag)
		v_offset = _rng.randf_range(-mag * 0.7, mag * 0.7)
		_shake_trauma = maxf(0.0, _shake_trauma - shake_decay * delta)
	else:
		h_offset = 0.0
		v_offset = 0.0

	var target_fov: float = lerpf(base_fov, max_fov, speed_ratio)
	fov = lerpf(fov, target_fov, clampf(4.5 * delta, 0.0, 1.0))


func _compute_desired_position(speed_ratio: float) -> Vector3:
	# VehicleBody3D faces local +Z, so camera sits behind along -Z.
	var forward: Vector3 = _target.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.001:
		forward = Vector3.FORWARD
	forward = forward.normalized()

	var dist: float = base_distance + max_extra_distance * speed_ratio
	var desired: Vector3 = _target.global_position - forward * dist + Vector3.UP * height
	# Keep camera safely above the target's base height on steep Carpathian climbs.
	desired.y = maxf(desired.y, _target.global_position.y + 1.55)
	return desired


func _compute_desired_look_at() -> Vector3:
	var forward: Vector3 = _target.global_transform.basis.z.normalized()
	return _target.global_position + forward * look_ahead_distance + Vector3.UP * look_ahead_height
