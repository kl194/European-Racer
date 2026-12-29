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


# --- Procedural Low-Poly ZAZ Tavria Visual Builder ---

func _build_tavria_visuals() -> void:
	if has_node("BodyVisuals"):
		return

	var visuals := Node3D.new()
	visuals.name = "BodyVisuals"
	add_child(visuals)

	var mat_body := _make_mat(body_color, 0.38, 0.2)
	var mat_trim := _make_mat(trim_color, 0.85, 0.05)
	var mat_glass := _make_mat(glass_color, 0.15, 0.1, true)
	var mat_headlight := _make_emissive_mat(Color(1.0, 0.96, 0.82), Color(1.0, 0.92, 0.65), 1.4)
	var mat_blinker := _make_emissive_mat(Color(0.95, 0.56, 0.12), Color(0.95, 0.52, 0.08), 0.7)
	_taillight_mat = _make_emissive_mat(Color(0.86, 0.12, 0.10), Color(0.95, 0.12, 0.10), 0.85)
	_reverse_light_mat = _make_mat(Color(0.84, 0.84, 0.80), 0.25, 0.05)
	var mat_plate_bg := _make_mat(Color(0.94, 0.94, 0.92), 0.6, 0.0)
	var mat_plate_ua := _make_mat(Color(0.08, 0.35, 0.78), 0.5, 0.0)

	# Local +Z is the front of the car.
	# Lower main body tub (~3.65m long, 1.54m wide).
	_add_box(visuals, "LowerHull", Vector3(1.54, 0.50, 3.60), Vector3(0.0, 0.36, 0.0), mat_body)

	# Front hood slight wedge slope.
	_add_box(visuals, "Hood", Vector3(1.48, 0.14, 1.10), Vector3(0.0, 0.60, 1.18), mat_body, Vector3(0.09, 0.0, 0.0))

	# Upper cabin / greenhouse (boxy hatchback silhouette).
	_add_box(visuals, "CabinRoof", Vector3(1.36, 0.09, 1.72), Vector3(0.0, 1.16, -0.34), mat_body)
	_add_box(visuals, "CabinCore", Vector3(1.32, 0.50, 1.66), Vector3(0.0, 0.87, -0.35), mat_glass)

	# Pillars (A, B, C) for unmistakable low-poly Tavria look.
	for side in [-1.0, 1.0]:
		var px: float = 0.64 * side
		_add_box(visuals, "APillar_%s" % ("R" if side > 0 else "L"), Vector3(0.09, 0.58, 0.11), Vector3(px, 0.89, 0.60), mat_body, Vector3(-0.46, 0.0, 0.0))
		_add_box(visuals, "BPillar_%s" % ("R" if side > 0 else "L"), Vector3(0.08, 0.52, 0.11), Vector3(px, 0.89, -0.18), mat_body)
		_add_box(visuals, "CPillar_%s" % ("R" if side > 0 else "L"), Vector3(0.11, 0.58, 0.18), Vector3(px, 0.89, -1.24), mat_body, Vector3(0.32, 0.0, 0.0))
		# Side mirrors
		_add_box(visuals, "MirrorArm_%s" % ("R" if side > 0 else "L"), Vector3(0.14, 0.05, 0.06), Vector3(0.76 * side, 0.72, 0.54), mat_trim)
		_add_box(visuals, "Mirror_%s" % ("R" if side > 0 else "L"), Vector3(0.12, 0.10, 0.10), Vector3(0.84 * side, 0.73, 0.52), mat_trim)
		# Subtle black body rub-strip along doors
		_add_box(visuals, "SideTrim_%s" % ("R" if side > 0 else "L"), Vector3(0.04, 0.06, 2.00), Vector3(0.77 * side, 0.32, 0.0), mat_trim)

	# Sloped front windshield & rear hatch window.
	_add_box(visuals, "Windshield", Vector3(1.26, 0.56, 0.08), Vector3(0.0, 0.88, 0.60), mat_glass, Vector3(-0.46, 0.0, 0.0))
	_add_box(visuals, "RearHatch", Vector3(1.30, 0.54, 0.10), Vector3(0.0, 0.88, -1.26), mat_glass, Vector3(0.32, 0.0, 0.0))
	_add_box(visuals, "RearHatchLower", Vector3(1.44, 0.24, 0.10), Vector3(0.0, 0.60, -1.52), mat_body, Vector3(0.22, 0.0, 0.0))

	# Iconic matte black plastic bumpers.
	_add_box(visuals, "FrontBumper", Vector3(1.60, 0.18, 0.20), Vector3(0.0, 0.20, 1.82), mat_trim)
	_add_box(visuals, "RearBumper", Vector3(1.60, 0.18, 0.20), Vector3(0.0, 0.20, -1.82), mat_trim)

	# Front grille, headlights, brake lights, and reverse lights.
	_add_box(visuals, "Grille", Vector3(0.86, 0.16, 0.06), Vector3(0.0, 0.43, 1.80), mat_trim)
	for side in [-1.0, 1.0]:
		_add_box(visuals, "Headlight_%s" % ("R" if side > 0 else "L"), Vector3(0.26, 0.14, 0.06), Vector3(0.51 * side, 0.44, 1.80), mat_headlight)
		_add_box(visuals, "FrontBlinker_%s" % ("R" if side > 0 else "L"), Vector3(0.11, 0.14, 0.06), Vector3(0.70 * side, 0.44, 1.80), mat_blinker)
		_add_box(visuals, "Taillight_%s" % ("R" if side > 0 else "L"), Vector3(0.30, 0.14, 0.06), Vector3(0.56 * side, 0.42, -1.80), _taillight_mat)
		_add_box(visuals, "RearBlinker_%s" % ("R" if side > 0 else "L"), Vector3(0.10, 0.14, 0.06), Vector3(0.36 * side, 0.42, -1.80), mat_blinker)
		_add_box(visuals, "ReverseLight_%s" % ("R" if side > 0 else "L"), Vector3(0.10, 0.08, 0.06), Vector3(0.25 * side, 0.42, -1.80), _reverse_light_mat)

	# License plates (front and rear) with small blue stripe.
	for end_z in [1.91, -1.91]:
		var dir: float = 1.0 if end_z > 0.0 else -1.0
		_add_box(visuals, "Plate_%s" % ("F" if dir > 0 else "R"), Vector3(0.46, 0.11, 0.03), Vector3(0.0, 0.22, end_z), mat_plate_bg)
		_add_box(visuals, "PlateBand_%s" % ("F" if dir > 0 else "R"), Vector3(0.06, 0.11, 0.032), Vector3(-0.20 * dir, 0.22, end_z), mat_plate_ua)

	# Build low-poly wheel meshes attached to each VehicleWheel3D.
	var mat_tire := _make_mat(Color(0.10, 0.10, 0.11), 0.9, 0.0)
	var mat_rim := _make_mat(Color(0.72, 0.74, 0.76), 0.35, 0.65)
	for wheel in [wheel_fl, wheel_fr, wheel_rl, wheel_rr]:
		_build_wheel_mesh(wheel, mat_tire, mat_rim)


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


func _build_wheel_mesh(wheel: VehicleWheel3D, mat_tire: StandardMaterial3D, mat_rim: StandardMaterial3D) -> void:
	if wheel.has_node("WheelMesh"):
		return
	var holder := Node3D.new()
	holder.name = "WheelMesh"
	wheel.add_child(holder)

	var tire_mesh := CylinderMesh.new()
	tire_mesh.top_radius = wheel.wheel_radius
	tire_mesh.bottom_radius = wheel.wheel_radius
	tire_mesh.height = 0.19
	tire_mesh.radial_segments = 14
	var tire_inst := MeshInstance3D.new()
	tire_inst.mesh = tire_mesh
	tire_inst.material_override = mat_tire
	tire_inst.rotation.z = PI * 0.5
	holder.add_child(tire_inst)

	var rim_mesh := CylinderMesh.new()
	rim_mesh.top_radius = wheel.wheel_radius * 0.58
	rim_mesh.bottom_radius = wheel.wheel_radius * 0.58
	rim_mesh.height = 0.205
	rim_mesh.radial_segments = 10
	var rim_inst := MeshInstance3D.new()
	rim_inst.mesh = rim_mesh
	rim_inst.material_override = mat_rim
	rim_inst.rotation.z = PI * 0.5
	holder.add_child(rim_inst)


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


func _make_emissive_mat(color: Color, emission: Color, energy: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = emission
	mat.emission_energy_multiplier = energy
	mat.roughness = 0.25
	return mat
