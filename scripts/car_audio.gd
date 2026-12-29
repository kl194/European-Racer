extends Node
class_name CarAudio
## Procedural audio synthesizer for engine tone, wind rush, tire skid,
## and subtle guardrail impact thuds using AudioStreamGenerator.

@export var car_path: NodePath
@export var master_volume_db: float = -10.0
@export var mix_rate: float = 22050.0
@export var buffer_length: float = 0.08

var _car: Node
var _player: AudioStreamPlayer
var _playback: AudioStreamGeneratorPlayback

var _engine_phase: float = 0.0
var _skid_phase: float = 0.0
var _wind_lp: float = 0.0
var _skid_lp: float = 0.0
var _impact_env: float = 0.0
var _impact_phase: float = 0.0

var _smooth_rpm: float = 0.08
var _smooth_speed: float = 0.0
var _smooth_slip: float = 0.0
var _smooth_throttle: float = 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 2026
	if not car_path.is_empty():
		_car = get_node_or_null(car_path)
	elif get_parent() is VehicleBody3D:
		_car = get_parent()

	if _car != null and _car.has_signal("hard_impact"):
		_car.connect("hard_impact", _on_hard_impact)

	_player = AudioStreamPlayer.new()
	_player.name = "EngineStream"
	_player.volume_db = master_volume_db

	var generator := AudioStreamGenerator.new()
	generator.mix_rate = mix_rate
	generator.buffer_length = buffer_length
	_player.stream = generator
	add_child(_player)

	_player.play()
	_playback = _player.get_stream_playback() as AudioStreamGeneratorPlayback


func _process(delta: float) -> void:
	if _playback == null or _car == null:
		return

	var target_rpm: float = _car.get_rpm_normalized() if _car.has_method("get_rpm_normalized") else 0.1
	var target_speed: float = _car.get_speed_kmh() if _car.has_method("get_speed_kmh") else 0.0
	var target_slip: float = _car.get_slip_intensity() if _car.has_method("get_slip_intensity") else 0.0
	var target_throttle: float = absf(_car.throttle_input) if "throttle_input" in _car else 0.0

	var k: float = clampf(10.0 * delta, 0.0, 1.0)
	_smooth_rpm = lerpf(_smooth_rpm, target_rpm, k)
	_smooth_speed = lerpf(_smooth_speed, target_speed, k)
	_smooth_slip = lerpf(_smooth_slip, target_slip, k)
	_smooth_throttle = lerpf(_smooth_throttle, target_throttle, k)

	_fill_buffer()


func _on_hard_impact(strength: float) -> void:
	_impact_env = maxf(_impact_env, clampf(strength, 0.2, 1.0))


func _fill_buffer() -> void:
	var frames_available: int = _playback.get_frames_available()
	if frames_available <= 0:
		return

	# Small 4-cylinder hatchback engine frequency curve (Hz).
	var engine_freq: float = lerpf(46.0, 182.0, _smooth_rpm)
	var engine_gain: float = lerpf(0.16, 0.34, _smooth_throttle * 0.6 + _smooth_rpm * 0.4)

	var speed_norm: float = clampf(_smooth_speed / 135.0, 0.0, 1.0)
	var wind_gain: float = speed_norm * speed_norm * 0.11

	var skid_gain: float = clampf(_smooth_slip, 0.0, 1.0) * 0.16
	var skid_freq: float = lerpf(820.0, 1280.0, _smooth_slip)

	var inv_rate: float = 1.0 / mix_rate
	var impact_decay: float = exp(-14.0 * inv_rate)

	for _i in range(frames_available):
		# Engine synthesis: fundamental + 2nd/3rd harmonics with gentle soft clipping.
		_engine_phase = fmod(_engine_phase + engine_freq * inv_rate, 1.0)
		var p: float = _engine_phase * TAU
		var raw_eng: float = sin(p) * 0.58 + sin(p * 2.0) * 0.28 + sin(p * 3.0) * 0.14
		var eng_sample: float = tanh(raw_eng * (1.2 + _smooth_throttle * 0.9)) * engine_gain

		# Quiet filtered wind rush.
		var white: float = _rng.randf_range(-1.0, 1.0)
		_wind_lp += (white - _wind_lp) * 0.08
		var wind_sample: float = _wind_lp * wind_gain

		# Tire skid / rubber scrub during drift or handbrake.
		var skid_sample: float = 0.0
		if skid_gain > 0.002:
			_skid_phase = fmod(_skid_phase + skid_freq * inv_rate, 1.0)
			_skid_lp += (white - _skid_lp) * 0.32
			skid_sample = (sin(_skid_phase * TAU) * 0.38 + _skid_lp * 0.62) * skid_gain

		# Brief low metallic thud on guardrail impact.
		var impact_sample: float = 0.0
		if _impact_env > 0.005:
			_impact_phase = fmod(_impact_phase + 78.0 * inv_rate, 1.0)
			impact_sample = (sin(_impact_phase * TAU) * 0.7 + white * 0.3) * _impact_env * 0.45
			_impact_env *= impact_decay

		var out: float = clampf(eng_sample + wind_sample + skid_sample + impact_sample, -0.92, 0.92)
		_playback.push_frame(Vector2(out, out))
