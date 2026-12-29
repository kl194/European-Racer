extends VehicleBody3D
class_name CarController
## Vehicle controller for a compact low-poly hatchback (ZAZ Tavria inspired).
## Input reading is decoupled from physics application to simplify future
## multiplayer replication and AI drivers.

signal hard_impact(strength: float)

@export_group("Appearance")
@export var body_color: Color = Color(0.76, 0.24, 0.18, 1.0) # Warm Soviet cherry-red
@export var trim_color: Color = Color(0.14, 0.14, 0.16, 1.0) # Matte black bumpers/trim
@export var glass_color: Color = Color(0.12, 0.20, 0.26, 0.88) # Dark tinted glass

@export_group("Handling")
@export var max_engine_force: float = 2100.0
@export var max_reverse_force: float = 1100.0
@export var max_brake_force: float = 42.0
@export var handbrake_force: float = 75.0
@export var max_steer_angle: float = 0.52 # radians (~30 deg)
@export var steer_speed: float = 3.2
@export var speed_steer_reduction: float = 0.008 # tighter stability at high speed
@export var normal_rear_grip: float = 2.6
@export var handbrake_rear_grip: float = 0.95
@export var front_grip: float = 2.9

@export_group("Gearbox")
## Speed ranges (km/h) for automatic 5-speed shifting (forward gears 1..5).
@export var gear_max_speeds: PackedFloat32Array = PackedFloat32Array([26.0, 48.0, 74.0, 102.0, 140.0])

@export_group("Input")
@export var is_player_controlled: bool = true
@export var input_enabled: bool = true

# Normalized control state (can be driven by player input, network, or AI).
var throttle_input: float = 0.0
var steer_input: float = 0.0
var brake_input: float = 0.0
var handbrake_active: bool = false

# Telemetry state (read by HUD and CarAudio).
var current_gear: int = 1 # -1 = R, 0 = N, 1..5 = forward gears
var engine_rpm_norm: float = 0.0 # 0.0 idle .. 1.0 redline
var slip_intensity: float = 0.0 # 0.0 grip .. 1.0 heavy slide

# Wheel references (VehicleBody3D drives forward along local +Z).
@onready var wheel_fl: VehicleWheel3D = $FrontLeft
@onready var wheel_fr: VehicleWheel3D = $FrontRight
@onready var wheel_rl: VehicleWheel3D = $RearLeft
@onready var wheel_rr: VehicleWheel3D = $RearRight

var _current_steer: float = 0.0
var _spawn_transform: Transform3D
var _prev_velocity: Vector3 = Vector3.ZERO
var _impact_cooldown: float = 0.0

var _body_mat: StandardMaterial3D
var _trim_mat: StandardMaterial3D
var _taillight_mat: StandardMaterial3D
var _reverse_light_mat: StandardMaterial3D
var _smoke_rl: GPUParticles3D
var _smoke_rr: GPUParticles3D


func _ready() -> void:
	_spawn_transform = global_transform
	# Slightly lower and forward center of mass for predictable hairpin stability.
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, -0.18, 0.14)
	contact_monitor = true
	max_contacts_reported = 4
	_build_tavria_visuals()
	_configure_wheels()
	_build_tire_smoke()


func _physics_process(delta: float) -> void:
	if is_player_controlled and input_enabled:
		_read_local_input()
	elif not input_enabled:
		throttle_input = 0.0
		steer_input = 0.0
		brake_input = 0.0
		handbrake_active = true

	_apply_controls(delta)
	_update_gearbox_and_rpm(delta)
	_update_slip_intensity()
	_update_visual_feedback()
	_detect_hard_impacts(delta)


func _read_local_input() -> void:
	var forward: float = Input.get_action_strength("move_forward")
	var backward: float = Input.get_action_strength("move_backward")
	steer_input = Input.get_action_strength("move_left") - Input.get_action_strength("move_right")
	handbrake_active = Input.is_action_pressed("handbrake")

	var forward_speed: float = get_forward_speed_mps()
	throttle_input = 0.0
	brake_input = 0.0

	if forward > 0.05:
		if forward_speed < -1.0:
			brake_input = forward
		else:
			throttle_input = forward
	elif backward > 0.05:
		if forward_speed > 1.0:
			brake_input = backward
		else:
			throttle_input = -backward


func _apply_controls(delta: float) -> void:
	var speed_kmh: float = get_speed_kmh()
	var steer_factor: float = clampf(1.0 - speed_kmh * speed_steer_reduction, 0.38, 1.0)
	var target_steer: float = steer_input * max_steer_angle * steer_factor
	_current_steer = move_toward(_current_steer, target_steer, steer_speed * delta)

	# Steering on front wheels only (FWD Tavria style).
	wheel_fl.steering = _current_steer
	wheel_fr.steering = _current_steer

	# Engine force: FWD layout applies drive force to front wheels.
	var force: float = 0.0
	if throttle_input > 0.0:
		# Soft top-speed falloff around ~135 km/h to keep the hatchback authentic.
		var speed_limit_factor: float = clampf(1.0 - (speed_kmh / 145.0), 0.15, 1.0)
		force = throttle_input * max_engine_force * speed_limit_factor
	elif throttle_input < 0.0:
		force = throttle_input * max_reverse_force

	wheel_fl.engine_force = force
	wheel_fr.engine_force = force
	wheel_rl.engine_force = 0.0
	wheel_rr.engine_force = 0.0

	# Braking & handbrake drift behavior.
	var foot_brake: float = brake_input * max_brake_force
	wheel_fl.brake = foot_brake
	wheel_fr.brake = foot_brake

	if handbrake_active:
		wheel_rl.brake = handbrake_force
		wheel_rr.brake = handbrake_force
		wheel_rl.wheel_friction_slip = handbrake_rear_grip
		wheel_rr.wheel_friction_slip = handbrake_rear_grip
	else:
		wheel_rl.brake = foot_brake * 0.7
		wheel_rr.brake = foot_brake * 0.7
		wheel_rl.wheel_friction_slip = normal_rear_grip
		wheel_rr.wheel_friction_slip = normal_rear_grip


func _update_gearbox_and_rpm(delta: float) -> void:
	var fwd_mps: float = get_forward_speed_mps()
	var speed_kmh: float = absf(fwd_mps) * 3.6

	if fwd_mps < -0.6 or (throttle_input < -0.1 and fwd_mps < 0.5):
		current_gear = -1
	elif speed_kmh < 1.2 and absf(throttle_input) < 0.05:
		current_gear = 0
	else:
		var chosen: int = gear_max_speeds.size()
		for i in range(gear_max_speeds.size()):
			if speed_kmh <= gear_max_speeds[i]:
				chosen = i + 1
				break
		current_gear = chosen

	var target_rpm: float = 0.08
	if current_gear == -1:
		target_rpm = clampf(0.18 + (speed_kmh / 32.0) * 0.72 + absf(throttle_input) * 0.14, 0.12, 0.98)
	elif current_gear == 0:
		target_rpm = 0.08 + absf(throttle_input) * 0.35
	else:
		var min_s: float = 0.0 if current_gear == 1 else gear_max_speeds[current_gear - 2] * 0.72
		var max_s: float = gear_max_speeds[current_gear - 1]
		var span: float = maxf(max_s - min_s, 1.0)
		var gear_ratio: float = clampf((speed_kmh - min_s) / span, 0.0, 1.0)
		target_rpm = clampf(0.18 + gear_ratio * 0.74 + maxf(throttle_input, 0.0) * 0.10, 0.12, 1.0)

	engine_rpm_norm = lerpf(engine_rpm_norm, target_rpm, clampf(8.5 * delta, 0.0, 1.0))


func _update_slip_intensity() -> void:
	var speed_kmh: float = get_speed_kmh()
	if speed_kmh < 10.0:
		slip_intensity = 0.0
		return

	var lateral_speed: float = absf(linear_velocity.dot(global_transform.basis.x))
	var lateral_slip: float = clampf((lateral_speed - 2.2) / 9.0, 0.0, 1.0)
	var handbrake_slip: float = clampf((speed_kmh - 14.0) / 36.0, 0.0, 1.0) if handbrake_active else 0.0
	slip_intensity = maxf(lateral_slip, handbrake_slip)


func _update_visual_feedback() -> void:
	var is_braking: bool = brake_input > 0.1 or handbrake_active
	var is_reversing: bool = current_gear == -1

	if _taillight_mat != null:
		if is_braking:
			_taillight_mat.emission = Color(1.0, 0.12, 0.08)
			_taillight_mat.emission_energy_multiplier = 3.8
		else:
			_taillight_mat.emission = Color(0.95, 0.12, 0.10)
			_taillight_mat.emission_energy_multiplier = 0.85

	if _reverse_light_mat != null:
		if is_reversing:
			_reverse_light_mat.albedo_color = Color(1.0, 1.0, 0.96)
			_reverse_light_mat.emission_enabled = true
			_reverse_light_mat.emission = Color(1.0, 0.98, 0.90)
			_reverse_light_mat.emission_energy_multiplier = 3.2
		else:
			_reverse_light_mat.albedo_color = Color(0.84, 0.84, 0.80)
			_reverse_light_mat.emission_enabled = false

	var emit_smoke: bool = slip_intensity > 0.18
	if _smoke_rl != null:
		_smoke_rl.emitting = emit_smoke and wheel_rl.is_in_contact()
	if _smoke_rr != null:
		_smoke_rr.emitting = emit_smoke and wheel_rr.is_in_contact()


func _detect_hard_impacts(delta: float) -> void:
	if _impact_cooldown > 0.0:
		_impact_cooldown -= delta

	var dv: float = (linear_velocity - _prev_velocity).length()
	_prev_velocity = linear_velocity

	if _impact_cooldown <= 0.0 and dv > 3.2 and get_contact_count() > 0:
		var strength: float = clampf((dv - 3.2) / 14.0, 0.18, 1.0)
		_impact_cooldown = 0.25
		hard_impact.emit(strength)


func get_gear_label() -> String:
	if current_gear == -1:
		return "R"
	elif current_gear == 0:
		return "N"
	return str(current_gear)


func get_rpm_normalized() -> float:
	return engine_rpm_norm


func get_slip_intensity() -> float:
	return slip_intensity


func _configure_wheels() -> void:
	for wheel in [wheel_fl, wheel_fr]:
		wheel.wheel_friction_slip = front_grip
		wheel.suspension_stiffness = 46.0
		wheel.damping_compression = 2.6
		wheel.damping_relaxation = 3.2
		wheel.wheel_rest_length = 0.16
		wheel.suspension_travel = 0.24
		wheel.wheel_roll_influence = 0.12

	for wheel in [wheel_rl, wheel_rr]:
		wheel.wheel_friction_slip = normal_rear_grip
		wheel.suspension_stiffness = 42.0
		wheel.damping_compression = 2.5
		wheel.damping_relaxation = 3.0
		wheel.wheel_rest_length = 0.16
		wheel.suspension_travel = 0.24
		wheel.wheel_roll_influence = 0.15


func get_speed_kmh() -> float:
	return linear_velocity.length() * 3.6


func get_forward_speed_mps() -> float:
	return linear_velocity.dot(global_transform.basis.z)


func set_spawn_transform(target: Transform3D) -> void:
	_spawn_transform = target


func reset_to_spawn() -> void:
	reset_to_transform(_spawn_transform)


func reset_to_transform(target: Transform3D) -> void:
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_prev_velocity = Vector3.ZERO
	_current_steer = 0.0
	throttle_input = 0.0
	steer_input = 0.0
	brake_input = 0.0
	handbrake_active = false
	current_gear = 0
	engine_rpm_norm = 0.08
	slip_intensity = 0.0
	if _smoke_rl != null:
		_smoke_rl.emitting = false
	if _smoke_rr != null:
		_smoke_rr.emitting = false
	global_transform = target
	sleeping = false


func apply_car_preset(preset: Dictionary) -> void:
	if preset.has("body_color"):
		body_color = preset["body_color"]
		if _body_mat != null:
			_body_mat.albedo_color = body_color
	if preset.has("trim_color"):
		trim_color = preset["trim_color"]
		if _trim_mat != null:
			_trim_mat.albedo_color = trim_color
	if preset.has("max_engine_force"):
		max_engine_force = float(preset["max_engine_force"])
	if preset.has("max_reverse_force"):
		max_reverse_force = float(preset["max_reverse_force"])
	if preset.has("max_brake_force"):
		max_brake_force = float(preset["max_brake_force"])
	if preset.has("handbrake_force"):
		handbrake_force = float(preset["handbrake_force"])
	if preset.has("front_grip"):
		front_grip = float(preset["front_grip"])
	if preset.has("normal_rear_grip"):
		normal_rear_grip = float(preset["normal_rear_grip"])
	if preset.has("handbrake_rear_grip"):
		handbrake_rear_grip = float(preset["handbrake_rear_grip"])
	if preset.has("gear_max_speeds"):
		var raw_speeds: Array = preset["gear_max_speeds"]
		var packed := PackedFloat32Array()
		for sp in raw_speeds:
			packed.append(float(sp))
		if packed.size() == 5:
			gear_max_speeds = packed
	if is_node_ready():
		_configure_wheels()


# --- Procedural ZAZ-1102 "Tavria" Visual Builder ---

func _build_tavria_visuals() -> void:
	if has_node("BodyVisuals"):
		return

	var visuals := Node3D.new()
	visuals.name = "BodyVisuals"
	add_child(visuals)

	# Glossy automotive clearcoat paint (late-80s Soviet cherry-red by default).
	_body_mat = _make_clearcoat_mat(body_color, 0.35, 0.2, 0.85, 0.12)
	_trim_mat = _make_mat(trim_color, 0.88, 0.04) # Matte black plastic bumpers/moldings/bezels
	var mat_body: StandardMaterial3D = _body_mat
	var mat_trim: StandardMaterial3D = _trim_mat
	var mat_dark_metal := _make_mat(Color(0.20, 0.21, 0.23), 0.45, 0.72)
	var mat_chrome := _make_mat(Color(0.80, 0.82, 0.85), 0.22, 0.88)
	var mat_glass := _make_mat(glass_color, 0.08, 0.15, true)
	mat_glass.clearcoat_enabled = true
	mat_glass.clearcoat = 0.65
	mat_glass.clearcoat_roughness = 0.05

	var mat_headlight := _make_emissive_mat(Color(1.0, 0.96, 0.84), Color(1.0, 0.92, 0.68), 1.85)
	var mat_blinker := _make_emissive_mat(Color(0.96, 0.54, 0.08), Color(0.95, 0.48, 0.06), 0.65)
	_taillight_mat = _make_emissive_mat(Color(0.86, 0.10, 0.08), Color(0.95, 0.12, 0.10), 0.90)
	_reverse_light_mat = _make_mat(Color(0.86, 0.86, 0.82), 0.22, 0.05)

	var mat_plate_bg := _make_mat(Color(0.94, 0.94, 0.92), 0.55, 0.0)
	var mat_plate_ua_blue := _make_mat(Color(0.06, 0.34, 0.78), 0.5, 0.0)
	var mat_plate_ua_yellow := _make_mat(Color(0.95, 0.82, 0.14), 0.5, 0.0)
	var mat_plate_text := _make_mat(Color(0.10, 0.10, 0.12), 0.65, 0.0)

	# Authentic compact ZAZ-1102 Tavria dimensions: ~3.70m length, ~1.55m width.
	# Local +Z is the front of the car, +X is the left side, -X is the right side.

	# --- Lower body hull & underbody ---
	_add_box(visuals, "Underbody", Vector3(1.42, 0.10, 3.44), Vector3(0.0, 0.16, 0.0), mat_trim)
	_add_box(visuals, "LowerHull", Vector3(1.55, 0.44, 3.56), Vector3(0.0, 0.39, -0.02), mat_body)
	# Subtle upper beltline crease/shoulder along the entire car
	_add_box(visuals, "Beltline", Vector3(1.52, 0.10, 3.48), Vector3(0.0, 0.61, -0.04), mat_body)

	# Sloped wedge nose / hood (characteristic Tavria wedge front!)
	_add_box(visuals, "Hood", Vector3(1.46, 0.12, 1.18), Vector3(0.0, 0.60, 1.14), mat_body, Vector3(0.12, 0.0, 0.0))
	_add_box(visuals, "HoodBulge", Vector3(0.84, 0.04, 0.96), Vector3(0.0, 0.655, 1.09), mat_body, Vector3(0.12, 0.0, 0.0))
	_add_box(visuals, "FrontNoseCap", Vector3(1.50, 0.22, 0.18), Vector3(0.0, 0.43, 1.72), mat_body, Vector3(0.10, 0.0, 0.0))

	# Front cowl & tiny wipers at base of windshield
	_add_box(visuals, "WiperCowl", Vector3(1.40, 0.05, 0.16), Vector3(0.0, 0.67, 0.60), mat_trim, Vector3(0.08, 0.0, 0.0))
	for wx in [-0.28, 0.22]:
		_add_box(visuals, "FrontWiper", Vector3(0.46, 0.022, 0.024), Vector3(wx, 0.72, 0.57), mat_trim, Vector3(0.0, 0.08, 0.08))

	# Lower front valence / spoiler slot under front bumper
	_add_box(visuals, "FrontValence", Vector3(1.42, 0.12, 0.10), Vector3(0.0, 0.15, 1.74), mat_body)
	_add_box(visuals, "FrontLowerIntake", Vector3(0.82, 0.07, 0.04), Vector3(0.0, 0.15, 1.79), mat_trim)

	# --- Greenhouse / angular 3-door hatchback cabin ---
	_add_box(visuals, "CabinRoof", Vector3(1.34, 0.08, 1.92), Vector3(0.0, 1.19, -0.46), mat_body)
	_add_box(visuals, "CabinCore", Vector3(1.32, 0.50, 1.84), Vector3(0.0, 0.91, -0.46), mat_glass)

	# Sloped front windshield
	_add_box(visuals, "Windshield", Vector3(1.26, 0.59, 0.06), Vector3(0.0, 0.92, 0.54), mat_glass, Vector3(-0.48, 0.0, 0.0))
	_add_box(visuals, "WindshieldSealTop", Vector3(1.32, 0.035, 0.07), Vector3(0.0, 1.18, 0.42), mat_trim, Vector3(-0.48, 0.0, 0.0))

	# Almost-vertical rear hatch / tailgate (signature ZAZ-1102 rear!)
	_add_box(visuals, "RearHatchGlass", Vector3(1.28, 0.51, 0.06), Vector3(0.0, 0.92, -1.50), mat_glass, Vector3(0.24, 0.0, 0.0))
	_add_box(visuals, "RearHatchFrame", Vector3(1.42, 0.11, 0.12), Vector3(0.0, 1.15, -1.43), mat_body, Vector3(0.20, 0.0, 0.0))
	_add_box(visuals, "RearHatchLower", Vector3(1.48, 0.46, 0.12), Vector3(0.0, 0.45, -1.72), mat_body, Vector3(0.08, 0.0, 0.0))
	_add_box(visuals, "RearHatchSeam", Vector3(1.38, 0.025, 0.03), Vector3(0.0, 0.67, -1.66), mat_trim)
	# Rear hatch handle/lock & rear wiper
	_add_box(visuals, "RearHatchHandle", Vector3(0.16, 0.045, 0.035), Vector3(0.0, 0.46, -1.79), mat_trim)
	_add_box(visuals, "RearWiperPivot", Vector3(0.045, 0.045, 0.05), Vector3(-0.08, 0.72, -1.58), mat_trim)
	_add_box(visuals, "RearWiperArm", Vector3(0.42, 0.022, 0.024), Vector3(0.12, 0.80, -1.56), mat_trim, Vector3(0.24, 0.0, 0.34))

	# --- Side pillars, wide C-pillars, moldings, wheel arches, mirrors, door handles ---
	for side in [-1.0, 1.0]:
		var s_tag: String = "L" if side > 0.0 else "R"
		var px: float = 0.65 * side

		# Rain gutter trim along roof sides
		_add_box(visuals, "RoofGutter_%s" % s_tag, Vector3(0.04, 0.035, 1.96), Vector3(0.68 * side, 1.20, -0.46), mat_trim)

		# A-pillar (sloped), B-pillar (door frame), wide iconic C-pillar!
		_add_box(visuals, "APillar_%s" % s_tag, Vector3(0.08, 0.60, 0.11), Vector3(px, 0.92, 0.55), mat_body, Vector3(-0.48, 0.0, 0.0))
		_add_box(visuals, "BPillar_%s" % s_tag, Vector3(0.075, 0.53, 0.10), Vector3(px, 0.92, -0.22), mat_body)
		_add_box(visuals, "WindowSeal_%s" % s_tag, Vector3(0.03, 0.04, 1.66), Vector3(0.695 * side, 0.67, -0.44), mat_trim)
		_add_box(visuals, "CPillar_%s" % s_tag, Vector3(0.105, 0.56, 0.36), Vector3(px, 0.92, -1.35), mat_body, Vector3(0.24, 0.0, 0.0))
		# Small black air extractor louver on the wide C-pillar
		_add_box(visuals, "CVent_%s" % s_tag, Vector3(0.025, 0.12, 0.09), Vector3(0.705 * side, 0.87, -1.27), mat_trim, Vector3(0.24, 0.0, 0.0))

		# Black plastic side mirrors on front door corners
		_add_box(visuals, "MirrorArm_%s" % s_tag, Vector3(0.14, 0.04, 0.055), Vector3(0.76 * side, 0.72, 0.42), mat_trim)
		_add_box(visuals, "Mirror_%s" % s_tag, Vector3(0.11, 0.095, 0.12), Vector3(0.84 * side, 0.74, 0.40), mat_trim)

		# Matte black side body molding / rub strip along doors & quarter panels
		_add_box(visuals, "SideMolding_%s" % s_tag, Vector3(0.035, 0.055, 1.72), Vector3(0.785 * side, 0.34, 0.0), mat_trim)
		_add_box(visuals, "SideMoldingRear_%s" % s_tag, Vector3(0.035, 0.055, 0.38), Vector3(0.785 * side, 0.34, -1.56), mat_trim)
		_add_box(visuals, "SideMoldingFront_%s" % s_tag, Vector3(0.035, 0.055, 0.32), Vector3(0.785 * side, 0.34, 1.56), mat_trim)

		# Door handles (recessed matte black)
		_add_box(visuals, "DoorHandle_%s" % s_tag, Vector3(0.035, 0.045, 0.14), Vector3(0.78 * side, 0.56, -0.05), mat_trim)

		# Subtle fender lip / arch accents framing the wheels
		for wz in [1.15, -1.14]:
			_add_box(visuals, "WheelArchTop_%s_%d" % [s_tag, int(wz * 10)], Vector3(0.05, 0.055, 0.62), Vector3(0.775 * side, 0.58, wz), mat_trim)

	# Fuel filler cap on the right rear quarter panel (-X side)
	_add_box(visuals, "FuelCap", Vector3(0.025, 0.12, 0.12), Vector3(-0.775, 0.53, -1.36), mat_trim)

	# --- Matte black plastic wrap-around bumpers ---
	_add_box(visuals, "FrontBumper", Vector3(1.60, 0.165, 0.19), Vector3(0.0, 0.24, 1.81), mat_trim)
	_add_box(visuals, "RearBumper", Vector3(1.60, 0.165, 0.19), Vector3(0.0, 0.24, -1.81), mat_trim)
	for side in [-1.0, 1.0]:
		var s_tag: String = "L" if side > 0.0 else "R"
		_add_box(visuals, "FrontBumperWrap_%s" % s_tag, Vector3(0.07, 0.155, 0.34), Vector3(0.78 * side, 0.24, 1.68), mat_trim)
		_add_box(visuals, "RearBumperWrap_%s" % s_tag, Vector3(0.07, 0.155, 0.34), Vector3(0.78 * side, 0.24, -1.68), mat_trim)

	# --- Front fascia: prominent black rectangular headlight bezels, narrow slatted grille & corner blinkers ---
	_add_box(visuals, "GrilleBack", Vector3(0.68, 0.15, 0.05), Vector3(0.0, 0.43, 1.79), mat_trim)
	for gy in [0.39, 0.43, 0.47]:
		_add_box(visuals, "GrilleSlat", Vector3(0.64, 0.018, 0.03), Vector3(0.0, gy, 1.82), mat_dark_metal)
	# Small silver ZAZ emblem in the center of the grille
	_add_box(visuals, "FrontBadge", Vector3(0.07, 0.045, 0.035), Vector3(0.0, 0.43, 1.83), mat_chrome)

	for side in [-1.0, 1.0]:
		var s_tag: String = "L" if side > 0.0 else "R"
		# Prominent black rectangular headlight surround bezel
		_add_box(visuals, "HeadlightBezel_%s" % s_tag, Vector3(0.32, 0.175, 0.065), Vector3(0.50 * side, 0.435, 1.785), mat_trim)
		# Rectangular headlight glass/emitter recessed inside bezel
		_add_box(visuals, "Headlight_%s" % s_tag, Vector3(0.255, 0.125, 0.04), Vector3(0.49 * side, 0.435, 1.815), mat_headlight)
		# Corner amber turn signal wrapping slightly around front corner
		_add_box(visuals, "FrontBlinker_%s" % s_tag, Vector3(0.11, 0.135, 0.095), Vector3(0.71 * side, 0.435, 1.77), mat_blinker)

		# --- Rear rectangular tri-zone taillights (red / amber / white) in dark gasket frames ---
		_add_box(visuals, "TaillightBezel_%s" % s_tag, Vector3(0.46, 0.165, 0.055), Vector3(0.50 * side, 0.44, -1.785), mat_trim)
		_add_box(visuals, "TaillightRed_%s" % s_tag, Vector3(0.22, 0.12, 0.04), Vector3(0.60 * side, 0.44, -1.81), _taillight_mat)
		_add_box(visuals, "RearBlinker_%s" % s_tag, Vector3(0.10, 0.12, 0.04), Vector3(0.43 * side, 0.44, -1.81), mat_blinker)
		_add_box(visuals, "ReverseLight_%s" % s_tag, Vector3(0.085, 0.12, 0.04), Vector3(0.33 * side, 0.44, -1.81), _reverse_light_mat)

	# --- Exhaust pipe protruding slightly under left-rear bumper ---
	var exhaust_mesh := CylinderMesh.new()
	exhaust_mesh.top_radius = 0.032
	exhaust_mesh.bottom_radius = 0.036
	exhaust_mesh.height = 0.30
	exhaust_mesh.radial_segments = 10
	var exhaust_inst := MeshInstance3D.new()
	exhaust_inst.name = "ExhaustPipe"
	exhaust_inst.mesh = exhaust_mesh
	exhaust_inst.material_override = mat_dark_metal
	exhaust_inst.rotation.x = PI * 0.5
	exhaust_inst.position = Vector3(0.44, 0.145, -1.83)
	visuals.add_child(exhaust_inst)

	# --- Ukrainian license plates (front and rear) ---
	for end_z in [1.912, -1.912]:
		var dir: float = 1.0 if end_z > 0.0 else -1.0
		var p_tag: String = "F" if dir > 0.0 else "R"
		var plate_y: float = 0.235 if dir > 0.0 else 0.245
		_add_box(visuals, "PlateFrame_%s" % p_tag, Vector3(0.50, 0.12, 0.02), Vector3(0.0, plate_y, end_z - 0.008 * dir), mat_trim)
		_add_box(visuals, "PlateBg_%s" % p_tag, Vector3(0.46, 0.095, 0.022), Vector3(0.0, plate_y, end_z), mat_plate_bg)
		# Blue/yellow UA stripe on the viewer's left side of each plate
		var ua_x: float = -0.20 * dir
		_add_box(visuals, "PlateUABlue_%s" % p_tag, Vector3(0.055, 0.055, 0.024), Vector3(ua_x, plate_y + 0.02, end_z), mat_plate_ua_blue)
		_add_box(visuals, "PlateUAYellow_%s" % p_tag, Vector3(0.055, 0.04, 0.024), Vector3(ua_x, plate_y - 0.027, end_z), mat_plate_ua_yellow)
		# Stylized character marks across the plate
		for gx in [-0.09, -0.02, 0.04, 0.10, 0.16]:
			_add_box(visuals, "PlateChar_%s" % p_tag, Vector3(0.032, 0.045, 0.024), Vector3(gx * dir, plate_y, end_z), mat_plate_text)

	# --- 13-inch wheels with stamped steel rims ---
	var mat_tire := _make_mat(Color(0.09, 0.09, 0.10), 0.90, 0.0)
	var mat_rim_silver := _make_mat(Color(0.76, 0.78, 0.80), 0.30, 0.72)
	var mat_rim_dark := _make_mat(Color(0.18, 0.19, 0.21), 0.55, 0.5)
	for wheel in [wheel_fl, wheel_fr, wheel_rl, wheel_rr]:
		_build_wheel_mesh(wheel, mat_tire, mat_rim_silver, mat_rim_dark)


func _build_tire_smoke() -> void:
	_smoke_rl = _create_smoke_emitter("TireSmokeRL", Vector3(wheel_rl.position.x, 0.08, wheel_rl.position.z - 0.15))
	_smoke_rr = _create_smoke_emitter("TireSmokeRR", Vector3(wheel_rr.position.x, 0.08, wheel_rr.position.z - 0.15))


func _create_smoke_emitter(node_name: String, local_pos: Vector3) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = node_name
	particles.position = local_pos
	particles.amount = 18
	particles.lifetime = 0.65
	particles.emitting = false
	particles.local_coords = false
	particles.explosiveness = 0.0

	var pmat := ParticleProcessMaterial.new()
	pmat.direction = Vector3(0.0, 1.0, -0.3)
	pmat.spread = 38.0
	pmat.initial_velocity_min = 0.7
	pmat.initial_velocity_max = 1.9
	pmat.gravity = Vector3(0.0, 0.65, 0.0)
	pmat.scale_min = 0.45
	pmat.scale_max = 1.15
	pmat.color = Color(0.86, 0.87, 0.88, 0.42)
	particles.process_material = pmat

	var sphere := SphereMesh.new()
	sphere.radius = 0.24
	sphere.height = 0.48
	sphere.radial_segments = 6
	sphere.rings = 4
	var smoke_mat := StandardMaterial3D.new()
	smoke_mat.albedo_color = Color(0.90, 0.90, 0.92, 0.36)
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.roughness = 1.0
	smoke_mat.vertex_color_use_as_albedo = true
	sphere.material = smoke_mat
	particles.draw_pass_1 = sphere

	add_child(particles)
	return particles


func _build_wheel_mesh(
	wheel: VehicleWheel3D,
	mat_tire: StandardMaterial3D,
	mat_rim_silver: StandardMaterial3D,
	mat_rim_dark: StandardMaterial3D
) -> void:
	if wheel.has_node("WheelMesh"):
		return
	var holder := Node3D.new()
	holder.name = "WheelMesh"
	wheel.add_child(holder)

	var r: float = wheel.wheel_radius # ~0.29m (155/70 R13 tire)
	var rim_r: float = r * 0.60 # ~13-inch steel rim proportion
	var outer_dir: float = 1.0 if wheel.position.x > 0.0 else -1.0

	# Rounded/stepped tire profile (main tread + slightly narrower sidewalls)
	var tread := CylinderMesh.new()
	tread.top_radius = r
	tread.bottom_radius = r
	tread.height = 0.16
	tread.radial_segments = 20
	var tread_inst := MeshInstance3D.new()
	tread_inst.mesh = tread
	tread_inst.material_override = mat_tire
	tread_inst.rotation.z = PI * 0.5
	holder.add_child(tread_inst)

	var sidewall := CylinderMesh.new()
	sidewall.top_radius = r * 0.95
	sidewall.bottom_radius = r * 0.95
	sidewall.height = 0.188
	sidewall.radial_segments = 20
	var sw_inst := MeshInstance3D.new()
	sw_inst.mesh = sidewall
	sw_inst.material_override = mat_tire
	sw_inst.rotation.z = PI * 0.5
	holder.add_child(sw_inst)

	# Dark inner steel barrel behind the stamped rim face
	var barrel := CylinderMesh.new()
	barrel.top_radius = rim_r * 0.96
	barrel.bottom_radius = rim_r * 0.96
	barrel.height = 0.194
	barrel.radial_segments = 16
	var barrel_inst := MeshInstance3D.new()
	barrel_inst.mesh = barrel
	barrel_inst.material_override = mat_rim_dark
	barrel_inst.rotation.z = PI * 0.5
	holder.add_child(barrel_inst)

	# Silver outer rim face (stamped steel wheel)
	var rim_face := CylinderMesh.new()
	rim_face.top_radius = rim_r
	rim_face.bottom_radius = rim_r
	rim_face.height = 0.024
	rim_face.radial_segments = 16
	var rim_inst := MeshInstance3D.new()
	rim_inst.mesh = rim_face
	rim_inst.material_override = mat_rim_silver
	rim_inst.rotation.z = PI * 0.5
	rim_inst.position.x = outer_dir * 0.092
	holder.add_child(rim_inst)

	# Raised stamped steel center dish
	var dish := CylinderMesh.new()
	dish.top_radius = rim_r * 0.62
	dish.bottom_radius = rim_r * 0.66
	dish.height = 0.022
	dish.radial_segments = 14
	var dish_inst := MeshInstance3D.new()
	dish_inst.mesh = dish
	dish_inst.material_override = mat_rim_silver
	dish_inst.rotation.z = PI * 0.5
	dish_inst.position.x = outer_dir * 0.098
	holder.add_child(dish_inst)

	# 8 radial ventilation holes around the stamped steel disc
	var slot_mesh := BoxMesh.new()
	slot_mesh.size = Vector3(0.012, 0.032, 0.022)
	for i in range(8):
		var angle: float = float(i) * (TAU / 8.0)
		var slot := MeshInstance3D.new()
		slot.mesh = slot_mesh
		slot.material_override = mat_rim_dark
		slot.position = Vector3(outer_dir * 0.104, cos(angle) * (rim_r * 0.72), sin(angle) * (rim_r * 0.72))
		slot.rotation.x = angle
		holder.add_child(slot)

	# Center dark hubcap + 3 iconic Tavria lug bolts
	var cap := CylinderMesh.new()
	cap.top_radius = rim_r * 0.24
	cap.bottom_radius = rim_r * 0.26
	cap.height = 0.028
	cap.radial_segments = 12
	var cap_inst := MeshInstance3D.new()
	cap_inst.mesh = cap
	cap_inst.material_override = mat_rim_dark
	cap_inst.rotation.z = PI * 0.5
	cap_inst.position.x = outer_dir * 0.106
	holder.add_child(cap_inst)

	var lug_mesh := CylinderMesh.new()
	lug_mesh.top_radius = 0.012
	lug_mesh.bottom_radius = 0.012
	lug_mesh.height = 0.018
	lug_mesh.radial_segments = 6
	for i in range(3):
		var la: float = float(i) * (TAU / 3.0)
		var lug := MeshInstance3D.new()
		lug.mesh = lug_mesh
		lug.material_override = mat_rim_dark
		lug.rotation.z = PI * 0.5
		lug.position = Vector3(outer_dir * 0.111, cos(la) * (rim_r * 0.42), sin(la) * (rim_r * 0.42))
		holder.add_child(lug)


func _add_box(
	parent: Node3D,
	node_name: String,
	size: Vector3,
	pos: Vector3,
	material: Material,
	rot: Vector3 = Vector3.ZERO
) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	var inst := MeshInstance3D.new()
	inst.name = node_name
	inst.mesh = box
	inst.position = pos
	inst.rotation = rot
	inst.material_override = material
	parent.add_child(inst)
	return inst


func _make_mat(color: Color, roughness: float, metallic: float, transparent: bool = false) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	if transparent:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat


func _make_clearcoat_mat(
	color: Color,
	roughness: float,
	metallic: float,
	clearcoat: float,
	clearcoat_roughness: float
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	mat.clearcoat_enabled = true
	mat.clearcoat = clearcoat
	mat.clearcoat_roughness = clearcoat_roughness
	return mat


func _make_emissive_mat(color: Color, emission: Color, energy: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = emission
	mat.emission_energy_multiplier = energy
	mat.roughness = 0.25
	return mat
